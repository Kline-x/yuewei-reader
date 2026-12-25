import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/book_storage_lock.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../download/download_manager.dart';
import '../../reader/domain/chapter_gap_supplement_planner.dart';
import '../../sources/data/source_repository.dart';
import '../../sources/engine/source_crawler_service.dart';
import 'chapter_cache_migrator.dart';

const String kPrefAutoUpdateEnabled = 'auto_update_enabled';
const String kPrefAutoUpdateIntervalHours = 'auto_update_interval_hours';
const String kPrefAutoPrecacheWifiOnly = 'auto_precache_wifi_only';
const String kPrefAutoUpdateLastRunMs = 'auto_update_last_run_ms';
const List<int> kAutoUpdateIntervalOptions = [6, 12, 24];
const int kAutoPrecacheLatestChapterCount = 3;

enum ShelfAutoUpdateOutcome { completed, skippedDisabled, skippedCooldown, cancelled }

/// 自动追更执行汇总结果
@immutable
class ShelfAutoUpdateRunResult {
  const ShelfAutoUpdateRunResult({
    required this.outcome,
    this.checked = 0,
    this.updated = 0,
    this.precachedBooks = 0,
    this.skippedPrecacheNonWifi = false,
  });

  final ShelfAutoUpdateOutcome outcome;
  final int checked;
  final int updated;
  final int precachedBooks;
  final bool skippedPrecacheNonWifi;
}

/// 自动追更配置与运行状态快照
@immutable
class ShelfAutoUpdateState {
  const ShelfAutoUpdateState({
    this.enabled = true,
    this.intervalHours = 6,
    this.wifiOnlyPrecache = true,
    this.lastRunMs,
    this.isRunning = false,
  });

  final bool enabled;
  final int intervalHours;
  final bool wifiOnlyPrecache;
  final int? lastRunMs;
  final bool isRunning;

  ShelfAutoUpdateState copyWith({
    bool? enabled,
    int? intervalHours,
    bool? wifiOnlyPrecache,
    int? lastRunMs,
    bool? isRunning,
  }) =>
      ShelfAutoUpdateState(
        enabled: enabled ?? this.enabled,
        intervalHours: intervalHours ?? this.intervalHours,
        wifiOnlyPrecache: wifiOnlyPrecache ?? this.wifiOnlyPrecache,
        lastRunMs: lastRunMs ?? this.lastRunMs,
        isRunning: isRunning ?? this.isRunning,
      );

  /// 格式化上次自动追更相对时间文案
  String formatLastRunLabel({DateTime? now}) {
    final ms = lastRunMs;
    if (ms == null || ms <= 0) return '尚未检查';
    final diff = (now ?? DateTime.now())
        .difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    return '${diff.inDays} 天前';
  }
}

/// 单本在线书追更命中明细（供冷启动预缓等下游调度消费）
@immutable
class ShelfBookUpdateHit {
  const ShelfBookUpdateHit({
    required this.bookId,
    required this.title,
    required this.totalChapters,
  });

  final String bookId;
  final String title;
  final int totalChapters;
}

/// 书架追更批量核查结果汇总
@immutable
class ShelfCheckResult {
  const ShelfCheckResult({
    required this.checked,
    required this.updated,
    required this.updatedBooks,
  });

  final int checked;
  final int updated;
  final List<ShelfBookUpdateHit> updatedBooks;
}

/// 书架在线连载追更批量核查器（自动跳过本地藏书，并发度 ≤ 4，≤ 200 行）
class ShelfUpdateChecker {
  ShelfUpdateChecker({
    required this.db,
    required this.sourceRepo,
    required this.crawler,
    ChapterFileStore? fileStore,
    this.downloadManager,
    this.maxConcurrency = 4,
  })  : _fileStore = fileStore ?? ChapterFileStore(),
        assert(maxConcurrency >= 1 && maxConcurrency <= 4);

  final AppDatabase db;
  final SourceRepository sourceRepo;
  final SourceCrawlerService crawler;
  final ChapterFileStore _fileStore;
  final DownloadManager? downloadManager;
  final int maxConcurrency;

  /// 批量检查书架在线书更新并保留原有阅读进度与已缓存章节标记
  Future<({int checked, int updated})> checkAll() async {
    final res = await checkAllDetailed();
    return (checked: res.checked, updated: res.updated);
  }

  /// 批量检查书架在线连载书并返回具体更新书籍清单（置顶书籍优先核查）
  Future<ShelfCheckResult> checkAllDetailed({
    bool skipDisabledSources = false,
    bool prioritizePinned = true,
    CancelToken? cancelToken,
  }) async {
    final shelfBooks = await db.getShelfBooks();
    final targets = shelfBooks
        .where(
          (b) =>
              b.sourceId != kLocalBookSourceId &&
              b.bookUrl.trim().isNotEmpty,
        )
        .toList();
    if (targets.isEmpty) {
      return const ShelfCheckResult(checked: 0, updated: 0, updatedBooks: []);
    }

    if (prioritizePinned) {
      targets.sort((a, b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
        return 0;
      });
    }

    final workerCount =
        targets.length < maxConcurrency ? targets.length : maxConcurrency;
    var cursor = 0;
    var checked = 0;
    var updated = 0;
    final hits = <ShelfBookUpdateHit>[];

    Future<void> runWorker() async {
      while (true) {
        if (cancelToken?.isCancelled ?? false) return;
        final idx = cursor++;
        if (idx >= targets.length) return;
        final res = await _checkSingle(
          targets[idx],
          skipDisabledSources: skipDisabledSources,
          cancelToken: cancelToken,
        );
        if (res.checked) checked++;
        if (res.hit != null) {
          updated++;
          hits.add(res.hit!);
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => runWorker()));
    return ShelfCheckResult(
      checked: checked,
      updated: updated,
      updatedBooks: List.unmodifiable(hits),
    );
  }

  Future<({bool checked, ShelfBookUpdateHit? hit})> _checkSingle(
    Book book, {
    required bool skipDisabledSources,
    CancelToken? cancelToken,
  }) async {
    try {
      if (cancelToken?.isCancelled ?? false) {
        return (checked: false, hit: null);
      }
      final rule = await sourceRepo.getRuleById(book.sourceId);
      if (rule == null || (skipDisabledSources && !rule.enabled)) {
        return (checked: false, hit: null);
      }

      final fetched = await crawler.fetchBookDetailAndToc(
        rule,
        book.bookUrl,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled ?? false) {
        return (checked: false, hit: null);
      }
      final newChapters = fetched.chapters;
      if (newChapters.isEmpty) return (checked: true, hit: null);

      final cleanedLatest = SourceCrawlerService.sanitizeLatestChapter(
        fetched.detail.latestChapter,
      );
      final resolvedLatest = cleanedLatest.isNotEmpty
          ? cleanedLatest
          : newChapters.last.title.trim();
      final resolvedTime = SourceCrawlerService.sanitizeUpdateTime(
        fetched.detail.lastUpdateTime,
      );

      if (cancelToken?.isCancelled ?? false) {
        return (checked: false, hit: null);
      }

      // 进入单书串行锁：所有取消拦截均在动磁盘之前完成，一旦开始迁移磁盘即原子落库绝不半途撕裂
      return await BookStorageLock.run(book.id, () async {
        if (cancelToken?.isCancelled ?? false) {
          return (checked: false, hit: null);
        }
        final liveBook = await db.getBookById(book.id);
        if (liveBook == null ||
            liveBook.sourceId != book.sourceId ||
            liveBook.bookUrl != book.bookUrl) {
          return (checked: false, hit: null);
        }

        final oldChapters = await db.getChaptersByBook(book.id);
        final oldPrimaryCount = oldChapters
            .where((c) => !ChapterGapSupplementPlanner.isSupplementChapter(c))
            .length;
        final hasNewCount = newChapters.length > oldPrimaryCount;
        final latestChanged = resolvedLatest.isNotEmpty &&
            resolvedLatest != liveBook.latestChapterTitle.trim();
        final timeChanged = resolvedTime.isNotEmpty &&
            resolvedTime != liveBook.lastUpdateTime.trim();

        if (!hasNewCount && !latestChanged && !timeChanged) {
          return (checked: true, hit: null);
        }

        downloadManager?.cancelDownload(book.id);
        final refresh = await ChapterCacheMigrator.prepareMergedRefresh(
          bookId: book.id,
          oldChapters: oldChapters,
          newChapters: newChapters,
          fileStore: _fileStore,
        );

        await db.transaction(() async {
          await (db.delete(db.chapters)..where((t) => t.bookId.equals(book.id)))
              .go();
          if (refresh.rows.isNotEmpty) {
            await db.batch((b) {
              b.insertAll(
                db.chapters,
                refresh.rows,
                mode: InsertMode.insertOrReplace,
              );
            });
          }
          await (db.update(db.books)..where((t) => t.id.equals(book.id))).write(
            BooksCompanion(
              totalChapters: Value(refresh.rows.length),
              latestChapterTitle: resolvedLatest.isNotEmpty
                  ? Value(resolvedLatest)
                  : const Value.absent(),
              lastUpdateTime: resolvedTime.isNotEmpty
                  ? Value(resolvedTime)
                  : const Value.absent(),
              hasUnreadUpdate: const Value(true),
              updatedAt: Value(DateTime.now()),
            ),
          );
          await ChapterCacheMigrator.remapProgressAndAnnotationsInTx(
            db: db,
            bookId: book.id,
            refresh: refresh,
          );
        });
        return (
          checked: true,
          hit: ShelfBookUpdateHit(
            bookId: book.id,
            title: liveBook.title,
            totalChapters: refresh.rows.length,
          ),
        );
      });
    } catch (_) {
      return (checked: false, hit: null);
    }
  }
}
