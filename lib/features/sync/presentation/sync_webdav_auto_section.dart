import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../settings/presentation/settings_tiles.dart';
import '../webdav_auto_sync_scheduler.dart';

/// WebDAV 无感自动同步配置区（嵌入 WebDAV 同步卡片下方，严控 <= 250 行）
class SyncWebdavAutoSection extends ConsumerWidget {
  const SyncWebdavAutoSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = SoftTokens.of(context);
    final state = ref.watch(webdavAutoSyncControllerProvider);
    final ctrl = ref.read(webdavAutoSyncControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSwitchTile(
          icon: Icons.sync_rounded,
          title: '无感自动同步',
          subtitle: '开启后按冷却策略自动合并阅读进度、批注与书架分组',
          value: state.enabled,
          onChanged: ctrl.setEnabled,
        ),
        if (!state.isConfigured) ...[
          const SizedBox(height: SoftSpacing.xs),
          _buildUnconfiguredHint(tokens),
        ],
        const SizedBox(height: SoftSpacing.xs),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          opacity: state.enabled ? 1.0 : 0.62,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Divider(height: 1.0, color: tokens.borderSubtle),
              if (!state.enabled)
                Padding(
                  padding: const EdgeInsets.only(top: 8.0, bottom: 2.0),
                  child: Text(
                    '总开关关闭时子策略已暂停，开启后自动恢复既有配置',
                    style: SoftTypography.micro.copyWith(color: tokens.textSecondary),
                  ),
                ),
              SettingsSwitchTile(
                icon: Icons.rocket_launch_outlined,
                title: '冷启动静默同步',
                subtitle: '应用启动约 6 秒后静默拉取云端快照并无损合并',
                value: state.enabled ? state.onLaunch : false,
                onChanged: state.enabled ? ctrl.setOnLaunch : null,
              ),
              Divider(height: 1.0, color: tokens.borderSubtle),
              SettingsSwitchTile(
                icon: Icons.menu_book_rounded,
                title: '退出阅读器合并上传',
                subtitle: '返回书架防抖 1.5 秒后先合再传，避免多端进度覆盖',
                value: state.enabled ? state.onReaderExit : false,
                onChanged: state.enabled ? ctrl.setOnReaderExit : null,
              ),
              Divider(height: 1.0, color: tokens.borderSubtle),
              SettingsSwitchTile(
                icon: Icons.wifi_rounded,
                title: '仅 Wi-Fi 自动同步',
                subtitle: '移动蜂窝网络下跳过自动拉取与上传以节省流量',
                value: state.enabled ? state.wifiOnly : false,
                onChanged: state.enabled ? ctrl.setWifiOnly : null,
              ),
              Divider(height: 1.0, color: tokens.borderSubtle),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(Icons.timer_outlined, size: 20.0, color: tokens.textSecondary),
                      const SizedBox(width: SoftSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '最短同步冷却间隔',
                              style: SoftTypography.body.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '间隔内跳过自动触发，防止频繁请求（当前 ${state.intervalMinutes} 分钟）',
                              style: SoftTypography.micro.copyWith(color: tokens.textTertiary),
                            ),
                          ],
                        ),
                      ),
                    ]),
                    const SizedBox(height: SoftSpacing.sm),
                    _buildIntervalBar(tokens, state.intervalMinutes, ctrl.setIntervalMinutes),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: SoftSpacing.xs),
        _buildStatusBanner(tokens, state),
      ],
    );
  }

  Widget _buildUnconfiguredHint(SoftTokens tokens) {
    return Container(
      key: const Key('webdav_auto_sync_unconfigured_hint'),
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
      decoration: BoxDecoration(
        color: tokens.accentSoft.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(SoftRadius.control),
        border: Border.all(color: tokens.accent.withValues(alpha: 0.35), width: 1.0),
      ),
      child: Row(children: [
        Icon(Icons.info_outline_rounded, size: 16.0, color: tokens.accent),
        const SizedBox(width: 8.0),
        Expanded(
          child: Text(
            '请先保存上方 WebDAV 配置，方可启用后台自动同步',
            style: SoftTypography.caption.copyWith(color: tokens.textPrimary),
          ),
        ),
      ]),
    );
  }

  Widget _buildIntervalBar(
    SoftTokens tokens,
    int currentMinutes,
    ValueChanged<int> onSelect,
  ) {
    return Container(
      padding: const EdgeInsets.all(4.0),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(SoftRadius.subCard),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      child: Row(
        children: kWebdavAutoSyncIntervalOptions.map((minutes) {
          final selected = currentMinutes == minutes;
          return Expanded(
            child: InkWell(
              key: Key('webdav_auto_interval_${minutes}m'),
              borderRadius: BorderRadius.circular(SoftRadius.control),
              onTap: () => onSelect(minutes),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 7.0),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? tokens.accentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(SoftRadius.control),
                ),
                child: Text(
                  '$minutes 分钟',
                  style: SoftTypography.caption.copyWith(
                    color: selected ? tokens.accent : tokens.textSecondary,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }

  Widget _buildStatusBanner(SoftTokens tokens, WebdavAutoSyncState state) {
    final timeLabel = state.formatLastSyncLabel();
    final note = state.isRunning
        ? '正在后台静默同步云端快照...'
        : (state.lastNote.isNotEmpty
            ? state.lastNote
            : (state.enabled ? '已就绪，异常将静默记录不打扰阅读' : '默认关闭，开启后将在冷启动与退页自动触发'));
    return Container(
      key: const Key('webdav_auto_sync_status_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(SoftRadius.control),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '上次自动同步：$timeLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: SoftTypography.caption.copyWith(
              color: state.lastSyncAtMs != null ? tokens.accent : tokens.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2.0),
          Text(
            note,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: SoftTypography.micro.copyWith(color: tokens.textTertiary),
          ),
        ],
      ),
    );
  }
}
