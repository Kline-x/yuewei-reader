import 'package:flutter/material.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/reading_stats_aggregator.dart';
import '../domain/reading_stats_models.dart';
import 'reading_heatmap_painter.dart';

/// 近 90 天阅读心流热力图（90 天趋势概览 + 月份切换 + 标准 周一~周日 全标注日历大格）
class ReadingHeatmapWidget extends StatefulWidget {
  const ReadingHeatmapWidget({
    super.key,
    required this.cells,
    this.onCellTap,
    this.title = '近 90 天心流热力',
  });

  final List<DailyHeatmapCell> cells;
  final ValueChanged<DailyHeatmapCell>? onCellTap;
  final String title;

  /// 根据热力等级与主题令牌生成 5 级柔雅色阶（适配明/暗全套意境色盘）
  static Color colorForLevel(SoftTokens tokens, int level) =>
      heatmapColorForLevel(tokens, level);

  @override
  State<ReadingHeatmapWidget> createState() => _ReadingHeatmapWidgetState();
}

class _ReadingHeatmapWidgetState extends State<ReadingHeatmapWidget> {
  static const List<String> _weekHeaders = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  late List<CalendarMonthGroup> _groups;
  int _activeGroupIdx = 0;
  int? _selectedIndex;

  @override
  void initState() {
    super.initState();
    _syncFromCells(resetSelection: true);
  }

  @override
  void didUpdateWidget(covariant ReadingHeatmapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cells != widget.cells) {
      _syncFromCells(
        resetSelection: _selectedIndex == null || _selectedIndex! >= widget.cells.length,
      );
    }
  }

  void _syncFromCells({required bool resetSelection}) {
    _groups = buildCalendarMonthGroups(widget.cells);
    if (_groups.isEmpty) {
      _activeGroupIdx = 0;
      _selectedIndex = null;
      return;
    }
    if (resetSelection || _activeGroupIdx >= _groups.length) {
      _activeGroupIdx = _groups.length - 1;
    }
    if (resetSelection) {
      _selectedIndex = widget.cells.length - 1;
    } else if (_selectedIndex != null && _selectedIndex! >= widget.cells.length) {
      _selectedIndex = widget.cells.length - 1;
    }
  }

  void _selectMonthGroup(int groupIdx) {
    if (groupIdx < 0 || groupIdx >= _groups.length) return;
    final group = _groups[groupIdx];
    int? targetIdx;
    for (final day in group.days.reversed) {
      if (day.inWindow && (day.cell?.durationSeconds ?? 0) > 0) {
        targetIdx = day.cellIndex;
        break;
      }
    }
    targetIdx ??= group.windowEndIndex;
    setState(() {
      _activeGroupIdx = groupIdx;
      _selectedIndex = targetIdx;
    });
  }

  void _selectDay(CalendarHeatDay day) {
    if (!day.inWindow || day.cellIndex == null || day.cell == null) return;
    setState(() => _selectedIndex = day.cellIndex);
    widget.onCellTap?.call(day.cell!);
  }

  void _handleTrendTap(Offset localPos, double width) {
    if (widget.cells.isEmpty || width <= 0) return;
    final idx = ((localPos.dx / width) * widget.cells.length)
        .floor()
        .clamp(0, widget.cells.length - 1);
    final tappedDate = widget.cells[idx].date;
    final gIdx = _groups.indexWhere(
      (g) => g.year == tappedDate.year && g.month == tappedDate.month,
    );
    setState(() {
      if (gIdx >= 0) _activeGroupIdx = gIdx;
      _selectedIndex = idx;
    });
    widget.onCellTap?.call(widget.cells[idx]);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final cells = widget.cells;
    final activeInWindow = cells.where((c) => c.durationSeconds > 0).length;
    final selectedCell =
        (_selectedIndex != null && _selectedIndex! >= 0 && _selectedIndex! < cells.length)
            ? cells[_selectedIndex!]
            : null;
    final isToday = selectedCell != null && _selectedIndex == cells.length - 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(tokens, activeInWindow, cells.length),
        const SizedBox(height: SoftSpacing.sm),
        if (cells.isEmpty || _groups.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: SoftSpacing.lg),
            child: Text('暂无近 90 天热力数据', style: SoftTypography.caption.copyWith(color: tokens.textTertiary)),
          )
        else ...[
          _buildMiniTrendStrip(tokens, cells),
          const SizedBox(height: SoftSpacing.sm),
          _buildMonthTabs(tokens),
          const SizedBox(height: SoftSpacing.sm),
          _buildWeekdayHeader(tokens),
          const SizedBox(height: 4.0),
          _buildMonthCalendarGrid(tokens, _groups[_activeGroupIdx]),
        ],
        const SizedBox(height: SoftSpacing.md),
        _buildFooter(tokens, selectedCell, isToday: isToday),
      ],
    );
  }

  Widget _buildHeader(SoftTokens tokens, int activeDays, int totalDays) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: SoftSpacing.sm,
        runSpacing: SoftSpacing.xs,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.calendar_month_rounded, size: 16.0, color: tokens.accent),
            const SizedBox(width: 6.0),
            Text(widget.title, style: SoftTypography.cardTitle.copyWith(color: tokens.textPrimary)),
          ]),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 3.0),
            decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: BorderRadius.circular(SoftRadius.pill)),
            child: Text('近$totalDays天 · 活跃 $activeDays 天', style: SoftTypography.micro.copyWith(color: tokens.accent)),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniTrendStrip(SoftTokens tokens, List<DailyHeatmapCell> cells) {
    final activeGroup = _groups[_activeGroupIdx];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 4.0),
      decoration: BoxDecoration(
        color: tokens.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10.0),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final w = constraints.maxWidth.clamp(80.0, 2000.0);
        return GestureDetector(
          key: const Key('reading_heatmap_trend_strip'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _handleTrendTap(d.localPosition, w),
          child: CustomPaint(
            size: Size(w, 15.0),
            painter: HeatmapMiniTrendPainter(
              cells: cells,
              highlightStart: activeGroup.windowStartIndex,
              highlightEnd: activeGroup.windowEndIndex,
              selectedIndex: _selectedIndex,
              tokens: tokens,
            ),
          ),
        );
      }),
    );
  }

  Widget _buildMonthTabs(SoftTokens tokens) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (var i = 0; i < _groups.length; i++) ...[
          if (i > 0) const SizedBox(width: 6.0),
          _buildMonthChip(tokens, i, _groups[i]),
        ],
      ]),
    );
  }

  Widget _buildMonthChip(SoftTokens tokens, int idx, CalendarMonthGroup group) {
    final selected = idx == _activeGroupIdx;
    final label = group.activeDays > 0 ? '${group.label} · ${group.activeDays}天' : group.label;
    return InkWell(
      key: Key('reading_heatmap_month_${group.month}'),
      borderRadius: BorderRadius.circular(SoftRadius.pill),
      onTap: () => _selectMonthGroup(idx),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surface.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(SoftRadius.pill),
          border: Border.all(color: selected ? tokens.accent.withValues(alpha: 0.55) : Colors.transparent, width: 0.9),
        ),
        child: Text(
          label,
          style: SoftTypography.micro.copyWith(
            color: selected ? tokens.accent : tokens.textSecondary,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildWeekdayHeader(SoftTokens tokens) {
    return Row(children: [
      for (final label in _weekHeaders)
        Expanded(
          child: Center(child: Text(label, style: SoftTypography.micro.copyWith(color: tokens.textTertiary, fontSize: 10.5))),
        ),
    ]);
  }

  Widget _buildMonthCalendarGrid(SoftTokens tokens, CalendarMonthGroup group) {
    return Column(
      key: const Key('reading_heatmap_canvas'),
      children: [
        for (var row = 0; row < group.rowCount; row++) ...[
          if (row > 0) const SizedBox(height: 4.0),
          Row(children: [
            for (var col = 0; col < 7; col++) ...[
              if (col > 0) const SizedBox(width: 4.0),
              Expanded(child: _buildCalendarSlot(tokens, group, row * 7 + col)),
            ],
          ]),
        ],
      ],
    );
  }

  Widget _buildCalendarSlot(SoftTokens tokens, CalendarMonthGroup group, int slot) {
    final dayIdx = slot - group.leadingEmptyCount;
    if (dayIdx < 0 || dayIdx >= group.days.length) return const SizedBox(height: 26.0);
    final day = group.days[dayIdx];
    if (!day.inWindow || day.cell == null) {
      return SizedBox(
        height: 26.0,
        child: Center(
          child: Text('${day.date.day}', style: SoftTypography.micro.copyWith(color: tokens.textTertiary.withValues(alpha: 0.35), fontSize: 11.0)),
        ),
      );
    }

    final level = day.cell!.level;
    final isSelected = _selectedIndex == day.cellIndex;
    final bg = heatmapColorForLevel(tokens, level);
    final isDarkFill = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark;
    final numColor = level >= 2
        ? (isDarkFill ? Colors.white : const Color(0xFF0E2019))
        : (level == 1 ? tokens.textPrimary : tokens.textSecondary);

    return GestureDetector(
      key: Key('reading_heatmap_day_${day.date.year}_${day.date.month}_${day.date.day}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectDay(day),
      child: Container(
        height: 26.0,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8.0),
          border: isSelected ? Border.all(color: tokens.textPrimary, width: 1.5) : null,
        ),
        child: Stack(alignment: Alignment.center, children: [
          Text(
            '${day.date.day}',
            style: SoftTypography.caption.copyWith(
              color: numColor, fontSize: 12.0, fontWeight: day.isToday || level > 0 ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          if (day.isToday)
            Positioned(
              top: 3.5,
              right: 4.5,
              child: Container(
                width: 4.5, height: 4.5,
                decoration: BoxDecoration(color: level >= 3 ? numColor : tokens.accent, shape: BoxShape.circle),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _buildFooter(SoftTokens tokens, DailyHeatmapCell? cell, {required bool isToday}) {
    final info = cell == null
        ? Text('暂无统计记录', style: SoftTypography.caption.copyWith(color: tokens.textTertiary))
        : Container(
            key: const Key('reading_heatmap_selected_info'),
            padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
            decoration: BoxDecoration(color: tokens.surface, borderRadius: BorderRadius.circular(SoftRadius.pill)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (isToday) Text('今日 · ', style: SoftTypography.micro.copyWith(color: tokens.accent, fontWeight: FontWeight.w700)),
              Text(
                '${cell.date.year}-${cell.date.month.toString().padLeft(2, '0')}-${cell.date.day.toString().padLeft(2, '0')} · ${ReadingStatsAggregator.formatCompactMinutes(cell.durationSeconds)}',
                style: SoftTypography.caption.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w600),
              ),
            ]),
          );
    final legend = Row(mainAxisSize: MainAxisSize.min, children: [
      Text('0分', style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
      const SizedBox(width: 5.0),
      for (var level = 0; level <= 4; level++) ...[
        Container(width: 10.0, height: 10.0, decoration: BoxDecoration(color: heatmapColorForLevel(tokens, level), borderRadius: BorderRadius.circular(3.0))),
        if (level < 4) const SizedBox(width: 3.0),
      ],
      const SizedBox(width: 5.0),
      Text('60分+', style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
    ]);
    return SizedBox(
      width: double.infinity,
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: SoftSpacing.sm, runSpacing: SoftSpacing.xs, children: [info, legend]),
    );
  }
}
