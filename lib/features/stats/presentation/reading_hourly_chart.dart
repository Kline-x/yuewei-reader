import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/reading_stats_aggregator.dart';
import '../domain/reading_stats_models.dart';

/// 24 小时阅读心流分布柱状图（原生 CustomPainter 自绘，支持黄金时段高亮与点击明细）
class ReadingHourlyChart extends StatefulWidget {
  const ReadingHourlyChart({
    super.key,
    required this.buckets,
    required this.peakHour,
    this.onHourTap,
    this.title = '24 小时心流时段',
  });

  final List<HourlyFlowBucket> buckets;
  final int? peakHour;
  final ValueChanged<HourlyFlowBucket>? onHourTap;
  final String title;

  @override
  State<ReadingHourlyChart> createState() => _ReadingHourlyChartState();
}

class _ReadingHourlyChartState extends State<ReadingHourlyChart> {
  static const double _chartCanvasHeight = 136.0;

  int? _selectedHour;

  List<HourlyFlowBucket> get _normalizedBuckets {
    if (widget.buckets.length == 24) return widget.buckets;
    final map = <int, HourlyFlowBucket>{
      for (final b in widget.buckets)
        if (b.hour >= 0 && b.hour < 24) b.hour: b,
    };
    return List<HourlyFlowBucket>.generate(
      24,
      (h) =>
          map[h] ?? HourlyFlowBucket(hour: h, durationSeconds: 0, ratio: 0.0),
      growable: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final buckets = _normalizedBuckets;
    final selectedBucket =
        _selectedHour != null ? buckets[_selectedHour!] : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: SoftSpacing.sm,
            runSpacing: SoftSpacing.xs,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.schedule_rounded, size: 16.0, color: tokens.accent),
                  const SizedBox(width: 6.0),
                  Text(
                    widget.title,
                    style: SoftTypography.cardTitle
                        .copyWith(color: tokens.textPrimary),
                  ),
                ],
              ),
              if (widget.peakHour != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10.0, vertical: 3.0),
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(SoftRadius.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.auto_awesome_rounded,
                          size: 12.0, color: tokens.accent),
                      const SizedBox(width: 4.0),
                      Text(
                        '黄金时段 ${widget.peakHour!.toString().padLeft(2, '0')}:00',
                        style:
                            SoftTypography.micro.copyWith(color: tokens.accent),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: SoftSpacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = math.max(120.0, constraints.maxWidth);
            return GestureDetector(
              key: const Key('reading_hourly_canvas'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                final hour = ((details.localPosition.dx / width) * 24)
                    .floor()
                    .clamp(0, 23);
                setState(() => _selectedHour = hour);
                widget.onHourTap?.call(buckets[hour]);
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(width, _chartCanvasHeight),
                  painter: _HourlyFlowPainter(
                    buckets: buckets,
                    peakHour: widget.peakHour,
                    selectedHour: _selectedHour,
                    tokens: tokens,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: SoftSpacing.sm),
        _buildFooterInfo(tokens, selectedBucket),
      ],
    );
  }

  Widget _buildFooterInfo(SoftTokens tokens, HourlyFlowBucket? selected) {
    if (selected != null) {
      final hourLabel =
          '${selected.hour.toString().padLeft(2, '0')}:00 - ${selected.hour.toString().padLeft(2, '0')}:59';
      final dur =
          ReadingStatsAggregator.formatCompactMinutes(selected.durationSeconds);
      return Container(
        key: const Key('reading_hourly_selected_info'),
        padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(SoftRadius.pill),
          border: Border.all(color: tokens.borderSubtle, width: 0.8),
        ),
        child: Text(
          '$hourLabel · 累计 $dur',
          style: SoftTypography.caption.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    final hasData = widget.peakHour != null;
    return Text(
      hasData ? '点击任意柱条查看该时段累计分钟' : '暂无时段心流分布数据',
      style: SoftTypography.caption.copyWith(color: tokens.textTertiary),
    );
  }
}

class _HourlyFlowPainter extends CustomPainter {
  const _HourlyFlowPainter({
    required this.buckets,
    required this.peakHour,
    required this.selectedHour,
    required this.tokens,
  });

  final List<HourlyFlowBucket> buckets;
  final int? peakHour;
  final int? selectedHour;
  final SoftTokens tokens;

  static const double _topInset = 10.0;
  static const double _axisHeight = 20.0;
  static const List<int> _tickHours = [0, 6, 12, 18];

  @override
  void paint(Canvas canvas, Size size) {
    final plotHeight =
        math.max(24.0, size.height - _topInset - _axisHeight - 4.0);
    final baselineY = _topInset + plotHeight;
    final slotWidth = size.width / 24.0;
    final barWidth = (slotWidth * 0.54).clamp(4.0, 14.0);

    final gridPaint = Paint()
      ..color = tokens.borderSubtle
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(0, _topInset + plotHeight * 0.5),
      Offset(size.width, _topInset + plotHeight * 0.5),
      gridPaint,
    );
    canvas.drawLine(
      Offset(0, baselineY),
      Offset(size.width, baselineY),
      gridPaint,
    );

    final normalBarColor = Color.lerp(tokens.surface, tokens.accent, 0.45)!;
    final baseTrackPaint = Paint()..color = tokens.surface;
    final selectedBgPaint = Paint()..color = tokens.accentSoft;
    final barPaint = Paint()..style = PaintingStyle.fill;
    final selectedBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = tokens.textPrimary;

    for (var h = 0; h < 24; h++) {
      final bucket = buckets[h];
      final cx = (h + 0.5) * slotWidth;
      final left = cx - barWidth * 0.5;

      if (selectedHour == h) {
        final colRect = Rect.fromLTWH(
          h * slotWidth + 1.0,
          _topInset - 4.0,
          math.max(2.0, slotWidth - 2.0),
          plotHeight + 4.0,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(colRect, const Radius.circular(6.0)),
          selectedBgPaint,
        );
      }

      // 底层微弱占位条，保持 24 小时视觉节律对齐
      final stubRect = Rect.fromLTWH(left, baselineY - 3.0, barWidth, 3.0);
      canvas.drawRRect(
        RRect.fromRectAndRadius(stubRect, const Radius.circular(2.0)),
        baseTrackPaint,
      );

      if (bucket.durationSeconds > 0) {
        final ratio = bucket.ratio.clamp(0.0, 1.0);
        final barH = math.max(5.0, plotHeight * ratio);
        final barRect =
            Rect.fromLTWH(left, baselineY - barH, barWidth, barH);
        final rrect = RRect.fromRectAndCorners(
          barRect,
          topLeft: Radius.circular(barWidth * 0.45),
          topRight: Radius.circular(barWidth * 0.45),
          bottomLeft: const Radius.circular(2.0),
          bottomRight: const Radius.circular(2.0),
        );
        final isPeak = peakHour == h;
        barPaint.color = isPeak ? tokens.accent : normalBarColor;
        canvas.drawRRect(rrect, barPaint);

        if (selectedHour == h) {
          canvas.drawRRect(rrect, selectedBorderPaint);
        }

        if (isPeak) {
          canvas.drawCircle(
            Offset(cx, math.max(4.0, baselineY - barH - 5.0)),
            2.5,
            barPaint,
          );
        }
      }
    }

    _paintTickLabels(canvas, size, baselineY, slotWidth);
  }

  void _paintTickLabels(
    Canvas canvas,
    Size size,
    double baselineY,
    double slotWidth,
  ) {
    final textStyle = SoftTypography.micro.copyWith(
      color: tokens.textTertiary,
      fontSize: 10.0,
    );
    for (final tick in _tickHours) {
      final label = tick.toString().padLeft(2, '0');
      final tp = TextPainter(
        text: TextSpan(text: label, style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final centerX = (tick + 0.5) * slotWidth;
      final dx =
          (centerX - tp.width * 0.5).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(dx, baselineY + 5.0));
    }
  }

  @override
  bool shouldRepaint(covariant _HourlyFlowPainter oldDelegate) {
    return oldDelegate.buckets != buckets ||
        oldDelegate.peakHour != peakHour ||
        oldDelegate.selectedHour != selectedHour ||
        oldDelegate.tokens != tokens;
  }
}
