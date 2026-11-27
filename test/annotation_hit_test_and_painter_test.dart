import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/features/reader/domain/annotation_styles.dart';
import 'package:yuewei_reader/features/reader/domain/chapter_offset_mapper.dart';
import 'package:yuewei_reader/features/reader/engine/page_models.dart';
import 'package:yuewei_reader/features/reader/engine/reader_page_slot.dart';
import 'package:yuewei_reader/features/reader/engine/reader_scroll_layout.dart';
import 'package:yuewei_reader/features/reader/engine/typography_engine.dart';
import 'package:yuewei_reader/features/reader/presentation/dual_page_painter.dart';
import 'package:yuewei_reader/features/reader/presentation/page_painter.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_annotation_painter.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_text_hit_tester.dart';

Annotation _makeAnn({
  required String id, required int start, required int end,
  String colorKey = 'amber', String styleKey = 'highlight', int chapterIndex = 0,
}) =>
    Annotation(
      id: id, bookId: 'b_test', chapterIndex: chapterIndex, chapterTitle: '第${chapterIndex + 1}章',
      startOffset: start, endOffset: end, quote: '测试引文', note: '',
      colorKey: colorKey, styleKey: styleKey,
      createdAt: 1700000000000, updatedAt: 1700000000000, isDeleted: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChapterOffsetMapper 字符偏移映射与智能选词单测', () {
    test('段落起止映射、跨段截取、Emoji代理对保护与中英文智能选词', () {
      const paras = ['\u3000\u3000Hello World你好世界。', '\u3000\u3000山风吹拂着🌟古塔石阶！'];
      final starts = ChapterOffsetMapper.paragraphStartOffsets(paras);
      expect(starts, [0, paras[0].length + 1]);
      expect(ChapterOffsetMapper.paragraphIndexAtOffset(paras, 2), 0);
      expect(ChapterOffsetMapper.paragraphIndexAtOffset(paras, starts[1] + 3), 1);

      final enRange = ChapterOffsetMapper.smartWordRangeAt(paras, 3);
      expect(ChapterOffsetMapper.extractQuote(paras, enRange.start, enRange.end), 'Hello');

      final zhRange = ChapterOffsetMapper.smartWordRangeAt(paras, 13);
      expect(ChapterOffsetMapper.extractQuote(paras, zhRange.start, zhRange.end), '你好');

      final emojiPos = starts[1] + 7;
      final full = ChapterOffsetMapper.joinParagraphs(paras);
      expect(ChapterOffsetMapper.alignUtf16Boundary(full, emojiPos + 1), emojiPos);
      final stepped = ChapterOffsetMapper.stepByCluster(full, emojiPos, delta: 1);
      expect(full.substring(emojiPos, stepped), '🌟');

      final cross = ChapterOffsetMapper.extractQuote(paras, 13, starts[1] + 4);
      expect(cross, '你好世界。\n山风');
    });
  });

  group('ReaderTextHitTester 单页/双页/滚动坐标命中与批注碰撞', () {
    test('单页坐标反向映射精确命中、选区矩形计算及批注热区匹配', () {
      const paras = ['\u3000\u3000晨雾漫过青石板路，远方古寺传来了第一声钟鸣。', '\u3000\u3000旅人背起行囊走向天明。'];
      const cfg = TypographyConfig(fontSize: 18.0, viewportWidth: 380.0, viewportHeight: 720.0);
      final pages = const TypographyEngine().paginate(paragraphs: paras, chapterTitle: '第一章', config: cfg);
      final item = PageRenderItem(
        chapterIndex: 0, chapterTitle: '第一章', page: pages.first, totalPagesInChapter: pages.length, bookTitle: '测试书',
      );

      const start = 5;
      const end = 10;
      final rects = ReaderTextHitTester.computePageSelectionRects(item: item, config: cfg, startOffset: start, endOffset: end);
      expect(rects, isNotEmpty);

      final center = rects.first.center;
      final hitOff = ReaderTextHitTester.hitTestPageOffset(item: item, config: cfg, localPos: center);
      expect(hitOff, isNotNull);
      expect(hitOff!, inInclusiveRange(start, end));
      expect(ReaderTextHitTester.hitTestPageOffset(item: item, config: cfg, localPos: const Offset(100, 10)), isNull);

      final outer = _makeAnn(id: 'outer', start: 2, end: 15);
      final inner = _makeAnn(id: 'inner', start: start, end: end);
      final hitAnn = ReaderTextHitTester.hitTestPageAnnotation(
        item: item, config: cfg, localPos: center, annotations: [outer, inner],
      );
      expect(hitAnn?.id, 'inner');
    });

    test('双页对开模式左栏、中缝书脊拒识与右栏选区精确计算', () {
      final paras = List.generate(14, (i) => '\u3000\u3000第${i + 1}段：海风吹拂着灯塔檐角，浪花轻轻拍打港口石堤。');
      const colCfg = TypographyConfig(fontSize: 18.0, viewportWidth: 360.0, viewportHeight: 540.0);
      final pages = const TypographyEngine().paginate(paragraphs: paras, chapterTitle: '双页测试章', config: colCfg);
      expect(pages.length, greaterThanOrEqualTo(2));

      final item = PageRenderItem(
        chapterIndex: 0, chapterTitle: '双页测试章', page: pages[0], rightPage: pages[1],
        totalPagesInChapter: pages.length, bookTitle: '双页书', isDualPage: true, spineWidth: 28.0,
      );

      final rStart = pages[1].charStart + 2;
      final rEnd = (rStart + 4).clamp(rStart + 1, pages[1].charEnd);
      final rightRects = ReaderTextHitTester.computePageSelectionRects(
        item: item, config: colCfg, startOffset: rStart, endOffset: rEnd,
      );
      expect(rightRects, isNotEmpty);
      expect(rightRects.first.left, greaterThanOrEqualTo(388.0));

      final hitRight = ReaderTextHitTester.hitTestPageOffset(item: item, config: colCfg, localPos: rightRects.first.center);
      expect(hitRight, isNotNull);
      expect(hitRight!, inInclusiveRange(rStart, rEnd));
      expect(ReaderTextHitTester.hitTestPageOffset(item: item, config: colCfg, localPos: const Offset(374.0, 260.0)), isNull);
    });

    test('连续滚动模式坐标命中、跨滚动偏移矩形测算与批注命中', () {
      const paras = ['\u3000\u3000第一段微风轻拂湖畔垂柳。', '\u3000\u3000第二段星光倒映在安静的水面之上。'];
      const block = ChapterBlock(chapterIndex: 0, chapterTitle: '滚动测试', paragraphs: paras);
      const cfg = TypographyConfig(fontSize: 18.0, viewportWidth: 380.0, viewportHeight: 640.0);
      final layout = ReaderScrollLayout.measureChapter(block: block, config: cfg, showDivider: false);
      final layouts = {0: layout};
      const blocks = [block];
      const blockStartY = [0.0];
      final starts = ChapterOffsetMapper.paragraphStartOffsets(paras);
      final targetStart = starts[1] + 2;
      final targetEnd = starts[1] + 6;

      final rectsAtZero = ReaderTextHitTester.computeScrollSelectionRects(
        chapterIndex: 0, startOffset: targetStart, endOffset: targetEnd,
        scrollOffset: 0.0, topPadding: cfg.topPadding, blocks: blocks, blockStartY: blockStartY,
        layouts: layouts, config: cfg, textScaler: TextScaler.noScaling,
      );
      expect(rectsAtZero, isNotEmpty);

      final hit = ReaderTextHitTester.hitTestScrollOffset(
        localPos: rectsAtZero.first.center, scrollOffset: 0.0, topPadding: cfg.topPadding,
        blocks: blocks, blockStartY: blockStartY, layouts: layouts, config: cfg, textScaler: TextScaler.noScaling,
      );
      expect(hit?.chapterIndex, 0);
      expect(hit!.charOffset, inInclusiveRange(targetStart, targetEnd));

      final rectsScrolled = ReaderTextHitTester.computeScrollSelectionRects(
        chapterIndex: 0, startOffset: targetStart, endOffset: targetEnd,
        scrollOffset: 20.0, topPadding: cfg.topPadding, blocks: blocks, blockStartY: blockStartY,
        layouts: layouts, config: cfg, textScaler: TextScaler.noScaling,
      );
      expect(rectsScrolled.first.top, closeTo(rectsAtZero.first.top - 20.0, 0.01));

      final hitAnn = ReaderTextHitTester.hitTestScrollAnnotation(
        localPos: rectsAtZero.first.center, scrollOffset: 0.0, topPadding: cfg.topPadding,
        blocks: blocks, blockStartY: blockStartY, layouts: layouts, config: cfg, textScaler: TextScaler.noScaling,
        annotationsByChapter: {0: [_makeAnn(id: 's1', start: targetStart, end: targetEnd)]},
      );
      expect(hitAnn?.id, 's1');
    });
  });

  group('4 色 × 3 样式渲染无异常与矢量缓存键隔离校验', () {
    testWidgets('单页、双页与滚动段落画笔全排列渲染均无异常且缓存键自动刷新', (tester) async {
      const paras = ['\u3000\u3000春水初生春林初盛，十里春风拂过长街柳巷，远处楼台灯火逐一亮起。', '\u3000\u3000第二段验证所有颜色与样式的叠加与并发绘制稳定性。'];
      const cfg = TypographyConfig(fontSize: 18.0, viewportWidth: 380.0, viewportHeight: 620.0);
      final pages = const TypographyEngine().paginate(paragraphs: paras, chapterTitle: '绘测章', config: cfg);

      final allAnns = <Annotation>[];
      var offsetCursor = 2;
      for (final color in AnnotationColor.values) {
        for (final style in AnnotationStyle.values) {
          allAnns.add(_makeAnn(
            id: '${color.key}_${style.key}', start: offsetCursor, end: offsetCursor + 2,
            colorKey: color.key, styleKey: style.key,
          ));
          offsetCursor += 2;
        }
      }

      for (final theme in [ReaderPaperTheme.porcelainWhite, ReaderPaperTheme.oledInk]) {
        final rec = ui.PictureRecorder();
        PagePainter.drawPage(
          Canvas(rec), const Size(380, 620), page: pages.first, totalPages: pages.length,
          chapterTitle: '绘测章', bookTitle: '画笔书', config: cfg, theme: theme, annotations: allAnns,
        );
        rec.endRecording().dispose();

        final spreadRec = ui.PictureRecorder();
        DualPagePainter.drawSpread(
          Canvas(spreadRec), const Size(788, 620), leftPage: pages.first,
          rightPage: pages.length > 1 ? pages[1] : null, totalPages: pages.length,
          chapterTitle: '绘测章', bookTitle: '画笔书', config: cfg, theme: theme, spineWidth: 28.0, annotations: allAnns,
        );
        spreadRec.endRecording().dispose();
      }

      final cache = DualPagePictureCache();
      final slot = PageRenderItem(
        chapterIndex: 0, chapterTitle: '绘测章', page: pages.first, totalPagesInChapter: pages.length, bookTitle: '画笔书',
      );
      final p1 = cache.obtain(slot, cfg, ReaderPaperTheme.porcelainWhite, const Size(380, 620), annotations: [allAnns.first]);
      final p2 = cache.obtain(slot, cfg, ReaderPaperTheme.porcelainWhite, const Size(380, 620), annotations: [allAnns.last]);
      expect(identical(p1, p2), isFalse);
      cache.clear();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: [
            SizedBox(
              width: 380, height: 300,
              child: CustomPaint(
                painter: PagePainter(
                  page: pages.first, totalPages: pages.length, chapterTitle: '绘测章',
                  bookTitle: '画笔书', config: cfg, theme: ReaderPaperTheme.warmParchment, annotations: allAnns,
                ),
              ),
            ),
            CustomPaint(
              painter: ScrollParagraphAnnotationPainter(
                paragraphText: paras.first, paraStartOffset: 0,
                bodyStyle: TypographyEngine.bodyStyle(cfg, Colors.black),
                contentWidth: cfg.contentWidth, textScaler: TextScaler.noScaling,
                annotations: allAnns, activeSelectionRange: (start: 2, end: 8),
                theme: ReaderPaperTheme.porcelainWhite, passBackground: true,
              ),
              foregroundPainter: ScrollParagraphAnnotationPainter(
                paragraphText: paras.first, paraStartOffset: 0,
                bodyStyle: TypographyEngine.bodyStyle(cfg, Colors.black),
                contentWidth: cfg.contentWidth, textScaler: TextScaler.noScaling,
                annotations: allAnns, activeSelectionRange: null,
                theme: ReaderPaperTheme.porcelainWhite, passBackground: false,
              ),
              child: Text(paras.first, style: TypographyEngine.bodyStyle(cfg, Colors.black)),
            ),
          ]),
        ),
      ));
      expect(tester.takeException(), isNull);
    });
  });
}
