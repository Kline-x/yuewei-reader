import '../../features/reader/domain/catalog_text_normalizer.dart';
import '../../features/reader/domain/chinese_variant_converter.dart';

/// 章节标题规范化（trim 并折叠连续空白为单个空格）
String normalizeChapterTitleSpaces(String raw) =>
    raw.trim().replaceAll(RegExp(r'\s+'), ' ');

/// 章节标题紧凑规范化（移除空白及常见标点分隔符）
String normalizeChapterTitleCompact(String raw) =>
    raw.replaceAll(RegExp(r'[\s：:【】\[\]]'), '');

final RegExp _zhChapterNumRe = RegExp(
  '第([${CatalogTextNormalizer.zhAll}]+)([章回节卷集话篇部册辑])',
);
final RegExp _arabicLeadingZeroRe = RegExp(r'第0+(\d+)([章回节卷集话篇部册辑])');
final RegExp _chapterOrderPrefixRe = RegExp(
  r'^(?:第\d+[卷部册辑])?第(\d+)([章回节集话篇])',
);
final RegExp _pureVolumeOnlyRe = RegExp(r'^第\d+[卷部册辑]$');

String _fullWidthDigitsToAscii(String input) {
  final buf = StringBuffer();
  for (final unit in input.codeUnits) {
    if (unit >= 0xFF10 && unit <= 0xFF19) {
      buf.writeCharCode(unit - 0xFF10 + 0x30);
    } else {
      buf.writeCharCode(unit);
    }
  }
  return buf.toString();
}

/// 章节标题跨源规范化（简体归一、全角数字转半角、去标点空白、中文章号转阿拉伯章号并去前导零）
String normalizeChapterTitleCanonical(String raw) {
  final simplified = ChineseVariantConverter.convert(
    _fullWidthDigitsToAscii(raw),
    ChineseVariantMode.simplified,
  );
  var out = simplified
      .replaceAll(RegExp(r'[\s：:·•\-—_【】\[\]（）()《》,，。!！?？]'), '')
      .toLowerCase();
  out = out.replaceAllMapped(_zhChapterNumRe, (m) {
    final n = CatalogTextNormalizer.parseChineseNumber(m.group(1)!);
    return n == null ? m.group(0)! : '第$n${m.group(2)!}';
  });
  return out.replaceAllMapped(
    _arabicLeadingZeroRe,
    (m) => '第${m.group(1)!}${m.group(2)!}',
  );
}

String? _extractChapterOrderKey(String canonical) {
  final m = _chapterOrderPrefixRe.firstMatch(canonical);
  if (m == null) return null;
  return '第${m.group(1)!}${m.group(2)!}';
}

bool _isSafeContainsPair(String aCanonical, String bCanonical) {
  if (aCanonical.length < 3 || bCanonical.length < 3) return false;
  final aIsPureVol = _pureVolumeOnlyRe.hasMatch(aCanonical);
  final bIsPureVol = _pureVolumeOnlyRe.hasMatch(bCanonical);
  final aOrder = _extractChapterOrderKey(aCanonical);
  final bOrder = _extractChapterOrderKey(bCanonical);
  // 禁止“纯卷名（如第1卷）”与含具体章号的条目互配
  if ((aIsPureVol && bOrder != null) || (bIsPureVol && aOrder != null)) {
    return false;
  }
  // 双方均含明确章号且章号不等时禁止包含匹配
  if (aOrder != null && bOrder != null && aOrder != bOrder) {
    return false;
  }
  return aCanonical.contains(bCanonical) || bCanonical.contains(aCanonical);
}

/// 根据新目录匹配章节（空白精确 → 紧凑精确 → 跨简繁/章号规范精确 → 安全规范包含 → 唯一章号对齐 → 安全兜底 → clamp）
({int index, String title, bool matched}) resolveRemappedChapter(
  List<({int index, String title})> chapters,
  String targetTitle,
  int fallbackIndex,
) {
  if (chapters.isEmpty) {
    return (index: 0, title: targetTitle, matched: false);
  }
  final cleanSpaces = normalizeChapterTitleSpaces(targetTitle);
  if (cleanSpaces.isNotEmpty) {
    for (final ch in chapters) {
      if (normalizeChapterTitleSpaces(ch.title) == cleanSpaces) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
  }
  final cleanCompact = normalizeChapterTitleCompact(targetTitle);
  if (cleanCompact.isNotEmpty) {
    for (final ch in chapters) {
      if (normalizeChapterTitleCompact(ch.title) == cleanCompact) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
  }
  final targetCanonical = normalizeChapterTitleCanonical(targetTitle);
  if (targetCanonical.isNotEmpty) {
    for (final ch in chapters) {
      if (normalizeChapterTitleCanonical(ch.title) == targetCanonical) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
    for (final ch in chapters) {
      final cand = normalizeChapterTitleCanonical(ch.title);
      if (_isSafeContainsPair(cand, targetCanonical)) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
    final targetOrder = _extractChapterOrderKey(targetCanonical);
    if (targetOrder != null) {
      ({int index, String title})? uniqueMatch;
      var hitCount = 0;
      for (final ch in chapters) {
        final candOrder =
            _extractChapterOrderKey(normalizeChapterTitleCanonical(ch.title));
        if (candOrder == targetOrder) {
          uniqueMatch = ch;
          hitCount++;
          if (hitCount > 1) break;
        }
      }
      if (hitCount == 1 && uniqueMatch != null) {
        return (
          index: uniqueMatch.index,
          title: uniqueMatch.title,
          matched: true,
        );
      }
    }
  }
  if (cleanCompact.length >= 3) {
    for (final ch in chapters) {
      final cand = normalizeChapterTitleCompact(ch.title);
      if (cand.length < 3) continue;
      final candCanonical = normalizeChapterTitleCanonical(ch.title);
      final targetSafe = targetCanonical.isNotEmpty ? targetCanonical : cleanCompact;
      final candSafe = candCanonical.isNotEmpty ? candCanonical : cand;
      if ((cand.contains(cleanCompact) || cleanCompact.contains(cand)) &&
          _isSafeContainsPair(candSafe, targetSafe)) {
        return (index: ch.index, title: ch.title, matched: true);
      }
    }
  }
  final clampedPos = fallbackIndex.clamp(0, chapters.length - 1);
  final fallback = chapters[clampedPos];
  return (index: fallback.index, title: fallback.title, matched: false);
}
