import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../download/download_manager.dart';
import 'shelf_update_checker.dart';

export 'shelf_update_checker.dart'
    show
        ShelfAutoUpdateOutcome,
        ShelfAutoUpdateRunResult,
        ShelfAutoUpdateState,
        kAutoPrecacheLatestChapterCount,
        kAutoUpdateIntervalOptions,
        kPrefAutoPrecacheWifiOnly,
        kPrefAutoUpdateEnabled,
        kPrefAutoUpdateIntervalHours,
        kPrefAutoUpdateLastRunMs;

typedef WifiNetworkChecker = Future<bool> Function();
typedef BookPrecacheHandler = Future<void> Function(
    String bookId, int startIndex, int count);

/// 根据活跃网络接口名列表判断是否处于 Wi-Fi 环境（纯 Dart 零三方依赖）
bool evaluateWifiFromInterfaceNames(Iterable<String> names) {
  for (final raw in names) {
    final name = raw.trim().toLowerCase();
    if (name.isEmpty || name == 'lo' || name == 'lo0') continue;
    if (name.contains('rmnet') ||
        name.contains('ccmni') ||
        name.contains('pdp_ip') ||
        name.contains('wwan')) {
      continue;
    }
    if (name.contains('wlan') ||
        name.contains('wifi') ||
        name == 'en0' ||
        name.startsWith('en0:')) {
      return true;
    }
  }
  return false;
}

/// 默认纯 Dart Wi-Fi 探测器：存在 wlan/wifi/en0 且非纯蜂窝接口时返回 true
Future<bool> defaultIsWifiNetwork() async {
  try {
    final ifs = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
    );
    return evaluateWifiFromInterfaceNames(ifs.map((i) => i.name));
  } catch (_) {
    return false;
  }
}

/// 冷启动节流静默追更与仅 Wi-Fi 预缓最新 3 章调度器（严控 <= 350 行）
class ShelfAutoUpdateScheduler {
  ShelfAutoUpdateScheduler({
    required this.db,
    required this.checker,
    this.downloadManager,
    WifiNetworkChecker? isWifiNetwork,
    DateTime Function()? nowProvider,
    this.coldStartDelay = const Duration(seconds: 4),
    this.precacheHandler,
  })  : _isWifiNetwork = isWifiNetwork ?? defaultIsWifiNetwork,
        _nowProvider = nowProvider ?? DateTime.now;

  final AppDatabase db;
  final ShelfUpdateChecker checker;
  final DownloadManager? downloadManager;
  final WifiNetworkChecker _isWifiNetwork;
  final DateTime Function() _nowProvider;
  final Duration coldStartDelay;
  final BookPrecacheHandler? precacheHandler;

  Timer? _coldStartTimer;
  CancelToken? _activeCancelToken;
  Future<ShelfAutoUpdateRunResult>? _inFlight;
  String? _activePrecacheBookId;
  bool _disposed = false;

  static int normalizeIntervalHours(int? raw) =>
      (raw != null && kAutoUpdateIntervalOptions.contains(raw)) ? raw : 6;

  /// 读取持久化自动追更配置
  Future<ShelfAutoUpdateState> loadSettings() async {
    final enabledRaw = await db.getPreference(kPrefAutoUpdateEnabled);
    final intervalRaw = await db.getPreference(kPrefAutoUpdateIntervalHours);
    final wifiRaw = await db.getPreference(kPrefAutoPrecacheWifiOnly);
    final lastRunRaw = await db.getPreference(kPrefAutoUpdateLastRunMs);
    return ShelfAutoUpdateState(
      enabled: enabledRaw != 'false',
      intervalHours: normalizeIntervalHours(int.tryParse(intervalRaw ?? '')),
      wifiOnlyPrecache: wifiRaw != 'false',
      lastRunMs: int.tryParse(lastRunRaw ?? ''),
    );
  }

  /// 延迟启动冷启动静默检查（重复调用自动重置计时器，dispose 后静默忽略）
  void scheduleColdStartCheck({VoidCallback? onCompleted}) {
    if (_disposed) return;
    _coldStartTimer?.cancel();
    _coldStartTimer = Timer(coldStartDelay, () {
      _coldStartTimer = null;
      if (_disposed) return;
      unawaited(
        runNow(force: false).whenComplete(() {
          if (!_disposed) onCompleted?.call();
        }),
      );
    });
  }

  void cancelScheduled() {
    _coldStartTimer?.cancel();
    _coldStartTimer = null;
  }

  /// 执行一次书架连载追更核查，并在符合网络条件时静默预缓新章书目最新最多 3 章
  Future<ShelfAutoUpdateRunResult> runNow({bool force = false}) {
    if (_disposed) {
      return Future.value(
        const ShelfAutoUpdateRunResult(outcome: ShelfAutoUpdateOutcome.cancelled),
      );
    }
    final existing = _inFlight;
    if (existing != null) return existing;
    final future = _executeRun(force: force);
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
    return future;
  }

  Future<ShelfAutoUpdateRunResult> _executeRun({required bool force}) async {
    final settings = await loadSettings();
    if (_disposed) {
      return const ShelfAutoUpdateRunResult(outcome: ShelfAutoUpdateOutcome.cancelled);
    }
    if (!force) {
      if (!settings.enabled) {
        return const ShelfAutoUpdateRunResult(outcome: ShelfAutoUpdateOutcome.skippedDisabled);
      }
      final nowMs = _nowProvider().millisecondsSinceEpoch;
      final lastMs = settings.lastRunMs;
      final cooldownMs = settings.intervalHours * 3600 * 1000;
      if (lastMs != null && lastMs > 0 && (nowMs - lastMs) >= 0 && (nowMs - lastMs) < cooldownMs) {
        return const ShelfAutoUpdateRunResult(outcome: ShelfAutoUpdateOutcome.skippedCooldown);
      }
    }

    final token = CancelToken();
    _activeCancelToken = token;
    try {
      final checkRes = await checker.checkAllDetailed(
        skipDisabledSources: true,
        prioritizePinned: true,
        cancelToken: token,
      );
      if (_disposed || token.isCancelled) {
        return const ShelfAutoUpdateRunResult(outcome: ShelfAutoUpdateOutcome.cancelled);
      }
      await db.setPreference(
        kPrefAutoUpdateLastRunMs,
        '${_nowProvider().millisecondsSinceEpoch}',
        touchSyncTimestamp: false,
      );
      var precached = 0;
      var skippedNonWifi = false;
      if (checkRes.updatedBooks.isNotEmpty) {
        final canPrecache = !settings.wifiOnlyPrecache || await _safeCheckWifi();
        if (!canPrecache) {
          skippedNonWifi = true;
        } else {
          precached = await _precacheLatestChapters(checkRes.updatedBooks);
        }
      }
      return ShelfAutoUpdateRunResult(
        outcome: ShelfAutoUpdateOutcome.completed,
        checked: checkRes.checked,
        updated: checkRes.updated,
        precachedBooks: precached,
        skippedPrecacheNonWifi: skippedNonWifi,
      );
    } catch (_) {
      return const ShelfAutoUpdateRunResult(outcome: ShelfAutoUpdateOutcome.completed);
    } finally {
      if (identical(_activeCancelToken, token)) _activeCancelToken = null;
    }
  }

  Future<bool> _safeCheckWifi() async {
    try {
      return await _isWifiNetwork();
    } catch (_) {
      return false;
    }
  }

  Future<int> _precacheLatestChapters(List<ShelfBookUpdateHit> hits) async {
    var precached = 0;
    for (final hit in hits) {
      if (_disposed || hit.totalChapters <= 0) break;
      final startIdx = math.max(0, hit.totalChapters - kAutoPrecacheLatestChapterCount);
      final count = hit.totalChapters - startIdx;
      try {
        if (precacheHandler != null) {
          await precacheHandler!(hit.bookId, startIdx, count);
          precached++;
        } else if (downloadManager != null) {
          if (downloadManager!.currentOf(hit.bookId)?.isRunning == true) continue;
          _activePrecacheBookId = hit.bookId;
          await downloadManager!.startDownload(
            bookId: hit.bookId,
            startIndex: startIdx,
            maxCount: count,
          );
          precached++;
        }
      } catch (_) {
        // 静默吞掉单书后台预缓异常，绝不弹出扰民提示
      } finally {
        if (_activePrecacheBookId == hit.bookId) _activePrecacheBookId = null;
      }
    }
    return precached;
  }

  /// 释放冷启动计时器与在途静默任务，防止测试或退出后遗留挂起 Timer
  void dispose() {
    _disposed = true;
    cancelScheduled();
    _activeCancelToken?.cancel('scheduler_disposed');
    _activeCancelToken = null;
    final activeId = _activePrecacheBookId;
    if (activeId != null) {
      downloadManager?.cancelDownload(activeId);
      _activePrecacheBookId = null;
    }
  }
}

final shelfAutoUpdateSchedulerProvider = Provider<ShelfAutoUpdateScheduler>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final downloadManager = ref.watch(downloadManagerProvider);
  final scheduler = ShelfAutoUpdateScheduler(
    db: db,
    checker: ShelfUpdateChecker(
      db: db,
      sourceRepo: ref.watch(sourceRepositoryProvider),
      crawler: ref.watch(crawlerServiceProvider),
      fileStore: ref.watch(chapterFileStoreProvider),
      downloadManager: downloadManager,
      maxConcurrency: 3,
    ),
    downloadManager: downloadManager,
  );
  ref.onDispose(scheduler.dispose);
  return scheduler;
});

class ShelfAutoUpdateController extends Notifier<ShelfAutoUpdateState> {
  bool _disposed = false;
  bool _userMutated = false;

  @override
  ShelfAutoUpdateState build() {
    _disposed = false;
    _userMutated = false;
    ref.onDispose(() => _disposed = true);
    unawaited(_syncFromDb(respectUserEdit: true));
    return const ShelfAutoUpdateState();
  }

  Future<void> _syncFromDb({bool respectUserEdit = false}) async {
    try {
      final loaded = await ref.read(shelfAutoUpdateSchedulerProvider).loadSettings();
      if (_disposed || (respectUserEdit && _userMutated)) return;
      state = loaded.copyWith(isRunning: state.isRunning);
    } catch (_) {}
  }

  void scheduleColdStartCheck() =>
      ref.read(shelfAutoUpdateSchedulerProvider).scheduleColdStartCheck(
            onCompleted: () => unawaited(_syncFromDb()),
          );

  void cancelScheduled() => ref.read(shelfAutoUpdateSchedulerProvider).cancelScheduled();

  Future<void> _updatePref(String key, String value, ShelfAutoUpdateState nextState) async {
    _userMutated = true;
    state = nextState;
    await ref.read(appDatabaseProvider).setPreference(key, value, touchSyncTimestamp: false);
  }

  Future<void> setEnabled(bool enabled) =>
      _updatePref(kPrefAutoUpdateEnabled, enabled.toString(), state.copyWith(enabled: enabled));

  Future<void> setIntervalHours(int hours) {
    final normalized = ShelfAutoUpdateScheduler.normalizeIntervalHours(hours);
    return _updatePref(
      kPrefAutoUpdateIntervalHours,
      '$normalized',
      state.copyWith(intervalHours: normalized),
    );
  }

  Future<void> setWifiOnlyPrecache(bool wifiOnly) => _updatePref(
        kPrefAutoPrecacheWifiOnly,
        wifiOnly.toString(),
        state.copyWith(wifiOnlyPrecache: wifiOnly),
      );

  Future<ShelfAutoUpdateRunResult> runNow({bool force = true}) async {
    final scheduler = ref.read(shelfAutoUpdateSchedulerProvider);
    if (state.isRunning) return scheduler.runNow(force: force);
    state = state.copyWith(isRunning: true);
    try {
      final res = await scheduler.runNow(force: force);
      await _syncFromDb();
      return res;
    } finally {
      if (!_disposed) state = state.copyWith(isRunning: false);
    }
  }
}

final shelfAutoUpdateControllerProvider =
    NotifierProvider<ShelfAutoUpdateController, ShelfAutoUpdateState>(
  ShelfAutoUpdateController.new,
);
