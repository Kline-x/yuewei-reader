import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/bookmark_dao.dart';
import 'package:yuewei_reader/core/database/shelf_group_dao.dart';
import 'package:yuewei_reader/core/storage/chapter_asset_store.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/features/local_import/data/local_import_service.dart';
import 'package:yuewei_reader/features/local_import/engine/epub_archive_utils.dart';
import 'package:yuewei_reader/features/local_import/engine/epub_illustration_extractor.dart';
import 'package:yuewei_reader/features/local_import/engine/image_dimension_probe.dart';
import 'package:yuewei_reader/features/local_import/engine/txt_split_preview.dart';
import 'package:yuewei_reader/features/reader/engine/chapter_media_protocol.dart';
import 'package:yuewei_reader/features/reader/engine/content_pipeline.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;
  late LocalImportService importService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('yuewei_m8_engine_');
    db = AppDatabase(NativeDatabase.memory());
    fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
    importService = LocalImportService(db: db, fileStore: fileStore);
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('图文令牌协议：格式化清洗、解析校验、路径防御与 TTS 剥离', () {
    final tokenStr = formatImageToken(assetName: 'img_0001.png', width: 800, height: 600, alt: '港口|晨曦\n[插图]');
    expect(tokenStr, '[[yw_img:img_0001.png|800x600|港口 晨曦 插图]]');
    expect(isImageTokenParagraph(tokenStr), isTrue);
    expect(isImageTokenParagraph('\u3000\u3000$tokenStr'), isTrue);

    final parsed = parseImageToken(tokenStr)!;
    expect(parsed.assetName, 'img_0001.png');
    expect(parsed.width, 800);
    expect(parsed.height, 600);
    expect(parsed.alt, '港口 晨曦 插图');
    expect(parsed.aspectRatio, closeTo(4 / 3, 1e-6));

    expect(parseImageToken('[[yw_img:../evil.png|100x100|x]]'), isNull);
    expect(parseImageToken('[[yw_img:bad.exe|100x100|x]]'), isNull);
    expect(parseImageToken('[[yw_img:ok.png|0x100|x]]'), isNull);
    expect(parseImageToken('$tokenStr 混排尾巴'), isNull);

    expect(stripOrDescribeToken(tokenStr), isEmpty);
    expect(stripOrDescribeToken(tokenStr, describeImage: true), '[插图：港口 晨曦 插图]');
    expect(stripOrDescribeToken('\u3000\u3000普通正文段落。'), '\u3000\u3000普通正文段落。');
  });

  test('ImageDimensionProbe 纯字节探测 PNG / JPEG / GIF / WEBP 与损坏防护', () {
    expect(ImageDimensionProbe.measure(_pngBytes(320, 240)), (width: 320, height: 240));
    expect(ImageDimensionProbe.measure(_jpegBytes(640, 480, marker: 0xC0)), (width: 640, height: 480));
    expect(ImageDimensionProbe.measure(_jpegBytes(1024, 768, marker: 0xC2)), (width: 1024, height: 768));
    expect(ImageDimensionProbe.measure(_gifBytes(400, 300)), (width: 400, height: 300));
    expect(ImageDimensionProbe.measure(_webpVp8Bytes(128, 96)), (width: 128, height: 96));
    expect(ImageDimensionProbe.measure(_webpVp8LBytes(512, 256)), (width: 512, height: 256));
    expect(ImageDimensionProbe.measure(_webpVp8XBytes(1920, 1080)), (width: 1920, height: 1080));

    expect(ImageDimensionProbe.measure(const []), isNull);
    expect(ImageDimensionProbe.measure(const [1, 2, 3, 4, 5]), isNull);
    expect(ImageDimensionProbe.measure(const [0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x02]), isNull);
    expect(ImageDimensionProbe.detectImageExtension(_webpVp8LBytes(64, 64)), '.webp');
  });

  test('ChapterAssetStoreExt 安全存储读写、路径穿越拦截与按需回填', () async {
    final png = _pngBytes(120, 90);
    final written = await fileStore.writeBookAsset('book/../../id', 'img_0001.png', png);
    expect(written.existsSync(), isTrue);
    expect(p.basename(written.parent.path), 'assets');
    expect(await fileStore.readBookAssetBytes('book/../../id', 'img_0001.png'), png);
    expect(await fileStore.listBookAssetNames('book/../../id'), ['img_0001.png']);

    expect(await fileStore.resolveBookAssetFile('book/../../id', '../secret.png'), isNull);
    expect(await fileStore.readBookAssetBytes('book/../../id', 'evil.exe'), isNull);
    await expectLater(fileStore.writeBookAsset('b1', '../escape.png', png), throwsArgumentError);

    final ensured = await fileStore.ensureBookAssetFile(
      'book/../../id',
      'img_0002.webp',
      fallbackBytes: _webpVp8LBytes(80, 80),
    );
    expect(ensured?.existsSync(), isTrue);
  });

  test('EPUB 图文混排抽取：顺序段落、SVG 整页插图章保留、<24px 与配额拦截及资产落盘', () async {
    final scenePng = _pngBytes(800, 600);
    final svgWebp = _webpVp8XBytes(1200, 1600);
    final epubBytes = _buildIllustratedEpub(scenePng, svgWebp, _gifBytes(1, 1));

    final book = await importService.importFromBytes('图文测试.epub', epubBytes);
    expect(book.totalChapters, 3);

    const pipeline = ContentPipeline();
    final ch0Paras = pipeline.parseCachedText((await fileStore.readChapter(book.id, 0))!);
    expect(ch0Paras, [
      '\u3000\u3000清晨的码头：保留<尖括号>与 & 符号。',
      '[[yw_img:img_0001.png|800x600|码头 晨雾]]',
      '\u3000\u3000船只缓缓驶离灯塔。',
    ]);

    // 第 2 章仅包含纯 SVG 整页插图（无文字），必须保留不可跳过
    final ch1Paras = pipeline.parseCachedText((await fileStore.readChapter(book.id, 1))!);
    expect(ch1Paras, ['[[yw_img:img_0002.webp|1200x1600|整页插图]]']);

    // 第 3 章中的 1x1 跟踪像素必须被过滤
    final ch2Paras = pipeline.parseCachedText((await fileStore.readChapter(book.id, 2))!);
    expect(ch2Paras, ['\u3000\u3000尾声只保留正文。']);

    expect(await fileStore.readBookAssetBytes(book.id, 'img_0001.png'), scenePng);
    expect(await fileStore.readBookAssetBytes(book.id, 'img_0002.webp'), svgWebp);
    expect(await fileStore.listBookAssetNames(book.id), ['img_0001.png', 'img_0002.webp']);

    final tightCtx = EpubIllustrationContext(maxSingleImageBytes: 32, maxTotalImageBytes: 40);
    final bigArchive = Archive()
      ..addFile(ArchiveFile('OEBPS/images/big.png', 40, _pngBytes(100, 100)..addAll(List.filled(16, 0))));
    expect(
      tightCtx.resolveImage(
        chapterDir: 'OEBPS/text',
        rawSrc: '../images/big.png',
        alt: '',
        lookup: (path) => bigArchive.findFile(path),
        budget: EpubByteBudget(maxUncompressedBytes: 1024 * 1024),
      ),
      isNull,
    );
  });

  test('TXT 自定义分章前 200KB 快速预览、预设与正则拦截', () {
    final buf = StringBuffer();
    for (var i = 1; i <= 35; i++) {
      buf.writeln('第 $i 章 云起风涌');
      buf.writeln('${'微风拂过青石巷，古老屋檐下的风铃清脆作响。' * 140}\n');
    }
    final bigBytes = utf8.encode(buf.toString());
    expect(bigBytes.length, greaterThan(200 * 1024));

    final preview = TxtSplitPreviewEngine.previewFromBytes(bytes: bigBytes, preset: TxtSplitRulePreset.standardChinese);
    expect(preview.hasError, isFalse);
    expect(preview.isTruncated, isTrue);
    expect(preview.sampledBytes, lessThanOrEqualTo(TxtSplitPreviewEngine.maxPreviewBytes));
    expect(preview.chapterTitles.length, 20);
    expect(preview.chapterTitles.first, '第 1 章 云起风涌');
    expect(preview.chapterTitles.any((t) => t.contains('\uFFFD')), isFalse);

    expect(
      TxtSplitPreviewEngine.previewFromBytes(
        bytes: utf8.encode('001 初遇\n正文甲。\n002 相伴\n正文乙。'),
        preset: TxtSplitRulePreset.numericIndex,
      ).chapterTitles,
      ['001 初遇', '002 相伴'],
    );
    expect(
      TxtSplitPreviewEngine.previewFromBytes(
        bytes: utf8.encode('Chapter 1 Dawn\nHello world.\nChapter 2 Dusk\nGoodbye.'),
        preset: TxtSplitRulePreset.englishChapter,
      ).chapterTitles,
      ['Chapter 1 Dawn', 'Chapter 2 Dusk'],
    );

    final lenPreview = TxtSplitPreviewEngine.previewFromBytes(
      bytes: utf8.encode('第一段文字内容。\n' * 40),
      preset: TxtSplitRulePreset.fixedLength,
      autoSliceChars: 120,
    );
    expect(lenPreview.usedAutoSliceFallback, isTrue);
    expect(lenPreview.chapterTitles.first, '第 1 节');

    expect(TxtSplitPreviewEngine.previewFromBytes(bytes: utf8.encode('【01】\n正文'), customPattern: '[unclosed(').hasError, isTrue);
    expect(TxtSplitPreviewEngine.previewFromBytes(bytes: utf8.encode('【01】\n正文'), customPattern: r'^(a+)+$').hasError, isTrue);
    expect(TxtSplitPreviewEngine.previewFromBytes(bytes: utf8.encode('【01】\n正文'), customPattern: '   ').hasError, isTrue);
  });

  test('TXT 重分章与重新导入保留 groupId、阅读进度并同步重映射书签与批注，支持封面更换', () async {
    const rawNovel =
        '引子\n夜幕低垂，海风吹过灯塔。\n'
        '【00】港湾旧事\n老船长正在擦拭铜制罗盘。\n'
        '§01 雾港启程\n船笛响起，白雾漫过栈桥与石阶。\n'
        '§02 灯塔微光\n远方的海岸线浮现出一抹微弱亮光。';
    final bytes = utf8.encode(rawNovel);
    final grp = await db.createShelfGroup('精校藏书');

    // 首次用仅匹配 § 的自定义规则导入：§01 位于 index 1，§02 位于 index 2
    final imported = await importService.importFromBytes('雾港之书.txt', bytes, customPattern: r'^§\d+\s+.+$');
    expect(imported.totalChapters, 3);
    expect((await db.getChaptersByBook(imported.id))[1].title, '§01 雾港启程');

    await db.assignBooksToGroup([imported.id], grp.id);
    await db.updateReadingProgress(bookId: imported.id, chapterIndex: 1, chapterTitle: '§01 雾港启程', charOffset: 6);
    await db.addBookmark(bookId: imported.id, chapterIndex: 2, chapterTitle: '  §02   灯塔微光 ', charOffset: 10);
    final activeAnn = await db.upsertAnnotation(
      bookId: imported.id,
      chapterIndex: 1,
      chapterTitle: '  §01   雾港启程 ',
      startOffset: 2,
      endOffset: 10,
      quote: '船笛响起',
      updatedAt: 1000,
    );
    final deletedAnn = await db.upsertAnnotation(
      bookId: imported.id,
      chapterIndex: 1,
      chapterTitle: '§01 雾港启程',
      startOffset: 12,
      endOffset: 18,
      quote: '墓碑记录',
      updatedAt: 1500,
      isDeleted: true,
    );

    // 无源文件重分章：新规则识别出 引子 与 【00】港湾旧事，使 §01 顺延至 index 2、§02 顺延至 index 3
    final resplitBook = await importService.resplitExistingTxtBook(
      imported.id,
      customPattern: r'^(?:引子|【\d+】.*|§\d+.*)$',
    );
    final chs = await db.getChaptersByBook(imported.id);
    final idx01 = chs.indexWhere((c) => c.title == '§01 雾港启程');
    final idx02 = chs.indexWhere((c) => c.title == '§02 灯塔微光');
    expect(idx01, 2);
    expect(idx02, 3);

    expect(resplitBook.groupId, grp.id);
    expect(resplitBook.hasEverRead, isTrue);
    expect(resplitBook.currentChapterIndex, idx01);
    expect(resplitBook.currentChapterTitle, '§01 雾港启程');

    final bms = await db.getBookmarksByBook(imported.id);
    expect(bms.single.chapterIndex, idx02);
    expect(bms.single.chapterTitle, '§02 灯塔微光');
    final activeAfter = (await db.getBookAnnotations(imported.id)).single;
    expect(activeAfter.id, activeAnn.id);
    expect(activeAfter.chapterIndex, idx01);

    final tombstone = (await db.getAllAnnotationsForSync()).firstWhere((a) => a.id == deletedAnn.id);
    expect(tombstone.isDeleted, isTrue);
    expect(tombstone.chapterIndex, 1);
    expect(tombstone.updatedAt, 1500);

    final updatedCoverBook = await importService.updateBookCoverBytes(bookId: imported.id, bytes: _pngBytes(200, 300));
    expect(updatedCoverBook.coverUrl, startsWith(kLocalCoverScheme));
    expect(updatedCoverBook.coverUrl, endsWith('.png'));
    expect((await fileStore.resolveLocalCoverFile(updatedCoverBook.coverUrl))?.existsSync(), isTrue);
  });
}

List<int> _pngBytes(int w, int h) => [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
      (w >> 24) & 0xFF, (w >> 16) & 0xFF, (w >> 8) & 0xFF, w & 0xFF,
      (h >> 24) & 0xFF, (h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF,
    ];

List<int> _gifBytes(int w, int h) => [0x47, 0x49, 0x46, 0x38, 0x39, 0x61, w & 0xFF, w >> 8, h & 0xFF, h >> 8];

List<int> _jpegBytes(int w, int h, {int marker = 0xC0}) => [
      0xFF, 0xD8, 0xFF, 0xE1, 0, 6, 0x45, 0x78, 0x69, 0x66, 0xFF, marker, 0, 11, 8,
      h >> 8, h & 0xFF, w >> 8, w & 0xFF, 1, 1, 17, 0, 0xFF, 0xD9,
    ];

List<int> _webpVp8Bytes(int w, int h) => [
      0x52, 0x49, 0x46, 0x46, 22, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20, 10, 0, 0, 0,
      0, 0, 0, 0x9D, 0x01, 0x2A, w & 0xFF, (w >> 8) & 0x3F, h & 0xFF, (h >> 8) & 0x3F,
    ];

List<int> _webpVp8LBytes(int w, int h) {
  final bits = (((h - 1) & 0x3FFF) << 14) | ((w - 1) & 0x3FFF);
  return [
    0x52, 0x49, 0x46, 0x46, 17, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x4C, 5, 0, 0, 0, 0x2F,
    bits & 0xFF, (bits >> 8) & 0xFF, (bits >> 16) & 0xFF, (bits >> 24) & 0xFF,
  ];
}

List<int> _webpVp8XBytes(int w, int h) => [
      0x52, 0x49, 0x46, 0x46, 22, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x58, 10, 0, 0, 0,
      0, 0, 0, 0, (w - 1) & 0xFF, ((w - 1) >> 8) & 0xFF, ((w - 1) >> 16) & 0xFF,
      (h - 1) & 0xFF, ((h - 1) >> 8) & 0xFF, ((h - 1) >> 16) & 0xFF,
    ];

List<int> _buildIllustratedEpub(List<int> png, List<int> webp, List<int> gif) {
  final archive = Archive()
    ..addFile(ArchiveFile('OEBPS/images/scene1.png', png.length, png))
    ..addFile(ArchiveFile('OEBPS/images/fullpage.webp', webp.length, webp))
    ..addFile(ArchiveFile('OEBPS/images/pixel.gif', gif.length, gif));
  void addText(String name, String text) {
    final b = utf8.encode(text);
    archive.addFile(ArchiveFile(name, b.length, b));
  }
  addText('mimetype', 'application/epub+zip');
  addText('META-INF/container.xml', '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>');
  addText('OEBPS/content.opf', '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>图文集</dc:title><dc:creator>江雪</dc:creator></metadata>
  <manifest>
    <item id="c0" href="text/c0.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1" href="text/c1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="text/c2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c0"/><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''');
  addText('OEBPS/text/c0.xhtml', '<html><body><h1>第一章 晨雾</h1><p>清晨的码头：保留&lt;尖括号&gt;与 &amp; 符号。</p><figure><img src="../images/scene1.png" alt="码头|晨雾"/></figure><p>船只缓缓驶离灯塔。</p></body></html>');
  addText('OEBPS/text/c1.xhtml', '<html><head><title>插画页</title></head><body><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"><image xlink:href="../images/fullpage.webp" alt="整页插图"/></svg></body></html>');
  addText('OEBPS/text/c2.xhtml', '<html><body><p>尾声只保留正文。<img src="../images/pixel.gif" alt="tracker"/></p></body></html>');
  return ZipEncoder().encode(archive)!;
}
