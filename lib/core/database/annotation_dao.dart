import 'dart:math' as math;
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'app_database.dart';
import 'db_migrations.dart';

/// 跨书笔记聚合视图模型（关联书籍名称、作者与在架状态）
@immutable
class AnnotationWithBook {
  const AnnotationWithBook({
    required this.annotation,
    required this.bookTitle,
    required this.bookAuthor,
    required this.isInShelf,
  });

  final Annotation annotation;
  final String bookTitle;
  final String bookAuthor;
  final bool isInShelf;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AnnotationWithBook &&
          runtimeType == other.runtimeType &&
          annotation == other.annotation &&
          bookTitle == other.bookTitle &&
          bookAuthor == other.bookAuthor &&
          isInShelf == other.isInShelf;

  @override
  int get hashCode =>
      Object.hash(annotation, bookTitle, bookAuthor, isInShelf);
}

/// 章节标题规范化（trim 并折叠连续空白为单个空格）
String normalizeChapterTitleSpaces(String raw) =>
    raw.trim().replaceAll(RegExp(r'\s+'), ' ');

/// 章节标题紧凑规范化（移除空白及常见标点分隔符）
String normalizeChapterTitleCompact(String raw) =>
    raw.replaceAll(RegExp(r'[\s：:【】\[\]]'), '');

/// 根据新目录匹配章节（优先规范化空白精确匹配，再降级紧凑/包含匹配，未命中则安全 clamp）
({int index, String title, bool matched}) resolveRemappedChapter(
  List<({int index, String title})> chapters,
  String targetTitle,
  int fallbackIndex,
) {
  if (chapters.isEmpty) {
    return (index: 0, title: targetTitle, matched: false);
  }
  final cleanSpaces = normalizeChapterTitleSpaces(targetTitle);
  if (cleanSpaces.isNotEmpty) {
    for (final ch in chapters) {
      if (normalizeChapterTitleSpaces(ch.title) == cleanSpaces) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
  }
  final cleanCompact = normalizeChapterTitleCompact(targetTitle);
  if (cleanCompact.isNotEmpty) {
    for (final ch in chapters) {
      if (normalizeChapterTitleCompact(ch.title) == cleanCompact) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
    for (final ch in chapters) {
      final cand = normalizeChapterTitleCompact(ch.title);
      if (cand.isNotEmpty &&
          (cand.contains(cleanCompact) || cleanCompact.contains(cand))) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
  }
  final clampedPos = fallbackIndex.clamp(0, chapters.length - 1);
  final fallback = chapters[clampedPos];
  return (index: fallback.index, title: fallback.title, matched: false);
}

/// 划线批注表 DAO 扩展（基于 AppDatabase 提供响应式查询、软删与换源重映射）
extension AnnotationDaoExt on AppDatabase {
  /// 实时监听单本书全部未删除批注（按章号、段内起点与创建时间排序）
  Stream<List<Annotation>> watchBookAnnotations(String bookId) {
    return (select(annotations)
          ..where((t) => t.bookId.equals(bookId) & t.isDeleted.equals(false))
          ..orderBy([
            (t) => OrderingTerm.asc(t.chapterIndex),
            (t) => OrderingTerm.asc(t.startOffset),
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .watch();
  }

  /// 获取单本书全部未删除批注
  Future<List<Annotation>> getBookAnnotations(String bookId) {
    return (select(annotations)
          ..where((t) => t.bookId.equals(bookId) & t.isDeleted.equals(false))
          ..orderBy([
            (t) => OrderingTerm.asc(t.chapterIndex),
            (t) => OrderingTerm.asc(t.startOffset),
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .get();
  }

  /// 实时监听单章全部未删除批注（供阅读器正文渲染划线与点击弹窗）
  Stream<List<Annotation>> watchChapterAnnotations(
    String bookId,
    int chapterIndex,
  ) {
    return (select(annotations)
          ..where(
            (t) =>
                t.bookId.equals(bookId) &
                t.chapterIndex.equals(chapterIndex) &
                t.isDeleted.equals(false),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.startOffset),
            (t) => OrderingTerm.asc(t.endOffset),
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .watch();
  }

  /// 插入或更新一条划线批注（未传 id 时自动生成 UUID v4）
  Future<Annotation> upsertAnnotation({
    String? id,
    required String bookId,
    required int chapterIndex,
    String chapterTitle = '',
    required int startOffset,
    required int endOffset,
    required String quote,
    String note = '',
    String colorKey = 'amber',
    String styleKey = 'highlight',
    int? createdAt,
    int? updatedAt,
    bool isDeleted = false,
  }) async {
    final resolvedId =
        (id == null || id.trim().isEmpty) ? generateDbUuidV4() : id.trim();
    final existing = await (select(annotations)
          ..where((t) => t.id.equals(resolvedId)))
        .getSingleOrNull();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final safeStart = math.max(0, math.min(startOffset, endOffset));
    final safeEnd = math.max(0, math.max(startOffset, endOffset));
    final safeCreated = createdAt ?? existing?.createdAt ?? nowMs;
    final safeUpdated = updatedAt ?? nowMs;
    final cleanColor = colorKey.trim().isEmpty ? 'amber' : colorKey.trim();
    final cleanStyle = styleKey.trim().isEmpty ? 'highlight' : styleKey.trim();

    await into(annotations).insertOnConflictUpdate(
      AnnotationsCompanion.insert(
        id: resolvedId,
        bookId: bookId,
        chapterIndex: chapterIndex,
        chapterTitle: Value(chapterTitle),
        startOffset: safeStart,
        endOffset: safeEnd,
        quote: quote,
        note: Value(note),
        colorKey: Value(cleanColor),
        styleKey: Value(cleanStyle),
        createdAt: safeCreated,
        updatedAt: safeUpdated,
        isDeleted: Value(isDeleted),
      ),
    );
    return (await (select(annotations)..where((t) => t.id.equals(resolvedId)))
        .getSingle());
  }

  /// 软删除批注（标记墓碑并刷新 updatedAt 以支持云端 LWW 传播）
  Future<int> softDeleteAnnotation(String id, {int? updatedAt}) {
    final nowMs = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    return (update(annotations)..where((t) => t.id.equals(id))).write(
      AnnotationsCompanion(
        isDeleted: const Value(true),
        updatedAt: Value(nowMs),
      ),
    );
  }

  /// 换源或目录变更后按章节标题重映射未删除批注的章号与章名（未命中安全 clamp）
  Future<int> remapBookAnnotationChapters({
    required String bookId,
    required List<({int index, String title})> newChapters,
    int? updatedAt,
  }) async {
    if (newChapters.isEmpty) return 0;
    final items = await getBookAnnotations(bookId);
    if (items.isEmpty) return 0;
    final nowMs = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    var changed = 0;

    for (final ann in items) {
      final mapped = resolveRemappedChapter(
        newChapters,
        ann.chapterTitle,
        ann.chapterIndex,
      );
      final nextIndex = mapped.index;
      final nextTitle = mapped.matched
          ? mapped.title
          : (ann.chapterTitle.trim().isEmpty ? mapped.title : ann.chapterTitle);
      if (nextIndex != ann.chapterIndex || nextTitle != ann.chapterTitle) {
        await (update(annotations)..where((t) => t.id.equals(ann.id))).write(
          AnnotationsCompanion(
            chapterIndex: Value(nextIndex),
            chapterTitle: Value(nextTitle),
            updatedAt: Value(nowMs),
          ),
        );
        changed++;
      }
    }
    return changed;
  }

  /// 获取全量批注记录（含软删除墓碑，供快照导出与双向 LWW 同步）
  Future<List<Annotation>> getAllAnnotationsForSync() {
    return (select(annotations)
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  JoinedSelectStatement<HasResultSet, dynamic> _buildAllAnnotationsWithBookQuery() {
    return select(annotations).join([
      leftOuterJoin(books, books.id.equalsExp(annotations.bookId)),
    ])
      ..where(annotations.isDeleted.equals(false))
      ..orderBy([
        OrderingTerm.desc(annotations.updatedAt),
        OrderingTerm.asc(annotations.chapterIndex),
        OrderingTerm.asc(annotations.startOffset),
        OrderingTerm.asc(annotations.createdAt),
      ]);
  }

  AnnotationWithBook _mapAnnotationWithBookRow(TypedResult row) {
    final ann = row.readTable(annotations);
    final book = row.readTableOrNull(books);
    final rawTitle = book?.title.trim() ?? '';
    return AnnotationWithBook(
      annotation: ann,
      bookTitle:
          book == null ? '离架藏书' : (rawTitle.isEmpty ? '离架藏书' : book.title),
      bookAuthor: book?.author ?? '',
      isInShelf: book?.isInShelf ?? false,
    );
  }

  /// 实时监听全书架跨书未删除笔记（左连接书籍信息，按最近更新降序、章节与偏移升序）
  Stream<List<AnnotationWithBook>> watchAllAnnotationsWithBook() {
    return _buildAllAnnotationsWithBookQuery().watch().map(
          (rows) => rows.map(_mapAnnotationWithBookRow).toList(growable: false),
        );
  }

  /// 获取全书架跨书未删除笔记（左连接书籍信息，物理缺失书籍回落为「离架藏书」）
  Future<List<AnnotationWithBook>> getAllAnnotationsWithBook() async {
    final rows = await _buildAllAnnotationsWithBookQuery().get();
    return rows.map(_mapAnnotationWithBookRow).toList(growable: false);
  }
}
