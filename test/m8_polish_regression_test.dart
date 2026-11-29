import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/app/router.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/bookmark_dao.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/components/soft_switch.dart';
import 'package:yuewei_reader/design_system/tokens/soft_metrics.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/local_import/data/local_import_service.dart';
import 'package:yuewei_reader/features/local_import/presentation/txt_split_rule_sheet.dart';
import 'package:yuewei_reader/features/reader/domain/chapter_offset_mapper.dart';
import 'package:yuewei_reader/features/settings/presentation/settings_tiles.dart';
import 'package:yuewei_reader/features/stats/presentation/all_notes_page.dart';
import 'package:yuewei_reader/features/stats/presentation/reading_stats_page.dart';
import 'package:yuewei_reader/features/sync/presentation/sync_webdav_auto_section.dart';
import 'package:yuewei_reader/features/sync/webdav_auto_sync_scheduler.dart';
import 'package:yuewei_reader/features/tts/tts_controller.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;
  late LocalImportService importService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('yuewei_m8_polish_');
    db = AppDatabase(NativeDatabase.memory());
    fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
    importService = LocalImportService(db: db, fileStore: fileStore);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _hostChannel,
      (call) async => switch (call.method) {
        'ttsIsAvailable' => true,
        'ttsSpeak' => true,
        'ttsStop' => true,
        _ => null,
      },
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_hostChannel, null);
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> pumpUntil(WidgetTester tester, bool Function() cond) async {
    for (var i = 0; i < 60 && !cond(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  group('M8 首轮排查统一修复回归测试', () {
    test('【P1】TXT 6 章按字数合并成 1 章再重拆时，批注、书签与阅读进度按全文偏移精准重算', () async {
      const repeatedSentence = '海鸥掠过雾港钟楼的铜铃。';
      final raw = [
        '第1章 初入雾港\n清晨的石板路被海雾打湿。\n风铃在门廊轻轻晃动。',
        '第2章 钟楼旧影\n$repeatedSentence\n老守塔人点了盏煤油灯。',
        '第3章 深巷书店\n书架深处摆着泛黄的航海日记。\n墨迹清晰地记下北纬航线。',
        '第4章 潮汐密码\n潮水退去露出刻字礁石。\n礁石背面藏着古老星盘。',
        '第5章 夜航归帆\n$repeatedSentence\n远处的灯塔光束刺破夜空。',
        '第6章 黎明启程\n船锚拉起时晨曦正好落满甲板。\n水手们迎风扬起主帆。',
      ].join('\n');

      final imported = await importService.importFromBytes('雾港秘录.txt', utf8.encode(raw));
      expect(imported.totalChapters, 6);

      final ch2Text = (await fileStore.readChapter(imported.id, 1))!;
      final ch3Text = (await fileStore.readChapter(imported.id, 2))!;
      final ch4Text = (await fileStore.readChapter(imported.id, 3))!;
      final ch5Text = (await fileStore.readChapter(imported.id, 4))!;
      final ch6Text = (await fileStore.readChapter(imported.id, 5))!;

      // 阅读进度设在第 3 章（index=2）第二段起始位置
      final progressOffset = ch3Text.indexOf('墨迹清晰地记下北纬航线');
      expect(progressOffset, greaterThan(0));
      await db.updateReadingProgress(
        bookId: imported.id, chapterIndex: 2, chapterTitle: '第3章 深巷书店', charOffset: progressOffset,
      );

      // 第 4 章跨两段批注（验证折叠空白后仍精准映射起止字符）
      final crossStart = ch4Text.indexOf('潮水退去');
      final crossEnd = ch4Text.indexOf('藏着古老星盘') + '藏着古老星盘'.length;
      final crossQuote = ChapterOffsetMapper.extractQuote(ch4Text.split('\n'), crossStart, crossEnd);
      expect(crossQuote, '潮水退去露出刻字礁石。\n礁石背面藏着古老星盘');
      final crossAnn = await db.upsertAnnotation(
        bookId: imported.id, chapterIndex: 3, chapterTitle: '第4章 潮汐密码',
        startOffset: crossStart, endOffset: crossEnd, quote: crossQuote, updatedAt: 1000,
      );

      // 第 5 章重复句批注（第 2 章也有同句，必须选中靠近第 5 章的那一处）
      final dupStart = ch5Text.indexOf(repeatedSentence);
      final dupAnn = await db.upsertAnnotation(
        bookId: imported.id, chapterIndex: 4, chapterTitle: '第5章 夜航归帆',
        startOffset: dupStart, endOffset: dupStart + repeatedSentence.length, quote: repeatedSentence, updatedAt: 1000,
      );
      final deletedAnn = await db.upsertAnnotation(
        bookId: imported.id, chapterIndex: 1, chapterTitle: '第2章 钟楼旧影',
        startOffset: 2, endOffset: 8, quote: '墓碑不被重算', updatedAt: 1500, isDeleted: true,
      );

      // 书签 A：带摘录（第 4 章）；书签 B：无摘录（第 6 章）
      final bm4Offset = ch4Text.indexOf('礁石背面藏着古老星盘');
      final bm6Offset = ch6Text.indexOf('水手们迎风扬起主帆');
      await db.addBookmark(
        bookId: imported.id, chapterIndex: 3, chapterTitle: '第4章 潮汐密码',
        charOffset: bm4Offset, excerpt: '礁石背面藏着古老星盘。',
      );
      await db.addBookmark(
        bookId: imported.id, chapterIndex: 5, chapterTitle: '第6章 黎明启程', charOffset: bm6Offset,
      );

      // 1) 按大字数切分合并成 1 章
      final merged = await importService.resplitExistingTxtBook(
        imported.id, autoSliceChars: 50000, forceAutoSlice: true,
      );
      expect(merged.totalChapters, 1);
      final mergedText = (await fileStore.readChapter(imported.id, 0))!;

      expect(merged.currentChapterIndex, 0);
      expect(merged.currentCharOffset, mergedText.indexOf('墨迹清晰地记下北纬航线'));

      final mergedAnns = await db.getBookAnnotations(imported.id);
      final mergedCross = mergedAnns.firstWhere((a) => a.id == crossAnn.id);
      final mergedDup = mergedAnns.firstWhere((a) => a.id == dupAnn.id);
      expect((mergedCross.chapterIndex, mergedCross.chapterTitle), (0, '第 1 节'));
      expect(
        ChapterOffsetMapper.extractQuote(mergedText.split('\n'), mergedCross.startOffset, mergedCross.endOffset),
        crossQuote,
      );
      expect(mergedCross.updatedAt, greaterThan(1000));

      final firstDupInMerged = mergedText.indexOf(repeatedSentence);
      final secondDupInMerged = mergedText.lastIndexOf(repeatedSentence);
      expect(secondDupInMerged, greaterThan(firstDupInMerged));
      expect(mergedDup.chapterIndex, 0);
      expect((mergedDup.startOffset, mergedDup.endOffset), (secondDupInMerged, secondDupInMerged + repeatedSentence.length));
      expect(mergedText.substring(mergedDup.startOffset, mergedDup.endOffset), repeatedSentence);

      final tombstone = (await db.getAllAnnotationsForSync()).firstWhere((a) => a.id == deletedAnn.id);
      expect((tombstone.chapterIndex, tombstone.startOffset, tombstone.updatedAt), (1, 2, 1500));

      final mergedBms = await db.getBookmarksByBook(imported.id);
      final mergedBm4 = mergedBms.firstWhere((b) => b.excerpt.contains('礁石背面'));
      final mergedBm6 = mergedBms.firstWhere((b) => b.excerpt.isEmpty);
      expect((mergedBm4.chapterIndex, mergedBm4.charOffset), (0, mergedText.indexOf('礁石背面藏着古老星盘')));
      expect((mergedBm6.chapterIndex, mergedBm6.charOffset), (0, mergedText.indexOf('水手们迎风扬起主帆')));

      // 2) 从 1 章再按标准中文章回拆回 6 章，坐标精确归位
      final resplit = await importService.resplitExistingTxtBook(imported.id);
      expect(resplit.totalChapters, 6);
      expect((resplit.currentChapterIndex, resplit.currentChapterTitle), (2, '第3章 深巷书店'));
      expect(resplit.currentCharOffset, progressOffset);

      final finalAnns = await db.getBookAnnotations(imported.id);
      final finalCross = finalAnns.firstWhere((a) => a.id == crossAnn.id);
      final finalDup = finalAnns.firstWhere((a) => a.id == dupAnn.id);
      expect((finalCross.chapterIndex, finalCross.startOffset, finalCross.endOffset), (3, crossStart, crossEnd));
      expect((finalDup.chapterIndex, finalDup.startOffset, finalDup.endOffset), (4, dupStart, dupStart + repeatedSentence.length));
      expect(ch2Text, contains(repeatedSentence));

      final finalBms = await db.getBookmarksByBook(imported.id);
      expect(finalBms.firstWhere((b) => b.excerpt.contains('礁石背面')).chapterIndex, 3);
      expect(finalBms.firstWhere((b) => b.excerpt.contains('礁石背面')).charOffset, bm4Offset);
      expect(finalBms.firstWhere((b) => b.excerpt.isEmpty).chapterIndex, 5);
      expect(finalBms.firstWhere((b) => b.excerpt.isEmpty).charOffset, bm6Offset);
    });

    testWidgets('【P2-2】SyncWebdavAutoSection 关闭态子开关灰态且开启后恢复真实持久化配置', (tester) async {
      await tester.runAsync(() async {
        await db.setPreference(kPrefWebdavAutoSyncEnabled, 'false', touchSyncTimestamp: false);
        await db.setPreference(kPrefWebdavAutoSyncOnLaunch, 'true', touchSyncTimestamp: false);
        await db.setPreference(kPrefWebdavAutoSyncOnReaderExit, 'false', touchSyncTimestamp: false);
        await db.setPreference(kPrefWebdavAutoSyncWifiOnly, 'true', touchSyncTimestamp: false);
      });

      final tokens = SoftTokens.resolve(SoftPalette.mistyJade, isDark: false);
      await tester.pumpWidget(ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: tokens.toThemeData(),
          home: const Scaffold(body: SingleChildScrollView(child: SyncWebdavAutoSection())),
        ),
      ));
      await tester.pumpAndSettle();

      final hintFinder = find.byKey(const Key('webdav_auto_sync_unconfigured_hint'));
      expect(hintFinder, findsOneWidget);
      expect(find.text('请先保存上方 WebDAV 配置，方可启用后台自动同步'), findsOneWidget);
      final hintBox = tester.widget<Container>(hintFinder);
      final hintDec = hintBox.decoration! as BoxDecoration;
      expect(hintDec.color, tokens.accentSoft.withValues(alpha: 0.22));
      expect((hintDec.border! as Border).top.color, tokens.accent.withValues(alpha: 0.35));

      SoftSwitch switchOf(String title) => tester.widget<SoftSwitch>(
            find.descendant(of: find.widgetWithText(SettingsSwitchTile, title), matching: find.byType(SoftSwitch)),
          );

      for (final label in ['冷启动静默同步', '退出阅读器合并上传', '仅 Wi-Fi 自动同步']) {
        final sw = switchOf(label);
        expect(sw.value, isFalse);
        expect(sw.onChanged, isNull);
      }
      expect(find.textContaining('总开关关闭时子策略已暂停'), findsOneWidget);

      await tester.tap(find.descendant(
        of: find.widgetWithText(SettingsSwitchTile, '无感自动同步'),
        matching: find.byType(SoftSwitch),
      ));
      await tester.pumpAndSettle();

      expect(switchOf('冷启动静默同步').value, isTrue);
      expect(switchOf('冷启动静默同步').onChanged, isNotNull);
      expect(switchOf('退出阅读器合并上传').value, isFalse);
      expect(switchOf('仅 Wi-Fi 自动同步').value, isTrue);
    });

    testWidgets('【P2-3】TxtSplitRuleSheet 两类 ChoiceChip 选中态均有 checkmarkColor 与高亮边框', (tester) async {
      final tokens = SoftTokens.resolve(SoftPalette.mistyJade, isDark: false);
      await tester.pumpWidget(MaterialApp(
        theme: tokens.toThemeData(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showTxtSplitRuleSheet(
                ctx, title: '芯片样式测试.txt', sampleBytesOrEmpty: const [], sampleText: '第1章 开始\n正文内容。',
              ),
              child: const Text('打开分章抽屉'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开分章抽屉'));
      await tester.pumpAndSettle();

      ChoiceChip chipOf(String label) => tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label));

      final selectedPreset = chipOf('标准中文章回');
      expect(selectedPreset.selected, isTrue);
      expect(selectedPreset.checkmarkColor, tokens.accent);
      expect(selectedPreset.selectedColor, tokens.accentSoft);
      expect(selectedPreset.backgroundColor, tokens.surface);
      expect(selectedPreset.side?.color, tokens.accent);
      expect(chipOf('数字序号章').side?.color, tokens.borderSubtle);

      await tester.tap(find.text('按字数切分'));
      await tester.pumpAndSettle();

      final selectedSlice = chipOf('3500 字');
      expect(selectedSlice.selected, isTrue);
      expect(selectedSlice.checkmarkColor, tokens.accent);
      expect(selectedSlice.selectedColor, tokens.accentSoft);
      expect(selectedSlice.backgroundColor, tokens.surface);
      expect(selectedSlice.side?.color, tokens.accent);
      expect(chipOf('1500 字').side?.color, tokens.borderSubtle);
    });

    testWidgets('【P2-4】TTS 激活时进入顶层 /notes 与 /stats 均传 hasTtsCapsule: false', (tester) async {
      late GoRouter router;
      late WidgetRef rootRef;
      await tester.pumpWidget(ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db), chapterFileStoreProvider.overrideWithValue(fileStore)],
        child: Consumer(builder: (context, ref, _) {
          rootRef = ref;
          router = ref.watch(appRouterProvider);
          return MaterialApp.router(
            theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
            routerConfig: router,
          );
        }),
      ));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await db.upsertAnnotation(
          id: 'note_tts_check', bookId: 'b_tts', chapterIndex: 0, chapterTitle: '第一章',
          startOffset: 0, endOffset: 6, quote: '顶层页净空检查',
        );
        await rootRef.read(ttsControllerProvider.notifier).startReading(
              bookId: 'b_tts', chapterIndex: 0, chapterTitle: '第一章',
              paragraphs: const ['\u3000\u3000听书激活测试文本。'], totalChapters: 1,
            );
      });
      await tester.pump();
      expect(rootRef.read(ttsControllerProvider).isActive, isTrue);

      router.push('/stats');
      await pumpUntil(tester, () => find.byType(ReadingStatsPage).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(tester.widget<ReadingStatsPage>(find.byType(ReadingStatsPage)).hasTtsCapsule, isFalse);

      router.push('/notes');
      await pumpUntil(tester, () => find.byType(AllNotesPage).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final notesPage = tester.widget<AllNotesPage>(find.byType(AllNotesPage));
      expect(notesPage.hasTtsCapsule, isFalse);
      final listView = tester.widget<ListView>(find.byType(ListView));
      expect((listView.padding! as EdgeInsets).bottom, SoftSpacing.bottomClearance(hasTtsCapsule: false));

      await tester.runAsync(() => rootRef.read(ttsControllerProvider.notifier).stop());
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    });
  });
}
