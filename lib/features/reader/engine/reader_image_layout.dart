import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'chapter_media_protocol.dart';
import 'page_models.dart';

/// 阅读器内嵌插图居中几何测算与 Canvas 矢量绘制工具（分页、双页与滚动共享 1:1 尺寸规范）
class ReaderImageLayout {
  const ReaderImageLayout._();

  static const double maxPageHeightRatio = 0.78;
  static const double imageCornerRadius = 10.0;

  /// 若段落为合法图片占位令牌则返回解析结果，否则返回 null
  static ChapterImageToken? tryParseToken(String paragraph) =>
      parseImageToken(paragraph);

  /// 测算插图在当前排版区内的适应尺寸（超宽按 contentWidth 等比缩放，最大高不超过 contentHeight * 0.78）
  static Size measureImageSize(
    ChapterImageToken token,
    TypographyConfig config,
  ) {
    final rawW = token.width > 0 ? token.width.toDouble() : 160.0;
    final rawH = token.height > 0 ? token.height.toDouble() : 120.0;
    final maxW = math.max(40.0, config.contentWidth);
    final maxH = math.max(
      config.lineHeight,
      config.contentHeight * maxPageHeightRatio,
    );

    var scale = 1.0;
    if (rawW > maxW) {
      scale = math.min(scale, maxW / rawW);
    }
    if (rawH * scale > maxH) {
      scale = math.min(scale, maxH / rawH);
    }
    final displayW = (rawW * scale).clamp(1.0, maxW);
    final displayH = (rawH * scale).floorToDouble().clamp(1.0, maxH);
    return Size(displayW, displayH);
  }

  /// 获取单个排版行占用的基准高度（图片行取 blockHeight，普通文本行取 config.lineHeight）
  static double effectiveLineHeight(TypedLine line, TypographyConfig config) {
    if (line.imageToken != null && line.blockHeight > 0) {
      return line.blockHeight;
    }
    return config.lineHeight;
  }

  /// 计算图片排版行在页面坐标系内的水平居中矩形
  static Rect resolveLineImageRect({
    required TypedLine line,
    required double originX,
    required double topY,
    required TypographyConfig config,
  }) {
    final token = line.imageToken;
    if (token == null) {
      return Rect.fromLTWH(originX, topY, config.contentWidth, config.lineHeight);
    }
    final measured = measureImageSize(token, config);
    final blockH = line.blockHeight > 0 ? line.blockHeight : measured.height;
    final left = originX + math.max(0.0, (config.contentWidth - measured.width) * 0.5);
    final top = topY + math.max(0.0, (blockH - measured.height) * 0.5);
    return Rect.fromLTWH(left, top, measured.width, measured.height);
  }

  /// 从已解码图像映射表中按 bookId + assetName（或纯 assetName）检索图像对象
  static ui.Image? lookupResolvedImage(
    Map<String, ui.Image> resolvedImages, {
    required String assetName,
    String? bookId,
  }) {
    if (resolvedImages.isEmpty) return null;
    if (bookId != null && bookId.isNotEmpty) {
      final scoped = resolvedImages['$bookId::$assetName'];
      if (scoped != null) return scoped;
    }
    return resolvedImages[assetName];
  }

  /// 在 Canvas 上绘制居中圆角高清插图，未加载或图片失效时绘制柔雅占位卡片
  static void drawPageImageBlock(
    Canvas canvas, {
    required Rect rect,
    required ChapterImageToken token,
    required ReaderPaperTheme theme,
    ui.Image? image,
  }) {
    final rrect = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(imageCornerRadius),
    );
    if (image != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        image.width.toDouble(),
        image.height.toDouble(),
      );
      canvas.save();
      canvas.clipRRect(rrect);
      canvas.drawImageRect(
        image,
        src,
        rect,
        Paint()
          ..filterQuality = FilterQuality.high
          ..isAntiAlias = true,
      );
      canvas.restore();

      final borderPaint = Paint()
        ..color = theme.secondaryText.withValues(alpha: 0.14)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8;
      canvas.drawRRect(rrect, borderPaint);
      return;
    }

    drawPlaceholderBox(
      canvas,
      rect: rect,
      theme: theme,
      alt: token.alt,
    );
  }

  /// 绘制温和优雅的纸感插图占位框（不依赖图标字体，离屏录制同样清晰）
  static void drawPlaceholderBox(
    Canvas canvas, {
    required Rect rect,
    required ReaderPaperTheme theme,
    String alt = '',
  }) {
    final rrect = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(imageCornerRadius),
    );
    final bgPaint = Paint()
      ..color = theme.textColor.withValues(alpha: theme.isDark ? 0.08 : 0.045);
    canvas.drawRRect(rrect, bgPaint);

    final borderPaint = Paint()
      ..color = theme.secondaryText.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    canvas.drawRRect(rrect, borderPaint);

    if (rect.width < 36 || rect.height < 36) return;

    final iconSize = math.min(28.0, math.min(rect.width, rect.height) * 0.34);
    final hasCaption = alt.isNotEmpty && rect.height >= 72.0 && rect.width >= 96.0;
    final iconCenter = Offset(
      rect.center.dx,
      hasCaption ? rect.center.dy - 10.0 : rect.center.dy,
    );
    final stroke = Paint()
      ..color = theme.secondaryText.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final frame = RRect.fromRectAndRadius(
      Rect.fromCenter(center: iconCenter, width: iconSize, height: iconSize * 0.8),
      const Radius.circular(4.0),
    );
    canvas.drawRRect(frame, stroke);

    final f = frame.outerRect;
    final mountain = Path()
      ..moveTo(f.left + f.width * 0.14, f.bottom - f.height * 0.18)
      ..lineTo(f.left + f.width * 0.42, f.top + f.height * 0.44)
      ..lineTo(f.left + f.width * 0.62, f.top + f.height * 0.68)
      ..lineTo(f.left + f.width * 0.76, f.top + f.height * 0.52)
      ..lineTo(f.right - f.width * 0.12, f.bottom - f.height * 0.18);
    canvas.drawPath(mountain, stroke);
    canvas.drawCircle(
      Offset(f.left + f.width * 0.72, f.top + f.height * 0.28),
      math.max(1.5, iconSize * 0.08),
      Paint()..color = theme.secondaryText.withValues(alpha: 0.55),
    );

    if (hasCaption) {
      final tp = TextPainter(
        text: TextSpan(
          text: alt,
          style: TextStyle(
            fontSize: 11.5,
            color: theme.secondaryText.withValues(alpha: 0.85),
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(24.0, rect.width - 24.0));
      tp.paint(
        canvas,
        Offset(
          rect.center.dx - tp.width * 0.5,
          frame.bottom + 8.0,
        ),
      );
      tp.dispose();
    }
  }
}
