import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/storage/chapter_asset_store.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/domain/chinese_variant_converter.dart';
import 'package:yuewei_reader/features/reader/domain/purge_rule_models.dart';
import 'package:yuewei_reader/features/reader/engine/chapter_media_protocol.dart';
import 'package:yuewei_reader/features/reader/engine/page_models.dart';
import 'package:yuewei_reader/features/reader/engine/reader_image_layout.dart';
import 'package:yuewei_reader/features/reader/engine/reader_page_slot.dart';
import 'package:yuewei_reader/features/reader/engine/reader_scroll_layout.dart';
import 'package:yuewei_reader/features/reader/engine/typography_engine.dart';
import 'package:yuewei_reader/features/reader/presentation/dual_page_painter.dart';
import 'package:yuewei_reader/features/reader/presentation/page_painter.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_image_cache.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_image_viewer_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_page.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_pager_views.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_purge_rules_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_settings_provider.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_text_hit_tester.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_typography_sheet.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';
import 'package:yuewei_reader/features/tts/tts_background_chapter_loader.dart';
import 'package:yuewei_reader/features/tts/tts_models.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

Future<Uint8List> _createValidPngBytes(int w, int h, Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = color);
  final pic = recorder.endRecording();
  final image = await pic.toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  pic.dispose();
  return data!.buffer.asUint8List();
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() cond, {int maxRounds = 80}) async {
  for (var i = 0; i < maxRounds && !cond(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('yuewei_m8_render_');
    db = AppDatabase(NativeDatabase.memory());
    fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_hostChannel, (call) async {
      if (call.method == 'getHostCapabilities') return {'platform': 'android', 'supportsVolumeKeyPaging': true};
      return true;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_hostChannel, null);
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  List<Override> overrides() => [
        appDatabaseProvider.overrideWithValue(db),
        chapterFileStoreProvider.overrideWithValue(fileStore),
        sourceRepositoryProvider.overrideWithValue(SourceRepository(db: db, httpClient: AppHttpClient())),
        crawlerServiceProvider.overrideWithValue(SourceCrawlerService(httpClient: AppHttpClient())),
      ];

  group('M8 图文混排排版与滚动高度测量', () {
    test('分页遇大图余高不足时整图推至下一页不腰斩，且限制 <= 0.78*contentHeight', () {
      const cfg = TypographyConfig(fontSize: 19.0, viewportWidth: 380.0, viewportHeight: 620.0);
      final imgToken = formatImageToken(assetName: 'tall_cover.png', width: 1200, height: 2400, alt: '灯塔插画');
      final paras = [
        '\u3000\u3000${'海风吹拂着港口的木质栈桥，灯塔的光束扫过夜色。' * 10}',
        imgToken,
        '\u3000\u3000船帆渐渐升起，远航正式开启。',
      ];
      final pages = const TypographyEngine().paginate(paragraphs: paras, chapterTitle: '第一章 图文出海', config: cfg);
      expect(pages.length, greaterThanOrEqualTo(2));

      final imgLine = pages.expand((p) => p.lines).singleWhere((l) => l.isImage);
      expect(imgLine.imageToken?.assetName, 'tall_cover.png');
      expect(imgLine.blockHeight, lessThanOrEqualTo(cfg.contentHeight * 0.78 + 0.01));
      expect(pages.first.lines.any((l) => l.isImage), isFalse);
      expect(pages[1].lines.first.isImage, isTrue);

      final imgOffset = paras[0].length + 1 + 2;
      expect(const TypographyEngine().findPageByCharOffset(pages, imgOffset), 1);

      final layout = ReaderScrollLayout.measureChapter(
        block: ChapterBlock(chapterIndex: 0, chapterTitle: '第一章', paragraphs: paras),
        config: cfg, showDivider: false,
      );
      final expectedImgSize = ReaderImageLayout.measureImageSize(imgLine.imageToken!, cfg);
      expect(layout.itemExtents[1], closeTo(expectedImgSize.height + cfg.paragraphGap, 0.01));
    });
  });

  group('M8 ReaderImageCache、PagePainter 渲染与全屏 InteractiveViewer', () {
    testWidgets('ReaderImageCache LRU<=16、版本号刷新矢量缓存、无图占位与点击弹全屏缩放', (tester) async {
      final pngBytes = await tester.runAsync(() => _createValidPngBytes(120, 80, Colors.teal));
      await tester.runAsync(() async {
        for (var i = 0; i < 18; i++) {
          await fileStore.writeBookAsset('b_img', 'pic_$i.png', pngBytes!);
        }
      });

      var decodedCallbacks = 0;
      final imgCache = ReaderImageCache(fileStore: fileStore, onImageDecoded: () => decodedCallbacks++);
      for (var i = 0; i < 18; i++) {
        expect(await tester.runAsync(() => imgCache.loadImage('b_img', 'pic_$i.png')), isNotNull);
      }
      expect((imgCache.version, decodedCallbacks, imgCache.snapshot.length), (18, 18, 16));
      expect(imgCache.getImage('b_img', 'pic_0.png'), isNull);
      expect(imgCache.getImage('b_img', 'pic_17.png'), isNotNull);
      expect(await tester.runAsync(() => imgCache.loadImage('b_img', 'missing.png')), isNull);

      const cfg = TypographyConfig(viewportWidth: 380.0, viewportHeight: 720.0);
      final imgPara = formatImageToken(assetName: 'pic_17.png', width: 120, height: 80, alt: '海港');
      final pages = const TypographyEngine().paginate(
        paragraphs: [imgPara, '\u3000\u3000图后正文。'], chapterTitle: '插画测试', config: cfg,
      );
      final slot0 = PageRenderItem(
        chapterIndex: 0, chapterTitle: '插画测试', page: pages.first,
        totalPagesInChapter: pages.length, bookTitle: '图文书', imageCacheVersion: 0,
      );
      final slot1 = PageRenderItem(
        chapterIndex: 0, chapterTitle: '插画测试', page: pages.first,
        totalPagesInChapter: pages.length, bookTitle: '图文书', imageCacheVersion: imgCache.version,
      );
      expect(slot0.cacheKey, isNot(slot1.cacheKey));
      expect(slot0 == slot1, isFalse);

      final picCache = DualPagePictureCache();
      final pEmpty = picCache.obtain(slot0, cfg, ReaderPaperTheme.porcelainWhite, const Size(380, 720));
      final pLoaded = picCache.obtain(
        slot1, cfg, ReaderPaperTheme.porcelainWhite, const Size(380, 720),
        resolvedImages: imgCache.snapshot, bookId: 'b_img', imageCacheVersion: imgCache.version,
      );
      expect(identical(pEmpty, pLoaded), isFalse);
      picCache.clear();

      final imgLine = pages.first.lines.firstWhere((l) => l.isImage);
      final imgRect = ReaderImageLayout.resolveLineImageRect(
        line: imgLine, originX: cfg.horizontalPadding,
        topY: cfg.topPadding + TypographyEngine.measureHeadingHeight('插画测试', cfg), config: cfg,
      );
      final hitToken = ReaderTextHitTester.hitTestPageImage(item: slot1, config: cfg, localPos: imgRect.center);
      expect(hitToken?.assetName, 'pic_17.png');
      expect(ReaderTextHitTester.hitTestPageOffset(item: slot1, config: cfg, localPos: imgRect.center), isNull);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(children: [
              SizedBox(
                width: 380, height: 340,
                child: CustomPaint(
                  painter: PagePainter(
                    page: pages.first, totalPages: pages.length, chapterTitle: '插画测试',
                    bookTitle: '图文书', config: cfg, theme: ReaderPaperTheme.warmParchment,
                    resolvedImages: imgCache.snapshot, bookId: 'b_img',
                  ),
                ),
              ),
              SizedBox(
                width: 788, height: 340,
                child: CustomPaint(
                  painter: DualPagePainter(
                    leftPage: pages.first, totalPages: pages.length, chapterTitle: '双页插画',
                    bookTitle: '图文书', config: cfg, theme: ReaderPaperTheme.oledInk,
                    spineWidth: 28.0, resolvedImages: const {}, bookId: 'b_img',
                  ),
                ),
              ),
            ]),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);

      ReaderImageViewerSheet.show(
        tester.element(find.byType(Scaffold)),
        bookId: 'b_img', token: hitToken!, fileStore: fileStore,
        predecodedImage: imgCache.getImage('b_img', 'pic_17.png'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reader_image_interactive_viewer')), findsOneWidget);
      expect(find.textContaining('海港'), findsOneWidget);
      await tester.tap(find.byKey(const Key('reader_image_viewer_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reader_image_interactive_viewer')), findsNothing);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ReaderScrollImageTile(
            bookId: 'b_img', token: hitToken, displaySize: const Size(120, 80),
            theme: ReaderPaperTheme.porcelainWhite, fileStore: fileStore,
            onTap: () => ReaderImageViewerSheet.show(
              tester.element(find.byType(ReaderScrollImageTile)),
              bookId: 'b_img', token: hitToken, fileStore: fileStore,
            ),
          ),
        ),
      ));
      await _pumpUntil(tester, () => find.byType(Image).evaluate().isNotEmpty);
      await tester.tap(find.byType(ReaderScrollImageTile));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reader_image_interactive_viewer')), findsOneWidget);
      await tester.tap(find.byKey(const Key('reader_image_viewer_close')));
      await tester.pumpAndSettle();
      imgCache.dispose();
    });
  });

  group('M8 TTS 跳过图片、简繁实时切换、净化弹窗校验与无损加载', () {
    test('TtsTextChunker 自动跳过 [[yw_img:...]] 且 TtsBackgroundChapterLoader 非破坏性净化与转繁', () async {
      final imgLine = formatImageToken(assetName: 'a.png', width: 200, height: 150, alt: '风景');
      final tradImgLine = formatImageToken(assetName: 'a.png', width: 200, height: 150, alt: '風景');
      expect(TtsTextChunker.cleanParagraph(imgLine), isEmpty);
      final paras = [imgLine, '\u3000\u3000后来云海散去。求推荐票！'];
      expect((TtsTextChunker.findNextNonEmpty(paras, 0), TtsTextChunker.findPrevNonEmpty(paras, 0)), (1, null));

      await db.upsertBook(BooksCompanion.insert(
        id: 'b_tts_m8', title: '测试书', cleanTitle: '测试书',
        sourceId: kLocalBookSourceId, bookUrl: 'local://b_tts_m8', updatedAt: DateTime.now(),
      ));
      await db.replaceBookChapters('b_tts_m8', [
        ChaptersCompanion.insert(bookId: 'b_tts_m8', chapterIndex: 0, title: '第一章', url: 'local://0', isCached: const Value(true)),
      ]);
      final rawCached = '${paras[0]}\n${paras[1]}';
      await fileStore.writeChapter('b_tts_m8', 0, rawCached);
      await db.setPreference(kPrefChineseVariantMode, ChineseVariantMode.traditional.name);
      final voteRule = PurgeRulePresets.defaults(updatedAt: 100).first.copyWith(isEnabled: true);
      await db.setPreference('reader_purge_rules_v1', encodePurgeRulesJson([voteRule]));

      final bgLoader = TtsBackgroundChapterLoader(
        db: db, fileStore: fileStore,
        sourceRepo: SourceRepository(db: db, httpClient: AppHttpClient()),
        crawler: SourceCrawlerService(httpClient: AppHttpClient()),
      );
      final payload = await bgLoader.loadChapter(bookId: 'b_tts_m8', targetChapterIndex: 0);
      expect(payload?.paragraphs, [tradImgLine, '\u3000\u3000後來雲海散去。']);
      expect(await fileStore.readChapter('b_tts_m8', 0), rawCached);
    });

    testWidgets('ReaderPage 切换简繁与净化规则弹窗：非法正则拦截、内置模板生效且原缓存零污染', (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const rawText = '\u3000\u3000后山云海沉默着。\n\u3000\u3000求推荐票！[作者PS广告]';
      await tester.runAsync(() async {
        await db.upsertBook(BooksCompanion.insert(
          id: 'b_reader_m8', title: '云海行', cleanTitle: '云海行',
          sourceId: kLocalBookSourceId, bookUrl: 'local://b_reader_m8',
          isInShelf: const Value(true), updatedAt: DateTime.now(),
        ));
        await db.replaceBookChapters('b_reader_m8', [
          ChaptersCompanion.insert(bookId: 'b_reader_m8', chapterIndex: 0, title: '第一章 启程', url: 'local://0', isCached: const Value(true)),
        ]);
        await fileStore.writeChapter('b_reader_m8', 0, rawText);
      });

      late WidgetRef capturedRef;
      await tester.pumpWidget(ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
          home: Consumer(builder: (context, ref, _) {
            capturedRef = ref;
            return const ReaderPage(bookId: 'b_reader_m8', bookTitle: '云海行');
          }),
        ),
      ));

      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
      expect(tester.widget<ReaderPagerViews>(find.byType(ReaderPagerViews)).currentItem.page.lines.map((l) => l.text).join(), contains('后山云海沉默着'));

      ReaderTypographySheet.show(tester.element(find.byType(ReaderPagerViews)), bookId: 'b_reader_m8', bookTitle: '云海行');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('typo_variant_traditional')));
      await tester.tap(find.byKey(const Key('typo_variant_traditional')));
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty &&
          tester.widget<ReaderPagerViews>(find.byType(ReaderPagerViews)).currentItem.page.lines.map((l) => l.text).join().contains('後山雲海'));
      expect(capturedRef.read(readerSettingsProvider).chineseVariant, ChineseVariantMode.traditional);

      await tester.ensureVisible(find.byKey(const Key('typo_purge_rules_entry_row')));
      await tester.tap(find.byKey(const Key('typo_purge_rules_entry_row')));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPurgeRulesSheet), findsOneWidget);

      await tester.tap(find.byKey(const Key('purge_toggle_${PurgeRulePresets.presetVoteTailId}')));
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty &&
          !tester.widget<ReaderPagerViews>(find.byType(ReaderPagerViews)).currentItem.page.lines.map((l) => l.text).join().contains('推薦票'));

      await tester.tap(find.byKey(const Key('purge_add_rule_button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('purge_rule_name_field')), '坏正则');
      await tester.enterText(find.byKey(const Key('purge_rule_pattern_field')), '[unclosed');
      await tester.tap(find.byKey(const Key('purge_rule_regex_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('purge_rule_save_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('purge_rule_error_text')), findsOneWidget);

      await tester.tap(find.byKey(const Key('purge_rule_regex_switch')));
      await tester.enterText(find.byKey(const Key('purge_rule_name_field')), '去PS广告');
      await tester.enterText(find.byKey(const Key('purge_rule_pattern_field')), '[作者PS广告]');
      await tester.tap(find.byKey(const Key('purge_rule_save_button')));
      await _pumpUntil(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty &&
          !tester.widget<ReaderPagerViews>(find.byType(ReaderPagerViews)).currentItem.page.lines.map((l) => l.text).join().contains('作者PS'));

      final rendered = tester.widget<ReaderPagerViews>(find.byType(ReaderPagerViews)).currentItem.page.lines.map((l) => l.text).join();
      expect(rendered, contains('後山雲海'));
      expect(rendered, isNot(contains('作者PS')));
      expect(await tester.runAsync(() => fileStore.readChapter('b_reader_m8', 0)), rawText);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}
