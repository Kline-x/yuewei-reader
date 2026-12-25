part of 'reader_page.dart';

/// 阅读器主视口与功能面板回调装配子模块（确保 reader_page.dart 与本文件均 ≤ 350 行）
extension _ReaderPageBodyBuilder on _ReaderPageState {
  Widget _buildBody({
    required BuildContext context,
    required BoxConstraints constraints,
    required ReaderSettingsState settings,
    required TtsState tts,
    required bool ttsForBook,
    required Brightness systemBrightness,
    required ReaderPaperTheme paper,
    required List<Bookmark> bookmarks,
    required List<Annotation> annotations,
  }) {
    final media = MediaQuery.paddingOf(context);
    final geometry = DualPageComposer.resolveDualPageGeometry(
      constraints: constraints,
      layoutMode: settings.layoutMode,
      turnMode: settings.turnMode,
      displayFeatures: MediaQuery.displayFeaturesOf(context),
    );
    final topSafe = media.top > 0 ? media.top : 24.0;
    final botSafe = media.bottom > 0 ? media.bottom : 16.0;
    final config = TypographyConfig(
      fontSize: settings.fontSize,
      lineHeightRatio: settings.spacingPreset.ratio,
      paragraphGap: settings.paragraphGap,
      letterSpacing: settings.letterSpacing,
      viewportWidth: geometry.columnWidth,
      viewportHeight: constraints.maxHeight,
      horizontalPadding: settings.horizontalPadding,
      topPadding: topSafe + 34.0,
      bottomPadding: botSafe + (ttsForBook ? 72.0 : 28.0),
      fontFamily: settings.fontFamily,
      indentFirstLine: settings.indentFirstLine,
    );
    _session.syncForBuild(
      config,
      settings.turnMode,
      isDualPage: geometry.isDualPage,
      spineWidth: geometry.spineWidth,
    );
    final slots = _session.buildSlotsWithMedia(
      isDualPage: geometry.isDualPage,
      spineWidth: geometry.spineWidth,
    );
    final isLocalBook = _session.book?.sourceId == kLocalBookSourceId;
    final isScrollMode = settings.turnMode == PageTurnMode.scroll;
    final currentSlot = slots.current;
    final resolvedTitle = _session.book?.title ?? widget.bookTitle ?? '';
    final resolvedAuthor = _session.book?.author ?? widget.bookAuthor ?? '';
    final annotationsByChapter = ReaderAnnotationController.groupByChapter(annotations);
    final isBookmarked = ReaderBookmarkHelper.isSlotBookmarked(
      bookmarks: bookmarks, chapterIndex: _session.chapterIndex, currentSlot: currentSlot,
      charAnchorOffset: _session.charAnchorOffset, isScrollMode: isScrollMode,
    );
    final gapReport = _gapCtrl.reportFor(_session.book, _session.chapters);
    final menuGapBanner = _menuVisible
        ? ReaderGapSupplementHelper.buildReaderMenuBanner(
            report: gapReport, currentListIndex: _session.chapterIndex, controller: _gapCtrl,
            paper: paper, topSafe: topSafe, onSupplement: () => unawaited(_runReaderGapSupplement()),
          )
        : null;

    return ReaderBodyView(
      pagerKey: _pagerKey,
      loading: _session.loading,
      errorMsg: _session.errorMsg,
      menuVisible: _menuVisible,
      turnMode: settings.turnMode,
      initialCharOffset: _session.charAnchorOffset,
      scrollJumpCommand: _session.scrollJumpCommand,
      paper: paper,
      config: config,
      topSafe: topSafe,
      botSafe: botSafe,
      currentItem: currentSlot,
      prevItem: slots.prev,
      nextItem: slots.next,
      scrollBlocks: _session.scrollBlocks,
      chapterIndex: _session.chapterIndex,
      totalChapters: _session.chapters.length,
      chapterTitles: _session.chapterTitles,
      bookTitle: resolvedTitle,
      bookAuthor: resolvedAuthor,
      bookId: widget.bookId,
      fileStore: ref.read(chapterFileStoreProvider),
      resolvedImages: _session.resolvedImages,
      imageCacheVersion: _session.imageCacheVersion,
      chapterTitle: _session.currentChapterTitle,
      inShelf: _session.book?.isInShelf ?? false,
      isBookmarked: isBookmarked,
      isLocalBook: isLocalBook,
      isTtsActive: ttsForBook,
      isTtsPlaying: tts.isPlaying,
      ttsSleepBadge: tts.formattedSleepBadge,
      annotationsByChapter: annotationsByChapter,
      activeSelection: _annCtrl.selection,
      activeAnnotationColor: _annCtrl.activeColor,
      activeAnnotationStyle: _annCtrl.activeStyle,
      onRetry: _session.retryCurrent,
      onToggleMenu: () => _setMenuVisible(!_menuVisible),
      onCommitNext: () { _annCtrl.clearSelection(); _session.commitNext(); },
      onCommitPrev: () { _annCtrl.clearSelection(); _session.commitPrev(); },
      onNeedAppendNextChapter: _session.appendNextScrollChapter,
      onRequestPrevChapter: () => _session.loadChapter(_session.chapterIndex - 1, landOnLastPage: true),
      onScrollChapterProgress: _session.handleScrollChapterProgress,
      onLongPressPage: (pos) => _annCtrl.startPageSelection(
        localPos: pos,
        slot: currentSlot,
        config: config,
        paragraphs: currentSlot == null ? const [] : _session.paragraphsForChapter(currentSlot.chapterIndex),
      ),
      onTryTapAnnotation: (pos) => _tryTapPageAnnotation(pos, currentSlot, config, annotationsByChapter),
      onTryTapImage: (pos) => _tryTapPageImage(pos, currentSlot, config),
      onTapScrollImage: (token) => unawaited(_openImageViewer(token)),
      onLongPressScrollAt: _startScrollSelection,
      onTapScrollAnnotation: (ann) => unawaited(_openAnnotationDetail(ann)),
      onClearSelection: _annCtrl.clearSelection,
      onScrollViewportChanged: _refreshScrollSelectionRects,
      onDragSelectionStart: (pos) => _dragHandle(true, pos, isScrollMode, currentSlot, config),
      onDragSelectionEnd: (pos) => _dragHandle(false, pos, isScrollMode, currentSlot, config),
      onSelectAnnotationStyle: _annCtrl.setActiveStyle,
      onQuickHighlight: _handleQuickHighlight,
      onWriteSelectionNote: () => unawaited(
        ReaderSheetsLauncher.writeSelectionNote(
          context: context, controller: _annCtrl, runWithGuard: _runWithSheetGuard,
        ),
      ),
      onCopySelection: _handleCopySelection,
      onBack: () {
        _annCtrl.clearSelection();
        final nav = Navigator.of(context);
        if (nav.canPop()) nav.pop();
      },
      onTapTts: () => ReaderTtsBinding.onTapHeadphone(
        context: context, ttsState: tts, ttsNotifier: _ttsNotifier, session: _session,
        currentItem: slots.current, isScrollMode: isScrollMode,
        setMenuVisible: _setMenuVisible, runWithGuard: _runWithSheetGuard,
      ),
      onToggleTtsPlayPause: _ttsNotifier.togglePlayPause,
      onToggleBookmark: () => ReaderBookmarkHelper.toggleCurrentBookmark(
        context: context, db: _session.db, bookId: widget.bookId,
        chapterIndex: _session.chapterIndex, chapterTitle: _session.currentChapterTitle,
        existingBookmarks: bookmarks, currentItem: slots.current, paragraphs: _session.paragraphs,
        charAnchorOffset: _session.charAnchorOffset, isScrollMode: isScrollMode,
      ),
      onAddToShelf: () => ReaderSheetsLauncher.addToShelf(
        context: context, ref: ref, db: _session.db, book: _session.book, onBookUpdated: _session.updateBook,
      ),
      onOpenSource: () => ReaderSheetsLauncher.openSourceSheet(
        context: context, ref: ref, db: _session.db, book: _session.book,
        currentChapterIndex: _session.chapterIndex, currentChapterTitle: _session.currentChapterTitle,
        loader: _session.loader, window: _session.window, runWithGuard: _runWithSheetGuard,
        onSwitched: _handleSourceSwitched,
      ),
      onOpenDownload: () => ReaderSheetsLauncher.openDownloadSheet(
        context: context, bookId: widget.bookId, bookTitle: _session.book?.title ?? '',
        totalChapters: _session.chapters.length, currentChapterIndex: _session.chapterIndex,
        onReloadCurrentChapter: isLocalBook ? null : _session.reloadCurrentChapterFromNetwork,
        runWithGuard: _runWithSheetGuard,
      ),
      onJumpChapter: (idx) { _annCtrl.clearSelection(); _session.loadChapter(idx); },
      onOpenCatalog: () {
        final cur = (_session.chapterIndex >= 0 && _session.chapterIndex < _session.chapters.length)
            ? _session.chapters[_session.chapterIndex].chapterIndex
            : _session.chapterIndex;
        unawaited(ReaderSheetsLauncher.openCatalogSheet(
          context: context, chapters: _session.chapters, currentChapterIndex: cur,
          enableGapDetection: !isLocalBook,
          onSupplementGaps: isLocalBook ? null : _runReaderGapSupplement,
          gapController: isLocalBook ? null : _gapCtrl,
          onSelectChapter: _jumpToChapterFromCatalog, runWithGuard: _runWithSheetGuard,
        ));
      },
      menuGapBanner: menuGapBanner,
      catalogHasGapBadge: gapReport.hasGaps,
      onOpenBookmarks: () => ReaderSheetsLauncher.openBookmarkSheet(
        context: context, db: _session.db, bookId: widget.bookId, currentChapterIndex: _session.chapterIndex,
        onSelectBookmark: _jumpToBookmark, runWithGuard: _runWithSheetGuard,
        bookTitle: resolvedTitle, bookAuthor: resolvedAuthor,
      ),
      onOpenSearch: () => ReaderSheetsLauncher.openInBookSearchSheet(
        context: context, bookId: widget.bookId, chapters: _session.chapters,
        fileStore: ref.read(chapterFileStoreProvider), isLocalBook: isLocalBook,
        chineseVariant: settings.chineseVariant, loadChineseVariant: _resolveSearchVariant,
        loadPurgeRules: () => PurgeRuleRepository(db: _session.db).loadActiveRules(bookId: widget.bookId),
        onSelectHit: _jumpToSearchHit, runWithGuard: _runWithSheetGuard,
      ),
      onToggleDark: () => ref.read(readerSettingsProvider.notifier).toggleDarkQuick(systemBrightness: systemBrightness),
      onOpenTypography: () => ReaderSheetsLauncher.openTypographySheet(
        context: context, runWithGuard: _runWithSheetGuard,
        bookId: widget.bookId, currentBookId: widget.bookId, bookTitle: resolvedTitle,
      ),
    );
  }

  Future<({List<Chapter> chapters, int currentChapterIndex})?> _runReaderGapSupplement([
    void Function(String msg)? onProgress,
  ]) => ReaderGapSupplementHelper.runForReader(
        context: context, ref: ref, controller: _gapCtrl, session: _session,
        onClearPictureCache: () => _pagerKey.currentState?.clearPictureCache(),
        onProgress: onProgress,
      );

  Future<ChineseVariantMode> _resolveSearchVariant() async {
    final notifier = ref.read(readerSettingsProvider.notifier);
    if (notifier.hasResolvedVariant) return ref.read(readerSettingsProvider).chineseVariant;
    return ChineseVariantMode.fromName(await _session.db.getPreference(kPrefChineseVariantMode));
  }

  int _resolveChapterListIndex(int chapterKey) {
    final chapters = _session.chapters;
    if (chapterKey >= 0 && chapterKey < chapters.length && chapters[chapterKey].chapterIndex == chapterKey) {
      return chapterKey;
    }
    return chapters.indexWhere((c) => c.chapterIndex == chapterKey);
  }

  Future<void> _jumpToChapterFromCatalog(int chapterIndex) async {
    final targetIdx = _resolveChapterListIndex(chapterIndex);
    if (targetIdx < 0) return;
    _setMenuVisible(false);
    await _locateReader(targetIdx, 0);
  }

  void _startScrollSelection(int chIdx, int charOffset) {
    final title = (chIdx >= 0 && chIdx < _session.chapters.length)
        ? _session.chapters[chIdx].title
        : _session.currentChapterTitle;
    _annCtrl.startSelection(
      chapterIndex: chIdx, chapterTitle: title,
      paragraphs: _session.paragraphsForChapter(chIdx), anchorOffset: charOffset,
      computeRects: (s, e) => _pagerKey.currentState?.computeScrollSelectionRects(chIdx, s, e) ?? const [],
    );
  }

  void _dragHandle(bool isStart, Offset pos, bool isScrollMode, PageRenderItem? slot, TypographyConfig cfg) {
    final cur = _annCtrl.selection;
    if (cur == null) return;
    _annCtrl.dragHandle(
      isStart: isStart, localPos: pos, isScrollMode: isScrollMode, slot: slot, config: cfg,
      paragraphs: _session.paragraphsForChapter(cur.chapterIndex),
      hitTestScroll: (p) => _pagerKey.currentState?.hitTestScrollOffset(p, clamp: true),
      computeScrollRects: (ch, s, e) => _pagerKey.currentState?.computeScrollSelectionRects(ch, s, e) ?? const [],
    );
  }

  void _refreshScrollSelectionRects() {
    final cur = _annCtrl.selection;
    if (cur == null) return;
    _annCtrl.refreshRects(
      _pagerKey.currentState?.computeScrollSelectionRects(cur.chapterIndex, cur.startOffset, cur.endOffset) ?? const [],
    );
  }

  bool _tryTapPageAnnotation(
    Offset localPos, PageRenderItem? slot, TypographyConfig config, Map<int, List<Annotation>> byChapter,
  ) {
    if (slot == null) return false;
    final hit = ReaderTextHitTester.hitTestPageAnnotation(
      item: slot, config: config, localPos: localPos, annotations: byChapter[slot.chapterIndex] ?? const [],
    );
    if (hit == null) return false;
    unawaited(_openAnnotationDetail(hit));
    return true;
  }

  bool _tryTapPageImage(Offset localPos, PageRenderItem? slot, TypographyConfig config) {
    if (slot == null) return false;
    final token = ReaderTextHitTester.hitTestPageImage(item: slot, config: config, localPos: localPos);
    if (token == null) return false;
    unawaited(_openImageViewer(token));
    return true;
  }

  Future<void> _openImageViewer(ChapterImageToken token) => _runWithSheetGuard(
        () => ReaderImageViewerSheet.show(
          context,
          bookId: widget.bookId,
          token: token,
          fileStore: ref.read(chapterFileStoreProvider),
          predecodedImage: _session.ensureImageCache().getImage(widget.bookId, token.assetName),
        ),
      );

  Future<void> _openAnnotationDetail(Annotation ann) => ReaderSheetsLauncher.openAnnotationDetail(
        context: context, db: _session.db, controller: _annCtrl,
        annotation: ann, runWithGuard: _runWithSheetGuard,
        bookTitle: _session.book?.title ?? widget.bookTitle ?? '',
        bookAuthor: _session.book?.author ?? widget.bookAuthor ?? '',
        fontFamily: ref.read(readerSettingsProvider).fontFamily,
      );

  Future<void> _bootstrapAndSyncTts() async {
    await _session.bootstrap(widget.initialChapterIndex);
    if (!mounted) return;
    final tts = ref.read(ttsControllerProvider);
    final hasExplicitOffset = widget.initialCharOffset != null &&
        _session.chapters.isNotEmpty &&
        _session.errorMsg == null;
    if (!tts.isActive || tts.bookId != widget.bookId) {
      if (hasExplicitOffset) {
        await _locateReader(_session.chapterIndex, widget.initialCharOffset!);
      }
      return;
    }
    ReaderTtsBinding.attach(
      owner: this,
      tts: _ttsNotifier,
      session: _session,
      onLocate: (chIdx, offset) => _locateReader(chIdx, offset, animate: true),
    );
    final shouldFollowActiveTts = widget.initialChapterIndex == null ||
        widget.initialChapterIndex == tts.chapterIndex;
    if (shouldFollowActiveTts &&
        _session.chapters.isNotEmpty &&
        tts.paragraphs.isNotEmpty) {
      final targetOffset = TtsController.charOffsetOfParagraph(
        tts.paragraphs,
        tts.paragraphIndex,
      );
      if (_session.chapterIndex != tts.chapterIndex ||
          _session.charAnchorOffset != targetOffset) {
        await _locateReader(tts.chapterIndex, targetOffset, animate: false);
      }
    } else if (!shouldFollowActiveTts && hasExplicitOffset) {
      await _locateReader(_session.chapterIndex, widget.initialCharOffset!);
    }
  }

  Future<void> _handleQuickHighlight(AnnotationColor color) async {
    final saved = await _annCtrl.saveCurrentSelection(color: color);
    if (saved != null && mounted) AppFeedback.showToast(context, '已添加${color.label}划线');
  }

  Future<void> _handleCopySelection() async {
    final cur = _annCtrl.selection;
    if (cur == null) return;
    await Clipboard.setData(ClipboardData(text: cur.quote));
    _annCtrl.clearSelection();
    if (mounted) AppFeedback.showToast(context, '已复制选中文字');
  }
}
