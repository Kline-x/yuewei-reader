import 'package:flutter/material.dart';
import '../../../design_system/components/soft_button.dart';
import '../../../design_system/components/soft_card.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../shelf/data/shelf_auto_update_scheduler.dart';
import 'settings_tiles.dart';

/// 设置页冷启动自动追更与仅 Wi-Fi 预缓设置卡（严控 <= 350 行）
class SettingsAutoUpdateCard extends StatelessWidget {
  const SettingsAutoUpdateCard({
    super.key,
    required this.state,
    required this.onToggleEnabled,
    required this.onSelectInterval,
    required this.onToggleWifiOnly,
    required this.onRunNow,
    this.nowProvider,
  });

  final ShelfAutoUpdateState state;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<int> onSelectInterval;
  final ValueChanged<bool> onToggleWifiOnly;
  final VoidCallback onRunNow;
  final DateTime Function()? nowProvider;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final lastRunLabel = state.formatLastRunLabel(now: nowProvider?.call());

    return SoftCard(
      padding: const EdgeInsets.symmetric(
        horizontal: SoftSpacing.lg,
        vertical: SoftSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSwitchTile(
            icon: Icons.autorenew_rounded,
            title: '冷启动自动静默追更',
            subtitle: '启动应用时按冷却间隔后台检查书架连载新章节',
            value: state.enabled,
            onChanged: onToggleEnabled,
          ),
          Divider(height: 1.0, color: tokens.borderSubtle),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.schedule_outlined,
                      size: 20.0,
                      color: tokens.textSecondary,
                    ),
                    const SizedBox(width: SoftSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '追更冷却间隔',
                            style: SoftTypography.body.copyWith(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '间隔内冷启动将静默跳过（当前每 ${state.intervalHours} 小时）',
                            style: SoftTypography.micro
                                .copyWith(color: tokens.textTertiary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: SoftSpacing.sm),
                _buildIntervalSegmentedBar(tokens),
              ],
            ),
          ),
          Divider(height: 1.0, color: tokens.borderSubtle),
          SettingsSwitchTile(
            icon: Icons.wifi_rounded,
            title: '仅 Wi-Fi 自动预缓最新 3 章',
            subtitle: '发现更新后仅在 Wi-Fi 环境静默预缓最新 3 章',
            value: state.wifiOnlyPrecache,
            onChanged: onToggleWifiOnly,
          ),
          Divider(height: 1.0, color: tokens.borderSubtle),
          Padding(
            padding: const EdgeInsets.only(top: SoftSpacing.md, bottom: 4.0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '上次自动追更：$lastRunLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: SoftTypography.caption.copyWith(
                          color: tokens.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        state.isRunning ? '正在静默核查书架最新章节...' : '异常静默忽略，不打扰阅读体验',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: SoftTypography.micro
                            .copyWith(color: tokens.textTertiary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: SoftSpacing.sm),
                SoftButton(
                  key: const Key('settings_auto_update_run_now_btn'),
                  label: state.isRunning ? '检查中...' : '立即检查追更',
                  icon: Icons.bolt_rounded,
                  tone: SoftButtonTone.tonal,
                  compact: true,
                  isLoading: state.isRunning,
                  onPressed: state.isRunning ? null : onRunNow,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIntervalSegmentedBar(SoftTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(4.0),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(SoftRadius.subCard),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      child: Row(
        children: kAutoUpdateIntervalOptions.map((hours) {
          final selected = state.intervalHours == hours;
          return Expanded(
            child: InkWell(
              key: Key('auto_update_interval_${hours}h'),
              borderRadius: BorderRadius.circular(SoftRadius.control),
              onTap: () => onSelectInterval(hours),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 8.0),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? tokens.accentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(SoftRadius.control),
                ),
                child: Text(
                  '${hours}h',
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
}
