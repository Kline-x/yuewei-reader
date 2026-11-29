import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../book_detail/presentation/book_detail_custom_actions.dart';
import '../../reader/presentation/reader_download_sheet.dart';

/// 全书架统一的底部操作抽屉（使用根导航弹出，绝不被底栏遮挡）
Future<void> showShelfBookActionSheet(
  BuildContext context, {
  required Book book,
  required Future<void> Function() onTogglePin,
  required Future<void> Function() onClearBookCache,
  required VoidCallback onRemoveBook,
  AppDatabase? db,
  ChapterFileStore? fileStore,
  VoidCallback? onCoverChanged,
}) {
  AppDatabase? resolveDb() {
    if (db != null) return db;
    try {
      return ProviderScope.containerOf(context, listen: false).read(appDatabaseProvider);
    } catch (_) {
      return null;
    }
  }

  ChapterFileStore? resolveFileStore() {
    if (fileStore != null) return fileStore;
    try {
      return ProviderScope.containerOf(context, listen: false).read(chapterFileStoreProvider);
    } catch (_) {
      return null;
    }
  }

  final resolvedDb = resolveDb();
  final resolvedStore = resolveFileStore();

  return SoftBottomSheet.show(
    context,
    title: book.title,
    subtitle: book.author.isEmpty
        ? '共 ${book.totalChapters} 章'
        : '${book.author} · 共 ${book.totalChapters} 章',
    headerIcon: Icons.menu_book_rounded,
    maxHeightFactor: 0.7,
    builder: (sheetCtx) {
      final tokens = SoftTokens.of(sheetCtx);
      final isLocal = book.sourceId == kLocalBookSourceId;
      final hasLocalCover = ChapterFileStore.isLocalCoverUrl(book.coverUrl);
      final canEditCover = resolvedDb != null && resolvedStore != null;
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(
          SoftSpacing.xl,
          SoftSpacing.sm,
          SoftSpacing.xl,
          SoftSpacing.xl,
        ),
        children: [
          SoftSheetActionTile(
            icon: Icons.info_outline_rounded,
            label: '书籍详情与目录',
            onTap: () {
              AppFeedback.dismissSnackBar(context);
              Navigator.of(sheetCtx).pop();
              context.push('/book?id=${book.id}');
            },
          ),
          if (canEditCover)
            SoftSheetActionTile(
              icon: Icons.add_photo_alternate_outlined,
              label: '更换封面',
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                final updated = await BookCoverCustomHelper.pickAndApplyCustomCover(
                  context,
                  book: book,
                  db: resolvedDb,
                  fileStore: resolvedStore,
                );
                if (updated != null) onCoverChanged?.call();
              },
            ),
          if (canEditCover && hasLocalCover)
            SoftSheetActionTile(
              icon: Icons.restore_outlined,
              label: '还原默认封面',
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                final updated = await BookCoverCustomHelper.restoreDefaultCover(
                  context,
                  book: book,
                  db: resolvedDb,
                  fileStore: resolvedStore,
                );
                if (updated != null) onCoverChanged?.call();
              },
            ),
          if (!isLocal)
            SoftSheetActionTile(
              icon: Icons.download_for_offline_outlined,
              label: '离线缓存章节',
              onTap: () {
                Navigator.of(sheetCtx).pop();
                ReaderDownloadSheet.show(
                  context,
                  bookId: book.id,
                  bookTitle: book.title,
                  totalChapters: book.totalChapters,
                  currentChapterIndex: book.currentChapterIndex,
                );
              },
            ),
          SoftSheetActionTile(
            icon: book.isPinned
                ? Icons.push_pin_rounded
                : Icons.push_pin_outlined,
            label: book.isPinned ? '取消置顶' : '置顶此书',
            onTap: () async {
              Navigator.of(sheetCtx).pop();
              await onTogglePin();
            },
          ),
          if (!isLocal)
            SoftSheetActionTile(
              icon: Icons.cleaning_services_outlined,
              label: '清空本书缓存文件',
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                await onClearBookCache();
              },
            ),
          SoftSheetActionTile(
            icon: Icons.delete_outline_rounded,
            label: '移出书架',
            color: tokens.danger,
            onTap: () {
              Navigator.of(sheetCtx).pop();
              onRemoveBook();
            },
          ),
        ],
      );
    },
  );
}
