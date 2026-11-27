import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/bookmark_dao.dart';
import 'package:yuewei_reader/core/database/reading_stats_dao.dart';
import 'package:yuewei_reader/core/database/shelf_group_dao.dart';

const String _v1BaseTablesSql = '''
  CREATE TABLE books (
    id TEXT NOT NULL PRIMARY KEY, title TEXT NOT NULL, clean_title TEXT NOT NULL,
    author TEXT NOT NULL DEFAULT '', cover_url TEXT NOT NULL DEFAULT '',
    intro TEXT NOT NULL DEFAULT '', category TEXT NOT NULL DEFAULT '',
    status_text TEXT NOT NULL DEFAULT '连载中', source_id TEXT NOT NULL,
    book_url TEXT NOT NULL, toc_url TEXT NOT NULL DEFAULT '',
    total_chapters INTEGER NOT NULL DEFAULT 0,
    current_chapter_index INTEGER NOT NULL DEFAULT 0,
    current_chapter_title TEXT NOT NULL DEFAULT '',
    current_char_offset INTEGER NOT NULL DEFAULT 0,
    has_ever_read INTEGER NOT NULL DEFAULT 0, is_pinned INTEGER NOT NULL DEFAULT 0,
    is_in_shelf INTEGER NOT NULL DEFAULT 0,
    last_read_at INTEGER NULL, added_at INTEGER NULL, updated_at INTEGER NOT NULL
  );
  CREATE TABLE book_sources (
    id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, base_url TEXT NOT NULL,
    group_name TEXT NOT NULL DEFAULT '精选', charset TEXT NOT NULL DEFAULT 'utf-8',
    enabled INTEGER NOT NULL DEFAULT 1, is_builtin INTEGER NOT NULL DEFAULT 0,
    rule_json TEXT NOT NULL, last_latency_ms INTEGER NULL,
    health_score INTEGER NOT NULL DEFAULT 100, last_checked_at INTEGER NULL
  );
  CREATE TABLE chapters (
    book_id TEXT NOT NULL, chapter_index INTEGER NOT NULL, title TEXT NOT NULL,
    url TEXT NOT NULL, is_cached INTEGER NOT NULL DEFAULT 0,
    cached_bytes INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (book_id, chapter_index)
  );
  CREATE TABLE download_tasks (
    book_id TEXT NOT NULL PRIMARY KEY, status TEXT NOT NULL,
    total_count INTEGER NOT NULL DEFAULT 0, completed_count INTEGER NOT NULL DEFAULT 0,
    failed_count INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL
  );
  CREATE TABLE reading_sessions (
    id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, book_id TEXT NOT NULL,
    date_key TEXT NOT NULL, duration_seconds INTEGER NOT NULL, created_at INTEGER NOT NULL
  );
  CREATE TABLE search_history (keyword TEXT NOT NULL PRIMARY KEY, searched_at INTEGER NOT NULL);
  CREATE TABLE app_preferences (key TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL);
''';

AppDatabase _openMigratedV1Db() {
  return AppDatabase(
    NativeDatabase.memory(
      setup: (rawDb) {
        rawDb.execute('''
          $_v1BaseTablesSql
          INSERT INTO books (id, title, clean_title, author, source_id, book_url, is_in_shelf, updated_at)
          VALUES ('legacy_v1', '旧版经典', '旧版经典', '唐宁', 'src_1', 'https://old.test/1', 1, 1700000000);
          INSERT INTO reading_sessions (book_id, date_key, duration_seconds, created_at)
          VALUES ('legacy_v1', '2026-11-20', 300, 1700000000);
          PRAGMA user_version = 1;
        ''');
      },
    ),
  );
}

AppDatabase _openMigratedV4Db() {
  return AppDatabase(
    NativeDatabase.memory(
      setup: (rawDb) {
        rawDb.execute('''
          $_v1BaseTablesSql
          ALTER TABLE books ADD COLUMN latest_chapter_title TEXT NOT NULL DEFAULT '';
          ALTER TABLE books ADD COLUMN last_update_time TEXT NOT NULL DEFAULT '';
          ALTER TABLE books ADD COLUMN has_unread_update INTEGER NOT NULL DEFAULT 0;
          CREATE TABLE bookmarks (
            id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
            book_id TEXT NOT NULL, chapter_index INTEGER NOT NULL,
            chapter_title TEXT NOT NULL, char_offset INTEGER NOT NULL DEFAULT 0,
            excerpt TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL
          );
          CREATE INDEX idx_bookmarks_book_id ON bookmarks (book_id);
          CREATE INDEX idx_reading_sessions_date_key ON reading_sessions (date_key);
          INSERT INTO books (id, title, clean_title, author, source_id, book_url, is_in_shelf, updated_at)
          VALUES ('legacy_v4', '线上v110在读', '线上v110在读', '青石', 'src_1', 'https://v4.test/1', 1, 1700000000);
          INSERT INTO bookmarks (book_id, chapter_index, chapter_title, char_offset, excerpt, created_at)
          VALUES ('legacy_v4', 3, '第四章', 60, '旧书签摘录', 1700000000);
          INSERT INTO reading_sessions (book_id, date_key, duration_seconds, created_at)
          VALUES ('legacy_v4', '2026-11-26', 420, 1700000000);
          PRAGMA user_version = 4;
        ''');
      },
    ),
  );
}

Future<void> _verifyV5SchemaAndRw(AppDatabase db, String legacyBookId) async {
  expect(db.schemaVersion, 5);
  final oldBook = await db.getBookById(legacyBookId);
  expect(oldBook, isNotNull);
  expect(oldBook!.groupId, isNull);

  final idxRows = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
      .get();
  final idxNames = idxRows.map((r) => r.read<String>('name')).toSet();
  expect(
    idxNames,
    containsAll([
      'idx_bookmarks_book_id',
      'idx_reading_sessions_date_key',
      'idx_annotations_book_chapter',
      'idx_annotations_updated_at',
      'idx_books_group_id',
    ]),
  );

  final group = await db.createShelfGroup('迁后新分组');
  await db.assignBooksToGroup([legacyBookId], group.id);
  expect((await db.getBookById(legacyBookId))!.groupId, group.id);

  final ann = await db.upsertAnnotation(
    bookId: legacyBookId,
    chapterIndex: 0,
    chapterTitle: '第一章',
    startOffset: 8,
    endOffset: 20,
    quote: '微风拂过山脊',
  );
  expect(ann.id, isNotEmpty);
  expect((await db.getBookAnnotations(legacyBookId)).single.quote, '微风拂过山脊');
}

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('数据库 Schema v5 跨版本无损升级测试', () {
    test('从 v1 升级至 v5 无损保留书籍与阅读会话并补齐新表与索引', () async {
      final db = _openMigratedV1Db();
      addTearDown(db.close);

      await _verifyV5SchemaAndRw(db, 'legacy_v1');
      final sample = (await db.getAllReadingSessionSamples()).single;
      expect(sample.bookTitle, '旧版经典');
      expect(sample.durationSeconds, 300);
    });

    test('从 v4（线上 v1.1.0）升级至 v5 无损保留书签、书籍与会话并正常读写批注/分组', () async {
      final db = _openMigratedV4Db();
      addTearDown(db.close);

      await _verifyV5SchemaAndRw(db, 'legacy_v4');
      final bms = await db.getBookmarksByBook('legacy_v4');
      expect(bms.single.excerpt, '旧书签摘录');
      final sample = (await db.getAllReadingSessionSamples()).single;
      expect(sample.bookTitle, '线上v110在读');
      expect(sample.durationSeconds, 420);
    });
  });
}
