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
import 'package:yuewei_reader/features/reader/domain/chapter_gap_detector.dart';
import 'package:yuewei_reader/features/reader/domain/chapter_gap_supplement_service.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';

BookSourceRule _makeRule(String id, String name) => BookSourceRule(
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

class _NoopCrawler extends SourceCrawlerService {
  _NoopCrawler() : super(httpClient: AppHttpClient());

  @override
  Future<List<String>> fetchChapterParagraphs(
    BookSourceRule rule,
    String chapterUrl, {
    String? chapterTitle,
    CancelToken? cancelToken,
  }) async => const [];
}

Future<void> _seedBook(
  AppDatabase db,
  String bookId,
  String sourceId,
  List<({String title, String url, bool cached, String? supId})> items, {
  int curIdx = 0,
  int curOffset = 0,
}) async {
  await db.upsertBook(
    BooksCompanion.insert(
      id: bookId,
      title: '密教家族到神国王朝',
      cleanTitle: '密教家族到神国王朝',
      author: const drift.Value('冰镇可乐猫'),
      sourceId: sourceId,
      bookUrl: 'https://$sourceId.test/book/1',
      totalChapters: drift.Value(items.length),
      currentChapterIndex: drift.Value(curIdx),
      currentChapterTitle: drift.Value(items[curIdx].title),
      currentCharOffset: drift.Value(curOffset),
      isInShelf: const drift.Value(true),
      updatedAt: DateTime.now(),
    ),
  );
  await db.replaceBookChapters(bookId, [
    for (var i = 0; i < items.length; i++)
      ChaptersCompanion.insert(
        bookId: bookId,
        chapterIndex: i,
        title: items[i].title,
        url: items[i].url,
        isCached: drift.Value(items[i].cached),
        cachedBytes: drift.Value(items[i].cached ? 128 : 0),
        supplementSourceId: drift.Value(items[i].supId),
      ),
  ]);
}

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('ChapterGapDetector 智能缺章检测', () {
    test('精准检出类似 3Q读书网 漏采的 280~283 / 285~288 / 294 连续断层', () {
      final titles = <String>[
        for (var n = 278; n <= 279; n++) '第$n章 前置剧情',
        '第二百八十四章 命运轨迹“梦幻之人”',
        for (var n = 289; n <= 293; n++) '第$n章 中段推进',
        '第295章 纳西尔市的诞生！',
      ];
      final report = ChapterGapDetector.detectFromTitles(titles);
      expect(report.hasGaps, isTrue);
      expect(report.totalMissingCount, 9);
      expect(report.missingNumbers, {280, 281, 282, 283, 285, 286, 287, 288, 294});
      expect(report.gaps.length, 3);
      expect(report.gapAfterIndex[1]?.formatRange(), '280~283');
      expect(report.gapAfterIndex[2]?.formatRange(), '285~288');
      expect(report.gapAfterIndex[7]?.formatRange(), '294');
      expect(report.formatPreview(), '280~283、285~288、294');
    });

    test('抗误报：过滤番外/感言/上中下拆分/多卷重置/孤立错号/大跨度跳号', () {
      final titles = <String>[
        '序章 黎明之前',
        '第一章 启程（上）',
        '第一章 启程（下）',
        '第二章 试炼',
        '上架感言',
        '第三章 突变',
        '第1000章 作者笔误写错号',
        '第四章 回归正轨',
        '番外 第一章 日常',
        '第五章 卷末决战',
        '第二卷 第一章 新篇开端',
        '第二卷 第二章 远航',
        '第200章 超大跨度不误报',
      ];
      final report = ChapterGapDetector.detectFromTitles(titles);
      expect(report.hasGaps, isFalse);
      expect(report.totalMissingCount, 0);
    });

    test('精准放行带（求月票！）等后缀及数字点号前缀 95.第95章，绝不误报缺章', () {
      final titles = <String>[
        '第83章 受血之人（求月票！）',
        '第84章 短刀兄弟会（感谢盟主打赏！求月票！',
        '第86章 第三阶梯“神秘学者”（求首订！求月票！）',
        '第87章 新能力（第二更！）',
        '第88章 私下聚会',
        '第89章 男爵家族',
        '第90章 文明和野蛮',
        '第91章 希望（求月票！）',
        '第92章 抓捕（求月票！）',
        '第93章 指路（求月票！）',
        '第94章 投诚（求月票！）',
        '95.第95章 上山（求月票！）',
        '第96章 紫红之石',
      ];
      final report = ChapterGapDetector.detectFromTitles(titles);
      expect(report.totalMissingCount, 1);
      expect(report.missingNumbers, {85});
      expect(report.formatPreview(includeUnit: true), '85 章');
    });
  });

  group('多源补全规划与事务落库安全迁移', () {
    test('多源择优拼齐：主源零破坏，不足部分由次优源接力补全', () {
      final current = <Chapter>[
        const Chapter(bookId: 'b1', chapterIndex: 0, title: '第1章 起', url: 'https://m/1', isCached: true, cachedBytes: 50),
        const Chapter(bookId: 'b1', chapterIndex: 1, title: '第2章 承', url: 'https://m/2', isCached: false, cachedBytes: 0),
        const Chapter(bookId: 'b1', chapterIndex: 2, title: '第5章 合', url: 'https://m/5', isCached: true, cachedBytes: 90),
      ];
      final report = ChapterGapDetector.detectFromTitles(current.map((e) => e.title).toList());
      final srcA = SupplementCandidateSource(
        rule: _makeRule('src_a', '全本源A'),
        latencyMs: 120,
        chapters: const [
          ParsedChapterEntry(index: 0, title: '第2章 承', url: 'https://a/2'),
          ParsedChapterEntry(index: 1, title: '第三章 补A', url: 'https://a/3'),
        ],
      );
      final srcB = SupplementCandidateSource(
        rule: _makeRule('src_b', '全本源B'),
        latencyMs: 260,
        chapters: const [
          ParsedChapterEntry(index: 0, title: '第4章 补B', url: 'https://b/4'),
        ],
      );

      final plan = ChapterGapSupplementPlanner.plan(
        currentChapters: current,
        report: report,
        candidates: [srcB, srcA],
      );
      expect(plan.filledCount, 2);
      expect(plan.remainingMissingCount, 0);
      expect(plan.usedSourceNames, ['全本源A', '全本源B']);
      expect(plan.mergedEntries.map((e) => e.title).toList(), [
        '第1章 起',
        '第2章 承',
        '第三章 补A',
        '第4章 补B',
        '第5章 合',
      ]);
      expect(plan.mergedEntries[2].supplementSourceId, 'src_a');
      expect(plan.mergedEntries[3].supplementSourceId, 'src_b');
      expect(plan.mergedEntries[4].url, 'https://m/5');
      expect(plan.mergedEntries[4].supplementSourceId, isNull);
    });

    test('落库迁移磁盘缓存与书签/批注/在读进度，且并发换源自动安全中止', () async {
      final tmp = await Directory.systemTemp.createTemp('yw_gap_test_');
      addTearDown(() => tmp.delete(recursive: true));
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fileStore = ChapterFileStore(rootDirProvider: () async => tmp);
      final sourceRepo = SourceRepository(db: db, httpClient: AppHttpClient());
      final dm = DownloadManager(
        db: db,
        fileStore: fileStore,
        sourceRepo: sourceRepo,
        crawler: _NoopCrawler(),
      );
      addTearDown(dm.dispose);

      await _seedBook(
        db,
        'b_gap',
        'main_src',
        const [
          (title: '第1章 开端', url: 'https://m/1', cached: true, supId: null),
          (title: '第2章 伏笔', url: 'https://m/2', cached: false, supId: null),
          (title: '第5章 转折', url: 'https://m/5', cached: true, supId: null),
        ],
        curIdx: 2,
        curOffset: 420,
      );
      await fileStore.writeChapter('b_gap', 0, '主源第1章正文');
      await fileStore.writeChapter('b_gap', 2, '主源第5章正文');
      // 模拟残留孤立脏文件落在将被新补章占用的 3.txt 下标
      await fileStore.writeChapter('b_gap', 3, '旧孤立脏正文');
      await db.addBookmark(
        bookId: 'b_gap',
        chapterIndex: 2,
        chapterTitle: '第5章 转折',
        charOffset: 100,
        excerpt: '转折摘录',
      );
      await db.upsertAnnotation(
        bookId: 'b_gap',
        chapterIndex: 2,
        chapterTitle: '第5章 转折',
        startOffset: 5,
        endOffset: 15,
        quote: '关键句',
      );

      final book = (await db.getBookById('b_gap'))!;
      final oldChapters = await db.getChaptersByBook('b_gap');
      final report = ChapterGapDetector.detectFromTitles(oldChapters.map((e) => e.title).toList());
      final plan = ChapterGapSupplementPlanner.plan(
        currentChapters: oldChapters,
        report: report,
        candidates: [
          SupplementCandidateSource(
            rule: _makeRule('sup_src', '夜天连看'),
            latencyMs: 90,
            chapters: const [
              ParsedChapterEntry(index: 0, title: '第3章 补三', url: 'https://s/3'),
              ParsedChapterEntry(index: 1, title: '第4章 补四', url: 'https://s/4'),
            ],
          ),
        ],
      );

      final res = await ChapterGapSupplementService.applySupplementPlan(
        db: db,
        fileStore: fileStore,
        downloadManager: dm,
        book: book,
        currentChapters: oldChapters,
        plan: plan,
      );

      expect(res.abortedByConflict, isFalse);
      expect(res.filledCount, 2);
      expect(res.newCurrentChapterIndex, 4);
      expect(res.updatedBook!.totalChapters, 5);
      expect(res.updatedBook!.currentChapterIndex, 4);
      expect(res.updatedBook!.currentCharOffset, 420);
      expect(await fileStore.readChapter('b_gap', 4), '主源第5章正文');
      expect(await fileStore.readChapter('b_gap', 3), isNull);
      expect((await db.getBookmarksByBook('b_gap')).single.chapterIndex, 4);
      expect((await db.getBookAnnotations('b_gap')).single.chapterIndex, 4);

      // 验证并发换源冲突安全中止：传入过期 book 快照不覆盖新源
      await (db.update(db.books)..where((t) => t.id.equals('b_gap'))).write(
        const BooksCompanion(sourceId: drift.Value('other_main')),
      );
      final conflictRes = await ChapterGapSupplementService.applySupplementPlan(
        db: db,
        fileStore: fileStore,
        downloadManager: dm,
        book: book,
        currentChapters: oldChapters,
        plan: plan,
      );
      expect(conflictRes.abortedByConflict, isTrue);
      expect(conflictRes.filledCount, 0);
    });
  });
}
