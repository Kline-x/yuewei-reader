import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/app/router.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/reading_stats_dao.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/engine/content_pipeline.dart';
import 'package:yuewei_reader/features/reader/presentation/quote_card_preview_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/quote_card_template.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_page.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_pager_views.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_purge_rules_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_selection_overlay.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_typography_sheet.dart';
import 'package:yuewei_reader/features/settings/presentation/settings_page.dart';
import 'package:yuewei_reader/features/shelf/presentation/shelf_page.dart';
import 'package:yuewei_reader/features/stats/presentation/all_notes_page.dart';
import 'package:yuewei_reader/features/stats/presentation/reading_stats_page.dart';
import 'package:yuewei_reader/features/sync/webdav_auto_sync_scheduler.dart';
import 'package:yuewei_reader/features/sync/webdav_sync_client.dart';
import 'package:yuewei_reader/main.dart';

Future<void> _pumpUntil(WidgetTester tester, bool Function() cond, {int maxSteps = 60}) async {
  for (var i = 0; i < maxSteps && !cond(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
}

class _FakeWebdavAdapter implements HttpClientAdapter {
  final Map<String, String> remoteFiles = {};
  int putCount = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async {
    final bb = BytesBuilder(copy: false);
    if (stream != null) await for (final chunk in stream) { bb.add(chunk); }
    if (options.method == 'MKCOL') return ResponseBody.fromString('', 201);
    if (options.method == 'PUT') {
      putCount++;
      remoteFiles[options.uri.path] = utf8.decode(bb.takeBytes());
      return ResponseBody.fromString('', 201, headers: {'etag': ['"e$putCount"']});
    }
    if (options.method == 'GET') {
      final body = remoteFiles[options.uri.path];
      if (body == null) return ResponseBody.fromString('', 404);
      return ResponseBody.fromBytes(utf8.encode(body), 200, headers: {'etag': ['"e$putCount"']});
    }
    return ResponseBody.fromString('', 404);
  }

  @override
  void close({bool force = false}) {}
}

class _SpyWebdavScheduler extends WebdavAutoSyncScheduler {
  _SpyWebdavScheduler({required super.db, required super.codec, required super.clientFactory})
      : super(
          isWifiNetwork: () async => true,
          coldStartDelay: const Duration(milliseconds: 40),
          readerExitDebounce: const Duration(milliseconds: 40),
        );

  int coldStartCalls = 0;
  int readerExitCalls = 0;

  @override
  void scheduleColdStartSync({VoidCallback? onCompleted}) {
    coldStartCalls++;
    super.scheduleColdStartSync(onCompleted: onCompleted);
  }

  @override
  void notifyReaderExited({VoidCallback? onCompleted}) {
    readerExitCalls++;
    super.notifyReaderExited(onCompleted: onCompleted);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('yuewei_m8_wiring_');
    db = AppDatabase(NativeDatabase.memory());
    fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> seedBook({
    required String id,
    required String title,
    String author = '测试作者',
    bool isInShelf = true,
    List<String> ch0 = const ['\u3000\u3000古塔钟声在微凉的清晨缓缓荡开，青石阶上落满银杏叶。'],
    List<String>? ch1,
  }) async {
    const pipeline = ContentPipeline();
    await db.upsertBook(BooksCompanion.insert(
      id: id, title: title, cleanTitle: title, author: Value(author),
      sourceId: kLocalBookSourceId, bookUrl: 'local://$id', totalChapters: Value(ch1 == null ? 1 : 2),
      isInShelf: Value(isInShelf), updatedAt: DateTime.now(),
    ));
    await db.replaceBookChapters(id, [
      ChaptersCompanion.insert(bookId: id, chapterIndex: 0, title: '第一章 初见', url: 'local://0', isCached: const Value(true)),
      if (ch1 != null)
        ChaptersCompanion.insert(bookId: id, chapterIndex: 1, title: '第二章 归途', url: 'local://1', isCached: const Value(true)),
    ]);
    await fileStore.writeChapter(id, 0, pipeline.serializeParagraphs(ch0));
    if (ch1 != null) await fileStore.writeChapter(id, 1, pipeline.serializeParagraphs(ch1));
  }

  Future<GoRouter> mountRouter(WidgetTester tester, {List<Override> extra = const []}) async {
    late GoRouter router;
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore), ...extra],
      child: Consumer(builder: (context, ref, _) {
        router = ref.watch(appRouterProvider);
        return MaterialApp.router(
          theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
          routerConfig: router,
        );
      }),
    ));
    await tester.pumpAndSettle();
    return router;
  }

  group('M8 全局路由、上下文透传与自动同步生命周期总装验证', () {
    testWidgets('设置页与 /stats 跳转 /notes：离架拦截与在架跳转阅读器精确章节及偏移', (tester) async {
      await tester.runAsync(() async {
        await seedBook(
          id: 'live_note_book', title: '在架笔记书', author: '苏轼',
          ch1: ['\u3000\u3000第一段微风拂过湖面，水面泛起层层涟漪。', '\u3000\u3000第二段远山如黛，晚霞映红了半边天。'],
        );
        await seedBook(id: 'gone_note_book', title: '离架旧书', author: '佚名', isInShelf: false);
        await db.upsertAnnotation(
          id: 'ann_gone', bookId: 'gone_note_book', chapterIndex: 0, chapterTitle: '第一章 初见',
          startOffset: 2, endOffset: 10, quote: '离架摘录片段', note: '已离架批注',
        );
        await db.upsertAnnotation(
          id: 'ann_live', bookId: 'live_note_book', chapterIndex: 1, chapterTitle: '第二章 归途',
          startOffset: 26, endOffset: 38, quote: '远山如黛，晚霞映红', note: '跳转二章指定偏移',
        );
        await db.recordReadingSeconds('live_note_book', 120);
      });

      final router = await mountRouter(tester);
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_notes_entry_card')));
      await _pumpUntil(tester, () => find.byType(AllNotesPage).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('离架摘录片段'), findsOneWidget);

      await tester.tap(find.text('离架摘录片段'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('该书已移出书架，仅保留历史笔记内容'), findsOneWidget);
      expect(find.byType(ReaderPage), findsNothing);
      await tester.pump(const Duration(seconds: 3));

      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_stats_entry_card')));
      await _pumpUntil(tester, () => find.byType(ReadingStatsPage).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部笔记'));
      await _pumpUntil(tester, () => find.byType(AllNotesPage).evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      await tester.tap(find.text('远山如黛，晚霞映红'));
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsOneWidget);
      final pager = tester.widget<ReaderPagerViews>(find.byType(ReaderPagerViews));
      expect((pager.currentItem.chapterIndex, pager.initialCharOffset), (1, 26));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('阅读器书摘图上下文透传、排版单书净化透传与书架更换封面入口接线', (tester) async {
      await tester.runAsync(() async {
        await seedBook(id: 'wire_ctx_book', title: '沧海行', author: '林深');
        await db.setPreference('reader_font_family', 'M8TestFont');
      });

      await mountRouter(tester);
      expect(find.byType(ShelfPage), findsOneWidget);
      await tester.tap(find.byTooltip('书籍操作'));
      await tester.pumpAndSettle();
      expect(find.text('更换封面'), findsOneWidget);
      Navigator.of(tester.element(find.text('更换封面'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('沧海行').last);
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      final pagerBox = tester.getRect(find.byType(ReaderPagerViews));
      final textTarget = Offset(pagerBox.left + 80.0, pagerBox.top + 145.0);
      await tester.longPressAt(textTarget);
      await tester.pump();
      final overlay = tester.widget<ReaderSelectionOverlay>(find.byType(ReaderSelectionOverlay));
      expect((overlay.bookTitle, overlay.bookAuthor, overlay.fontFamily), ('沧海行', '林深', 'M8TestFont'));

      await tester.tap(find.text('书摘图'));
      await tester.pumpAndSettle();
      final cardA = tester.widget<QuoteCardCanvas>(find.byType(QuoteCardCanvas));
      expect((cardA.bookTitle, cardA.bookAuthor, cardA.fontFamily), ('沧海行', '林深', 'M8TestFont'));
      Navigator.of(tester.element(find.byType(QuoteCardPreviewSheet))).pop();
      await tester.pumpAndSettle();

      await tester.longPressAt(textTarget);
      await tester.pump();
      await tester.tap(find.byTooltip('绯红划线'));
      await _pumpUntil(tester, () => find.byType(ReaderSelectionOverlay).evaluate().isEmpty);
      await tester.tapAt(textTarget);
      await tester.pumpAndSettle();
      await tester.tap(find.text('生成书摘图'));
      await tester.pumpAndSettle();
      final cardB = tester.widget<QuoteCardCanvas>(find.byType(QuoteCardCanvas));
      expect((cardB.bookTitle, cardB.bookAuthor, cardB.fontFamily), ('沧海行', '林深', 'M8TestFont'));
      Navigator.of(tester.element(find.byType(QuoteCardPreviewSheet))).pop();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('划线与批注'))).pop();
      await tester.pumpAndSettle();

      await tester.tapAt(pagerBox.center);
      await tester.pumpAndSettle();
      await tester.tap(find.text('排版'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderTypographySheet), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('typo_purge_rules_entry_row')));
      await tester.tap(find.byKey(const Key('typo_purge_rules_entry_row')));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPurgeRulesSheet), findsOneWidget);
      await tester.tap(find.byKey(const Key('purge_add_rule_button')));
      await tester.pumpAndSettle();
      expect(find.text('仅本书'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('WebDAV 自动同步生命周期：YueweiApp 冷启与 ReaderPage 退页防抖安全调度', (tester) async {
      final adapter = _FakeWebdavAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      late _SpyWebdavScheduler spy;

      final webdavOverride = webdavAutoSyncSchedulerProvider.overrideWith((ref) {
        spy = _SpyWebdavScheduler(
          db: db,
          codec: ref.watch(backupSnapshotCodecProvider),
          clientFactory: (cfg) => WebdavSyncClient(config: cfg, dio: dio),
        );
        ref.onDispose(spy.dispose);
        return spy;
      });

      await tester.runAsync(() => seedBook(id: 'sync_book', title: '云同步之书'));

      // 1. YueweiApp 冷启动调度并安全销毁无 pending timer
      await tester.pumpWidget(ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore), webdavOverride],
        child: const YueweiApp(enableAutoUpdate: false, enableWebdavAutoSync: true),
      ));
      await tester.pump();
      expect(spy.coldStartCalls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));

      // 2. 未启用自动同步时进出 ReaderPage：不调用 notifyReaderExited，零悬挂 Timer
      final router = await mountRouter(tester, extra: [webdavOverride]);
      router.push('/reader/sync_book');
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
      router.pop();
      await tester.pumpAndSettle();
      expect(spy.readerExitCalls, 0);

      // 3. 开启自动同步与 WebDAV 配置后，进出 ReaderPage 保存会话并触发退页上传
      await tester.runAsync(() async {
        await WebdavSyncClient.saveConfig(db, const WebdavConfig(url: 'https://dav.test/root', username: 'u', password: 'p'));
        await db.setPreference(kPrefWebdavAutoSyncEnabled, 'true', touchSyncTimestamp: false);
      });
      final container = ProviderScope.containerOf(tester.element(find.byType(ShelfPage)));
      await tester.runAsync(() => container.read(webdavAutoSyncControllerProvider.notifier).reloadFromDb());

      router.push('/reader/sync_book');
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
      router.pop();
      await tester.pumpAndSettle();
      expect(spy.readerExitCalls, 1);

      await _pumpUntil(tester, () => adapter.putCount >= 1);
      expect(adapter.putCount, 1);
      expect((await tester.runAsync(() => db.getAllReadingSessionSamples()))!.isNotEmpty, isTrue);

      // 4. 开启态下整树直接销毁（含 ProviderScope 与 ReaderPage）不抛异常、无 pending timer
      router.push('/reader/sync_book');
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
    });
  });
}
