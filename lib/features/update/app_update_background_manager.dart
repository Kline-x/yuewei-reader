import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'app_update_models.dart';
import 'app_update_service.dart';

const Object _unset = Object();

/// 设置页、弹窗与后台更新调度共享的全局状态快照
@immutable
class AppUpdateBadgeState {
  const AppUpdateBadgeState({
    this.checking = false,
    this.availableRelease,
    this.downloading = false,
    this.downloadingRelease,
    this.receivedBytes = 0,
    this.totalBytes = -1,
    this.bytesPerSecond = 0.0,
    this.sourceLabel = '',
    this.readyApkPath,
    this.readyApkVersion,
    this.readyExpectedSha256,
    this.lastOutcome,
    this.wifiAutoDownloadEnabled = true,
  });

  final bool checking;
  final AppReleaseInfo? availableRelease;
  final bool downloading;
  final AppReleaseInfo? downloadingRelease;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final String sourceLabel;
  final String? readyApkPath;
  final String? readyApkVersion;
  final String? readyExpectedSha256;
  final ApkInstallOutcome? lastOutcome;
  final bool wifiAutoDownloadEnabled;

  AppUpdateBadgeState copyWith({
    bool? checking,
    Object? availableRelease = _unset,
    bool? downloading,
    Object? downloadingRelease = _unset,
    int? receivedBytes,
    int? totalBytes,
    double? bytesPerSecond,
    String? sourceLabel,
    Object? readyApkPath = _unset,
    Object? readyApkVersion = _unset,
    Object? readyExpectedSha256 = _unset,
    Object? lastOutcome = _unset,
    bool? wifiAutoDownloadEnabled,
  }) =>
      AppUpdateBadgeState(
        checking: checking ?? this.checking,
        availableRelease: identical(availableRelease, _unset) ? this.availableRelease : availableRelease as AppReleaseInfo?,
        downloading: downloading ?? this.downloading,
        downloadingRelease: identical(downloadingRelease, _unset) ? this.downloadingRelease : downloadingRelease as AppReleaseInfo?,
        receivedBytes: receivedBytes ?? this.receivedBytes,
        totalBytes: totalBytes ?? this.totalBytes,
        bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
        sourceLabel: sourceLabel ?? this.sourceLabel,
        readyApkPath: identical(readyApkPath, _unset) ? this.readyApkPath : readyApkPath as String?,
        readyApkVersion: identical(readyApkVersion, _unset) ? this.readyApkVersion : readyApkVersion as String?,
        readyExpectedSha256: identical(readyExpectedSha256, _unset) ? this.readyExpectedSha256 : readyExpectedSha256 as String?,
        lastOutcome: identical(lastOutcome, _unset) ? this.lastOutcome : lastOutcome as ApkInstallOutcome?,
        wifiAutoDownloadEnabled: wifiAutoDownloadEnabled ?? this.wifiAutoDownloadEnabled,
      );
}

/// 后台更新下载协调器：防重入单任务锁、节流进度派发、CancelToken 生命周期与本地就绪包复用
class AppUpdateBackgroundManager {
  AppUpdateBackgroundManager({
    required this.readService,
    required this.readState,
    required this.writeState,
    required this.isDisposed,
  });

  final AppUpdateService Function() readService;
  final AppUpdateBadgeState Function() readState;
  final void Function(AppUpdateBadgeState) writeState;
  final bool Function() isDisposed;

  int _generation = 0;
  CancelToken? _cancelToken;
  Future<ApkInstallOutcome>? _inFlight;
  String? _inFlightVersion;
  bool _upgradeInstallWhenReady = false;

  String? get inFlightVersion => _inFlightVersion;

  static const ApkInstallOutcome _cancelledOutcome = ApkInstallOutcome(
    status: ApkInstallStatus.cancelled,
    statusCode: 'CANCELLED',
    message: '已取消下载',
  );

  static bool isSameVersion(String? a, String? b) {
    if (a == null || b == null) return false;
    final left = a.trim();
    final right = b.trim();
    return left.isNotEmpty && right.isNotEmpty && (left == right || AppVersionComparator.compare(left, right) == 0);
  }

  static Future<File?> resolveExistingFile(String? path) async {
    if (path == null || path.trim().isEmpty) return null;
    try {
      final file = File(path);
      if (await file.exists() && await file.length() > 0) return file;
    } catch (_) {}
    return null;
  }

  static AppUpdateBadgeState applyOutcome(
    AppUpdateBadgeState current, {
    required AppReleaseInfo release,
    required ApkInstallOutcome outcome,
  }) {
    final status = outcome.status;
    final keepReady = status == ApkInstallStatus.started ||
        status == ApkInstallStatus.needInstallPermission ||
        (status == ApkInstallStatus.failed && (outcome.apkFilePath?.isNotEmpty ?? false));
    String? nextReadyPath, nextReadyVersion, nextReadySha;
    if (keepReady) {
      final candidate = outcome.apkFilePath;
      if (candidate != null && candidate.isNotEmpty) {
        nextReadyPath = candidate;
        nextReadyVersion = release.version;
        nextReadySha = outcome.expectedSha256 ?? current.readyExpectedSha256;
      } else if (isSameVersion(current.readyApkVersion, release.version)) {
        nextReadyPath = current.readyApkPath;
        nextReadyVersion = current.readyApkVersion;
        nextReadySha = outcome.expectedSha256 ?? current.readyExpectedSha256;
      }
    }
    final isCancelled = status == ApkInstallStatus.cancelled;
    return current.copyWith(
      availableRelease: keepReady ? (current.availableRelease ?? release) : current.availableRelease,
      downloading: false,
      downloadingRelease: null,
      receivedBytes: isCancelled ? 0 : current.receivedBytes,
      totalBytes: isCancelled ? -1 : current.totalBytes,
      bytesPerSecond: 0.0,
      sourceLabel: isCancelled ? '' : current.sourceLabel,
      readyApkPath: nextReadyPath,
      readyApkVersion: nextReadyVersion,
      readyExpectedSha256: nextReadySha,
      lastOutcome: outcome,
    );
  }

  Future<ApkInstallOutcome> startDownload(AppReleaseInfo release, {required bool installWhenReady}) {
    if (isDisposed()) return Future.value(_cancelledOutcome);
    final existing = _inFlight;
    if (existing != null) {
      if (isSameVersion(_inFlightVersion, release.version)) {
        if (installWhenReady) _upgradeInstallWhenReady = true;
        return existing;
      }
      cancel();
    }
    final gen = ++_generation;
    _inFlightVersion = release.version;
    _upgradeInstallWhenReady = installWhenReady;
    final future = _runDownloadTask(release: release, installWhenReady: installWhenReady, gen: gen);
    _inFlight = future;
    future.whenComplete(() {
      if (!isDisposed() && _generation == gen && identical(_inFlight, future)) {
        _inFlight = null;
        _inFlightVersion = null;
        _upgradeInstallWhenReady = false;
      }
    });
    return future;
  }

  Future<ApkInstallOutcome> installReadyApk(AppReleaseInfo release) =>
      startDownload(release, installWhenReady: true);

  void cancel() {
    _resetTracking('user_cancelled');
    if (isDisposed()) return;
    writeState(readState().copyWith(
      downloading: false, downloadingRelease: null, receivedBytes: 0, totalBytes: -1,
      bytesPerSecond: 0.0, sourceLabel: '', readyApkPath: null, readyApkVersion: null,
      readyExpectedSha256: null, lastOutcome: _cancelledOutcome,
    ));
  }

  void dispose() => _resetTracking('controller_disposed');

  void _resetTracking(String cancelReason) {
    _generation++;
    final token = _cancelToken;
    _cancelToken = null;
    _inFlight = null;
    _inFlightVersion = null;
    _upgradeInstallWhenReady = false;
    token?.cancel(cancelReason);
  }

  Future<ApkInstallOutcome?> _tryUseExistingReady({
    required AppReleaseInfo release,
    required bool installWhenReady,
    required int gen,
  }) async {
    final current = readState();
    final readyPath = current.readyApkPath;
    final readySha = current.readyExpectedSha256?.trim() ?? '';
    if (readyPath == null ||
        readyPath.isEmpty ||
        readySha.isEmpty ||
        !isSameVersion(current.readyApkVersion, release.version)) {
      return null;
    }
    final file = await resolveExistingFile(readyPath);
    if (isDisposed() || gen != _generation) return _cancelledOutcome;
    if (file == null) {
      writeState(readState().copyWith(readyApkPath: null, readyApkVersion: null, readyExpectedSha256: null));
      return null;
    }
    if (!installWhenReady && !_upgradeInstallWhenReady) {
      final outcome = ApkInstallOutcome(
        status: ApkInstallStatus.started,
        statusCode: 'CACHED_READY',
        message: '新版本安装包已准备就绪，点击立即安装',
        apkFilePath: file.path,
        expectedSha256: current.readyExpectedSha256,
      );
      writeState(applyOutcome(readState(), release: release, outcome: outcome));
      return outcome;
    }
    final outcome = await readService().retryInstallLocalApk(
      filePath: file.path,
      expectedSha256: current.readyExpectedSha256,
    );
    if (isDisposed() || gen != _generation) return _cancelledOutcome;
    writeState(applyOutcome(readState(), release: release, outcome: outcome));
    return outcome;
  }

  Future<ApkInstallOutcome> _runDownloadTask({
    required AppReleaseInfo release,
    required bool installWhenReady,
    required int gen,
  }) async {
    final readyOutcome = await _tryUseExistingReady(release: release, installWhenReady: installWhenReady, gen: gen);
    if (readyOutcome != null) return readyOutcome;

    final service = readService();
    final token = CancelToken();
    _cancelToken = token;
    writeState(readState().copyWith(
      downloading: true, downloadingRelease: release, receivedBytes: 0,
      totalBytes: release.apkSizeBytes ?? -1, bytesPerSecond: 0.0, sourceLabel: '正在优选加速节点…',
      readyApkPath: null, readyApkVersion: null, readyExpectedSha256: null, lastOutcome: null,
    ));

    var lastEmitMs = 0;
    var lastLabel = readState().sourceLabel;
    try {
      var outcome = await service.downloadAndInstallApk(
        release,
        installAfterDownload: installWhenReady,
        cancelToken: token,
        onSpeedProgress: (received, total, speed, sourceLabel) {
          if (isDisposed() || gen != _generation || token.isCancelled) return;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final isDone = total > 0 && received >= total;
          final labelChanged = sourceLabel.isNotEmpty && sourceLabel != lastLabel;
          if (lastEmitMs != 0 && !isDone && !labelChanged && nowMs - lastEmitMs < 100) return;
          lastEmitMs = nowMs;
          lastLabel = sourceLabel;
          writeState(readState().copyWith(
            receivedBytes: received, totalBytes: total, bytesPerSecond: speed, sourceLabel: sourceLabel,
          ));
        },
      );
      if (isDisposed() || gen != _generation) return _cancelledOutcome;
      if (outcome.status == ApkInstallStatus.started &&
          !installWhenReady &&
          _upgradeInstallWhenReady &&
          (outcome.apkFilePath?.isNotEmpty ?? false)) {
        outcome = await service.retryInstallLocalApk(
          filePath: outcome.apkFilePath!,
          expectedSha256: outcome.expectedSha256,
        );
        if (isDisposed() || gen != _generation) return _cancelledOutcome;
      }
      writeState(applyOutcome(readState(), release: release, outcome: outcome));
      return outcome;
    } catch (e) {
      if (isDisposed() || gen != _generation) return _cancelledOutcome;
      final err = ApkInstallOutcome(status: ApkInstallStatus.failed, statusCode: 'FAILED:EXCEPTION', message: '更新处理失败：$e');
      writeState(applyOutcome(readState(), release: release, outcome: err));
      return err;
    } finally {
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }
}
