import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/features/sources/data/builtin_sources.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/engine/book_metadata_sanitizer.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';

typedef _MockResp = ({
  int status,
  List<int> bytes,
  String contentType,
  String? location,
});

class _MapHttpAdapter implements HttpClientAdapter {
  _MapHttpAdapter(this.routes);
  final Map<String, _MockResp> routes;
  final List<String> recordedRequests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = '${options.method.toUpperCase()} ${options.uri}';
    recordedRequests.add(key);
    final entry = routes[key] ?? routes[options.uri.toString()];
    if (entry == null) return ResponseBody.fromBytes(const [], 404);
    return ResponseBody.fromBytes(
      entry.bytes,
      entry.status,
      headers: {
        Headers.contentTypeHeader: [entry.contentType],
        if (entry.location != null) 'location': [entry.location!],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

({SourceCrawlerService crawler, _MapHttpAdapter adapter}) _buildMockCrawler(
  Map<String, _MockResp> routes,
) {
  final adapter = _MapHttpAdapter(routes);
  final dio = Dio(BaseOptions(
    followRedirects: true,
    maxRedirects: 5,
    responseType: ResponseType.bytes,
    validateStatus: (s) => s != null && s < 500,
  ))
    ..httpClientAdapter = adapter;
  return (
    crawler: SourceCrawlerService(httpClient: AppHttpClient(dio: dio)),
    adapter: adapter,
  );
}

_MockResp _gbkPage(String html) => (
      status: 200,
      bytes: gbk.encode(html),
      contentType: 'text/html; charset=gbk',
      location: null,
    );

_MockResp _utf8Page(String html) => (
      status: 200,
      bytes: utf8.encode(html),
      contentType: 'text/html; charset=utf-8',
      location: null,
    );

_MockResp _redirect302(String location) => (
      status: 302,
      bytes: const [],
      contentType: 'text/html',
      location: location,
    );

void main() {
  group('3Q读书网 builtin_3qdu 全链路规则与 POST 302 跟随', () {
    test('builtin_3qdu：GBK POST 搜索→分页目录排除最新推荐→两页正文无痕拼接止步于下一章', () async {
      final qdu = BuiltinSources.all.firstWhere((s) => s.id == 'builtin_3qdu');
      final env = _buildMockCrawler({
        'POST https://www.3qdu.org/search/': _gbkPage(
          '<div class="search_box">'
          '<p class="search_list"><a href="/xiaoshuo/534022/">'
          '<span class="hot">密教家族到神国王朝</span></a></p></div>',
        ),
        'GET https://www.3qdu.org/xiaoshuo/534022/': _gbkPage(
          '<head>'
          '<meta property="og:title" content="密教家族到神国王朝"/>'
          '<meta property="og:novel:author" content="冰镇可乐猫"/>'
          '<meta property="og:description" content="卡尔醒来时沦为瓶中残缺邪神。"/>'
          '<meta property="og:image" content="https://tu.3qxsw.org/534.jpg"/>'
          '<meta property="og:novel:category" content="其他小说"/>'
          '<meta property="og:novel:status" content="连载"/>'
          '</head><body>'
          '<div class="introduce"><p class="bq"><span>更新：2025-04-28</span></p></div>'
          '<div class="catalogyb"><ul><li><a href="https://sk.3qdu.org/xiaoshuo/534022/999.html">完本感言</a></li></ul></div>'
          '<div class="ml_list"><div class="dirconone"><ul>'
          '<li class="chapter"><a href="/xiaoshuo/534022/1.html">第一章 我的复苏</a></li>'
          '</ul></div><div class="muluxiala"><span class="right"><a href="/xiaoshuo/534022_2/#all">下一页</a></span></div></div></body>',
        ),
        'GET https://www.3qdu.org/xiaoshuo/534022_2/#all': _gbkPage(
          '<div class="ml_list"><div class="dirconone"><ul>'
          '<li class="chapter"><a href="/xiaoshuo/534022/105940933.html">第226章 白骨之谷</a></li>'
          '<li class="chapter"><a href="/xiaoshuo/534022/105940937.html">第227章 迷雾杀局</a></li>'
          '</ul></div><div class="muluxiala"><span class="right"><a disabled="disabled">没有了</a></span></div></div>',
        ),
        'GET https://www.3qdu.org/xiaoshuo/534022/105940933.html': _gbkPage(
          '<div class="novelcontent"><p id="articlecontent">'
          '山谷中的崖壁完全由玉白色的物质构成。<br/><br/>'
          '已经苍老无比的百斯特子爵拄着拐杖说道。<script>ad();</script></p></div>'
          '<p class="nrset"><a href="/xiaoshuo/534022/105940933_2.html">下一页</a></p>',
        ),
        'GET https://www.3qdu.org/xiaoshuo/534022/105940933_2.html': _gbkPage(
          '<div class="novelcontent"><p id="articlecontent">'
          '拜恩缓缓点头，凝视着百斯特子爵沉睡之处。</p></div>'
          '<p class="nrset"><a href="/xiaoshuo/534022/105940937.html">下一章</a></p>',
        ),
      });

      final hits = await env.crawler.searchStream([qdu], '密教家族到神国王朝').toList();
      expect(hits, hasLength(1));
      expect(hits.single.title, '密教家族到神国王朝');
      expect(hits.single.bookUrl, 'https://www.3qdu.org/xiaoshuo/534022/');

      final detailRes =
          await env.crawler.fetchBookDetailAndToc(qdu, hits.single.bookUrl);
      expect(detailRes.detail.title, '密教家族到神国王朝');
      expect(detailRes.detail.author, '冰镇可乐猫');
      expect(detailRes.detail.category, '其他小说');
      expect(detailRes.detail.lastUpdateTime, '2025-04-28');
      expect(detailRes.detail.latestChapter, '完本感言');
      expect(detailRes.chapters.map((c) => c.title).toList(), [
        '第一章 我的复苏',
        '第226章 白骨之谷',
        '第227章 迷雾杀局',
      ]);

      final paras = await env.crawler.fetchChapterParagraphs(
        qdu,
        detailRes.chapters[1].url,
        chapterTitle: detailRes.chapters[1].title,
      );
      expect(paras, [
        '\u3000\u3000山谷中的崖壁完全由玉白色的物质构成。',
        '\u3000\u3000已经苍老无比的百斯特子爵拄着拐杖说道。',
        '\u3000\u3000拜恩缓缓点头，凝视着百斯特子爵沉睡之处。',
      ]);
    });

    test('AppHttpClient POST 遇 302 自动转 GET 跟随并拦截循环重定向', () async {
      final env = _buildMockCrawler({
        'POST https://ok.test/search': _redirect302('/book/1.html'),
        'GET https://ok.test/book/1.html': _gbkPage('<html><body>成功</body></html>'),
        'POST https://loop.test/s': _redirect302('https://loop.test/b'),
        'GET https://loop.test/b': _redirect302('https://loop.test/s'),
      });
      final res = await env.crawler.httpClient.fetchText(
        'https://ok.test/search',
        method: 'POST',
        body: 'q=test',
        charsetHint: 'gbk',
      );
      expect(res.finalUrl, 'https://ok.test/book/1.html');
      expect(res.body, contains('成功'));
      expect(env.adapter.recordedRequests.take(2).toList(), [
        'POST https://ok.test/search',
        'GET https://ok.test/book/1.html',
      ]);

      await expectLater(
        env.crawler.httpClient.fetchText('https://loop.test/s', method: 'POST'),
        throwsA(isA<DioException>()),
      );
    });

    test('builtin_douyinxs 与 builtin_shoujix：跳过顶部倒序最新章、过滤 nocover 占位图与两页正文拼接', () async {
      final dy = BuiltinSources.all.firstWhere((s) => s.id == 'builtin_douyinxs');
      final sj = BuiltinSources.all.firstWhere((s) => s.id == 'builtin_shoujix');
      String mkSearch(String bookPath) =>
          '<div class="novelslist2"><ul>'
          '<li><span class="s2"><b>作品名称</b></span><span class="s4"><b>作者</b></span></li>'
          '<li><span class="s2"><a href="$bookPath">密教家族到神国王朝</a></span>'
          '<span class="s3"><a href="${bookPath}9.html">完本感言</a></span>'
          '<span class="s4">冰镇可乐猫</span></li></ul></div>';
      String mkDetail(String base, String p2Path, String chPath) =>
          '<head><meta property="og:novel:book_name" content="密教家族到神国王朝"/>'
          '<meta property="og:novel:author" content="冰镇可乐猫"/>'
          '<meta property="og:image" content="$base/static/bqg/nocover.jpg"/>'
          '<meta property="og:novel:lastest_chapter_name" content="完本感言"/></head><body>'
          '<div id="list"><dl><dt>最新8章</dt><dd><a href="${chPath}9.html">完本感言</a></dd>'
          '<dt>正文</dt><dd><a href="${chPath}1.html">第1章 我的复苏</a></dd></dl></div>'
          '<a class="index-container-btn" href="$p2Path">下一页</a></body>';
      String mkTocP2(String chPath) =>
          '<div id="list"><dl><dt>最新8章</dt><dd><a href="${chPath}9.html">完本感言</a></dd>'
          '<dt>正文</dt><dd><a href="${chPath}226.html">第226章 白骨之谷</a></dd></dl></div>'
          '<a class="index-container-btn" href="javascript:void(0);">没有了</a>';

      final env = _buildMockCrawler({
        'POST https://www.douyinxs.com/search/': _utf8Page(mkSearch('/bqg/1241910/')),
        'GET https://www.douyinxs.com/bqg/1241910/': _utf8Page(mkDetail('https://www.douyinxs.com', '/bqg/1241910_2/', '/bqg/1241910/')),
        'GET https://www.douyinxs.com/bqg/1241910_2/': _utf8Page(mkTocP2('/bqg/1241910/')),
        'GET https://www.douyinxs.com/bqg/1241910/226.html': _utf8Page('<div class="bottem1"><a id="next" href="/bqg/1241910/226_2.html"> 下一页</a></div><article id="content"><p>百斯特子爵说道。</p></article>'),
        'GET https://www.douyinxs.com/bqg/1241910/226_2.html': _utf8Page('<div class="bottem1"><a id="next" href="/bqg/1241910/227.html">下一章</a></div><article id="content"><p>这座白玉山谷。</p></article>'),
        'POST https://www.shoujix.com/search/': _gbkPage(mkSearch('/shoujixs_206984/')),
        'GET https://www.shoujix.com/shoujixs_206984/': _gbkPage(mkDetail('https://www.shoujix.com', '/shoujixs_206984_2/', '/shoujixs_206984_')),
        'GET https://www.shoujix.com/shoujixs_206984_2/': _gbkPage(mkTocP2('/shoujixs_206984_')),
        'GET https://www.shoujix.com/shoujixs_206984_226.html': _gbkPage('<div class="bottem1"><a id="next" href="/shoujixs_206984_226_2.html"> 下一页</a></div><article id="content"><p>百斯特子爵说道。</p></article>'),
        'GET https://www.shoujix.com/shoujixs_206984_226_2.html': _gbkPage('<div class="bottem1"><a id="next" href="/shoujixs_206984_227.html">下一章</a></div><article id="content"><p>这座白玉山谷。</p></article>'),
      });

      for (final rule in [dy, sj]) {
        final hits = await env.crawler.searchStream([rule], '密教家族到神国王朝').toList();
        expect(hits, hasLength(1));
        expect(hits.single.author, '冰镇可乐猫');
        final res = await env.crawler.fetchBookDetailAndToc(rule, hits.single.bookUrl);
        expect(res.detail.coverUrl, isEmpty);
        expect(res.detail.latestChapter, '完本感言');
        expect(res.chapters.map((c) => c.title).toList(), ['第1章 我的复苏', '第226章 白骨之谷']);
        final paras = await env.crawler.fetchChapterParagraphs(rule, res.chapters[1].url, chapterTitle: res.chapters[1].title);
        expect(paras, ['\u3000\u3000百斯特子爵说道。', '\u3000\u3000这座白玉山谷。']);
      }
      expect(BookMetadataSanitizer.sanitizeCoverUrl('https://cdn.test/nocover.jpg?v=1'), isEmpty);
      expect(BookMetadataSanitizer.sanitizeCoverUrl('https://tu.3qxsw.org/534022s.jpg'), 'https://tu.3qxsw.org/534022s.jpg');
    });
  });

  group('内置源自动清理与跨简繁/中文章号换源对齐', () {
    test('ensureBuiltinSourcesSeeded 清理已下线未引用内置源且保护在架引用源与自定义源', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = SourceRepository(db: db, httpClient: AppHttpClient());
      await repo.ensureBuiltinSourcesSeeded();

      final sampleJson = BuiltinSources.all.first.toJsonString();
      await db.into(db.bookSources).insert(BookSourcesCompanion.insert(
            id: 'builtin_obsolete_unused',
            name: '废弃未引用源',
            baseUrl: 'https://unused.test',
            isBuiltin: const Value(true),
            ruleJson: sampleJson,
          ));
      await db.into(db.bookSources).insert(BookSourcesCompanion.insert(
            id: 'builtin_obsolete_used',
            name: '废弃但在架引用源',
            baseUrl: 'https://used.test',
            isBuiltin: const Value(true),
            ruleJson: sampleJson,
          ));
      await db.into(db.bookSources).insert(BookSourcesCompanion.insert(
            id: 'custom_keep',
            name: '用户自定义源',
            baseUrl: 'https://custom.test',
            isBuiltin: const Value(false),
            ruleJson: sampleJson,
          ));
      await db.into(db.books).insert(BooksCompanion.insert(
            id: 'b_keep',
            title: '在架书',
            cleanTitle: '在架书',
            sourceId: 'builtin_obsolete_used',
            bookUrl: 'https://used.test/1',
            updatedAt: DateTime.now(),
          ));

      await repo.ensureBuiltinSourcesSeeded();
      expect(await repo.getRuleById('builtin_obsolete_unused'), isNull);
      expect(await repo.getRuleById('builtin_obsolete_used'), isNotNull);
      expect(await repo.getRuleById('custom_keep'), isNotNull);
      expect(await repo.getRuleById('builtin_3qdu'), isNotNull);
    });

    test('SourceSearchHit.normalizeBookKey 统一简繁体并识别占位作者', () {
      expect(
        SourceSearchHit.normalizeBookKey('《密教家族到神國王朝》'),
        SourceSearchHit.normalizeBookKey('密教家族到神国王朝'),
      );
      expect(
        SourceSearchHit.normalizeBookKey('冰鎮可樂貓'),
        SourceSearchHit.normalizeBookKey('冰镇可乐猫'),
      );
      expect(SourceSearchHit.isPlaceholderAuthor('佚名'), isTrue);
      expect(SourceSearchHit.isPlaceholderAuthor(''), isTrue);
      expect(SourceSearchHit.isPlaceholderAuthor('冰鎮可樂貓'), isFalse);

      final agg = AggregatedBookMatch(
        cleanTitle: '密教家族到神国王朝',
        cleanAuthor: '冰镇可乐猫',
        hits: const [
          SourceSearchHit(
            sourceId: 'builtin_3qdu',
            sourceName: '3Q读书网',
            title: '密教家族到神国王朝',
            author: '',
            bookUrl: 'https://www.3qdu.org/xiaoshuo/534022/',
            latencyMs: 300,
          ),
          SourceSearchHit(
            sourceId: 'builtin_yetianlian',
            sourceName: '夜天连看',
            title: '密教家族到神国王朝',
            author: '冰镇可乐猫',
            bookUrl: 'http://www.xyetianlian.com/yt106833/',
            latencyMs: 420,
          ),
        ],
      );
      expect(agg.displayAuthor, '冰镇可乐猫');
    });

    test('resolveRemappedChapter 跨简繁与中文/阿拉伯章号精准对齐且不误伤重复章号', () {
      const targetChapters = [
        (index: 0, title: '第1章 我的復蘇'),
        (index: 1, title: '第225章 羅門繼承人'),
        (index: 2, title: '第226章 白骨之谷'),
        (index: 3, title: '第227章 迷霧殺局'),
      ];

      expect(resolveRemappedChapter(targetChapters, '第二百二十六章 白骨之谷', 0).index, 2);
      expect(resolveRemappedChapter(targetChapters, '第二百二十七章 迷雾杀局', 0).index, 3);
      expect(resolveRemappedChapter(targetChapters, '第0226章 白骨之谷（求月票）', 0).index, 2);
      expect(resolveRemappedChapter(targetChapters, '第二百二十五章 未知副标题', 0).index, 1);

      const dupChapters = [
        (index: 0, title: '第1章 卷一开篇'),
        (index: 1, title: '第1章 卷二开篇'),
      ];
      final mDup = resolveRemappedChapter(dupChapters, '第一章 全新副标题', 1);
      expect(mDup.matched, isFalse);
      expect(mDup.index, 1);
    });
  });
}
