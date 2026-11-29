import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../domain/scroll_text_hit_tester.dart';
import '../engine/chapter_media_protocol.dart';
import '../engine/page_models.dart';
import '../engine/reader_image_layout.dart';
import '../engine/reader_page_slot.dart';
import '../engine/reader_scroll_layout.dart';
import '../engine/typography_engine.dart';
import 'reader_annotation_painter.dart';

/// 阅读器正文坐标命中与选区矩形测算器（支持单页、双页对开与连续滚动三种模式）
class ReaderTextHitTester {
  const ReaderTextHitTester._();

  /// 根据局部坐标在分页/双页视口内命中绝对字符偏移（未命中正文或落在书脊/页眉页脚返回 null）
  static int? hitTestPageOffset({
    required PageRenderItem item,
    required TypographyConfig config,
    required Offset localPos,
    bool clampToPage = false,
  }) {
    final resolved = _resolveColumnForX(item, config, localPos.dx, clamp: clampToPage);
    if (resolved == null) return null;

    final page = resolved.page;
    if (page.lines.isEmpty) return null;

    final colLocalX = localPos.dx - resolved.columnOriginX;
    var currentY = config.topPadding +
        (page.showChapterHeading
            ? TypographyEngine.measureHeadingHeight(item.chapterTitle, config)
            : 0.0);

    if (!clampToPage &&
        (localPos.dy < currentY - 8.0 ||
            localPos.dy > config.viewportHeight - config.bottomPadding + 6.0)) {
      return null;
    }

    TypedLine? hitLine;
    var hitLineY = currentY;
    var bestDist = double.infinity;

    for (final line in page.lines) {
      final lineH = ReaderImageLayout.effectiveLineHeight(line, config);
      final lineBottom = currentY + lineH;
      if (localPos.dy >= currentY - 4.0 && localPos.dy <= lineBottom + 4.0) {
        if (line.isImage) return null;
        hitLine = line;
        hitLineY = currentY;
        bestDist = 0.0;
        break;
      }
      if (!line.isImage) {
        final center = currentY + lineH * 0.5;
        final dist = (localPos.dy - center).abs();
        if (dist < bestDist) {
          bestDist = dist;
          hitLine = line;
          hitLineY = currentY;
        }
      }
      currentY += lineH;
      if (line.isLastLineOfPara) currentY += config.paragraphGap;
    }

    if (hitLine == null) return null;
    if (!clampToPage && bestDist > config.lineHeight * 0.85 + config.paragraphGap) {
      return null;
    }

    final bodyStyle = TypographyEngine.bodyStyle(config, Colors.black);
    final lineTp = TextPainter(
      text: TextSpan(text: hitLine.text, style: bodyStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final textW = lineTp.width;
    final dxInLine = colLocalX - config.horizontalPadding;
    if (!clampToPage && (dxInLine < -20.0 || dxInLine > textW + 24.0)) {
      lineTp.dispose();
      return null;
    }

    final clampedDx = dxInLine.clamp(0.0, textW);
    final dyInLine = (localPos.dy - hitLineY).clamp(0.0, config.lineHeight);
    final pos = lineTp.getPositionForOffset(Offset(clampedDx, dyInLine));
    lineTp.dispose();

    return (hitLine.charStart + pos.offset).clamp(hitLine.charStart, hitLine.charEnd);
  }

  /// 计算选区 `[startOffset, endOffset)` 在当前单页/双页视口中的所有视觉矩形
  static List<Rect> computePageSelectionRects({
    required PageRenderItem item,
    required TypographyConfig config,
    required int startOffset,
    required int endOffset,
  }) {
    if (endOffset <= startOffset) return const [];
    final bodyStyle = TypographyEngine.bodyStyle(config, Colors.black);
    final rects = <Rect>[];

    void collectColumn(TypedPage page, double columnOriginX) {
      var currentY = config.topPadding +
          (page.showChapterHeading
              ? TypographyEngine.measureHeadingHeight(item.chapterTitle, config)
              : 0.0);
      for (final line in page.lines) {
        final lineH = ReaderImageLayout.effectiveLineHeight(line, config);
        if (line.isImage) {
          currentY += lineH;
          if (line.isLastLineOfPara) currentY += config.paragraphGap;
          continue;
        }
        final s = math.max(startOffset, line.charStart);
        final e = math.min(endOffset, line.charEnd);
        if (s < e) {
          final tp = TextPainter(
            text: TextSpan(text: line.text, style: bodyStyle),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout();
          final metrics = tp.computeLineMetrics();
          final boxes = tp.getBoxesForSelection(
            TextSelection(baseOffset: s - line.charStart, extentOffset: e - line.charStart),
          );
          tp.dispose();
          for (final box in boxes) {
            if (box.right <= box.left) continue;
            final bounds = ReaderAnnotationPainter.resolveLineVisualBounds(
              lineOriginY: currentY,
              metrics: metrics,
              fallbackBoxTop: box.top,
              fallbackBoxBottom: box.bottom,
              fontSize: config.fontSize,
            );
            rects.add(
              Rect.fromLTRB(
                columnOriginX + config.horizontalPadding + box.left,
                bounds.top,
                columnOriginX + config.horizontalPadding + box.right,
                bounds.bottom,
              ),
            );
          }
        }
        currentY += lineH;
        if (line.isLastLineOfPara) currentY += config.paragraphGap;
      }
    }

    collectColumn(item.page, 0.0);
    if (item.isDualPage && item.rightPage != null) {
      collectColumn(item.rightPage!, config.viewportWidth + item.spineWidth);
    }
    return rects;
  }

  /// 检测分页模式点击点是否命中某条已保存批注（优先视觉框精准碰撞，再兜底偏移区间）
  static Annotation? hitTestPageAnnotation({
    required PageRenderItem item,
    required TypographyConfig config,
    required Offset localPos,
    required List<Annotation> annotations,
  }) {
    if (annotations.isEmpty) return null;
    Annotation? visualHit;
    var bestLen = 1 << 30;
    final maxEnd = item.rightPage?.charEnd ?? item.page.charEnd;
    for (final ann in annotations) {
      if (ann.isDeleted) continue;
      if (ann.endOffset <= item.page.charStart || ann.startOffset >= maxEnd) continue;
      final rects = computePageSelectionRects(
        item: item,
        config: config,
        startOffset: ann.startOffset,
        endOffset: ann.endOffset,
      );
      for (final r in rects) {
        if (r.inflate(5.0).contains(localPos)) {
          final spanLen = ann.endOffset - ann.startOffset;
          if (spanLen < bestLen) {
            bestLen = spanLen;
            visualHit = ann;
          }
          break;
        }
      }
    }
    if (visualHit != null) return visualHit;

    final offset = hitTestPageOffset(item: item, config: config, localPos: localPos);
    if (offset == null) return null;
    return findAnnotationAtOffset(annotations, offset);
  }

  /// 检测分页/双页点击坐标是否落在插图矩形内（命中则返回对应 ChapterImageToken）
  static ChapterImageToken? hitTestPageImage({
    required PageRenderItem item,
    required TypographyConfig config,
    required Offset localPos,
  }) {
    final resolved = _resolveColumnForX(item, config, localPos.dx, clamp: false);
    if (resolved == null) return null;
    final page = resolved.page;
    var currentY = config.topPadding +
        (page.showChapterHeading
            ? TypographyEngine.measureHeadingHeight(item.chapterTitle, config)
            : 0.0);
    for (final line in page.lines) {
      final lineH = ReaderImageLayout.effectiveLineHeight(line, config);
      if (line.isImage && line.imageToken != null) {
        final rect = ReaderImageLayout.resolveLineImageRect(
          line: line,
          originX: resolved.columnOriginX + config.horizontalPadding,
          topY: currentY,
          config: config,
        );
        if (rect.contains(localPos)) return line.imageToken;
      }
      currentY += lineH;
      if (line.isLastLineOfPara) currentY += config.paragraphGap;
    }
    return null;
  }

  /// 连续滚动模式坐标命中（委托 `ScrollTextHitTester`）
  static ({int chapterIndex, int charOffset})? hitTestScrollOffset({
    required Offset localPos,
    required double scrollOffset,
    required double topPadding,
    required List<ChapterBlock> blocks,
    required List<double> blockStartY,
    required Map<int, ScrollChapterLayout> layouts,
    required TypographyConfig config,
    required TextScaler textScaler,
    bool clampToVisible = false,
  }) =>
      ScrollTextHitTester.hitTestOffset(
        localPos: localPos, scrollOffset: scrollOffset, topPadding: topPadding,
        blocks: blocks, blockStartY: blockStartY, layouts: layouts,
        config: config, textScaler: textScaler, clampToVisible: clampToVisible,
      );

  /// 连续滚动模式选区矩形测算（委托 `ScrollTextHitTester`）
  static List<Rect> computeScrollSelectionRects({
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
  }) =>
      ScrollTextHitTester.computeSelectionRects(
        chapterIndex: chapterIndex, startOffset: startOffset, endOffset: endOffset,
        scrollOffset: scrollOffset, topPadding: topPadding,
        blocks: blocks, blockStartY: blockStartY, layouts: layouts,
        config: config, textScaler: textScaler,
      );

  /// 连续滚动模式批注碰撞检测（委托 `ScrollTextHitTester`）
  static Annotation? hitTestScrollAnnotation({
    required Offset localPos,
    required double scrollOffset,
    required double topPadding,
    required List<ChapterBlock> blocks,
    required List<double> blockStartY,
    required Map<int, ScrollChapterLayout> layouts,
    required TypographyConfig config,
    required TextScaler textScaler,
    required Map<int, List<Annotation>> annotationsByChapter,
  }) =>
      ScrollTextHitTester.hitTestAnnotation(
        localPos: localPos, scrollOffset: scrollOffset, topPadding: topPadding,
        blocks: blocks, blockStartY: blockStartY, layouts: layouts,
        config: config, textScaler: textScaler,
        annotationsByChapter: annotationsByChapter,
        findByOffset: findAnnotationAtOffset,
      );

  /// 按字符偏移查找命中的批注（区间重叠时优先匹配跨度最紧凑的一条）
  static Annotation? findAnnotationAtOffset(
    List<Annotation> annotations,
    int charOffset,
  ) {
    Annotation? best;
    var bestSpan = 1 << 30;
    for (final ann in annotations) {
      if (ann.isDeleted) continue;
      if (charOffset >= ann.startOffset && charOffset < ann.endOffset) {
        final span = ann.endOffset - ann.startOffset;
        if (span < bestSpan) {
          bestSpan = span;
          best = ann;
        }
      }
    }
    return best;
  }

  static ({TypedPage page, double columnOriginX})? _resolveColumnForX(
    PageRenderItem item,
    TypographyConfig config,
    double dx, {
    required bool clamp,
  }) {
    if (!item.isDualPage) return (page: item.page, columnOriginX: 0.0);
    final colW = config.viewportWidth;
    final rightStart = colW + item.spineWidth;
    if (dx <= colW) return (page: item.page, columnOriginX: 0.0);
    if (dx >= rightStart) {
      if (item.rightPage == null) {
        return clamp ? (page: item.page, columnOriginX: 0.0) : null;
      }
      return (page: item.rightPage!, columnOriginX: rightStart);
    }
    if (!clamp) return null;
    if (item.rightPage != null && dx >= colW + item.spineWidth * 0.5) {
      return (page: item.rightPage!, columnOriginX: rightStart);
    }
    return (page: item.page, columnOriginX: 0.0);
  }
}
