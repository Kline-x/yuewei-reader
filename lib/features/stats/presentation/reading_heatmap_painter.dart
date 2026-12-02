import 'package:flutter/material.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/reading_stats_models.dart';

/// 根据热力等级与主题令牌生成 5 级柔雅色阶（适配明/暗全套意境色盘）
Color heatmapColorForLevel(SoftTokens tokens, int level) {
  switch (level.clamp(0, 4)) {
    case 0:
      return tokens.surface;
    case 1:
      return Color.lerp(tokens.surface, tokens.accent, 0.28)!;
    case 2:
      return Color.lerp(tokens.surface, tokens.accent, 0.52)!;
    case 3:
      return Color.lerp(tokens.surface, tokens.accent, 0.76)!;
    case 4:
    default:
      return tokens.accent;
  }
}

/// 单个自然月视图内的日期格模型
class CalendarHeatDay {
  const CalendarHeatDay({
    required this.date,
    required this.inWindow,
    required this.isToday,
    this.cell,
    this.cellIndex,
  });

  final DateTime date;
  final bool inWindow;
  final bool isToday;
  final DailyHeatmapCell? cell;
  final int? cellIndex;
}

/// 单个自然月标签与 7 列标准日历网格数据（含月初前导纯空白计数）
class CalendarMonthGroup {
  const CalendarMonthGroup({
    required this.year,
    required this.month,
    required this.leadingEmptyCount,
    required this.days,
    required this.activeDays,
    required this.windowStartIndex,
    required this.windowEndIndex,
  });

  final int year;
  final int month;
  final int leadingEmptyCount;
  final List<CalendarHeatDay> days;
  final int activeDays;
  final int windowStartIndex;
  final int windowEndIndex;

  String get label => '$month月';
  int get rowCount => ((leadingEmptyCount + days.length) / 7).ceil();
}

/// 将 90 天序列拆分为有序自然月日历列表，月份与真实日号 1:1 对齐
List<CalendarMonthGroup> buildCalendarMonthGroups(List<DailyHeatmapCell> cells) {
  if (cells.isEmpty) return const [];

  final cellMap = <int, ({DailyHeatmapCell cell, int index})>{};
  final monthOrder = <(int year, int month)>[];
  final monthIndexRange = <(int, int), ({int start, int end})>{};

  for (var i = 0; i < cells.length; i++) {
    final c = cells[i];
    final key = c.date.year * 10000 + c.date.month * 100 + c.date.day;
    cellMap[key] = (cell: c, index: i);
    final ym = (c.date.year, c.date.month);
    if (!monthIndexRange.containsKey(ym)) {
      monthOrder.add(ym);
      monthIndexRange[ym] = (start: i, end: i);
    } else {
      final prev = monthIndexRange[ym]!;
      monthIndexRange[ym] = (start: prev.start, end: i);
    }
  }

  final today = cells.last.date;
  final todayKey = today.year * 10000 + today.month * 100 + today.day;
  final groups = <CalendarMonthGroup>[];

  for (final ym in monthOrder) {
    final year = ym.$1;
    final month = ym.$2;
    final firstOfMonth = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leading = firstOfMonth.weekday - 1;
    final days = <CalendarHeatDay>[];
    var activeDays = 0;

    for (var d = 1; d <= daysInMonth; d++) {
      final date = DateTime(year, month, d);
      final k = year * 10000 + month * 100 + d;
      final hit = cellMap[k];
      if (hit != null && hit.cell.durationSeconds > 0) activeDays++;
      days.add(CalendarHeatDay(
        date: date,
        inWindow: hit != null,
        isToday: k == todayKey,
        cell: hit?.cell,
        cellIndex: hit?.index,
      ));
    }

    final range = monthIndexRange[ym]!;
    groups.add(CalendarMonthGroup(
      year: year,
      month: month,
      leadingEmptyCount: leading,
      days: days,
      activeDays: activeDays,
      windowStartIndex: range.start,
      windowEndIndex: range.end,
    ));
  }
  return groups;
}

/// 近 90 天连续趋势迷你柱带（在单一视角保留 90 天全貌节律，并用微高亮标明当前月份区间）
class HeatmapMiniTrendPainter extends CustomPainter {
  const HeatmapMiniTrendPainter({
    required this.cells,
    required this.highlightStart,
    required this.highlightEnd,
    required this.selectedIndex,
    required this.tokens,
  });

  final List<DailyHeatmapCell> cells;
  final int highlightStart;
  final int highlightEnd;
  final int? selectedIndex;
  final SoftTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    if (cells.isEmpty) return;
    final n = cells.length;
    final slotW = size.width / n;
    final barW = (slotW * 0.62).clamp(1.2, 3.2);

    // 标出当前所选自然月在 90 天趋势条上的区间底衬（低透明柔光带 + 细框，避免遮挡内部每日柱条层次）
    if (highlightStart >= 0 && highlightEnd >= highlightStart && highlightEnd < n) {
      final left = highlightStart * slotW;
      final right = (highlightEnd + 1) * slotW;
      final bandRect = Rect.fromLTWH(left, 0.5, right - left, size.height - 1.0);
      final bandRRect = RRect.fromRectAndRadius(bandRect, const Radius.circular(4.0));
      canvas.drawRRect(bandRRect, Paint()..color = tokens.accent.withValues(alpha: 0.13));
      canvas.drawRRect(
        bandRRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = tokens.accent.withValues(alpha: 0.36),
      );
    }

    final paint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < n; i++) {
      final lv = cells[i].level;
      final inMonth = i >= highlightStart && i <= highlightEnd;
      final h = lv == 0 ? 3.0 : (4.5 + lv * ((size.height - 7.5) / 4.0));
      final top = size.height - 2.0 - h;
      final left = i * slotW + (slotW - barW) * 0.5;
      final rect = Rect.fromLTWH(left, top, barW, h);
      if (selectedIndex == i) {
        paint.color = tokens.textPrimary;
      } else if (lv == 0) {
        paint.color = inMonth
            ? tokens.textTertiary.withValues(alpha: 0.35)
            : tokens.textTertiary.withValues(alpha: 0.16);
      } else {
        paint.color = heatmapColorForLevel(tokens, lv)
            .withValues(alpha: inMonth ? 1.0 : 0.48);
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barW * 0.5)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant HeatmapMiniTrendPainter oldDelegate) {
    return oldDelegate.cells != cells ||
        oldDelegate.highlightStart != highlightStart ||
        oldDelegate.highlightEnd != highlightEnd ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.tokens != tokens;
  }
}
