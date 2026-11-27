import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/app/router.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/download/download_manager.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_page.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_pager_views.dart';
import 'package:yuewei_reader/features/settings/presentation/settings_page.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_auto_update_scheduler.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_repository.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_update_checker.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';
import 'package:yuewei_reader/features/stats/presentation/reading_stats_page.dart';
import 'package:yuewei_reader/main.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

class _FakeAutoUpdateCrawler extends SourceCrawlerService {
  _FakeAutoUpdateCrawler({required super.httpClient, this.chapterCount = 5, this.throwOnToc = false});

  int chapterCount;
  bool throwOnToc;
  final List<String> fetchedTocUrls = [];
  final List<String> fetchedChapterUrls = [];

  @override
  Future<({ParsedBookDetail detail, List<ParsedChapterEntry> chapters, int latencyMs})>
      fetchBookDetailAndToc(BookSourceRule src, String bookUrl, {CancelToken? cancelToken}) async {
    fetchedTocUrls.add(bookUrl);
    if (throwOnToc) throw StateError('模拟网络超时');
    final chapters = List.generate(
      chapterCount,
      (i) => ParsedChapterEntry(index: i, title: '第${i + 1}章', url: '$bookUrl/c$i'),
    );
    return (
      detail: ParsedBookDetail(
        title: '凡人修仙传', author: '忘语', intro: '', coverUrl: '', tocUrl: '',
        statusText: '连载中', category: '', latestChapter: '第$chapterCount章', lastUpdateTime: '2026-11-27',
      ),
      chapters: chapters,
      latencyMs: 18,
    );
  }

  @override
  Future<List<String>> fetchChapterParagraphs(
    BookSourceRule src, String chapterUrl, {String? chapterTitle, CancelToken? cancelToken}
  ) async {
    fetchedChapterUrls.add(chapterUrl);
    return ['\u3000\u3000正文内容 $chapterUrl。'];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  HostBridge.instance;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_hostChannel, (call) async {
      return switch (call.method) {
        'setVolumeKeyIntercept' || 'keepScreenOn' || 'ttsStop' => true,
        'getHostCapabilities' => {'platform': 'android', 'supportsVolumeKeyPaging': true, 'versionName': '1.1.0', 'versionCode': 3},
        _ => null,
      };
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_hostChannel, null));

  group('M7 冷启动节流追更与纯 Dart Wi-Fi 探测测试', () {
    late Directory tempDir;
    late AppDatabase db;
    late ChapterFileStore fileStore;
    late AppHttpClient httpClient;
    late SourceRepository sourceRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yuewei_m7_auto_');
      db = AppDatabase(NativeDatabase.memory());
      fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
      httpClient = AppHttpClient();
      sourceRepo = SourceRepository(db: db, httpClient: httpClient);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Future<void> seedOnlineBook({required DownloadManager dm, String bookId = 'online_b1'}) async {
      await sourceRepo.importLegadoJson(
        '[{"bookSourceName":"追更测试源","bookSourceUrl":"https://auto.test","searchUrl":"https://auto.test/s?q={{key}}","ruleSearch":{"bookList":".b","name":"a@text","bookUrl":"a@href"},"ruleToc":{"chapterList":".c a","chapterName":"text","chapterUrl":"href"},"ruleContent":{"content":"#c"}}]',
      );
      final rule = (await sourceRepo.getEnabledRules()).first;
      final repo = ShelfRepository(db: db, fileStore: fileStore, downloadManager: dm);
      await repo.ensureBookWithChapters(
        bookId: bookId, title: '凡人修仙传', author: '忘语', coverUrl: '', intro: '',
        category: '仙侠', statusText: '连载中', latestChapterTitle: '第2章', lastUpdateTime: '2026-11-20',
        sourceId: rule.id, bookUrl: 'https://auto.test/book/$bookId', tocUrl: 'https://auto.test/book/$bookId',
        putInShelf: true,
        chapters: List.generate(2, (i) => ParsedChapterEntry(
          index: i, title: '第${i + 1}章', url: 'https://auto.test/book/$bookId/c$i',
        )),
      );
    }

    test('evaluateWifiFromInterfaceNames 准确区分 Wi-Fi 与纯蜂窝接口', () {
      expect(evaluateWifiFromInterfaceNames(['lo0', 'en0']), isTrue);
      expect(evaluateWifiFromInterfaceNames(['wlan0', 'rmnet_data0']), isTrue);
      expect(evaluateWifiFromInterfaceNames(['wifi0']), isTrue);
      expect(evaluateWifiFromInterfaceNames(['rmnet0', 'ccmni0']), isFalse);
      expect(evaluateWifiFromInterfaceNames(['pdp_ip0', 'wwan0']), isFalse);
      expect(evaluateWifiFromInterfaceNames(['lo0']), isFalse);
      expect(evaluateWifiFromInterfaceNames(const []), isFalse);
    });

    test('开关关闭跳过、冷却未到期跳过、到期检查与仅 Wi-Fi 预缓最新 3 章', () async {
      final crawler = _FakeAutoUpdateCrawler(httpClient: httpClient, chapterCount: 5);
      final dm = DownloadManager(db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: crawler);
      addTearDown(dm.dispose);
      await seedOnlineBook(dm: dm, bookId: 'b_wifi');

      var fakeNow = DateTime(2026, 11, 27, 8, 0);
      var wifiConnected = false;
      final checker = ShelfUpdateChecker(
        db: db, sourceRepo: sourceRepo, crawler: crawler, fileStore: fileStore, maxConcurrency: 2,
      );
      final scheduler = ShelfAutoUpdateScheduler(
        db: db, checker: checker, downloadManager: dm,
        isWifiNetwork: () async => wifiConnected, nowProvider: () => fakeNow,
      );
      addTearDown(scheduler.dispose);

      await db.setPreference(kPrefAutoUpdateEnabled, 'false');
      expect((await scheduler.runNow(force: false)).outcome, ShelfAutoUpdateOutcome.skippedDisabled);
      expect(crawler.fetchedTocUrls, isEmpty);

      await db.setPreference(kPrefAutoUpdateEnabled, 'true');
      final nonWifiRes = await scheduler.runNow(force: false);
      expect((nonWifiRes.outcome, nonWifiRes.updated, nonWifiRes.precachedBooks, nonWifiRes.skippedPrecacheNonWifi),
          (ShelfAutoUpdateOutcome.completed, 1, 0, true));
      expect(crawler.fetchedChapterUrls, isEmpty);
      expect((await db.getBookById('b_wifi'))!.hasUnreadUpdate, isTrue);

      fakeNow = fakeNow.add(const Duration(hours: 2));
      expect((await scheduler.runNow(force: false)).outcome, ShelfAutoUpdateOutcome.skippedCooldown);

      fakeNow = fakeNow.add(const Duration(hours: 4));
      crawler.chapterCount = 6;
      wifiConnected = true;
      final wifiRes = await scheduler.runNow(force: false);
      expect((wifiRes.outcome, wifiRes.updated, wifiRes.precachedBooks, wifiRes.skippedPrecacheNonWifi),
          (ShelfAutoUpdateOutcome.completed, 1, 1, false));
      expect(crawler.fetchedChapterUrls.length, 3);
      final chapters = await db.getChaptersByBook('b_wifi');
      expect((chapters[2].isCached, chapters[3].isCached, chapters[4].isCached, chapters[5].isCached),
          (false, true, true, true));
      expect(await fileStore.readChapter('b_wifi', 5), contains('c5'));
    });

    test('单书异常静默吞掉且 dispose() 彻底取消冷启动延迟 Timer', () async {
      final crawler = _FakeAutoUpdateCrawler(httpClient: httpClient, throwOnToc: true);
      final dm = DownloadManager(db: db, fileStore: fileStore, sourceRepo: sourceRepo, crawler: crawler);
      addTearDown(dm.dispose);
      await seedOnlineBook(dm: dm, bookId: 'b_err');

      final checker = ShelfUpdateChecker(
        db: db, sourceRepo: sourceRepo, crawler: crawler, fileStore: fileStore, maxConcurrency: 2,
      );
      final cancelScheduler = ShelfAutoUpdateScheduler(
        db: db, checker: checker, downloadManager: dm, coldStartDelay: const Duration(seconds: 4),
      );
      cancelScheduler.scheduleColdStartCheck();
      cancelScheduler.dispose();

      var autoTriggered = false;
      final fireScheduler = ShelfAutoUpdateScheduler(
        db: db, checker: checker, downloadManager: dm,
        coldStartDelay: const Duration(milliseconds: 20),
      );
      addTearDown(fireScheduler.dispose);
      fireScheduler.scheduleColdStartCheck(onCompleted: () => autoTriggered = true);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(autoTriggered, isTrue);
      expect(crawler.fetchedTocUrls, isNotEmpty);
    });
  });

  group('SettingsPage 自动追更交互、/stats 路由与冷启动挂载测试', () {
    testWidgets('SettingsPage 切换追更开关、冷却间隔并触发立即检查追更', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('yuewei_m7_ui_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
      final crawler = _FakeAutoUpdateCrawler(httpClient: AppHttpClient());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            chapterFileStoreProvider.overrideWithValue(fileStore),
            crawlerServiceProvider.overrideWithValue(crawler),
          ],
          child: Consumer(builder: (context, ref, _) => MaterialApp.router(
            theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
            routerConfig: ref.watch(appRouterProvider),
          )),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      final listFinder = find.descendant(of: find.byType(SettingsPage), matching: find.byType(ListView));
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings_auto_update_run_now_btn')),
        200,
        scrollable: find.descendant(of: listFinder, matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();

      Future<void> tapCentered(Finder f) async {
        await Scrollable.ensureVisible(tester.element(f), alignment: 0.35);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await Scrollable.ensureVisible(tester.element(find.text('冷启动自动静默追更')), alignment: 0.25);
      await tester.pumpAndSettle();
      expect(find.text('冷启动自动静默追更'), findsOneWidget);
      expect(find.text('仅 Wi-Fi 自动预缓最新 3 章'), findsOneWidget);
      expect(find.text('上次自动追更：尚未检查'), findsOneWidget);

      await tapCentered(find.byKey(const Key('auto_update_interval_12h')));
      expect(await db.getPreference(kPrefAutoUpdateIntervalHours), '12');

      await tapCentered(find.bySemanticsLabel('冷启动自动静默追更'));
      expect(await db.getPreference(kPrefAutoUpdateEnabled), 'false');

      await tapCentered(find.bySemanticsLabel('仅 Wi-Fi 自动预缓最新 3 章'));
      expect(await db.getPreference(kPrefAutoPrecacheWifiOnly), 'false');

      await tapCentered(find.byKey(const Key('settings_auto_update_run_now_btn')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('上次自动追更：刚刚'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('点击「累计阅读」跳转 /stats 渲染真实阅读数据、点击榜单直达阅读器与冷启动安全销毁', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('yuewei_m7_stats_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);

      await tester.runAsync(() async {
        await db.upsertBook(BooksCompanion.insert(
          id: 'stats_book_1', title: '雪中悍刀行', cleanTitle: '雪中悍刀行', author: const Value('烽火戏诸侯'),
          sourceId: kLocalBookSourceId, bookUrl: '', totalChapters: const Value(1),
          isInShelf: const Value(true), updatedAt: DateTime.now(),
        ));
        await db.replaceBookChapters('stats_book_1', [
          ChaptersCompanion.insert(
            bookId: 'stats_book_1', chapterIndex: 0, title: '第一章 小二上酒', url: 'local://0',
            isCached: const Value(true),
          ),
        ]);
        await fileStore.writeChapter('stats_book_1', 0, '\u3000\u3000北凉甲天下。');
        await db.recordReadingSeconds('stats_book_1', 1800);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore)],
          child: const YueweiApp(enableAutoUpdate: false),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_stats_entry_card')));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(find.byType(ReadingStatsPage), findsOneWidget);
      expect(find.text('心流阅读洞察'), findsOneWidget);
      expect(find.text('30 分钟'), findsOneWidget);

      await tester.drag(
        find.descendant(of: find.byType(ReadingStatsPage), matching: find.byType(ListView)),
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      expect(find.text('雪中悍刀行'), findsOneWidget);

      await tester.tap(find.text('雪中悍刀行'));
      for (var i = 0; i < 40 && find.byType(ReaderPagerViews).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore)],
          child: const YueweiApp(),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
