import 'dart:io';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/domain/annotation_styles.dart';
import 'package:yuewei_reader/features/reader/engine/page_models.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_annotation_controller.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_annotation_sheet.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_selection_overlay.dart';
import 'package:yuewei_reader/features/sync/presentation/sync_and_backup_page.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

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

  group('M7 导出 MIME、笔记卡片对比度、备份文案与水滴手柄回归测试', () {
    test('【P1-1】Android exportTextFile 为 .md 匹配 text/markdown 且 iOS 保留原始后缀', () {
      final kt = File(
        'android/app/src/main/kotlin/com/kline/yuewei_reader/NativeTtsAndBackupHelper.kt',
      ).readAsStringSync();
      expect(kt, contains('lowerTitle.endsWith(".md") -> "text/markdown"'));
      expect(kt, contains('lowerTitle.endsWith(".txt") -> "text/plain"'));
      expect(kt, contains('else -> "application/json"'));
      expect(kt, contains('putExtra(Intent.EXTRA_TITLE, safeTitle)'));

      final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      expect(swift, contains('let tempURL = stagingDir.appendingPathComponent(safeName)'));
      expect(swift, contains('forExporting: [tempURL], asCopy: true'));
    });

    testWidgets('【P1-2】划线笔记页签在亮/暗双主题下当前章底色轻量且对比度清晰', (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final now = DateTime.now().millisecondsSinceEpoch;
      final list = [
        Annotation(
          id: 'cur_ann',
          bookId: 'b1',
          chapterIndex: 2,
          chapterTitle: '第三章 雪夜',
          startOffset: 0,
          endOffset: 10,
          quote: '孤舟蓑笠翁',
          note: '千古名句',
          colorKey: 'amber',
          styleKey: 'highlight',
          createdAt: now,
          updatedAt: now,
          isDeleted: false,
        ),
        Annotation(
          id: 'other_ann',
          bookId: 'b1',
          chapterIndex: 5,
          chapterTitle: '第六章 归途',
          startOffset: 0,
          endOffset: 8,
          quote: '山风入松林',
          note: '',
          colorKey: 'jade',
          styleKey: 'underline',
          createdAt: now,
          updatedAt: now,
          isDeleted: false,
        ),
      ];

      for (final isDark in [false, true]) {
        final tokens = SoftTokens.resolve(SoftPalette.mistyJade, isDark: isDark);
        await tester.pumpWidget(
          MaterialApp(
            theme: tokens.toThemeData(),
            home: Scaffold(
              body: ReaderAnnotationListTab(
                db: db,
                annotations: list,
                currentChapterIndex: 2,
                onSelectAnnotation: (_, _) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('当前章'), findsOneWidget);
        final cardMaterials = tester
            .widgetList<Material>(
              find.descendant(
                of: find.byType(ReaderAnnotationListTab),
                matching: find.byType(Material),
              ),
            )
            .toList();
        final currentBg = cardMaterials.first.color!;
        expect(currentBg.a, lessThanOrEqualTo(0.16));

        final effectiveCardBg = Color.alphaBlend(currentBg, tokens.card);
        expect(SoftTokens.contrastRatio(tokens.accent, effectiveCardBg), greaterThanOrEqualTo(4.0));
        expect(SoftTokens.contrastRatio(tokens.textSecondary, effectiveCardBg), greaterThanOrEqualTo(4.0));
        final deleteIcon = tester.widget<Icon>(find.byIcon(Icons.delete_outline_rounded).first);
        expect(deleteIcon.color, tokens.textSecondary);
      }
    });

    testWidgets('【P2-2 & P2-3】同步备份页 v2 文案完整，选区水滴手柄保留 44dp 热区且灵敏拖拽', (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
            home: const SyncAndBackupPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('书籍、书架分组、书签、划线批注、阅读进度与设置'),
        findsWidgets,
      );

      var endDragged = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 640,
              child: ReaderSelectionOverlay(
                selection: const ReaderTextSelection(
                  chapterIndex: 0,
                  chapterTitle: '第一章',
                  startOffset: 2,
                  endOffset: 6,
                  quote: '微风拂过',
                  rects: [Rect.fromLTWH(40, 120, 90, 22)],
                ),
                paper: ReaderPaperTheme.porcelainWhite,
                lineHeight: 28.0,
                topSafe: 24.0,
                botSafe: 16.0,
                activeColor: AnnotationColor.amber,
                activeStyle: AnnotationStyle.highlight,
                drawSelectionRects: true,
                onDragStartHandle: (_) {},
                onDragEndHandle: (_) => endDragged = true,
                onSelectStyle: (_) {},
                onQuickHighlight: (_) {},
                onWriteNote: () {},
                onCopyQuote: () {},
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final handles = tester
          .widgetList<Positioned>(
            find.descendant(
              of: find.byType(ReaderSelectionOverlay),
              matching: find.byType(Positioned),
            ),
          )
          .where((p) => p.width == 44.0 && p.height == 44.0)
          .toList();
      expect(handles, hasLength(2));

      await tester.dragFrom(const Offset(138, 152), const Offset(28, 0));
      await tester.pump();
      expect(endDragged, isTrue);

      final overlayCode = File(
        'lib/features/reader/presentation/reader_selection_overlay.dart',
      ).readAsStringSync();
      expect(overlayCode, contains('Offset(tipX, 7.5)'));
      expect(overlayCode, contains('11.5'));
    });
  });
}
