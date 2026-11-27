import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../design_system/components/empty_error_view.dart';
import '../../../design_system/components/soft_button.dart';
import '../../../design_system/components/soft_card.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../data/shelf_repository.dart';

/// 书架顶部品牌头栏
class ShelfHeaderBar extends StatelessWidget {
  const ShelfHeaderBar({
    super.key,
    required this.isGridView,
    required this.onTapSearch,
    required this.onTapSources,
    required this.onToggleView,
    this.onTapImport,
  });

  final bool isGridView;
  final VoidCallback onTapSearch;
  final VoidCallback onTapSources;
  final VoidCallback onToggleView;
  final VoidCallback? onTapImport;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.md, SoftSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('YUEWEI', style: SoftTypography.eyebrow.copyWith(color: tokens.accent)),
                const SizedBox(height: 2.0),
                Text('阅微', style: SoftTypography.displayTitle.copyWith(color: tokens.textPrimary)),
              ],
            ),
          ),
          IconButton(
            tooltip: '搜索找书',
            constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
            onPressed: onTapSearch,
            icon: Icon(Icons.search_rounded, color: tokens.textPrimary),
          ),
          if (onTapImport != null)
            IconButton(
              tooltip: '导入与传书',
              constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
              onPressed: onTapImport,
              icon: Icon(Icons.drive_folder_upload_outlined, color: tokens.textPrimary),
            ),
          IconButton(
            tooltip: '书源中心',
            constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
            onPressed: onTapSources,
            icon: Icon(Icons.dns_outlined, color: tokens.textPrimary),
          ),
          IconButton(
            tooltip: isGridView ? '切换列表视图' : '切换网格视图',
            constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
            onPressed: onToggleView,
            icon: Icon(isGridView ? Icons.view_agenda_outlined : Icons.grid_view_rounded, color: tokens.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// 书架多选模式顶部操作栏（左上角取消/退出、已选数量及全选/反选）
class ShelfSelectionTopBar extends StatelessWidget {
  const ShelfSelectionTopBar({
    super.key,
    required this.selectedCount,
    required this.allVisibleSelected,
    required this.hasVisibleBooks,
    required this.onCancel,
    required this.onToggleSelectAll,
    required this.onInvertSelection,
  });

  final int selectedCount;
  final bool allVisibleSelected;
  final bool hasVisibleBooks;
  final VoidCallback onCancel;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onInvertSelection;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Padding(
      padding: const EdgeInsets.all(SoftSpacing.md),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: onCancel,
            icon: Icon(Icons.close_rounded, size: 18.0, color: tokens.textPrimary),
            label: Text('取消', style: SoftTypography.body.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 4.0),
          Expanded(
            child: Text(
              '已选 $selectedCount 本',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: SoftTypography.sectionTitle.copyWith(color: tokens.accent, fontSize: 16.0),
            ),
          ),
          TextButton(
            onPressed: hasVisibleBooks ? onToggleSelectAll : null,
            child: Text(
              allVisibleSelected ? '全不选' : '全选',
              style: SoftTypography.caption.copyWith(
                color: hasVisibleBooks ? tokens.accent : tokens.textTertiary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton(
            onPressed: hasVisibleBooks ? onInvertSelection : null,
            child: Text(
              '反选',
              style: SoftTypography.caption.copyWith(
                color: hasVisibleBooks ? tokens.textPrimary : tokens.textTertiary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 书架 Bento 双卡阅读看板（实时监听今日阅读分钟数与藏书均读进度，支持直达阅读统计洞察）
class ShelfBentoBoard extends StatelessWidget {
  const ShelfBentoBoard({
    super.key,
    required this.db,
    required this.books,
    this.onTapStats,
  });

  final AppDatabase db;
  final List<Book> books;
  final VoidCallback? onTapStats;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final avgPct = books.isEmpty
        ? 0
        : (books.fold<double>(0.0, (s, b) => s + ShelfRepository.computeProgress(b)) / books.length * 100).round();

    return Row(
      children: [
        Expanded(
          child: StreamBuilder<int>(
            stream: db.watchTodayReadingMinutes(),
            builder: (_, snap) {
              final mins = snap.data ?? 0;
              return SoftCard(
                padding: const EdgeInsets.all(SoftSpacing.md),
                radius: SoftRadius.subCard,
                onTap: onTapStats,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.schedule_rounded, size: 14.0, color: tokens.accent),
                        const SizedBox(width: 5.0),
                        Expanded(
                          child: Text(
                            '今日心流',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: SoftTypography.micro.copyWith(color: tokens.textSecondary),
                          ),
                        ),
                        if (onTapStats != null) ...[
                          const SizedBox(width: 4.0),
                          Text('统计洞察', style: SoftTypography.micro.copyWith(color: tokens.textSecondary, fontSize: 10.0)),
                          Icon(Icons.chevron_right_rounded, size: 14.0, color: tokens.textSecondary),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8.0),
                    Text('$mins 分钟', style: SoftTypography.sectionTitle.copyWith(color: tokens.textPrimary, fontSize: 18.0)),
                    const SizedBox(height: 2.0),
                    Text(
                      mins == 0 ? '待启阅' : '专注阅读中',
                      style: SoftTypography.micro.copyWith(color: mins == 0 ? tokens.textTertiary : tokens.accent),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(width: SoftSpacing.md),
        Expanded(
          child: SoftCard(
            padding: const EdgeInsets.all(SoftSpacing.md),
            radius: SoftRadius.subCard,
            onTap: onTapStats,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.bookmarks_outlined, size: 14.0, color: tokens.accent),
                    const SizedBox(width: 5.0),
                    Text('珍本在读', style: SoftTypography.micro.copyWith(color: tokens.textSecondary)),
                  ],
                ),
                const SizedBox(height: 8.0),
                Text('${books.length} 部', style: SoftTypography.sectionTitle.copyWith(color: tokens.textPrimary, fontSize: 18.0)),
                const SizedBox(height: 2.0),
                Text(
                  books.isEmpty ? '静候启卷' : '均读 $avgPct%',
                  style: SoftTypography.micro.copyWith(color: books.isEmpty ? tokens.textTertiary : tokens.accent),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 书架排序胶囊条
class ShelfSortBar extends StatelessWidget {
  const ShelfSortBar({super.key, required this.currentMode, required this.onSelect});

  final ShelfSortMode currentMode;
  final ValueChanged<ShelfSortMode> onSelect;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Row(
      children: [
        Text('藏书排序', style: SoftTypography.caption.copyWith(color: tokens.textTertiary)),
        const Spacer(),
        ...ShelfSortMode.values.map((mode) {
          final selected = currentMode == mode;
          return Padding(
            padding: const EdgeInsets.only(left: 6.0),
            child: InkWell(
              borderRadius: BorderRadius.circular(SoftRadius.pill),
              onTap: () => onSelect(mode),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 5.0),
                decoration: BoxDecoration(
                  color: selected ? tokens.accentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(SoftRadius.pill),
                  border: Border.all(color: selected ? tokens.accent : tokens.borderSubtle, width: 0.8),
                ),
                child: Text(
                  mode.label,
                  style: SoftTypography.micro.copyWith(color: selected ? tokens.accent : tokens.textSecondary),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }
}

/// 书架空态与分组空态占位 Sliver（兼容底部净空）
class ShelfEmptyStateSliver extends StatelessWidget {
  const ShelfEmptyStateSliver({
    super.key,
    required this.isGroupEmpty,
    required this.bottomClearance,
    required this.onDiscover,
    required this.onImport,
    required this.onResetGroup,
  });

  final bool isGroupEmpty;
  final double bottomClearance;
  final VoidCallback onDiscover;
  final VoidCallback onImport;
  final VoidCallback onResetGroup;

  @override
  Widget build(BuildContext context) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomClearance),
        child: isGroupEmpty
            ? EmptyErrorView(
                icon: Icons.folder_open_rounded,
                title: '当前分组暂无书籍',
                description: '长按书架书籍即可批量移动至该分组。',
                actionLabel: '查看全部书籍',
                onAction: onResetGroup,
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  EmptyErrorView(
                    icon: Icons.auto_stories_outlined,
                    title: '书架空空如也',
                    description: '去探索书海搜寻心仪小说，或直接导入本地 TXT / EPUB 电子书。',
                    actionLabel: '探索书海',
                    onAction: onDiscover,
                  ),
                  SoftButton(
                    label: '导入本地藏书',
                    icon: Icons.drive_folder_upload_outlined,
                    tone: SoftButtonTone.tonal,
                    compact: true,
                    onPressed: onImport,
                  ),
                ],
              ),
      ),
    );
  }
}
