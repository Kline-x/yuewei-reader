import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/database/app_database.dart';
import '../../core/network/app_http_client.dart';
import '../../core/platform/host_bridge.dart';
import 'app_update_cache_helper.dart';
import 'app_update_models.dart';
import 'chunked_apk_downloader.dart';
import 'update_mirror_prober.dart';
import 'update_release_resolver.dart';

export 'app_update_provider.dart';
export 'chunked_apk_downloader.dart' show SpeedProgressCallback;
export 'update_mirror_prober.dart' show UpdateDownloadNode, UpdateMirrorProber;
export 'update_release_resolver.dart' show UpdateReleaseResolver;

const String kGitHubLatestReleaseUrl =
    'https://api.github.com/repos/Kline-x/yuewei-reader/releases/latest';
const String kPrefUpdateIgnoredVersion = 'update_ignored_version';
const String kPrefUpdateLastAutoCheckDay = 'update_last_auto_check_day';

typedef ApkInstallerCallback = Future<String> Function({
  required String filePath,
  String? expectedSha256,
});
typedef ExternalUrlOpener = Future<bool> Function(String url);
typedef DownloadProgressCallback = void Function(int received, int total);

/// 应用内在线更新服务（双通道免限流探测、多节点测速分片下载、并发 SHA-256 校验与原生安装）
class AppUpdateService {
  AppUpdateService({
    required this.db,
    required this.httpClient,
    Dio? downloadDio,
    UpdateMirrorProber? mirrorProber,
    UpdateReleaseResolver? releaseResolver,
    ChunkedApkDownloader? chunkedDownloader,
    HostCapabilities Function()? capabilitiesProvider,
    Future<Directory> Function()? tempDirProvider,
    ApkInstallerCallback? installApkHandler,
    ExternalUrlOpener? openExternalUrlHandler,
    DateTime Function()? nowProvider,
    this.latestReleaseApiUrl = kGitHubLatestReleaseUrl,
    this.releaseWebBaseUrl,
    this.downloadNodes,
    this.enableMirrors = true,
  })  : _downloadDio = downloadDio ?? AppUpdateCacheHelper.buildDownloadDio(),
        _mirrorProber = mirrorProber ?? UpdateMirrorProber(),
        _releaseResolver = releaseResolver ?? UpdateReleaseResolver(httpClient: httpClient),
        _capabilitiesProvider = capabilitiesProvider ?? (() => HostBridge.instance.capabilities),
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
        _installApkHandler = installApkHandler ?? HostBridge.instance.installApk,
        _hasCustomInstaller = installApkHandler != null,
        _openExternalUrlHandler = openExternalUrlHandler ?? HostBridge.instance.openExternalUrl,
        _nowProvider = nowProvider ?? DateTime.now {
    _chunkedDownloader = chunkedDownloader ?? ChunkedApkDownloader(dio: _downloadDio);
  }

  final AppDatabase db;
  final AppHttpClient httpClient;
  final Dio _downloadDio;
  final UpdateMirrorProber _mirrorProber;
  final UpdateReleaseResolver _releaseResolver;
  late final ChunkedApkDownloader _chunkedDownloader;
  final HostCapabilities Function() _capabilitiesProvider;
  final Future<Directory> Function() _tempDirProvider;
  final ApkInstallerCallback _installApkHandler;
  final bool _hasCustomInstaller;
  final ExternalUrlOpener _openExternalUrlHandler;
  final DateTime Function() _nowProvider;
  final String latestReleaseApiUrl;
  final String? releaseWebBaseUrl;
  final List<UpdateDownloadNode>? downloadNodes;
  final bool enableMirrors;

  /// 当前宿主应用语义版本号
  String get currentVersion {
    final raw = _capabilitiesProvider().versionName.trim();
    return raw.isEmpty ? '1.0.0' : raw;
  }

  /// 当前运行平台是否支持应用内 APK 直装
  bool get supportsInAppApkInstall =>
      _capabilitiesProvider().platform.trim().toLowerCase() == 'android';

  /// 检查最新正式版本（API 与免限流 Web 双路并发竞速，兼容 403/404 与每日节流）
  Future<AppUpdateCheckResult> checkForUpdate({
    bool isAuto = false,
    bool force = false,
    CancelToken? cancelToken,
  }) async {
    final cur = currentVersion;
    final todayKey = AppUpdateCacheHelper.formatDayKey(_nowProvider());
    if (isAuto && !force) {
      final lastDay = await db.getPreference(kPrefUpdateLastAutoCheckDay);
      if (lastDay == todayKey) {
        return AppUpdateCheckResult(status: AppUpdateCheckStatus.throttled, currentVersion: cur);
      }
    }

    final webBase = releaseWebBaseUrl ??
        (latestReleaseApiUrl == kGitHubLatestReleaseUrl ? UpdateMirrorProber.githubReleaseBase : null);
    final outcome = await _releaseResolver.raceLookup(
      latestReleaseApiUrl: latestReleaseApiUrl,
      releaseWebBaseUrl: webBase,
      cancelToken: cancelToken,
    );
    if (outcome.cancelled) {
      return AppUpdateCheckResult(status: AppUpdateCheckStatus.failed, currentVersion: cur, errorMessage: '已取消检查更新');
    }
    if (outcome.is404 && outcome.release == null) {
      if (isAuto) await db.setPreference(kPrefUpdateLastAutoCheckDay, todayKey);
      return AppUpdateCheckResult(status: AppUpdateCheckStatus.upToDate, currentVersion: cur);
    }
    final release = outcome.release;
    if (release == null) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.failed,
        currentVersion: cur,
        errorMessage: outcome.errorMessage ?? '解析版本信息失败，请稍后重试',
      );
    }

    if (isAuto) await db.setPreference(kPrefUpdateLastAutoCheckDay, todayKey);
    if (!AppVersionComparator.isNewer(remoteVersion: release.version, currentVersion: cur)) {
      return AppUpdateCheckResult(status: AppUpdateCheckStatus.upToDate, currentVersion: cur, release: release);
    }
    if (isAuto && !force) {
      final ignored = await db.getPreference(kPrefUpdateIgnoredVersion);
      if (ignored != null &&
          ignored.trim().isNotEmpty &&
          AppVersionComparator.compare(ignored, release.version) == 0) {
        return AppUpdateCheckResult(status: AppUpdateCheckStatus.ignored, currentVersion: cur, release: release);
      }
    }
    return AppUpdateCheckResult(status: AppUpdateCheckStatus.hasUpdate, currentVersion: cur, release: release);
  }

  /// 持久化记录用户忽略的版本号
  Future<void> ignoreVersion(String version) async {
    final normalized = AppVersionComparator.normalize(version);
    if (normalized.isEmpty) return;
    await db.setPreference(kPrefUpdateIgnoredVersion, normalized);
  }

  /// 拉取并解析 Release 对应的 SHA-256（支持加速节点回退与页面内嵌摘要兜底）
  Future<String?> fetchExpectedSha256(
    AppReleaseInfo release, {
    CancelToken? cancelToken,
  }) async {
    final shaUrl = release.sha256AssetUrl;
    if (shaUrl == null || shaUrl.trim().isEmpty) return release.inlineSha256;

    final urls = <String>{
      ...UpdateMirrorProber.buildCandidates(
        shaUrl,
        nodes: downloadNodes,
        enableMirrors: enableMirrors,
      ).map((e) => e.url),
      shaUrl.trim(),
    };
    Object? formatErr;
    for (final url in urls) {
      try {
        final resp = await httpClient.fetchText(
          url,
          timeout: const Duration(seconds: 10),
          cancelToken: cancelToken,
        );
        final parsed = Sha256Parser.extract(resp.body, fileName: release.apkFileName);
        if (parsed != null) return parsed;
        formatErr = const FormatException('校验文件内容无效');
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
      }
    }
    if (release.inlineSha256 != null) return release.inlineSha256;
    if (formatErr != null) throw formatErr;
    throw StateError('无法获取安装包 SHA-256 校验摘要');
  }

  /// 检查本地缓存中是否已有通过真实 SHA-256 校验的目标版本 APK
  Future<({String filePath, String? expectedSha256})?> findCachedVerifiedApk(
    AppReleaseInfo release, {
    String? expectedSha256,
    CancelToken? cancelToken,
  }) async {
    final tempRoot = await _tempDirProvider();
    final updatesDir = Directory(p.join(tempRoot.path, 'yuewei_updates'));
    final safeName = AppUpdateCacheHelper.resolveApkFileName(release);
    if (!await File(p.join(updatesDir.path, safeName)).exists()) return null;

    var resolvedSha = expectedSha256 ?? release.inlineSha256;
    if ((resolvedSha == null || resolvedSha.trim().isEmpty) &&
        (release.sha256AssetUrl?.trim().isNotEmpty ?? false)) {
      try {
        resolvedSha = await fetchExpectedSha256(release, cancelToken: cancelToken);
      } catch (_) {}
    }
    return AppUpdateCacheHelper.findCachedVerifiedApk(
      updatesDir: updatesDir,
      release: release,
      expectedSha256: resolvedSha,
    );
  }

  /// 节点测速 + 多线程分片下载 APK + 并发 SHA-256 校验并按需调起原生安装器
  Future<ApkInstallOutcome> downloadAndInstallApk(
    AppReleaseInfo release, {
    DownloadProgressCallback? onProgress,
    SpeedProgressCallback? onSpeedProgress,
    CancelToken? cancelToken,
    bool installAfterDownload = true,
  }) async {
    if (cancelToken?.isCancelled == true) return AppUpdateCacheHelper.cancelledOutcome;
    final downloadUrl = release.apkDownloadUrl;
    if (downloadUrl == null || downloadUrl.trim().isEmpty) {
      return const ApkInstallOutcome(
        status: ApkInstallStatus.failed,
        statusCode: 'FAILED:NO_APK_ASSET',
        message: '该版本未附带 Android APK 安装包，请前往浏览器查看',
      );
    }

    File? partFile;
    try {
      final tempRoot = await _tempDirProvider();
      final updatesDir = Directory(p.join(tempRoot.path, 'yuewei_updates'));
      await updatesDir.create(recursive: true);

      final safeName = AppUpdateCacheHelper.resolveApkFileName(release);
      await _cleanupStaleUpdates(updatesDir, preserveFileName: safeName);

      final cached = await findCachedVerifiedApk(release, cancelToken: cancelToken);
      if (cached != null) {
        return installAfterDownload
            ? await retryInstallLocalApk(filePath: cached.filePath, expectedSha256: cached.expectedSha256)
            : AppUpdateCacheHelper.buildReadyOutcome(
                statusCode: 'CACHED_READY',
                filePath: cached.filePath,
                expectedSha256: cached.expectedSha256,
              );
      }

      final apkFile = File(p.join(updatesDir.path, safeName));
      partFile = File('${apkFile.path}.part');
      await _safeDelete(partFile);
      await _safeDelete(apkFile);

      final shaFuture = fetchExpectedSha256(release, cancelToken: cancelToken).then<({String? sha, Object? error})>(
        (v) => (sha: v, error: null),
        onError: (Object e, StackTrace _) => (sha: null, error: e),
      );
      final fallbackTotal = release.apkSizeBytes ?? -1;
      onSpeedProgress?.call(0, fallbackTotal, 0, '正在优选加速节点…');
      final targets = await _mirrorProber.probeDownloadNodes(
        downloadUrl,
        nodes: downloadNodes,
        enableMirrors: enableMirrors,
        cancelToken: cancelToken,
      );
      await _chunkedDownloader.download(
        targets: targets,
        destPartFile: partFile,
        fallbackTotalBytes: fallbackTotal,
        cancelToken: cancelToken,
        onProgress: (received, total, speed, sourceLabel) {
          onProgress?.call(received, total);
          onSpeedProgress?.call(received, total, speed, sourceLabel);
        },
      );
      if (!await partFile.exists() || await partFile.length() <= 0) {
        return const ApkInstallOutcome(
          status: ApkInstallStatus.failed,
          statusCode: 'FAILED:EMPTY_FILE',
          message: '安装包下载为空，请重试或改用浏览器下载',
        );
      }

      final shaRes = await shaFuture;
      if (shaRes.error != null) throw shaRes.error!;
      await partFile.rename(apkFile.path);

      final expectedSha = shaRes.sha?.trim().toLowerCase();
      if (expectedSha != null && expectedSha.isNotEmpty && (!installAfterDownload || !_hasCustomInstaller)) {
        if (await AppUpdateCacheHelper.isSha256Mismatch(apkFile: apkFile, expectedSha256: expectedSha)) {
          return ApkInstallOutcome.fromNativeStatus('HASH_MISMATCH');
        }
      }
      if (!installAfterDownload) {
        return AppUpdateCacheHelper.buildReadyOutcome(
          statusCode: 'DOWNLOADED_READY',
          filePath: apkFile.path,
          expectedSha256: shaRes.sha,
        );
      }
      return await retryInstallLocalApk(filePath: apkFile.path, expectedSha256: shaRes.sha);
    } on DioException catch (e) {
      await _safeDelete(partFile);
      if (CancelToken.isCancel(e)) return AppUpdateCacheHelper.cancelledOutcome;
      return ApkInstallOutcome(
        status: ApkInstallStatus.failed,
        statusCode: 'FAILED:DOWNLOAD',
        message: '下载安装包失败（${e.message ?? '网络异常'}），可改用浏览器下载',
      );
    } catch (e) {
      await _safeDelete(partFile);
      if (cancelToken?.isCancelled == true) return AppUpdateCacheHelper.cancelledOutcome;
      return ApkInstallOutcome(status: ApkInstallStatus.failed, statusCode: 'FAILED:EXCEPTION', message: '更新处理失败：$e');
    }
  }

  /// 对已落盘的 APK 直接发起原生校验与安装（适用于开启未知来源权限后继续安装）
  Future<ApkInstallOutcome> retryInstallLocalApk({
    required String filePath,
    String? expectedSha256,
  }) async {
    final status = await _installApkHandler(filePath: filePath, expectedSha256: expectedSha256);
    final outcome = ApkInstallOutcome.fromNativeStatus(
      status,
      apkFilePath: filePath,
      expectedSha256: expectedSha256,
    );
    if (outcome.status == ApkInstallStatus.hashMismatch) await _safeDelete(File(filePath));
    return outcome;
  }

  /// 使用系统浏览器打开 Release 页面
  Future<bool> openReleasePage(AppReleaseInfo release) => _openExternalUrlHandler(release.htmlUrl);

  static Future<void> _cleanupStaleUpdates(Directory dir, {String? preserveFileName}) =>
      AppUpdateCacheHelper.cleanupStaleUpdates(dir, preserveFileName: preserveFileName);

  static Future<void> _safeDelete(File? file) => AppUpdateCacheHelper.safeDelete(file);
}
