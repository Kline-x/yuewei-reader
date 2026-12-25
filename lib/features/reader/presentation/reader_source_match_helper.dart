import '../../sources/domain/book_match_models.dart';

/// 换源搜索初筛与详情页作者二次校验纯函数助手（严格隔离同名异书错换目录风险）
class ReaderSourceMatchHelper {
  const ReaderSourceMatchHelper._();

  /// 初筛换源搜索命中（无作者/占位作者要求归一化书名精确相等，短书名禁止宽泛包含误匹配）
  static bool isSearchHitCandidate({
    required SourceSearchHit hit,
    required String targetTitleKey,
    required String targetAuthorKey,
    required bool targetAnon,
  }) {
    if (targetTitleKey.isEmpty || hit.cleanTitle.isEmpty) return false;
    final hitAnon = SourceSearchHit.isPlaceholderAuthor(hit.author);
    final exactTitle = hit.cleanTitle == targetTitleKey;
    final titleMatch = (hitAnon || targetAnon)
        ? exactTitle
        : (exactTitle ||
            (targetTitleKey.length >= 4 &&
                hit.cleanTitle.contains(targetTitleKey)));
    final authorMatch =
        targetAnon || hitAnon || hit.cleanAuthor == targetAuthorKey;
    return titleMatch && authorMatch;
  }

  /// 拉取详情后对真实作者做二次校验，防止搜索页无作者的同名异书错换目录
  static bool matchesDetailAuthor({
    required String detailAuthor,
    required String targetAuthorKey,
    required bool targetAnon,
  }) {
    if (targetAnon || SourceSearchHit.isPlaceholderAuthor(detailAuthor)) {
      return true;
    }
    return SourceSearchHit.normalizeBookKey(detailAuthor) == targetAuthorKey;
  }

  /// 当搜索命中缺少真实作者或简介封面时，用详情页结果回填构造更完整的命中对象
  static SourceSearchHit enrichFromDetail(
    SourceSearchHit hit,
    ParsedBookDetail detail,
  ) {
    final needAuthor = SourceSearchHit.isPlaceholderAuthor(hit.author) &&
        !SourceSearchHit.isPlaceholderAuthor(detail.author);
    if (!needAuthor && hit.coverUrl.isNotEmpty && hit.intro.isNotEmpty) {
      return hit;
    }
    return SourceSearchHit(
      sourceId: hit.sourceId,
      sourceName: hit.sourceName,
      title: hit.title,
      author: needAuthor ? detail.author : hit.author,
      bookUrl: hit.bookUrl,
      coverUrl: hit.coverUrl.isNotEmpty ? hit.coverUrl : detail.coverUrl,
      intro: hit.intro.isNotEmpty ? hit.intro : detail.intro,
      latestChapter: hit.latestChapter.isNotEmpty
          ? hit.latestChapter
          : detail.latestChapter,
      latencyMs: hit.latencyMs,
    );
  }
}
