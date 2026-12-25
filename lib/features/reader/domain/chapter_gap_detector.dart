import 'catalog_text_normalizer.dart';
import 'chinese_variant_converter.dart';

/// 单个连续缺章空洞描述（紧邻 [afterListIndex] 之后、[beforeListIndex] 之前）
class ChapterGap {
  const ChapterGap({
    required this.afterListIndex,
    required this.beforeListIndex,
    required this.prevNumber,
    required this.nextNumber,
    required this.missingNumbers,
  });

  final int afterListIndex;
  final int beforeListIndex;
  final int prevNumber;
  final int nextNumber;
  final List<int> missingNumbers;

  int get startNumber => missingNumbers.first;
  int get endNumber => missingNumbers.last;
  int get count => missingNumbers.length;

  /// 将缺失章号格式化为紧凑区间，如 `280~283` 或 `294`
  String formatRange() {
    if (missingNumbers.isEmpty) return '';
    final segments = <String>[];
    var segStart = missingNumbers.first;
    var segPrev = segStart;
    for (var i = 1; i < missingNumbers.length; i++) {
      final n = missingNumbers[i];
      if (n == segPrev + 1) {
        segPrev = n;
      } else {
        segments.add(segStart == segPrev ? '$segStart' : '$segStart~$segPrev');
        segStart = n;
        segPrev = n;
      }
    }
    segments.add(segStart == segPrev ? '$segStart' : '$segStart~$segPrev');
    return segments.join('、');
  }
}

/// 整本书目录缺章检测报告
class ChapterGapReport {
  const ChapterGapReport({
    required this.gaps,
    required this.missingNumbers,
    required this.gapAfterIndex,
    required this.primaryUnit,
  });

  static const ChapterGapReport empty = ChapterGapReport(
    gaps: <ChapterGap>[],
    missingNumbers: <int>{},
    gapAfterIndex: <int, ChapterGap>{},
    primaryUnit: '章',
  );

  final List<ChapterGap> gaps;
  final Set<int> missingNumbers;
  final Map<int, ChapterGap> gapAfterIndex;
  final String primaryUnit;

  bool get hasGaps => gaps.isNotEmpty;
  int get totalMissingCount => missingNumbers.length;

  /// 紧凑摘要（最多展示前 [maxSegments] 段，如 `280~283、285~288、294 章` 或 `85、120~125、206 章等`）
  String formatPreview({int maxSegments = 3, bool includeUnit = false}) {
    if (gaps.isEmpty) return '';
    final parts = <String>[];
    for (final g in gaps) {
      if (parts.length >= maxSegments) break;
      final r = g.formatRange();
      if (r.isNotEmpty) parts.add(r);
    }
    final joined = parts.join('、');
    final more = gaps.length > maxSegments;
    if (includeUnit) {
      return '$joined $primaryUnit${more ? '等' : ''}';
    }
    return more ? '$joined 等' : joined;
  }
}

/// 单条章节标题提取出的主章号及量词
class ExtractedChapterNumber {
  const ExtractedChapterNumber({required this.number, required this.unit});

  final int number;
  final String unit;
}

/// 目录智能缺章检测器（纯函数、抗番外/感言/上中下拆分/多卷重置/单章错号误报）
class ChapterGapDetector {
  const ChapterGapDetector._();

  /// 单段最大允许识别的跳章跨度，防止标题错写大数字产生海量假空洞
  static const int maxSingleGapSpan = 50;
  static const int maxValidChapterNumber = 50000;

  static final RegExp _nonMainPrefixRe = RegExp(
    r'(?:番外|外传|感言|请假|序章|楔子|引子|后记|尾声|单章|设定集|人物志|附录|新书已发)',
  );

  static final RegExp _nonMainLeadTitleRe = RegExp(
    r'^[\s\u3000：:·•\-—_【\[（(]*(?:番外|外传)(?:[\s\u3000：:·•\-—_】\]）)]|$)',
  );

  static final RegExp _chapterNumRe = RegExp(
    '(?:^|[\\s\\u3000【\\[（()）\\]】\\-—_:：·•.,、])(?:第[0-9${CatalogTextNormalizer.zhAll}]+[卷部册辑][\\s\\u3000·•\\-—_：:]*)?'
    '第\\s*([0-9]+|[${CatalogTextNormalizer.zhAll}]+)\\s*([章回节话篇集])',
  );

  static String _normalizeForNumber(String raw) {
    final simplified = ChineseVariantConverter.convert(
      raw,
      ChineseVariantMode.simplified,
    );
    final buf = StringBuffer();
    for (final cu in simplified.codeUnits) {
      if (cu >= 0xFF10 && cu <= 0xFF19) {
        buf.writeCharCode(cu - 0xFF10 + 0x30);
      } else if (cu == 0x3000 || cu == 0x00A0) {
        buf.write(' ');
      } else {
        buf.writeCharCode(cu);
      }
    }
    return buf.toString().trim();
  }

  /// 从单条章节标题提取正文主章号与量词；仅过滤真正非正文章，不误杀含（求月票）等尾巴的正文章
  static ExtractedChapterNumber? extractChapterNumber(
    String rawTitle, {
    String? requiredUnit,
  }) {
    final text = _normalizeForNumber(rawTitle);
    if (text.isEmpty) return null;
    final match = _chapterNumRe.firstMatch(text);
    if (match == null) return null;
    final prefix = text.substring(0, match.start);
    if (prefix.isNotEmpty && _nonMainPrefixRe.hasMatch(prefix)) return null;
    final rest = text.substring(match.end);
    if (rest.isNotEmpty && _nonMainLeadTitleRe.hasMatch(rest)) return null;
    final numToken = match.group(1)!;
    final unit = match.group(2)!;
    if (requiredUnit != null && unit != requiredUnit) return null;

    final parsed = int.tryParse(numToken) ??
        CatalogTextNormalizer.parseChineseNumber(numToken);
    if (parsed == null || parsed <= 0 || parsed > maxValidChapterNumber) {
      return null;
    }
    return ExtractedChapterNumber(number: parsed, unit: unit);
  }

  /// 剥离前导卷号与「第X章」主章号，提取规范化核心副标题（用于跨源锚点真实标题对齐，防纯章号伪造得分）
  static String extractCleanSubTitle(String rawTitle) {
    final text = _normalizeForNumber(rawTitle);
    if (text.isEmpty) return '';
    final match = _chapterNumRe.firstMatch(text);
    final tail = match != null ? text.substring(match.end) : text;
    return tail
        .replaceAll(RegExp(r'[\s：:·•\-—_【】\[\]（）()《》,，。!！?？""“”‘’\.]'), '')
        .toLowerCase();
  }

  /// 统计目录中使用最频繁的正文章号量词（如绝大多数为 `章`，则锁定为 `章`）
  static String detectPrimaryUnit(List<String> titles) {
    final counts = <String, int>{};
    for (final t in titles) {
      final ex = extractChapterNumber(t);
      if (ex != null) {
        counts[ex.unit] = (counts[ex.unit] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return '章';
    var bestUnit = '章';
    var bestCount = -1;
    for (final entry in counts.entries) {
      if (entry.value > bestCount) {
        bestCount = entry.value;
        bestUnit = entry.key;
      }
    }
    return bestUnit;
  }

  /// 针对目录标题列表执行缺章空洞分析（保持严格单调主线，零误报）
  static ChapterGapReport detectFromTitles(List<String> titles) {
    if (titles.length < 3) return ChapterGapReport.empty;

    final primaryUnit = detectPrimaryUnit(titles);
    final entries = <({int listIndex, int number})>[];
    final knownNumbers = <int>{};

    for (var i = 0; i < titles.length; i++) {
      final ex = extractChapterNumber(titles[i], requiredUnit: primaryUnit);
      if (ex != null) {
        entries.add((listIndex: i, number: ex.number));
        knownNumbers.add(ex.number);
      }
    }
    if (entries.length < 3) {
      return ChapterGapReport(
        gaps: const [],
        missingNumbers: const {},
        gapAfterIndex: const {},
        primaryUnit: primaryUnit,
      );
    }

    final gaps = <ChapterGap>[];
    final allMissing = <int>{};
    final gapAfterIndex = <int, ChapterGap>{};

    // 首章防置顶最新章卡死：若第 0 条显著高于第 1 条且后续两条呈连续小幅递增，则跳过置顶首条起锚
    var startCursor = 0;
    if (entries.length >= 3 &&
        entries[0].number > entries[1].number &&
        entries[1].number < entries[2].number &&
        entries[2].number - entries[1].number <= 3) {
      startCursor = 1;
    }

    var anchor = entries[startCursor];
    var i = startCursor + 1;
    while (i < entries.length) {
      final cur = entries[i];
      if (cur.number == anchor.number) {
        // 同号拆分章（如上/中/下）或重贴：前推锚点列表位置但不报缺
        anchor = cur;
        i++;
        continue;
      }

      if (cur.number < anchor.number) {
        // 检测是否进入新卷重新从头编号（如连续 2 条小号递增）
        final isVolumeReset = cur.number <= 5 &&
            i + 1 < entries.length &&
            entries[i + 1].number > cur.number &&
            entries[i + 1].number <= cur.number + 3;
        if (isVolumeReset) {
          anchor = cur;
        }
        i++;
        continue;
      }

      final delta = cur.number - anchor.number;
      if (delta == 1) {
        anchor = cur;
        i++;
        continue;
      }

      // 前瞻检查：若后方 1~3 条内出现回归至 (anchor.number, cur.number) 的章号，
      // 说明 cur 仅是单章孤立写错数字（如 100 -> 1000 -> 101），跳过 cur 绝不误报
      if (_isIsolatedOutlier(entries, i, anchor.number, cur.number)) {
        i++;
        continue;
      }

      final gapSpan = delta - 1;
      if (gapSpan <= maxSingleGapSpan) {
        final missing = <int>[];
        for (var n = anchor.number + 1; n < cur.number; n++) {
          if (!knownNumbers.contains(n) && !allMissing.contains(n)) {
            missing.add(n);
          }
        }
        if (missing.isNotEmpty) {
          final gap = ChapterGap(
            afterListIndex: anchor.listIndex,
            beforeListIndex: cur.listIndex,
            prevNumber: anchor.number,
            nextNumber: cur.number,
            missingNumbers: List.unmodifiable(missing),
          );
          gaps.add(gap);
          allMissing.addAll(missing);
          gapAfterIndex[anchor.listIndex] = gap;
        }
      }
      anchor = cur;
      i++;
    }

    return ChapterGapReport(
      gaps: List.unmodifiable(gaps),
      missingNumbers: Set.unmodifiable(allMissing),
      gapAfterIndex: Map.unmodifiable(gapAfterIndex),
      primaryUnit: primaryUnit,
    );
  }

  static bool _isIsolatedOutlier(
    List<({int listIndex, int number})> entries,
    int curIdx,
    int anchorNum,
    int curNum,
  ) {
    final end = (curIdx + 3).clamp(0, entries.length - 1);
    for (var j = curIdx + 1; j <= end; j++) {
      final nextNum = entries[j].number;
      if (nextNum > anchorNum && nextNum < curNum) {
        return true;
      }
    }
    return false;
  }

  /// 为候选源目录建立“主章号 -> 首个对应条目下标”映射（供多源精准按章号补缺）
  static Map<int, int> buildNumberIndex(
    List<String> titles, {
    String? preferredUnit,
  }) {
    final unit = preferredUnit ?? detectPrimaryUnit(titles);
    final map = <int, int>{};
    for (var i = 0; i < titles.length; i++) {
      final ex = extractChapterNumber(titles[i], requiredUnit: unit);
      if (ex != null) {
        map.putIfAbsent(ex.number, () => i);
      }
    }
    return map;
  }
}
