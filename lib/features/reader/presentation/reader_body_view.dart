import 'dart:ui' as ui show Image;
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/components/empty_error_view.dart';
import '../../tts/tts_control_sheet.dart';
import '../domain/annotation_styles.dart';
import '../engine/chapter_media_protocol.dart';
import '../engine/page_models.dart';
import '../engine/reader_page_slot.dart';
import 'reader_annotation_controller.dart';
import 'reader_overlay_bars.dart';
import 'reader_pager_views.dart';
import 'reader_selection_overlay.dart';

/// 阅读器内容画布、加载/错误反馈与顶底悬浮菜单装配层
class ReaderBodyView extends StatelessWidget {
  const ReaderBodyView({
    super.key,
    required this.pagerKey,
    required this.loading,
    required this.errorMsg,
    required this.menuVisible,
    required this.turnMode,
    required this.initialCharOffset,
    this.scrollJumpCommand = const ScrollJumpCommand(token: 0, chapterIndex: 0),
    required this.paper,
    required this.config,
    required this.topSafe,
    required this.botSafe,
    required this.currentItem,
    required this.prevItem,
    required this.nextItem,
    required this.scrollBlocks,
    required this.chapterIndex,
    required this.totalChapters,
    required this.chapterTitles,
    required this.bookTitle,
    this.bookAuthor = '',
    required this.chapterTitle,
    required this.inShelf,
    this.isBookmarked = false,
    this.isLocalBook = false,
    this.isTtsActive = false,
    this.isTtsPlaying = false,
    this.ttsSleepBadge = '',
    required this.onRetry,
    required this.onToggleMenu,
    required this.onCommitNext,
    required this.onCommitPrev,
    required this.onNeedAppendNextChapter,
    required this.onRequestPrevChapter,
    required this.onScrollChapterProgress,
    required this.onBack,
    this.onTapTts,
    this.onToggleTtsPlayPause,
    required this.onToggleBookmark,
    required this.onOpenSource,
    required this.onAddToShelf,
    required this.onOpenDownload,
    required this.onJumpChapter,
    required this.onOpenCatalog,
    required this.onOpenBookmarks,
    required this.onOpenSearch,
    required this.onToggleDark,
    required this.onOpenTypography,
    this.annotationsByChapter = const {},
    this.activeSelection,
    this.activeAnnotationColor = AnnotationColor.amber,
    this.activeAnnotationStyle = AnnotationStyle.highlight,
    this.onLongPressPage,
    this.onTryTapAnnotation,
    this.onLongPressScrollAt,
    this.onTapScrollAnnotation,
    this.onClearSelection,
    this.onScrollViewportChanged,
    this.onDragSelectionStart,
    this.onDragSelectionEnd,
    this.onSelectAnnotationStyle,
    this.onQuickHighlight,
    this.onWriteSelectionNote,
    this.onCopySelection,
    this.bookId = '',
    this.fileStore,
    this.resolvedImages = const {},
    this.imageCacheVersion = 0,
    this.onTryTapImage,
    this.onTapScrollImage,
    this.menuGapBanner,
    this.catalogHasGapBadge = false,
  });

  final GlobalKey<ReaderPagerViewsState> pagerKey;
  final bool loading;
  final String? errorMsg;
  final bool menuVisible;
  final PageTurnMode turnMode;
  final int initialCharOffset, imageCacheVersion;
  final ScrollJumpCommand scrollJumpCommand;
  final ReaderPaperTheme paper;
  final TypographyConfig config;
  final double topSafe;
  final double botSafe;
  final PageRenderItem? currentItem;
  final PageRenderItem? prevItem;
  final PageRenderItem? nextItem;
  final List<ChapterBlock> scrollBlocks;
  final int chapterIndex;
  final int totalChapters;
  final List<String> chapterTitles;
  final String bookTitle, bookAuthor, bookId;
  final String chapterTitle;
  final bool inShelf;
  final bool isBookmarked;
  final bool isLocalBook;
  final bool isTtsActive;
  final bool isTtsPlaying;
  final String ttsSleepBadge;
  final VoidCallback onRetry;
  final VoidCallback onToggleMenu;
  final VoidCallback onCommitNext;
  final VoidCallback onCommitPrev;
  final VoidCallback onNeedAppendNextChapter;
  final VoidCallback onRequestPrevChapter;
  final void Function(int chapterIndex, int charOffset) onScrollChapterProgress;
  final VoidCallback onBack;
  final VoidCallback? onTapTts;
  final VoidCallback? onToggleTtsPlayPause;
  final VoidCallback onToggleBookmark;
  final VoidCallback onOpenSource;
  final VoidCallback onAddToShelf;
  final VoidCallback onOpenDownload;
  final ValueChanged<int> onJumpChapter;
  final VoidCallback onOpenCatalog;
  final VoidCallback onOpenBookmarks;
  final VoidCallback onOpenSearch;
  final VoidCallback onToggleDark;
  final VoidCallback onOpenTypography;
  final Map<int, List<Annotation>> annotationsByChapter;
  final ReaderTextSelection? activeSelection;
  final AnnotationColor activeAnnotationColor;
  final AnnotationStyle activeAnnotationStyle;
  final ValueChanged<Offset>? onLongPressPage;
  final bool Function(Offset localPos)? onTryTapAnnotation, onTryTapImage;
  final void Function(int chapterIndex, int charOffset)? onLongPressScrollAt;
  final ValueChanged<Annotation>? onTapScrollAnnotation;
  final VoidCallback? onClearSelection, onScrollViewportChanged;
  final ValueChanged<Offset>? onDragSelectionStart, onDragSelectionEnd;
  final ValueChanged<AnnotationStyle>? onSelectAnnotationStyle;
  final ValueChanged<AnnotationColor>? onQuickHighlight;
  final VoidCallback? onWriteSelectionNote, onCopySelection;
  final ChapterFileStore? fileStore;
  final Map<String, ui.Image> resolvedImages;
  final ValueChanged<ChapterImageToken>? onTapScrollImage;
  final Widget? menuGapBanner;
  final bool catalogHasGapBadge;

  @override
  Widget build(BuildContext context) {
    final sel = activeSelection;
    final hasSel = sel != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (loading)
          Center(child: CircularProgressIndicator(color: paper.accent))
        else if (errorMsg != null || currentItem == null)
          _buildErrorView(context)
        else
          ReaderPagerViews(
            key: pagerKey,
            turnMode: turnMode,
            bookTitle: bookTitle,
            initialCharOffset: initialCharOffset,
            scrollJumpCommand: scrollJumpCommand,
            currentItem: currentItem!,
            prevItem: prevItem,
            nextItem: nextItem,
            scrollBlocks: scrollBlocks,
            config: config,
            theme: paper,
            hasPrevChapter: chapterIndex > 0,
            hasNextChapter: chapterIndex + 1 < totalChapters,
            onCommitNext: onCommitNext,
            onCommitPrev: onCommitPrev,
            onTapCenterMenu: onToggleMenu,
            onNeedAppendNextChapter: onNeedAppendNextChapter,
            onRequestPrevChapter: onRequestPrevChapter,
            onScrollChapterProgress: onScrollChapterProgress,
            annotationsByChapter: annotationsByChapter,
            hasActiveSelection: hasSel,
            activeScrollSelection: (turnMode == PageTurnMode.scroll && hasSel)
                ? (chapterIndex: sel.chapterIndex, start: sel.startOffset, end: sel.endOffset)
                : null,
            onLongPressPage: onLongPressPage,
            onTryTapAnnotation: onTryTapAnnotation,
            onLongPressScrollAt: onLongPressScrollAt,
            onTapScrollAnnotation: onTapScrollAnnotation,
            onClearSelection: onClearSelection,
            onScrollViewportChanged: onScrollViewportChanged,
            bookId: bookId,
            fileStore: fileStore,
            resolvedImages: resolvedImages,
            imageCacheVersion: imageCacheVersion,
            onTryTapImage: onTryTapImage,
            onTapScrollImage: onTapScrollImage,
          ),
        if (!menuVisible &&
            hasSel &&
            !loading &&
            errorMsg == null &&
            currentItem != null)
          ReaderSelectionOverlay(
            selection: sel,
            paper: paper,
            lineHeight: config.lineHeight,
            topSafe: topSafe,
            botSafe: botSafe,
            activeColor: activeAnnotationColor,
            activeStyle: activeAnnotationStyle,
            drawSelectionRects: turnMode != PageTurnMode.scroll,
            onDragStartHandle: onDragSelectionStart ?? (_) {},
            onDragEndHandle: onDragSelectionEnd ?? (_) {},
            onSelectStyle: onSelectAnnotationStyle ?? (_) {},
            onQuickHighlight: onQuickHighlight ?? (_) {},
            onWriteNote: onWriteSelectionNote ?? () {},
            onCopyQuote: onCopySelection ?? () {},
            onCancel: onClearSelection ?? () {},
            bookTitle: bookTitle,
            bookAuthor: bookAuthor,
            fontFamily: config.fontFamily,
          ),
        if (!menuVisible &&
            !hasSel &&
            isTtsActive &&
            !loading &&
            errorMsg == null &&
            currentItem != null &&
            onTapTts != null)
          ReaderTtsFloatingPill(
            paper: paper,
            botSafe: botSafe,
            isPlaying: isTtsPlaying,
            sleepBadge: ttsSleepBadge,
            onTapExpand: onTapTts!,
            onTogglePlayPause: onToggleTtsPlayPause ?? () {},
          ),
        if (menuVisible) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggleMenu,
            ),
          ),
          ReaderTopBar(
            paper: paper,
            topSafe: topSafe,
            bookTitle: bookTitle,
            chapterTitle: chapterTitle,
            inShelf: inShelf,
            isBookmarked: isBookmarked,
            isLocalBook: isLocalBook,
            isTtsActive: isTtsActive,
            onBack: onBack,
            onTapTts: onTapTts,
            onToggleBookmark: onToggleBookmark,
            onOpenSource: onOpenSource,
            onAddToShelf: onAddToShelf,
            onOpenDownload: onOpenDownload,
          ),
          ?menuGapBanner,
          ReaderBottomBar(
            paper: paper,
            botSafe: botSafe,
            chapterIndex: chapterIndex,
            totalChapters: totalChapters,
            chapterTitles: chapterTitles,
            onJumpChapter: onJumpChapter,
            onOpenCatalog: onOpenCatalog,
            onOpenBookmarks: onOpenBookmarks,
            onOpenSearch: onOpenSearch,
            onToggleDark: onToggleDark,
            onOpenTypography: onOpenTypography,
            catalogHasGapBadge: catalogHasGapBadge,
          ),
        ],
      ],
    );
  }

  /// 阅读器加载失败视图：前景严格适配纸面色板，并在顶栏收起时提供安全区返回按钮
  Widget _buildErrorView(BuildContext context) {
    final onPaperAccent =
        paper.isDark ? const Color(0xFF062119) : Colors.white;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggleMenu,
          child: ColoredBox(
            color: paper.background,
            child: EmptyErrorView(
              icon: Icons.wifi_off_rounded,
              title: '章节加载失败',
              description: errorMsg,
              actionLabel: '重新加载',
              onAction: onRetry,
              iconColor: paper.accent,
              iconBackgroundColor: paper.accent.withValues(alpha: 0.14),
              titleColor: paper.textColor,
              descriptionColor: paper.secondaryText,
              actionBackgroundColor: paper.accent,
              actionForegroundColor: onPaperAccent,
            ),
          ),
        ),
        if (!menuVisible)
          Positioned(
            top: topSafe + 4.0,
            left: 8.0,
            child: IconButton(
              tooltip: '返回',
              constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
              onPressed: onBack,
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 19.0,
                color: paper.textColor,
              ),
            ),
          ),
      ],
    );
  }
}
