import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../core/storage/chapter_asset_store.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../engine/chapter_media_protocol.dart';
import '../engine/page_models.dart';
import '../engine/reader_image_layout.dart';

/// 阅读器全屏沉浸黑透赏图弹窗（支持双指缩放、双击还原与图片说明标注）
class ReaderImageViewerSheet extends StatefulWidget {
  const ReaderImageViewerSheet({
    super.key,
    required this.bookId,
    required this.token,
    this.fileStore,
    this.predecodedImage,
  });

  final String bookId;
  final ChapterImageToken token;
  final ChapterFileStore? fileStore;
  final ui.Image? predecodedImage;

  static Future<void> show(
    BuildContext context, {
    required String bookId,
    required ChapterImageToken token,
    ChapterFileStore? fileStore,
    ui.Image? predecodedImage,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭插图预览',
      barrierColor: Colors.black.withValues(alpha: 0.92),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => ReaderImageViewerSheet(
        bookId: bookId, token: token, fileStore: fileStore, predecodedImage: predecodedImage,
      ),
      transitionBuilder: (_, anim, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: child,
      ),
    );
  }

  @override
  State<ReaderImageViewerSheet> createState() => _ReaderImageViewerSheetState();
}

class _ReaderImageViewerSheetState extends State<ReaderImageViewerSheet> {
  final TransformationController _transformCtrl = TransformationController();
  Future<File?>? _fileFuture;

  @override
  void initState() {
    super.initState();
    final store = widget.fileStore;
    if (store != null && widget.bookId.isNotEmpty) {
      _fileFuture = store.resolveBookAssetFile(
        widget.bookId, widget.token.assetName, requireExists: true,
      );
    }
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  void _handleDoubleTap() {
    _transformCtrl.value = _transformCtrl.value.isIdentity()
        ? Matrix4.diagonal3Values(2.0, 2.0, 1.0)
        : Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.paddingOf(context);
    final caption = widget.token.alt.isNotEmpty
        ? '${widget.token.alt} · ${widget.token.width}×${widget.token.height}'
        : '插图 ${widget.token.width}×${widget.token.height}';
    return Material(
      color: Colors.transparent,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => Navigator.of(context).maybePop(),
            onDoubleTap: _handleDoubleTap,
            child: InteractiveViewer(
              key: const Key('reader_image_interactive_viewer'),
              transformationController: _transformCtrl,
              minScale: 0.8,
              maxScale: 4.0,
              clipBehavior: Clip.none,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 48.0),
                  child: _buildImageContent(),
                ),
              ),
            ),
          ),
          Positioned(
            top: media.top + 8.0,
            right: 12.0,
            child: IconButton(
              key: const Key('reader_image_viewer_close'),
              tooltip: '关闭预览',
              style: IconButton.styleFrom(
                backgroundColor: Colors.black.withValues(alpha: 0.48),
                foregroundColor: Colors.white,
                minimumSize: const Size(44.0, 44.0),
              ),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.close_rounded, size: 22.0),
            ),
          ),
          Positioned(
            left: 16.0, right: 16.0, bottom: media.bottom + 18.0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 8.0),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.56),
                    borderRadius: BorderRadius.circular(14.0),
                  ),
                  child: Text(
                    caption,
                    maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.35),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImageContent() {
    final store = widget.fileStore;
    if (store != null) {
      final syncFile = store.resolveBookAssetFileSync(widget.bookId, widget.token.assetName);
      if (syncFile != null && syncFile.existsSync()) return _buildFileImage(syncFile);
      if (_fileFuture != null) {
        return FutureBuilder<File?>(
          future: _fileFuture,
          builder: (_, snap) {
            final f = snap.data;
            if (f != null) return _buildFileImage(f);
            if (widget.predecodedImage != null) {
              return RawImage(image: widget.predecodedImage, fit: BoxFit.contain);
            }
            return snap.connectionState == ConnectionState.waiting
                ? const CircularProgressIndicator(color: Colors.white70)
                : _buildBrokenPlaceholder();
          },
        );
      }
    }
    if (widget.predecodedImage != null) {
      return RawImage(image: widget.predecodedImage, fit: BoxFit.contain);
    }
    return _buildBrokenPlaceholder();
  }

  Widget _buildFileImage(File file) => Image.file(
        file,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => widget.predecodedImage != null
            ? RawImage(image: widget.predecodedImage, fit: BoxFit.contain)
            : _buildBrokenPlaceholder(),
      );

  Widget _buildBrokenPlaceholder() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16.0),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.broken_image_outlined, color: Colors.white60, size: 40.0),
            const SizedBox(height: 10.0),
            Text(
              widget.token.alt.isNotEmpty ? widget.token.alt : '插图文件暂不可用',
              style: const TextStyle(color: Colors.white70, fontSize: 13.5),
            ),
          ],
        ),
      );
}

/// 连续滚动模式单段插图卡片（带圆角居中 Image.file 与柔和失败占位，点击弹出全屏赏图）
class ReaderScrollImageTile extends StatefulWidget {
  const ReaderScrollImageTile({
    super.key,
    required this.bookId,
    required this.token,
    required this.displaySize,
    required this.theme,
    this.fileStore,
    this.onTap,
  });

  final String bookId;
  final ChapterImageToken token;
  final Size displaySize;
  final ReaderPaperTheme theme;
  final ChapterFileStore? fileStore;
  final VoidCallback? onTap;

  @override
  State<ReaderScrollImageTile> createState() => _ReaderScrollImageTileState();
}

class _ReaderScrollImageTileState extends State<ReaderScrollImageTile> {
  Future<File?>? _fileFuture;

  @override
  void initState() {
    super.initState();
    _initFileFuture();
  }

  @override
  void didUpdateWidget(covariant ReaderScrollImageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId ||
        oldWidget.token.assetName != widget.token.assetName ||
        oldWidget.fileStore != widget.fileStore) {
      _initFileFuture();
    }
  }

  void _initFileFuture() {
    final store = widget.fileStore;
    if (store == null || widget.bookId.isEmpty) {
      _fileFuture = null;
      return;
    }
    final sync = store.resolveBookAssetFileSync(widget.bookId, widget.token.assetName);
    _fileFuture = sync != null
        ? null
        : store.resolveBookAssetFile(widget.bookId, widget.token.assetName, requireExists: true);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.displaySize.height,
      width: double.infinity,
      child: Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox(
            width: widget.displaySize.width,
            height: widget.displaySize.height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(ReaderImageLayout.imageCornerRadius),
              child: _buildInner(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInner() {
    final store = widget.fileStore;
    if (store == null || widget.bookId.isEmpty) return _buildFallback();
    final sync = store.resolveBookAssetFileSync(widget.bookId, widget.token.assetName);
    if (sync != null) return _fileImg(sync);
    return FutureBuilder<File?>(
      future: _fileFuture,
      builder: (_, snap) => snap.data == null ? _buildFallback() : _fileImg(snap.data!),
    );
  }

  Widget _fileImg(File file) => Image.file(
        file,
        width: widget.displaySize.width,
        height: widget.displaySize.height,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _buildFallback(),
      );

  Widget _buildFallback() => CustomPaint(
        size: widget.displaySize,
        painter: _ScrollImagePlaceholderPainter(theme: widget.theme, alt: widget.token.alt),
      );
}

class _ScrollImagePlaceholderPainter extends CustomPainter {
  const _ScrollImagePlaceholderPainter({required this.theme, required this.alt});
  final ReaderPaperTheme theme;
  final String alt;

  @override
  void paint(Canvas canvas, Size size) => ReaderImageLayout.drawPlaceholderBox(
        canvas, rect: Offset.zero & size, theme: theme, alt: alt,
      );

  @override
  bool shouldRepaint(covariant _ScrollImagePlaceholderPainter oldDelegate) =>
      oldDelegate.theme.id != theme.id || oldDelegate.alt != alt;
}
