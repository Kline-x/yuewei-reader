import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../domain/annotation_styles.dart';
import '../engine/page_models.dart';

/// 单行视觉边界度量结果（紧贴文字上下缘，避免超大行距导致高光粘连或下划线远离字脚）
typedef LineVisualBounds = ({double top, double bottom, double underlineY});

/// 阅微正文 4 色 × 3 样式统一批注画笔工具（服务单页、双页与连续滚动三种阅读模式）
class ReaderAnnotationPainter {
  const ReaderAnnotationPainter._();

  /// 判断两组批注快照是否完全一致（用于 Painter.shouldRepaint 去重）
  static bool sameAnnotations(List<Annotation> a, List<Annotation> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 生成与指定字符区间 `[start, end)` 相交批注的缓存指纹
  static String rangeCacheTag(List<Annotation> anns, int start, int end) {
    if (anns.isEmpty || end <= start) return '';
    var h = 0;
    for (final a in anns) {
      if (a.isDeleted || a.endOffset <= start || a.startOffset >= end) continue;
      h = Object.hash(
        h,
        a.id,
        a.startOffset,
        a.endOffset,
        a.colorKey,
        a.styleKey,
        a.updatedAt,
      );
    }
    return h == 0 ? '' : '_ann$h';
  }

  /// 根据 TextPainter 真实 LineMetrics 计算文字视觉上下界与下划线基线位置
  static LineVisualBounds resolveLineVisualBounds({
    required double lineOriginY,
    required List<ui.LineMetrics> metrics,
    required double fallbackBoxTop,
    required double fallbackBoxBottom,
    required double fontSize,
    double boxCenterY = 0.0,
  }) {
    if (metrics.isNotEmpty) {
      var chosen = metrics.first;
      if (metrics.length > 1) {
        var minDist = double.infinity;
        for (final m in metrics) {
          final center = m.baseline - (m.ascent > 0 ? m.ascent * 0.35 : fontSize * 0.35);
          final dist = (boxCenterY - center).abs();
          if (dist < minDist) {
            minDist = dist;
            chosen = m;
          }
        }
      }
      final baseY = lineOriginY + chosen.baseline;
      final asc = chosen.ascent > 0 ? chosen.ascent * 0.92 : fontSize * 0.88;
      final desc = chosen.descent > 0 ? chosen.descent : fontSize * 0.18;
      final top = baseY - asc - 1.0;
      final bottom = baseY + desc + 1.5;
      return (top: top, bottom: bottom, underlineY: bottom + 1.5);
    }
    final top = lineOriginY + fallbackBoxTop + 1.0;
    final bottom = lineOriginY + fallbackBoxBottom - 1.0;
    return (top: top, bottom: bottom, underlineY: bottom + 1.0);
  }

  /// 在分页模式单行绘制前/后绘制本行相交的批注效果（passBackground=true 画高光，false 画直线/波浪）
  static void drawPageLineAnnotations(
    Canvas canvas, {
    required TextPainter lineTp,
    required List<ui.LineMetrics> lineMetrics,
    required int lineCharStart,
    required int lineCharEnd,
    required double originX,
    required double originY,
    required double fontSize,
    required List<Annotation> annotations,
    required bool isDark,
    required bool passBackground,
  }) {
    if (annotations.isEmpty || lineCharEnd <= lineCharStart) return;
    for (final ann in annotations) {
      if (ann.isDeleted) continue;
      final s = math.max(ann.startOffset, lineCharStart);
      final e = math.min(ann.endOffset, lineCharEnd);
      if (s >= e) continue;

      final style = AnnotationStyle.fromKey(ann.styleKey);
      final isBg = style == AnnotationStyle.highlight;
      if (isBg != passBackground) continue;

      final boxes = lineTp.getBoxesForSelection(
        TextSelection(
          baseOffset: s - lineCharStart,
          extentOffset: e - lineCharStart,
        ),
      );
      if (boxes.isEmpty) continue;

      final color = AnnotationColor.fromKey(ann.colorKey);
      for (final box in boxes) {
        final left = originX + box.left;
        final right = originX + box.right;
        if (right <= left) continue;
        final bounds = resolveLineVisualBounds(
          lineOriginY: originY,
          metrics: lineMetrics,
          fallbackBoxTop: box.top,
          fallbackBoxBottom: box.bottom,
          fontSize: fontSize,
        );
        _paintBoxByStyle(
          canvas,
          left: left,
          right: right,
          bounds: bounds,
          color: color,
          style: style,
          isDark: isDark,
        );
      }
    }
  }

  static void _paintBoxByStyle(
    Canvas canvas, {
    required double left, required double right, required LineVisualBounds bounds,
    required AnnotationColor color, required AnnotationStyle style, required bool isDark,
  }) {
    switch (style) {
      case AnnotationStyle.highlight:
        final paint = Paint()..color = color.highlightFillColor(isDark: isDark);
        canvas.drawRRect(RRect.fromLTRBR(left - 1.0, bounds.top, right + 1.0, bounds.bottom, const Radius.circular(3.5)), paint);
      case AnnotationStyle.underline:
        final paint = Paint()
          ..color = color.solidColor(isDark: isDark)
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(Offset(left, bounds.underlineY), Offset(right, bounds.underlineY), paint);
      case AnnotationStyle.wavy:
        drawWavyLine(canvas, startX: left, endX: right, centerY: bounds.underlineY, color: color.solidColor(isDark: isDark));
    }
  }

  /// 绘制光滑连续的正弦波浪下划线（尾段按实际宽度缩放振幅平滑收束至基线）
  static void drawWavyLine(
    Canvas canvas, {
    required double startX,
    required double endX,
    required double centerY,
    required Color color,
    double strokeWidth = 1.6,
    double halfWave = 3.6,
    double amplitude = 1.5,
  }) {
    if (endX - startX < 2.0) return;
    final path = Path()..moveTo(startX, centerY);
    var x = startX;
    var up = true;
    while (x < endX) {
      final nextX = math.min(x + halfWave, endX);
      final span = nextX - x;
      final midX = x + span * 0.5;
      final scaledAmp = amplitude * (span / halfWave);
      path.quadraticBezierTo(
        midX,
        centerY + (up ? -scaledAmp : scaledAmp),
        nextX,
        centerY,
      );
      x = nextX;
      up = !up;
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, paint);
  }

  /// 在连续滚动单段文字上绘制底色高光/选区高亮（passBackground=true）或直线/波浪（false）
  static void drawScrollParagraphAnnotations(
    Canvas canvas, {
    required String paragraphText,
    required int paraStartOffset,
    required TextStyle bodyStyle,
    required double contentWidth,
    required TextScaler textScaler,
    required List<Annotation> annotations,
    required ({int start, int end})? activeSelectionRange,
    required ReaderPaperTheme theme,
    required bool passBackground,
  }) {
    final paraEndOffset = paraStartOffset + paragraphText.length;
    final hasSel = passBackground &&
        activeSelectionRange != null &&
        activeSelectionRange.end > paraStartOffset &&
        activeSelectionRange.start < paraEndOffset;
    if (!hasSel && annotations.isEmpty) return;

    final tp = TextPainter(
      text: TextSpan(text: paragraphText, style: bodyStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: contentWidth);
    final metrics = tp.computeLineMetrics();
    final fontSize = bodyStyle.fontSize ?? 19.0;

    void forRange(int start, int end, void Function(TextBox box, LineVisualBounds b) draw) {
      final s = math.max(start, paraStartOffset);
      final e = math.min(end, paraEndOffset);
      if (s >= e) return;
      final boxes = tp.getBoxesForSelection(
        TextSelection(baseOffset: s - paraStartOffset, extentOffset: e - paraStartOffset),
      );
      for (final box in boxes) {
        if (box.right <= box.left) continue;
        draw(
          box,
          resolveLineVisualBounds(
            lineOriginY: 0.0,
            metrics: metrics,
            fallbackBoxTop: box.top,
            fallbackBoxBottom: box.bottom,
            fontSize: fontSize,
            boxCenterY: (box.top + box.bottom) * 0.5,
          ),
        );
      }
    }

    for (final ann in annotations) {
      if (ann.isDeleted) continue;
      final style = AnnotationStyle.fromKey(ann.styleKey);
      if ((style == AnnotationStyle.highlight) != passBackground) continue;
      final color = AnnotationColor.fromKey(ann.colorKey);
      forRange(ann.startOffset, ann.endOffset, (box, bounds) {
        _paintBoxByStyle(
          canvas,
          left: box.left,
          right: box.right,
          bounds: bounds,
          color: color,
          style: style,
          isDark: theme.isDark,
        );
      });
    }

    if (hasSel) {
      final selPaint = Paint()
        ..color = theme.accent.withValues(alpha: theme.isDark ? 0.34 : 0.24);
      forRange(activeSelectionRange.start, activeSelectionRange.end, (box, bounds) {
        canvas.drawRRect(
          RRect.fromLTRBR(box.left - 0.5, bounds.top, box.right + 0.5, bounds.bottom, const Radius.circular(3.0)),
          selPaint,
        );
      });
    }
    tp.dispose();
  }
}

/// 连续滚动单段批注画笔（当段内无批注且无活跃选区时直接跳过绘制，保持 120Hz 零开销）
class ScrollParagraphAnnotationPainter extends CustomPainter {
  const ScrollParagraphAnnotationPainter({
    required this.paragraphText, required this.paraStartOffset, required this.bodyStyle,
    required this.contentWidth, required this.textScaler, required this.annotations,
    required this.activeSelectionRange, required this.theme, required this.passBackground,
  });

  final String paragraphText;
  final int paraStartOffset;
  final TextStyle bodyStyle;
  final double contentWidth;
  final TextScaler textScaler;
  final List<Annotation> annotations;
  final ({int start, int end})? activeSelectionRange;
  final ReaderPaperTheme theme;
  final bool passBackground;

  @override
  void paint(Canvas canvas, Size size) {
    ReaderAnnotationPainter.drawScrollParagraphAnnotations(
      canvas, paragraphText: paragraphText, paraStartOffset: paraStartOffset,
      bodyStyle: bodyStyle, contentWidth: contentWidth, textScaler: textScaler,
      annotations: annotations, activeSelectionRange: activeSelectionRange,
      theme: theme, passBackground: passBackground,
    );
  }

  @override
  bool shouldRepaint(covariant ScrollParagraphAnnotationPainter oldDelegate) {
    return oldDelegate.paragraphText != paragraphText ||
        oldDelegate.paraStartOffset != paraStartOffset ||
        oldDelegate.bodyStyle != bodyStyle ||
        oldDelegate.contentWidth != contentWidth ||
        oldDelegate.textScaler != textScaler ||
        oldDelegate.theme.id != theme.id ||
        oldDelegate.passBackground != passBackground ||
        oldDelegate.activeSelectionRange != activeSelectionRange ||
        !ReaderAnnotationPainter.sameAnnotations(oldDelegate.annotations, annotations);
  }
}
