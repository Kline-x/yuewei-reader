import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/bookmark_dao.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/download/download_manager.dart';
import 'package:yuewei_reader/features/reader/domain/chapter_gap_detector.dart';
import 'package:yuewei_reader/features/reader/domain/chapter_gap_supplement_service.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_catalog_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_gap_supplement_helper.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_repository.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_update_checker.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';

BookSourceRule _r(String id, String name) => BookSourceRule(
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
      detail: const DetailRuleSpec(title: RuleField(selector: 'h1'), author: RuleField(selector: '.a')),
      toc: const TocRuleSpec(item: 'li a', title: RuleField(selector: ''), url: RuleField(selector: '', attr: 'href')),
      chapter: const ChapterRuleSpec(content: RuleField(selector: '#c')),
    );

class _HangingStubCrawler extends SourceCrawlerService {
  _HangingStubCrawler({this.tocMap = const {}, this.hangSourceId})
      : super(httpClient: AppHttpClient());

  final Map<String, List<ParsedChapterEntry>> tocMap;
  final String? hangSourceId;
  int searchCalls = 0;

  @override
  Stream<SourceSearchHit> searchStream(
    List<BookSourceRule> rules,
    String keyword, {
    CancelToken? cancelToken,
    int maxConcurrency = 6,
  }) async* {
    searchCalls++;
    for (final r in rules) {
      if (cancelToken?.isCancelled ?? false) return;
      yield SourceSearchHit(
        sourceId: r.id, sourceName: r.name, title: '密教家族到神国王朝',
        author: '冰镇可乐猫', bookUrl: 'https://${r.id}.test/book/1', latencyMs: 50,
      );
    }
  }

  @override
  Future<({ParsedBookDetail detail, List<ParsedChapterEntry> chapters, int latencyMs})>
      fetchBookDetailAndToc(
    BookSourceRule rule,
    String bookUrl, {
    CancelToken? cancelToken,
  }) async {
    if (rule.id == hangSourceId) {
      // 模拟卡死在 DNS/TLS 且无视 cancelToken 的极端慢源
      await Completer<void>().future;
    }
    return (
      detail: const ParsedBookDetail(
        title: '密教家族到神国王朝', author: '冰镇可乐猫', intro: '',
        coverUrl: '', tocUrl: '', statusText: '连载', category: '',
      ),
      chapters: tocMap[rule.id] ?? const [],
      latencyMs: 60,
    );
  }
}

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('算法精准度与多源锚点防错位回归', () {
    test('首章置顶最新高号不卡死主线，且多卷重复缺同号绝不重复插章', () {
      final titles = <String>[
        '第551章 完本置顶最新章',
        '第1章 启程',
        '第2章 探索',
        '第4章 深入',
        '第二卷 第1章 新篇',
        '第二卷 第2章 转战',
        '第二卷 第4章 收尾',
      ];
      final report = ChapterGapDetector.detectFromTitles(titles);
      expect(report.hasGaps, isTrue);
      expect(report.missingNumbers, {3});
      expect(report.gaps.length, 1);

      final chapters = [
        for (var i = 0; i < titles.length; i++)
          Chapter(bookId: 'b', chapterIndex: i, title: titles[i], url: 'https://m/$i', isCached: false, cachedBytes: 0),
      ];
      final plan = ChapterGapSupplementPlanner.plan(
        currentChapters: chapters,
        report: report,
        candidates: [
          SupplementCandidateSource(
            rule: _r('s1', '补源1'),
            latencyMs: 50,
            chapters: const [
              ParsedChapterEntry(index: 0, title: '第2章 探索', url: 'https://s1/2'),
              ParsedChapterEntry(index: 1, title: '第3章 补三', url: 'https://s1/3'),
            ],
          ),
        ],
      );
      expect(plan.filledCount, 1);
      expect(plan.mergedEntries.where((e) => e.url == 'https://s1/3').length, 1);
    });

    test('锚点剥离纯章号防伪造分，且有锚点对齐源严格优先于零锚点错位源', () {
      const current = <Chapter>[
        Chapter(bookId: 'b', chapterIndex: 0, title: '第10章 命运起点', url: 'https://m/10', isCached: false, cachedBytes: 0),
        Chapter(bookId: 'b', chapterIndex: 1, title: '第11章 神秘山谷', url: 'https://m/11', isCached: false, cachedBytes: 0),
        Chapter(bookId: 'b', chapterIndex: 2, title: '第14章 终焉降临', url: 'https://m/14', isCached: false, cachedBytes: 0),
      ];
      final report = ChapterGapDetector.detectFromTitles(current.map((e) => e.title).toList());
      // 错位源覆盖全2章且纯章号"第11章"无副标题 -> 锚点分必为 0
      final misaligned = SupplementCandidateSource(
        rule: _r('bad', '错位源'),
        latencyMs: 30,
        chapters: const [
          ParsedChapterEntry(index: 0, title: '第11章', url: 'https://bad/11'),
          ParsedChapterEntry(index: 1, title: '第12章 错书十二', url: 'https://bad/12'),
          ParsedChapterEntry(index: 2, title: '第13章 错书十三', url: 'https://bad/13'),
        ],
      );
      // 正规同书源锚点完全命中副标题，尽管只覆盖 1 章也必须优先采用其第12章
      final aligned = SupplementCandidateSource(
        rule: _r('good', '对齐源'),
        latencyMs: 180,
        chapters: const [
          ParsedChapterEntry(index: 0, title: '第11章 神秘山谷', url: 'https://good/11'),
          ParsedChapterEntry(index: 1, title: '第12章 正版十二', url: 'https://good/12'),
        ],
      );

      final plan = ChapterGapSupplementPlanner.plan(
        currentChapters: current,
        report: report,
        candidates: [misaligned, aligned],
      );
      expect(plan.mergedEntries[2].title, '第12章 正版十二');
      expect(plan.mergedEntries[2].supplementSourceId, 'good');
    });
  });

  group('并发安全、追更下标重映射与探活有界收敛', () {
    test('同源追更前插新章同步重映射在读进度、书签、批注与缓存；目录快照漂移安全中止补全', () async {
      final tmp = await Directory.systemTemp.createTemp('yw_conc_');
      addTearDown(() => tmp.delete(recursive: true));
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fileStore = ChapterFileStore(rootDirProvider: () async => tmp);
      final sourceRepo = SourceRepository(db: db, httpClient: AppHttpClient());
      final mainRule = _r('src_main', '主源');
      await db.into(db.bookSources).insert(
            BookSourcesCompanion.insert(
              id: mainRule.id, name: mainRule.name, baseUrl: mainRule.baseUrl, ruleJson: mainRule.toJsonString(),
            ),
          );

      final dm = DownloadManager(db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: _HangingStubCrawler());
      addTearDown(dm.dispose);
      final shelfRepo = ShelfRepository(db: db, fileStore: fileStore, downloadManager: dm);

      await shelfRepo.ensureBookWithChapters(
        bookId: 'b_shift', title: '密教家族到神国王朝', author: '冰镇可乐猫', coverUrl: '', intro: '',
        category: '', statusText: '连载', sourceId: 'src_main', bookUrl: 'https://src_main.test/b/1',
        tocUrl: 'https://src_main.test/b/1', putInShelf: true,
        chapters: const [
          ParsedChapterEntry(index: 0, title: '第1章 一', url: 'https://m/1'),
          ParsedChapterEntry(index: 1, title: '第2章 二', url: 'https://m/2'),
          ParsedChapterEntry(index: 2, title: '第4章 四', url: 'https://m/4'),
        ],
      );
      await db.updateReadingProgress(bookId: 'b_shift', chapterIndex: 2, chapterTitle: '第4章 四', charOffset: 333);
      await fileStore.writeChapter('b_shift', 2, '第四章正文');
      await db.markChapterCached(bookId: 'b_shift', chapterIndex: 2, isCached: true, cachedBytes: 15);
      await db.addBookmark(bookId: 'b_shift', chapterIndex: 2, chapterTitle: '第4章 四', charOffset: 88, excerpt: '摘录');
      await db.upsertAnnotation(bookId: 'b_shift', chapterIndex: 2, chapterTitle: '第4章 四', startOffset: 1, endOffset: 5, quote: '划线');

      final staleChapters = await db.getChaptersByBook('b_shift');
      final staleBook = (await db.getBookById('b_shift'))!;

      // 模拟同源追更：主源补齐第3章并新增第5章（导致第4章下标 2 -> 3）
      final checker = ShelfUpdateChecker(
        db: db, sourceRepo: sourceRepo, fileStore: fileStore, downloadManager: dm,
        crawler: _HangingStubCrawler(tocMap: {
          'src_main': const [
            ParsedChapterEntry(index: 0, title: '第1章 一', url: 'https://m/1'),
            ParsedChapterEntry(index: 1, title: '第2章 二', url: 'https://m/2'),
            ParsedChapterEntry(index: 2, title: '第3章 三', url: 'https://m/3'),
            ParsedChapterEntry(index: 3, title: '第4章 四', url: 'https://m/4'),
            ParsedChapterEntry(index: 4, title: '第5章 五', url: 'https://m/5'),
          ],
        }),
      );
      final checkRes = await checker.checkAll();
      expect(checkRes.updated, 1);

      final updatedBook = (await db.getBookById('b_shift'))!;
      expect(updatedBook.totalChapters, 5);
      expect(updatedBook.currentChapterIndex, 3);
      expect(updatedBook.currentChapterTitle, '第4章 四');
      expect(updatedBook.currentCharOffset, 333);
      expect(await fileStore.readChapter('b_shift', 3), '第四章正文');
      expect((await db.getBookmarksByBook('b_shift')).single.chapterIndex, 3);
      expect((await db.getBookAnnotations('b_shift')).single.chapterIndex, 3);

      // 此时拿过期快照尝试落库补全 -> 必须因目录快照漂移安全中止，绝不破坏已追更的 5 章目录与缓存
      final staleReport = ChapterGapDetector.detectFromTitles(staleChapters.map((e) => e.title).toList());
      final stalePlan = ChapterGapSupplementPlanner.plan(
        currentChapters: staleChapters,
        report: staleReport,
        candidates: [
          SupplementCandidateSource(
            rule: _r('sup', '副源'),
            latencyMs: 50,
            chapters: const [ParsedChapterEntry(index: 0, title: '第3章 补三', url: 'https://s/3')],
          ),
        ],
      );
      final conflict = await ChapterGapSupplementService.applySupplementPlan(
        db: db, fileStore: fileStore, downloadManager: dm,
        book: staleBook, currentChapters: staleChapters, plan: stalePlan,
      );
      expect(conflict.abortedByConflict, isTrue);
      expect((await db.getChaptersByBook('b_shift')).length, 5);
      expect(await fileStore.readChapter('b_shift', 3), '第四章正文');
    });

    test('探活预取消零发请求，且遇卡死慢源在超时后强制有界收敛并落库可用源', () async {
      final tmp = await Directory.systemTemp.createTemp('yw_timeout_');
      addTearDown(() => tmp.delete(recursive: true));
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fileStore = ChapterFileStore(rootDirProvider: () async => tmp);
      final sourceRepo = SourceRepository(db: db, httpClient: AppHttpClient());
      for (final r in [_r('main', '主'), _r('fast', '快源'), _r('hang', '卡死源')]) {
        await db.into(db.bookSources).insert(
              BookSourcesCompanion.insert(id: r.id, name: r.name, baseUrl: r.baseUrl, ruleJson: r.toJsonString()),
            );
      }
      final crawler = _HangingStubCrawler(
        hangSourceId: 'hang',
        tocMap: {
          'fast': const [
            ParsedChapterEntry(index: 0, title: '第2章 二', url: 'https://fast/2'),
            ParsedChapterEntry(index: 1, title: '第3章 快补三', url: 'https://fast/3'),
          ],
        },
      );
      final dm = DownloadManager(db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: crawler);
      addTearDown(dm.dispose);
      final shelfRepo = ShelfRepository(db: db, fileStore: fileStore, downloadManager: dm);
      final book = await shelfRepo.ensureBookWithChapters(
        bookId: 'b_to', title: '密教家族到神国王朝', author: '冰镇可乐猫', coverUrl: '', intro: '',
        category: '', statusText: '连载', sourceId: 'main', bookUrl: 'https://main.test/1', tocUrl: 'https://main.test/1',
        chapters: const [
          ParsedChapterEntry(index: 0, title: '第1章 一', url: 'https://m/1'),
          ParsedChapterEntry(index: 1, title: '第2章 二', url: 'https://m/2'),
          ParsedChapterEntry(index: 2, title: '第4章 四', url: 'https://m/4'),
        ],
      );
      final chs = await db.getChaptersByBook('b_to');

      // 1. 预取消绝不发出搜索请求
      final preCancelled = CancelToken()..cancel('pre');
      await ChapterGapSupplementService.supplementMissingChapters(
        db: db, fileStore: fileStore, downloadManager: dm, sourceRepo: sourceRepo, crawler: crawler,
        book: book, currentChapters: chs, cancelToken: preCancelled,
      );
      expect(crawler.searchCalls, 0);

      // 2. 存在卡死慢源时，快源满覆盖后在极短宽限内强制收敛并成功补齐
      final res = await ChapterGapSupplementService.supplementMissingChapters(
        db: db, fileStore: fileStore, downloadManager: dm, sourceRepo: sourceRepo, crawler: crawler,
        book: book, currentChapters: chs,
        probeHardTimeout: const Duration(milliseconds: 500),
        fullCoverageGrace: const Duration(milliseconds: 100),
      );
      expect(res.filledCount, 1);
      expect(res.updatedChapters[2].title, '第3章 快补三');
    });
  });

  testWidgets('ReaderCatalogSheet.show 退场动画期间关闭与外部控制器广播零 ValueNotifier 崩溃', (tester) async {
    final ctrl = ReaderGapSupplementController();
    addTearDown(ctrl.dispose);
    const chs = <Chapter>[
      Chapter(bookId: 'b', chapterIndex: 0, title: '第1章 一', url: 'https://m/1', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 1, title: '第2章 二', url: 'https://m/2', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 2, title: '第4章 四', url: 'https://m/4', isCached: false, cachedBytes: 0),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => ReaderCatalogSheet.show(
                  ctx, chapters: chs, currentChapterIndex: 0,
                  enableGapDetection: true, gapController: ctrl,
                  onSelectChapter: (_) {},
                ),
                child: const Text('打开目录'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开目录'));
    await tester.pumpAndSettle();
    expect(find.text('共 3 章'), findsOneWidget);

    // 立即点击第1章触发 Navigator.pop()，并在退场动画中途广播新目录更新
    await tester.tap(find.text('第1章 一'));
    await tester.pump(const Duration(milliseconds: 40));
    ctrl.publishApplied([
      ...chs,
      const Chapter(bookId: 'b', chapterIndex: 3, title: '第5章 五', url: 'https://m/5', isCached: false, cachedBytes: 0),
    ], 1);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
