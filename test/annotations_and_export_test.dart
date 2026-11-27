import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/domain/annotation_markdown_exporter.dart';
import 'package:yuewei_reader/features/reader/domain/annotation_styles.dart';
import 'package:yuewei_reader/features/reader/engine/content_pipeline.dart';
import 'package:yuewei_reader/features/reader/engine/page_models.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_annotation_controller.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_bookmark_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_page.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_pager_views.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_selection_overlay.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_settings_provider.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() predicate, {int maxSteps = 120}) async {
  for (var i = 0; i < maxSteps && !predicate(); i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('yuewei_ann_test_');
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

  group('AnnotationMarkdownExporter 结构化分组与格式校验', () {
    test('按章号与段内起点排序分组、输出引用/样式/批注且过滤软删记录', () {
      final exportNow = DateTime(2026, 11, 27, 21, 15);
      expect(
        AnnotationMarkdownExporter.buildFileName('山海/漫记:2026?', now: exportNow),
        '山海_漫记_2026__读书笔记_20261127.md',
      );
      final t0 = DateTime(2026, 11, 20, 9, 30).millisecondsSinceEpoch;
      final list = [
        Annotation(
          id: 'a2', bookId: 'b1', chapterIndex: 2, chapterTitle: '第三章 远洋',
          startOffset: 30, endOffset: 45, quote: '星辰落入深海。\n船帆满载风霜。',
          note: '跨段意象极佳', colorKey: 'indigo', styleKey: 'wavy', createdAt: t0, updatedAt: t0, isDeleted: false,
        ),
        Annotation(
          id: 'a1_b', bookId: 'b1', chapterIndex: 0, chapterTitle: '第一章 启航',
          startOffset: 50, endOffset: 60, quote: '后段摘录',
          note: '', colorKey: 'jade', styleKey: 'underline', createdAt: t0, updatedAt: t0, isDeleted: false,
        ),
        Annotation(
          id: 'a1_a', bookId: 'b1', chapterIndex: 0, chapterTitle: '第一章 启航',
          startOffset: 10, endOffset: 25, quote: '先段摘录',
          note: '开篇点题', colorKey: 'amber', styleKey: 'highlight', createdAt: t0, updatedAt: t0, isDeleted: false,
        ),
        Annotation(
          id: 'del', bookId: 'b1', chapterIndex: 1, chapterTitle: '第二章',
          startOffset: 0, endOffset: 5, quote: '已删除不该出现',
          note: '', colorKey: 'crimson', styleKey: 'highlight', createdAt: t0, updatedAt: t0, isDeleted: true,
        ),
      ];

      final md = AnnotationMarkdownExporter.export('山海漫记', '林默', list, now: exportNow);
      expect(md, contains('# 《山海漫记》读书笔记'));
      expect(md, contains('- 作者：林默'));
      expect(md, contains('- 导出时间：2026-11-27 21:15'));
      expect(md, contains('- 划线批注：共 3 条'));
      expect(md, isNot(contains('已删除不该出现')));
      expect(md, contains('> 星辰落入深海。\n> 船帆满载风霜。'));
      expect(md, contains('靛青 · 波浪'));
      expect(md, contains('- **批注**：跨段意象极佳'));

      final idxCh1 = md.indexOf('## 第一章 启航');
      final idxCh3 = md.indexOf('## 第三章 远洋');
      final idxFirst = md.indexOf('> 先段摘录');
      final idxSecond = md.indexOf('> 后段摘录');
      expect(idxCh1, greaterThan(0));
      expect(idxCh3, greaterThan(idxCh1));
      expect(idxFirst, greaterThan(idxCh1));
      expect(idxSecond, greaterThan(idxFirst));
      expect(idxCh3, greaterThan(idxSecond));
    });
  });

  group('ReaderAnnotationController 选区边界控制与数据库持久化', () {
    test('智能选词、手柄左右微调防交叉与保存/软删闭环', () async {
      final ctrl = ReaderAnnotationController(db: db, bookId: 'b_ctrl');
      addTearDown(ctrl.dispose);

      const paras = ['\u3000\u3000山谷间的云雾缓缓散开，钟声悠长。'];
      final ok = ctrl.startSelection(
        chapterIndex: 1, chapterTitle: '第二章 云谷', paragraphs: paras, anchorOffset: 2,
        computeRects: (_, _) => const [Rect.fromLTWH(20, 100, 40, 22)],
      );
      expect(ok, isTrue);
      expect(ctrl.isOverlayActive, isTrue);
      expect(ctrl.selection!.quote, '山谷');

      ctrl.updateSelectionEnd(candidateEnd: 9, paragraphs: paras, computeRects: (_, _) => const [Rect.fromLTWH(20, 100, 140, 22)]);
      expect(ctrl.selection!.quote, '山谷间的云雾缓');

      ctrl.updateSelectionStart(candidateStart: 20, paragraphs: paras, computeRects: (_, _) => const [Rect.fromLTWH(140, 100, 20, 22)]);
      expect(ctrl.selection!.startOffset, 8);
      expect(ctrl.selection!.quote, '缓');

      ctrl.setActiveStyle(AnnotationStyle.wavy);
      final saved = await ctrl.saveCurrentSelection(note: '意境深远', color: AnnotationColor.crimson);
      expect(saved, isNotNull);
      expect(ctrl.hasSelection, isFalse);
      expect(ctrl.isOverlayActive, isFalse);

      final persisted = await db.getBookAnnotations('b_ctrl');
      expect((persisted.single.colorKey, persisted.single.styleKey, persisted.single.note), ('crimson', 'wavy', '意境深远'));

      await db.softDeleteAnnotation(saved!.id);
      expect(await db.getBookAnnotations('b_ctrl'), isEmpty);
    });
  });

  group('双页签「书签 | 划线笔记」抽屉与 Markdown 导出 UI 测试', () {
    testWidgets('页签切换、计数显示、点击跳转、软删除及导出 Markdown 调用', (tester) async {
      await db.upsertBook(BooksCompanion.insert(
        id: 'b_sheet', title: '沧海夜航', cleanTitle: '沧海夜航', author: const Value('沈浪'),
        sourceId: kLocalBookSourceId, bookUrl: 'local://b_sheet', updatedAt: DateTime.now(),
      ));
      await db.upsertAnnotation(
        bookId: 'b_sheet', chapterIndex: 3, chapterTitle: '第四章 夜航灯塔',
        startOffset: 88, endOffset: 102, quote: '灯塔的光束刺破浓雾',
        note: '全书伏笔', colorKey: 'jade', styleKey: 'underline',
      );

      (int, int)? jumped;
      String? exportedFile, exportedContent;
      await tester.pumpWidget(wrapSoftApp(Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () => ReaderBookmarkSheet.show(
            ctx, db: db, bookId: 'b_sheet', currentChapterIndex: 0, bookTitle: '沧海夜航', bookAuthor: '沈浪',
            onSelectBookmark: (c, o) async => jumped = (c, o),
            onExportMarkdown: ({required fileName, required content}) async {
              exportedFile = fileName;
              exportedContent = content;
              return '/tmp/$fileName';
            },
          ),
          child: const Text('打开抽屉'),
        ),
      )));

      await tester.tap(find.text('打开抽屉'));
      await tester.pumpAndSettle();
      expect(find.text('书签 (0)'), findsOneWidget);
      expect(find.text('划线笔记 (1)'), findsOneWidget);

      await tester.tap(find.text('划线笔记 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('灯塔的光束刺破浓雾'), findsOneWidget);
      expect(find.text('全书伏笔'), findsOneWidget);
      expect(find.text('青翠绿 · 直线'), findsOneWidget);

      await tester.tap(find.text('导出'));
      await _waitFor(tester, () => exportedFile != null);
      expect(exportedFile, endsWith('.md'));
      expect(exportedContent, contains('# 《沧海夜航》读书笔记'));
      expect(exportedContent, contains('## 第四章 夜航灯塔'));
      expect(exportedContent, contains('> 灯塔的光束刺破浓雾'));

      await tester.tap(find.text('灯塔的光束刺破浓雾'));
      await tester.pumpAndSettle();
      expect(jumped, (3, 88));
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('ReaderPage 正文长按选词、音量键保护与短按批注编辑 E2E 测试', () {
    testWidgets('分页长按选词、拖手柄扩选、暂停音量键、一键高亮、短按软删与滚动写批注', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final interceptCalls = <bool>[];
        const hostChannel = MethodChannel('com.kline.yuewei/host_bridge');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(hostChannel, (call) async {
          if (call.method == 'getHostCapabilities') {
            return {'platform': 'android', 'supportsVolumeKeyPaging': true, 'versionName': '1.1.0', 'versionCode': 2};
          }
          if (call.method == 'setVolumeKeyIntercept') {
            interceptCalls.add((call.arguments as Map)['enabled'] as bool);
            return true;
          }
          return true;
        });
        addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(hostChannel, null));

        const pipeline = ContentPipeline();
        await tester.runAsync(() async {
          await db.upsertBook(BooksCompanion.insert(
            id: 'local_ann', title: '青萍纪', cleanTitle: '青萍纪', author: const Value('苏轼'),
            sourceId: kLocalBookSourceId, bookUrl: 'local://local_ann', isInShelf: const Value(true), updatedAt: DateTime.now(),
          ));
          await db.replaceBookChapters('local_ann', [
            ChaptersCompanion.insert(bookId: 'local_ann', chapterIndex: 0, title: '第一章 风起', url: 'local://0', isCached: const Value(true)),
          ]);
          await fileStore.writeChapter('local_ann', 0, pipeline.serializeParagraphs(['\u3000\u3000古塔钟声在微凉的清晨缓缓荡开，青石阶上落满银杏叶。']));
        });

        await tester.pumpWidget(ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore)],
          child: MaterialApp(theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(), home: const ReaderPage(bookId: 'local_ann')),
        ));
        await _waitFor(tester, () => find.byType(ReaderPagerViews).evaluate().isNotEmpty);
        expect(find.byType(ReaderPagerViews), findsOneWidget);
        await tester.pump();
        expect(interceptCalls, contains(true));

        final pagerBox = tester.getRect(find.byType(ReaderPagerViews));
        final textTarget = Offset(pagerBox.left + 80.0, pagerBox.top + 145.0);
        await tester.longPressAt(textTarget);
        await tester.pump();

        expect(find.byType(ReaderSelectionOverlay), findsOneWidget);
        expect(interceptCalls.last, isFalse);

        // 拖动右手柄向右扩展选区字符数
        final overlayBefore = tester.widget<ReaderSelectionOverlay>(find.byType(ReaderSelectionOverlay));
        final initialLen = overlayBefore.selection.quote.length;
        final rightAnchor = overlayBefore.selection.endHandleAnchor!;
        await tester.dragFrom(Offset(rightAnchor.dx + 8.0, rightAnchor.dy + 12.0), const Offset(56.0, 0.0));
        await tester.pump();
        final overlayAfter = tester.widget<ReaderSelectionOverlay>(find.byType(ReaderSelectionOverlay));
        expect(overlayAfter.selection.quote.length, greaterThan(initialLen));

        await tester.tap(find.text('波浪'));
        await tester.pump();
        await tester.tap(find.byTooltip('绯红划线'));
        await _waitFor(tester, () => find.byType(ReaderSelectionOverlay).evaluate().isEmpty);

        final savedList = await tester.runAsync(() => db.getBookAnnotations('local_ann')) ?? const [];
        expect(savedList, hasLength(1));
        expect((savedList.single.colorKey, savedList.single.styleKey), ('crimson', 'wavy'));
        expect(interceptCalls.last, isTrue);

        await tester.tapAt(textTarget);
        await tester.pumpAndSettle();
        expect(find.text('划线与批注'), findsOneWidget);
        await tester.tap(find.text('删除划线'));
        await _waitFor(tester, () => find.text('划线与批注').evaluate().isEmpty);
        expect(await tester.runAsync(() => db.getBookAnnotations('local_ann')), isEmpty);

        final container = ProviderScope.containerOf(tester.element(find.byType(ReaderPage)));
        await tester.runAsync(() => container.read(readerSettingsProvider.notifier).setTurnMode(PageTurnMode.scroll));
        await tester.pumpAndSettle();

        await tester.longPressAt(textTarget);
        await tester.pump();
        expect(find.byType(ReaderSelectionOverlay), findsOneWidget);

        await tester.tap(find.text('写批注'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '滚屏模式测试心得');
        await tester.tap(find.text('保存批注'));
        await _waitFor(tester, () => find.byType(ReaderSelectionOverlay).evaluate().isEmpty);

        final scrollSaved = await tester.runAsync(() => db.getBookAnnotations('local_ann')) ?? const [];
        expect(scrollSaved, hasLength(1));
        expect(scrollSaved.single.note, '滚屏模式测试心得');
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
