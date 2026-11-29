import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../design_system/feedback/app_feedback.dart';
import '../../design_system/tokens/soft_metrics.dart';
import '../../design_system/tokens/soft_tokens.dart';
import 'app_update_dialog_sections.dart';
import 'app_update_models.dart';
import 'app_update_service.dart';

/// 展示 Modern Soft UI v4 风格应用更新弹窗
Future<void> showAppUpdateDialog(
  BuildContext context, {
  required AppReleaseInfo release,
  required String currentVersion,
  required AppUpdateService service,
  required bool supportsInAppApkInstall,
  VoidCallback? onIgnored,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AppUpdateDialog(
      release: release,
      currentVersion: currentVersion,
      service: service,
      supportsInAppApkInstall: supportsInAppApkInstall,
      onIgnored: onIgnored,
    ),
  );
}

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.release,
    required this.currentVersion,
    required this.service,
    required this.supportsInAppApkInstall,
    this.onIgnored,
  });

  final AppReleaseInfo release;
  final String currentVersion;
  final AppUpdateService service;
  final bool supportsInAppApkInstall;
  final VoidCallback? onIgnored;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  ProviderContainer? _container;
  ProviderSubscription<AppUpdateBadgeState>? _sub;
  AppUpdateBadgeState? _ctrlState;

  CancelToken? _localCancelToken;
  bool _localDownloading = false;
  int _localReceived = 0;
  int _localTotal = -1;
  double _localSpeed = 0.0;
  String _localSource = '';
  ApkInstallOutcome? _localOutcome;

  ApkInstallOutcome? _handledOutcome;
  bool _popped = false;
  bool _movedToBackground = false;
  bool _suppressNextCancelToast = false;
  bool _cancelToastShownInListener = false;

  bool get _hasScope => _container != null;
  bool get _canInstall => widget.supportsInAppApkInstall && widget.release.hasApkAsset;

  ({bool downloading, bool isReady, int received, int total, double speed, String source, ApkInstallOutcome? outcome})
      _snapshot() {
    final st = _ctrlState;
    if (_container != null && st != null) {
      final dlRel = st.downloadingRelease;
      final dlThis = st.downloading && (dlRel == null || dlRel.version == widget.release.version);
      final ready = !dlThis && st.readyApkVersion == widget.release.version && (st.readyApkPath?.isNotEmpty ?? false);
      final rel = dlRel ?? st.availableRelease;
      final outcome = (rel != null && rel.version != widget.release.version && !ready) ? null : st.lastOutcome;
      return (
        downloading: dlThis,
        isReady: ready,
        received: dlThis ? st.receivedBytes : 0,
        total: dlThis ? st.totalBytes : -1,
        speed: dlThis ? st.bytesPerSecond : 0.0,
        source: dlThis ? st.sourceLabel : '',
        outcome: outcome,
      );
    }
    return (
      downloading: _localDownloading,
      isReady: false,
      received: _localReceived,
      total: _localTotal,
      speed: _localSpeed,
      source: _localSource,
      outcome: _localOutcome,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ProviderContainer? container;
    try {
      container = ProviderScope.containerOf(context, listen: false);
    } catch (_) {
      container = null;
    }
    if (identical(container, _container)) return;
    _sub?.close();
    _sub = null;
    _container = container;
    if (container != null) {
      _ctrlState = container.read(appUpdateControllerProvider);
      _sub = container.listen<AppUpdateBadgeState>(appUpdateControllerProvider, _onControllerChanged);
    } else {
      _ctrlState = null;
    }
  }

  @override
  void dispose() {
    _sub?.close();
    _sub = null;
    // 无 ProviderScope 隔离单测模式下才销毁局部请求；有全局控制器时后台任务绝不随关窗中断
    if (!_hasScope) _localCancelToken?.cancel('dialog_disposed');
    super.dispose();
  }

  void _popDialog() {
    if (_popped || !mounted) return;
    _popped = true;
    Navigator.of(context).pop();
  }

  void _onControllerChanged(AppUpdateBadgeState? prev, AppUpdateBadgeState next) {
    if (!mounted) return;
    setState(() => _ctrlState = next);
    final wasDl = prev != null &&
        prev.downloading &&
        (prev.downloadingRelease == null || prev.downloadingRelease!.version == widget.release.version);
    if (wasDl && !next.downloading && next.lastOutcome != null) _consumeOutcome(next.lastOutcome!);
  }

  void _consumeOutcome(ApkInstallOutcome outcome, {bool requireStartedCode = true}) {
    if (!mounted || identical(outcome, _handledOutcome)) return;
    _handledOutcome = outcome;
    if (outcome.status == ApkInstallStatus.started && (!requireStartedCode || outcome.statusCode == 'STARTED')) {
      AppFeedback.showToast(context, outcome.message);
      _popDialog();
      return;
    }
    if (outcome.status == ApkInstallStatus.cancelled) {
      if (_suppressNextCancelToast) {
        _suppressNextCancelToast = false;
        return;
      }
      _cancelToastShownInListener = true;
      AppFeedback.showToast(context, '已取消下载');
    }
  }

  Future<void> _startInAppUpdate(bool isDownloading, bool isReady) async {
    if (isDownloading) return;
    final container = _container;
    if (container != null) {
      _handledOutcome = null;
      _suppressNextCancelToast = false;
      final ctrl = container.read(appUpdateControllerProvider.notifier);
      final outcome = isReady
          ? await ctrl.installReadyApk(widget.release)
          : await ctrl.startBackgroundDownload(widget.release, installWhenReady: true);
      if (mounted) _consumeOutcome(outcome);
      return;
    }
    await _startLocalUpdate();
  }

  Future<void> _startLocalUpdate() async {
    final cachedPath = _localOutcome?.apkFilePath;
    if (_localOutcome?.status == ApkInstallStatus.needInstallPermission && (cachedPath?.isNotEmpty ?? false)) {
      setState(() => _localDownloading = true);
      final retry = await widget.service.retryInstallLocalApk(
        filePath: cachedPath!,
        expectedSha256: _localOutcome?.expectedSha256,
      );
      if (!mounted) return;
      setState(() { _localDownloading = false; _localOutcome = retry; });
      _consumeOutcome(retry, requireStartedCode: false);
      return;
    }

    final token = CancelToken();
    setState(() {
      _localCancelToken = token;
      _localDownloading = true;
      _localReceived = 0;
      _localTotal = widget.release.apkSizeBytes ?? -1;
      _localSpeed = 0.0;
      _localSource = '正在优选加速节点…';
      _localOutcome = null;
    });

    final outcome = await widget.service.downloadAndInstallApk(
      widget.release,
      cancelToken: token,
      onSpeedProgress: (r, t, s, label) {
        if (mounted) setState(() { _localReceived = r; _localTotal = t; _localSpeed = s; _localSource = label; });
      },
    );
    if (!mounted) return;
    _localCancelToken = null;
    setState(() { _localDownloading = false; _localOutcome = outcome; });
    _consumeOutcome(outcome, requireStartedCode: false);
  }

  void _moveToBackground() {
    _movedToBackground = true;
    AppFeedback.showToast(context, '已转入后台高速下载，完成后提示安装');
    _popDialog();
  }

  void _cancelDownload() {
    final container = _container;
    if (container != null) {
      _cancelToastShownInListener = false;
      container.read(appUpdateControllerProvider.notifier).cancelBackgroundDownload();
      if (!_cancelToastShownInListener && mounted) {
        _suppressNextCancelToast = true;
        AppFeedback.showToast(context, '已取消下载');
      }
      return;
    }
    _localCancelToken?.cancel('user_cancelled');
  }

  Future<void> _openInBrowser() async {
    final ok = await widget.service.openReleasePage(widget.release);
    if (!mounted) return;
    if (!ok) {
      AppFeedback.showToast(context, '无法拉起系统浏览器，请手动访问 GitHub Release', isError: true);
    } else {
      _popDialog();
    }
  }

  Future<void> _ignoreThisVersion() async {
    if (_container != null && widget.onIgnored == null) {
      await _container!.read(appUpdateControllerProvider.notifier).ignoreRelease(widget.release);
    } else {
      await widget.service.ignoreVersion(widget.release.version);
      widget.onIgnored?.call();
    }
    if (!mounted) return;
    AppFeedback.showToast(context, '已忽略 v${widget.release.version}');
    _popDialog();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final release = widget.release;
    final snap = _snapshot();
    final showBanner = !snap.downloading &&
        snap.outcome != null &&
        snap.outcome!.status != ApkInstallStatus.cancelled &&
        snap.outcome!.status != ApkInstallStatus.started;

    return PopScope(
      canPop: _hasScope || !snap.downloading,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _hasScope && snap.downloading && !_movedToBackground) {
          _movedToBackground = true;
          AppFeedback.showToast(context, '已转入后台高速下载，完成后提示安装');
        }
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(24.0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380.0),
          child: Container(
            padding: const EdgeInsets.all(SoftSpacing.xl),
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: BorderRadius.circular(SoftRadius.card),
              border: Border.all(color: tokens.borderSubtle, width: 0.9),
              boxShadow: [BoxShadow(color: tokens.shadowColor, blurRadius: 28.0, offset: const Offset(0, 12))],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                UpdateDialogHeader(release: release),
                const SizedBox(height: SoftSpacing.md),
                UpdateVersionPillsRow(currentVersion: widget.currentVersion, release: release),
                const SizedBox(height: SoftSpacing.md),
                UpdateReleaseNotesBox(releaseNotes: release.releaseNotes),
                if (snap.downloading) ...[
                  const SizedBox(height: SoftSpacing.md),
                  UpdateDownloadProgressBar(receivedBytes: snap.received, totalBytes: snap.total, bytesPerSecond: snap.speed, sourceLabel: snap.source),
                ] else if (snap.isReady) ...[
                  const SizedBox(height: SoftSpacing.md),
                  const UpdateReadyBanner(),
                ],
                if (showBanner) ...[const SizedBox(height: SoftSpacing.md), UpdateStatusBanner(outcome: snap.outcome!)],
                const SizedBox(height: SoftSpacing.lg),
                UpdateDialogActions(
                  downloading: snap.downloading,
                  canInAppInstall: _canInstall,
                  lastOutcome: snap.outcome,
                  isReady: snap.isReady,
                  onStartInAppUpdate: () => _startInAppUpdate(snap.downloading, snap.isReady),
                  onBackgroundDownload: _hasScope ? _moveToBackground : null,
                  onCancelDownload: _cancelDownload,
                  onOpenInBrowser: _openInBrowser,
                  onIgnoreVersion: _ignoreThisVersion,
                  onLater: _popDialog,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
