import 'package:drift/drift.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/bookmark_dao.dart';
import '../../../core/storage/book_storage_lock.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../download/download_manager.dart';
import 'chapter_gap_supplement_planner.dart';

/// 缺章补全方案事务落库执行器（按书串行锁 → 快照全量核验 → 停下载/TTS → 迁移最新缓存 → 单事务重映射）
class ChapterGapSupplementApplier {
  const ChapterGapSupplementApplier._();

  static bool _matchesCatalogSnapshot(
    List<Chapter> latest,
    List<Chapter> expected,
  ) {
    if (latest.length != expected.length) return false;
    for (var i = 0; i < latest.length; i++) {
      if (latest[i].chapterIndex != expected[i].chapterIndex ||
          latest[i].url != expected[i].url) {
        return false;
      }
    }
    return true;
  }

  /// 将补全方案在单书串行锁内原子落地至磁盘缓存与 SQLite 数据库
  static Future<SupplementRunResult> apply({
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required DownloadManager downloadManager,
    required Book book,
    required List<Chapter> currentChapters,
    required SupplementPlan plan,
    Future<void> Function()? onBeforeCommit,
  }) async {
    if (!plan.hasChanges) {
      return SupplementRunResult(
        filledCount: 0,
        remainingMissingCount: plan.remainingMissingCount,
        usedSourceNames: const [],
        updatedBook: book,
        updatedChapters: currentChapters,
        newCurrentChapterIndex: book.currentChapterIndex,
        firstFilledIndex: null,
      );
    }

    return BookStorageLock.run(book.id, () async {
      // 并发保护：动任何磁盘或数据库前，先校验书籍与目录结构快照是否完全未漂移
      final latestBook = await db.getBookById(book.id);
      final latestChapters = latestBook == null
          ? const <Chapter>[]
          : await db.getChaptersByBook(book.id);
      if (latestBook == null ||
          latestBook.sourceId != book.sourceId ||
          latestBook.bookUrl != book.bookUrl ||
          !_matchesCatalogSnapshot(latestChapters, currentChapters)) {
        return SupplementRunResult(
          filledCount: 0,
          remainingMissingCount: plan.remainingMissingCount,
          usedSourceNames: const [],
          updatedBook: latestBook,
          updatedChapters: latestChapters,
          newCurrentChapterIndex: latestBook?.currentChapterIndex ?? 0,
          firstFilledIndex: null,
          abortedByConflict: true,
        );
      }

      downloadManager.cancelDownload(book.id);
      await onBeforeCommit?.call();

      // 用最新 DB 实时缓存标记（而非探活前过期快照）构建迁移映射，绝不误删探活窗口内刚缓存的章节
      final latestByOldIdx = {
        for (final ch in latestChapters) ch.chapterIndex: ch,
      };
      final cachedOldToNew = <int, int>{};
      for (final entry in plan.mergedEntries) {
        final oldIdx = entry.oldChapterIndex;
        if (oldIdx == null) continue;
        final live = latestByOldIdx[oldIdx];
        if (live != null && live.isCached) {
          cachedOldToNew[oldIdx] = entry.newIndex;
        }
      }

      Set<int>? migratedReady;
      if (cachedOldToNew.isNotEmpty) {
        migratedReady = await fileStore.migrateChapterFiles(
          book.id,
          cachedOldToNew,
          pruneUnlisted: true,
        );
      } else {
        await fileStore.clearBookCache(book.id);
      }

      final chapterRows = plan.mergedEntries.map((e) {
        final live =
            e.oldChapterIndex != null ? latestByOldIdx[e.oldChapterIndex!] : null;
        final keepCached = live != null &&
            live.isCached &&
            (migratedReady?.contains(e.newIndex) ?? false);
        return ChaptersCompanion.insert(
          bookId: book.id,
          chapterIndex: e.newIndex,
          title: e.title,
          url: e.url,
          isCached: Value(keepCached),
          cachedBytes: Value(keepCached ? live.cachedBytes : 0),
          supplementSourceId: Value(e.supplementSourceId),
        );
      }).toList(growable: false);

      final chapterPairs = plan.mergedEntries
          .map((e) => (index: e.newIndex, title: e.title))
          .toList(growable: false);

      int resolveNewIndex(int oldIndex, String title) {
        final exact = plan.oldToNewIndex[oldIndex];
        if (exact != null) return exact;
        return resolveRemappedChapter(chapterPairs, title, oldIndex).index;
      }

      final now = DateTime.now();
      final nowMs = now.millisecondsSinceEpoch;
      var newCurIdx = latestBook.currentChapterIndex;

      await db.transaction(() async {
        // 事务内读取最新进度，防止磁盘迁移间隙用户翻页被旧值回退
        final checkBook = await db.getBookById(book.id) ?? latestBook;
        newCurIdx = resolveNewIndex(
          checkBook.currentChapterIndex,
          checkBook.currentChapterTitle,
        ).clamp(0, chapterRows.length - 1);
        final newCurTitle = plan.mergedEntries[newCurIdx].title;

        await (db.delete(db.chapters)..where((t) => t.bookId.equals(book.id)))
            .go();
        await db.batch((b) {
          b.insertAll(db.chapters, chapterRows, mode: InsertMode.insertOrReplace);
        });

        await (db.update(db.books)..where((t) => t.id.equals(book.id))).write(
          BooksCompanion(
            totalChapters: Value(chapterRows.length),
            currentChapterIndex: Value(newCurIdx),
            currentChapterTitle: Value(newCurTitle),
            updatedAt: Value(now),
          ),
        );

        final bookmarks = await db.getBookmarksByBook(book.id);
        for (final bm in bookmarks) {
          final nextIdx = resolveNewIndex(bm.chapterIndex, bm.chapterTitle);
          if (nextIdx != bm.chapterIndex) {
            await (db.update(db.bookmarks)..where((t) => t.id.equals(bm.id)))
                .write(BookmarksCompanion(chapterIndex: Value(nextIdx)));
          }
        }

        final anns = await db.getBookAnnotations(book.id);
        for (final ann in anns) {
          final nextIdx = resolveNewIndex(ann.chapterIndex, ann.chapterTitle);
          if (nextIdx != ann.chapterIndex) {
            await (db.update(db.annotations)..where((t) => t.id.equals(ann.id)))
                .write(
              AnnotationsCompanion(
                chapterIndex: Value(nextIdx),
                updatedAt: Value(nowMs),
              ),
            );
          }
        }
      });

      final updatedBook = await db.getBookById(book.id);
      final updatedChapters = updatedBook == null
          ? const <Chapter>[]
          : await db.getChaptersByBook(book.id);
      return SupplementRunResult(
        filledCount: plan.filledCount,
        remainingMissingCount: plan.remainingMissingCount,
        usedSourceNames: plan.usedSourceNames,
        updatedBook: updatedBook,
        updatedChapters: updatedChapters,
        newCurrentChapterIndex: newCurIdx,
        firstFilledIndex: plan.firstFilledIndex,
      );
    });
  }
}
