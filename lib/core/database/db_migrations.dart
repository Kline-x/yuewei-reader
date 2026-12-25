import 'dart:math';
import 'package:drift/drift.dart';
import 'app_database.dart';

final Random _uuidRandom = Random.secure();

/// 生成符合 RFC 4122 v4 规范的 UUID 字符串（零额外依赖）
String generateDbUuidV4() {
  final bytes = List<int>.generate(16, (_) => _uuidRandom.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int v) => v.toRadixString(16).padLeft(2, '0');
  final b = bytes.map(hex).toList(growable: false);
  return '${b[0]}${b[1]}${b[2]}${b[3]}-'
      '${b[4]}${b[5]}-'
      '${b[6]}${b[7]}-'
      '${b[8]}${b[9]}-'
      '${b[10]}${b[11]}${b[12]}${b[13]}${b[14]}${b[15]}';
}

/// 数据库初始化建表与索引
Future<void> runDbOnCreate(AppDatabase db, Migrator m) async {
  await m.createAll();
  await createV4Indexes(db);
  await createV5Indexes(db);
}

/// 数据库 v1~v5 -> v6 渐进式无损迁移（按列存在性检查防重复加列）
Future<void> runDbOnUpgrade(
  AppDatabase db,
  Migrator m,
  int from,
  int to,
) async {
  final bookCols = await _getTableColumns(db, 'books');
  if (from < 2) {
    if (!bookCols.contains('latest_chapter_title')) {
      await m.addColumn(db.books, db.books.latestChapterTitle);
    }
    if (!bookCols.contains('last_update_time')) {
      await m.addColumn(db.books, db.books.lastUpdateTime);
    }
  }
  if (from < 3) {
    if (!bookCols.contains('has_unread_update')) {
      await m.addColumn(db.books, db.books.hasUnreadUpdate);
    }
    await m.createTable(db.bookmarks);
  }
  if (from < 4) {
    await createV4Indexes(db);
  }
  if (from < 5) {
    await m.createTable(db.annotations);
    await m.createTable(db.shelfGroups);
    if (!bookCols.contains('group_id')) {
      await m.addColumn(db.books, db.books.groupId);
    }
    await createV5Indexes(db);
  }
  if (from < 6) {
    final chapterCols = await _getTableColumns(db, 'chapters');
    if (!chapterCols.contains('supplement_source_id')) {
      await m.addColumn(db.chapters, db.chapters.supplementSourceId);
    }
  }
}

Future<Set<String>> _getTableColumns(AppDatabase db, String tableName) async {
  final rows = await db.customSelect('PRAGMA table_info($tableName)').get();
  return {for (final r in rows) r.read<String>('name')};
}

/// 创建 v4 检索索引
Future<void> createV4Indexes(AppDatabase db) async {
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_bookmarks_book_id ON bookmarks (book_id)',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_reading_sessions_date_key ON reading_sessions (date_key)',
  );
}

/// 创建 v5 批注与书架分组检索索引
Future<void> createV5Indexes(AppDatabase db) async {
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_annotations_book_chapter ON annotations (book_id, chapter_index)',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_annotations_updated_at ON annotations (updated_at)',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_books_group_id ON books (group_id)',
  );
}
