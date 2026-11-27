import 'package:drift/drift.dart';
import 'app_database.dart';
import 'db_migrations.dart';

/// 书架自定义分组表 DAO 扩展（提供分组增删改排序、批量归组与软删墓碑同步查询）
extension ShelfGroupDaoExt on AppDatabase {
  /// 实时监听全部未删除书架分组（按 sortOrder 与创建时间升序）
  Stream<List<ShelfGroup>> watchShelfGroups() {
    return (select(shelfGroups)
          ..where((t) => t.isDeleted.equals(false))
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .watch();
  }

  /// 获取全部未删除书架分组
  Future<List<ShelfGroup>> getShelfGroups() {
    return (select(shelfGroups)
          ..where((t) => t.isDeleted.equals(false))
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .get();
  }

  /// 创建书架分组并自动排至末尾
  Future<ShelfGroup> createShelfGroup(
    String name, {
    String? id,
    int? sortOrder,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError.value(name, 'name', '书架分组名称不能为空');
    }
    final resolvedId =
        (id == null || id.trim().isEmpty) ? generateDbUuidV4() : id.trim();
    final existing = await getShelfGroups();
    final nextOrder = sortOrder ??
        (existing.isEmpty
            ? 0
            : existing
                    .map((g) => g.sortOrder)
                    .reduce((a, b) => a > b ? a : b) +
                1);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await into(shelfGroups).insertOnConflictUpdate(
      ShelfGroupsCompanion.insert(
        id: resolvedId,
        name: cleanName,
        sortOrder: Value(nextOrder),
        createdAt: nowMs,
        updatedAt: nowMs,
        isDeleted: const Value(false),
      ),
    );
    return (await (select(shelfGroups)..where((t) => t.id.equals(resolvedId)))
        .getSingle());
  }

  /// 重命名书架分组并刷新 updatedAt
  Future<int> renameShelfGroup(String id, String name) {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError.value(name, 'name', '书架分组名称不能为空');
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return (update(shelfGroups)
          ..where((t) => t.id.equals(id) & t.isDeleted.equals(false)))
        .write(
      ShelfGroupsCompanion(
        name: Value(cleanName),
        updatedAt: Value(nowMs),
      ),
    );
  }

  /// 事务内重排书架分组顺序（未出现在 orderedIds 中的分组顺延保留在末尾）
  Future<void> reorderShelfGroups(List<String> orderedIds) async {
    await transaction(() async {
      final current = await getShelfGroups();
      if (current.isEmpty) return;
      final byId = {for (final g in current) g.id: g};
      final finalOrder = <ShelfGroup>[];
      final seen = <String>{};
      for (final id in orderedIds) {
        final g = byId[id];
        if (g != null && seen.add(id)) {
          finalOrder.add(g);
        }
      }
      for (final g in current) {
        if (seen.add(g.id)) {
          finalOrder.add(g);
        }
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (var i = 0; i < finalOrder.length; i++) {
        final g = finalOrder[i];
        if (g.sortOrder != i) {
          await (update(shelfGroups)..where((t) => t.id.equals(g.id))).write(
            ShelfGroupsCompanion(
              sortOrder: Value(i),
              updatedAt: Value(nowMs),
            ),
          );
        }
      }
    });
  }

  /// 事务内软删除分组，并将属于该分组的 Books.groupId 全部置空（绝不删除任何书籍）
  Future<void> deleteShelfGroup(String id) async {
    final now = DateTime.now();
    final nowMs = now.millisecondsSinceEpoch;
    await transaction(() async {
      await (update(shelfGroups)..where((t) => t.id.equals(id))).write(
        ShelfGroupsCompanion(
          isDeleted: const Value(true),
          updatedAt: Value(nowMs),
        ),
      );
      await (update(books)..where((t) => t.groupId.equals(id))).write(
        BooksCompanion(
          groupId: const Value(null),
          updatedAt: Value(now),
        ),
      );
    });
  }

  /// 批量将指定书籍分配到指定分组（传入 null 或空串表示移出分组）
  Future<int> assignBooksToGroup(List<String> bookIds, String? groupId) async {
    if (bookIds.isEmpty) return 0;
    final cleanId = groupId?.trim();
    final normalizedGroupId =
        (cleanId == null || cleanId.isEmpty) ? null : cleanId;
    if (normalizedGroupId != null) {
      final target = await (select(shelfGroups)
            ..where(
              (t) =>
                  t.id.equals(normalizedGroupId) & t.isDeleted.equals(false),
            ))
          .getSingleOrNull();
      if (target == null) return 0;
    }
    return (update(books)..where((t) => t.id.isIn(bookIds))).write(
      BooksCompanion(
        groupId: Value(normalizedGroupId),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 获取全量书架分组记录（含软删除墓碑，供快照导出与双向 LWW 同步）
  Future<List<ShelfGroup>> getAllShelfGroupsForSync() {
    return (select(shelfGroups)
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.createdAt),
          ]))
        .get();
  }
}
