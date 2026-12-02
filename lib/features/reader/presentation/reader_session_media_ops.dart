part of 'reader_session_controller.dart';

/// 阅读器会话控制器的插图预解码缓存、版本透传与简繁/净化即时重载扩展
extension ReaderSessionMediaOps on ReaderSessionController {
  /// 懒创建并持有与当前阅读器会话绑定生命周期的插图解码缓存
  ReaderImageCache ensureImageCache() {
    return _imageCache ??= ReaderImageCache(
      fileStore: ref.read(chapterFileStoreProvider),
      onImageDecoded: _emit,
    );
  }

  /// 当前已解码插图快照与版本号
  Map<String, ui.Image> get resolvedImages => _imageCache?.snapshot ?? const {};
  int get imageCacheVersion => _imageCache?.version ?? 0;

  /// 为当前显示槽位及邻居插图调度异步解码
  void scheduleSlotImages() {
    if (_disposed || bookId.isEmpty || loading || paragraphs.isEmpty) return;
    final cache = ensureImageCache();
    cache.predecodeForParagraphs(bookId, paragraphs);
    for (final block in scrollBlocks) {
      cache.predecodeForParagraphs(bookId, block.paragraphs, maxCount: 6);
    }
  }

  /// 构造包含最新 `imageCacheVersion` 的分页/双页三连槽位，驱动图像加载完自动刷新矢量缓存
  ({PageRenderItem? prev, PageRenderItem? current, PageRenderItem? next})
      buildSlotsWithMedia({bool? isDualPage, double? spineWidth}) {
    final raw = buildSlots(isDualPage: isDualPage, spineWidth: spineWidth);
    final ver = imageCacheVersion;
    PageRenderItem? attachVersion(PageRenderItem? item) {
      if (item == null || item.imageCacheVersion == ver) return item;
      return PageRenderItem(
        chapterIndex: item.chapterIndex,
        chapterTitle: item.chapterTitle,
        page: item.page,
        totalPagesInChapter: item.totalPagesInChapter,
        bookTitle: item.bookTitle,
        rightPage: item.rightPage,
        isDualPage: item.isDualPage,
        spineWidth: item.spineWidth,
        config: item.config,
        imageCacheVersion: ver,
      );
    }

    final current = attachVersion(raw.current);
    if (current != null && !_disposed && bookId.isNotEmpty) {
      ensureImageCache().predecodeForSlot(bookId, current);
    }
    return (
      prev: attachVersion(raw.prev),
      current: current,
      next: attachVersion(raw.next),
    );
  }

  /// 当简繁转换模式或正文净化规则发生变化时，清空内存缓存重新拉取当前章并保持字符锚点重排
  Future<void> reloadCurrentChapterForTransform() async {
    if (_disposed || book == null || chapters.isEmpty) return;
    final targetIndex = chapterIndex.clamp(0, chapters.length - 1);
    final targetOffset = charAnchorOffset < 0 ? 0 : charAnchorOffset;
    loader.invalidateBook(bookId);
    window.clear();
    await loadChapter(targetIndex, charOffset: targetOffset);
  }

  /// 强制忽略本地冷缓存并从网络重抓当前章节完整内容（用于洗掉旧版分页规则残留的残缺章节）
  Future<void> reloadCurrentChapterFromNetwork() async {
    if (_disposed || book == null || chapters.isEmpty) return;
    final targetIndex = chapterIndex.clamp(0, chapters.length - 1);
    final targetOffset = charAnchorOffset < 0 ? 0 : charAnchorOffset;
    loader.invalidateBook(bookId);
    window.clear();
    await loadChapter(targetIndex, charOffset: targetOffset, forceRefresh: true);
  }
}
