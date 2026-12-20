import 'dart:io';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/domain/chinese_variant_converter.dart';
import 'package:yuewei_reader/features/reader/domain/purge_rule_engine.dart';
import 'package:yuewei_reader/features/reader/domain/purge_rule_models.dart';
import 'package:yuewei_reader/features/reader/engine/content_pipeline.dart';
import 'package:yuewei_reader/features/reader/engine/page_models.dart';
import 'package:yuewei_reader/features/reader/engine/reader_page_slot.dart';
import 'package:yuewei_reader/features/reader/engine/typography_engine.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_continuous_scroll_view.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_in_book_search_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_page.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_pager_views.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_scroll_chrome.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_session_controller.dart';

Future<void> _pumpUntil(WidgetTester tester, bool Function() cond) async {
  for (var i = 0; i < 40 && !cond(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('yuewei_inbook_scroll_');
    db = AppDatabase(NativeDatabase.memory());
    fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Widget wrapSoftApp(Widget child) => MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
        home: Scaffold(body: child),
      );

  test('InBookSearchEngine 冷缓存空格召回、İ 变长偏移、伪/真图片令牌与进度去重截断', () async {
    const pipeline = ContentPipeline();
    const chapters = [
      Chapter(bookId: 'edge_b', chapterIndex: 0, title: '第一章 İTest 青萍', url: 'local://0', isCached: true, cachedBytes: 100),
    ];
    final rawParas = [
      '\u3000\u3000你好 ，世界！hello   world。',
      '[[yw_img:star.png|0x0|伪星图]]',
      '[[yw_img:valid.png|240x160|星图]]',
      '\u3000\u3000İTest末尾出现传说中的星盘密匙。',
    ];
    await fileStore.writeChapter('edge_b', 0, pipeline.serializeParagraphs(rawParas));

    // 1. 原文模式可召回被 parseCachedText 规整空格后的文本
    expect((await InBookSearchEngine.search(bookId: 'edge_b', chapters: chapters, query: '你好，世界', fileStore: fileStore)).length, 1);
    expect((await InBookSearchEngine.search(bookId: 'edge_b', chapters: chapters, query: 'hello world', fileStore: fileStore)).length, 1);

    // 2. 伪图片令牌（0x0）可见可搜且与净化引擎口径一致，合法图片令牌跳过不搜
    expect((await InBookSearchEngine.search(bookId: 'edge_b', chapters: chapters, query: '伪星图', fileStore: fileStore)).length, 1);
    expect(await InBookSearchEngine.search(bookId: 'edge_b', chapters: chapters, query: 'valid.png', fileStore: fileStore), isEmpty);
    expect(PurgeRuleEngine.isImageTokenParagraph('[[yw_img:star.png|0x0|伪星图]]'), isFalse);
    expect(PurgeRuleEngine.isImageTokenParagraph('[[yw_img:valid.png|240x160|星图]]'), isTrue);

    // 3. 含 İ 变长字符的标题与正文命中后无 RangeError，且 charOffset 与排版引擎完全对齐
    final titleHits = await InBookSearchEngine.search(bookId: 'edge_b', chapters: chapters, query: '青萍', fileStore: fileStore);
    expect(titleHits.single.snippet.substring(titleHits.single.matchStartInSnippet, titleHits.single.matchStartInSnippet + titleHits.single.matchLength), '青萍');

    const rules = [
      PurgeRule(id: 'r0', name: '去世界', pattern: '.*hello.*', replacement: '', isRegex: true, isEnabled: true, updatedAt: 1),
    ];
    final bodyHits = await InBookSearchEngine.search(
      bookId: 'edge_b', chapters: chapters, query: '星盘密匙', fileStore: fileStore,
      purgeRules: rules, chineseVariant: ChineseVariantMode.traditional,
    );
    expect(bodyHits.length, 1);
    final hit = bodyHits.single;
    expect(hit.snippet.substring(hit.matchStartInSnippet, hit.matchStartInSnippet + hit.matchLength), '星盤密匙');
    final parsedParas = pipeline.parseCachedText((await fileStore.readChapter('edge_b', 0))!);
    final transformed = ChineseVariantConverter.convertParagraphs(
      PurgeRuleEngine.apply(parsedParas, rules, bookId: 'edge_b'),
      ChineseVariantMode.traditional,
    );
    const engine = TypographyEngine();
    final pages = engine.paginate(
      paragraphs: transformed, chapterTitle: '第一章 İTest 青萍',
      config: const TypographyConfig(fontSize: 20.0, viewportWidth: 320.0, viewportHeight: 500.0),
    );
    expect(pages[engine.findPageByCharOffset(pages, hit.charOffset)].lines.map((l) => l.text).join(), contains('密匙'));

    // 4. 分批进度去重（20 章不重复）& maxResults 提前截断上报实际已扫数
    final ch20 = List<Chapter>.generate(25, (i) => Chapter(bookId: 'batch_b', chapterIndex: i, title: '第${i + 1}章 密匙', url: 'l://$i', isCached: true, cachedBytes: 10));
    final reportsFull = <int>[];
    await InBookSearchEngine.search(
      bookId: 'batch_b', chapters: ch20.sublist(0, 20), query: '密匙',
      fileStore: fileStore, onProgress: (n, _) => reportsFull.add(n),
    );
    expect(reportsFull, [20]);

    final reportsCap = <int>[];
    final capped = await InBookSearchEngine.search(
      bookId: 'batch_b', chapters: ch20, query: '密匙', maxResults: 3, batchSize: 20,
      fileStore: fileStore, onProgress: (n, _) => reportsCap.add(n),
    );
    expect(capped.length, 3);
    expect(reportsCap, [3]);
  });

  testWidgets('ReaderInBookSearchSheet loadPurgeRules 与 loadChineseVariant 首次抛错不固化缓存，二次搜索恢复', (tester) async {
    const pipeline = ContentPipeline();
    const ch = [Chapter(bookId: 'retry_b', chapterIndex: 0, title: '第一章', url: 'l://0', isCached: true, cachedBytes: 50)];
    await tester.runAsync(() => fileStore.writeChapter('retry_b', 0, pipeline.serializeParagraphs(['\u3000\u3000广告行星盘链接', '\u3000\u3000正文星盘遗迹'])));

    var purgeCalls = 0;
    var variantCalls = 0;
    await tester.pumpWidget(wrapSoftApp(Builder(builder: (ctx) => ElevatedButton(
      onPressed: () => ReaderInBookSearchSheet.show(
        ctx, bookId: 'retry_b', chapters: ch, fileStore: fileStore, isLocalBook: true,
        loadPurgeRules: () async {
          purgeCalls++;
          if (purgeCalls == 1) throw StateError('db busy');
          return const [PurgeRule(id: 'r', name: '去广告', pattern: '.*广告行.*', replacement: '', isRegex: true, isEnabled: true, updatedAt: 1)];
        },
        loadChineseVariant: () async {
          variantCalls++;
          if (variantCalls == 1) throw StateError('pref busy');
          return ChineseVariantMode.traditional;
        },
        onSelectHit: (_, _) async {},
      ),
      child: const Text('开搜'),
    ))));

    await tester.tap(find.text('开搜'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '星盘');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => find.textContaining('共找到 2 条').evaluate().isNotEmpty);
    expect(find.textContaining('广告行'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '星盘遗迹');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => find.textContaining('共找到 1 条').evaluate().isNotEmpty);
    expect((purgeCalls, variantCalls), (2, 2));
    expect(find.textContaining('星盤遺跡'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('ReaderPage 连续滚动同章/非连续键跳转、initState 保留命令与双页/loading 守卫', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 1. ReaderContinuousScrollView.initState 保留非首块目标命令
    final blocks = [
      ChapterBlock(chapterIndex: 0, chapterTitle: '第一章', paragraphs: List.generate(12, (i) => '\u3000\u3000一章$i段夜色微凉。')),
      ChapterBlock(chapterIndex: 1, chapterTitle: '第二章 起点', paragraphs: List.generate(30, (i) => '\u3000\u3000二章$i段星火璀璨映长空。')),
    ];
    await tester.pumpWidget(wrapSoftApp(ReaderContinuousScrollView(
      blocks: blocks, bookTitle: '书', initialCharOffset: 0,
      scrollJumpCommand: const ScrollJumpCommand(token: 3, chapterIndex: 1, charOffset: 0),
      config: const TypographyConfig(viewportWidth: 390, viewportHeight: 700),
      theme: ReaderPaperTheme.porcelainWhite,
      hasPrevChapter: false, hasNextChapter: false,
      onNeedAppendNextChapter: () {}, onRequestPrevChapter: () {}, onTapCenterMenu: () {},
      onScrollChapterProgress: (_, _) {},
    )));
    await tester.pumpAndSettle();
    expect(tester.widget<ReaderScrollTopHeader>(find.byType(ReaderScrollTopHeader)).chapterTitle, '第二章 起点');

    // 2. ReaderPage 非连续 chapterIndex + 连续滚动同章 & 跨章跳转 + Scaffold.resizeToAvoidBottomInset == false
    const sparseKeys = [10, 25, 40];
    await tester.runAsync(() async {
      await db.setPreference('reader_turn_mode', PageTurnMode.scroll.name);
      await db.upsertBook(BooksCompanion.insert(
        id: 'sparse_b', title: '稀疏章号测试', cleanTitle: '稀疏章号测试',
        sourceId: kLocalBookSourceId, bookUrl: 'local://sparse_b', totalChapters: const Value(3),
        isInShelf: const Value(true), updatedAt: DateTime.now(),
      ));
      const pipeline = ContentPipeline();
      final rows = <ChaptersCompanion>[];
      for (var i = 0; i < 3; i++) {
        final k = sparseKeys[i];
        rows.add(ChaptersCompanion.insert(bookId: 'sparse_b', chapterIndex: k, title: '第${i + 1}章 键$k', url: 'l://$i', isCached: const Value(true)));
        await fileStore.writeChapter('sparse_b', k, pipeline.serializeParagraphs(
          List.generate(12, (p) => '\u3000\u3000键$k第${p + 1}段：青萍风起，目标密钥$k在此。'),
        ));
      }
      await db.replaceBookChapters('sparse_b', rows);
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore)],
      child: MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
        home: const ReaderPage(bookId: 'sparse_b', initialChapterIndex: 0),
      ),
    ));
    await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
    await tester.pumpAndSettle();

    expect(tester.widget<Scaffold>(find.byType(Scaffold)).resizeToAvoidBottomInset, isFalse);

    // 目录跳至 chapterIndex=40 (数组下标 2)
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle();
    await tester.tap(find.text('目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第3章 键40'));
    await _pumpUntil(
      tester,
      () => find.byType(ReaderScrollTopHeader).evaluate().isNotEmpty &&
          tester.widget<ReaderScrollTopHeader>(find.byType(ReaderScrollTopHeader)).chapterTitle == '第3章 键40',
    );
    await tester.pumpAndSettle();

    // 书内搜索跳至 chapterIndex=25 (数组下标 1, charOffset > 0)
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '密钥25');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => find.text('正文').evaluate().isNotEmpty);
    await tester.tap(find.text('正文').first);
    await _pumpUntil(
      tester,
      () => find.byType(ReaderScrollTopHeader).evaluate().isNotEmpty &&
          tester.widget<ReaderScrollTopHeader>(find.byType(ReaderScrollTopHeader)).chapterTitle == '第2章 键25',
    );
    await tester.pumpAndSettle();

    // 同章内再点书内搜索跳至首段偏移（sameChapterInBlocks == true 路径）
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '键25第1段');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => find.text('正文').evaluate().isNotEmpty);
    await tester.tap(find.text('正文').first);
    await tester.pumpAndSettle();
    final scrollPos = tester.state<ScrollableState>(
      find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)),
    ).position.pixels;
    expect(scrollPos, lessThan(200.0));

    // 非连续 chapterIndex 下添加第 2 章书签 -> 目录切至第 3 章 -> 点书签精准回跳第 2 章
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加书签'));
    await _pumpUntil(tester, () => find.byTooltip('移除书签').evaluate().isNotEmpty);
    await tester.tap(find.text('目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第3章 键40'));
    await _pumpUntil(
      tester,
      () => find.byType(ReaderScrollTopHeader).evaluate().isNotEmpty &&
          tester.widget<ReaderScrollTopHeader>(find.byType(ReaderScrollTopHeader)).chapterTitle == '第3章 键40',
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle();
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('键25第1段'));
    await _pumpUntil(
      tester,
      () => find.byType(ReaderScrollTopHeader).evaluate().isNotEmpty &&
          tester.widget<ReaderScrollTopHeader>(find.byType(ReaderScrollTopHeader)).chapterTitle == '第2章 键25',
    );
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 80));
  });

  testWidgets('ReaderSessionController handleScrollChapterProgress loading 守卫与双页偶数规范化', (tester) async {
    late ReaderSessionController ctrl;
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore)],
      child: MaterialApp(home: Consumer(builder: (ctx, ref, _) {
        ctrl = ReaderSessionController(bookId: 'dual_b', ref: ref, db: db);
        return const SizedBox.shrink();
      })),
    ));
    await tester.runAsync(() async {
      await db.upsertBook(BooksCompanion.insert(
        id: 'dual_b', title: '双页测试', cleanTitle: '双页测试',
        sourceId: kLocalBookSourceId, bookUrl: 'l://dual', totalChapters: const Value(2), updatedAt: DateTime.now(),
      ));
      await db.replaceBookChapters('dual_b', [
        ChaptersCompanion.insert(bookId: 'dual_b', chapterIndex: 0, title: '第一章', url: 'l://0', isCached: const Value(true)),
        ChaptersCompanion.insert(bookId: 'dual_b', chapterIndex: 1, title: '第二章', url: 'l://1', isCached: const Value(true)),
      ]);
      const p = ContentPipeline();
      final longParas = List.generate(12, (i) => '\u3000\u3000第$i段长文测试双页分页对齐规范。');
      await fileStore.writeChapter('dual_b', 0, p.serializeParagraphs(longParas));
      await fileStore.writeChapter('dual_b', 1, p.serializeParagraphs(longParas));

      await ctrl.bootstrap(0);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      ctrl.syncForBuild(const TypographyConfig(fontSize: 20, viewportWidth: 320, viewportHeight: 360), PageTurnMode.slide, isDualPage: true);
      ctrl.handleScrollChapterProgress(0, 60);
      expect(ctrl.pageIndex.isEven, isTrue);

      ctrl.loading = true;
      ctrl.handleScrollChapterProgress(1, 30);
      expect(ctrl.chapterIndex, 0);
      ctrl.dispose();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
  });
}
