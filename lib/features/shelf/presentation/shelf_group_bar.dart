import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/shelf_group_dao.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';

/// 书架水平自定义分组胶囊筛选栏（使用 SingleChildScrollView 避免产生额外 SliverPadding 影响列表测试定位）
class ShelfGroupBar extends StatelessWidget {
  const ShelfGroupBar({
    super.key,
    required this.groups,
    required this.selectedGroupId,
    required this.totalBookCount,
    required this.groupBookCounts,
    required this.onSelectGroup,
    required this.onManageGroups,
  });

  final List<ShelfGroup> groups;
  final String? selectedGroupId;
  final int totalBookCount;
  final Map<String, int> groupBookCounts;
  final ValueChanged<String?> onSelectGroup;
  final VoidCallback onManageGroups;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36.0,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.xl),
        child: Row(
          children: [
            _GroupCapsule(
              label: '全部（$totalBookCount）',
              selected: selectedGroupId == null,
              onTap: () => onSelectGroup(null),
            ),
            for (final group in groups) ...[
              const SizedBox(width: 8.0),
              _GroupCapsule(
                label: '${group.name}（${groupBookCounts[group.id] ?? 0}）',
                selected: selectedGroupId == group.id,
                onTap: () => onSelectGroup(group.id),
              ),
            ],
            const SizedBox(width: 8.0),
            _ManageGroupChip(onTap: onManageGroups),
          ],
        ),
      ),
    );
  }
}

class _GroupCapsule extends StatelessWidget {
  const _GroupCapsule({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(SoftRadius.pill),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 6.0),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? tokens.accent : tokens.surface,
              borderRadius: BorderRadius.circular(SoftRadius.pill),
              border: Border.all(color: selected ? tokens.accent : tokens.borderSubtle, width: 0.9),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: SoftTypography.caption.copyWith(
                color: selected ? tokens.onAccent : tokens.textSecondary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ManageGroupChip extends StatelessWidget {
  const _ManageGroupChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Semantics(
      button: true,
      label: '管理书架分组',
      child: Tooltip(
        message: '管理书架分组',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(SoftRadius.pill),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
              decoration: BoxDecoration(
                color: tokens.card,
                borderRadius: BorderRadius.circular(SoftRadius.pill),
                border: Border.all(color: tokens.borderSubtle, width: 0.9),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.drive_file_rename_outline_rounded, size: 14.0, color: tokens.accent),
                  const SizedBox(width: 4.0),
                  Text('管理', style: SoftTypography.caption.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 批量移动分组底部选择器（包含「未分组 / 移出分组」与全部自定义分组）
Future<String?> showShelfGroupPickerSheet(
  BuildContext context, {
  required AppDatabase db,
  required int selectedCount,
  required String? currentGroupId,
}) {
  return SoftBottomSheet.show<String>(
    context,
    title: '移动至分组',
    subtitle: '为已选 $selectedCount 本书指定分组',
    headerIcon: Icons.drive_file_move_outlined,
    maxHeightFactor: 0.65,
    builder: (sheetCtx) {
      return StreamBuilder<List<ShelfGroup>>(
        stream: db.watchShelfGroups(),
        builder: (context, snap) {
          final groups = snap.data ?? const <ShelfGroup>[];
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.sm, SoftSpacing.xl, SoftSpacing.xl),
            children: [
              _PickerRow(
                icon: Icons.layers_clear_outlined,
                title: '未分组',
                subtitle: '移出当前自定义分组',
                onTap: () => Navigator.of(sheetCtx).pop(''),
              ),
              for (final g in groups)
                _PickerRow(
                  icon: Icons.folder_outlined,
                  title: g.name,
                  selected: g.id == currentGroupId,
                  onTap: () => Navigator.of(sheetCtx).pop(g.id),
                ),
            ],
          );
        },
      );
    },
  );
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.selected = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(SoftRadius.control),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.sm, vertical: 12.0),
        child: Row(
          children: [
            Icon(icon, size: 20.0, color: selected ? tokens.accent : tokens.textSecondary),
            const SizedBox(width: SoftSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: SoftTypography.body.copyWith(
                      color: selected ? tokens.accent : tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null)
                    Text(subtitle!, style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
                ],
              ),
            ),
            if (selected) Icon(Icons.check_rounded, size: 18.0, color: tokens.accent),
          ],
        ),
      ),
    );
  }
}
