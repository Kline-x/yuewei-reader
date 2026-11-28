import 'dart:io';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/app/router.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/engine/content_pipeline.dart';
import 'package:yuewei_reader/features/reader/engine/page_models.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_body_view.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_page.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_pager_views.dart';
import 'package:yuewei_reader/features/stats/presentation/reading_stats_page.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

Future<void> _waitFor(WidgetTester tester, bool Function() predicate) async {
  for (var i = 0; i < 100 && !predicate(); i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  HostBridge.instance;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_hostChannel, (call) async {
      return switch (call.method) {
        'getHostCapabilities' => {
            'platform': 'android',
            'supportsVolumeKeyPaging': true,
            'versionName': '1.1.0',
            'versionCode': 4,
          },
        'setVolumeKeyIntercept' || 'keepScreenOn' || 'ttsStop' => true,
        _ => null,
      };
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_hostChannel, null));

  group('M7 /stats 离架书籍拦截与阅读器错误态适配测试', () {
    testWidgets('【P2-1a】/stats 点击已移出书架「未知书籍」或非在架书拦截跳转并提示，在架书正常打开',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('yuewei_m7_stats_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = ChapterFileStore(rootDirProvider: () async => tempDir);

      await tester.runAsync(() async {
        await db.upsertBook(BooksCompanion.insert(
          id: 'book_live',
          title: '雪中剑来',
          cleanTitle: '雪中剑来',
          sourceId: kLocalBookSourceId,
          bookUrl: 'local://live',
          totalChapters: const Value(1),
          isInShelf: const Value(true),
          updatedAt: DateTime.now(),
        ));
        await db.replaceBookChapters('book_live', [
          ChaptersCompanion.insert(
            bookId: 'book_live',
            chapterIndex: 0,
            title: '第一章',
            url: 'local://0',
            isCached: const Value(true),
          ),
        ]);
        await store.writeChapter(
          'book_live',
          0,
          const ContentPipeline().serializeParagraphs(['第一行正文。']),
        );
        await db.upsertBook(BooksCompanion.insert(
          id: 'book_removed',
          title: '旧梦已离架',
          cleanTitle: '旧梦已离架',
          sourceId: kLocalBookSourceId,
          bookUrl: 'local://removed',
          isInShelf: const Value(false),
          updatedAt: DateTime.now(),
        ));
        await db.recordReadingSeconds('book_purged', 3600);
        await db.recordReadingSeconds('book_removed', 1800);
        await db.recordReadingSeconds('book_live', 900);
      });

      late GoRouter router;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            chapterFileStoreProvider.overrideWithValue(store),
          ],
          child: Consumer(builder: (context, ref, _) {
            router = ref.watch(appRouterProvider);
            return MaterialApp.router(
              theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
              routerConfig: router,
            );
          }),
        ),
      );
      await tester.pumpAndSettle();

      router.push('/stats');
      await tester.pumpAndSettle();
      expect(find.byType(ReadingStatsPage), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('未知书籍'), findsOneWidget);
      expect(find.text('旧梦已离架'), findsOneWidget);

      await tester.tap(find.text('未知书籍'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('该书已移出书架，仅保留历史阅读时长'), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
      expect(find.byType(ReaderPage), findsNothing);
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(find.text('旧梦已离架'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('该书已移出书架，仅保留历史阅读时长'), findsOneWidget);
      expect(find.byType(ReaderPage), findsNothing);
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(find.text('雪中剑来'));
      await _waitFor(tester, () => find.byType(ReaderPage).evaluate().isNotEmpty);
      expect(find.byType(ReaderPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('【P2-1b】阅读器错误态补安全区返回按钮且前景对比度严格跟随阅读纸色', (tester) async {
      for (final pair in [
        (sysDark: true, paper: ReaderPaperTheme.porcelainWhite),
        (sysDark: false, paper: ReaderPaperTheme.oledInk),
      ]) {
        var backTapped = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: pair.sysDark).toThemeData(),
            home: Scaffold(
              body: ReaderBodyView(
                pagerKey: GlobalKey<ReaderPagerViewsState>(),
                loading: false,
                errorMsg: '测试网络错误详情',
                menuVisible: false,
                turnMode: PageTurnMode.slide,
                initialCharOffset: 0,
                paper: pair.paper,
                config: const TypographyConfig(viewportWidth: 360, viewportHeight: 680),
                topSafe: 24.0,
                botSafe: 16.0,
                currentItem: null,
                prevItem: null,
                nextItem: null,
                scrollBlocks: const [],
                chapterIndex: 0,
                totalChapters: 0,
                chapterTitles: const [],
                bookTitle: '测试',
                chapterTitle: '测试',
                inShelf: true,
                onRetry: () {},
                onToggleMenu: () {},
                onCommitNext: () {},
                onCommitPrev: () {},
                onNeedAppendNextChapter: () {},
                onRequestPrevChapter: () {},
                onScrollChapterProgress: (_, _) {},
                onBack: () => backTapped = true,
                onToggleBookmark: () {},
                onOpenSource: () {},
                onAddToShelf: () {},
                onOpenDownload: () {},
                onJumpChapter: (_) {},
                onOpenCatalog: () {},
                onOpenBookmarks: () {},
                onOpenSearch: () {},
                onToggleDark: () {},
                onOpenTypography: () {},
              ),
            ),
          ),
        );
        await tester.pump();

        final titleText = tester.widget<Text>(find.text('章节加载失败'));
        final descText = tester.widget<Text>(find.text('测试网络错误详情'));
        final backIcon = tester.widget<Icon>(find.byIcon(Icons.arrow_back_ios_new_rounded));
        expect(titleText.style?.color, pair.paper.textColor);
        expect(descText.style?.color, pair.paper.secondaryText);
        expect(backIcon.color, pair.paper.textColor);
        expect(SoftTokens.contrastRatio(pair.paper.textColor, pair.paper.background), greaterThanOrEqualTo(7.0));
        expect(SoftTokens.contrastRatio(pair.paper.secondaryText, pair.paper.background), greaterThanOrEqualTo(4.0));

        await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
        await tester.pump();
        expect(backTapped, isTrue);
      }

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: true).toThemeData(),
            home: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Navigator.of(ctx).push(
                  MaterialPageRoute<void>(builder: (_) => const ReaderPage(bookId: 'missing_id')),
                ),
                child: const Text('跳阅读器'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('跳阅读器'));
      await _waitFor(tester, () => find.text('章节加载失败').evaluate().isNotEmpty);
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pumpAndSettle();
      expect(find.text('跳阅读器'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
