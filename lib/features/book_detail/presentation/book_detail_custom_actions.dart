import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/database/app_database.dart';
import '../../../core/platform/host_bridge.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/components/book_cover.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../local_import/data/local_import_service.dart';
import '../../local_import/engine/image_dimension_probe.dart';
import '../../local_import/presentation/txt_split_rule_sheet.dart';
import 'book_detail_tiles.dart';

/// 底部抽屉共用的单行操作项（供详情自定义抽屉与书架长按抽屉复用）
class SoftSheetActionTile extends StatelessWidget {
  const SoftSheetActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final fg = color ?? tokens.textPrimary;
    return InkWell(
      borderRadius: BorderRadius.circular(SoftRadius.control),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.sm, vertical: 14.0),
        child: Row(children: [
          Icon(icon, size: 21.0, color: fg),
          const SizedBox(width: SoftSpacing.md),
          Text(label, style: SoftTypography.body.copyWith(color: fg, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// 全站通用的自定义书籍封面选取/还原助手（兼顾图片魔数校验、缓存驱逐与临时拷贝清理）
class BookCoverCustomHelper {
  const BookCoverCustomHelper._();

  /// 调起宿主选图并持久化为 `local_cover://` 契约路径，完成后删除 `picked_images/` 临时拷贝
  static Future<Book?> pickAndApplyCustomCover(
    BuildContext context, {
    required Book book,
    required AppDatabase db,
    required ChapterFileStore fileStore,
  }) async {
    final picked = await HostBridge.instance.pickImageFile();
    if (picked == null) return null;

    final file = File(picked.path);
    try {
      if (!await file.exists()) throw FileSystemException('所选图片文件不存在', picked.path);
      final length = await file.length();
      if (length <= 0) throw const FormatException('所选图片文件为空');
      if (length > LocalImportService.maxCoverBytes) throw const FormatException('封面图片超过 25MB 上限');
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > LocalImportService.maxCoverBytes) {
        throw const FormatException('封面图片无效或超过 25MB 上限');
      }
      final detectedExt = ImageDimensionProbe.detectImageExtension(bytes);
      if (detectedExt == null) throw const FormatException('请选择有效的 PNG / JPG / WEBP / GIF 图片');

      await _evictCoverImageCache(fileStore, book.coverUrl);
      final coverUrl = await fileStore.saveBookCoverBytes(book.id, bytes, ext: detectedExt);
      await _evictCoverImageCache(fileStore, coverUrl);

      await (db.update(db.books)..where((t) => t.id.equals(book.id))).write(
        BooksCompanion(coverUrl: Value(coverUrl), updatedAt: Value(DateTime.now())),
      );
      final updated = await db.getBookById(book.id);
      if (context.mounted) AppFeedback.showToast(context, '已更新《${book.title}》封面');
      return updated;
    } catch (e) {
      final msg = e is FormatException ? e.message : (e is FileSystemException ? e.message : '更换封面失败，请重试');
      if (context.mounted) AppFeedback.showToast(context, msg, isError: true);
      return null;
    } finally {
      await cleanupTempCopyIfUnder(file, 'picked_images');
    }
  }

  /// 删除本地封面目录并清空 `Books.coverUrl`，还原文字/网络默认封面
  static Future<Book?> restoreDefaultCover(
    BuildContext context, {
    required Book book,
    required AppDatabase db,
    required ChapterFileStore fileStore,
  }) async {
    try {
      await _evictCoverImageCache(fileStore, book.coverUrl);
      await fileStore.deleteBookCover(book.id);
      await (db.update(db.books)..where((t) => t.id.equals(book.id))).write(
        BooksCompanion(coverUrl: const Value(''), updatedAt: Value(DateTime.now())),
      );
      final updated = await db.getBookById(book.id);
      if (context.mounted) AppFeedback.showToast(context, '已还原默认封面');
      return updated;
    } catch (_) {
      if (context.mounted) AppFeedback.showToast(context, '还原封面失败，请重试', isError: true);
      return null;
    }
  }

  static Future<void> _evictCoverImageCache(ChapterFileStore fileStore, String coverUrl) async {
    if (!ChapterFileStore.isLocalCoverUrl(coverUrl)) return;
    final file = await fileStore.resolveLocalCoverFile(coverUrl);
    if (file != null) await FileImage(file).evict();
  }

  /// 仅清理位于指定临时子目录（如 `picked_images` / `picked_books`）下的源拷贝副本
  static Future<void> cleanupTempCopyIfUnder(File file, String dirSegment) async {
    try {
      if (!p.split(file.path).contains(dirSegment)) return;
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// 带右下角编辑相机角标的可点击详情封面
class EditableBookCover extends StatelessWidget {
  const EditableBookCover({super.key, required this.book, this.onTap});

  final Book book;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cover = BookCover(title: book.title, coverUrl: book.coverUrl, width: 96.0, height: 132.0, radius: 16.0);
    if (onTap == null) return cover;
    final tokens = SoftTokens.of(context);
    return Semantics(
      button: true,
      label: '更换封面',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            cover,
            Positioned(
              right: 6.0,
              bottom: 6.0,
              child: Container(
                width: 26.0,
                height: 26.0,
                decoration: BoxDecoration(
                  color: tokens.card.withValues(alpha: 0.92),
                  shape: BoxShape.circle,
                  border: Border.all(color: tokens.borderSubtle, width: 0.8),
                  boxShadow: [BoxShadow(color: tokens.shadowColor, blurRadius: 4.0)],
                ),
                child: Icon(Icons.photo_camera_outlined, size: 14.0, color: tokens.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 书籍详情页自定义封面与本地重分章 / 重解插图操作协调器
class BookDetailCustomActions {
  const BookDetailCustomActions._();

  static bool isLocalEpub(Book book) => book.sourceId == kLocalBookSourceId && book.category.contains('EPUB');
  static bool isLocalTxt(Book book) => book.sourceId == kLocalBookSourceId && !book.category.contains('EPUB');

  /// 滚动定位至当前正在阅读章节
  static void scrollToCurrentChapter({
    required ScrollController scrollCtrl,
    required GlobalKey headerKey,
    required List<Chapter> displayChapters,
    required Book book,
  }) {
    final idx = displayChapters.indexWhere((c) => c.chapterIndex == book.currentChapterIndex);
    if (idx < 0 || !scrollCtrl.hasClients) return;
    final box = headerKey.currentContext?.findRenderObject() as RenderBox?;
    final headerH = (box?.size.height ?? 460.0) + SoftSpacing.sm + SoftSpacing.lg;
    final target = (headerH + idx * BookDetailChapterTile.rowExtent - 72.0).clamp(0.0, scrollCtrl.position.maxScrollExtent);
    scrollCtrl.animateTo(target, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
  }

  /// 根据本地藏书类型自动触发重新分章（TXT）或重新选文件解析插图（EPUB）
  static Future<({Book book, List<Chapter> chapters})?> handleLocalBookAction(
    BuildContext context, {
    required Book book,
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required LocalImportService importService,
  }) =>
      isLocalEpub(book)
          ? reparseLocalEpubBook(context, book: book, db: db, fileStore: fileStore, importService: importService)
          : resplitLocalTxtBook(context, book: book, db: db, importService: importService);

  /// 弹出详情页操作抽屉（支持仅封面项或包含本地藏书重分章 / 重解插图项）
  static Future<void> showActionsSheet(
    BuildContext context, {
    required Book book,
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required LocalImportService importService,
    required ValueChanged<({Book book, List<Chapter>? chapters})> onBookUpdated,
    bool coverOnly = false,
  }) async {
    final hasLocalCover = ChapterFileStore.isLocalCoverUrl(book.coverUrl);
    final showResplit = !coverOnly && isLocalTxt(book);
    final showReparseEpub = !coverOnly && isLocalEpub(book);

    await SoftBottomSheet.show<void>(
      context,
      title: coverOnly ? '自定义书籍封面' : '书籍管理与自定义',
      subtitle: book.title,
      headerIcon: coverOnly ? Icons.photo_library_outlined : Icons.tune_rounded,
      maxHeightFactor: 0.6,
      builder: (sheetCtx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.sm, SoftSpacing.xl, SoftSpacing.xl),
        children: [
          SoftSheetActionTile(
            icon: Icons.add_photo_alternate_outlined, label: '更换自定义封面',
            onTap: () async {
              Navigator.of(sheetCtx).pop();
              final updated = await BookCoverCustomHelper.pickAndApplyCustomCover(context, book: book, db: db, fileStore: fileStore);
              if (updated != null) onBookUpdated((book: updated, chapters: null));
            },
          ),
          if (hasLocalCover)
            SoftSheetActionTile(
              icon: Icons.restore_outlined, label: '还原默认封面',
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                final updated = await BookCoverCustomHelper.restoreDefaultCover(context, book: book, db: db, fileStore: fileStore);
                if (updated != null) onBookUpdated((book: updated, chapters: null));
              },
            ),
          if (showResplit)
            SoftSheetActionTile(
              icon: Icons.auto_fix_high_rounded, label: '自定义重新分章',
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                final res = await resplitLocalTxtBook(context, book: book, db: db, importService: importService);
                if (res != null) onBookUpdated(res);
              },
            ),
          if (showReparseEpub)
            SoftSheetActionTile(
              icon: Icons.image_search_rounded, label: '重新选文件解析插图',
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                final res = await reparseLocalEpubBook(context, book: book, db: db, fileStore: fileStore, importService: importService);
                if (res != null) onBookUpdated(res);
              },
            ),
        ],
      ),
    );
  }

  /// 对既有本地 TXT 藏书执行规则预览并重新分章（保留进度/分组并重映射书签批注）
  static Future<({Book book, List<Chapter> chapters})?> resplitLocalTxtBook(
    BuildContext context, {required Book book, required AppDatabase db, required LocalImportService importService}) async {
    try {
      final sampleText = await importService.loadCachedTxtBookText(book.id, maxChars: 120 * 1024);
      if (!context.mounted) return null;
      if (sampleText.trim().isEmpty) {
        AppFeedback.showToast(context, '本地章节缓存缺失，无法重新分章', isError: true);
        return null;
      }
      final rule = await showTxtSplitRuleSheet(
        context, title: book.title, sampleBytesOrEmpty: const [], sampleText: sampleText, confirmLabel: '确认重新分章',
      );
      if (rule == null) return null;

      final updatedBook = await importService.resplitExistingTxtBook(
        book.id, customPattern: rule.customPattern, autoSliceChars: rule.autoSliceChars, forceAutoSlice: rule.forceAutoSlice,
      );
      final chapters = await db.getChaptersByBook(updatedBook.id);
      if (context.mounted) AppFeedback.showToast(context, '已完成重新分章（共 ${updatedBook.totalChapters} 章）');
      return (book: updatedBook, chapters: chapters);
    } catch (e) {
      final msg = e is FormatException ? e.message : '重新分章失败，请重试';
      if (context.mounted) AppFeedback.showToast(context, msg, isError: true);
      return null;
    }
  }

  /// 重新选取本地 EPUB 源文件以补全插图资产并保留书架分组、进度、书签与批注
  static Future<({Book book, List<Chapter> chapters})?> reparseLocalEpubBook(
    BuildContext context, {
    required Book book,
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required LocalImportService importService,
  }) async {
    final picked = await HostBridge.instance.pickLocalBookFile();
    if (picked == null) return null;

    final file = File(picked.path);
    try {
      if (!await file.exists()) throw FileSystemException('本地书籍文件不存在', picked.path);
      if (await file.length() > LocalImportService.maxImportFileBytes) {
        throw const FormatException('所选书籍文件超过 120MB 上限，暂不支持导入');
      }
      final bytes = await file.readAsBytes();
      final isZip = bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x03 && bytes[3] == 0x04;
      if (!isZip) throw const FormatException('请选择有效的 .epub 电子书文件');

      final updatedBook = await importService.reparseBookFromBytes(bookId: book.id, fileName: picked.name, bytes: bytes);
      await BookCoverCustomHelper._evictCoverImageCache(fileStore, updatedBook.coverUrl);
      final chapters = await db.getChaptersByBook(updatedBook.id);
      if (context.mounted) AppFeedback.showToast(context, '已重新解析 EPUB 与插图（共 ${updatedBook.totalChapters} 章）');
      return (book: updatedBook, chapters: chapters);
    } catch (e) {
      final msg = e is FormatException ? e.message : (e is FileSystemException ? e.message : '重新解析 EPUB 失败，请重试');
      if (context.mounted) AppFeedback.showToast(context, msg, isError: true);
      return null;
    } finally {
      await BookCoverCustomHelper.cleanupTempCopyIfUnder(file, 'picked_books');
    }
  }
}
