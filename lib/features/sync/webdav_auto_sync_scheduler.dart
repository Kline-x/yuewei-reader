import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../core/database/app_database.dart';
import '../shelf/data/shelf_auto_update_scheduler.dart'
    show WifiNetworkChecker, defaultIsWifiNetwork;
import 'backup_snapshot_codec.dart';
import 'webdav_sync_client.dart';
import 'webdav_sync_coordinator.dart';

const String kPrefWebdavAutoSyncEnabled = 'webdav_auto_sync_enabled';
const String kPrefWebdavAutoSyncOnLaunch = 'webdav_auto_sync_on_launch';
const String kPrefWebdavAutoSyncOnReaderExit = 'webdav_auto_sync_on_reader_exit';
const String kPrefWebdavAutoSyncWifiOnly = 'webdav_auto_sync_wifi_only';
const String kPrefWebdavAutoSyncIntervalMinutes = 'webdav_auto_sync_interval_minutes';
const String kPrefWebdavAutoSyncLastAtMs = 'webdav_auto_sync_last_at_ms';
const String kPrefWebdavAutoSyncLastNote = 'webdav_auto_sync_last_note';
const List<int> kWebdavAutoSyncIntervalOptions = [5, 15, 30, 60];

typedef WebdavClientFactory = WebdavSyncClient Function(WebdavConfig config);

enum WebdavAutoSyncOutcome {
  completed, noRemoteBackup, skippedDisabled, skippedUnconfigured,
  skippedCooldown, skippedNonWifi, skippedBusy, failed, cancelled,
}

/// WebDAV 自动同步单次执行结果
@immutable
class WebdavAutoSyncRunResult {
  const WebdavAutoSyncRunResult({
    required this.outcome, this.summary, this.uploaded = false, this.note,
  });

  final WebdavAutoSyncOutcome outcome;
  final BackupRestoreSummary? summary;
  final bool uploaded;
  final String? note;
}

/// WebDAV 无感自动同步持久化设置与状态快照（严控 <= 350 行）
@immutable
class WebdavAutoSyncState {
  const WebdavAutoSyncState({
    this.enabled = false, this.onLaunch = true, this.onReaderExit = true,
    this.wifiOnly = true, this.intervalMinutes = 15, this.lastSyncAtMs,
    this.lastNote = '', this.isRunning = false, this.isConfigured = false,
  });

  final bool enabled;
  final bool onLaunch;
  final bool onReaderExit;
  final bool wifiOnly;
  final int intervalMinutes;
  final int? lastSyncAtMs;
  final String lastNote;
  final bool isRunning;
  final bool isConfigured;

  WebdavAutoSyncState copyWith({
    bool? enabled, bool? onLaunch, bool? onReaderExit, bool? wifiOnly,
    int? intervalMinutes, int? lastSyncAtMs, String? lastNote,
    bool? isRunning, bool? isConfigured,
  }) =>
      WebdavAutoSyncState(
        enabled: enabled ?? this.enabled, onLaunch: onLaunch ?? this.onLaunch,
        onReaderExit: onReaderExit ?? this.onReaderExit, wifiOnly: wifiOnly ?? this.wifiOnly,
        intervalMinutes: intervalMinutes ?? this.intervalMinutes,
        lastSyncAtMs: lastSyncAtMs ?? this.lastSyncAtMs, lastNote: lastNote ?? this.lastNote,
        isRunning: isRunning ?? this.isRunning, isConfigured: isConfigured ?? this.isConfigured,
      );

  /// 格式化上次自动同步相对时间文案
  String formatLastSyncLabel({DateTime? now}) {
    final ms = lastSyncAtMs;
    if (ms == null || ms <= 0) return '尚未同步';
    final diff = (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    return '${diff.inDays} 天前';
  }
}

/// WebDAV 无感自动同步调度器（冷启动静默拉取合并 + 退页防抖合并上传 + 并发互斥锁）
class WebdavAutoSyncScheduler {
  WebdavAutoSyncScheduler({
    required this.db,
    BackupSnapshotCodec? codec,
    WifiNetworkChecker? isWifiNetwork,
    DateTime Function()? nowProvider,
    WebdavClientFactory? clientFactory,
    this.coldStartDelay = const Duration(seconds: 6),
    this.readerExitDebounce = const Duration(milliseconds: 1500),
    this.onPreferencesMerged,
  })  : _codec = codec ?? BackupSnapshotCodec(db: db),
        _isWifiNetwork = isWifiNetwork ?? defaultIsWifiNetwork,
        _nowProvider = nowProvider ?? DateTime.now,
        _clientFactory = clientFactory ?? ((cfg) => WebdavSyncClient(config: cfg));

  final AppDatabase db;
  final BackupSnapshotCodec _codec;
  final WifiNetworkChecker _isWifiNetwork;
  final DateTime Function() _nowProvider;
  final WebdavClientFactory _clientFactory;
  final Duration coldStartDelay;
  final Duration readerExitDebounce;
  final Future<void> Function()? onPreferencesMerged;

  Timer? _coldStartTimer;
  Timer? _readerExitTimer;
  Future<WebdavAutoSyncRunResult>? _inFlight;
  bool _disposed = false;

  static int normalizeIntervalMinutes(int? raw) =>
      (raw != null && kWebdavAutoSyncIntervalOptions.contains(raw)) ? raw : 15;

  /// 读取持久化自动同步配置及 WebDAV 账号就绪态
  Future<WebdavAutoSyncState> loadSettings() async {
    final vals = await Future.wait([
      db.getPreference(kPrefWebdavAutoSyncEnabled),
      db.getPreference(kPrefWebdavAutoSyncOnLaunch),
      db.getPreference(kPrefWebdavAutoSyncOnReaderExit),
      db.getPreference(kPrefWebdavAutoSyncWifiOnly),
      db.getPreference(kPrefWebdavAutoSyncIntervalMinutes),
      db.getPreference(kPrefWebdavAutoSyncLastAtMs),
      db.getPreference(kPrefWebdavAutoSyncLastNote),
    ]);
    final cfg = await WebdavSyncClient.loadConfig(db);
    return WebdavAutoSyncState(
      enabled: vals[0] == 'true',
      onLaunch: vals[1] != 'false',
      onReaderExit: vals[2] != 'false',
      wifiOnly: vals[3] != 'false',
      intervalMinutes: normalizeIntervalMinutes(int.tryParse(vals[4] ?? '')),
      lastSyncAtMs: int.tryParse(vals[5] ?? ''),
      lastNote: (vals[6] ?? '').trim(),
      isConfigured: cfg.isConfigured,
    );
  }

  /// 延迟 6 秒启动冷启动静默拉取合并（重复调用自动重置计时器）
  void scheduleColdStartSync({VoidCallback? onCompleted}) {
    if (_disposed) return;
    _coldStartTimer?.cancel();
    _coldStartTimer = _createSyncTimer(coldStartDelay, true, onCompleted, () => _coldStartTimer = null);
  }

  /// 退出阅读器后延迟 1.5 秒防抖合并上传（快速连续退出自动重置计时器）
  void notifyReaderExited({VoidCallback? onCompleted}) {
    if (_disposed) return;
    _readerExitTimer?.cancel();
    _readerExitTimer = _createSyncTimer(readerExitDebounce, false, onCompleted, () => _readerExitTimer = null);
  }

  Timer _createSyncTimer(Duration delay, bool isColdStart, VoidCallback? onCompleted, VoidCallback clear) {
    return Timer(delay, () {
      clear();
      if (_disposed) return;
      final task = isColdStart ? runColdStartNow(force: false) : runReaderExitNow(force: false);
      unawaited(task.whenComplete(() {
        if (!_disposed) onCompleted?.call();
      }));
    });
  }

  void cancelScheduled() {
    _coldStartTimer?.cancel();
    _coldStartTimer = null;
    _readerExitTimer?.cancel();
    _readerExitTimer = null;
  }

  Future<WebdavAutoSyncRunResult> runColdStartNow({bool force = false}) =>
      _runExclusive(isColdStart: true, force: force);

  Future<WebdavAutoSyncRunResult> runReaderExitNow({bool force = false}) =>
      _runExclusive(isColdStart: false, force: force);

  Future<WebdavAutoSyncRunResult> _runExclusive({required bool isColdStart, required bool force}) {
    if (_disposed) return Future.value(const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.cancelled));
    // 互斥锁：在首个 await 前同步占锁，杜绝冷启与退页并发抢写同一远端文件
    if (_inFlight != null) return Future.value(const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.skippedBusy));
    final future = _executeSync(isColdStart: isColdStart, force: force);
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
    return future;
  }

  Future<WebdavAutoSyncRunResult> _executeSync({required bool isColdStart, required bool force}) async {
    final settings = await loadSettings();
    if (_disposed) return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.cancelled);
    if (!force && (!settings.enabled || (isColdStart && !settings.onLaunch) || (!isColdStart && !settings.onReaderExit))) {
      return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.skippedDisabled);
    }
    final config = await WebdavSyncClient.loadConfig(db);
    if (!config.isConfigured) {
      return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.skippedUnconfigured);
    }
    if (!force) {
      final nowMs = _nowProvider().millisecondsSinceEpoch;
      final lastMs = settings.lastSyncAtMs;
      final cooldownMs = settings.intervalMinutes * 60 * 1000;
      if (lastMs != null && lastMs > 0 && (nowMs - lastMs) >= 0 && (nowMs - lastMs) < cooldownMs) {
        return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.skippedCooldown);
      }
      if (settings.wifiOnly && !(await _safeCheckWifi())) {
        return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.skippedNonWifi);
      }
    }

    final client = _clientFactory(config);
    try {
      return isColdStart ? await _runColdStartPull(client) : await _runReaderExitUpload(client);
    } catch (e) {
      if (_disposed) return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.cancelled);
      final reason = e is WebdavSyncException ? e.message : (e is FormatException ? e.message : '$e');
      final note = '自动同步失败：$reason';
      await db.setPreference(kPrefWebdavAutoSyncLastNote, note, touchSyncTimestamp: false);
      return WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.failed, note: note);
    }
  }

  Future<WebdavAutoSyncRunResult> _runColdStartPull(WebdavSyncClient client) async {
    final raw = await client.downloadBackup();
    if (_disposed) return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.cancelled);
    if (raw == null || raw.trim().isEmpty) {
      const note = '冷启动检查：云端尚无备份快照';
      await db.setPreference(kPrefWebdavAutoSyncLastNote, note, touchSyncTimestamp: false);
      return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.noRemoteBackup, note: note);
    }
    final summary = await _codec.mergeSnapshotJson(raw);
    if (_disposed) return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.cancelled);
    await onPreferencesMerged?.call();
    final note = '冷启动同步：合并 ${summary.booksMerged} 书 · ${summary.annotationsMerged} 批注';
    await _recordSuccess(note);
    return WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.completed, summary: summary, note: note);
  }

  Future<WebdavAutoSyncRunResult> _runReaderExitUpload(WebdavSyncClient client) async {
    final res = await WebdavSyncCoordinator.uploadWithPreMerge(client: client, codec: _codec);
    if (_disposed) return const WebdavAutoSyncRunResult(outcome: WebdavAutoSyncOutcome.cancelled);
    if (res.mergedFromRemote) await onPreferencesMerged?.call();
    final note = res.mergedFromRemote ? '退页同步：已合并云端增量并上传' : '退页同步：已上传最新阅读快照';
    await _recordSuccess(note);
    return WebdavAutoSyncRunResult(
      outcome: WebdavAutoSyncOutcome.completed, summary: res.remoteMergeSummary, uploaded: true, note: note,
    );
  }

  Future<void> _recordSuccess(String note) async {
    final now = _nowProvider();
    await db.setPreference(kPrefWebdavAutoSyncLastAtMs, '${now.millisecondsSinceEpoch}', touchSyncTimestamp: false);
    await db.setPreference(kPrefWebdavAutoSyncLastNote, note, touchSyncTimestamp: false);
    await db.setPreference('webdav_last_sync_at', now.toUtc().toIso8601String(), touchSyncTimestamp: false);
  }

  Future<bool> _safeCheckWifi() async {
    try {
      return await _isWifiNetwork();
    } catch (_) {
      return false;
    }
  }

  /// 取消所有待定冷启动与退页防抖计时器
  void dispose() {
    _disposed = true;
    cancelScheduled();
  }
}

final webdavAutoSyncSchedulerProvider = Provider<WebdavAutoSyncScheduler>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final scheduler = WebdavAutoSyncScheduler(db: db, codec: ref.watch(backupSnapshotCodecProvider));
  ref.onDispose(scheduler.dispose);
  return scheduler;
});

/// WebDAV 自动同步状态控制器（供设置 UI 与全局入口同步监听读写）
class WebdavAutoSyncController extends Notifier<WebdavAutoSyncState> {
  bool _disposed = false;
  bool _userMutated = false;

  @override
  WebdavAutoSyncState build() {
    _disposed = false;
    _userMutated = false;
    ref.onDispose(() => _disposed = true);
    unawaited(_syncFromDb(respectUserEdit: true));
    return const WebdavAutoSyncState();
  }

  Future<void> reloadFromDb() => _syncFromDb();

  Future<void> _syncFromDb({bool respectUserEdit = false}) async {
    try {
      final loaded = await ref.read(webdavAutoSyncSchedulerProvider).loadSettings();
      if (_disposed || (respectUserEdit && _userMutated)) return;
      state = loaded.copyWith(isRunning: state.isRunning);
    } catch (_) {}
  }

  Future<void> _updatePref(String key, String value, WebdavAutoSyncState next) async {
    _userMutated = true;
    state = next;
    await ref.read(appDatabaseProvider).setPreference(key, value, touchSyncTimestamp: false);
  }

  Future<void> setEnabled(bool v) => _updatePref(kPrefWebdavAutoSyncEnabled, '$v', state.copyWith(enabled: v));
  Future<void> setOnLaunch(bool v) => _updatePref(kPrefWebdavAutoSyncOnLaunch, '$v', state.copyWith(onLaunch: v));
  Future<void> setOnReaderExit(bool v) =>
      _updatePref(kPrefWebdavAutoSyncOnReaderExit, '$v', state.copyWith(onReaderExit: v));
  Future<void> setWifiOnly(bool v) => _updatePref(kPrefWebdavAutoSyncWifiOnly, '$v', state.copyWith(wifiOnly: v));

  Future<void> setIntervalMinutes(int minutes) {
    final normalized = WebdavAutoSyncScheduler.normalizeIntervalMinutes(minutes);
    return _updatePref(kPrefWebdavAutoSyncIntervalMinutes, '$normalized', state.copyWith(intervalMinutes: normalized));
  }

  void scheduleColdStartSync() =>
      ref.read(webdavAutoSyncSchedulerProvider).scheduleColdStartSync(onCompleted: () => unawaited(_syncFromDb()));

  void notifyReaderExited() =>
      ref.read(webdavAutoSyncSchedulerProvider).notifyReaderExited(onCompleted: () => unawaited(_syncFromDb()));
}

final webdavAutoSyncControllerProvider =
    NotifierProvider<WebdavAutoSyncController, WebdavAutoSyncState>(WebdavAutoSyncController.new);
