import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../shelf/data/shelf_auto_update_scheduler.dart'
    show WifiNetworkChecker, defaultIsWifiNetwork;
import 'app_update_background_manager.dart';
import 'app_update_models.dart';
import 'app_update_service.dart';

export 'app_update_background_manager.dart' show AppUpdateBadgeState;

/// Wi-Fi 自动后台预下载更新偏好键（默认启用，未设置时视为 true）
const String kPrefUpdateWifiAutoDownload = 'update_wifi_auto_download';

/// 在线更新服务 Provider（独立维护在 lib/features/update/，不修改全局 providers.dart）
final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  return AppUpdateService(
    db: ref.watch(appDatabaseProvider),
    httpClient: ref.watch(appHttpClientProvider),
  );
});

/// Wi-Fi 网络状态探测 Provider（测试可覆写注入 mock）
final updateWifiNetworkCheckerProvider = Provider<WifiNetworkChecker>((ref) {
  return defaultIsWifiNetwork;
});

class AppUpdateController extends Notifier<AppUpdateBadgeState> {
  AppUpdateController({WifiNetworkChecker? isWifiNetwork})
      : _injectedIsWifiNetwork = isWifiNetwork;

  final WifiNetworkChecker? _injectedIsWifiNetwork;

  bool _disposed = false;
  bool _userMutatedWifiAuto = false;
  late AppUpdateBackgroundManager _manager;

  WifiNetworkChecker get _wifiNetworkChecker =>
      _injectedIsWifiNetwork ?? ref.read(updateWifiNetworkCheckerProvider);

  @override
  AppUpdateBadgeState build() {
    _disposed = false;
    _userMutatedWifiAuto = false;
    _manager = AppUpdateBackgroundManager(
      readService: () => ref.read(appUpdateServiceProvider),
      readState: () => state,
      writeState: (next) => state = next,
      isDisposed: () => _disposed,
    );
    ref.onDispose(() {
      _disposed = true;
      _manager.dispose();
    });
    unawaited(Future.microtask(() => _loadWifiAutoPref(respectUserEdit: true)));
    return const AppUpdateBadgeState();
  }

  /// 读取持久化更新偏好设置（默认开启 Wi-Fi 自动后台下载）
  Future<void> loadPreferences() => _loadWifiAutoPref(respectUserEdit: false);

  Future<bool> _loadWifiAutoPref({required bool respectUserEdit}) async {
    if (_disposed) return state.wifiAutoDownloadEnabled;
    if (respectUserEdit && _userMutatedWifiAuto) return state.wifiAutoDownloadEnabled;
    try {
      final raw = await ref.read(appDatabaseProvider).getPreference(kPrefUpdateWifiAutoDownload);
      if (_disposed || (respectUserEdit && _userMutatedWifiAuto)) {
        return state.wifiAutoDownloadEnabled;
      }
      final enabled = raw?.trim().toLowerCase() != 'false';
      if (state.wifiAutoDownloadEnabled != enabled) {
        state = state.copyWith(wifiAutoDownloadEnabled: enabled);
      }
      return enabled;
    } catch (_) {
      return state.wifiAutoDownloadEnabled;
    }
  }

  /// 切换并持久化「Wi-Fi 自动后台更新」开关
  Future<void> setWifiAutoDownloadEnabled(bool enabled) async {
    _userMutatedWifiAuto = true;
    state = state.copyWith(wifiAutoDownloadEnabled: enabled);
    await ref.read(appDatabaseProvider).setPreference(
          kPrefUpdateWifiAutoDownload,
          enabled.toString(),
          touchSyncTimestamp: false,
        );
  }

  /// 手动触发检查更新（无视每日节流与忽略记录，同时探测本地已就绪缓存）
  Future<AppUpdateCheckResult> checkManual({CancelToken? cancelToken}) async {
    final service = ref.read(appUpdateServiceProvider);
    if (state.checking) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.throttled,
        currentVersion: service.currentVersion,
      );
    }
    state = state.copyWith(checking: true);
    try {
      final result = await service.checkForUpdate(isAuto: false, force: true, cancelToken: cancelToken);
      if (_disposed) return result;
      final nextAvailable = result.hasUpdate
          ? result.release
          : (result.status == AppUpdateCheckStatus.upToDate ? null : state.availableRelease);
      var nextReadyPath = state.readyApkPath;
      var nextReadyVersion = state.readyApkVersion;
      var nextReadySha = state.readyExpectedSha256;

      if (result.hasUpdate && result.release != null && !state.downloading) {
        final cached = await _findCachedApkSafe(service, result.release!);
        if (_disposed) return result;
        if (cached != null) {
          nextReadyPath = cached.filePath;
          nextReadyVersion = result.release!.version;
          nextReadySha = cached.expectedSha256;
        }
      } else if (result.status == AppUpdateCheckStatus.upToDate) {
        nextReadyPath = null;
        nextReadyVersion = null;
        nextReadySha = null;
      }

      state = state.copyWith(
        checking: false,
        availableRelease: nextAvailable,
        readyApkPath: nextReadyPath,
        readyApkVersion: nextReadyVersion,
        readyExpectedSha256: nextReadySha,
      );
      return result;
    } catch (_) {
      if (!_disposed) state = state.copyWith(checking: false);
      rethrow;
    }
  }

  /// 启动后静默自动检查更新（受每日一次节流与忽略版本约束；Wi-Fi 下静默后台预下载）
  Future<AppUpdateCheckResult> checkAuto({CancelToken? cancelToken}) async {
    final service = ref.read(appUpdateServiceProvider);
    final result = await service.checkForUpdate(isAuto: true, force: false, cancelToken: cancelToken);
    if (_disposed) return result;

    if (result.status == AppUpdateCheckStatus.upToDate) {
      state = state.copyWith(
        availableRelease: null,
        readyApkPath: null,
        readyApkVersion: null,
        readyExpectedSha256: null,
      );
      return result;
    }

    if (result.hasUpdate && result.release != null) {
      final release = result.release!;
      state = state.copyWith(availableRelease: release);

      final cached = await _findCachedApkSafe(service, release);
      if (_disposed || cancelToken?.isCancelled == true) return result;
      if (cached != null) {
        state = state.copyWith(
          readyApkPath: cached.filePath,
          readyApkVersion: release.version,
          readyExpectedSha256: cached.expectedSha256,
        );
        return result;
      }

      final wifiAutoEnabled = await _loadWifiAutoPref(respectUserEdit: true);
      if (_disposed || cancelToken?.isCancelled == true) return result;
      if (wifiAutoEnabled && service.supportsInAppApkInstall && release.hasApkAsset) {
        final isWifi = await _isWifiNetworkSafe();
        if (_disposed || cancelToken?.isCancelled == true) return result;
        if (isWifi) {
          unawaited(startBackgroundDownload(release, installWhenReady: false));
        }
      }
    }
    return result;
  }

  /// 启动或复用后台 APK 下载与安装（防重入、节流刷新并复用本地已就绪缓存）
  Future<ApkInstallOutcome> startBackgroundDownload(
    AppReleaseInfo release, {
    bool installWhenReady = true,
  }) =>
      _manager.startDownload(release, installWhenReady: installWhenReady);

  /// 取消当前后台下载任务并立即复位 downloading 状态
  void cancelBackgroundDownload() => _manager.cancel();

  /// 安装已就绪的本地 APK；若不存在则转入下载并安装流程
  Future<ApkInstallOutcome> installReadyApk(AppReleaseInfo release) =>
      _manager.installReadyApk(release);

  /// 忽略指定版本并同步消除设置页新版本徽标（同版本正在下载时同步取消）
  Future<void> ignoreRelease(AppReleaseInfo release) async {
    await ref.read(appUpdateServiceProvider).ignoreVersion(release.version);
    if (_disposed) return;
    if (AppUpdateBackgroundManager.isSameVersion(_manager.inFlightVersion, release.version)) {
      cancelBackgroundDownload();
    }
    final clearAvail = AppUpdateBackgroundManager.isSameVersion(state.availableRelease?.version, release.version);
    final clearReady = AppUpdateBackgroundManager.isSameVersion(state.readyApkVersion, release.version);
    state = state.copyWith(
      availableRelease: clearAvail ? null : state.availableRelease,
      readyApkPath: clearReady ? null : state.readyApkPath,
      readyApkVersion: clearReady ? null : state.readyApkVersion,
      readyExpectedSha256: clearReady ? null : state.readyExpectedSha256,
    );
  }

  Future<bool> _isWifiNetworkSafe() async {
    try {
      return await _wifiNetworkChecker();
    } catch (_) {
      return false;
    }
  }

  Future<({String filePath, String? expectedSha256})?> _findCachedApkSafe(
    AppUpdateService service,
    AppReleaseInfo release,
  ) async {
    try {
      return await service.findCachedVerifiedApk(release);
    } catch (_) {
      return null;
    }
  }
}

final appUpdateControllerProvider =
    NotifierProvider<AppUpdateController, AppUpdateBadgeState>(
  AppUpdateController.new,
);
