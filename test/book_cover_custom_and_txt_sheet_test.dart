import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/bookmark_dao.dart';
import 'package:yuewei_reader/core/database/shelf_group_dao.dart';
import 'package:yuewei_reader/core/storage/chapter_asset_store.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/book_detail/presentation/book_detail_page.dart';
import 'package:yuewei_reader/features/local_import/data/local_import_service.dart';
import 'package:yuewei_reader/features/local_import/presentation/import_and_transfer_page.dart';
import 'package:yuewei_reader/features/local_import/presentation/txt_split_rule_sheet.dart';
import 'package:yuewei_reader/features/shelf/presentation/shelf_book_action_sheet.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;
  late LocalImportService importService;
  Map<String, dynamic>? mockBookPayload;
  Map<String, dynamic>? mockImagePayload;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('yuewei_m8_ui_');
    db = AppDatabase(NativeDatabase.memory());
    fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
    importService = LocalImportService(db: db, fileStore: fileStore);
    mockBookPayload = null;
    mockImagePayload = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _hostChannel,
      (call) async => switch (call.method) {
        'pickLocalBookFile' => mockBookPayload,
        'pickImageFile' => mockImagePayload,
        _ => null,
      },
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_hostChannel, null);
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  List<Override> testOverrides() => [
        appDatabaseProvider.overrideWithValue(db),
        chapterFileStoreProvider.overrideWithValue(fileStore),
        localImportServiceProvider.overrideWithValue(importService),
      ];

  Widget wrapPage(Widget child) => ProviderScope(
        overrides: testOverrides(),
        child: MaterialApp(theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(), home: child),
      );

  /// 在 FakeAsync Widget 测试中轮询推进真实文件 I/O 与 Isolate 计算
  Future<void> flushRealIo(WidgetTester tester, {required Future<bool> Function() until}) async {
    for (var i = 0; i < 120; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 20));
      final done = await tester.runAsync(until) ?? false;
      if (done && find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    }
    await tester.pumpAndSettle();
  }

  group('TXT 分章规则抽屉与本地导入前预览', () {
    testWidgets('抽屉支持 4 组预设、前 20 章预览、错误正则拦阻及按字数切分', (tester) async {
      final buf = StringBuffer();
      for (var i = 1; i <= 25; i++) {
        buf.writeln('第 $i 章 风起云涌');
        buf.writeln('这是第 $i 章的一段正文，用于测试前 20 条章名预览功能。');
      }
      final bytes = utf8.encode(buf.toString());
      TxtSplitRuleResult? result;

      await tester.pumpWidget(wrapPage(Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => result = await showTxtSplitRuleSheet(ctx, title: '长篇测试.txt', sampleBytesOrEmpty: bytes),
            child: const Text('打开抽屉'),
          ),
        ),
      )));
      await tester.tap(find.text('打开抽屉'));
      await tester.pumpAndSettle();

      for (final label in ['标准中文章回', '数字序号章', '英文 Chapter', '按字数切分']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('第 1 章 风起云涌'), findsOneWidget);
      expect(find.text('第 20 章 风起云涌'), findsOneWidget);
      expect(find.text('第 21 章 风起云涌'), findsNothing);

      await tester.enterText(find.byType(TextField), '[unclosed(');
      await tester.pump();
      expect(find.textContaining('正则表达式语法错误'), findsOneWidget);
      await tester.tap(find.text('确认按此规则导入'));
      await tester.pump();
      expect(result, isNull);

      await tester.tap(find.text('按字数切分'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsOneWidget);
      await tester.tap(find.text('1500 字'));
      await tester.pump();
      await tester.tap(find.text('确认按此规则导入'));
      await tester.pumpAndSettle();

      expect(result?.forceAutoSlice, isTrue);
      expect(result?.autoSliceChars, 1500);
      expect(result?.customPattern, isNull);
    });

    testWidgets('ImportAndTransferPage 开启 TXT 预览开关后可按自定义规则导入并清理临时副本，取消也清理', (tester) async {
      final pickedDir = Directory(p.join(tempDir.path, 'picked_books'))..createSync(recursive: true);
      final txt1 = File(p.join(pickedDir.path, 'custom1.txt'))
        ..writeAsStringSync('§01 雾港启程\n海风拂过栈桥与石阶，正文足够长。\n§02 灯塔微光\n远方海岸线亮起微光。');
      final txt2 = File(p.join(pickedDir.path, 'cancel2.txt'))..writeAsStringSync('§01 取消测试\n不会写入书架。');

      await tester.pumpWidget(wrapPage(const ImportAndTransferPage()));
      await tester.pumpAndSettle();

      expect(find.byTooltip('TXT 导入前预览分章'), findsOneWidget);
      await tester.tap(find.text('自选分章'));
      await tester.pump();

      // 场景 A：打开开关选 TXT -> 读取前 200KB 弹抽屉 -> 输入正则导入
      mockBookPayload = {'path': txt1.path, 'name': 'custom1.txt', 'size': txt1.lengthSync()};
      await tester.tap(find.text('选择本地电子书'));
      await flushRealIo(tester, until: () async => find.text('TXT 分章规则设置').evaluate().isNotEmpty);
      expect(find.text('TXT 分章规则设置'), findsOneWidget);

      await tester.enterText(find.byType(TextField), r'^§\d+\s+.+$');
      await tester.tap(find.text('预览分章'));
      await tester.pump();
      expect(find.text('§01 雾港启程'), findsOneWidget);
      expect(find.text('§02 灯塔微光'), findsOneWidget);

      await tester.tap(find.text('确认按此规则导入'));
      await flushRealIo(tester, until: () async => (await db.getShelfBooks()).isNotEmpty && !txt1.existsSync());
      await tester.pump(const Duration(seconds: 3));

      expect(txt1.existsSync(), isFalse);
      final books = (await tester.runAsync(() => db.getShelfBooks()))!;
      expect(books.length, 1);
      final chapters = (await tester.runAsync(() => db.getChaptersByBook(books.single.id)))!;
      expect(chapters.map((c) => c.title).toList(), ['§01 雾港启程', '§02 灯塔微光']);

      // 场景 B：抽屉取消仍清理 picked_books 临时文件且不入库
      mockBookPayload = {'path': txt2.path, 'name': 'cancel2.txt', 'size': txt2.lengthSync()};
      await tester.tap(find.text('选择本地电子书'));
      await flushRealIo(tester, until: () async => find.text('TXT 分章规则设置').evaluate().isNotEmpty);
      await tester.tap(find.text('取消'));
      await flushRealIo(tester, until: () async => !txt2.existsSync());

      expect(txt2.existsSync(), isFalse);
      expect(((await tester.runAsync(() => db.getShelfBooks()))!).length, 1);
    });
  });

  group('全站封面更换/还原与详情页本地重分章/重解插图', () {
    testWidgets('书架操作抽屉更换封面落盘 local_cover://、删除 picked_images/ 并支持还原默认封面', (tester) async {
      final book = (await tester.runAsync(
        () => importService.importFromBytes('封面测试.txt', utf8.encode('第一章\n这是封面测试正文内容。')),
      ))!;
      final pickedImgDir = Directory(p.join(tempDir.path, 'picked_images'))..createSync(recursive: true);
      final imgFile = File(p.join(pickedImgDir.path, 'pick.png'))..writeAsBytesSync(_pngBytes(120, 160));
      mockImagePayload = {'path': imgFile.path, 'name': 'pick.png', 'size': imgFile.lengthSync()};

      var changedCount = 0;
      await tester.pumpWidget(wrapPage(Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              final latest = (await db.getBookById(book.id))!;
              if (!ctx.mounted) return;
              await showShelfBookActionSheet(
                ctx, book: latest, onTogglePin: () async {}, onClearBookCache: () async {}, onRemoveBook: () {},
                onCoverChanged: () => changedCount++,
              );
            },
            child: const Text('打开菜单'),
          ),
        ),
      )));

      await tester.tap(find.text('打开菜单'));
      await flushRealIo(tester, until: () async => find.text('更换封面').evaluate().isNotEmpty);
      expect(find.text('更换封面'), findsOneWidget);
      expect(find.text('还原默认封面'), findsNothing);

      await tester.tap(find.text('更换封面'));
      await flushRealIo(tester, until: () async => changedCount == 1 && !imgFile.existsSync());
      await tester.pump(const Duration(seconds: 3));

      final afterCover = (await tester.runAsync(() => db.getBookById(book.id)))!;
      expect(afterCover.coverUrl, startsWith(kLocalCoverScheme));
      expect(afterCover.coverUrl, endsWith('.png'));
      final savedCoverFile = await tester.runAsync(() => fileStore.resolveLocalCoverFile(afterCover.coverUrl));
      expect(savedCoverFile?.existsSync(), isTrue);
      expect(imgFile.existsSync(), isFalse);
      expect(changedCount, 1);

      await tester.tap(find.text('打开菜单'));
      await flushRealIo(tester, until: () async => find.text('还原默认封面').evaluate().isNotEmpty);
      expect(find.text('还原默认封面'), findsOneWidget);
      await tester.tap(find.text('还原默认封面'));
      await flushRealIo(tester, until: () async => changedCount == 2);
      await tester.pump(const Duration(seconds: 3));

      final restored = (await tester.runAsync(() => db.getBookById(book.id)))!;
      expect(restored.coverUrl, isEmpty);
      expect(savedCoverFile!.existsSync(), isFalse);
      expect(changedCount, 2);
    });

    testWidgets('BookDetailPage 支持封面错误拦截、本地 TXT 自定义重分章与 EPUB 重新选文件解析插图', (tester) async {
      const txtContent =
          '引子\n夜幕低垂，海风吹过灯塔。\n【00】港湾旧事\n老船长正在擦拭铜制罗盘。\n'
          '§01 雾港启程\n海风拂过灯塔，浪花拍打石阶。\n§02 灯塔微光\n远岸灯光亮起。';
      final txtBook = (await tester.runAsync(() async {
        final b = await importService.importFromBytes('雾港之书.txt', utf8.encode(txtContent), customPattern: r'^§\d+\s+.+$');
        await db.updateReadingProgress(bookId: b.id, chapterIndex: 1, chapterTitle: '§01 雾港启程', charOffset: 5);
        await db.addBookmark(bookId: b.id, chapterIndex: 2, chapterTitle: '§02 灯塔微光', charOffset: 3);
        return b;
      }))!;

      await tester.pumpWidget(wrapPage(BookDetailPage(bookId: txtBook.id)));
      await flushRealIo(tester, until: () async => find.byTooltip('自定义重新分章').evaluate().isNotEmpty);

      expect(find.bySemanticsLabel('更换封面'), findsOneWidget);
      expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
      expect(find.byTooltip('更多操作'), findsOneWidget);

      final badImgDir = Directory(p.join(tempDir.path, 'picked_images'))..createSync(recursive: true);
      final badImg = File(p.join(badImgDir.path, 'broken.png'))..writeAsBytesSync([0x01, 0x02, 0x03, 0x04]);
      mockImagePayload = {'path': badImg.path, 'name': 'broken.png', 'size': 4};
      await tester.tap(find.byIcon(Icons.photo_camera_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更换自定义封面'));
      await flushRealIo(tester, until: () async => !badImg.existsSync());
      await tester.pump(const Duration(seconds: 3));
      expect((await tester.runAsync(() => db.getBookById(txtBook.id)))!.coverUrl, isEmpty);

      await tester.tap(find.byTooltip('自定义重新分章'));
      await flushRealIo(tester, until: () async => find.text('TXT 分章规则设置').evaluate().isNotEmpty);
      await tester.enterText(find.byType(TextField), r'^(?:引子|【\d+】.*|§\d+.*)$');
      await tester.tap(find.text('确认重新分章'));
      await flushRealIo(tester, until: () async => (await db.getChaptersByBook(txtBook.id)).length == 4);
      await tester.pump(const Duration(seconds: 3));

      final resplitChapters = (await tester.runAsync(() => db.getChaptersByBook(txtBook.id)))!;
      expect(resplitChapters.map((c) => c.title).toList(), ['引子', '【00】港湾旧事', '§01 雾港启程', '§02 灯塔微光']);
      expect((await tester.runAsync(() => db.getBookById(txtBook.id)))!.currentChapterIndex, 2);
      expect((await tester.runAsync(() => db.getBookmarksByBook(txtBook.id)))!.single.chapterIndex, 3);

      final (epubBook, grp) = (await tester.runAsync(() async {
        final b = await importService.importFromBytes('插图补全.epub', _buildEpubBytes(withImage: false));
        final g = await db.createShelfGroup('精校藏书');
        await db.assignBooksToGroup([b.id], g.id);
        return (b, g);
      }))!;

      final pickedDir = Directory(p.join(tempDir.path, 'picked_books'))..createSync(recursive: true);
      final newEpubFile = File(p.join(pickedDir.path, 'reparse.epub'))..writeAsBytesSync(_buildEpubBytes(withImage: true));
      mockBookPayload = {'path': newEpubFile.path, 'name': 'reparse.epub', 'size': newEpubFile.lengthSync()};

      await tester.pumpWidget(wrapPage(BookDetailPage(key: ValueKey(epubBook.id), bookId: epubBook.id)));
      await flushRealIo(tester, until: () async => find.byTooltip('重新解析插图').evaluate().isNotEmpty);

      await tester.tap(find.byTooltip('重新解析插图'));
      await flushRealIo(
        tester,
        until: () async => !newEpubFile.existsSync() && (await fileStore.listBookAssetNames(epubBook.id)).isNotEmpty,
      );
      await tester.pump(const Duration(seconds: 3));

      expect(newEpubFile.existsSync(), isFalse);
      expect(await tester.runAsync(() => fileStore.listBookAssetNames(epubBook.id)), ['img_0001.png']);
      expect((await tester.runAsync(() => db.getBookById(epubBook.id)))!.groupId, grp.id);
    });
  });
}

List<int> _pngBytes(int w, int h) => [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
      (w >> 24) & 0xFF, (w >> 16) & 0xFF, (w >> 8) & 0xFF, w & 0xFF,
      (h >> 24) & 0xFF, (h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF,
    ];

List<int> _buildEpubBytes({required bool withImage}) {
  final archive = Archive();
  if (withImage) {
    final png = _pngBytes(600, 400);
    archive.addFile(ArchiveFile('OEBPS/images/scene.png', png.length, png));
  }
  void addText(String name, String text) {
    final b = utf8.encode(text);
    archive.addFile(ArchiveFile(name, b.length, b));
  }
  addText('mimetype', 'application/epub+zip');
  addText('META-INF/container.xml', '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>');
  addText('OEBPS/content.opf', '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>插图测试</dc:title><dc:creator>江雪</dc:creator></metadata>
  <manifest><item id="c0" href="text/c0.xhtml" media-type="application/xhtml+xml"/></manifest>
  <spine><itemref idref="c0"/></spine>
</package>''');
  final imgHtml = withImage ? '<img src="../images/scene.png" alt="港口"/>' : '';
  addText('OEBPS/text/c0.xhtml', '<html><body><h1>第一章 启航</h1><p>码头晨雾散去。</p>$imgHtml</body></html>');
  return ZipEncoder().encode(archive)!;
}
