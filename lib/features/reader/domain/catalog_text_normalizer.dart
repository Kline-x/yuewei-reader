import 'chinese_variant_converter.dart';

/// 原标题中的 UTF-16 安全高亮区间 `[start, end)`
class CatalogHighlightSpan {
  const CatalogHighlightSpan(this.start, this.end);

  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is CatalogHighlightSpan && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// 携带原始 UTF-16 起止坐标映射的规范化文本视图
class CatalogMappedText {
  const CatalogMappedText(this.text, this.origStarts, this.origEnds);

  final String text;
  final List<int> origStarts;
  final List<int> origEnds;

  CatalogHighlightSpan? spanFor(String raw, int start, int end) {
    if (raw.isEmpty ||
        start < 0 ||
        start >= origStarts.length ||
        end <= start ||
        end > origEnds.length) {
      return null;
    }
    var s = origStarts[start].clamp(0, raw.length);
    var e = origEnds[end - 1].clamp(s, raw.length);
    if (s > 0 && s < raw.length && _isLowSurrogate(raw.codeUnitAt(s))) s--;
    if (e < raw.length && _isLowSurrogate(raw.codeUnitAt(e))) e++;
    return s < e ? CatalogHighlightSpan(s, e) : null;
  }

  static bool _isLowSurrogate(int cu) => cu >= 0xDC00 && cu <= 0xDFFF;
}

class SpanReplacement {
  const SpanReplacement(this.start, this.end, this.replacement);

  final int start;
  final int end;
  final String replacement;
}

/// 目录文本规范化（全半角/简体/小写/NBSP）、去空白压缩与中文数字严格状态机解析工具
class CatalogTextNormalizer {
  const CatalogTextNormalizer._();

  static const String zhDigits = '零〇一二两兩三四五六七八九壹贰貳叁參肆伍陆陸柒捌玖';
  static const String zhUnits = '十百千万拾佰仟萬';
  static const String zhAll = '$zhDigits$zhUnits';

  static const Map<int, int> _digitValues = {
    0x96F6: 0, 0x3007: 0,
    0x4E00: 1, 0x58F9: 1,
    0x4E8C: 2, 0x4E24: 2, 0x5169: 2, 0x8D30: 2, 0x8CB3: 2,
    0x4E09: 3, 0x53C1: 3, 0x53C3: 3,
    0x56DB: 4, 0x8086: 4,
    0x4E94: 5, 0x4F0D: 5,
    0x516D: 6, 0x9646: 6, 0x9678: 6,
    0x4E03: 7, 0x67D2: 7,
    0x516B: 8, 0x634C: 8,
    0x4E5D: 9, 0x7396: 9,
  };

  static const Map<int, int> _unitValues = {
    0x5341: 10, 0x62FE: 10,
    0x767E: 100, 0x4F70: 100,
    0x5343: 1000, 0x4EDF: 1000,
    0x4E07: 10000, 0x842C: 10000,
  };

  /// 全角转半角（含 NBSP）、简体归一并小写，同时建立到原始 UTF-16 下标的精确映射
  static CatalogMappedText normalizeWithMap(String input) {
    if (input.isEmpty) return const CatalogMappedText('', [], []);
    final simplified = ChineseVariantConverter.convert(
      input,
      ChineseVariantMode.simplified,
    );
    final buf = StringBuffer();
    final starts = <int>[];
    final ends = <int>[];
    var i = 0;
    while (i < simplified.length) {
      final cu = simplified.codeUnitAt(i);
      if (cu >= 0xD800 &&
          cu <= 0xDBFF &&
          i + 1 < simplified.length &&
          simplified.codeUnitAt(i + 1) >= 0xDC00 &&
          simplified.codeUnitAt(i + 1) <= 0xDFFF) {
        buf.write(simplified.substring(i, i + 2));
        starts.addAll([i, i]);
        ends.addAll([i + 2, i + 2]);
        i += 2;
        continue;
      }
      final mapped = (cu == 0x3000 || cu == 0x00A0)
          ? ' '
          : (cu >= 0xFF01 && cu <= 0xFF5E)
              ? String.fromCharCode(cu - 0xFEE0)
              : simplified[i].toLowerCase();
      buf.write(mapped);
      for (var k = 0; k < mapped.length; k++) {
        starts.add(i);
        ends.add(i + 1);
      }
      i++;
    }
    return CatalogMappedText(buf.toString(), starts, ends);
  }

  static CatalogMappedText compact(CatalogMappedText src) {
    final buf = StringBuffer();
    final starts = <int>[];
    final ends = <int>[];
    for (var i = 0; i < src.text.length; i++) {
      final cu = src.text.codeUnitAt(i);
      if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D || cu == 0xA0) {
        continue;
      }
      buf.write(src.text[i]);
      starts.add(src.origStarts[i]);
      ends.add(src.origEnds[i]);
    }
    return CatalogMappedText(buf.toString(), starts, ends);
  }

  static CatalogMappedText applyReplacements(
    CatalogMappedText src,
    List<SpanReplacement> rawReps,
  ) {
    if (rawReps.isEmpty) return src;
    final sorted = List<SpanReplacement>.of(rawReps)
      ..sort((a, b) {
        final cmp = a.start.compareTo(b.start);
        return cmp != 0 ? cmp : b.end.compareTo(a.end);
      });
    final chosen = <SpanReplacement>[];
    var cursor = 0;
    for (final r in sorted) {
      if (r.start < cursor ||
          r.start < 0 ||
          r.end > src.text.length ||
          r.end <= r.start) {
        continue;
      }
      chosen.add(r);
      cursor = r.end;
    }
    if (chosen.isEmpty) return src;

    final buf = StringBuffer();
    final starts = <int>[];
    final ends = <int>[];
    var idx = 0;
    for (final r in chosen) {
      while (idx < r.start) {
        buf.write(src.text[idx]);
        starts.add(src.origStarts[idx]);
        ends.add(src.origEnds[idx]);
        idx++;
      }
      final oStart = src.origStarts[r.start];
      final oEnd = src.origEnds[r.end - 1];
      buf.write(r.replacement);
      for (var k = 0; k < r.replacement.length; k++) {
        starts.add(oStart);
        ends.add(oEnd);
      }
      idx = r.end;
    }
    while (idx < src.text.length) {
      buf.write(src.text[idx]);
      starts.add(src.origStarts[idx]);
      ends.add(src.origEnds[idx]);
      idx++;
    }
    return CatalogMappedText(buf.toString(), starts, ends);
  }

  /// 严格解析中文数字串为整数（拒绝重复万、非法零位、尾零及口语缩略串；保留无单位逐位串如 `二〇二五`）
  static int? parseChineseNumber(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    var hasUnit = false;
    for (var i = 0; i < s.length; i++) {
      final cu = s.codeUnitAt(i);
      if (_unitValues.containsKey(cu)) {
        hasUnit = true;
      } else if (!_digitValues.containsKey(cu)) {
        return null;
      }
    }
    if (!hasUnit) {
      var val = 0;
      for (var i = 0; i < s.length; i++) {
        val = val * 10 + _digitValues[s.codeUnitAt(i)]!;
        if (val > 99999999) return null;
      }
      return val;
    }

    var total = 0, section = 0, number = 0, lastUnit = 100000;
    var seenWan = false, hasNumber = false, sawZero = false;

    for (var i = 0; i < s.length; i++) {
      final cu = s.codeUnitAt(i);
      final digit = _digitValues[cu];
      if (digit != null) {
        if (digit == 0) {
          if (hasNumber || sawZero || (section == 0 && total == 0)) return null;
          sawZero = true;
        } else {
          if (hasNumber) return null;
          number = digit;
          hasNumber = true;
        }
        continue;
      }
      final unit = _unitValues[cu]!;
      if (unit == 10000) {
        if (seenWan || sawZero || (!hasNumber && section == 0)) return null;
        seenWan = true;
        total = (section + number) * 10000;
        if (total > 99999999) return null;
        section = 0;
        number = 0;
        hasNumber = false;
        sawZero = false;
        lastUnit = 100000;
        continue;
      }
      if (unit >= lastUnit) return null;
      if (!hasNumber) {
        if (unit == 10 && section == 0 && total == 0 && !sawZero) {
          number = 1;
        } else {
          return null;
        }
      }
      section += number * unit;
      number = 0;
      hasNumber = false;
      sawZero = false;
      lastUnit = unit;
    }

    if (sawZero && !hasNumber) return null;
    if (hasNumber && !sawZero && lastUnit > 10 && (section > 0 || total > 0)) {
      return null;
    }
    final result = total + section + number;
    return (result >= 0 && result <= 99999999) ? result : null;
  }
}
