import 'package:flutter/foundation.dart';
import '../../reader/domain/chinese_variant_converter.dart';
import '../engine/book_metadata_sanitizer.dart';

/// 单源搜索命中结果
@immutable
class SourceSearchHit {
  const SourceSearchHit({
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.author,
    required this.bookUrl,
    this.coverUrl = '',
    this.intro = '',
    this.latestChapter = '',
    required this.latencyMs,
  });

  final String sourceId;
  final String sourceName;
  final String title;
  final String author;
  final String bookUrl;
  final String coverUrl;
  final String intro;
  final String latestChapter;
  final int latencyMs;

  String get cleanTitle => normalizeBookKey(title);
  String get cleanAuthor => normalizeBookKey(author);

  static const Set<String> _placeholderAuthors = {
    '佚名',
    '未知',
    '未知作者',
    '匿名',
    '无',
    '暂无',
    '不详',
    '作者不详',
    'unknown',
  };

  /// 归一化书名/作者键（统一简繁体、剥离常见书名号与空白并小写，用于跨源归并与换源匹配）
  static String normalizeBookKey(String raw) {
    final simplified = ChineseVariantConverter.convert(
      raw,
      ChineseVariantMode.simplified,
    );
    return simplified
        .replaceAll(RegExp(r'[《》【】\[\]\s（()）]'), '')
        .toLowerCase()
        .trim();
  }

  /// 判定作者字段是否为空或常见无名占位词（佚名 / 未知 / 匿名）
  static bool isPlaceholderAuthor(String raw) {
    final key = normalizeBookKey(raw);
    return key.isEmpty || _placeholderAuthors.contains(key);
  }
}

/// 聚合书目卡片：把来自不同书源的同一本书归并展示（追更体验核心）
@immutable
class AggregatedBookMatch {
  AggregatedBookMatch({
    required this.cleanTitle,
    required this.cleanAuthor,
    required this.hits,
  }) : assert(hits.isNotEmpty);

  final String cleanTitle;
  final String cleanAuthor;
  final List<SourceSearchHit> hits;

  SourceSearchHit get primaryHit => hits.first;
  String get displayTitle => primaryHit.title;
  String get displayAuthor {
    for (final hit in hits) {
      if (!SourceSearchHit.isPlaceholderAuthor(hit.author)) {
        return hit.author.trim();
      }
    }
    final fallback = primaryHit.author.trim();
    return fallback.isNotEmpty ? fallback : '未知作者';
  }
  String get bestCoverUrl => hits
      .map((h) => BookMetadataSanitizer.sanitizeCoverUrl(h.coverUrl))
      .firstWhere((c) => c.isNotEmpty, orElse: () => '');
  String get bestIntro {
    var best = '';
    var bestScore = 0;
    for (final hit in hits) {
      final candidate = hit.intro.trim();
      final score = _introQualityScore(candidate);
      if (score > bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
    return best;
  }

  static final RegExp _introNoiseRe = RegExp(
    r'[\s\.\u2026·,，。!！?？:：;；\-—_~`"\x27“”‘’()（）【】\[\]《》<>]+',
  );
  static final RegExp _introPlaceholderRe = RegExp(
    r'^(?:暂无|无)?(?:内容|作品|书籍)?(?:简介|介绍|描述)(?:暂无)?$',
  );

  /// 过滤省略号、常见占位词或有效内容不足 4 字的无效简介，有效串返回核心字符长度用于择优
  static int _introQualityScore(String raw) {
    if (raw.isEmpty) return 0;
    final core = raw.replaceAll(_introNoiseRe, '');
    if (core.length < 4 || _introPlaceholderRe.hasMatch(core)) return 0;
    return core.length;
  }
  int get fastestLatencyMs =>
      hits.map((h) => h.latencyMs).reduce((a, b) => a < b ? a : b);
  int get sourceCount => hits.length;

  /// 生成跨书源归并统一 ID（确保同书不同源进入详情页时同一标识）
  String get canonicalBookId {
    final key = '${cleanTitle}_$cleanAuthor';
    return 'book_${_fnv1a32(key).toRadixString(16)}';
  }

  static int _fnv1a32(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }
}

@immutable
class ParsedBookDetail {
  const ParsedBookDetail({
    required this.title,
    required this.author,
    required this.intro,
    required this.coverUrl,
    required this.tocUrl,
    required this.statusText,
    required this.category,
    this.latestChapter = '',
    this.lastUpdateTime = '',
  });

  final String title;
  final String author;
  final String intro;
  final String coverUrl;
  final String tocUrl;
  final String statusText;
  final String category;
  final String latestChapter;
  final String lastUpdateTime;
}

@immutable
class ParsedChapterEntry {
  const ParsedChapterEntry({
    required this.index,
    required this.title,
    required this.url,
  });

  final int index;
  final String title;
  final String url;
}

/// 纯函数两级搜索结果聚合器：彻底消除分隔符碰撞、三作者抢吞匿名源与到达顺序敏感
class BookMatchAggregator {
  const BookMatchAggregator._();

  static List<AggregatedBookMatch> aggregate(
    Iterable<SourceSearchHit> rawHits, {
    String query = '',
  }) {
    final byTitle = <String, Map<String, Map<String, SourceSearchHit>>>{};
    for (final hit in rawHits) {
      final titleKey = hit.cleanTitle;
      if (titleKey.isEmpty) continue;
      final authorKey = SourceSearchHit.isPlaceholderAuthor(hit.author)
          ? ''
          : hit.cleanAuthor;
      final authorBuckets = byTitle.putIfAbsent(titleKey, () => {});
      final sourceMap = authorBuckets.putIfAbsent(authorKey, () => {});
      final prev = sourceMap[hit.sourceId];
      if (prev == null || hit.latencyMs < prev.latencyMs) {
        sourceMap[hit.sourceId] = hit;
      }
    }

    final list = <AggregatedBookMatch>[];
    for (final titleEntry in byTitle.entries) {
      final titleKey = titleEntry.key;
      final authorBuckets = titleEntry.value;
      final namedKeys =
          authorBuckets.keys.where((k) => k.isNotEmpty).toList(growable: false);
      final anonBucket = authorBuckets[''];

      if (namedKeys.length == 1 && anonBucket != null) {
        final merged = <String, SourceSearchHit>{
          ...authorBuckets[namedKeys.first]!,
        };
        for (final entry in anonBucket.entries) {
          merged.putIfAbsent(entry.key, () => entry.value);
        }
        final hits = merged.values.toList()
          ..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
        list.add(
          AggregatedBookMatch(
            cleanTitle: titleKey,
            cleanAuthor: namedKeys.first,
            hits: List.unmodifiable(hits),
          ),
        );
        continue;
      }

      for (final authorEntry in authorBuckets.entries) {
        final hits = authorEntry.value.values.toList()
          ..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
        if (hits.isEmpty) continue;
        list.add(
          AggregatedBookMatch(
            cleanTitle: titleKey,
            cleanAuthor: authorEntry.key,
            hits: List.unmodifiable(hits),
          ),
        );
      }
    }

    final queryKey = SourceSearchHit.normalizeBookKey(query);
    list.sort((a, b) {
      final exactA = queryKey.isNotEmpty && a.cleanTitle == queryKey ? 0 : 1;
      final exactB = queryKey.isNotEmpty && b.cleanTitle == queryKey ? 0 : 1;
      if (exactA != exactB) return exactA.compareTo(exactB);
      final cmpCnt = b.sourceCount.compareTo(a.sourceCount);
      if (cmpCnt != 0) return cmpCnt;
      return a.fastestLatencyMs.compareTo(b.fastestLatencyMs);
    });
    return list;
  }
}
