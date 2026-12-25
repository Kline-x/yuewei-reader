import 'package:drift/drift.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/bookmark_dao.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../reader/domain/chapter_gap_detector.dart';
import '../../reader/domain/chapter_gap_supplement_planner.dart';
import '../../sources/domain/book_match_models.dart';

class _MergedRefreshRow {
  const _MergedRefreshRow({
    required this.index,
    required this.title,
    required this.url,
    this.supplementSourceId,
  });

  final int index;
  final String title;
  final String url;
  final String? supplementSourceId;
}

/// 同源刷新/追更合并结果（携带完整旧->新下标映射，用于同步重映射在读进度、书签与批注）
class MergedRefreshResult {
  const MergedRefreshResult({
    required this.rows,
    required this.oldToNewIndex,
    required this.hasIndexShift,
  });

  final List<ChaptersCompanion> rows;
  final Map<int, int> oldToNewIndex;
  final bool hasIndexShift;
}

/// 目录刷新与追更时的离线缓存继承、已补全章节保活、物理文件下标对齐与进度重映射器
class ChapterCacheMigrator {
  const ChapterCacheMigrator._();

  /// 兼容旧入口：仅返回合并后的 ChaptersCompanion 列表
  static Future<List<ChaptersCompanion>> prepareMergedChapterRows({
    required String bookId,
    required List<Chapter> oldChapters,
    required List<ParsedChapterEntry> newChapters,
    required ChapterFileStore fileStore,
  }) async {
    final res = await prepareMergedRefresh(
      bookId: bookId,
      oldChapters: oldChapters,
      newChapters: newChapters,
      fileStore: fileStore,
    );
    return res.rows;
  }

  /// 同源刷新目录或追更时：
  /// 1. 若旧目录存在跨源补全章节且新主源仍缺失对应章号，自动按空洞归位保留（主源已补齐则平滑替换）；
  /// 2. 构建全量旧章 -> 新章映射（优先按 url 匹配，次选规范化标题精确匹配），供在读进度/书签/批注重映射；
  /// 3. 按 url 迁移磁盘缓存并清理不再保留的孤立文件，杜绝正文串章。
  static Future<MergedRefreshResult> prepareMergedRefresh({
    required String bookId,
    required List<Chapter> oldChapters,
    required List<ParsedChapterEntry> newChapters,
    required ChapterFileStore fileStore,
  }) async {
    final merged = _mergeRetainedSupplements(oldChapters, newChapters);

    // 1. 构建全量 oldChapterIndex -> newChapterIndex 映射（供进度/书签/批注重映射）
    final oldByUrl = <String, Chapter>{};
    final oldByTitle = <String, List<Chapter>>{};
    for (final c in oldChapters) {
      if (c.url.isNotEmpty) oldByUrl.putIfAbsent(c.url, () => c);
      final canon = normalizeChapterTitleCanonical(c.title);
      if (canon.isNotEmpty) {
        oldByTitle.putIfAbsent(canon, () => <Chapter>[]).add(c);
      }
    }

    final allOldToNew = <int, int>{};
    final usedOldForMap = <int>{};
    final matchedNewForMap = <int>{};
    // 仅当存在既有旧目录时才检测长度/下标偏移；云端恢复首次补拉（oldChapters 为空）不得触发重映射覆写原进度
    var hasAnyShift = oldChapters.isNotEmpty && oldChapters.length != merged.length;

    // Pass 1：全量精确 URL 优先匹配（杜绝前部新插同名章抢占原 URL 的下标映射）
    for (final c in merged) {
      if (c.url.isEmpty) continue;
      final byUrl = oldByUrl[c.url];
      if (byUrl != null && usedOldForMap.add(byUrl.chapterIndex)) {
        allOldToNew[byUrl.chapterIndex] = c.index;
        matchedNewForMap.add(c.index);
        if (byUrl.chapterIndex != c.index) hasAnyShift = true;
      }
    }

    // Pass 2：仅为未通过 URL 配对的新章按规范化标题兜底配对
    for (final c in merged) {
      if (matchedNewForMap.contains(c.index)) continue;
      final canon = normalizeChapterTitleCanonical(c.title);
      final list = canon.isNotEmpty ? oldByTitle[canon] : null;
      if (list == null) continue;
      for (final cand in list) {
        if (usedOldForMap.add(cand.chapterIndex)) {
          allOldToNew[cand.chapterIndex] = c.index;
          matchedNewForMap.add(c.index);
          if (cand.chapterIndex != c.index) hasAnyShift = true;
          break;
        }
      }
    }

    // 2. 迁移已缓存章节磁盘文件
    final cachedByUrl = <String, Chapter>{};
    for (final c in oldChapters) {
      if (c.isCached && c.url.isNotEmpty) {
        cachedByUrl.putIfAbsent(c.url, () => c);
      }
    }

    if (cachedByUrl.isEmpty) {
      if (hasAnyShift) {
        await fileStore.clearBookCache(bookId);
      }
      final rows = merged
          .map(
            (c) => ChaptersCompanion.insert(
              bookId: bookId,
              chapterIndex: c.index,
              title: c.title,
              url: c.url,
              supplementSourceId: Value(c.supplementSourceId),
            ),
          )
          .toList();
      return MergedRefreshResult(
        rows: rows,
        oldToNewIndex: allOldToNew,
        hasIndexShift: hasAnyShift,
      );
    }

    final matchedByNewIdx = <int, Chapter>{};
    final cachedOldToNew = <int, int>{};
    final usedCachedOld = <int>{};
    var hasCacheShift = false;

    for (final c in merged) {
      final prev = cachedByUrl[c.url];
      if (prev != null && usedCachedOld.add(prev.chapterIndex)) {
        matchedByNewIdx[c.index] = prev;
        cachedOldToNew[prev.chapterIndex] = c.index;
        if (prev.chapterIndex != c.index) hasCacheShift = true;
      }
    }

    Set<int>? migratedNewIndices;
    if (hasCacheShift || usedCachedOld.length < cachedByUrl.length) {
      migratedNewIndices = await fileStore.migrateChapterFiles(
        bookId,
        cachedOldToNew,
        pruneUnlisted: true,
      );
    }

    final rows = merged.map((c) {
      final prev = matchedByNewIdx[c.index];
      final keepCached = prev != null &&
          (migratedNewIndices == null || migratedNewIndices.contains(c.index));
      return ChaptersCompanion.insert(
        bookId: bookId,
        chapterIndex: c.index,
        title: c.title,
        url: c.url,
        isCached: Value(keepCached),
        cachedBytes: Value(keepCached ? prev.cachedBytes : 0),
        supplementSourceId: Value(c.supplementSourceId),
      );
    }).toList();

    return MergedRefreshResult(
      rows: rows,
      oldToNewIndex: allOldToNew,
      hasIndexShift: hasAnyShift || hasCacheShift,
    );
  }

  /// 同源刷新/追更发生下标偏移或越界时，在事务内原子重映射阅读进度、书签与未删除批注
  static Future<void> remapProgressAndAnnotationsInTx({
    required AppDatabase db,
    required String bookId,
    required MergedRefreshResult refresh,
  }) async {
    if (refresh.rows.isEmpty) return;
    final book = await db.getBookById(bookId);
    if (book == null) return;
    final outOfRange =
        book.currentChapterIndex < 0 || book.currentChapterIndex >= refresh.rows.length;
    if (!refresh.hasIndexShift && !outOfRange) return;

    final pairs = refresh.rows
        .map((r) => (index: r.chapterIndex.value, title: r.title.value))
        .toList(growable: false);

    int resolveIdx(int oldIdx, String title) {
      final exact = refresh.oldToNewIndex[oldIdx];
      if (exact != null && exact >= 0 && exact < pairs.length) return exact;
      return resolveRemappedChapter(pairs, title, oldIdx)
          .index
          .clamp(0, pairs.length - 1);
    }

    final nextCurIdx = resolveIdx(book.currentChapterIndex, book.currentChapterTitle);
    final nextCurTitle = pairs[nextCurIdx].title;
    if (nextCurIdx != book.currentChapterIndex ||
        nextCurTitle != book.currentChapterTitle) {
      await (db.update(db.books)..where((t) => t.id.equals(bookId))).write(
        BooksCompanion(
          currentChapterIndex: Value(nextCurIdx),
          currentChapterTitle: Value(nextCurTitle),
        ),
      );
    }

    final bookmarks = await db.getBookmarksByBook(bookId);
    for (final bm in bookmarks) {
      final nextIdx = resolveIdx(bm.chapterIndex, bm.chapterTitle);
      if (nextIdx != bm.chapterIndex) {
        await (db.update(db.bookmarks)..where((t) => t.id.equals(bm.id))).write(
          BookmarksCompanion(chapterIndex: Value(nextIdx)),
        );
      }
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final anns = await db.getBookAnnotations(bookId);
    for (final ann in anns) {
      final nextIdx = resolveIdx(ann.chapterIndex, ann.chapterTitle);
      if (nextIdx != ann.chapterIndex) {
        await (db.update(db.annotations)..where((t) => t.id.equals(ann.id))).write(
          AnnotationsCompanion(
            chapterIndex: Value(nextIdx),
            updatedAt: Value(nowMs),
          ),
        );
      }
    }
  }

  static List<_MergedRefreshRow> _mergeRetainedSupplements(
    List<Chapter> oldChapters,
    List<ParsedChapterEntry> newChapters,
  ) {
    final oldSupplements = oldChapters
        .where(ChapterGapSupplementPlanner.isSupplementChapter)
        .toList(growable: false);
    if (oldSupplements.isEmpty || newChapters.isEmpty) {
      return [
        for (var i = 0; i < newChapters.length; i++)
          _MergedRefreshRow(
            index: i,
            title: newChapters[i].title,
            url: newChapters[i].url,
          ),
      ];
    }

    final newTitles = newChapters.map((c) => c.title).toList(growable: false);
    final report = ChapterGapDetector.detectFromTitles(newTitles);
    if (!report.hasGaps) {
      return [
        for (var i = 0; i < newChapters.length; i++)
          _MergedRefreshRow(
            index: i,
            title: newChapters[i].title,
            url: newChapters[i].url,
          ),
      ];
    }

    final newUrlSet = {
      for (final c in newChapters)
        if (c.url.trim().isNotEmpty) c.url.trim(),
    };
    final supByNum = <int, Chapter>{};
    for (final sup in oldSupplements) {
      final ex = ChapterGapDetector.extractChapterNumber(
        sup.title,
        requiredUnit: report.primaryUnit,
      );
      if (ex != null &&
          report.missingNumbers.contains(ex.number) &&
          !newUrlSet.contains(sup.url.trim())) {
        supByNum.putIfAbsent(ex.number, () => sup);
      }
    }

    final out = <_MergedRefreshRow>[];
    for (var i = 0; i < newChapters.length; i++) {
      final cur = newChapters[i];
      out.add(_MergedRefreshRow(index: out.length, title: cur.title, url: cur.url));
      final gap = report.gapAfterIndex[i];
      if (gap != null) {
        for (final n in gap.missingNumbers) {
          final retained = supByNum.remove(n);
          if (retained == null) continue;
          out.add(
            _MergedRefreshRow(
              index: out.length,
              title: retained.title,
              url: retained.url,
              supplementSourceId: retained.supplementSourceId,
            ),
          );
        }
      }
    }
    return out;
  }
}
