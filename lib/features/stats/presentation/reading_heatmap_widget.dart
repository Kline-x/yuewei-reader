import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/reading_stats_aggregator.dart';
import '../domain/reading_stats_models.dart';

/// 近 90 天阅读心流热力图组件（7 行周一~周日横向网格 + 5 级柔雅色阶 + 点选明细）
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
  static Color colorForLevel(SoftTokens tokens, int level) {
    switch (level.clamp(0, 4)) {
      case 0:
        return tokens.surface;
      case 1:
        return Color.lerp(tokens.surface, tokens.accent, 0.28)!;
      case 2:
        return Color.lerp(tokens.surface, tokens.accent, 0.50)!;
      case 3:
        return Color.lerp(tokens.surface, tokens.accent, 0.74)!;
      case 4:
      default:
        return tokens.accent;
    }
  }

  @override
  State<ReadingHeatmapWidget> createState() => _ReadingHeatmapWidgetState();
}

class _ReadingHeatmapWidgetState extends State<ReadingHeatmapWidget> {
  static const double _axisWidth = 18.0;
  static const double _axisGap = 6.0;
  static const double _cellGap = 3.5;
  static const List<String> _weekdayLabels = ['一', '', '三', '', '五', '', '日'];

  int? _selectedIndex;

  @override
  void didUpdateWidget(covariant ReadingHeatmapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedIndex != null && _selectedIndex! >= widget.cells.length) {
      _selectedIndex = null;
    }
  }

  void _handleTap({
    required Offset localPos,
    required int firstOffset,
    required int weekCount,
    required double cellSize,
  }) {
    if (widget.cells.isEmpty || weekCount <= 0) return;
    final pitch = cellSize + _cellGap;
    final col = ((localPos.dx + _cellGap * 0.5) / pitch)
        .floor()
        .clamp(0, weekCount - 1);
    final row = ((localPos.dy + _cellGap * 0.5) / pitch).floor().clamp(0, 6);
    final index = col * 7 + row - firstOffset;
    if (index < 0 || index >= widget.cells.length) return;
    setState(() => _selectedIndex = index);
    widget.onCellTap?.call(widget.cells[index]);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final cells = widget.cells;
    final activeInWindow =
        cells.where((cell) => cell.durationSeconds > 0).length;
    final selectedCell = (_selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < cells.length)
        ? cells[_selectedIndex!]
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: SoftSpacing.sm,
          runSpacing: SoftSpacing.xs,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.calendar_view_week_rounded,
                  size: 16.0, color: tokens.accent),
              const SizedBox(width: 6.0),
              Text(widget.title,
                  style: SoftTypography.cardTitle
                      .copyWith(color: tokens.textPrimary)),
            ]),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10.0, vertical: 3.0),
              decoration: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(SoftRadius.pill),
              ),
              child: Text('活跃 $activeInWindow 天',
                  style: SoftTypography.micro.copyWith(color: tokens.accent)),
            ),
          ],
        ),
        const SizedBox(height: SoftSpacing.md),
        if (cells.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: SoftSpacing.lg),
            child: Text('暂无近 90 天热力数据',
                style: SoftTypography.caption
                    .copyWith(color: tokens.textTertiary)),
          )
        else
          _buildGrid(tokens, cells),
        const SizedBox(height: SoftSpacing.md),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: SoftSpacing.sm,
          runSpacing: SoftSpacing.xs,
          children: [
            _buildSelectionHint(tokens, selectedCell),
            _buildLegend(tokens),
          ],
        ),
      ],
    );
  }

  Widget _buildGrid(SoftTokens tokens, List<DailyHeatmapCell> cells) {
    final firstOffset = cells.first.date.weekday - 1;
    final weekCount = ((firstOffset + cells.length) / 7).ceil();

    return LayoutBuilder(
      builder: (context, constraints) {
        final availGridW =
            math.max(100.0, constraints.maxWidth - _axisWidth - _axisGap);
        final rawSize =
            (availGridW - _cellGap * math.max(0, weekCount - 1)) / weekCount;
        final cellSize = rawSize.clamp(9.0, 20.0);
        final gridWidth =
            weekCount * cellSize + math.max(0, weekCount - 1) * _cellGap;
        final gridHeight = 7 * cellSize + 6 * _cellGap;

        final canvasWidget = GestureDetector(
          key: const Key('reading_heatmap_canvas'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => _handleTap(
            localPos: details.localPosition,
            firstOffset: firstOffset,
            weekCount: weekCount,
            cellSize: cellSize,
          ),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(gridWidth, gridHeight),
              painter: _HeatmapGridPainter(
                cells: cells,
                firstOffset: firstOffset,
                cellSize: cellSize,
                gap: _cellGap,
                selectedIndex: _selectedIndex,
                tokens: tokens,
              ),
            ),
          ),
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _axisWidth,
              child: Column(
                children: List.generate(7, (row) {
                  final label = _weekdayLabels[row];
                  return Container(
                    height: cellSize,
                    margin: EdgeInsets.only(bottom: row < 6 ? _cellGap : 0.0),
                    alignment: Alignment.centerRight,
                    child: label.isEmpty
                        ? null
                        : Text(
                            label,
                            style: SoftTypography.micro.copyWith(
                              color: tokens.textTertiary,
                              fontSize: 9.5,
                              height: 1.0,
                            ),
                          ),
                  );
                }),
              ),
            ),
            const SizedBox(width: _axisGap),
            Expanded(
              child: gridWidth <= availGridW + 0.5
                  ? Align(alignment: Alignment.centerLeft, child: canvasWidget)
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: canvasWidget,
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSelectionHint(SoftTokens tokens, DailyHeatmapCell? cell) {
    if (cell == null) {
      return Text('点击方格查看当天日期与时长',
          style: SoftTypography.caption.copyWith(color: tokens.textTertiary));
    }
    final d = cell.date;
    final dateText =
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final dur =
        ReadingStatsAggregator.formatCompactMinutes(cell.durationSeconds);
    return Container(
      key: const Key('reading_heatmap_selected_info'),
      padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(SoftRadius.pill),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      child: Text(
        '$dateText · $dur',
        style: SoftTypography.caption.copyWith(
          color: tokens.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildLegend(SoftTokens tokens) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('少',
            style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
        const SizedBox(width: 5.0),
        for (var level = 0; level <= 4; level++) ...[
          Container(
            width: 10.0,
            height: 10.0,
            decoration: BoxDecoration(
              color: ReadingHeatmapWidget.colorForLevel(tokens, level),
              borderRadius: BorderRadius.circular(3.0),
              border: Border.all(color: tokens.borderSubtle, width: 0.5),
            ),
          ),
          if (level < 4) const SizedBox(width: 3.0),
        ],
        const SizedBox(width: 5.0),
        Text('多',
            style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
      ],
    );
  }
}

class _HeatmapGridPainter extends CustomPainter {
  const _HeatmapGridPainter({
    required this.cells,
    required this.firstOffset,
    required this.cellSize,
    required this.gap,
    required this.selectedIndex,
    required this.tokens,
  });

  final List<DailyHeatmapCell> cells;
  final int firstOffset;
  final double cellSize;
  final double gap;
  final int? selectedIndex;
  final SoftTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular((cellSize * 0.24).clamp(2.5, 4.5));
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final subtleBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = tokens.borderSubtle;
    final selectedBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = tokens.textPrimary;

    for (var i = 0; i < cells.length; i++) {
      final slot = firstOffset + i;
      final col = slot ~/ 7;
      final row = slot % 7;
      final rect = Rect.fromLTWH(
        col * (cellSize + gap),
        row * (cellSize + gap),
        cellSize,
        cellSize,
      );
      final rrect = RRect.fromRectAndRadius(rect, radius);
      fillPaint.color =
          ReadingHeatmapWidget.colorForLevel(tokens, cells[i].level);
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(
        rrect,
        selectedIndex == i ? selectedBorderPaint : subtleBorderPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _HeatmapGridPainter oldDelegate) {
    return oldDelegate.cells != cells ||
        oldDelegate.firstOffset != firstOffset ||
        oldDelegate.cellSize != cellSize ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.tokens != tokens;
  }
}
