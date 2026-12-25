import 'dart:async';
import 'package:dio/dio.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../download/download_manager.dart';
import '../../sources/data/source_repository.dart';
import '../../sources/domain/book_match_models.dart';
import '../../sources/domain/book_source_rule.dart';
import '../../sources/engine/source_crawler_service.dart';
import '../presentation/reader_source_match_helper.dart';
import 'chapter_gap_detector.dart';
import 'chapter_gap_supplement_applier.dart';
import 'chapter_gap_supplement_planner.dart';
import 'chinese_variant_converter.dart';

export 'chapter_gap_supplement_applier.dart';
export 'chapter_gap_supplement_planner.dart';

/// 多源智能缺章补全编排服务（并发探活 + 精确覆盖早停 + 有界超时收敛 + 串行事务落库）
class ChapterGapSupplementService {
  const ChapterGapSupplementService._();

  static const Duration _defaultProbeHardTimeout = Duration(seconds: 15);
  static const Duration _defaultFullCoverageGrace = Duration(milliseconds: 1200);
  static const Duration _cancelDrainGrace = Duration(milliseconds: 80);

  /// 便捷转发：解析单章真实书源 ID
  static String resolveEffectiveSourceId(Book book, Chapter chapter) =>
      ChapterGapSupplementPlanner.resolveEffectiveSourceId(book, chapter);

  /// 便捷转发：判断是否补全章
  static bool isSupplementChapter(Chapter chapter) =>
      ChapterGapSupplementPlanner.isSupplementChapter(chapter);

  static SupplementRunResult _emptyResult(
    Book book,
    List<Chapter> chapters,
    int remainingMissing,
  ) =>
      SupplementRunResult(
        filledCount: 0,
        remainingMissingCount: remainingMissing,
        usedSourceNames: const [],
        updatedBook: book,
        updatedChapters: chapters,
        newCurrentChapterIndex: book.currentChapterIndex,
        firstFilledIndex: null,
      );

  /// 一键探测其他可用书源并补齐本书目录缺失章节
  static Future<SupplementRunResult> supplementMissingChapters({
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required DownloadManager downloadManager,
    required SourceRepository sourceRepo,
    required SourceCrawlerService crawler,
    required Book book,
    required List<Chapter> currentChapters,
    CancelToken? cancelToken,
    void Function(String statusMessage)? onProgress,
    Future<void> Function()? onBeforeCommit,
    Duration probeHardTimeout = _defaultProbeHardTimeout,
    Duration fullCoverageGrace = _defaultFullCoverageGrace,
  }) async {
    if (book.sourceId == kLocalBookSourceId ||
        currentChapters.isEmpty ||
        (cancelToken?.isCancelled ?? false)) {
      return _emptyResult(book, currentChapters, 0);
    }

    final report = ChapterGapDetector.detectFromTitles(
      currentChapters.map((c) => c.title).toList(growable: false),
    );
    if (!report.hasGaps) {
      return _emptyResult(book, currentChapters, 0);
    }

    onProgress?.call('正在从其他书源查找缺失的 ${report.totalMissingCount} 章…');
    final allEnabled = await sourceRepo.getEnabledRules();
    if (cancelToken?.isCancelled ?? false) {
      return _emptyResult(book, currentChapters, report.totalMissingCount);
    }
    final otherRules = allEnabled
        .where((r) => r.id != book.sourceId && r.id != kLocalBookSourceId)
        .toList(growable: false);
    if (otherRules.isEmpty) {
      return _emptyResult(book, currentChapters, report.totalMissingCount);
    }

    final existingUrls = <String>{
      for (final ch in currentChapters)
        if (ch.url.trim().isNotEmpty) ch.url.trim(),
    };

    final candidates = await _probeCandidates(
      crawler: crawler,
      rules: otherRules,
      book: book,
      report: report,
      existingUrls: existingUrls,
      outerCancelToken: cancelToken,
      onProgress: onProgress,
      probeHardTimeout: probeHardTimeout,
      fullCoverageGrace: fullCoverageGrace,
    );
    if (cancelToken?.isCancelled ?? false) {
      return _emptyResult(book, currentChapters, report.totalMissingCount);
    }

    final plan = ChapterGapSupplementPlanner.plan(
      currentChapters: currentChapters,
      report: report,
      candidates: candidates,
    );
    if (!plan.hasChanges) {
      return _emptyResult(book, currentChapters, report.totalMissingCount);
    }

    onProgress?.call('正在合并 ${plan.filledCount} 个补全章节并同步缓存…');
    return applySupplementPlan(
      db: db,
      fileStore: fileStore,
      downloadManager: downloadManager,
      book: book,
      currentChapters: currentChapters,
      plan: plan,
      onBeforeCommit: onBeforeCommit,
    );
  }

  /// 并发探活同书候选源：支持预取消拦截、与 Planner 同口径覆盖早停及强制有界收敛
  static Future<List<SupplementCandidateSource>> _probeCandidates({
    required SourceCrawlerService crawler,
    required List<BookSourceRule> rules,
    required Book book,
    required ChapterGapReport report,
    required Set<String> existingUrls,
    CancelToken? outerCancelToken,
    void Function(String statusMessage)? onProgress,
    Duration probeHardTimeout = _defaultProbeHardTimeout,
    Duration fullCoverageGrace = _defaultFullCoverageGrace,
  }) async {
    if (outerCancelToken?.isCancelled ?? false) return const [];

    final probeToken = CancelToken();
    final streamDone = Completer<void>();
    var probingClosed = false;

    void stopProbing(String reason) {
      if (probingClosed) return;
      if (!probeToken.isCancelled) probeToken.cancel(reason);
      if (!streamDone.isCompleted) streamDone.complete();
    }

    outerCancelToken?.whenCancel.then((_) => stopProbing('已取消缺章补全'));
    final hardTimer = Timer(probeHardTimeout, () => stopProbing('缺章补全探活超时'));
    Timer? graceTimer;
    Timer? drainTimer;

    final targetTitleKey = SourceSearchHit.normalizeBookKey(book.title);
    final targetAuthorKey = SourceSearchHit.normalizeBookKey(book.author);
    final targetAnon = SourceSearchHit.isPlaceholderAuthor(book.author);
    final searchKeyword = ChineseVariantConverter.convert(
      book.title,
      ChineseVariantMode.simplified,
    );

    final ruleMap = {for (final r in rules) r.id: r};
    final attempted = <String>{};
    final matchedSourceIds = <String>{};
    final candidates = <SupplementCandidateSource>[];
    final detailTasks = <Future<void>>[];
    final coveredNumbers = <int>{};

    void maybeScheduleEarlyStop() {
      if (graceTimer != null || probeToken.isCancelled) return;
      if (coveredNumbers.length >= report.missingNumbers.length) {
        graceTimer = Timer(fullCoverageGrace, () => stopProbing('已找到全部缺失章节'));
      }
    }

    final sub = crawler
        .searchStream(rules, searchKeyword, cancelToken: probeToken)
        .listen(
      (hit) {
        if (probeToken.isCancelled || (outerCancelToken?.isCancelled ?? false)) {
          return;
        }
        if (!ReaderSourceMatchHelper.isSearchHitCandidate(
          hit: hit,
          targetTitleKey: targetTitleKey,
          targetAuthorKey: targetAuthorKey,
          targetAnon: targetAnon,
        )) {
          return;
        }
        if (matchedSourceIds.contains(hit.sourceId)) return;
        if (!attempted.add('${hit.sourceId}|${hit.bookUrl}')) return;
        final rule = ruleMap[hit.sourceId];
        if (rule == null) return;

        final task = crawler
            .fetchBookDetailAndToc(rule, hit.bookUrl, cancelToken: probeToken)
            .then((res) {
          if (probingClosed ||
              (outerCancelToken?.isCancelled ?? false) ||
              res.chapters.isEmpty) {
            return;
          }
          if (!ReaderSourceMatchHelper.matchesDetailAuthor(
            detailAuthor: res.detail.author,
            targetAuthorKey: targetAuthorKey,
            targetAnon: targetAnon,
          )) {
            return;
          }
          if (!matchedSourceIds.add(rule.id)) return;
          candidates.add(
            SupplementCandidateSource(
              rule: rule,
              chapters: res.chapters,
              latencyMs: res.latencyMs,
            ),
          );
          final idxMap = ChapterGapDetector.buildNumberIndex(
            res.chapters.map((c) => c.title).toList(growable: false),
            preferredUnit: report.primaryUnit,
          );
          for (final n in report.missingNumbers) {
            final idx = idxMap[n];
            if (idx == null) continue;
            final cleanUrl = res.chapters[idx].url.trim();
            if (cleanUrl.isNotEmpty && !existingUrls.contains(cleanUrl)) {
              coveredNumbers.add(n);
            }
          }
          onProgress?.call(
            '已探活 ${candidates.length} 个可用源（可补 ${coveredNumbers.length}/${report.totalMissingCount} 章）…',
          );
          maybeScheduleEarlyStop();
        }).catchError((_) {});
        detailTasks.add(task);
      },
      onDone: () {
        if (!streamDone.isCompleted) streamDone.complete();
      },
      onError: (_) {
        if (!streamDone.isCompleted) streamDone.complete();
      },
    );

    try {
      await streamDone.future;
      if (detailTasks.isNotEmpty) {
        final allDetails = Future.wait(detailTasks);
        final drainGate = Completer<void>();
        void armDrainTimer() {
          if (probingClosed || drainTimer != null || drainGate.isCompleted) {
            return;
          }
          drainTimer = Timer(_cancelDrainGrace, () {
            if (!drainGate.isCompleted) drainGate.complete();
          });
        }

        if (probeToken.isCancelled) {
          armDrainTimer();
        } else {
          probeToken.whenCancel.then((_) => armDrainTimer());
        }
        await Future.any<void>([allDetails, drainGate.future]);
      }
    } finally {
      probingClosed = true;
      hardTimer.cancel();
      graceTimer?.cancel();
      drainTimer?.cancel();
      await sub.cancel();
    }
    return List<SupplementCandidateSource>.unmodifiable(candidates);
  }

  /// 转发至事务落库执行器
  static Future<SupplementRunResult> applySupplementPlan({
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required DownloadManager downloadManager,
    required Book book,
    required List<Chapter> currentChapters,
    required SupplementPlan plan,
    Future<void> Function()? onBeforeCommit,
  }) =>
      ChapterGapSupplementApplier.apply(
        db: db,
        fileStore: fileStore,
        downloadManager: downloadManager,
        book: book,
        currentChapters: currentChapters,
        plan: plan,
        onBeforeCommit: onBeforeCommit,
      );
}
