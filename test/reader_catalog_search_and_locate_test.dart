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
import 'package:yuewei_reader/features/reader/domain/catalog_search_helper.dart';
import 'package:yuewei_reader/features/reader/domain/catalog_text_normalizer.dart';
import 'package:yuewei_reader/features/reader/engine/content_pipeline.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_catalog_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_page.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_pager_views.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrapPhoneApp(
    Widget child, {
    double textScale = 1.0,
    EdgeInsets viewInsets = EdgeInsets.zero,
  }) =>
      MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
        builder: (ctx, c) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(
            textScaler: TextScaler.linear(textScale),
            viewInsets: viewInsets,
          ),
          child: c!,
        ),
        home: Scaffold(resizeToAvoidBottomInset: false, body: child),
      );

  List<Chapter> buildSampleChapters(int count, {bool sparseKeys = false}) =>
      List<Chapter>.generate(count, (i) {
        final n = i + 1;
        final title = switch (n) {
          12 => '序幕 风起',
          123 => '第一百二十三章 剑气纵横',
          124 => '第 124 章 夜渡寒江',
          _ => '第$n章 长风破浪',
        };
        return Chapter(
          bookId: 'cat_b',
          chapterIndex: sparseKeys ? i * 2 + 10 : i,
          title: title,
          url: 'local://$i',
          isCached: i % 3 == 0,
          cachedBytes: 120,
        );
      });

  test('CatalogTextNormalizer 中文数字状态机严格边界与坐标防御', () {
    expect(CatalogSearchHelper.parseChineseNumber('零'), 0);
    expect(CatalogSearchHelper.parseChineseNumber('〇'), 0);
    expect(CatalogSearchHelper.parseChineseNumber('壹佰貳拾參'), 123);
    expect(CatalogSearchHelper.parseChineseNumber('一万零五百'), 10500);
    expect(CatalogSearchHelper.parseChineseNumber('一万零二十'), 10020);
    expect(CatalogSearchHelper.parseChineseNumber('十万'), 100000);
    expect(CatalogSearchHelper.parseChineseNumber('二十五'), 25);
    expect(CatalogSearchHelper.parseChineseNumber('二〇二五'), 2025);

    for (final invalid in [
      '一万一万', '两万三万', '一千一零五', '一万二零三', '一零五十', '二〇万',
      '一万零', '一百零', '十零', '一百零零五', '零十', '一零十', '一百零十',
      '一百五', '一千二', '一万二', '千万', '一二百', '九九九九九九九九九',
    ]) {
      expect(CatalogSearchHelper.parseChineseNumber(invalid), isNull, reason: 'invalid=$invalid');
    }

    const mapped = CatalogMappedText('ab', [0, 1], [1, 2]);
    expect(mapped.spanFor('', 0, 1), isNull);
    expect(mapped.spanFor('a', 1, 2), isNull);
    expect(mapped.spanFor('ab', 0, 5), isNull);

    final reps = [const SpanReplacement(1, 2, 'X'), const SpanReplacement(0, 1, 'Y')];
    final snapshot = List<SpanReplacement>.of(reps);
    final applied = CatalogTextNormalizer.applyReplacements(mapped, reps);
    expect(applied.text, 'YX');
    expect(reps, snapshot);
  });

  test('CatalogSearchHelper 多章号优先级、空格/NBSP/前导零、代理对与徽章口径', () {
    const chapters = [
      Chapter(bookId: 'b', chapterIndex: 100, title: '序幕 风起', url: 'u0', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 101, title: '第100章 重回第10章那夜', url: 'u1', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 102, title: '第 一 百 二 十 三 章 剑气', url: 'u2', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 103, title: '第\u00A012\u00A0章 夜行', url: 'u3', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 104, title: '第015章 破局', url: 'u4', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 105, title: '第8章 🔥决战时刻', url: 'u5', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 106, title: '第9章 İTest星盘', url: 'u6', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 107, title: '第5章 两人同行', url: 'u7', isCached: false, cachedBytes: 0),
      Chapter(bookId: 'b', chapterIndex: 108, title: '12 序幕', url: 'u8', isCached: false, cachedBytes: 0),
    ];
    final index = CatalogSearchHelper.buildIndex(chapters);

    // 1. displayOrder 徽章一致（序幕 displayOrder=1, chapterIndex=100；搜 1 命中序幕且不按 101 误中）
    final h1 = CatalogSearchHelper.filter(index, query: '1', descending: false);
    expect((h1.first.chapter.chapterIndex, h1.first.matchedByOrder), (100, true));
    expect(CatalogSearchHelper.filter(index, query: '101', descending: false), isEmpty);

    // 2. 多章号：第一个主章号 第100章 占领 Tier 0；搜 10 不应将 第100章 误置于 Tier 0
    final h100 = CatalogSearchHelper.filter(index, query: '100', descending: false);
    expect((h100.single.chapter.chapterIndex, h100.single.tier), (101, 0));
    final h10 = CatalogSearchHelper.filter(index, query: '10', descending: false);
    expect(h10.single.tier, 1);

    // 3. 空格拆开中文数字、NBSP、前导零均命中并精确高亮原串
    final h123 = CatalogSearchHelper.filter(index, query: '123', descending: false);
    expect(h123.single.chapter.chapterIndex, 102);
    expect(chapters[2].title.substring(h123.single.titleHighlight!.start, h123.single.titleHighlight!.end), '一 百 二 十 三');

    final h12 = CatalogSearchHelper.filter(index, query: '12', descending: false);
    expect((h12.first.chapter.chapterIndex, h12.first.tier), (103, 0));

    final h15 = CatalogSearchHelper.filter(index, query: '第15章 破局', descending: false);
    expect(h15.single.chapter.chapterIndex, 104);
    expect(chapters[4].title.substring(h15.single.titleHighlight!.start, h15.single.titleHighlight!.end), '第015章 破局');

    // 4. Emoji 代理对与变长字符 İ 不截断越界
    final hEmoji = CatalogSearchHelper.filter(index, query: '🔥决战', descending: false);
    expect(chapters[5].title.substring(hEmoji.single.titleHighlight!.start, hEmoji.single.titleHighlight!.end), '🔥决战');

    final hVar = CatalogSearchHelper.filter(index, query: '星盘', descending: false);
    expect(chapters[6].title.substring(hVar.single.titleHighlight!.start, hVar.single.titleHighlight!.end), '星盘');

    // 5. 不误伤“两人同行” & 查询侧前导零（'0012 序幕' -> '12 序幕'）
    expect(CatalogSearchHelper.filter(index, query: '2', descending: false).any((m) => m.chapter.chapterIndex == 107), isFalse);
    expect(CatalogSearchHelper.filter(index, query: '0012 序幕', descending: false).single.chapter.chapterIndex, 108);
  });

  testWidgets('ReaderCatalogSheet 0章/不足一屏/空列表重建/高缩放与非连续 chapterIndex 倒序精准定位', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // A. 0 章与不足一屏（3 章）安全居中兜底
    await tester.pumpWidget(wrapPhoneApp(
      Builder(
        builder: (ctx) => Column(children: [
          ElevatedButton(
            onPressed: () => ReaderCatalogSheet.show(ctx, chapters: const [], currentChapterIndex: 0, onSelectChapter: (_) {}),
            child: const Text('开空目录'),
          ),
          ElevatedButton(
            onPressed: () => ReaderCatalogSheet.show(ctx, chapters: buildSampleChapters(3), currentChapterIndex: 1, onSelectChapter: (_) {}),
            child: const Text('开短目录'),
          ),
        ]),
      ),
    ));
    await tester.tap(find.text('开空目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('定位当前章'));
    await tester.pumpAndSettle();
    expect(find.text('未匹配到相关章节'), findsOneWidget);
    Navigator.of(tester.element(find.text('全书目录'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('开短目录'));
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable))).position.pixels,
      0.0,
    );
    Navigator.of(tester.element(find.text('全书目录'))).pop();
    await tester.pumpAndSettle();

    // B. 1200 章非连续 chapterIndex + 高字体缩放 1.8 无溢流
    final chapters = buildSampleChapters(1200, sparseKeys: true);
    final targetKey = chapters[799].chapterIndex;
    int? pickedKey;
    await tester.pumpWidget(wrapPhoneApp(
      textScale: 1.8,
      Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () => ReaderCatalogSheet.show(
            ctx, chapters: chapters, currentChapterIndex: targetKey, onSelectChapter: (k) => pickedKey = k,
          ),
          child: const Text('开大目录'),
        ),
      ),
    ));
    await tester.tap(find.text('开大目录'));
    await tester.pumpAndSettle();

    final listScrollFinder = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable));
    var pos = tester.state<ScrollableState>(listScrollFinder).position;
    final expectedAsc = (799 * ReaderCatalogSheet.rowExtent -
            (pos.viewportDimension - ReaderCatalogSheet.rowExtent) / 2.0)
        .clamp(0.0, pos.maxScrollExtent);
    expect((pos.pixels - expectedAsc).abs(), lessThan(1.0));

    // C. 无匹配卸载 ListView 后点「定位当前章」成功重建居中
    await tester.enterText(find.byType(TextField), '不存在的章节关键词XYZ');
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsNothing);
    await tester.tap(find.byTooltip('定位当前章'));
    await tester.pumpAndSettle();
    expect(find.text('第800章 长风破浪'), findsOneWidget);

    // D. 无匹配卸载后点「清空」重建居中
    await tester.enterText(find.byType(TextField), '不存在的章节关键词XYZ');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();
    expect(find.text('第800章 长风破浪'), findsOneWidget);

    // E. 过滤结果包含当前章（搜 '长风'）时从顶部超长距离定位当前章
    await tester.enterText(find.byType(TextField), '长风');
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(listScrollFinder).position.pixels, 0.0);
    await tester.tap(find.byTooltip('定位当前章'));
    await tester.pumpAndSettle();
    expect(find.text('第800章 长风破浪'), findsOneWidget);
    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();

    // F. 切为倒序并校验精确像素位置（1200 - 1 - 799 = 400）
    await tester.tap(find.byTooltip('切为倒序'));
    await tester.pumpAndSettle();
    pos = tester.state<ScrollableState>(listScrollFinder).position;
    final expectedDesc = (400 * ReaderCatalogSheet.rowExtent -
            (pos.viewportDimension - ReaderCatalogSheet.rowExtent) / 2.0)
        .clamp(0.0, pos.maxScrollExtent);
    expect((pos.pixels - expectedDesc).abs(), lessThan(1.0));

    // G. 选章返回真实非连续 chapterIndex
    await tester.enterText(find.byType(TextField), '123');
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('剑气纵横'));
    await tester.pumpAndSettle();
    expect(pickedKey, chapters[122].chapterIndex);
  });

  testWidgets('ReaderCatalogSheet 软键盘收起 (viewInsets 300 -> 0) 后按全高重新精确居中', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final chapters = buildSampleChapters(600);
    final insetNotifier = ValueNotifier<EdgeInsets>(EdgeInsets.zero);
    addTearDown(insetNotifier.dispose);

    await tester.pumpWidget(ValueListenableBuilder<EdgeInsets>(
      valueListenable: insetNotifier,
      builder: (_, insets, _) => wrapPhoneApp(
        viewInsets: insets,
        Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => ReaderCatalogSheet.show(ctx, chapters: chapters, currentChapterIndex: 350, onSelectChapter: (_) {}),
            child: const Text('开目录'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('开目录'));
    await tester.pumpAndSettle();

    // 模拟软键盘弹起 (bottom = 300) 并输入过滤
    insetNotifier.value = const EdgeInsets.only(bottom: 300);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '10');
    await tester.pumpAndSettle();

    // 键盘打开态点击「定位当前章」，随后模拟软键盘收起 (bottom = 0)
    await tester.tap(find.byTooltip('定位当前章'));
    await tester.pump();
    insetNotifier.value = EdgeInsets.zero;
    await tester.pumpAndSettle();

    final listScrollFinder = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable));
    final pos = tester.state<ScrollableState>(listScrollFinder).position;
    final expectedFullHeightOffset = (350 * ReaderCatalogSheet.rowExtent -
            (pos.viewportDimension - ReaderCatalogSheet.rowExtent) / 2.0)
        .clamp(0.0, pos.maxScrollExtent);
    expect((pos.pixels - expectedFullHeightOffset).abs(), lessThan(1.0));
  });

  testWidgets('ReaderPage 菜单展开态：maybePop 仅收起菜单，点击顶栏返回按钮直接退出阅读页', (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final tempDir = await tester.runAsync(() => Directory.systemTemp.createTemp('yuewei_back_'));
    final db = AppDatabase(NativeDatabase.memory());
    final fileStore = ChapterFileStore(rootDirProvider: () async => tempDir!);
    await tester.runAsync(() async {
      await db.upsertBook(BooksCompanion.insert(
        id: 'back_b', title: '返回测试', cleanTitle: '返回测试',
        sourceId: kLocalBookSourceId, bookUrl: 'l://back', totalChapters: const Value(1), updatedAt: DateTime.now(),
      ));
      await db.replaceBookChapters('back_b', [
        ChaptersCompanion.insert(bookId: 'back_b', chapterIndex: 0, title: '第一章', url: 'l://0', isCached: const Value(true)),
      ]);
      await fileStore.writeChapter('back_b', 0, const ContentPipeline().serializeParagraphs(['\u3000\u3000正文内容。']));
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore)],
      child: MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
        home: Scaffold(body: Builder(builder: (ctx) => ElevatedButton(
          onPressed: () => Navigator.of(ctx).push(MaterialPageRoute(builder: (_) => const ReaderPage(bookId: 'back_b'))),
          child: const Text('进入阅读'),
        ))),
      ),
    ));
    await tester.tap(find.text('进入阅读'));
    for (var i = 0; i < 40 && find.byType(ReaderPagerViews).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();

    // 1. 唤出菜单 -> maybePop（系统返回键）仅收起菜单，仍停留在阅读页
    await tester.tapAt(const Offset(400, 300));
    await tester.pumpAndSettle();
    expect(find.text('目录'), findsOneWidget);
    await Navigator.of(tester.element(find.byType(ReaderPage))).maybePop();
    await tester.pumpAndSettle();
    expect(find.text('目录'), findsNothing);
    expect(find.byType(ReaderPage), findsOneWidget);

    // 2. 再次唤出菜单 -> 点击顶栏返回箭头直接退出阅读页回到父页面
    await tester.tapAt(const Offset(400, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(ReaderPage), findsNothing);
    expect(find.text('进入阅读'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await db.close();
      if (await tempDir!.exists()) await tempDir.delete(recursive: true);
    });
  });
}
