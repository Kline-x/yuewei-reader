import '../../../core/database/app_database.dart';
import 'catalog_text_normalizer.dart';

export 'catalog_text_normalizer.dart' show CatalogHighlightSpan, CatalogMappedText;

/// 预构建的目录章节检索索引项
class CatalogSearchEntry {
  const CatalogSearchEntry({
    required this.chapter,
    required this.listIndex,
    required this.displayOrder,
    required this.norm,
    required this.compact,
    required this.digitNorm,
    required this.digitCompact,
    required this.chapterNumbers,
    required this.primaryChapterNumber,
    required this.primaryNumberSpan,
    required this.numberSpans,
  });

  final Chapter chapter;
  final int listIndex;
  final int displayOrder;
  final CatalogMappedText norm;
  final CatalogMappedText compact;
  final CatalogMappedText digitNorm;
  final CatalogMappedText digitCompact;
  final Set<int> chapterNumbers;
  final int? primaryChapterNumber;
  final CatalogHighlightSpan? primaryNumberSpan;
  final Map<int, CatalogHighlightSpan> numberSpans;

  String get normalizedTitle => norm.text;
  String get compactTitle => compact.text;
  String get digitNormalizedTitle => digitNorm.text;
}

/// 目录检索结果单条记录
class CatalogSearchMatch {
  const CatalogSearchMatch({
    required this.chapter,
    required this.listIndex,
    required this.displayOrder,
    required this.tier,
    this.titleHighlight,
    this.matchedByOrder = false,
  });

  final Chapter chapter;
  final int listIndex;
  final int displayOrder;
  final int tier;
  final CatalogHighlightSpan? titleHighlight;
  final bool matchedByOrder;
}

/// 阅读器目录搜索、中阿数字互通解析与高精度高亮引擎（纯 Dart，零副作用）
class CatalogSearchHelper {
  const CatalogSearchHelper._();

  static const _zh = CatalogTextNormalizer.zhAll;
  static final RegExp _prefixedNumRe = RegExp('第\\s*([0-9]+|[$_zh]+)\\s*([章节回集部篇话幕折卷])');
  static final RegExp _volPrefixRe = RegExp('卷\\s*([0-9]+|[$_zh]+)(?=\\s|\$|[:：\\-])');
  static final RegExp _leadingSuffixNumRe = RegExp('^\\s*([0-9]+|[$_zh]+)\\s*[章节回集部篇话幕折]');
  static final RegExp _leadingArabicRe = RegExp(r'^\s*([0-9]+)(?:\s*[\.、\-：:\s]|$)');
  static final RegExp _leadingZhPunctRe = RegExp('^\\s*([$_zh]+)\\s*[\\.、：:]');
  static final RegExp _wholeZhNumberRe = RegExp('^\\s*([$_zh]+)\\s*\$');
  static final RegExp _zhSequenceRe = RegExp('[$_zh]{2,}');

  static final RegExp _queryArabicTargetRe = RegExp(r'^#?(?:第)?([0-9]+)[章节回集部篇话幕折]?$');
  static final RegExp _queryZhTargetRe = RegExp('^#?(?:第)?([$_zh]+)[章节回集部篇话幕折]?\$');

  static String normalizeText(String input) => CatalogTextNormalizer.normalizeWithMap(input).text;
  static int? parseChineseNumber(String raw) => CatalogTextNormalizer.parseChineseNumber(raw);
  static int? _parseAnyNumber(String token) => int.tryParse(token) ?? parseChineseNumber(token);

  /// 为整套章节列表预构建轻量级目录检索索引
  static List<CatalogSearchEntry> buildIndex(List<Chapter> chapters) =>
      [for (var i = 0; i < chapters.length; i++) _buildEntry(chapters[i], i)];

  static CatalogSearchEntry _buildEntry(Chapter chapter, int listIndex) {
    final norm = CatalogTextNormalizer.normalizeWithMap(chapter.title);
    final compact = CatalogTextNormalizer.compact(norm);
    final numbers = <int>{};
    final numberSpans = <int, CatalogHighlightSpan>{};
    int? primaryNum;
    CatalogHighlightSpan? primarySpan;
    final normReps = <SpanReplacement>[];
    final compactReps = <SpanReplacement>[];

    void scanView(CatalogMappedText view, List<SpanReplacement> reps, {required bool includeLeadingArabic}) {
      void addMatch(RegExpMatch m, {required bool canBePrimary}) {
        final token = m.group(1)!;
        final num = _parseAnyNumber(token);
        if (num == null) return;
        final span = view.spanFor(chapter.title, m.start, m.end);
        numbers.add(num);
        if (span != null) numberSpans.putIfAbsent(num, () => span);
        if (canBePrimary && primaryNum == null) {
          primaryNum = num;
          primarySpan = span;
        }
        if ('$num' != token) {
          final rel = m.group(0)!.indexOf(token);
          if (rel >= 0) reps.add(SpanReplacement(m.start + rel, m.start + rel + token.length, '$num'));
        }
      }

      for (final m in _prefixedNumRe.allMatches(view.text)) {
        addMatch(m, canBePrimary: m.group(2) != '卷');
      }
      for (final m in _volPrefixRe.allMatches(view.text)) {
        addMatch(m, canBePrimary: false);
      }
      for (final re in [
        _leadingSuffixNumRe,
        if (includeLeadingArabic) _leadingArabicRe,
        _leadingZhPunctRe,
        _wholeZhNumberRe,
      ]) {
        final m = re.firstMatch(view.text);
        if (m != null) addMatch(m, canBePrimary: true);
      }
      for (final m in _zhSequenceRe.allMatches(view.text)) {
        final num = parseChineseNumber(m.group(0)!);
        if (num != null) reps.add(SpanReplacement(m.start, m.end, '$num'));
      }
    }

    scanView(norm, normReps, includeLeadingArabic: true);
    scanView(compact, compactReps, includeLeadingArabic: false);

    final leadingArabic = _leadingArabicRe.firstMatch(norm.text);
    if (leadingArabic != null) {
      final token = leadingArabic.group(1)!;
      final num = int.tryParse(token);
      if (num != null && '$num' != token && compact.text.startsWith(token)) {
        compactReps.add(SpanReplacement(0, token.length, '$num'));
      }
    }

    return CatalogSearchEntry(
      chapter: chapter,
      listIndex: listIndex,
      displayOrder: listIndex + 1,
      norm: norm,
      compact: compact,
      digitNorm: CatalogTextNormalizer.applyReplacements(norm, normReps),
      digitCompact: CatalogTextNormalizer.applyReplacements(compact, compactReps),
      chapterNumbers: numbers,
      primaryChapterNumber: primaryNum,
      primaryNumberSpan: primarySpan,
      numberSpans: numberSpans,
    );
  }

  static CatalogMappedText _normalizeQueryDigits(CatalogMappedText normQuery) {
    final reps = <SpanReplacement>[];
    for (final m in _prefixedNumRe.allMatches(normQuery.text)) {
      final token = m.group(1)!;
      final num = _parseAnyNumber(token);
      if (num != null && '$num' != token) {
        final rel = m.group(0)!.indexOf(token);
        if (rel >= 0) reps.add(SpanReplacement(m.start + rel, m.start + rel + token.length, '$num'));
      }
    }
    for (final m in _zhSequenceRe.allMatches(normQuery.text)) {
      final num = parseChineseNumber(m.group(0)!);
      if (num != null) reps.add(SpanReplacement(m.start, m.end, '$num'));
    }
    final leadingArabic = _leadingArabicRe.firstMatch(normQuery.text);
    if (leadingArabic != null) {
      final token = leadingArabic.group(1)!;
      final num = int.tryParse(token);
      if (num != null && '$num' != token) {
        final rel = leadingArabic.group(0)!.indexOf(token);
        if (rel >= 0) reps.add(SpanReplacement(leadingArabic.start + rel, leadingArabic.start + rel + token.length, '$num'));
      }
    }
    return CatalogTextNormalizer.applyReplacements(normQuery, reps);
  }

  static int? _extractTargetNumber(String compactQuery) {
    final mArabic = _queryArabicTargetRe.firstMatch(compactQuery);
    if (mArabic != null) return int.tryParse(mArabic.group(1)!);
    final mZh = _queryZhTargetRe.firstMatch(compactQuery);
    return mZh != null ? parseChineseNumber(mZh.group(1)!) : null;
  }

  /// 执行目录过滤、精准章号置顶与匹配高亮计算（严格保持正/倒序同层稳定）
  static List<CatalogSearchMatch> filter(
    List<CatalogSearchEntry> index, {
    required String query,
    required bool descending,
  }) {
    final ordered = descending ? index.reversed : index;
    final clean = query.trim();
    if (clean.isEmpty) {
      return [
        for (final e in ordered)
          CatalogSearchMatch(chapter: e.chapter, listIndex: e.listIndex, displayOrder: e.displayOrder, tier: 0),
      ];
    }

    final normQ = CatalogTextNormalizer.normalizeWithMap(clean);
    final compactQ = CatalogTextNormalizer.compact(normQ);
    final digitQ = _normalizeQueryDigits(normQ);
    final digitCompactQ = _normalizeQueryDigits(compactQ);
    final targetNum = _extractTargetNumber(compactQ.text);

    final tier0 = <CatalogSearchMatch>[];
    final tier1 = <CatalogSearchMatch>[];
    final tier2 = <CatalogSearchMatch>[];

    for (final entry in ordered) {
      final hit = _matchEntry(
        entry: entry,
        normQ: normQ.text,
        compactQ: compactQ.text,
        digitQ: digitQ.text,
        digitCompactQ: digitCompactQ.text,
        targetNum: targetNum,
      );
      if (hit == null) continue;
      (hit.tier == 0 ? tier0 : (hit.tier == 1 ? tier1 : tier2)).add(hit);
    }
    return [...tier0, ...tier1, ...tier2];
  }

  static CatalogSearchMatch? _matchEntry({
    required CatalogSearchEntry entry,
    required String normQ,
    required String compactQ,
    required String digitQ,
    required String digitCompactQ,
    required int? targetNum,
  }) {
    final titleSpan = _findBestSpan(entry, normQ, compactQ, digitQ, digitCompactQ);
    final exactTitle = entry.normalizedTitle == normQ ||
        (compactQ.isNotEmpty && entry.compactTitle == compactQ) ||
        (digitCompactQ.isNotEmpty && entry.digitCompact.text == digitCompactQ);

    if (targetNum != null) {
      if (entry.primaryChapterNumber == targetNum || exactTitle) {
        return CatalogSearchMatch(
          chapter: entry.chapter, listIndex: entry.listIndex, displayOrder: entry.displayOrder,
          tier: 0, titleHighlight: titleSpan ?? entry.primaryNumberSpan,
        );
      }
      final orderMatch = entry.displayOrder == targetNum;
      if (orderMatch || entry.chapterNumbers.contains(targetNum)) {
        final span = titleSpan ?? entry.numberSpans[targetNum];
        return CatalogSearchMatch(
          chapter: entry.chapter, listIndex: entry.listIndex, displayOrder: entry.displayOrder,
          tier: 1, titleHighlight: span, matchedByOrder: span == null && orderMatch,
        );
      }
      if (titleSpan == null) return null;
      return CatalogSearchMatch(
        chapter: entry.chapter, listIndex: entry.listIndex, displayOrder: entry.displayOrder,
        tier: 2, titleHighlight: titleSpan,
      );
    }

    if (titleSpan == null) return null;
    return CatalogSearchMatch(
      chapter: entry.chapter, listIndex: entry.listIndex, displayOrder: entry.displayOrder,
      tier: exactTitle ? 0 : 1, titleHighlight: titleSpan,
    );
  }

  static CatalogHighlightSpan? _findBestSpan(
    CatalogSearchEntry entry, String normQ, String compactQ, String digitQ, String digitCompactQ,
  ) {
    final raw = entry.chapter.title;
    for (final pair in [
      (entry.norm, normQ),
      (entry.compact, compactQ),
      (entry.digitNorm, digitQ),
      (entry.digitCompact, digitCompactQ),
    ]) {
      if (pair.$2.isEmpty) continue;
      final idx = pair.$1.text.indexOf(pair.$2);
      if (idx >= 0) return pair.$1.spanFor(raw, idx, idx + pair.$2.length);
    }
    return null;
  }
}
