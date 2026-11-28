import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/design_system/components/soft_switch.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/domain/annotation_markdown_exporter.dart';
import 'package:yuewei_reader/features/settings/presentation/settings_tiles.dart';
import 'package:yuewei_reader/features/sync/backup_snapshot_codec.dart';
import 'package:yuewei_reader/features/sync/presentation/sync_webdav_card.dart';
import 'package:yuewei_reader/features/sync/webdav_auto_sync_scheduler.dart';
import 'package:yuewei_reader/features/sync/webdav_sync_client.dart';

Future<void> _pollUntil(bool Function() cond, {Duration timeout = const Duration(seconds: 3)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('条件轮询超时');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _FakeWebdavAdapter implements HttpClientAdapter {
  final Map<String, String> remoteFiles = {};
  final List<String> requests = [];
  int etagSeq = 0;
  int forceHttpStatus = 0;
  String? lastIfMatchHeader;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bb = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bb.add(chunk);
      }
    }
    final uri = options.uri;
    requests.add('${options.method} ${uri.path}');
    if (forceHttpStatus > 0) return ResponseBody.fromString('', forceHttpStatus);

    if (options.method == 'MKCOL') return ResponseBody.fromString('', 201);
    if (options.method == 'PUT') {
      lastIfMatchHeader = options.headers['If-Match']?.toString();
      remoteFiles[uri.path] = utf8.decode(bb.takeBytes());
      etagSeq++;
      return ResponseBody.fromString('', 201, headers: {'etag': ['"e$etagSeq"']});
    }
    if (options.method == 'GET') {
      final body = remoteFiles[uri.path];
      if (body == null) return ResponseBody.fromString('', 404);
      return ResponseBody.fromBytes(
        utf8.encode(body),
        200,
        headers: {'etag': ['"e$etagSeq"'], Headers.contentTypeHeader: ['application/json']},
      );
    }
    return ResponseBody.fromString('', 404);
  }

  @override
  void close({bool force = false}) {}
}

class _BlockingWebdavClient extends WebdavSyncClient {
  _BlockingWebdavClient({required super.config, required this.gate});
  final Completer<String?> gate;
  int calls = 0;

  @override
  Future<String?> downloadBackup() async {
    calls++;
    return gate.future;
  }

  @override
  Future<WebdavRemoteBackup?> downloadBackupWithMeta() async {
    calls++;
    final res = await gate.future;
    return res == null ? null : WebdavRemoteBackup(content: res);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('跨书笔记 DAO 查询与多书 Markdown 合并导出', () {
    test('AnnotationDaoExt 连接 Books、回落离架藏书、过滤软删并按更新倒序', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await db.upsertBook(BooksCompanion.insert(
        id: 'b_shelf', title: '雪中悍刀行', cleanTitle: '雪中悍刀行', author: const Value('烽火戏诸侯'),
        sourceId: 's1', bookUrl: 'https://t/1', isInShelf: const Value(true), updatedAt: DateTime(2026),
      ));
      await db.upsertBook(BooksCompanion.insert(
        id: 'b_off', title: '旧书离架', cleanTitle: '旧书离架', author: const Value('旧作者'),
        sourceId: 's1', bookUrl: 'https://t/2', isInShelf: const Value(false), updatedAt: DateTime(2026),
      ));

      final streamEvents = <List<AnnotationWithBook>>[];
      final sub = db.watchAllAnnotationsWithBook().listen(streamEvents.add);
      addTearDown(sub.cancel);

      await db.upsertAnnotation(
        id: 'a1', bookId: 'b_shelf', chapterIndex: 2, chapterTitle: '第三章',
        startOffset: 20, endOffset: 30, quote: '较早章节或较晚偏移', note: '笔记1',
        createdAt: 100, updatedAt: 200,
      );
      await db.upsertAnnotation(
        id: 'a2', bookId: 'b_shelf', chapterIndex: 0, chapterTitle: '第一章',
        startOffset: 5, endOffset: 15, quote: '同时间戳先章',
        createdAt: 100, updatedAt: 200,
      );
      await db.upsertAnnotation(
        id: 'a3', bookId: 'b_missing', chapterIndex: 1, chapterTitle: '第二章',
        startOffset: 0, endOffset: 10, quote: '物理已删书籍的笔记', note: '应保留并回落',
        createdAt: 100, updatedAt: 500,
      );
      await db.upsertAnnotation(
        id: 'a4', bookId: 'b_off', chapterIndex: 0, startOffset: 0, endOffset: 5,
        quote: '已移出但库中仍在的书', createdAt: 100, updatedAt: 300,
      );
      await db.upsertAnnotation(
        id: 'a_del', bookId: 'b_shelf', chapterIndex: 0, startOffset: 0, endOffset: 3,
        quote: '墓碑不可见', createdAt: 100, updatedAt: 999, isDeleted: true,
      );

      await _pollUntil(() => streamEvents.isNotEmpty && streamEvents.last.length == 4);
      final list = await db.getAllAnnotationsWithBook();
      expect(list.map((e) => e.annotation.id).toList(), ['a3', 'a4', 'a2', 'a1']);
      expect((list[0].bookTitle, list[0].isInShelf), ('离架藏书', false));
      expect((list[1].bookTitle, list[1].isInShelf), ('旧书离架', false));
      expect((list[2].bookTitle, list[2].bookAuthor, list[2].isInShelf), ('雪中悍刀行', '烽火戏诸侯', true));

      final emptyAnn = Annotation(
        id: 'empty', bookId: 'b_shelf', chapterIndex: 0, chapterTitle: '',
        startOffset: 0, endOffset: 1, quote: '   ', note: '  ',
        colorKey: 'amber', styleKey: 'highlight', createdAt: 100, updatedAt: 100, isDeleted: false,
      );
      final now = DateTime(2026, 11, 29, 8, 30);
      expect(AnnotationMarkdownExporter.buildMultiBookFileName(now: now), '阅微_全部读书笔记_20261129.md');
      final md = AnnotationMarkdownExporter.exportMultiBook([
        ...list,
        AnnotationWithBook(annotation: emptyAnn, bookTitle: '雪中悍刀行', bookAuthor: '烽火', isInShelf: true),
      ], now: now);
      expect(md, contains('- 涉及书籍：共 3 本'));
      expect(md, contains('- 划线批注：共 4 条'));
      expect(md, contains('## 《离架藏书》'));
      expect(md, contains('## 《雪中悍刀行》'));
      expect(md, contains('### 第一章'));
      expect(md, contains('> 同时间戳先章'));
      expect(md, contains('- **批注**：笔记1'));
      expect(md.indexOf('### 第一章'), lessThan(md.indexOf('### 第三章')));
    });
  });

  group('WebDAV 无感自动同步调度与防冲突回归', () {
    const baseUrl = 'https://dav.mock.local/dav';

    Future<AppDatabase> createDbWithBook(String bookId, int chapter) async {
      final db = AppDatabase(NativeDatabase.memory());
      await db.upsertBook(BooksCompanion.insert(
        id: bookId, title: '书_$bookId', cleanTitle: '书_$bookId', sourceId: 'src_1',
        bookUrl: 'https://t/$bookId', currentChapterIndex: Value(chapter), hasEverRead: const Value(true),
        isInShelf: const Value(true), lastReadAt: Value(DateTime.utc(2026, 11, 29, 10)),
        updatedAt: DateTime.utc(2026, 11, 29, 10),
      ));
      await WebdavSyncClient.saveConfig(db, const WebdavConfig(url: baseUrl, username: 'u', password: 'p'));
      return db;
    }

    test('默认关闭、冷启动仅拉合、退页防抖 pre-merge 上传、仅 Wi-Fi、冷却与静默异常', () async {
      final adapter = _FakeWebdavAdapter();
      final dio = Dio(BaseOptions(responseType: ResponseType.bytes, validateStatus: (_) => true))
        ..httpClientAdapter = adapter;
      final db = await createDbWithBook('b_local', 5);
      addTearDown(db.close);
      final remoteDb = await createDbWithBook('b_remote', 18);
      addTearDown(remoteDb.close);
      adapter.etagSeq = 1;
      adapter.remoteFiles['/dav/yuewei_sync/yuewei_backup_v1.json'] =
          await BackupSnapshotCodec(db: remoteDb).exportSnapshotJson();

      var fakeNow = DateTime(2026, 11, 29, 12, 0);
      var isWifi = true;
      final scheduler = WebdavAutoSyncScheduler(
        db: db,
        isWifiNetwork: () async => isWifi,
        nowProvider: () => fakeNow,
        clientFactory: (cfg) => WebdavSyncClient(config: cfg, dio: dio),
        coldStartDelay: const Duration(milliseconds: 10),
        readerExitDebounce: const Duration(milliseconds: 15),
      );
      addTearDown(scheduler.dispose);

      expect(AppDatabase.isSyncablePreferenceKey(kPrefWebdavAutoSyncEnabled), isFalse);
      expect((await scheduler.loadSettings()).enabled, isFalse);
      expect((await scheduler.runColdStartNow()).outcome, WebdavAutoSyncOutcome.skippedDisabled);
      expect(adapter.requests, isEmpty);

      await db.setPreference(kPrefWebdavAutoSyncEnabled, 'true', touchSyncTimestamp: false);

      // 非 Wi-Fi 拦截且不写入冷却时间
      isWifi = false;
      expect((await scheduler.runColdStartNow()).outcome, WebdavAutoSyncOutcome.skippedNonWifi);
      expect(adapter.requests, isEmpty);

      // 恢复 Wi-Fi 后冷启动：只 GET 合并，不 PUT
      isWifi = true;
      var coldDone = false;
      scheduler.scheduleColdStartSync(onCompleted: () => coldDone = true);
      await _pollUntil(() => coldDone);
      expect(adapter.requests, ['GET /dav/yuewei_sync/yuewei_backup_v1.json']);
      expect((await db.getBookById('b_remote'))?.currentChapterIndex, 18);
      expect((await scheduler.loadSettings()).lastNote, contains('冷启动同步'));

      // 冷却窗口内（10 分钟 < 15 分钟）跳过
      fakeNow = fakeNow.add(const Duration(minutes: 10));
      expect((await scheduler.runReaderExitNow()).outcome, WebdavAutoSyncOutcome.skippedCooldown);

      // 超过 15 分钟后多次退页快速防抖只执行 1 次 pre-merge 上传并带 ETag
      fakeNow = fakeNow.add(const Duration(minutes: 6));
      adapter.requests.clear();
      var exitCalls = 0;
      scheduler.notifyReaderExited(onCompleted: () => exitCalls++);
      scheduler.notifyReaderExited(onCompleted: () => exitCalls++);
      await _pollUntil(() => exitCalls == 1);
      expect(adapter.requests.where((r) => r.startsWith('PUT ')).length, 1);
      expect(adapter.lastIfMatchHeader, '"e1"');
      final uploaded = adapter.remoteFiles['/dav/yuewei_sync/yuewei_backup_v1.json']!;
      expect(uploaded, contains('b_local'));
      expect(uploaded, contains('b_remote'));

      // 异常静默记录且不抛出
      fakeNow = fakeNow.add(const Duration(minutes: 20));
      adapter.forceHttpStatus = 401;
      final errRes = await scheduler.runColdStartNow();
      expect(errRes.outcome, WebdavAutoSyncOutcome.failed);
      expect((await scheduler.loadSettings()).lastNote, contains('401'));
    });

    test('_inFlight 互斥锁防止冷启与退页并发抢文件，dispose() 取消所有定时器', () async {
      final db = await createDbWithBook('b_lock', 2);
      addTearDown(db.close);
      await db.setPreference(kPrefWebdavAutoSyncEnabled, 'true', touchSyncTimestamp: false);

      final gate = Completer<String?>();
      final client = _BlockingWebdavClient(
        config: const WebdavConfig(url: baseUrl, username: 'u', password: 'p'),
        gate: gate,
      );
      final lockScheduler = WebdavAutoSyncScheduler(
        db: db, isWifiNetwork: () async => true, clientFactory: (_) => client,
      );
      addTearDown(lockScheduler.dispose);

      final firstFuture = lockScheduler.runColdStartNow();
      await _pollUntil(() => client.calls == 1);
      final secondRes = await lockScheduler.runReaderExitNow();
      expect(secondRes.outcome, WebdavAutoSyncOutcome.skippedBusy);
      expect(client.calls, 1);
      gate.complete(null);
      expect((await firstFuture).outcome, WebdavAutoSyncOutcome.noRemoteBackup);

      // dispose 取消长延时 Timer
      final cancelScheduler = WebdavAutoSyncScheduler(
        db: db, clientFactory: (_) => client,
        coldStartDelay: const Duration(seconds: 6),
        readerExitDebounce: const Duration(seconds: 2),
      );
      cancelScheduler.scheduleColdStartSync();
      cancelScheduler.notifyReaderExited();
      cancelScheduler.dispose();
    });
  });

  testWidgets('SyncWebdavCard 挂载自动同步设置区、保存配置消除提示与持久化交互', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
          home: Scaffold(body: SingleChildScrollView(child: SyncWebdavCard(onRestored: (_) async {}))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('无感自动同步'), findsOneWidget);
    expect(find.byKey(const Key('webdav_auto_sync_unconfigured_hint')), findsOneWidget);
    expect(find.byKey(const Key('webdav_auto_sync_status_banner')), findsOneWidget);

    Finder switchOf(String title) => find.descendant(
          of: find.widgetWithText(SettingsSwitchTile, title),
          matching: find.byType(SoftSwitch),
        );
    Future<void> tapVisible(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tapVisible(switchOf('无感自动同步'));
    expect(await db.getPreference(kPrefWebdavAutoSyncEnabled), 'true');
    await tapVisible(switchOf('冷启动静默同步'));
    expect(await db.getPreference(kPrefWebdavAutoSyncOnLaunch), 'false');
    await tapVisible(switchOf('退出阅读器合并上传'));
    expect(await db.getPreference(kPrefWebdavAutoSyncOnReaderExit), 'false');
    await tapVisible(switchOf('仅 Wi-Fi 自动同步'));
    expect(await db.getPreference(kPrefWebdavAutoSyncWifiOnly), 'false');
    await tapVisible(find.byKey(const Key('webdav_auto_interval_30m')));
    expect(await db.getPreference(kPrefWebdavAutoSyncIntervalMinutes), '30');

    final fields = find.byType(TextField);
    await tester.ensureVisible(fields.at(0));
    await tester.enterText(fields.at(0), 'https://dav.example.com/dav/');
    await tester.enterText(fields.at(1), 'reader');
    await tester.enterText(fields.at(2), 'pwd');
    await tapVisible(find.text('保存配置'));
    expect(find.byKey(const Key('webdav_auto_sync_unconfigured_hint')), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
