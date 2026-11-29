import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';
import 'package:yuewei_reader/design_system/tokens/soft_metrics.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/domain/annotation_markdown_exporter.dart';
import 'package:yuewei_reader/features/reader/domain/annotation_styles.dart';
import 'package:yuewei_reader/features/reader/engine/page_models.dart';
import 'package:yuewei_reader/features/reader/presentation/quote_card_preview_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/quote_card_template.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_annotation_controller.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_annotation_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_selection_overlay.dart';
import 'package:yuewei_reader/features/settings/presentation/settings_sections.dart';
import 'package:yuewei_reader/features/stats/presentation/all_notes_page.dart';
import 'package:yuewei_reader/features/stats/presentation/reading_stats_page.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

Future<void> _waitFor(WidgetTester tester, bool Function() predicate, {int maxSteps = 100}) async {
  for (var i = 0; i < maxSteps && !predicate(); i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  HostBridge.instance;

  Widget wrapSoft(Widget child, {bool isDark = false}) => MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: isDark).toThemeData(),
        home: Scaffold(body: child),
      );

  group('M8 书摘卡片模板渲染、PNG 导出分享与阅读器接线测试', () {
    test('buildQuoteCardFileName 安全清理非法文件名字符并按日期命名', () {
      final now = DateTime(2026, 11, 28, 18, 0);
      expect(buildQuoteCardFileName('雪中/悍刀行:2026?', now: now), '雪中_悍刀行_2026__书摘_20261128.png');
      expect(buildQuoteCardFileName('   ', now: now), '阅微_书摘_20261128.png');
    });

    testWidgets('4 款卡片模板切换、字体继承、批注/日期显隐与 HostBridge 导出分享透传', (tester) async {
      final channelCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_hostChannel, (call) async {
        channelCalls.add(call);
        if (call.method == 'exportBinaryFile') return '/storage/emulated/0/Pictures/quote.png';
        if (call.method == 'shareBinaryFile') return true;
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_hostChannel, null));

      final fakePng = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      double? capturedRatio;

      await tester.pumpWidget(wrapSoft(Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () => QuoteCardPreviewSheet.show(
            ctx,
            quote: '北凉三千里，山河如旧。',
            note: '开篇气象恢弘',
            bookTitle: '雪中悍刀行',
            bookAuthor: '烽火戏诸侯',
            fontFamily: 'YueweiFont_Test',
            nowOverride: DateTime(2026, 11, 28, 12, 0),
            captureImageOverride: (_, ratio) async {
              capturedRatio = ratio;
              return fakePng;
            },
          ),
          child: const Text('预览书摘'),
        ),
      )));

      await tester.tap(find.text('预览书摘'));
      await tester.pumpAndSettle();

      // 验证 4 套模板均渲染且切换无异常
      for (final tpl in QuoteCardTemplate.values) {
        await tester.tap(find.text(tpl.label).first);
        await tester.pumpAndSettle();
        expect(tester.widget<QuoteCardCanvas>(find.byType(QuoteCardCanvas)).template, tpl);
      }

      // 验证自定义字体继承
      final quoteWidget = tester.widget<Text>(find.text('北凉三千里，山河如旧。'));
      expect(quoteWidget.style?.fontFamily, 'YueweiFont_Test');

      // 验证批注与日期水印显隐开关
      expect(find.text('开篇气象恢弘'), findsOneWidget);
      expect(find.text('2026.11.28'), findsOneWidget);
      await tester.tap(find.text('显示批注'));
      await tester.pumpAndSettle();
      expect(find.text('开篇气象恢弘'), findsNothing);
      await tester.tap(find.text('日期水印'));
      await tester.pumpAndSettle();
      expect(find.text('2026.11.28'), findsNothing);

      // 点击保存图片与分享，校验 pixelRatio: 3.0 及 HostBridge 参数透传
      await tester.tap(find.text('保存图片'));
      await _waitFor(tester, () => find.text('书摘图已保存').evaluate().isNotEmpty);
      expect(capturedRatio, 3.0);
      final exportArgs = channelCalls.firstWhere((c) => c.method == 'exportBinaryFile').arguments as Map;
      expect(exportArgs['fileName'], '雪中悍刀行_书摘_20261128.png');
      expect(exportArgs['mimeType'], 'image/png');
      expect(exportArgs['bytes'], fakePng);
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(find.text('分享'));
      await _waitFor(tester, () => find.text('已调起系统分享').evaluate().isNotEmpty);
      final shareArgs = channelCalls.firstWhere((c) => c.method == 'shareBinaryFile').arguments as Map;
      expect(shareArgs['fileName'], '雪中悍刀行_书摘_20261128.png');
      expect(shareArgs['mimeType'], 'image/png');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('ReaderSelectionOverlay 与 ReaderAnnotationDetailSheet 支持一键弹出书摘图', (tester) async {
      var canceled = false;
      await tester.pumpWidget(wrapSoft(SizedBox(
        width: 360, height: 640,
        child: ReaderSelectionOverlay(
          selection: const ReaderTextSelection(
            chapterIndex: 0, chapterTitle: '第一章', startOffset: 0, endOffset: 6,
            quote: '风雪夜归人', rects: [Rect.fromLTWH(32, 160, 120, 24)],
          ),
          paper: ReaderPaperTheme.porcelainWhite,
          lineHeight: 28.0, topSafe: 24.0, botSafe: 16.0,
          activeColor: AnnotationColor.amber, activeStyle: AnnotationStyle.highlight,
          drawSelectionRects: true, bookTitle: '剑来', bookAuthor: '烽火', fontFamily: 'CustomSerif',
          onDragStartHandle: (_) {}, onDragEndHandle: (_) {},
          onSelectStyle: (_) {}, onQuickHighlight: (_) {},
          onWriteNote: () {}, onCopyQuote: () {}, onCancel: () => canceled = true,
        ),
      )));

      expect(find.text('书摘图'), findsOneWidget);
      await tester.tap(find.text('书摘图'));
      await tester.pumpAndSettle();
      expect(canceled, isTrue);
      expect(find.byType(QuoteCardPreviewSheet), findsOneWidget);
      expect(find.text('《剑来》'), findsOneWidget);
      expect(find.text('风雪夜归人'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // 验证 ReaderAnnotationDetailSheet 自动补全数据库书名作者并弹出书摘图
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      late Annotation ann;
      await tester.runAsync(() async {
        await db.upsertBook(BooksCompanion.insert(
          id: 'b_detail', title: '将夜', cleanTitle: '将夜', author: const Value('猫腻'),
          sourceId: 'src_1', bookUrl: 'https://example.com/jy', isInShelf: const Value(true),
          updatedAt: DateTime.now(),
        ));
        ann = await db.upsertAnnotation(
          bookId: 'b_detail', chapterIndex: 1, chapterTitle: '第二章 书院',
          startOffset: 5, endOffset: 15, quote: '宁缺提刀入长安', note: '少年意气',
        );
      });

      await tester.pumpWidget(wrapSoft(Builder(
        builder: (ctx) => ElevatedButton(
          onPressed: () => ReaderAnnotationDetailSheet.show(ctx, db: db, annotation: ann),
          child: const Text('打开批注详情'),
        ),
      )));
      await tester.tap(find.text('打开批注详情'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('生成书摘图'));
      await _waitFor(tester, () => find.byType(QuoteCardPreviewSheet).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final canvas = find.byType(QuoteCardCanvas);
      expect(find.descendant(of: canvas, matching: find.text('《将夜》')), findsOneWidget);
      expect(find.descendant(of: canvas, matching: find.text('宁缺提刀入长安')), findsOneWidget);
      expect(find.descendant(of: canvas, matching: find.text('少年意气')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('M8 跨书笔记中心 AllNotesPage 与入口引导测试', () {
    testWidgets('跨书搜索、按色筛选、离架徽标、复制、跳读、多书导出、软删撤销与底部净空', (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final now = DateTime.now().millisecondsSinceEpoch;
      await tester.runAsync(() async {
        await db.upsertBook(BooksCompanion.insert(
          id: 'b_in', title: '雪中悍刀行', cleanTitle: '雪中悍刀行', author: const Value('烽火戏诸侯'),
          sourceId: 'src_1', bookUrl: 'https://example.com/xz', isInShelf: const Value(true),
          updatedAt: DateTime.now(),
        ));
        await db.upsertBook(BooksCompanion.insert(
          id: 'b_out', title: '旧日诗稿', cleanTitle: '旧日诗稿', author: const Value('林默'),
          sourceId: 'src_1', bookUrl: 'https://example.com/jr', isInShelf: const Value(false),
          updatedAt: DateTime.now(),
        ));
        await db.upsertAnnotation(
          id: 'n1', bookId: 'b_in', chapterIndex: 0, chapterTitle: '第一章 江湖',
          startOffset: 1, endOffset: 10, quote: '小二，上酒。', note: '酒逢知己',
          colorKey: 'jade', styleKey: 'underline', createdAt: now, updatedAt: now + 100,
        );
        await db.upsertAnnotation(
          id: 'n2', bookId: 'b_out', chapterIndex: 3, chapterTitle: '第四章 雨夜',
          startOffset: 12, endOffset: 22, quote: '灯花落尽夜未央', note: '离架书心得',
          colorKey: 'indigo', styleKey: 'wavy', createdAt: now, updatedAt: now,
        );
      });

      final clipboardTexts = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardTexts.add(((call.arguments as Map)['text'] as String?) ?? '');
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      AnnotationWithBook? openedItem;
      String? exportedName, exportedMd;

      await tester.pumpWidget(MaterialApp(
        theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
        home: AllNotesPage(
          db: db,
          hasTtsCapsule: true,
          onOpenNoteInReader: (item) => openedItem = item,
          exportTextOverride: ({required fileName, required content}) async {
            exportedName = fileName;
            exportedMd = content;
            return '/tmp/$fileName';
          },
        ),
      ));
      await _waitFor(tester, () => find.text('小二，上酒。').evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      // 验证两条跨书笔记、离架徽标与 184dp 悬浮胶囊净空
      expect(find.text('小二，上酒。'), findsOneWidget);
      expect(find.text('灯花落尽夜未央'), findsOneWidget);
      expect(find.text('离架'), findsOneWidget);
      final list = tester.widget<ListView>(find.byType(ListView));
      expect((list.padding as EdgeInsets).bottom, SoftSpacing.bottomClearance(hasTtsCapsule: true));

      // 按色筛选（青翠绿）
      await tester.tap(find.text('青翠绿'));
      await tester.pumpAndSettle();
      expect(find.text('小二，上酒。'), findsOneWidget);
      expect(find.text('灯花落尽夜未央'), findsNothing);

      // 切回全部并关键词搜索
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '灯花');
      await tester.pumpAndSettle();
      expect(find.text('小二，上酒。'), findsNothing);
      expect(find.text('灯花落尽夜未央'), findsOneWidget);

      // 清空搜索恢复全部
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('小二，上酒。'), findsOneWidget);

      // 点击卡片跳读回调与卡片生成书摘图入口
      await tester.tap(find.text('小二，上酒。'));
      await tester.pump();
      expect(openedItem?.annotation.id, 'n1');

      await tester.tap(find.byTooltip('生成书摘图').first);
      await _waitFor(tester, () => find.byType(QuoteCardPreviewSheet).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('《雪中悍刀行》'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // 复制全文与多书导出 Markdown
      await tester.tap(find.byTooltip('复制全文').first);
      await _waitFor(tester, () => find.text('已复制笔记内容').evaluate().isNotEmpty);
      expect(clipboardTexts.first, contains('小二，上酒。'));
      expect(clipboardTexts.first, contains('酒逢知己'));
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(find.text('导出'));
      await _waitFor(tester, () => find.text('笔记已导出为 Markdown').evaluate().isNotEmpty);
      expect(exportedName, AnnotationMarkdownExporter.buildMultiBookFileName());
      expect(exportedMd, contains('《雪中悍刀行》'));
      expect(exportedMd, contains('《旧日诗稿》'));
      await tester.pump(const Duration(seconds: 3));

      // 软删除并验证底部 UndoSnackBar 净空及撤销恢复
      await tester.tap(find.byTooltip('删除笔记').first);
      await _waitFor(tester, () => find.byType(SnackBar).evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('小二，上酒。'), findsNothing);
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect((snackBar.margin as EdgeInsets).bottom, SoftSpacing.dockClearance - 8.0 + SoftSpacing.ttsCapsuleExtraClearance);

      await tester.tap(find.text('撤销'));
      await _waitFor(tester, () => find.text('小二，上酒。').evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 350));
      final restored = await tester.runAsync(() => db.getAllAnnotationsWithBook()) ?? const [];
      expect(restored.map((e) => e.annotation.id), containsAll(['n1', 'n2']));

      // 验证 ReadingStatsPage 与 SettingsRealtimeStatsRow 入口与向后兼容
      var statsNotesOpened = 0;
      await tester.pumpWidget(wrapSoft(ReadingStatsPage(
        loadSamples: () async => const [],
        onOpenAllNotes: () => statsNotesOpened++,
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部笔记'));
      await tester.pump();
      expect(statsNotesOpened, 1);

      var settingsNotesTapped = 0;
      await tester.pumpWidget(wrapSoft(SettingsRealtimeStatsRow(db: db, onTapStats: () {})));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_notes_entry_card')), findsNothing);

      await tester.pumpWidget(wrapSoft(SettingsRealtimeStatsRow(
        db: db, onTapStats: () {}, onTapNotes: () => settingsNotesTapped++,
      )));
      await _waitFor(tester, () => find.textContaining('2 条笔记').evaluate().isNotEmpty);
      await tester.tap(find.byKey(const Key('settings_notes_entry_card')));
      await tester.pump();
      expect(settingsNotesTapped, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
