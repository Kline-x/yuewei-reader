import 'package:drift/drift.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/bookmark_dao.dart';
import '../../../core/storage/book_storage_lock.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../download/download_manager.dart';
import '../../sources/domain/book_match_models.dart';
import '../../sources/engine/source_crawler_service.dart';

/// 书籍换源事务执行器（替换目录、更新书源并同步重映射书签与未删除批注）
class ShelfSourceSwitcher {
  const ShelfSourceSwitcher._();

  /// 无感换源：停掉在途下载 → 清空旧源缓存 → 单事务替换目录、更新书源并重映射书签与批注
  static Future<int> switchBookSource({
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required DownloadManager downloadManager,
    required String bookId,
    required String newSourceId,
    required String newBookUrl,
    required String newTocUrl,
    required List<ParsedChapterEntry> newChapters,
    String? preferredChapterTitle,
    int? fallbackChapterIndex,
    String? newIntro,
    String? newCategory,
    String? newStatusText,
    String? newLatestChapterTitle,
    String? newLastUpdateTime,
  }) async {
    downloadManager.cancelDownload(bookId);

    return BookStorageLock.run(bookId, () async {
      await fileStore.clearBookCache(bookId);

      final chapterPairs = newChapters
          .map((c) => (index: c.index, title: c.title))
          .toList(growable: false);

      var targetIdx = fallbackChapterIndex ?? 0;
      if (preferredChapterTitle != null && preferredChapterTitle.isNotEmpty) {
        targetIdx = resolveRemappedChapter(
          chapterPairs,
          preferredChapterTitle,
          targetIdx,
        ).index;
      }
      targetIdx =
          newChapters.isEmpty ? 0 : targetIdx.clamp(0, newChapters.length - 1);

      final targetTitle =
          newChapters.isNotEmpty ? newChapters[targetIdx].title : '';
      final cleanIntro = SourceCrawlerService.cleanSeoIntro(newIntro ?? '');
      final cleanCat = SourceCrawlerService.sanitizeBadge(newCategory ?? '');
      final cleanStatus =
          SourceCrawlerService.sanitizeBadge(newStatusText ?? '');
      final cleanLatest = SourceCrawlerService.sanitizeLatestChapter(
        newLatestChapterTitle ?? '',
      );
      final resolvedLatest = cleanLatest.isNotEmpty
          ? cleanLatest
          : (newChapters.isNotEmpty ? newChapters.last.title : '');
      final cleanUpdate =
          SourceCrawlerService.sanitizeUpdateTime(newLastUpdateTime ?? '');
      final chapterRows = newChapters
          .map(
            (c) => ChaptersCompanion.insert(
              bookId: bookId,
              chapterIndex: c.index,
              title: c.title,
              url: c.url,
            ),
          )
          .toList();

      await db.transaction(() async {
        await (db.delete(db.chapters)..where((t) => t.bookId.equals(bookId)))
            .go();
        if (chapterRows.isNotEmpty) {
          await db.batch((b) {
            b.insertAll(db.chapters, chapterRows, mode: InsertMode.insertOrReplace);
          });
        }
        await (db.update(db.books)..where((t) => t.id.equals(bookId))).write(
          BooksCompanion(
            sourceId: Value(newSourceId),
            bookUrl: Value(newBookUrl),
            tocUrl: Value(newTocUrl),
            totalChapters: Value(newChapters.length),
            currentChapterIndex: Value(targetIdx),
            currentChapterTitle: Value(targetTitle),
            currentCharOffset: const Value(0),
            intro: cleanIntro.isNotEmpty ? Value(cleanIntro) : const Value.absent(),
            category: cleanCat.isNotEmpty ? Value(cleanCat) : const Value.absent(),
            statusText: cleanStatus.isNotEmpty
                ? Value(cleanStatus)
                : const Value.absent(),
            latestChapterTitle: resolvedLatest.isNotEmpty
                ? Value(resolvedLatest)
                : const Value.absent(),
            lastUpdateTime: cleanUpdate.isNotEmpty
                ? Value(cleanUpdate)
                : const Value.absent(),
            updatedAt: Value(DateTime.now()),
          ),
        );
        if (newChapters.isNotEmpty) {
          final existingBookmarks = await db.getBookmarksByBook(bookId);
          for (final bm in existingBookmarks) {
            final mapped = resolveRemappedChapter(
              chapterPairs,
              bm.chapterTitle,
              bm.chapterIndex,
            );
            final shouldUpdateTitle = bm.chapterTitle.trim().isEmpty ||
                (mapped.matched &&
                    normalizeChapterTitleSpaces(bm.chapterTitle) ==
                        normalizeChapterTitleSpaces(mapped.title) &&
                    bm.chapterTitle != mapped.title);
            if (mapped.index != bm.chapterIndex || shouldUpdateTitle) {
              await (db.update(db.bookmarks)..where((t) => t.id.equals(bm.id)))
                  .write(
                BookmarksCompanion(
                  chapterIndex: Value(mapped.index),
                  chapterTitle: shouldUpdateTitle
                      ? Value(mapped.title)
                      : const Value.absent(),
                ),
              );
            }
          }
          await db.remapBookAnnotationChapters(
            bookId: bookId,
            newChapters: chapterPairs,
          );
        }
      });
      return targetIdx;
    });
  }
}
