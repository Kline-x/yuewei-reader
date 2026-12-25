import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/bookmark_dao.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/features/download/download_manager.dart';
import 'package:yuewei_reader/features/reader/domain/chapter_gap_supplement_service.dart';
import 'package:yuewei_reader/features/shelf/data/chapter_cache_migrator.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_repository.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_update_checker.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';
import 'package:yuewei_reader/features/tts/tts_background_chapter_loader.dart';

BookSourceRule _mkRule(String id, String name) => BookSourceRule(
      id: id, name: name, baseUrl: 'https://$id.test',
      search: const SearchRuleSpec(
        urlTemplate: '/s?q={{key}}', item: 'li',
        title: RuleField(selector: 'a'), author: RuleField(selector: 'span'),
        detailUrl: RuleField(selector: 'a', attr: 'href'),
      ),
      detail: const DetailRuleSpec(title: RuleField(selector: 'h1'), author: RuleField(selector: '.a')),
      toc: const TocRuleSpec(item: 'li a', title: RuleField(selector: ''), url: RuleField(selector: '', attr: 'href')),
      chapter: const ChapterRuleSpec(content: RuleField(selector: '#c')),
    );

class _ControlledCrawler extends SourceCrawlerService {
  _ControlledCrawler({
    this.tocBySource = const {},
    this.slowCompleter,
    this.slowSourceId,
    this.onFetchParagraphs,
  }) : super(httpClient: AppHttpClient());

  final Map<String, List<ParsedChapterEntry>> tocBySource;
  final Completer<void>? slowCompleter;
  final String? slowSourceId;
  final Future<List<String>> Function(BookSourceRule rule, String url)? onFetchParagraphs;

  @override
  Stream<SourceSearchHit> searchStream(
    List<BookSourceRule> rules,
    String keyword, {
    CancelToken? cancelToken,
    int maxConcurrency = 6,
  }) async* {
    for (final r in rules) {
      if (cancelToken?.isCancelled ?? false) return;
      yield SourceSearchHit(
        sourceId: r.id, sourceName: r.name, title: '密教家族到神国王朝',
        author: '冰镇可乐猫', bookUrl: 'https://${r.id}.test/book/1', latencyMs: 40,
      );
    }
  }

  @override
  Future<({ParsedBookDetail detail, List<ParsedChapterEntry> chapters, int latencyMs})>
      fetchBookDetailAndToc(BookSourceRule rule, String bookUrl, {CancelToken? cancelToken}) async {
    if (rule.id == slowSourceId && slowCompleter != null) {
      await slowCompleter!.future;
    }
    return (
      detail: const ParsedBookDetail(
        title: '密教家族到神国王朝', author: '冰镇可乐猫', intro: '',
        coverUrl: '', tocUrl: '', statusText: '连载', category: '',
      ),
      chapters: tocBySource[rule.id] ?? const [],
      latencyMs: 40,
    );
  }

  @override
  Future<List<String>> fetchChapterParagraphs(
    BookSourceRule rule,
    String chapterUrl, {
    String? chapterTitle,
    CancelToken? cancelToken,
  }) async {
    if (onFetchParagraphs != null) return onFetchParagraphs!(rule, chapterUrl);
    return ['来自${rule.id}的正文'];
  }
}

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('两轮 URL 优先映射：前插同名新章时，原 URL 章节进度与缓存精准随 URL 后移', () async {
    final tmp = await Directory.systemTemp.createTemp('yw_url_pri_');
    addTearDown(() => tmp.delete(recursive: true));
    final fileStore = ChapterFileStore(rootDirProvider: () async => tmp);
    await fileStore.writeChapter('b_u', 0, '旧URL真实正文');

    const oldChs = <Chapter>[
      Chapter(bookId: 'b_u', chapterIndex: 0, title: '第1章 启程', url: 'https://m/old_1', isCached: true, cachedBytes: 18),
      Chapter(bookId: 'b_u', chapterIndex: 1, title: '第2章 推进', url: 'https://m/old_2', isCached: false, cachedBytes: 0),
    ];
    final res = await ChapterCacheMigrator.prepareMergedRefresh(
      bookId: 'b_u',
      oldChapters: oldChs,
      newChapters: const [
        ParsedChapterEntry(index: 0, title: '第1章 启程', url: 'https://m/new_0'),
        ParsedChapterEntry(index: 1, title: '第1章 启程', url: 'https://m/old_1'),
        ParsedChapterEntry(index: 2, title: '第2章 推进', url: 'https://m/old_2'),
      ],
      fileStore: fileStore,
    );
    expect(res.oldToNewIndex[0], 1);
    expect(res.oldToNewIndex[1], 2);
    expect(await fileStore.readChapter('b_u', 1), '旧URL真实正文');
    expect(await fileStore.readChapter('b_u', 0), isNull);
  });

  test('ShelfUpdateChecker 追更保活未补齐的补全章、平滑替换主源已补齐章并清理过期缓存，且废弃源清理受保护', () async {
    final tmp = await Directory.systemTemp.createTemp('yw_chk_sup_');
    addTearDown(() => tmp.delete(recursive: true));
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final fileStore = ChapterFileStore(rootDirProvider: () async => tmp);
    final sourceRepo = SourceRepository(db: db, httpClient: AppHttpClient());
    for (final r in [(_mkRule('m_src', '主源'), false), (_mkRule('obsolete_sup', '旧补源'), true)]) {
      await db.into(db.bookSources).insert(
            BookSourcesCompanion.insert(
              id: r.$1.id, name: r.$1.name, baseUrl: r.$1.baseUrl,
              isBuiltin: drift.Value(r.$2), ruleJson: r.$1.toJsonString(),
            ),
          );
    }

    await db.upsertBook(
      BooksCompanion.insert(
        id: 'b_sup', title: '密教家族到神国王朝', cleanTitle: '密教家族到神国王朝',
        author: const drift.Value('冰镇可乐猫'), sourceId: 'm_src', bookUrl: 'https://m_src.test/1',
        totalChapters: const drift.Value(5), currentChapterIndex: const drift.Value(4),
        currentChapterTitle: const drift.Value('第5章 终'), isInShelf: const drift.Value(true),
        updatedAt: DateTime.now(),
      ),
    );
    await db.replaceBookChapters('b_sup', [
      ChaptersCompanion.insert(bookId: 'b_sup', chapterIndex: 0, title: '第1章 一', url: 'https://m/1'),
      ChaptersCompanion.insert(
        bookId: 'b_sup', chapterIndex: 1, title: '第2章 旧补二', url: 'https://sup/2',
        isCached: const drift.Value(true), cachedBytes: const drift.Value(12),
        supplementSourceId: const drift.Value('obsolete_sup'),
      ),
      ChaptersCompanion.insert(bookId: 'b_sup', chapterIndex: 2, title: '第3章 三', url: 'https://m/3'),
      ChaptersCompanion.insert(
        bookId: 'b_sup', chapterIndex: 3, title: '第4章 旧补四', url: 'https://sup/4',
        isCached: const drift.Value(true), cachedBytes: const drift.Value(12),
        supplementSourceId: const drift.Value('obsolete_sup'),
      ),
      ChaptersCompanion.insert(bookId: 'b_sup', chapterIndex: 4, title: '第5章 终', url: 'https://m/5'),
    ]);
    await fileStore.writeChapter('b_sup', 1, '旧补二缓存');
    await fileStore.writeChapter('b_sup', 3, '旧补四缓存');
    await db.addBookmark(bookId: 'b_sup', chapterIndex: 4, chapterTitle: '第5章 终', charOffset: 20, excerpt: 'x');
    await db.upsertAnnotation(bookId: 'b_sup', chapterIndex: 4, chapterTitle: '第5章 终', startOffset: 0, endOffset: 3, quote: 'q');

    // 1. 仅被 chapters.supplementSourceId 引用的废弃内置源绝不可被删除
    await sourceRepo.ensureBuiltinSourcesSeeded();
    expect(await sourceRepo.getRuleById('obsolete_sup'), isNotNull);

    // 2. 主源追更：官补了第2章、仍缺第4章、末尾新增第6章
    final dm = DownloadManager(db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: _ControlledCrawler());
    addTearDown(dm.dispose);
    final checker = ShelfUpdateChecker(
      db: db, sourceRepo: sourceRepo, fileStore: fileStore, downloadManager: dm,
      crawler: _ControlledCrawler(tocBySource: {
        'm_src': const [
          ParsedChapterEntry(index: 0, title: '第1章 一', url: 'https://m/1'),
          ParsedChapterEntry(index: 1, title: '第2章 官补二', url: 'https://m/2'),
          ParsedChapterEntry(index: 2, title: '第3章 三', url: 'https://m/3'),
          ParsedChapterEntry(index: 3, title: '第5章 终', url: 'https://m/5'),
          ParsedChapterEntry(index: 4, title: '第6章 续', url: 'https://m/6'),
        ],
      }),
    );
    final r = await checker.checkAll();
    expect(r.updated, 1);

    final after = await db.getChaptersByBook('b_sup');
    expect(after.length, 6);
    expect(after[1].title, '第2章 官补二');
    expect(after[1].supplementSourceId, isNull);
    expect(after[1].isCached, isFalse);
    expect(await fileStore.readChapter('b_sup', 1), isNull);
    expect(after[3].title, '第4章 旧补四');
    expect(after[3].supplementSourceId, 'obsolete_sup');
    expect(after[3].isCached, isTrue);
    expect(await fileStore.readChapter('b_sup', 3), '旧补四缓存');
  });

  test('并发锁拦截过期 URL 写盘防幽灵脏文件，且探活早停后晚到慢源不改列表不回退进度', () async {
    final tmp = await Directory.systemTemp.createTemp('yw_ghost_');
    addTearDown(() => tmp.delete(recursive: true));
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final fileStore = ChapterFileStore(rootDirProvider: () async => tmp);
    final sourceRepo = SourceRepository(db: db, httpClient: AppHttpClient());
    final slowGate = Completer<void>();
    final ttsFetchStarted = Completer<void>();
    final ttsFetchResume = Completer<void>();

    for (final r in [_mkRule('main', '主'), _mkRule('fast', '快'), _mkRule('slow', '慢')]) {
      await db.into(db.bookSources).insert(
            BookSourcesCompanion.insert(id: r.id, name: r.name, baseUrl: r.baseUrl, ruleJson: r.toJsonString()),
          );
    }

    final crawler = _ControlledCrawler(
      slowSourceId: 'slow',
      slowCompleter: slowGate,
      tocBySource: {
        'fast': const [
          ParsedChapterEntry(index: 0, title: '第2章 二', url: 'https://fast/2'),
          ParsedChapterEntry(index: 1, title: '第3章 快补三', url: 'https://fast/3'),
        ],
        'slow': const [
          ParsedChapterEntry(index: 0, title: '第3章 慢补三', url: 'https://slow/3'),
        ],
      },
      onFetchParagraphs: (rule, url) async {
        if (!ttsFetchStarted.isCompleted) ttsFetchStarted.complete();
        await ttsFetchResume.future;
        return ['旧下标过期正文'];
      },
    );
    final dm = DownloadManager(db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: crawler);
    addTearDown(dm.dispose);
    final shelfRepo = ShelfRepository(db: db, fileStore: fileStore, downloadManager: dm);

    final book = await shelfRepo.ensureBookWithChapters(
      bookId: 'b_ghost', title: '密教家族到神国王朝', author: '冰镇可乐猫', coverUrl: '', intro: '',
      category: '', statusText: '连载', sourceId: 'main', bookUrl: 'https://main.test/1', tocUrl: 'https://main.test/1',
      chapters: const [
        ParsedChapterEntry(index: 0, title: '第1章 一', url: 'https://m/1'),
        ParsedChapterEntry(index: 1, title: '第2章 二', url: 'https://m/2'),
        ParsedChapterEntry(index: 2, title: '第4章 四', url: 'https://m/4'),
      ],
    );
    final chs = await db.getChaptersByBook('b_ghost');

    // 1. 后台 TTS 开始抓旧下标 2 (第4章)，网络尚未返回
    final ttsLoader = TtsBackgroundChapterLoader(db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: crawler);
    final ttsFuture = ttsLoader.loadChapter(bookId: 'b_ghost', targetChapterIndex: 2);
    await ttsFetchStarted.future;

    // 2. 期间执行一键补全插入第3章到下标 2，同时验证晚到慢源不污染进度且完成后取消外层 token 无悬挂副作用
    final progressLog = <String>[];
    final outerToken = CancelToken();
    final res = await ChapterGapSupplementService.supplementMissingChapters(
      db: db, fileStore: fileStore, downloadManager: dm, sourceRepo: sourceRepo, crawler: crawler,
      book: book, currentChapters: chs,
      cancelToken: outerToken,
      onProgress: progressLog.add,
      probeHardTimeout: const Duration(milliseconds: 500),
      fullCoverageGrace: const Duration(milliseconds: 60),
    );
    expect(res.filledCount, 1);
    final countAfterDone = progressLog.length;
    outerToken.cancel('post-finish');

    // 释放晚到的慢源：绝不再追加 onProgress 且不抛异常
    slowGate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(progressLog.length, countAfterDone);

    // 3. 释放 TTS 过期网络返回：锁内检测到下标 2 URL 已变为第3章，拒绝写盘，2.txt 必须为空
    ttsFetchResume.complete();
    final ttsPayload = await ttsFuture;
    expect(ttsPayload, isNull);
    expect(await fileStore.readChapter('b_ghost', 2), isNull);

    // 4. 补全后通过 TtsBackgroundChapterLoader 读取新补入的下标 2，必须按 supplementSourceId='fast' 精准路由抓回正文
    final liveTtsLoader = TtsBackgroundChapterLoader(
      db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: _ControlledCrawler(),
    );
    final supPayload = await liveTtsLoader.loadChapter(bookId: 'b_ghost', targetChapterIndex: 2);
    expect(supPayload?.paragraphs, ['来自fast的正文']);
  });
}
