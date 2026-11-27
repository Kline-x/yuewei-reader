import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/shelf_group_dao.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/components/soft_card.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/download/download_manager.dart';
import 'package:yuewei_reader/features/shelf/presentation/shelf_batch_action_bar.dart';
import 'package:yuewei_reader/features/shelf/presentation/shelf_book_cards.dart';
import 'package:yuewei_reader/features/shelf/presentation/shelf_page.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';
import 'package:yuewei_reader/features/tts/global_tts_mini_capsule.dart';
import 'package:yuewei_reader/features/tts/tts_controller.dart';

const _channel = MethodChannel('com.kline.yuewei/host_bridge');

class _FakeCacheCrawler extends SourceCrawlerService {
  _FakeCacheCrawler({required super.httpClient});
  final List<String> fetchedUrls = [];

  @override
  Future<List<String>> fetchChapterParagraphs(
    BookSourceRule source,
    String chapterUrl, {
    String? chapterTitle,
    CancelToken? cancelToken,
  }) async {
    fetchedUrls.add(chapterUrl);
    return ['这是《$chapterTitle》的测试缓存正文内容，满足至少二十字检验。'];
  }
}

Future<void> _waitForWithPump(WidgetTester t, bool Function() predicate, {Duration timeout = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('轮询超时 ($timeout)');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _tapAndSettle(WidgetTester t, Finder f) async {
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> _longPressCard(WidgetTester t, String title) async {
  final inList = find.descendant(of: find.byType(ShelfListBookCard), matching: find.text(title));
  final target = inList.evaluate().isNotEmpty
      ? inList.last
      : find.descendant(of: find.byType(ShelfGridBookCard), matching: find.text(title)).last;
  await t.ensureVisible(target);
  await t.longPress(target);
  await t.pumpAndSettle();
}

Future<void> _cleanupWidgetTree(WidgetTester t) async {
  await t.pump(const Duration(seconds: 3));
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> _seedBook(
  AppDatabase db, {
  required String id,
  required String title,
  String sourceId = kLocalBookSourceId,
  bool isPinned = false,
  String? groupId,
  int chapterCount = 2,
}) async {
  await db.upsertBook(BooksCompanion.insert(
    id: id, title: title, cleanTitle: title, author: const Value('测试作者'),
    sourceId: sourceId, bookUrl: sourceId == kLocalBookSourceId ? '' : 'https://example.com/$id',
    totalChapters: Value(chapterCount), isPinned: Value(isPinned), isInShelf: const Value(true),
    groupId: Value(groupId), updatedAt: DateTime(2026, 11, 27),
  ));
  if (chapterCount > 0) {
    await db.replaceBookChapters(id, [
      for (var i = 0; i < chapterCount; i++)
        ChaptersCompanion.insert(bookId: id, chapterIndex: i, title: '第${i + 1}章', url: 'https://example.com/$id/c$i'),
    ]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  HostBridge.instance;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'getHostCapabilities') {
        return {'platform': 'android', 'supportsVolumeKeyPaging': true, 'versionName': '1.1.0', 'versionCode': 3};
      }
      return true;
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));

  group('M7 书架分组、长按多选批量操作与 Bento 联动验收', () {
    testWidgets('分组创建/改名/排序/删除保留书籍、空分组与筛选视图实时响应', (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.runAsync(() async {
        await _seedBook(db, id: 'b1', title: '雪中悍刀行');
        await _seedBook(db, id: 'b2', title: '诡秘之主');
      });

      await tester.pumpWidget(ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(), home: const Scaffold(body: ShelfPage())),
      ));
      await tester.pumpAndSettle();

      expect(find.text('全部（2）'), findsOneWidget);
      await _tapAndSettle(tester, find.text('管理'));

      await tester.tap(find.text('新建'));
      await tester.pump();
      expect(find.text('分组名称不能为空'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '连载追更');
      await _tapAndSettle(tester, find.text('新建'));
      expect(find.text('连载追更'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '连载追更');
      await tester.tap(find.text('新建'));
      await tester.pump();
      expect(find.text('已存在同名分组'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '完结收藏');
      await _tapAndSettle(tester, find.text('新建'));

      await _tapAndSettle(tester, find.byTooltip('重命名').first);
      await tester.enterText(find.byType(TextField).last, '必看佳作');
      await _tapAndSettle(tester, find.text('保存'));
      expect(find.text('必看佳作'), findsOneWidget);

      await _tapAndSettle(tester, find.byTooltip('下移').first);
      final reordered = await tester.runAsync(db.getShelfGroups);
      expect(reordered!.map((g) => g.name).toList(), ['完结收藏', '必看佳作']);

      await tester.runAsync(() => db.assignBooksToGroup(['b1'], reordered.first.id));
      await _tapAndSettle(tester, find.byTooltip('关闭'));

      expect(find.text('完结收藏（1）'), findsOneWidget);
      expect(find.text('必看佳作（0）'), findsOneWidget);

      await _tapAndSettle(tester, find.text('完结收藏（1）'));
      expect(find.text('雪中悍刀行'), findsWidgets);
      expect(find.text('诡秘之主'), findsNothing);

      await _tapAndSettle(tester, find.text('必看佳作（0）'));
      expect(find.text('当前分组暂无书籍'), findsOneWidget);
      await _tapAndSettle(tester, find.text('查看全部书籍'));
      expect(find.text('诡秘之主'), findsWidgets);

      await _tapAndSettle(tester, find.text('完结收藏（1）'));
      await _tapAndSettle(tester, find.text('管理'));
      await _tapAndSettle(tester, find.byTooltip('删除分组').first);
      expect(find.textContaining('仅移除分组，保留全部书籍'), findsOneWidget);
      await _tapAndSettle(tester, find.text('删除分组'));
      await _tapAndSettle(tester, find.byTooltip('关闭'));

      final b1After = await tester.runAsync(() => db.getBookById('b1'));
      expect(b1After?.groupId, isNull);
      expect(find.text('雪中悍刀行'), findsWidgets);
      expect(find.text('诡秘之主'), findsWidgets);
      await _cleanupWidgetTree(tester);
    });

    testWidgets('长按多选(网格/列表/禁左滑/全选反选/PopScope)与批量移组、置顶、缓存最新3章、移出撤销', (tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('yuewei_m7_batch_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = ChapterFileStore(rootDirProvider: () async => tempDir);
      final httpClient = AppHttpClient();
      final sourceRepo = SourceRepository(db: db, httpClient: httpClient);
      final fakeCrawler = _FakeCacheCrawler(httpClient: httpClient);
      final downloadMgr = DownloadManager(db: db, fileStore: store, sourceRepo: sourceRepo, crawler: fakeCrawler);
      addTearDown(downloadMgr.dispose);

      late ShelfGroup gTarget;
      await tester.runAsync(() async {
        await sourceRepo.importLegadoJson(jsonEncode([{
          'bookSourceName': '测试缓存源', 'bookSourceUrl': 'https://example.com', 'searchUrl': 'https://example.com/s?q={{key}}',
          'ruleSearch': {'bookList': '.item', 'name': 'a@text', 'bookUrl': 'a@href'},
          'ruleBookInfo': {'name': 'h1'}, 'ruleToc': {'chapterList': '#toc a', 'chapterName': 'text', 'chapterUrl': 'href'},
          'ruleContent': {'content': '#c@text'},
        }]));
        final src = (await sourceRepo.getEnabledRules()).first;
        gTarget = await db.createShelfGroup('重点追更');
        await _seedBook(db, id: 'b_online', title: '道诡异仙', sourceId: src.id, isPinned: true, chapterCount: 5);
        await _seedBook(db, id: 'b_local', title: '本地笔记', isPinned: false, chapterCount: 2);
      });

      await tester.pumpWidget(ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(store),
          sourceRepositoryProvider.overrideWithValue(sourceRepo), downloadManagerProvider.overrideWithValue(downloadMgr),
        ],
        child: MaterialApp(theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(), home: const Scaffold(body: ShelfPage())),
      ));
      await tester.pumpAndSettle();

      await _longPressCard(tester, '道诡异仙');
      expect(find.text('已选 1 本'), findsOneWidget);
      await tester.drag(find.text('道诡异仙').last, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(find.byType(ShelfBatchActionBar), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('已选 1 本'), findsNothing);

      await _tapAndSettle(tester, find.byTooltip('切换网格视图'));
      await _longPressCard(tester, '道诡异仙');
      await _tapAndSettle(tester, find.text('全选'));
      expect(find.text('已选 2 本'), findsOneWidget);
      await _tapAndSettle(tester, find.text('反选'));
      expect(find.text('已选 0 本'), findsOneWidget);
      await _tapAndSettle(tester, find.text('全选'));

      await _tapAndSettle(tester, find.text('置顶').last);
      expect((await tester.runAsync(() => db.getBookById('b_local')))!.isPinned, isTrue);

      await _longPressCard(tester, '道诡异仙');
      await _tapAndSettle(tester, find.text('全选'));
      expect(find.text('取消置顶'), findsOneWidget);
      await _tapAndSettle(tester, find.text('取消置顶'));
      expect((await tester.runAsync(() => db.getBookById('b_online')))!.isPinned, isFalse);

      await _longPressCard(tester, '本地笔记');
      await _tapAndSettle(tester, find.text('移动分组'));
      await _tapAndSettle(tester, find.text('重点追更').last);
      expect((await tester.runAsync(() => db.getBookById('b_local')))!.groupId, gTarget.id);

      await _longPressCard(tester, '本地笔记');
      await _tapAndSettle(tester, find.text('移动分组'));
      await _tapAndSettle(tester, find.text('未分组'));
      expect((await tester.runAsync(() => db.getBookById('b_local')))!.groupId, isNull);

      await _longPressCard(tester, '道诡异仙');
      await tester.tap(find.text('缓存3章'));
      await tester.pump();
      await _waitForWithPump(
        tester,
        () =>
            fakeCrawler.fetchedUrls.length == 3 &&
            downloadMgr.currentOf('b_online')?.status == DownloadTaskStatus.completed &&
            find.byType(ShelfBatchActionBar).evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      expect(fakeCrawler.fetchedUrls, [
        'https://example.com/b_online/c2', 'https://example.com/b_online/c3', 'https://example.com/b_online/c4',
      ]);
      final chs = await tester.runAsync(() => db.getChaptersByBook('b_online'));
      expect(chs!.map((c) => c.isCached).toList(), [false, false, true, true, true]);

      await _longPressCard(tester, '道诡异仙');
      await _tapAndSettle(tester, find.text('移出书架'));
      expect(find.text('批量移出书架'), findsOneWidget);
      await _tapAndSettle(tester, find.text('移出'));
      expect(find.text('道诡异仙'), findsNothing);
      await _tapAndSettle(tester, find.text('撤销'));
      expect(find.text('道诡异仙'), findsWidgets);
      await _cleanupWidgetTree(tester);
    });

    testWidgets('Bento 看板点击跳转 /stats 与含悬浮听书胶囊窄屏净空不溢出不重叠', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.runAsync(() => _seedBook(db, id: 'b_cap', title: '凡人修仙传'));

      var statsPushed = 0;
      final testRouter = GoRouter(
        initialLocation: '/shelf',
        routes: [
          ShellRoute(
            builder: (_, _, child) => Scaffold(
              body: Stack(fit: StackFit.expand, children: [child, const Positioned(left: 0, right: 0, bottom: 0, child: GlobalTtsMiniCapsule())]),
            ),
            routes: [GoRoute(path: '/shelf', builder: (_, _) => const ShelfPage())],
          ),
          GoRoute(path: '/stats', builder: (_, _) { statsPushed++; return const Scaffold(body: Text('STATS_ROUTE')); }),
        ],
      );
      addTearDown(testRouter.dispose);

      final container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(theme: SoftTokens.resolve(SoftPalette.auroraInk, isDark: true).toThemeData(), routerConfig: testRouter),
      ));
      await tester.pumpAndSettle();

      await tester.runAsync(() => container.read(ttsControllerProvider.notifier).startReading(
            bookId: 'b_cap', bookTitle: '凡人修仙传', chapterIndex: 0, chapterTitle: '第一章', paragraphs: ['韩立初入江湖。'], totalChapters: 1,
          ));
      await tester.pumpAndSettle();
      await _longPressCard(tester, '凡人修仙传');

      final barRect = tester.getRect(
        find.descendant(of: find.byType(ShelfBatchActionBar), matching: find.byType(SoftCard)),
      );
      final capsuleRect = tester.getRect(find.byType(GlobalTtsMiniCapsule));
      expect(barRect.bottom, lessThanOrEqualTo(capsuleRect.top));

      await _tapAndSettle(tester, find.text('今日心流'));
      expect(statsPushed, 1);
      expect(find.text('STATS_ROUTE'), findsOneWidget);

      await tester.runAsync(() => container.read(ttsControllerProvider.notifier).stop());
      await _cleanupWidgetTree(tester);
    });
  });
}
