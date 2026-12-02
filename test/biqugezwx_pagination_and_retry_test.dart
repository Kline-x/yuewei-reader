import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_download_sheet.dart';
import 'package:yuewei_reader/features/sources/data/builtin_sources.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/rule_evaluator.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';

void main() {
  group('笔趣阁ZWX 分页规则、锚点防环与分页重试', () {
    test('RuleEvaluator.resolveUrl 拦截纯页内锚点与伪协议', () {
      const base = 'https://www.biqugezwx.com/605/';
      expect(RuleEvaluator.resolveUrl(base, '#'), '');
      expect(RuleEvaluator.resolveUrl(base, '#top'), '');
      expect(RuleEvaluator.resolveUrl(base, 'javascript:void(0)'), '');
      expect(
        RuleEvaluator.resolveUrl(base, '/605/2'),
        'https://www.biqugezwx.com/605/2',
      );
      expect(
        RuleEvaluator.resolveUrl(base, '/605/501415_2.html'),
        'https://www.biqugezwx.com/605/501415_2.html',
      );
    });

    test('builtin_biqugezwx 完整抓取多页目录（止步于 #）与多页正文（止步于下一章）并支持瞬态重试', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var page2FailuresRemaining = 1;
      var visitedAnchors = 0;
      var fetchedNextChapter = false;

      server.listen((req) async {
        final path = req.uri.path;
        if (req.uri.toString().contains('#')) visitedAnchors++;

        if (path == '/605/') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.html
            ..write('''
<div class="item"><img src="/cover.jpg" /><div class="itemtxt"><h1><a href="/605/">斗破苍穹</a></h1><a href="/author">作者：天蚕土豆</a></div></div>
<div class="des">斗气大陆简介</div>
<div id="list"><ul>
  <li><a href="/605/501415.html">第1章 陨落的天才</a></li>
  <li><a href="/605/501416.html">第2章 斗气大陆</a></li>
</ul></div>
<div id="pages"><ul><a class="gl" href="#">上一页</a> 1/2 <a class="gr" href="/605/2">下一页</a></ul></div>
''');
        } else if (path == '/605/2') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.html
            ..write('''
<div id="list"><ul>
  <li><a href="/605/502415.html">第1001章 完整续集</a></li>
</ul></div>
<div id="pages"><ul><a class="gl" href="/605/1">上一页</a> 2/2 <a class="gr" href="#">下一页</a></ul></div>
''');
        } else if (path == '/605/501415.html') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.html
            ..write('''
<div class="con">第1章 陨落的天才<br/><br/>第一页正文内容。<br/><br/></div>
<div class="prenext"><span><a href="/605/">上一章</a></span><a href="/605/">目录</a><span><a href="/605/501415_2.html">下一页</a></span></div>
''');
        } else if (path == '/605/501415_2.html') {
          if (page2FailuresRemaining > 0) {
            page2FailuresRemaining--;
            req.response.statusCode = 500;
          } else {
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.html
              ..write('''
<div class="con">第二页正文接续。<br/><br/></div>
<div class="prenext"><span><a href="/605/501415_1.html">上一页</a></span><a href="/605/">目录</a><span><a href="/605/501415_3.html">下一页</a></span></div>
''');
          }
        } else if (path == '/605/501415_3.html') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.html
            ..write('''
<div class="con">第三页终章结尾（本章完）。<br/><br/></div>
<div class="prenext"><span><a href="/605/501415_2.html">上一页</a></span><a href="/605/">目录</a><span><a href="/605/501416.html">下一章</a></span></div>
''');
        } else if (path == '/605/501416.html') {
          fetchedNextChapter = true;
          req.response
            ..statusCode = 200
            ..write('<div class="con">第二章误抓标记</div>');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final base = 'http://127.0.0.1:${server.port}';
      final zwx = BuiltinSources.all.firstWhere((e) => e.id == 'builtin_biqugezwx');
      expect(zwx.toc.nextPageUrl.selector, contains('下一页'));
      expect(zwx.chapter.nextPageUrl.selector, contains('下一页'));

      final localRule = BookSourceRule(
        id: zwx.id,
        name: zwx.name,
        baseUrl: base,
        charset: zwx.charset,
        search: zwx.search,
        detail: zwx.detail,
        toc: zwx.toc,
        chapter: zwx.chapter,
      );

      final crawler = SourceCrawlerService(httpClient: AppHttpClient());
      final tocRes = await crawler.fetchBookDetailAndToc(localRule, '$base/605/');
      expect(tocRes.chapters.length, 3);
      expect(tocRes.chapters.last.title, '第1001章 完整续集');
      expect(visitedAnchors, 0);

      final paras = await crawler.fetchChapterParagraphs(
        localRule,
        '$base/605/501415.html',
        chapterTitle: '第1章 陨落的天才',
      );
      expect(fetchedNextChapter, isFalse);
      expect(
        paras.map((e) => e.trim()).toList(),
        ['第一页正文内容。', '第二页正文接续。', '第三页终章结尾（本章完）。'],
      );

      // 模拟第 2 页永久失败，验证抛出异常而不会返回残缺第 1 页去污染磁盘缓存
      page2FailuresRemaining = 10;
      await expectLater(
        () => crawler.fetchChapterParagraphs(localRule, '$base/605/501415.html'),
        throwsA(anything),
      );
    });

    testWidgets('ReaderDownloadSheet 在线书显示重抓当前章按钮，本地书隐藏', (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      var reloaded = false;

      Widget wrap(Widget child) => ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
              home: Scaffold(body: child),
            ),
          );

      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (ctx) => Column(
              children: [
                TextButton(
                  onPressed: () => ReaderDownloadSheet.show(
                    ctx,
                    bookId: 'b1',
                    bookTitle: '斗破苍穹',
                    totalChapters: 100,
                    currentChapterIndex: 0,
                    onReloadCurrentChapter: () async {
                      reloaded = true;
                    },
                  ),
                  child: const Text('打开在线'),
                ),
                TextButton(
                  onPressed: () => ReaderDownloadSheet.show(
                    ctx,
                    bookId: 'b_local',
                    bookTitle: '本地藏书',
                    totalChapters: 10,
                    currentChapterIndex: 0,
                  ),
                  child: const Text('打开本地'),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开在线'));
      await tester.pumpAndSettle();
      expect(find.text('重抓当前章（刷新完整内容）'), findsOneWidget);
      await tester.tap(find.text('重抓当前章（刷新完整内容）'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      expect(reloaded, isTrue);

      await tester.tap(find.text('打开本地'));
      await tester.pumpAndSettle();
      expect(find.text('重抓当前章（刷新完整内容）'), findsNothing);

      // 主动销毁含 Drift StreamBuilder 的 Widget 树并冲刷 markAsClosed 的 0 秒 Timer
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      await db.close();
    });
  });
}
