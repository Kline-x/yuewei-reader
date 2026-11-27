import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/reading_stats_dao.dart';
import 'package:yuewei_reader/core/database/shelf_group_dao.dart';
import 'package:yuewei_reader/features/sync/backup_snapshot_codec.dart';

Future<void> _waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('条件轮询超时（$timeout）');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('数据库 v5 三套新 DAO 响应式与事务测试', () {
    test('AnnotationDao、ShelfGroupDao 与 ReadingStatsDao 完整读写与流监听', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await db.upsertBook(BooksCompanion.insert(
        id: 'b_dao',
        title: '山海笔记',
        cleanTitle: '山海笔记',
        author: const drift.Value('青石'),
        sourceId: 'src_1',
        bookUrl: 'https://test/b_dao',
        isInShelf: const drift.Value(true),
        updatedAt: DateTime.utc(2026, 11, 27),
      ));

      final chapterAnns = <List<Annotation>>[];
      final subAnn = db.watchChapterAnnotations('b_dao', 2).listen(chapterAnns.add);
      addTearDown(subAnn.cancel);

      final a1 = await db.upsertAnnotation(
        bookId: 'b_dao',
        chapterIndex: 2,
        chapterTitle: '第三章 夜渡',
        startOffset: 50,
        endOffset: 30,
        quote: '星河垂落长街',
        note: '初版感悟',
        createdAt: 1000,
        updatedAt: 1000,
      );
      expect(a1.startOffset, 30);
      expect(a1.endOffset, 50);
      await _waitFor(() => chapterAnns.isNotEmpty && chapterAnns.last.length == 1);

      final a1Edited = await db.upsertAnnotation(
        id: a1.id,
        bookId: 'b_dao',
        chapterIndex: 2,
        chapterTitle: '第三章 夜渡',
        startOffset: 30,
        endOffset: 50,
        quote: '星河垂落长街',
        note: '修订批注',
        colorKey: 'jade',
        styleKey: 'underline',
        updatedAt: 2000,
      );
      expect(a1Edited.createdAt, 1000);
      expect(a1Edited.note, '修订批注');
      expect(a1Edited.colorKey, 'jade');

      await db.softDeleteAnnotation(a1.id, updatedAt: 3000);
      await _waitFor(() => chapterAnns.last.isEmpty);
      expect(await db.getBookAnnotations('b_dao'), isEmpty);
      final syncAnns = await db.getAllAnnotationsForSync();
      expect(syncAnns.single.isDeleted, isTrue);
      expect(syncAnns.single.updatedAt, 3000);

      // 分组 CRUD、排序与删组不删书验证
      final groupStreams = <List<ShelfGroup>>[];
      final subGrp = db.watchShelfGroups().listen(groupStreams.add);
      addTearDown(subGrp.cancel);

      final g1 = await db.createShelfGroup('正在追读');
      final g2 = await db.createShelfGroup('完结经典');
      await _waitFor(() => groupStreams.isNotEmpty && groupStreams.last.length == 2);
      await db.renameShelfGroup(g1.id, '重点连载');
      await db.reorderShelfGroups([g2.id, g1.id]);
      await _waitFor(
        () =>
            groupStreams.last.length == 2 &&
            groupStreams.last.first.id == g2.id &&
            groupStreams.last.last.name == '重点连载',
      );

      await db.assignBooksToGroup(['b_dao'], g1.id);
      expect((await db.getBookById('b_dao'))!.groupId, g1.id);
      await db.deleteShelfGroup(g1.id);
      await _waitFor(() => groupStreams.last.length == 1);
      final bookAfterGroupDel = await db.getBookById('b_dao');
      expect(bookAfterGroupDel, isNotNull);
      expect(bookAfterGroupDel!.groupId, isNull);

      // ReadingStatsDao 含已存在书籍与孤儿会话聚合
      final statStreams = <List<DbReadingSessionSample>>[];
      final subStats = db.watchReadingSessionSamples().listen(statStreams.add);
      addTearDown(subStats.cancel);

      await db.recordReadingSeconds('b_dao', 180);
      await db.recordReadingSeconds('removed_book_99', 90);
      await _waitFor(() => statStreams.isNotEmpty && statStreams.last.length == 2);
      final byId = {for (final s in statStreams.last) s.bookId: s};
      expect(byId['b_dao']!.bookTitle, '山海笔记');
      expect(byId['b_dao']!.bookAuthor, '青石');
      expect(byId['b_dao']!.durationSeconds, 180);
      expect(byId['removed_book_99']!.bookTitle, '未知书籍');
      expect(byId['removed_book_99']!.durationSeconds, 90);
    });
  });

  group('Sync 快照 v2、向下兼容 v1 与墓碑 LWW 合并测试', () {
    test('导出 v2 快照、v1 兼容合并、LWW 墓碑传播、groupId 合并与幂等性', () async {
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final tOld = DateTime.utc(2026, 11, 25, 10, 0);
      final tNew = DateTime.utc(2026, 11, 26, 10, 0);

      final gActiveA = await dbA.createShelfGroup('A端主力组', id: 'grp_active');
      final gDeletedA = await dbA.createShelfGroup('A端已删组', id: 'grp_deleted');
      await dbA.deleteShelfGroup(gDeletedA.id);

      await dbA.upsertBook(BooksCompanion.insert(
        id: 'book_sync_1',
        title: '道诡异仙',
        cleanTitle: '道诡异仙',
        sourceId: 'src_1',
        bookUrl: 'https://sync.test/1',
        currentChapterIndex: const drift.Value(12),
        hasEverRead: const drift.Value(true),
        isInShelf: const drift.Value(true),
        groupId: drift.Value(gActiveA.id),
        lastReadAt: drift.Value(tOld),
        updatedAt: tOld,
      ));
      await dbA.upsertAnnotation(
        id: 'ann_live',
        bookId: 'book_sync_1',
        chapterIndex: 3,
        chapterTitle: '第四章',
        startOffset: 10,
        endOffset: 25,
        quote: '红中坐在窗前',
        note: 'A端更新笔记',
        createdAt: 1000,
        updatedAt: 5000,
      );
      await dbA.upsertAnnotation(
        id: 'ann_tombstone',
        bookId: 'book_sync_1',
        chapterIndex: 4,
        chapterTitle: '第五章',
        startOffset: 5,
        endOffset: 18,
        quote: '将被删除的划线',
        createdAt: 1000,
        updatedAt: 6000,
        isDeleted: true,
      );

      final v2Json = await BackupSnapshotCodec(db: dbA).exportSnapshotJson();
      final decoded = jsonDecode(v2Json) as Map<String, dynamic>;
      expect(decoded['version'], 2);
      expect((decoded['annotations'] as List).length, 2);
      expect((decoded['shelfGroups'] as List).length, 2);
      expect((decoded['books'] as List).single['groupId'], gActiveA.id);

      await dbB.into(dbB.shelfGroups).insert(ShelfGroupsCompanion.insert(
            id: 'grp_deleted',
            name: '旧设备组',
            createdAt: 100,
            updatedAt: 100,
          ));
      await dbB.upsertBook(BooksCompanion.insert(
        id: 'book_sync_1',
        title: '道诡异仙',
        cleanTitle: '道诡异仙',
        sourceId: 'src_1',
        bookUrl: 'https://sync.test/1',
        currentChapterIndex: const drift.Value(20),
        hasEverRead: const drift.Value(true),
        isInShelf: const drift.Value(true),
        lastReadAt: drift.Value(tNew),
        updatedAt: tNew,
      ));
      await dbB.upsertAnnotation(
        id: 'ann_live',
        bookId: 'book_sync_1',
        chapterIndex: 3,
        startOffset: 10,
        endOffset: 25,
        quote: '红中坐在窗前',
        note: 'B端旧笔记',
        createdAt: 1000,
        updatedAt: 2000,
      );
      await dbB.upsertAnnotation(
        id: 'ann_tombstone',
        bookId: 'book_sync_1',
        chapterIndex: 4,
        startOffset: 5,
        endOffset: 18,
        quote: '将被删除的划线',
        createdAt: 1000,
        updatedAt: 2000,
      );

      final codecB = BackupSnapshotCodec(db: dbB);
      final sum1 = await codecB.mergeSnapshotJson(v2Json);
      expect(sum1.booksMerged, 1);
      expect(sum1.shelfGroupsMerged, 2);
      expect(sum1.annotationsMerged, 2);

      final mergedBook = (await dbB.getBookById('book_sync_1'))!;
      expect(mergedBook.currentChapterIndex, 20);
      expect(mergedBook.groupId, gActiveA.id);

      final liveAnns = await dbB.getBookAnnotations('book_sync_1');
      expect(liveAnns.single.id, 'ann_live');
      expect(liveAnns.single.note, 'A端更新笔记');
      expect(await dbB.getShelfGroups(), hasLength(1));

      final sum2 = await codecB.mergeSnapshotJson(v2Json);
      expect(sum2.booksMerged, 0);
      expect(sum2.shelfGroupsMerged, 0);
      expect(sum2.annotationsMerged, 0);

      // v1 快照向下兼容：缺省新字段时不报错，且保留本地已有分组
      final v1LegacyJson = jsonEncode({
        'version': 1,
        'exportedAt': tNew.toUtc().toIso8601String(),
        'books': [
          {
            'id': 'book_sync_1',
            'title': '道诡异仙',
            'sourceId': 'src_1',
            'bookUrl': 'https://sync.test/1',
            'currentChapterIndex': 25,
            'isInShelf': true,
            'lastReadAt': tNew.add(const Duration(hours: 2)).toIso8601String(),
            'updatedAt': tNew.add(const Duration(hours: 2)).toIso8601String(),
          },
        ],
        'bookmarks': [],
        'customSources': [],
        'preferences': {},
      });
      final v1Sum = await codecB.mergeSnapshotJson(v1LegacyJson);
      expect(v1Sum.booksMerged, 1);
      expect(v1Sum.annotationsMerged, 0);
      expect(v1Sum.shelfGroupsMerged, 0);
      final afterV1Book = (await dbB.getBookById('book_sync_1'))!;
      expect(afterV1Book.currentChapterIndex, 25);
      expect(afterV1Book.groupId, gActiveA.id);
    });
  });
}
