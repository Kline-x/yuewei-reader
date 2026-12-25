import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/download/download_manager.dart';
import 'package:yuewei_reader/features/reader/presentation/reader_source_sheet.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_repository.dart';
import 'package:yuewei_reader/features/sources/data/builtin_sources.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/domain/book_source_rule.dart';
import 'package:yuewei_reader/features/sources/engine/book_metadata_sanitizer.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';

typedef _StubResp = ({int status, List<int> bytes, Map<String, List<String>> headers});

class _InspectAdapter implements HttpClientAdapter {
  _InspectAdapter(this.routes);
  final Map<String, _StubResp> routes;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final key = '${options.method.toUpperCase()} ${options.uri}';
    final r = routes[key] ?? routes[options.uri.toString()];
    if (r == null) return ResponseBody.fromBytes(const [], 404);
    return ResponseBody.fromBytes(r.bytes, r.status, headers: r.headers);
  }

  @override
  void close({bool force = false}) {}
}

_StubResp _okHtml(String body) => (
      status: 200,
      bytes: utf8.encode(body),
      headers: {Headers.contentTypeHeader: ['text/html; charset=utf-8']},
    );

_StubResp _redir(int code, String loc) => (
      status: code,
      bytes: const [],
      headers: {
        Headers.contentTypeHeader: ['text/html'],
        'location': [loc],
      },
    );

({AppHttpClient client, _InspectAdapter adapter}) _mkClient(
  Map<String, _StubResp> routes,
) {
  final adapter = _InspectAdapter(routes);
  final dio = Dio(BaseOptions(
    followRedirects: true,
    maxRedirects: 5,
    responseType: ResponseType.bytes,
    validateStatus: (s) => s != null && s < 500,
  ))
    ..httpClientAdapter = adapter;
  return (client: AppHttpClient(dio: dio), adapter: adapter);
}

SourceSearchHit _hit(String src, String title, String author, int ms) =>
    SourceSearchHit(
      sourceId: src,
      sourceName: src,
      title: title,
      author: author,
      bookUrl: 'https://$src.test/book',
      latencyMs: ms,
    );

class _StubSourceRepo implements SourceRepository {
  _StubSourceRepo(this.rules);
  final List<BookSourceRule> rules;
  @override Future<List<BookSourceRule>> getEnabledRules() async => rules;
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConcurrentStubCrawler extends SourceCrawlerService {
  _ConcurrentStubCrawler() : super(httpClient: AppHttpClient());
  final List<String> fetchedUrls = [];
  final Map<String, Completer<({ParsedBookDetail detail, List<ParsedChapterEntry> chapters, int latencyMs})>> gates = {};
  @override
  Stream<SourceSearchHit> searchStream(List<BookSourceRule> sources, String keyword, {CancelToken? cancelToken}) => Stream.fromIterable(const [
        SourceSearchHit(sourceId: 'src_dup', sourceName: '并发测试源', title: '密教家族', author: '', bookUrl: 'https://dup.test/wrong', latencyMs: 50),
        SourceSearchHit(sourceId: 'src_dup', sourceName: '并发测试源', title: '密教家族', author: '', bookUrl: 'https://dup.test/ok1', latencyMs: 60),
        SourceSearchHit(sourceId: 'src_dup', sourceName: '并发测试源', title: '密教家族', author: '', bookUrl: 'https://dup.test/ok2', latencyMs: 70),
      ]);
  @override
  Future<({ParsedBookDetail detail, List<ParsedChapterEntry> chapters, int latencyMs})> fetchBookDetailAndToc(BookSourceRule src, String bookUrl, {CancelToken? cancelToken}) {
    fetchedUrls.add(bookUrl);
    return gates.putIfAbsent(bookUrl, () => Completer()).future;
  }
}

void main() {
  group('AppHttpClient 3xx 重定向安全与协议边界', () {
    test('显式关闭 Dio 自动跟跳、301/303 转 GET、同源 307/308 保留 POST、跨源 307 拒绝', () async {
      final env = _mkClient({
        'POST https://a.test/s1': _redir(301, '/r1'),
        'GET https://a.test/r1': _okHtml('ok-301'),
        'POST https://a.test/s3': _redir(303, '/r3'),
        'GET https://a.test/r3': _okHtml('ok-303'),
        'POST https://a.test/s7': _redir(307, '/r7'),
        'POST https://a.test/r7': _okHtml('ok-307'),
        'POST https://a.test/s8': _redir(308, '/r8'),
        'POST https://a.test/r8': _okHtml('ok-308'),
        'POST https://a.test/x7': _redir(307, 'https://b.test/steal'),
      });

      final r1 = await env.client.fetchText('https://a.test/s1', method: 'POST', body: 'k=1');
      expect(r1.body, 'ok-301');
      expect(env.adapter.requests.first.followRedirects, isFalse);
      expect(env.adapter.requests.first.maxRedirects, 0);
      expect(env.adapter.requests[1].method, 'GET');
      expect(env.adapter.requests[1].data, isNull);

      expect((await env.client.fetchText('https://a.test/s3', method: 'POST', body: 'k=3')).body, 'ok-303');
      expect((await env.client.fetchText('https://a.test/s7', method: 'POST', body: 'k=7')).body, 'ok-307');
      expect(env.adapter.requests.last.method, 'POST');
      expect(env.adapter.requests.last.data, 'k=7');
      expect((await env.client.fetchText('https://a.test/s8', method: 'POST', body: 'k=8')).body, 'ok-308');

      await expectLater(
        env.client.fetchText('https://a.test/x7', method: 'POST', body: 'sec'),
        throwsA(isA<DioException>().having((e) => e.message, 'msg', contains('跨源'))),
      );
    });

    test('拦截非 HTTP(S)/畸形 Location、跨源与降级 Referer 防泄漏、防片段循环与 304 不跟随', () async {
      final env = _mkClient({
        'GET https://a.test/file': _redir(302, 'file:///etc/passwd'),
        'GET https://a.test/js': _redir(302, 'javascript:alert(1)'),
        'GET https://a.test/bad': _redir(302, 'http://[::1'),
        'GET https://a.test/304': _redir(304, '/should-not-follow'),
        'GET https://a.test/down?tok=1': _redir(302, 'http://b.test/p'),
        'GET http://b.test/p': _okHtml('downgraded'),
        'GET https://a.test/cross?tok=1': _redir(302, 'https://b.test/p'),
        'GET https://b.test/p': _okHtml('crossed'),
        'GET https://loop.test/a': _redir(302, 'https://loop.test/b#1'),
        'GET https://loop.test/b#1': _redir(302, 'https://loop.test/a#2'),
        'GET https://hop.test/0': _redir(302, '/1'),
        'GET https://hop.test/1': _redir(302, '/2'),
        'GET https://hop.test/2': _redir(302, '/3'),
        'GET https://hop.test/3': _redir(302, '/4'),
        'GET https://hop.test/4': _redir(302, '/5'),
        'GET https://hop.test/5': _redir(302, '/6'),
      });

      for (final u in ['https://a.test/file', 'https://a.test/js', 'https://a.test/bad', 'https://a.test/304']) {
        await expectLater(env.client.fetchText(u), throwsA(isA<DioException>()));
      }
      await env.client.fetchText('https://a.test/down?tok=1');
      expect(env.adapter.requests.last.headers['Referer'], isNull);

      await env.client.fetchText('https://a.test/cross?tok=1');
      expect(env.adapter.requests.last.headers['Referer'], 'https://a.test/');

      final beforeLoop = env.adapter.requests.length;
      await expectLater(
        env.client.fetchText('https://loop.test/a'),
        throwsA(isA<DioException>().having((e) => e.message, 'msg', contains('循环'))),
      );
      expect(env.adapter.requests.length - beforeLoop, 2);

      await expectLater(
        env.client.fetchText('https://hop.test/0'),
        throwsA(isA<DioException>().having((e) => e.message, 'msg', contains('超过 5 次'))),
      );
    });
  });

  group('BookMatchAggregator 聚合健壮性与顺序无关性', () {
    test('三作者不抢吞匿名源、foo 与 foo__bar 零碰撞、到达顺序完全无关', () {
      final order1 = [_hit('s1', '同名书', '耳根', 100), _hit('s2', '同名书', '', 120), _hit('s3', '同名书', '张三', 110), _hit('s4', '同名书', '李四', 130)];
      final order2 = [_hit('s1', '同名书', '耳根', 100), _hit('s3', '同名书', '张三', 110), _hit('s2', '同名书', '', 120), _hit('s4', '同名书', '李四', 130)];
      final agg1 = BookMatchAggregator.aggregate(order1, query: '同名书');
      final agg2 = BookMatchAggregator.aggregate(order2, query: '同名书');
      expect(agg1.length, 4);
      expect(agg2.length, 4);
      expect(agg1.map((e) => '${e.cleanAuthor}:${e.sourceCount}').toSet(), {'耳根:1', '张三:1', '李四:1', ':1'});
      expect(agg2.map((e) => '${e.cleanAuthor}:${e.sourceCount}').toSet(), {'耳根:1', '张三:1', '李四:1', ':1'});

      final prefixColl = BookMatchAggregator.aggregate([_hit('p1', 'foo__bar', '张三', 100), _hit('p2', 'foo', '', 90)]);
      expect(prefixColl.map((e) => e.cleanTitle).toSet(), {'foo__bar', 'foo'});

      final singleNamed = BookMatchAggregator.aggregate([_hit('q1', '密教家族到神国王朝', '', 120), _hit('q2', '密教家族到神國王朝', '冰鎮可樂貓', 200)]);
      expect(singleNamed.single.sourceCount, 2);
      expect(singleNamed.single.displayAuthor, '冰鎮可樂貓');

      final blankAuthor = AggregatedBookMatch(cleanTitle: '测试', cleanAuthor: '', hits: [_hit('b1', '测试', '   ', 100)]);
      expect(blankAuthor.displayAuthor, '未知作者');
    });
  });

  group('ReaderSourceSheet 并发去重与详情页作者二次校验', () {
    test('纯函数拦截空书名、2字短书名包含误匹配与同名异书真实作者', () {
      expect(ReaderSourceMatchHelper.isSearchHitCandidate(hit: _hit('s1', '遮天外传', '辰东', 100), targetTitleKey: '遮天', targetAuthorKey: '辰东', targetAnon: false), isFalse);
      expect(ReaderSourceMatchHelper.isSearchHitCandidate(hit: _hit('s1', '任意书', '张三', 100), targetTitleKey: '', targetAuthorKey: '张三', targetAnon: false), isFalse);
      expect(ReaderSourceMatchHelper.matchesDetailAuthor(detailAuthor: '冒牌作者', targetAuthorKey: '冰镇可乐猫', targetAnon: false), isFalse);
    });

    testWidgets('同 sourceId 并发双命中仅出一卡且过滤详情作者不匹配的同名异书', (tester) async {
      const testRule = BookSourceRule(
        id: 'src_dup',
        name: '并发测试源',
        baseUrl: 'https://dup.test',
        search: SearchRuleSpec(
          urlTemplate: 'https://dup.test/s?q={key}',
          item: 'li',
          title: RuleField(selector: 'a', attr: 'text'),
          author: RuleField(),
          detailUrl: RuleField(selector: 'a', attr: 'href'),
        ),
        toc: TocRuleSpec(item: '.toc a', title: RuleField(attr: 'text'), url: RuleField(attr: 'href')),
        chapter: ChapterRuleSpec(content: RuleField(selector: '#c', attr: 'html')),
      );
      final crawler = _ConcurrentStubCrawler();
      SourceSearchHit? selectedHit;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRepositoryProvider.overrideWithValue(_StubSourceRepo([testRule])),
            crawlerServiceProvider.overrideWithValue(crawler),
          ],
          child: MaterialApp(
            theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
            home: Scaffold(
              body: ReaderSourceSheet(
                bookTitle: '密教家族',
                bookAuthor: '冰镇可乐猫',
                currentSourceId: 'other',
                onSelectSource: (_, hit, _) async => selectedHit = hit,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(crawler.fetchedUrls, ['https://dup.test/wrong', 'https://dup.test/ok1', 'https://dup.test/ok2']);

      ({ParsedBookDetail detail, List<ParsedChapterEntry> chapters, int latencyMs}) mkRes(String author, int ms) => (
            detail: ParsedBookDetail(title: '密教家族', author: author, intro: '简介', coverUrl: '', tocUrl: '', statusText: '连载', category: ''),
            chapters: const [ParsedChapterEntry(index: 0, title: '第一章', url: 'https://dup.test/c1')],
            latencyMs: ms,
          );
      crawler.gates['https://dup.test/wrong']!.complete(mkRes('冒牌作者', 40));
      crawler.gates['https://dup.test/ok1']!.complete(mkRes('冰镇可乐猫', 80));
      crawler.gates['https://dup.test/ok2']!.complete(mkRes('冰镇可乐猫', 90));
      await tester.pumpAndSettle();

      expect(find.text('并发测试源'), findsOneWidget);
      await tester.tap(find.text('并发测试源'));
      await tester.pumpAndSettle();
      expect(selectedHit?.author, '冰镇可乐猫');
    });
  });

  group('resolveRemappedChapter 极端中文数字/全角/前导卷号与短标题防劫持', () {
    test('覆盖全角数字、复杂中文序数、空目录、越界 fallback 与防劫持', () {
      expect(normalizeChapterTitleCanonical('第十章'), '第10章');
      expect(normalizeChapterTitleCanonical('第十一章'), '第11章');
      expect(normalizeChapterTitleCanonical('第一百零五章'), '第105章');
      expect(normalizeChapterTitleCanonical('第两百章'), '第200章');
      expect(normalizeChapterTitleCanonical('第零章'), '第0章');
      expect(normalizeChapterTitleCanonical('第一千零一章'), '第1001章');
      expect(normalizeChapterTitleCanonical('第２２６章 白骨之谷'), '第226章白骨之谷');

      final emptyRes = resolveRemappedChapter(const [], '第一章', 5);
      expect(emptyRes.matched, isFalse);
      expect(emptyRes.index, 0);

      const trickyToc = [
        (index: 0, title: '上'),
        (index: 1, title: '第1卷'),
        (index: 2, title: '第1卷 序章'),
        (index: 3, title: '暗夜'),
        (index: 4, title: '第1卷 第226章 白骨之谷'),
      ];
      expect(resolveRemappedChapter(trickyToc, '第1卷 第226章 未知副标题', 0).index, 4);
      final noHijackShort = resolveRemappedChapter(trickyToc, '第12章 暗夜来袭', -5);
      expect(noHijackShort.matched, isFalse);
      expect(noHijackShort.index, 0);
      final clampHigh = resolveRemappedChapter(trickyToc, '完全不存在', 999);
      expect(clampHigh.matched, isFalse);
      expect(clampHigh.index, 4);
    });
  });

  group('单 dt 目录兜底与占位封面全链路清洗自愈', () {
    test('单 dt 回退、og:latest 回退、主封面 nocover 回退 og:image、搜索/302 过滤与旧书自愈', () async {
      final dy = BuiltinSources.all.firstWhere((s) => s.id == 'builtin_douyinxs');
      final customCoverRule = const BookSourceRule(
        id: 'src_cov', name: '封面回退测试', baseUrl: 'https://cov.test',
        search: SearchRuleSpec(urlTemplate: 'https://cov.test/s?q={key}', item: 'li', title: RuleField(selector: 'a', attr: 'text'), author: RuleField(selector: 'span', attr: 'text'), detailUrl: RuleField(selector: 'a', attr: 'href'), coverUrl: RuleField(selector: 'img', attr: 'src')),
        detail: DetailRuleSpec(coverUrl: RuleField(selector: '.fm img', attr: 'src')),
        toc: TocRuleSpec(item: '#list dd a', title: RuleField(attr: 'text'), url: RuleField(attr: 'href')),
        chapter: ChapterRuleSpec(content: RuleField(selector: '#c', attr: 'html')),
      );
      final env = _mkClient({
        'GET https://www.douyinxs.com/bqg/9/': _okHtml('<head><meta property="og:novel:book_name" content="短篇"/><meta property="og:novel:latest_chapter_name" content="终章"/></head><body><div id="list"><dl><dt>正文</dt><dd><a href="/bqg/9/1.html">第1章</a></dd></dl></div></body>'),
        'GET https://cov.test/s?q=ok': _okHtml('<ul><li><a href="/b1">书A</a><span>甲</span><img src="/static/nocover.jpg"/></li></ul>'),
        'GET https://cov.test/s?q=302': _redir(302, '/b1'),
        'GET https://cov.test/b1': _okHtml('<head><meta property="og:title" content="书A"/><meta property="og:image" content="https://img.test/monocover.jpg"/></head><body><div class="fm"><img src="/default-cover.png"/></div><div id="list"><dd><a href="/c1">一</a></dd></div></body>'),
      });
      final crawler = SourceCrawlerService(httpClient: env.client);
      final dyRes = await crawler.fetchBookDetailAndToc(dy, 'https://www.douyinxs.com/bqg/9/');
      expect(dyRes.chapters.map((c) => c.title).toList(), ['第1章']);
      expect(dyRes.detail.latestChapter, '终章');

      final hits = await crawler.searchStream([customCoverRule], 'ok').toList();
      expect(hits.single.coverUrl, isEmpty);
      final directHits = await crawler.searchStream([customCoverRule], '302').toList();
      expect(directHits.single.coverUrl, 'https://img.test/monocover.jpg');
      expect(BookMetadataSanitizer.sanitizeCoverUrl('https://img.test/nocover2.jpg'), 'https://img.test/nocover2.jpg');
      expect(BookMetadataSanitizer.sanitizeCoverUrl('https://img.test/no-pic.webp?t=1'), isEmpty);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fs = ChapterFileStore(rootDirProvider: () async => throw UnimplementedError());
      final shelf = ShelfRepository(db: db, fileStore: fs, downloadManager: DownloadManager(db: db, fileStore: fs, sourceRepo: SourceRepository(db: db, httpClient: env.client), crawler: crawler));
      await db.into(db.books).insert(BooksCompanion.insert(id: 'b_old', title: '旧书', cleanTitle: '旧书', coverUrl: const Value('https://x.test/nocover.jpg'), sourceId: 's1', bookUrl: 'https://x.test/1', updatedAt: DateTime.now()));
      final healed = await shelf.ensureBookWithChapters(bookId: 'b_old', title: '旧书', author: '甲', coverUrl: 'https://x.test/no_img.png', intro: '', category: '', statusText: '连载', sourceId: 's1', bookUrl: 'https://x.test/1', tocUrl: '', chapters: const []);
      expect(healed.coverUrl, isEmpty);
    });
  });
}
