import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../tts/tts_controller.dart';
import '../domain/chapter_gap_detector.dart';
import '../domain/chapter_gap_supplement_service.dart';
import '../engine/page_models.dart';
import 'reader_catalog_gap_banner.dart';
import 'reader_session_controller.dart';

/// 缺章补全轻量状态控制器（运行态、进度、跨入口同步、O(1) 签名缓存与生命周期取消）
class ReaderGapSupplementController extends ChangeNotifier {
  CancelToken? _activeToken;
  final Set<int> _dismissedGapKeys = <int>{};
  bool _running = false;
  String _progressText = '';
  bool _disposed = false;

  // O(1) 目录报告缓存签名（防可变列表原地修改命中过期缓存）
  List<Chapter>? _cachedChapters;
  String? _cachedBookId;
  String? _cachedSourceId;
  int _cachedLen = -1;
  int? _cachedFirstIdx;
  String? _cachedFirstTitle;
  int? _cachedLastIdx;
  String? _cachedLastTitle;
  ChapterGapReport _cachedReport = ChapterGapReport.empty;

  int _appliedSeq = 0;
  List<Chapter>? _appliedChapters;
  int? _appliedCurrentIndex;

  bool get running => _running;
  String get progressText => _progressText;
  Set<int> get dismissedGapKeys => _dismissedGapKeys;
  int get appliedSeq => _appliedSeq;
  List<Chapter>? get appliedChapters => _appliedChapters;
  int? get appliedCurrentIndex => _appliedCurrentIndex;

  /// O(1) 缓存缺章检测报告，含长度与首尾章签名核验，避免高频翻页 build 重复扫描
  ChapterGapReport reportFor(Book? book, List<Chapter> chapters) {
    final bid = book?.id;
    final sid = book?.sourceId;
    final len = chapters.length;
    final fIdx = len > 0 ? chapters.first.chapterIndex : null;
    final fTitle = len > 0 ? chapters.first.title : null;
    final lIdx = len > 0 ? chapters.last.chapterIndex : null;
    final lTitle = len > 0 ? chapters.last.title : null;
    if (identical(_cachedChapters, chapters) &&
        _cachedBookId == bid &&
        _cachedSourceId == sid &&
        _cachedLen == len &&
        _cachedFirstIdx == fIdx &&
        _cachedFirstTitle == fTitle &&
        _cachedLastIdx == lIdx &&
        _cachedLastTitle == lTitle) {
      return _cachedReport;
    }
    _cachedChapters = chapters;
    _cachedBookId = bid;
    _cachedSourceId = sid;
    _cachedLen = len;
    _cachedFirstIdx = fIdx;
    _cachedFirstTitle = fTitle;
    _cachedLastIdx = lIdx;
    _cachedLastTitle = lTitle;
    _cachedReport = ReaderGapSupplementHelper.detectForBook(book, chapters);
    return _cachedReport;
  }

  void dismissGap(int afterListIndex) {
    if (_dismissedGapKeys.add(afterListIndex) && !_disposed) {
      notifyListeners();
    }
  }

  void resetDismissed() {
    if (_dismissedGapKeys.isNotEmpty) {
      _dismissedGapKeys.clear();
      if (!_disposed) notifyListeners();
    }
  }

  /// 主动取消在途补全请求（如用户切换书源时调用）
  void cancelActive([String reason = '已切换书源']) {
    final t = _activeToken;
    if (t != null && !t.isCancelled) t.cancel(reason);
  }

  /// 广播补全完成后的最新目录快照，供已打开的目录抽屉跨入口实时同步
  void publishApplied(List<Chapter> chapters, int currentChapterIndex) {
    _appliedSeq++;
    _appliedChapters = chapters;
    _appliedCurrentIndex = currentChapterIndex;
    if (!_disposed) notifyListeners();
  }

  /// 执行一键缺章补全（防重入 + 自动跟随生命周期取消）
  Future<SupplementRunResult?> run({
    required WidgetRef ref,
    required Book book,
    required List<Chapter> currentChapters,
    void Function(String msg)? onProgress,
    Future<void> Function()? onBeforeCommit,
  }) async {
    if (_running || _disposed) return null;
    final token = CancelToken();
    _activeToken = token;
    _running = true;
    _progressText = '正在探活其他可用书源…';
    notifyListeners();
    onProgress?.call(_progressText);
    try {
      return await ReaderGapSupplementHelper.runSupplement(
        ref: ref,
        book: book,
        currentChapters: currentChapters,
        cancelToken: token,
        onBeforeCommit: onBeforeCommit,
        onProgress: (msg) {
          if (_disposed || token.isCancelled) return;
          _progressText = msg;
          notifyListeners();
          onProgress?.call(msg);
        },
      );
    } finally {
      if (identical(_activeToken, token)) _activeToken = null;
      _running = false;
      _progressText = '';
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    cancelActive('页面已关闭');
    _activeToken = null;
    super.dispose();
  }
}

/// 多源缺章一键补全 UI 协调助手（供阅读器、目录抽屉与书籍详情页复用）
class ReaderGapSupplementHelper {
  const ReaderGapSupplementHelper._();

  static ChapterGapReport detectForBook(Book? book, List<Chapter> chapters) {
    if (book == null ||
        book.sourceId == kLocalBookSourceId ||
        chapters.length < 3) {
      return ChapterGapReport.empty;
    }
    return ChapterGapDetector.detectFromTitles(
      chapters.map((c) => c.title).toList(growable: false),
    );
  }

  static ({ChapterGap gap, bool isAfterGap})? findNearbyGap(
    ChapterGapReport report,
    int currentListIndex,
  ) {
    if (!report.hasGaps || currentListIndex < 0) return null;
    final rightAfter = report.gapAfterIndex[currentListIndex];
    if (rightAfter != null) return (gap: rightAfter, isAfterGap: false);
    for (final g in report.gaps) {
      if (g.beforeListIndex == currentListIndex) {
        return (gap: g, isAfterGap: true);
      }
    }
    return null;
  }

  static Future<void> _stopTtsIfForBook(WidgetRef ref, String bookId) async {
    final tts = ref.read(ttsControllerProvider);
    if (tts.isActive && tts.bookId == bookId) {
      await ref.read(ttsControllerProvider.notifier).stop();
    }
  }

  static Future<SupplementRunResult> runSupplement({
    required WidgetRef ref,
    required Book book,
    required List<Chapter> currentChapters,
    CancelToken? cancelToken,
    void Function(String message)? onProgress,
    Future<void> Function()? onBeforeCommit,
  }) {
    return ChapterGapSupplementService.supplementMissingChapters(
      db: ref.read(appDatabaseProvider),
      fileStore: ref.read(chapterFileStoreProvider),
      downloadManager: ref.read(downloadManagerProvider),
      sourceRepo: ref.read(sourceRepositoryProvider),
      crawler: ref.read(crawlerServiceProvider),
      book: book,
      currentChapters: currentChapters,
      cancelToken: cancelToken,
      onProgress: onProgress,
      onBeforeCommit: onBeforeCommit,
    );
  }

  static String formatResultToast(SupplementRunResult res) {
    if (res.abortedByConflict) return '书源或目录已更新，本次补全已自动取消';
    if (res.filledCount <= 0) {
      return '其他已启用书源暂未找到缺失章节，可尝试在书源管理启用更多源';
    }
    final srcLabel = res.usedSourceNames.isEmpty
        ? '其他书源'
        : res.usedSourceNames.take(2).join('、');
    final tail = res.remainingMissingCount > 0
        ? '（仍有 ${res.remainingMissingCount} 章未找到）'
        : '';
    return '已从「$srcLabel」补全 ${res.filledCount} 章$tail';
  }

  static void showResultToast(BuildContext context, SupplementRunResult res) {
    if (!context.mounted) return;
    AppFeedback.showToast(context, formatResultToast(res));
  }

  static Widget? buildReaderMenuBanner({
    required ChapterGapReport report,
    required int currentListIndex,
    required ReaderGapSupplementController controller,
    required ReaderPaperTheme paper,
    required double topSafe,
    required VoidCallback onSupplement,
  }) {
    final nearby = findNearbyGap(report, currentListIndex);
    if (nearby == null) return null;
    final key = nearby.gap.afterListIndex;
    if (!controller.running && controller.dismissedGapKeys.contains(key)) {
      return null;
    }
    return ReaderGapMenuBanner(
      paper: paper,
      topSafe: topSafe,
      report: report,
      nearbyGap: nearby.gap,
      isAfterGap: nearby.isAfterGap,
      running: controller.running,
      progressText: controller.progressText,
      onSupplement: onSupplement,
      onDismiss: () => controller.dismissGap(key),
    );
  }

  /// 阅读器内执行一键补全闭环：落库前停同书 TTS → 多源补全 → 按最新进度偏移无感重载
  static Future<({List<Chapter> chapters, int currentChapterIndex})?>
      runForReader({
    required BuildContext context,
    required WidgetRef ref,
    required ReaderGapSupplementController controller,
    required ReaderSessionController session,
    required VoidCallback onClearPictureCache,
    void Function(String msg)? onProgress,
  }) async {
    final book = session.book;
    if (book == null || session.chapters.isEmpty) return null;
    final res = await controller.run(
      ref: ref,
      book: book,
      currentChapters: session.chapters,
      onProgress: onProgress,
      onBeforeCommit: () => _stopTtsIfForBook(ref, book.id),
    );
    if (res == null || !context.mounted) return null;
    if (res.filledCount > 0 && res.updatedBook != null) {
      final liveOffset = res.updatedBook!.currentCharOffset;
      session.loader.invalidateBook(book.id);
      session.window.clear();
      onClearPictureCache();
      session.updateSourceData(res.updatedBook, res.updatedChapters);
      controller.resetDismissed();
      controller.publishApplied(res.updatedChapters, res.newCurrentChapterIndex);
      await session.loadChapter(
        res.newCurrentChapterIndex,
        charOffset: liveOffset,
      );
    }
    if (context.mounted) showResultToast(context, res);
    if (res.filledCount <= 0) return null;
    return (
      chapters: res.updatedChapters,
      currentChapterIndex: res.newCurrentChapterIndex,
    );
  }

  /// 为书籍详情页构建响应式缺章补全横幅（复用 reportFor 缓存并在落库前停后台同书 TTS）
  static Widget? buildDetailGapBanner({
    required BuildContext context,
    required WidgetRef ref,
    required Book book,
    required List<Chapter> chapters,
    required ReaderGapSupplementController controller,
    required void Function(Book updatedBook, List<Chapter> updatedChapters)
        onApplied,
  }) {
    final report = controller.reportFor(book, chapters);
    if (!report.hasGaps && !controller.running) return null;
    return AnimatedBuilder(
      animation: controller,
      builder: (ctx, _) => CatalogGapBanner(
        report: report,
        running: controller.running,
        progressText: controller.progressText,
        margin: const EdgeInsets.only(bottom: SoftSpacing.xs),
        onSupplement: () async {
          final res = await controller.run(
            ref: ref,
            book: book,
            currentChapters: chapters,
            onBeforeCommit: () => _stopTtsIfForBook(ref, book.id),
          );
          if (res == null || !ctx.mounted) return;
          if (res.filledCount > 0 && res.updatedBook != null) {
            onApplied(res.updatedBook!, res.updatedChapters);
          }
          if (ctx.mounted) showResultToast(ctx, res);
        },
      ),
    );
  }
}
