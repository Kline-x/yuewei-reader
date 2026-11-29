import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../domain/annotation_styles.dart';
import '../engine/page_models.dart';
import 'quote_card_preview_sheet.dart';
import 'reader_annotation_controller.dart';

/// 阅读器正文选词高亮遮罩、左右水滴手柄微调与悬浮操作栏叠加层
class ReaderSelectionOverlay extends StatelessWidget {
  const ReaderSelectionOverlay({
    super.key,
    required this.selection,
    required this.paper,
    required this.lineHeight,
    required this.topSafe,
    required this.botSafe,
    required this.activeColor,
    required this.activeStyle,
    required this.drawSelectionRects,
    required this.onDragStartHandle,
    required this.onDragEndHandle,
    required this.onSelectStyle,
    required this.onQuickHighlight,
    required this.onWriteNote,
    required this.onCopyQuote,
    required this.onCancel,
    this.onCreateQuoteCard,
    this.bookTitle = '',
    this.bookAuthor = '',
    this.fontFamily,
  });

  final ReaderTextSelection selection;
  final ReaderPaperTheme paper;
  final double lineHeight, topSafe, botSafe;
  final AnnotationColor activeColor;
  final AnnotationStyle activeStyle;
  final bool drawSelectionRects;
  final ValueChanged<Offset> onDragStartHandle, onDragEndHandle;
  final ValueChanged<AnnotationStyle> onSelectStyle;
  final ValueChanged<AnnotationColor> onQuickHighlight;
  final VoidCallback onWriteNote, onCopyQuote, onCancel;
  final VoidCallback? onCreateQuoteCard;
  final String bookTitle, bookAuthor;
  final String? fontFamily;

  @override
  Widget build(BuildContext context) {
    final handleColor = activeColor.solidColor(isDark: paper.isDark);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final visibleRects = selection.rects
            .where((r) => r.bottom >= topSafe - 8.0 && r.top <= size.height - botSafe + 8.0)
            .toList(growable: false);
        final startAnchor = selection.startHandleAnchor;
        final endAnchor = selection.endHandleAnchor;
        bool inViewport(Offset? p) =>
            p != null && p.dy >= topSafe - 4.0 && p.dy <= size.height - botSafe + 12.0;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (drawSelectionRects && visibleRects.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _SelectionRectsPainter(
                      rects: visibleRects,
                      fillColor: paper.accent.withValues(alpha: paper.isDark ? 0.34 : 0.24),
                    ),
                  ),
                ),
              ),
            if (inViewport(startAnchor))
              _DropHandle(
                anchor: startAnchor!, isStart: true, lineHeight: lineHeight,
                color: handleColor, onDragTextPos: onDragStartHandle,
              ),
            if (inViewport(endAnchor))
              _DropHandle(
                anchor: endAnchor!, isStart: false, lineHeight: lineHeight,
                color: handleColor, onDragTextPos: onDragEndHandle,
              ),
            _buildPositionedToolbar(context, size, visibleRects),
          ],
        );
      },
    );
  }

  Widget _buildPositionedToolbar(BuildContext context, Size viewport, List<Rect> visibleRects) {
    const toolbarH = 92.0;
    final toolbarW = math.min(340.0, math.max(240.0, viewport.width - 24.0));
    final firstR = visibleRects.isNotEmpty ? visibleRects.first : null;
    final lastR = visibleRects.isNotEmpty ? visibleRects.last : null;

    var left = viewport.width * 0.5 - toolbarW * 0.5;
    if (firstR != null) {
      final centerX = (firstR.left + (lastR?.right ?? firstR.right)) * 0.5;
      left = (centerX - toolbarW * 0.5).clamp(12.0, math.max(12.0, viewport.width - toolbarW - 12.0));
    }

    final minTop = topSafe + 8.0;
    final maxBottom = viewport.height - botSafe - 16.0;
    final double top;
    if (firstR != null && firstR.top - toolbarH - 12.0 >= minTop) {
      top = firstR.top - toolbarH - 12.0;
    } else if (lastR != null && lastR.bottom + 34.0 + toolbarH <= maxBottom) {
      top = lastR.bottom + 34.0;
    } else {
      top = math.max(minTop, maxBottom - toolbarH);
    }

    void handleQuoteCard() {
      if (onCreateQuoteCard != null) { onCreateQuoteCard!(); return; }
      unawaited(QuoteCardPreviewSheet.show(
        context, quote: selection.quote, bookTitle: bookTitle, bookAuthor: bookAuthor, fontFamily: fontFamily,
      ));
      onCancel();
    }

    return Positioned(
      left: left, top: top, width: toolbarW,
      child: _SelectionToolbar(
        paper: paper, activeColor: activeColor, activeStyle: activeStyle,
        onSelectStyle: onSelectStyle, onQuickHighlight: onQuickHighlight,
        onWriteNote: onWriteNote, onCreateQuoteCard: handleQuoteCard, onCopyQuote: onCopyQuote, onCancel: onCancel,
      ),
    );
  }
}

class _SelectionRectsPainter extends CustomPainter {
  const _SelectionRectsPainter({required this.rects, required this.fillColor});
  final List<Rect> rects;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = fillColor;
    for (final r in rects) {
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3.0)), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SelectionRectsPainter old) =>
      old.fillColor != fillColor || old.rects != rects;
}

class _DropHandle extends StatefulWidget {
  const _DropHandle({
    required this.anchor, required this.isStart, required this.lineHeight,
    required this.color, required this.onDragTextPos,
  });

  final Offset anchor;
  final bool isStart;
  final double lineHeight;
  final Color color;
  final ValueChanged<Offset> onDragTextPos;

  @override
  State<_DropHandle> createState() => _DropHandleState();
}

class _DropHandleState extends State<_DropHandle> {
  // 保持 44dp 最小触控拖拽热区，避免缩小视觉水滴后难以抓握
  static const double _boxSize = 44.0;
  Offset _dragRef = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final left = widget.isStart ? widget.anchor.dx - 28.0 : widget.anchor.dx - 16.0;
    return Positioned(
      left: left, top: widget.anchor.dy - 4.0, width: _boxSize, height: _boxSize,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => _dragRef = Offset(widget.anchor.dx, widget.anchor.dy - widget.lineHeight * 0.45),
        onPanUpdate: (d) { _dragRef += d.delta; widget.onDragTextPos(_dragRef); },
        child: CustomPaint(painter: _DropPainter(color: widget.color, isStart: widget.isStart)),
      ),
    );
  }
}

class _DropPainter extends CustomPainter {
  const _DropPainter({required this.color, required this.isStart});
  final Color color;
  final bool isStart;

  @override
  void paint(Canvas canvas, Size size) {
    final tipX = isStart ? 28.0 : 16.0;
    // 缩短竖杆并上提紧凑球心，降低紧凑行距下对下一行字头的遮挡
    final bulbCenter = Offset(isStart ? 20.0 : 24.0, 11.5);
    final paint = Paint()..color = color..style = PaintingStyle.fill;
    final linePaint = Paint()..color = color..strokeWidth = 2.0..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(tipX, 0.0), Offset(tipX, 7.5), linePaint);
    canvas.drawCircle(bulbCenter, 5.8, paint);
    final tri = Path()
      ..moveTo(tipX, 2.5)
      ..lineTo(bulbCenter.dx - 4.2, bulbCenter.dy - 1.5)
      ..lineTo(bulbCenter.dx + 4.2, bulbCenter.dy - 1.5)
      ..close();
    canvas.drawPath(tri, paint);
  }

  @override
  bool shouldRepaint(covariant _DropPainter old) => old.color != color || old.isStart != isStart;
}

class _SelectionToolbar extends StatelessWidget {
  const _SelectionToolbar({
    required this.paper, required this.activeColor, required this.activeStyle,
    required this.onSelectStyle, required this.onQuickHighlight,
    required this.onWriteNote, required this.onCreateQuoteCard, required this.onCopyQuote, required this.onCancel,
  });

  final ReaderPaperTheme paper;
  final AnnotationColor activeColor;
  final AnnotationStyle activeStyle;
  final ValueChanged<AnnotationStyle> onSelectStyle;
  final ValueChanged<AnnotationColor> onQuickHighlight;
  final VoidCallback onWriteNote, onCreateQuoteCard, onCopyQuote, onCancel;

  @override
  Widget build(BuildContext context) {
    final dividerColor = paper.secondaryText.withValues(alpha: 0.18);
    return Material(
      color: paper.menuBg, elevation: 8.0,
      shadowColor: Colors.black.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(18.0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10.0, 8.0, 10.0, 6.0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18.0),
          border: Border.all(color: dividerColor, width: 0.9),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final c in AnnotationColor.values) _buildColorDot(c),
                ]),
                Container(width: 1.0, height: 18.0, color: dividerColor),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final s in AnnotationStyle.values) _buildStyleChip(s),
                ]),
              ],
            ),
            const SizedBox(height: 6.0),
            Divider(height: 1.0, color: dividerColor),
            const SizedBox(height: 4.0),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Flexible(child: _buildAction(Icons.edit_note_rounded, '写批注', paper.textColor, onWriteNote)),
                Flexible(child: _buildAction(Icons.style_outlined, '书摘图', paper.textColor, onCreateQuoteCard)),
                Flexible(child: _buildAction(Icons.copy_rounded, '复制', paper.textColor, onCopyQuote)),
                Flexible(child: _buildAction(Icons.close_rounded, '取消', paper.secondaryText, onCancel)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildColorDot(AnnotationColor c) {
    final selected = c == activeColor;
    return Tooltip(
      message: '${c.label}划线',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => onQuickHighlight(c),
        child: Padding(
          padding: const EdgeInsets.all(5.0),
          child: Container(
            width: 22.0, height: 22.0,
            decoration: BoxDecoration(
              color: c.solidColor(isDark: paper.isDark),
              shape: BoxShape.circle,
              border: selected ? Border.all(color: paper.textColor, width: 2.0) : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStyleChip(AnnotationStyle s) {
    final selected = s == activeStyle;
    return InkWell(
      borderRadius: BorderRadius.circular(8.0),
      onTap: () => onSelectStyle(s),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7.0, vertical: 4.0),
        decoration: BoxDecoration(
          color: selected ? paper.accent.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(8.0),
        ),
        child: Text(
          s.label,
          style: SoftTypography.micro.copyWith(
            color: selected ? paper.accent : paper.secondaryText,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildAction(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(10.0),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 5.0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15.0, color: color),
            const SizedBox(width: 3.0),
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: SoftTypography.caption.copyWith(color: color))),
          ],
        ),
      ),
    );
  }
}
