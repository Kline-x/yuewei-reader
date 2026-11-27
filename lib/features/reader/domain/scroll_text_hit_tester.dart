import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../engine/page_models.dart';
import '../engine/reader_page_slot.dart';
import '../engine/reader_scroll_layout.dart';
import '../engine/typography_engine.dart';
import '../presentation/reader_annotation_painter.dart';
import 'chapter_offset_mapper.dart';

/// 「上下连续滚动」模式纯几何坐标命中与选区矩形测算器
class ScrollTextHitTester {
  const ScrollTextHitTester._();

  /// 根据视口局部坐标在连续滚动视图内命中章节索引与章内绝对字符偏移
  static ({int chapterIndex, int charOffset})? hitTestOffset({
    required Offset localPos,
    required double scrollOffset,
    required double topPadding,
    required List<ChapterBlock> blocks,
    required List<double> blockStartY,
    required Map<int, ScrollChapterLayout> layouts,
    required TypographyConfig config,
    required TextScaler textScaler,
    bool clampToVisible = false,
  }) {
    if (blocks.isEmpty || blockStartY.isEmpty) return null;
    if (!clampToVisible &&
        (localPos.dy < topPadding ||
            localPos.dy > config.viewportHeight - config.bottomPadding)) {
      return null;
    }

    final contentTopY = topPadding + 10.0;
    final contentY = localPos.dy + scrollOffset - contentTopY;
    final limit = math.min(blocks.length, blockStartY.length);

    var blockPos = 0;
    for (var i = 1; i < limit; i++) {
      if (contentY >= blockStartY[i]) {
        blockPos = i;
      } else {
        break;
      }
    }

    final block = blocks[blockPos];
    final layout = layouts[block.chapterIndex];
    if (layout == null || block.paragraphs.isEmpty) return null;

    final paraLocalY = contentY - blockStartY[blockPos] - layout.headerHeight;
    if (!clampToVisible && paraLocalY < -6.0) return null;

    var pIdx = -1;
    for (var i = 0; i < layout.paraTopOffsets.length; i++) {
      final top = layout.paraTopOffsets[i];
      final ext = layout.itemExtents[i];
      if (paraLocalY >= top - 4.0 && paraLocalY <= top + ext) {
        pIdx = i;
        break;
      }
    }
    if (pIdx < 0) {
      if (!clampToVisible) return null;
      pIdx = paraLocalY < 0 ? 0 : block.paragraphs.length - 1;
    }

    final para = block.paragraphs[pIdx];
    final starts = ChapterOffsetMapper.paragraphStartOffsets(block.paragraphs);
    final bodyStyle = TypographyEngine.bodyStyle(config, Colors.black);
    final tp = TextPainter(
      text: TextSpan(text: para, style: bodyStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: config.contentWidth);

    final dx = localPos.dx - config.horizontalPadding;
    final dy = (paraLocalY - layout.paraTopOffsets[pIdx]).clamp(0.0, tp.height);
    if (!clampToVisible && (dx < -20.0 || dx > tp.width + 24.0)) {
      tp.dispose();
      return null;
    }

    final pos = tp.getPositionForOffset(Offset(dx.clamp(0.0, config.contentWidth), dy));
    tp.dispose();
    final charOffset = starts[pIdx] + pos.offset.clamp(0, para.length);
    return (chapterIndex: block.chapterIndex, charOffset: charOffset);
  }

  /// 计算连续滚动模式下某章 `[startOffset, endOffset)` 在当前视口坐标系下的矩形列表
  static List<Rect> computeSelectionRects({
    required int chapterIndex,
    required int startOffset,
    required int endOffset,
    required double scrollOffset,
    required double topPadding,
    required List<ChapterBlock> blocks,
    required List<double> blockStartY,
    required Map<int, ScrollChapterLayout> layouts,
    required TypographyConfig config,
    required TextScaler textScaler,
  }) {
    if (endOffset <= startOffset || blocks.isEmpty || blockStartY.isEmpty) {
      return const [];
    }
    final limit = math.min(blocks.length, blockStartY.length);
    var blockPos = -1;
    for (var i = 0; i < limit; i++) {
      if (blocks[i].chapterIndex == chapterIndex) {
        blockPos = i;
        break;
      }
    }
    if (blockPos < 0) return const [];

    final block = blocks[blockPos];
    final layout = layouts[chapterIndex];
    if (layout == null || block.paragraphs.isEmpty) return const [];

    final starts = ChapterOffsetMapper.paragraphStartOffsets(block.paragraphs);
    final bodyStyle = TypographyEngine.bodyStyle(config, Colors.black);
    final blockScreenTop = topPadding + 10.0 + blockStartY[blockPos] - scrollOffset;
    final rects = <Rect>[];

    for (var p = 0; p < block.paragraphs.length; p++) {
      final pStart = starts[p];
      final pEnd = pStart + block.paragraphs[p].length;
      if (endOffset <= pStart) break;
      if (startOffset >= pEnd) continue;

      final paraScreenY = blockScreenTop + layout.headerHeight + layout.paraTopOffsets[p];
      final paraExtent = layout.itemExtents[p];
      if (paraScreenY + paraExtent < -120.0 ||
          paraScreenY > config.viewportHeight + 120.0) {
        continue;
      }

      final s = math.max(startOffset, pStart);
      final e = math.min(endOffset, pEnd);
      if (s >= e) continue;

      final tp = TextPainter(
        text: TextSpan(text: block.paragraphs[p], style: bodyStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout(maxWidth: config.contentWidth);
      final metrics = tp.computeLineMetrics();
      final boxes = tp.getBoxesForSelection(
        TextSelection(baseOffset: s - pStart, extentOffset: e - pStart),
      );
      tp.dispose();

      for (final box in boxes) {
        if (box.right <= box.left) continue;
        final bounds = ReaderAnnotationPainter.resolveLineVisualBounds(
          lineOriginY: paraScreenY,
          metrics: metrics,
          fallbackBoxTop: box.top,
          fallbackBoxBottom: box.bottom,
          fontSize: config.fontSize,
          boxCenterY: (box.top + box.bottom) * 0.5,
        );
        rects.add(
          Rect.fromLTRB(
            config.horizontalPadding + box.left,
            bounds.top,
            config.horizontalPadding + box.right,
            bounds.bottom,
          ),
        );
      }
    }
    return rects;
  }

  /// 检测连续滚动点击点是否命中某条批注
  static Annotation? hitTestAnnotation({
    required Offset localPos,
    required double scrollOffset,
    required double topPadding,
    required List<ChapterBlock> blocks,
    required List<double> blockStartY,
    required Map<int, ScrollChapterLayout> layouts,
    required TypographyConfig config,
    required TextScaler textScaler,
    required Map<int, List<Annotation>> annotationsByChapter,
    required Annotation? Function(List<Annotation>, int) findByOffset,
  }) {
    final hit = hitTestOffset(
      localPos: localPos,
      scrollOffset: scrollOffset,
      topPadding: topPadding,
      blocks: blocks,
      blockStartY: blockStartY,
      layouts: layouts,
      config: config,
      textScaler: textScaler,
    );
    if (hit == null) return null;
    final list = annotationsByChapter[hit.chapterIndex] ?? const <Annotation>[];
    if (list.isEmpty) return null;

    Annotation? visualHit;
    var bestLen = 1 << 30;
    for (final ann in list) {
      if (ann.isDeleted) continue;
      final rects = computeSelectionRects(
        chapterIndex: hit.chapterIndex,
        startOffset: ann.startOffset,
        endOffset: ann.endOffset,
        scrollOffset: scrollOffset,
        topPadding: topPadding,
        blocks: blocks,
        blockStartY: blockStartY,
        layouts: layouts,
        config: config,
        textScaler: textScaler,
      );
      for (final r in rects) {
        if (r.inflate(5.0).contains(localPos)) {
          final len = ann.endOffset - ann.startOffset;
          if (len < bestLen) {
            bestLen = len;
            visualHit = ann;
          }
          break;
        }
      }
    }
    return visualHit ?? findByOffset(list, hit.charOffset);
  }
}
