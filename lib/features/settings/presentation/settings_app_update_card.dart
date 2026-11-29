import 'package:flutter/material.dart';
import '../../../core/platform/host_bridge.dart';
import '../../../design_system/components/soft_card.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../update/app_update_dialog_sections.dart';
import '../../update/app_update_provider.dart';
import 'settings_tiles.dart';

/// 设置页应用版本信息、后台更新状态与 Wi-Fi 预下载开关卡片
class SettingsAppUpdateCard extends StatelessWidget {
  const SettingsAppUpdateCard({
    super.key,
    required this.caps,
    required this.updateState,
    required this.onTapUpdate,
    required this.onToggleWifiAutoDownload,
  });

  final HostCapabilities caps;
  final AppUpdateBadgeState updateState;
  final VoidCallback onTapUpdate;
  final ValueChanged<bool> onToggleWifiAutoDownload;

  bool get _isReadyForInstall {
    final readyVer = updateState.readyApkVersion;
    final readyPath = updateState.readyApkPath;
    if (updateState.downloading) return false;
    if (readyVer == null || readyVer.isEmpty) return false;
    if (readyPath == null || readyPath.isEmpty) return false;
    final available = updateState.availableRelease;
    return available == null || available.version == readyVer;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final isDownloading = updateState.downloading;
    final isReady = _isReadyForInstall;
    final available = updateState.availableRelease;

    final String navTitle;
    final String navSubtitle;
    final Widget? navTrailing;

    if (isDownloading) {
      final total = updateState.totalBytes;
      final pctText = total > 0
          ? '${((updateState.receivedBytes / total).clamp(0.0, 1.0) * 100).round()}%'
          : '准备中';
      final speedText =
          UpdateDownloadProgressBar.formatSpeed(updateState.bytesPerSecond);
      navTitle = '检查应用更新';
      navSubtitle = speedText.isNotEmpty
          ? '正在后台下载 · $pctText · $speedText'
          : '正在后台下载 · $pctText';
      navTrailing = _StatusPill(
        label: pctText,
        bg: tokens.accentSoft,
        fg: tokens.accent,
      );
    } else if (updateState.checking) {
      navTitle = '正在检查应用更新...';
      navSubtitle = available != null
          ? '发现新版本 v${available.version}，点击查看更新详情'
          : '当前版本 v${caps.versionName} · 从 GitHub Releases 检查更新';
      navTrailing = SizedBox(
        width: 16.0,
        height: 16.0,
        child: CircularProgressIndicator(
          strokeWidth: 2.0,
          valueColor: AlwaysStoppedAnimation<Color>(tokens.accent),
        ),
      );
    } else if (isReady) {
      final readyVer = updateState.readyApkVersion!;
      navTitle = '检查应用更新';
      navSubtitle = '新版本 v$readyVer 已就绪 · 点击立即安装';
      navTrailing = _StatusPill(
        label: '已就绪 v$readyVer',
        bg: tokens.success.withValues(alpha: 0.14),
        fg: tokens.success,
      );
    } else if (available != null) {
      navTitle = '检查应用更新';
      navSubtitle = '发现新版本 v${available.version}，点击查看更新详情';
      navTrailing = _StatusPill(
        label: 'NEW v${available.version}',
        bg: tokens.accentSoft,
        fg: tokens.accent,
      );
    } else {
      navTitle = '检查应用更新';
      navSubtitle = '当前版本 v${caps.versionName} · 从 GitHub Releases 检查更新';
      navTrailing = null;
    }

    final double? dlProgress = isDownloading && updateState.totalBytes > 0
        ? (updateState.receivedBytes / updateState.totalBytes).clamp(0.0, 1.0)
        : null;

    return SoftCard(
      padding: const EdgeInsets.symmetric(
        horizontal: SoftSpacing.lg,
        vertical: SoftSpacing.md,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 40.0,
                height: 40.0,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(12.0),
                ),
                child: Icon(Icons.menu_book_rounded, color: tokens.accent),
              ),
              const SizedBox(width: SoftSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '阅微 · Yuewei',
                      style: SoftTypography.cardTitle
                          .copyWith(color: tokens.textPrimary),
                    ),
                    const SizedBox(height: 2.0),
                    Text(
                      'v${caps.versionName} (${caps.versionCode}) · ${caps.platform.toUpperCase()} · 静谧纸感阅读器',
                      style: SoftTypography.micro
                          .copyWith(color: tokens.textTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: SoftSpacing.md),
          Divider(height: 1.0, color: tokens.borderSubtle),
          SettingsNavTile(
            icon: Icons.system_update_alt_rounded,
            title: navTitle,
            subtitle: navSubtitle,
            trailing: navTrailing,
            onTap: (updateState.checking && !isDownloading) ? null : onTapUpdate,
          ),
          if (isDownloading) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: SoftSpacing.sm),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(SoftRadius.pill),
                child: LinearProgressIndicator(
                  value: dlProgress,
                  minHeight: 3.5,
                  backgroundColor: tokens.surface,
                  valueColor: AlwaysStoppedAnimation<Color>(tokens.accent),
                ),
              ),
            ),
          ],
          Divider(height: 1.0, color: tokens.borderSubtle),
          SettingsSwitchTile(
            icon: Icons.wifi_rounded,
            title: 'Wi-Fi 自动后台更新',
            subtitle: '仅在 Wi-Fi 下发现新版本时后台高速预下载安装包，零流量打扰',
            value: updateState.wifiAutoDownloadEnabled,
            onChanged: onToggleWifiAutoDownload,
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 8.0,
        vertical: 3.0,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(SoftRadius.pill),
      ),
      child: Text(
        label,
        style: SoftTypography.micro.copyWith(color: fg),
      ),
    );
  }
}
