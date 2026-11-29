import 'package:flutter/material.dart';
import '../../design_system/components/soft_button.dart';
import '../../design_system/tokens/soft_metrics.dart';
import '../../design_system/tokens/soft_tokens.dart';
import 'app_update_models.dart';

/// 更新弹窗顶部标题区
class UpdateDialogHeader extends StatelessWidget {
  const UpdateDialogHeader({super.key, required this.release});

  final AppReleaseInfo release;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Row(
      children: [
        Container(
          width: 40.0,
          height: 40.0,
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: BorderRadius.circular(SoftRadius.control),
          ),
          child: Icon(Icons.system_update_rounded, color: tokens.accent, size: 22.0),
        ),
        const SizedBox(width: SoftSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('APP UPDATE', style: SoftTypography.eyebrow.copyWith(color: tokens.accent)),
              Text(
                '发现新版本 ${release.tagName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SoftTypography.sectionTitle.copyWith(color: tokens.textPrimary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 新旧版本与安装包体积胶囊行
class UpdateVersionPillsRow extends StatelessWidget {
  const UpdateVersionPillsRow({
    super.key,
    required this.currentVersion,
    required this.release,
  });

  final String currentVersion;
  final AppReleaseInfo release;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final sizeText = release.formattedApkSize;
    return Wrap(
      spacing: SoftSpacing.sm,
      runSpacing: SoftSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _VersionPill(
          label: 'v${AppVersionComparator.normalize(currentVersion)}',
          bg: tokens.surface,
          fg: tokens.textSecondary,
        ),
        Icon(Icons.arrow_forward_rounded, size: 14.0, color: tokens.textTertiary),
        _VersionPill(label: 'v${release.version}', bg: tokens.accentSoft, fg: tokens.accent),
        if (sizeText.isNotEmpty)
          _VersionPill(label: sizeText, bg: tokens.surface, fg: tokens.textTertiary),
      ],
    );
  }
}

/// 更新日志摘要卡片
class UpdateReleaseNotesBox extends StatelessWidget {
  const UpdateReleaseNotesBox({super.key, required this.releaseNotes});

  final String releaseNotes;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final notes = releaseNotes.isEmpty ? '包含核心稳定性加固、双端体验优化与细节修复。' : releaseNotes;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 170.0),
      padding: const EdgeInsets.all(SoftSpacing.md),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(SoftRadius.subCard),
        border: Border.all(color: tokens.borderSubtle, width: 0.7),
      ),
      child: SingleChildScrollView(
        child: Text(notes, style: SoftTypography.body.copyWith(color: tokens.textSecondary)),
      ),
    );
  }
}

/// APK 实时下载进度区
class UpdateDownloadProgressBar extends StatelessWidget {
  const UpdateDownloadProgressBar({
    super.key,
    required this.receivedBytes,
    required this.totalBytes,
    this.bytesPerSecond = 0.0,
    this.sourceLabel = '',
  });

  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final String sourceLabel;

  /// 将字节每秒速率格式化为易读字符串
  static String formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '';
    if (bytesPerSecond < 1024) return '${bytesPerSecond.round()} B/s';
    if (bytesPerSecond < 1024 * 1024) {
      return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final progress = totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
    final pctText = progress != null ? '${(progress * 100).round()}%' : '下载中...';
    final detailText = totalBytes > 0
        ? '${AppReleaseInfo.formatByteSize(receivedBytes)} / ${AppReleaseInfo.formatByteSize(totalBytes)}'
        : AppReleaseInfo.formatByteSize(receivedBytes);
    final speedText = formatSpeed(bytesPerSecond);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('正在下载安装包 · $pctText', style: SoftTypography.caption.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w600)),
            Text(detailText, style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
          ],
        ),
        const SizedBox(height: SoftSpacing.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(SoftRadius.pill),
          child: LinearProgressIndicator(value: progress, minHeight: 7.0, backgroundColor: tokens.surface, valueColor: AlwaysStoppedAnimation<Color>(tokens.accent)),
        ),
        if (sourceLabel.isNotEmpty || speedText.isNotEmpty) ...[
          const SizedBox(height: SoftSpacing.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(sourceLabel.isNotEmpty ? sourceLabel : '加速通道', overflow: TextOverflow.ellipsis, style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
              ),
              if (speedText.isNotEmpty)
                Text(speedText, style: SoftTypography.micro.copyWith(color: tokens.accent, fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ],
    );
  }
}

/// 后台预下载校验就绪提示条
class UpdateReadyBanner extends StatelessWidget {
  const UpdateReadyBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.md, vertical: SoftSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(SoftRadius.control),
        border: Border.all(color: tokens.success.withValues(alpha: 0.25), width: 0.8),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_rounded, size: 17.0, color: tokens.success),
          const SizedBox(width: SoftSpacing.sm),
          Expanded(
            child: Text('安装包已后台准备就绪 · 点击即可秒装', style: SoftTypography.caption.copyWith(color: tokens.success, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

/// 权限引导或失败状态提示条
class UpdateStatusBanner extends StatelessWidget {
  const UpdateStatusBanner({super.key, required this.outcome});

  final ApkInstallOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final isPermission = outcome.status == ApkInstallStatus.needInstallPermission;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.md, vertical: SoftSpacing.sm),
      decoration: BoxDecoration(
        color: isPermission ? tokens.accentSoft : tokens.dangerSoft,
        borderRadius: BorderRadius.circular(SoftRadius.control),
      ),
      child: Text(
        outcome.message,
        style: SoftTypography.caption.copyWith(color: isPermission ? tokens.accent : tokens.danger),
      ),
    );
  }
}

/// 弹窗底部动作区（按平台、就绪与下载状态动态呈现）
class UpdateDialogActions extends StatelessWidget {
  const UpdateDialogActions({
    super.key,
    required this.downloading,
    required this.canInAppInstall,
    required this.lastOutcome,
    required this.onStartInAppUpdate,
    required this.onCancelDownload,
    required this.onOpenInBrowser,
    required this.onIgnoreVersion,
    required this.onLater,
    this.isReady = false,
    this.onBackgroundDownload,
  });

  final bool downloading;
  final bool canInAppInstall;
  final ApkInstallOutcome? lastOutcome;
  final VoidCallback onStartInAppUpdate;
  final VoidCallback onCancelDownload;
  final VoidCallback onOpenInBrowser;
  final VoidCallback onIgnoreVersion;
  final VoidCallback onLater;
  final bool isReady;
  final VoidCallback? onBackgroundDownload;

  @override
  Widget build(BuildContext context) {
    if (downloading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onBackgroundDownload != null) ...[
            SoftButton(label: '后台下载', icon: Icons.downloading_rounded, tone: SoftButtonTone.primary, expand: true, onPressed: onBackgroundDownload),
            const SizedBox(height: SoftSpacing.sm),
          ],
          SoftButton(label: '取消下载', icon: Icons.close_rounded, tone: SoftButtonTone.tonal, compact: onBackgroundDownload != null, expand: true, onPressed: onCancelDownload),
        ],
      );
    }

    final needPerm = lastOutcome?.status == ApkInstallStatus.needInstallPermission;
    final showFallbackBrowser = canInAppInstall &&
        lastOutcome != null &&
        lastOutcome!.status != ApkInstallStatus.cancelled &&
        lastOutcome!.status != ApkInstallStatus.started;
    final (primaryLabel, primaryIcon, primaryTap) = canInAppInstall
        ? (
            needPerm ? '继续安装' : (isReady ? '立即安装' : '立即更新'),
            needPerm ? Icons.install_mobile_rounded : (isReady ? Icons.bolt_rounded : Icons.download_rounded),
            onStartInAppUpdate,
          )
        : ('浏览器下载', Icons.open_in_new_rounded, onOpenInBrowser);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SoftButton(label: primaryLabel, icon: primaryIcon, tone: SoftButtonTone.primary, expand: true, onPressed: primaryTap),
        if (showFallbackBrowser) ...[
          const SizedBox(height: SoftSpacing.sm),
          SoftButton(label: '浏览器下载', icon: Icons.open_in_new_rounded, tone: SoftButtonTone.tonal, compact: true, expand: true, onPressed: onOpenInBrowser),
        ],
        const SizedBox(height: SoftSpacing.sm),
        Row(
          children: [
            Expanded(child: SoftButton(label: '忽略此版本', tone: SoftButtonTone.ghost, compact: true, onPressed: onIgnoreVersion)),
            const SizedBox(width: SoftSpacing.sm),
            Expanded(child: SoftButton(label: '稍后再说', tone: SoftButtonTone.tonal, compact: true, onPressed: onLater)),
          ],
        ),
      ],
    );
  }
}

class _VersionPill extends StatelessWidget {
  const _VersionPill({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(SoftRadius.pill)),
      child: Text(label, style: SoftTypography.micro.copyWith(color: fg)),
    );
  }
}
