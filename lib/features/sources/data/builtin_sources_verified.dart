import '../domain/book_source_rule.dart';

/// 阅微物理真机大陆直连实网验真扩充书源（零 Cloudflare 拦截 · 正序全本：3Q读书网 / 抖音小说 / 手机小说）
const List<BookSourceRule> builtinVerifiedSources = [
  BookSourceRule(
    id: 'builtin_3qdu',
    name: '3Q读书网',
    baseUrl: 'https://www.3qdu.org',
    groupName: '正序精选',
    charset: 'gbk',
    isBuiltin: true,
    search: SearchRuleSpec(
      urlTemplate: 'https://www.3qdu.org/search/',
      method: 'POST',
      bodyTemplate: 'searchkey={key}&type=%CB%D1%CB%F7',
      item: 'p.search_list',
      title: RuleField(selector: 'a', attr: 'text'),
      author: RuleField(),
      detailUrl: RuleField(selector: 'a', attr: 'href'),
    ),
    detail: DetailRuleSpec(
      title: RuleField(selector: 'meta[property="og:title"]', attr: 'content'),
      author: RuleField(
        selector: 'meta[property="og:novel:author"]',
        attr: 'content',
      ),
      intro: RuleField(
        selector: 'meta[property="og:description"]',
        attr: 'content',
      ),
      coverUrl:
          RuleField(selector: 'meta[property="og:image"]', attr: 'content'),
      category: RuleField(
        selector: 'meta[property="og:novel:category"]',
        attr: 'content',
      ),
      statusText: RuleField(
        selector: 'meta[property="og:novel:status"]',
        attr: 'content',
      ),
      latestChapter: RuleField(selector: '.catalogyb li a.0', attr: 'text'),
      lastUpdateTime: RuleField(
        selector: '.introduce .bq span:contains(更新)',
        attr: 'text',
        regex: r'^更新[：:]\s*',
      ),
    ),
    toc: TocRuleSpec(
      item: '.dirconone li.chapter a',
      title: RuleField(attr: 'text'),
      url: RuleField(attr: 'href'),
      nextPageUrl: RuleField(
        selector: '.muluxiala a:contains(下一页)',
        attr: 'href',
      ),
    ),
    chapter: ChapterRuleSpec(
      content: RuleField(
        selector: '#articlecontent',
        attr: 'html',
        regex: r'<script[^>]*>[\s\S]*?</script>',
      ),
      nextPageUrl: RuleField(
        selector: '.nrset a:contains(下一页)',
        attr: 'href',
      ),
    ),
  ),
  BookSourceRule(
    id: 'builtin_douyinxs',
    name: '抖音小说',
    baseUrl: 'https://www.douyinxs.com',
    groupName: '正序精选',
    charset: 'utf-8',
    isBuiltin: true,
    search: SearchRuleSpec(
      urlTemplate: 'https://www.douyinxs.com/search/',
      method: 'POST',
      bodyTemplate: 'searchkey={key}&Submit=',
      item: '.novelslist2 li',
      title: RuleField(selector: '.s2 a', attr: 'text'),
      author: RuleField(selector: '.s4', attr: 'text'),
      detailUrl: RuleField(selector: '.s2 a', attr: 'href'),
      latestChapter: RuleField(selector: '.s3 a', attr: 'text'),
    ),
    detail: DetailRuleSpec(
      title: RuleField(
        selector: 'meta[property="og:novel:book_name"]',
        attr: 'content',
      ),
      author: RuleField(
        selector: 'meta[property="og:novel:author"]',
        attr: 'content',
      ),
      intro: RuleField(
        selector: 'meta[property="og:description"]',
        attr: 'content',
      ),
      coverUrl:
          RuleField(selector: 'meta[property="og:image"]', attr: 'content'),
      category: RuleField(
        selector: 'meta[property="og:novel:category"]',
        attr: 'content',
      ),
      statusText: RuleField(
        selector: 'meta[property="og:novel:status"]',
        attr: 'content',
      ),
      latestChapter: RuleField(
        selector: 'meta[property="og:novel:lastest_chapter_name"]',
        attr: 'content',
      ),
      lastUpdateTime: RuleField(
        selector: 'meta[property="og:novel:update_time"]',
        attr: 'content',
      ),
    ),
    toc: TocRuleSpec(
      item: '@xpath://div[@id="list"]/dl/dt[2]/following-sibling::dd/a || #list dd a',
      title: RuleField(attr: 'text'),
      url: RuleField(attr: 'href'),
      nextPageUrl: RuleField(
        selector: 'a.index-container-btn:contains(下一页)',
        attr: 'href',
      ),
    ),
    chapter: ChapterRuleSpec(
      content: RuleField(
        selector: '#content',
        attr: 'html',
        regex: r'<script[^>]*>[\s\S]*?</script>',
      ),
      nextPageUrl: RuleField(
        selector: '.bottem1 a#next:contains(下一页)',
        attr: 'href',
      ),
    ),
  ),
  BookSourceRule(
    id: 'builtin_shoujix',
    name: '手机小说',
    baseUrl: 'https://www.shoujix.com',
    groupName: '正序精选',
    charset: 'gbk',
    isBuiltin: true,
    search: SearchRuleSpec(
      urlTemplate: 'https://www.shoujix.com/search/',
      method: 'POST',
      bodyTemplate: 'searchkey={key}&Submit=',
      item: '.novelslist2 li',
      title: RuleField(selector: '.s2 a', attr: 'text'),
      author: RuleField(selector: '.s4', attr: 'text'),
      detailUrl: RuleField(selector: '.s2 a', attr: 'href'),
      latestChapter: RuleField(selector: '.s3 a', attr: 'text'),
    ),
    detail: DetailRuleSpec(
      title: RuleField(
        selector: 'meta[property="og:novel:book_name"]',
        attr: 'content',
      ),
      author: RuleField(
        selector: 'meta[property="og:novel:author"]',
        attr: 'content',
      ),
      intro: RuleField(
        selector: 'meta[property="og:description"]',
        attr: 'content',
      ),
      coverUrl:
          RuleField(selector: 'meta[property="og:image"]', attr: 'content'),
      category: RuleField(
        selector: 'meta[property="og:novel:category"]',
        attr: 'content',
      ),
      statusText: RuleField(
        selector: 'meta[property="og:novel:status"]',
        attr: 'content',
      ),
      latestChapter: RuleField(
        selector: 'meta[property="og:novel:lastest_chapter_name"]',
        attr: 'content',
      ),
      lastUpdateTime: RuleField(
        selector: 'meta[property="og:novel:update_time"]',
        attr: 'content',
      ),
    ),
    toc: TocRuleSpec(
      item: '@xpath://div[@id="list"]/dl/dt[2]/following-sibling::dd/a || #list dd a',
      title: RuleField(attr: 'text'),
      url: RuleField(attr: 'href'),
      nextPageUrl: RuleField(
        selector: 'a.index-container-btn:contains(下一页)',
        attr: 'href',
      ),
    ),
    chapter: ChapterRuleSpec(
      content: RuleField(
        selector: '#content',
        attr: 'html',
        regex: r'<script[^>]*>[\s\S]*?</script>',
      ),
      nextPageUrl: RuleField(
        selector: '.bottem1 a#next:contains(下一页)',
        attr: 'href',
      ),
    ),
  ),
];
