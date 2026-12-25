import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/download/download_manager.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_catalog_sheet.dart';
import 'package:yuewei_reader/features/shelf/data/chapter_cache_migrator.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';
import 'package:yuewei_reader/features/tts/tts_background_chapter_loader.dart';

BookSourceRule _rule(String id, String name) => BookSourceRule(
      id: id,
      name: name,
      baseUrl: 'https://$id.test',
      search: const SearchRuleSpec(
        urlTemplate: '/s?q={{key}}',
        item: 'li',
        title: RuleField(selector: 'a'),
        author: RuleField(selector: 'span'),
        detailUrl: RuleField(selector: 'a', attr: 'href'),
      ),
      detail: const DetailRuleSpec(
        title: RuleField(selector: 'h1'),
        author: RuleField(selector: '.a'),
      ),
      toc: const TocRuleSpec(
        item: 'li a',
        title: RuleField(selector: ''),
        url: RuleField(selector: '', attr: 'href'),
      ),
      chapter: const ChapterRuleSpec(content: RuleField(selector: '#c')),
    );

class _FakeCrawler extends SourceCrawlerService {
  _FakeCrawler(this.map) : super(httpClient: AppHttpClient());

  final Map<String, List<String>> map;

  @override
  Future<List<String>> fetchChapterParagraphs(
    BookSourceRule rule,
    String chapterUrl, {
    String? chapterTitle,
    CancelToken? cancelToken,
  }) async => map['${rule.id}|$chapterUrl'] ?? const [];
}

Future<void> _insertRule(AppDatabase db, BookSourceRule rule, {bool isBuiltin = false}) {
  return db.into(db.bookSources).insertOnConflictUpdate(
        BookSourcesCompanion.insert(
          id: rule.id,
          name: rule.name,
          baseUrl: rule.baseUrl,
          isBuiltin: drift.Value(isBuiltin),
          ruleJson: rule.toJsonString(),
        ),
      );
}

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('同源追更保留未补齐的补全章，主源补齐后平滑替换；缓存/听书均按补全源抓取', () async {
    final tmp = await Directory.systemTemp.createTemp('yw_gap_sync_');
    addTearDown(() => tmp.delete(recursive: true));
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final fileStore = ChapterFileStore(rootDirProvider: () async => tmp);
    final sourceRepo = SourceRepository(db: db, httpClient: AppHttpClient());
    await _insertRule(db, _rule('src_main', '正序主源'));
    await _insertRule(db, _rule('src_sup', '补全副源'), isBuiltin: true);

    await db.upsertBook(
      BooksCompanion.insert(
        id: 'b_mix',
        title: '密教家族到神国王朝',
        cleanTitle: '密教家族到神国王朝',
        author: const drift.Value('冰镇可乐猫'),
        sourceId: 'src_main',
        bookUrl: 'https://src_main.test/book/1',
        totalChapters: const drift.Value(3),
        isInShelf: const drift.Value(true),
        updatedAt: DateTime.now(),
      ),
    );
    await db.replaceBookChapters('b_mix', [
      ChaptersCompanion.insert(bookId: 'b_mix', chapterIndex: 0, title: '第1章 一', url: 'https://m/1'),
      ChaptersCompanion.insert(
        bookId: 'b_mix',
        chapterIndex: 1,
        title: '第2章 二',
        url: 'https://sup/2',
        supplementSourceId: const drift.Value('src_sup'),
      ),
      ChaptersCompanion.insert(bookId: 'b_mix', chapterIndex: 2, title: '第3章 三', url: 'https://m/3'),
    ]);

    final crawler = _FakeCrawler({
      'src_main|https://m/1': ['主源第一章内容'],
      'src_sup|https://sup/2': ['补全副源第二章内容'],
      'src_main|https://m/3': ['主源第三章内容'],
    });
    final dm = DownloadManager(
      db: db,
      fileStore: fileStore,
      sourceRepo: sourceRepo,
      crawler: crawler,
    );
    addTearDown(dm.dispose);

    // 离线批量下载应自动按补全源抓取第2章
    await dm.startDownload(bookId: 'b_mix', startIndex: 0, maxCount: 2);
    expect(await fileStore.readChapter('b_mix', 0), '主源第一章内容');
    expect(await fileStore.readChapter('b_mix', 1), '补全副源第二章内容');

    // 后台听书未缓存补全章也可直接走补全源抓取
    await fileStore.clearBookCache('b_mix');
    final ttsLoader = TtsBackgroundChapterLoader(
      db: db,
      fileStore: fileStore,
      sourceRepo: sourceRepo,
      crawler: crawler,
    );
    final payload = await ttsLoader.loadChapter(bookId: 'b_mix', targetChapterIndex: 1);
    expect(payload?.paragraphs, ['补全副源第二章内容']);

    // 同源刷新：主源仍缺第2章且尾部新增第4章 -> 保留第2章补全记录与缓存
    final oldChs = await db.getChaptersByBook('b_mix');
    final retained = await ChapterCacheMigrator.prepareMergedChapterRows(
      bookId: 'b_mix',
      oldChapters: oldChs,
      newChapters: const [
        ParsedChapterEntry(index: 0, title: '第1章 一', url: 'https://m/1'),
        ParsedChapterEntry(index: 1, title: '第3章 三', url: 'https://m/3'),
        ParsedChapterEntry(index: 2, title: '第4章 四', url: 'https://m/4'),
      ],
      fileStore: fileStore,
    );
    expect(retained.length, 4);
    expect(retained[1].title.value, '第2章 二');
    expect(retained[1].supplementSourceId.value, 'src_sup');

    // 同源刷新：主源自己补齐了第2章 -> 平滑替换为主源版本
    final replaced = await ChapterCacheMigrator.prepareMergedChapterRows(
      bookId: 'b_mix',
      oldChapters: oldChs,
      newChapters: const [
        ParsedChapterEntry(index: 0, title: '第1章 一', url: 'https://m/1'),
        ParsedChapterEntry(index: 1, title: '第2章 主源官补', url: 'https://m/2'),
        ParsedChapterEntry(index: 2, title: '第3章 三', url: 'https://m/3'),
      ],
      fileStore: fileStore,
    );
    expect(replaced.length, 3);
    expect(replaced[1].title.value, '第2章 主源官补');
    expect(replaced[1].supplementSourceId.value, isNull);

    // 废弃内置源清理必须保护仍被 chapters.supplementSourceId 引用的书源
    await sourceRepo.ensureBuiltinSourcesSeeded();
    expect(await sourceRepo.getRuleById('src_sup'), isNotNull);
  });

  testWidgets('ReaderCatalogSheet 展示缺章横幅并原地补全刷新「补」角标', (tester) async {
    const initial = <Chapter>[
      Chapter(bookId: 'b', chapterIndex: 0, title: '第1章 起', url: 'https://m/1', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 1, title: '第2章 承', url: 'https://m/2', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 2, title: '第4章 合', url: 'https://m/4', isCached: false, cachedBytes: 0),
    ];
    const after = <Chapter>[
      Chapter(bookId: 'b', chapterIndex: 0, title: '第1章 起', url: 'https://m/1', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 1, title: '第2章 承', url: 'https://m/2', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 2, title: '第3章 补全', url: 'https://s/3', isCached: false, cachedBytes: 0, supplementSourceId: 'src_sup'),
      Chapter(bookId: 'b', chapterIndex: 3, title: '第4章 合', url: 'https://m/4', isCached: false, cachedBytes: 0),
    ];

    final subtitleNotifier = ValueNotifier<String>('共 3 章');
    addTearDown(subtitleNotifier.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
        home: Scaffold(
          body: ReaderCatalogSheet(
            chapters: initial,
            currentChapterIndex: 2,
            enableGapDetection: true,
            subtitleNotifier: subtitleNotifier,
            onSelectChapter: (_) {},
            onSupplementGaps: (_) async => (chapters: after, currentChapterIndex: 3),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('检测到缺失 1 章'), findsOneWidget);
    expect(find.text('一键补全'), findsOneWidget);

    await tester.tap(find.text('一键补全'));
    await tester.pumpAndSettle();

    expect(subtitleNotifier.value, '共 4 章');
    expect(find.text('检测到缺失 1 章'), findsNothing);
    expect(find.text('第3章 补全'), findsOneWidget);
    expect(find.text('补'), findsOneWidget);
  });
}
