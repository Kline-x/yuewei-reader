import 'dart:math' as math;
import 'package:drift/drift.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/bookmark_dao.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../reader/domain/chapter_offset_mapper.dart';
import '../engine/charset_and_txt_parser.dart';
import 'resplit_text_corpus.dart';

export 'resplit_text_corpus.dart' show OldChapterSnapshot;

/// 本地书籍重分章与重导后的全文偏移重映射器（阅读进度、书签、批注坐标同步重算）
class LocalResplitRemapper {
  const LocalResplitRemapper._();

  /// 在清理旧磁盘缓存之前，读取指定书籍已落盘的旧章节文本快照
  static Future<List<OldChapterSnapshot>> captureOldSnapshots({
    required AppDatabase db,
    required ChapterFileStore fileStore,
    required String bookId,
  }) async {
    final oldChapters = await db.getChaptersByBook(bookId);
    if (oldChapters.isEmpty) return const [];
    final contents = await Future.wait(
      oldChapters.map((ch) => fileStore.readChapter(bookId, ch.chapterIndex)),
    );
    return List<OldChapterSnapshot>.generate(
      oldChapters.length,
      (i) => OldChapterSnapshot(
        index: oldChapters[i].chapterIndex,
        title: oldChapters[i].title,
        content: contents[i] ?? '',
      ),
      growable: false,
    );
  }

  /// 在数据库同一事务内，依据旧/新章节正文分段结构重算阅读进度、书签与未删除批注坐标
  static Future<void> remapInTransaction({
    required AppDatabase db,
    required Book existing,
    required List<OldChapterSnapshot> oldSnapshots,
    required List<LocalParsedChapter> newChapters,
    int? updatedAtMs,
  }) async {
    if (newChapters.isEmpty) return;
    final corpus = ResplitTextCorpus(oldSnapshots: oldSnapshots, newChapters: newChapters);
    final nowMs = updatedAtMs ?? DateTime.now().millisecondsSinceEpoch;

    if (existing.hasEverRead) {
      final mapped = _remapProgress(existing, corpus);
      if (mapped.index != existing.currentChapterIndex ||
          mapped.title != existing.currentChapterTitle ||
          mapped.offset != existing.currentCharOffset) {
        await (db.update(db.books)..where((t) => t.id.equals(existing.id))).write(
          BooksCompanion(
            currentChapterIndex: Value(mapped.index),
            currentChapterTitle: Value(mapped.title),
            currentCharOffset: Value(mapped.offset),
          ),
        );
      }
    }

    await _remapBookmarks(db, existing.id, corpus);
    await _remapAnnotations(db, existing.id, corpus, nowMs);
  }

  static ({int index, String title, int offset}) _remapProgress(
    Book existing,
    ResplitTextCorpus corpus,
  ) {
    if (!corpus.hasOldContent) {
      final fallback = resolveRemappedChapter(
        corpus.chapterPairs,
        existing.currentChapterTitle,
        existing.currentChapterIndex,
      );
      final clampedIndex = fallback.index.clamp(0, corpus.newEntries.length - 1);
      final keptOffset = clampedIndex == existing.currentChapterIndex
          ? existing.currentCharOffset.clamp(0, corpus.newEntries[clampedIndex].content.length)
          : 0;
      return (index: clampedIndex, title: fallback.title, offset: keptOffset);
    }

    final oldLoc = corpus.locateOldOffset(existing.currentChapterIndex, existing.currentCharOffset);
    final targetNewPos = corpus.projectToNewGlobalPos(oldLoc.globalPos);
    final snap = oldLoc.snapshot;
    if (snap != null && snap.content.isNotEmpty) {
      final anchorHit = corpus.locateByOldAnchor(
        oldContent: snap.content,
        oldOffset: oldLoc.clampedOffset,
        targetNewPos: targetNewPos,
      );
      if (anchorHit != null) return anchorHit;
    }

    final projected = corpus.resolveNewPosition(targetNewPos);
    return (index: projected.chapter.index, title: projected.chapter.title, offset: projected.offset);
  }

  static Future<void> _remapBookmarks(
    AppDatabase db,
    String bookId,
    ResplitTextCorpus corpus,
  ) async {
    for (final bm in await db.getBookmarksByBook(bookId)) {
      final next = _computeBookmarkLocation(bm, corpus);
      if (next.index != bm.chapterIndex || next.title != bm.chapterTitle || next.offset != bm.charOffset) {
        await (db.update(db.bookmarks)..where((t) => t.id.equals(bm.id))).write(
          BookmarksCompanion(
            chapterIndex: Value(next.index),
            chapterTitle: Value(next.title),
            charOffset: Value(next.offset),
          ),
        );
      }
    }
  }

  static ({int index, String title, int offset}) _computeBookmarkLocation(
    Bookmark bm,
    ResplitTextCorpus corpus,
  ) {
    final oldLoc = corpus.locateOldOffset(bm.chapterIndex, bm.charOffset);
    final targetNewPos = corpus.projectToNewGlobalPos(oldLoc.globalPos);
    final cleanExcerpt = bm.excerpt.trim();
    if (cleanExcerpt.isNotEmpty) {
      final hit = corpus.findBestMatch(cleanExcerpt, targetNewPos);
      if (hit != null) {
        final offset = ResplitTextCorpus.adjustOffsetForIndent(
          oldContent: oldLoc.snapshot?.content,
          oldOffset: oldLoc.clampedOffset,
          newContent: hit.entry.content,
          matchedOffset: hit.start,
        );
        return (index: hit.entry.chapter.index, title: hit.entry.chapter.title, offset: offset);
      }
    }

    final snap = oldLoc.snapshot;
    if (snap != null && snap.content.isNotEmpty) {
      final anchorHit = corpus.locateByOldAnchor(
        oldContent: snap.content,
        oldOffset: oldLoc.clampedOffset,
        targetNewPos: targetNewPos,
      );
      if (anchorHit != null) return anchorHit;
    }

    if (corpus.hasOldContent) {
      final projected = corpus.resolveNewPosition(targetNewPos);
      return (index: projected.chapter.index, title: projected.chapter.title, offset: projected.offset);
    }

    final mapped = resolveRemappedChapter(corpus.chapterPairs, bm.chapterTitle, bm.chapterIndex);
    final shouldUpdateTitle = bm.chapterTitle.trim().isEmpty ||
        (mapped.matched &&
            normalizeChapterTitleSpaces(bm.chapterTitle) == normalizeChapterTitleSpaces(mapped.title) &&
            bm.chapterTitle != mapped.title);
    return (
      index: mapped.index,
      title: shouldUpdateTitle ? mapped.title : bm.chapterTitle,
      offset: bm.charOffset,
    );
  }

  static Future<void> _remapAnnotations(
    AppDatabase db,
    String bookId,
    ResplitTextCorpus corpus,
    int nowMs,
  ) async {
    for (final ann in await db.getBookAnnotations(bookId)) {
      final next = _computeAnnotationLocation(ann, corpus);
      if (next.index != ann.chapterIndex ||
          next.title != ann.chapterTitle ||
          next.startOffset != ann.startOffset ||
          next.endOffset != ann.endOffset) {
        await (db.update(db.annotations)..where((t) => t.id.equals(ann.id))).write(
          AnnotationsCompanion(
            chapterIndex: Value(next.index),
            chapterTitle: Value(next.title),
            startOffset: Value(next.startOffset),
            endOffset: Value(next.endOffset),
            updatedAt: Value(nowMs),
          ),
        );
      }
    }
  }

  static ({int index, String title, int startOffset, int endOffset}) _computeAnnotationLocation(
    Annotation ann,
    ResplitTextCorpus corpus,
  ) {
    final oldLoc = corpus.locateOldOffset(ann.chapterIndex, ann.startOffset);
    final targetNewPos = corpus.projectToNewGlobalPos(oldLoc.globalPos);
    final rawLen = math.max(1, ann.endOffset - ann.startOffset);
    final quote = ann.quote.trim();

    if (quote.isNotEmpty) {
      final hit = corpus.findBestMatch(quote, targetNewPos);
      if (hit != null) {
        return (
          index: hit.entry.chapter.index,
          title: hit.entry.chapter.title,
          startOffset: hit.start,
          endOffset: hit.end,
        );
      }
      // 跨分章边界极少数场景：回退用引用前半段非空白序列定位锚点并安全夹紧长度
      final stripped = ResplitTextCorpus.stripIgnorableSpaces(quote);
      if (stripped.length >= 8) {
        final halfLen = (stripped.length ~/ 2).clamp(4, ResplitTextCorpus.anchorWindowChars);
        final prefixHit = corpus.findBestMatch(stripped.substring(0, halfLen), targetNewPos, exactFirst: false);
        if (prefixHit != null) {
          final content = prefixHit.entry.content;
          final safeEnd = ChapterOffsetMapper.alignUtf16Boundary(
            content,
            (prefixHit.start + rawLen).clamp(prefixHit.start + 1, content.length),
            moveForward: true,
          );
          return (
            index: prefixHit.entry.chapter.index,
            title: prefixHit.entry.chapter.title,
            startOffset: prefixHit.start,
            endOffset: safeEnd,
          );
        }
      }
    }

    if (corpus.hasOldContent) {
      final projected = corpus.resolveNewPosition(targetNewPos);
      final content = projected.chapter.serializedContent;
      final safeStart = ChapterOffsetMapper.alignUtf16Boundary(
        content,
        projected.offset.clamp(0, math.max(0, content.length - 1)),
      );
      final safeEnd = ChapterOffsetMapper.alignUtf16Boundary(
        content,
        (safeStart + rawLen).clamp(safeStart, content.length),
        moveForward: true,
      );
      return (
        index: projected.chapter.index,
        title: projected.chapter.title,
        startOffset: safeStart,
        endOffset: safeEnd,
      );
    }

    final mapped = resolveRemappedChapter(corpus.chapterPairs, ann.chapterTitle, ann.chapterIndex);
    final nextTitle = mapped.matched
        ? mapped.title
        : (ann.chapterTitle.trim().isEmpty ? mapped.title : ann.chapterTitle);
    return (index: mapped.index, title: nextTitle, startOffset: ann.startOffset, endOffset: ann.endOffset);
  }
}
