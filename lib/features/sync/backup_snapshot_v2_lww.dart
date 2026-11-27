import 'dart:math' as math;
import 'package:drift/drift.dart';
import '../../core/database/annotation_dao.dart';
import '../../core/database/app_database.dart';
import '../../core/database/shelf_group_dao.dart';

/// Sync v2 批注与书架分组序列化、墓碑传播与 LWW 合并辅助工具
class BackupSnapshotV2Lww {
  const BackupSnapshotV2Lww._();

  static String? normalizeGroupId(Object? raw) {
    if (raw is! String) return null;
    final clean = raw.trim();
    return clean.isEmpty ? null : clean;
  }

  static int? parseEpochMs(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) {
      final clean = raw.trim();
      if (clean.isEmpty) return null;
      return int.tryParse(clean) ?? DateTime.tryParse(clean)?.millisecondsSinceEpoch;
    }
    return null;
  }

  static Map<String, dynamic> annotationToMap(Annotation a) => {
        'id': a.id,
        'bookId': a.bookId,
        'chapterIndex': a.chapterIndex,
        'chapterTitle': a.chapterTitle,
        'startOffset': a.startOffset,
        'endOffset': a.endOffset,
        'quote': a.quote,
        'note': a.note,
        'colorKey': a.colorKey,
        'styleKey': a.styleKey,
        'createdAt': a.createdAt,
        'updatedAt': a.updatedAt,
        'isDeleted': a.isDeleted,
      };

  static Map<String, dynamic> shelfGroupToMap(ShelfGroup g) => {
        'id': g.id,
        'name': g.name,
        'sortOrder': g.sortOrder,
        'createdAt': g.createdAt,
        'updatedAt': g.updatedAt,
        'isDeleted': g.isDeleted,
      };

  /// 按 id + updatedAt（含软删除墓碑）LWW 合并书架分组
  static Future<int> mergeShelfGroupsLww(
    AppDatabase db,
    Object? rawGroups,
  ) async {
    if (rawGroups is! List) return 0;
    final existing = await db.getAllShelfGroupsForSync();
    final byId = <String, ShelfGroup>{for (final g in existing) g.id: g};
    var merged = 0;

    for (final item in rawGroups) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final id = (m['id'] as String?)?.trim() ?? '';
      if (id.isEmpty) continue;
      final isDeleted = (m['isDeleted'] as bool?) ?? false;
      final rawName = ((m['name'] as String?) ?? '').trim();
      if (!isDeleted && rawName.isEmpty) continue;

      final sortOrder = (m['sortOrder'] as num?)?.toInt() ?? 0;
      final updatedAt =
          parseEpochMs(m['updatedAt']) ?? parseEpochMs(m['createdAt']) ?? 0;
      final createdAt = parseEpochMs(m['createdAt']) ?? updatedAt;

      final local = byId[id];
      if (local == null) {
        await db.into(db.shelfGroups).insertOnConflictUpdate(
              ShelfGroupsCompanion.insert(
                id: id,
                name: rawName,
                sortOrder: Value(sortOrder),
                createdAt: createdAt,
                updatedAt: updatedAt,
                isDeleted: Value(isDeleted),
              ),
            );
        byId[id] = ShelfGroup(
          id: id,
          name: rawName,
          sortOrder: sortOrder,
          createdAt: createdAt,
          updatedAt: updatedAt,
          isDeleted: isDeleted,
        );
        merged++;
        continue;
      }

      if (updatedAt > local.updatedAt) {
        final nextName = rawName.isNotEmpty ? rawName : local.name;
        await (db.update(db.shelfGroups)..where((t) => t.id.equals(id))).write(
          ShelfGroupsCompanion(
            name: Value(nextName),
            sortOrder: Value(sortOrder),
            updatedAt: Value(updatedAt),
            isDeleted: Value(isDeleted),
          ),
        );
        byId[id] = ShelfGroup(
          id: id,
          name: nextName,
          sortOrder: sortOrder,
          createdAt: local.createdAt,
          updatedAt: updatedAt,
          isDeleted: isDeleted,
        );
        merged++;
      }
    }
    return merged;
  }

  /// 按 id + updatedAt（含软删除墓碑）LWW 合并划线批注
  static Future<int> mergeAnnotationsLww(
    AppDatabase db,
    Object? rawAnnotations,
    Set<String> skippedBookIds,
  ) async {
    if (rawAnnotations is! List) return 0;
    final existing = await db.getAllAnnotationsForSync();
    final byId = <String, Annotation>{for (final a in existing) a.id: a};
    var merged = 0;

    for (final item in rawAnnotations) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final id = (m['id'] as String?)?.trim() ?? '';
      final bookId = (m['bookId'] as String?)?.trim() ?? '';
      final chapterIndex = (m['chapterIndex'] as num?)?.toInt();
      if (id.isEmpty ||
          bookId.isEmpty ||
          skippedBookIds.contains(bookId) ||
          chapterIndex == null ||
          chapterIndex < 0) {
        continue;
      }

      final isDeleted = (m['isDeleted'] as bool?) ?? false;
      final quote = (m['quote'] as String?) ?? '';
      if (!isDeleted && quote.isEmpty) continue;

      final startOffset = math.max(0, (m['startOffset'] as num?)?.toInt() ?? 0);
      final endOffset =
          math.max(startOffset, (m['endOffset'] as num?)?.toInt() ?? startOffset);
      final chapterTitle = (m['chapterTitle'] as String?) ?? '';
      final note = (m['note'] as String?) ?? '';
      final rawColor = ((m['colorKey'] as String?) ?? '').trim();
      final colorKey = rawColor.isEmpty ? 'amber' : rawColor;
      final rawStyle = ((m['styleKey'] as String?) ?? '').trim();
      final styleKey = rawStyle.isEmpty ? 'highlight' : rawStyle;
      final updatedAt =
          parseEpochMs(m['updatedAt']) ?? parseEpochMs(m['createdAt']) ?? 0;
      final createdAt = parseEpochMs(m['createdAt']) ?? updatedAt;

      final local = byId[id];
      if (local == null) {
        await db.into(db.annotations).insertOnConflictUpdate(
              AnnotationsCompanion.insert(
                id: id,
                bookId: bookId,
                chapterIndex: chapterIndex,
                chapterTitle: Value(chapterTitle),
                startOffset: startOffset,
                endOffset: endOffset,
                quote: quote,
                note: Value(note),
                colorKey: Value(colorKey),
                styleKey: Value(styleKey),
                createdAt: createdAt,
                updatedAt: updatedAt,
                isDeleted: Value(isDeleted),
              ),
            );
        byId[id] = Annotation(
          id: id,
          bookId: bookId,
          chapterIndex: chapterIndex,
          chapterTitle: chapterTitle,
          startOffset: startOffset,
          endOffset: endOffset,
          quote: quote,
          note: note,
          colorKey: colorKey,
          styleKey: styleKey,
          createdAt: createdAt,
          updatedAt: updatedAt,
          isDeleted: isDeleted,
        );
        merged++;
        continue;
      }

      if (updatedAt > local.updatedAt) {
        await (db.update(db.annotations)..where((t) => t.id.equals(id))).write(
          AnnotationsCompanion(
            chapterIndex: Value(chapterIndex),
            chapterTitle: Value(chapterTitle),
            startOffset: Value(startOffset),
            endOffset: Value(endOffset),
            quote: Value(quote),
            note: Value(note),
            colorKey: Value(colorKey),
            styleKey: Value(styleKey),
            updatedAt: Value(updatedAt),
            isDeleted: Value(isDeleted),
          ),
        );
        merged++;
      }
    }
    return merged;
  }

  /// 清理书籍表对已软删除分组墓碑的悬空引用（置空 groupId，绝不删书）
  static Future<void> clearDeletedGroupReferences(AppDatabase db) async {
    final deletedGroups = await (db.select(db.shelfGroups)
          ..where((t) => t.isDeleted.equals(true)))
        .get();
    if (deletedGroups.isEmpty) return;
    final deletedIds = deletedGroups.map((g) => g.id).toSet();
    await (db.update(db.books)..where((t) => t.groupId.isIn(deletedIds))).write(
      const BooksCompanion(groupId: Value(null)),
    );
  }
}
