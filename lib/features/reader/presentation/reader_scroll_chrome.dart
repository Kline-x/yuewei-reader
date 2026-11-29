import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../domain/chapter_offset_mapper.dart';
import '../engine/chapter_media_protocol.dart';
import '../engine/page_models.dart';
import '../engine/reader_image_layout.dart';
import '../engine/reader_page_slot.dart';
import '../engine/reader_scroll_layout.dart';
import 'reader_annotation_painter.dart';
import 'reader_image_viewer_sheet.dart';

/// 「上下」滚动模式顶部吸顶页眉：状态栏至小标题区域 100% 纯底色实遮挡，下方短羽化渐隐杜绝透字重影
class ReaderScrollTopHeader extends StatelessWidget {
  const ReaderScrollTopHeader({
    super.key,
    required this.topPadding,
    required this.horizontalPadding,
    required this.chapterTitle,
    required this.theme,
  });

  final double topPadding;
  final double horizontalPadding;
  final String chapterTitle;
  final ReaderPaperTheme theme;

  @override
  Widget build(BuildContext context) {
    final bg = theme.background;
    final metaStyle = TextStyle(
      fontSize: 11.5,
      color: theme.secondaryText,
      fontWeight: FontWeight.w500,
    );
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: topPadding,
              color: bg,
              alignment: Alignment.topLeft,
              padding: EdgeInsets.only(
                left: horizontalPadding,
                right: horizontalPadding,
                top: (topPadding - 24.0).clamp(12.0, 80.0),
              ),
              child: Text(
                chapterTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: metaStyle,
              ),
            ),
            Container(
              height: 14.0,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [bg, bg.withValues(alpha: 0.0)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「上下」滚动模式底部极简进度栏：上沿柔光渐显 + 安全区纯色实遮挡（书名 + 当前章内百分比）
class ReaderScrollBottomFooter extends StatelessWidget {
  const ReaderScrollBottomFooter({
    super.key,
    required this.bottomPadding,
    required this.horizontalPadding,
    required this.bookTitle,
    required this.chapterProgress,
    required this.theme,
  });

  final double bottomPadding;
  final double horizontalPadding;
  final String bookTitle;
  final double chapterProgress;
  final ReaderPaperTheme theme;

  @override
  Widget build(BuildContext context) {
    final bg = theme.background;
    final metaStyle = TextStyle(
      fontSize: 11.5,
      color: theme.secondaryText,
      fontWeight: FontWeight.w500,
    );
    final pct = (chapterProgress * 100).round().clamp(1, 100);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 12.0,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [bg.withValues(alpha: 0.0), bg],
                ),
              ),
            ),
            Container(
              height: bottomPadding,
              color: bg,
              padding: EdgeInsets.only(
                left: horizontalPadding,
                right: horizontalPadding,
                top: 10.0,
              ),
              alignment: Alignment.topCenter,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      bookTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                  ),
                  const SizedBox(width: 12.0),
                  Text('本章 $pct%', style: metaStyle),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「上下」滚动模式定高 Sliver 构造器（与 ReaderScrollLayout 测量高 1:1 精确锁定）
class ReaderScrollMetrics {
  const ReaderScrollMetrics._();

  static Widget buildPrevChapterSliver({
    required double topPadding,
    required bool hasPrevChapter,
    required double buttonHeight,
    required ReaderPaperTheme theme,
    required VoidCallback onRequestPrevChapter,
  }) {
    final metaStyle = TextStyle(
      fontSize: 11.5,
      color: theme.accent,
      fontWeight: FontWeight.w500,
    );
    return SliverPadding(
      padding: EdgeInsets.only(top: topPadding + 10.0),
      sliver: SliverToBoxAdapter(
        child: hasPrevChapter
            ? SizedBox(
                height: buttonHeight,
                child: Center(
                  child: TextButton(
                    onPressed: onRequestPrevChapter,
                    child: Text('点击加载上一章', style: metaStyle),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }

  static Widget buildBottomHintSliver({
    required TypographyConfig config,
    required ReaderPaperTheme theme,
    required bool hasNextChapter,
  }) {
    final metaStyle = TextStyle(
      fontSize: 11.5,
      color: theme.secondaryText,
      fontWeight: FontWeight.w500,
    );
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        config.horizontalPadding,
        16.0,
        config.horizontalPadding,
        config.bottomPadding + 56.0,
      ),
      sliver: SliverToBoxAdapter(
        child: Center(
          child: Text(
            hasNextChapter ? '上滑继续无缝阅读下一章' : '本章已是全书最后一章',
            style: metaStyle,
          ),
        ),
      ),
    );
  }

  static List<Widget> buildChapterBlockSlivers({
    required ChapterBlock block,
    required ScrollChapterLayout layout,
    required TypographyConfig config,
    required ReaderPaperTheme theme,
    required TextStyle bodyStyle,
    List<Annotation> annotations = const [],
    ({int start, int end})? activeSelectionRange,
    TextScaler textScaler = TextScaler.noScaling,
    String bookId = '',
    ChapterFileStore? fileStore,
    ValueChanged<ChapterImageToken>? onTapImage,
  }) {
    final hPad = EdgeInsets.symmetric(horizontal: config.horizontalPadding);
    final starts = ChapterOffsetMapper.paragraphStartOffsets(block.paragraphs);
    return [
      SliverPadding(
        padding: hPad,
        sliver: SliverToBoxAdapter(
          child: SizedBox(
            height: layout.headerHeight,
            child: Padding(
              padding: const EdgeInsets.only(top: 12.0, bottom: 20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (layout.showDivider) ...[
                    Divider(
                      height: 28.0,
                      thickness: 0.7,
                      color: theme.secondaryText.withValues(alpha: 0.22),
                    ),
                    const SizedBox(height: 8.0),
                  ],
                  Text(
                    block.chapterTitle,
                    style: TextStyle(
                      fontSize: config.fontSize * 1.32,
                      fontWeight: FontWeight.w800,
                      height: 1.32,
                      color: theme.textColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: hPad,
        sliver: SliverVariedExtentList.builder(
          itemCount: block.paragraphs.length,
          itemExtentBuilder: (i, _) => layout.itemExtents[i],
          itemBuilder: (_, i) {
            final para = block.paragraphs[i];
            final imageToken = ReaderImageLayout.tryParseToken(para);
            if (imageToken != null) {
              final imgSize = ReaderImageLayout.measureImageSize(imageToken, config);
              return Padding(
                padding: EdgeInsets.only(bottom: config.paragraphGap),
                child: ReaderScrollImageTile(
                  bookId: bookId, token: imageToken, displaySize: imgSize,
                  theme: theme, fileStore: fileStore,
                  onTap: onTapImage == null ? null : () => onTapImage(imageToken),
                ),
              );
            }
            final pStart = starts[i];
            final pEnd = pStart + para.length;
            final paraAnns = annotations.isEmpty
                ? const <Annotation>[]
                : annotations
                    .where((a) => !a.isDeleted && a.endOffset > pStart && a.startOffset < pEnd)
                    .toList(growable: false);
            final hasSel = activeSelectionRange != null &&
                activeSelectionRange.end > pStart &&
                activeSelectionRange.start < pEnd;
            Widget textWidget = Text(para, style: bodyStyle);
            if (paraAnns.isNotEmpty || hasSel) {
              textWidget = CustomPaint(
                painter: ScrollParagraphAnnotationPainter(
                  paragraphText: para,
                  paraStartOffset: pStart,
                  bodyStyle: bodyStyle,
                  contentWidth: config.contentWidth,
                  textScaler: textScaler,
                  annotations: paraAnns,
                  activeSelectionRange: hasSel ? activeSelectionRange : null,
                  theme: theme,
                  passBackground: true,
                ),
                foregroundPainter: ScrollParagraphAnnotationPainter(
                  paragraphText: para,
                  paraStartOffset: pStart,
                  bodyStyle: bodyStyle,
                  contentWidth: config.contentWidth,
                  textScaler: textScaler,
                  annotations: paraAnns,
                  activeSelectionRange: null,
                  theme: theme,
                  passBackground: false,
                ),
                child: textWidget,
              );
            }
            return Padding(
              padding: EdgeInsets.only(bottom: config.paragraphGap),
              child: Align(
                alignment: Alignment.topLeft,
                child: textWidget,
              ),
            );
          },
        ),
      ),
    ];
  }
}
