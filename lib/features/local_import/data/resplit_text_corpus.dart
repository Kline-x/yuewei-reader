import 'dart:math' as math;
import '../../reader/domain/chapter_offset_mapper.dart';
import '../engine/charset_and_txt_parser.dart';

/// 重分章或重新导入前采集的旧章节文本快照
class OldChapterSnapshot {
  const OldChapterSnapshot({
    required this.index,
    required this.title,
    required this.content,
  });

  final int index;
  final String title;
  final String content;
}

/// 跨章节文本检索命中位置（以新章节下标与章内 UTF-16 起止偏移表示）
typedef ResplitTextHit = ({ResplitChapterEntry entry, int start, int end});

/// 重分章新旧文本语料索引与多策略匹配定位器（纯内存只读，无 DB 副作用）
class ResplitTextCorpus {
  ResplitTextCorpus({
    required this.oldSnapshots,
    required List<LocalParsedChapter> newChapters,
  }) {
    var oldAcc = 0;
    var anyOld = false;
    for (final snap in oldSnapshots) {
      if (snap.content.isNotEmpty) anyOld = true;
      _oldByIndex[snap.index] = (start: oldAcc, snapshot: snap);
      oldAcc += snap.content.length + 1;
    }
    hasOldContent = anyOld;
    oldTotalLen = math.max(1, oldAcc);

    var newAcc = 0;
    final entries = <ResplitChapterEntry>[];
    final pairs = <({int index, String title})>[];
    for (final ch in newChapters) {
      entries.add(ResplitChapterEntry(chapter: ch, globalStart: newAcc));
      pairs.add((index: ch.index, title: ch.title));
      newAcc += ch.serializedContent.length + 1;
    }
    newEntries = entries;
    chapterPairs = pairs;
    newTotalLen = math.max(1, newAcc);
  }

  static const int anchorWindowChars = 24;
  static const int _minForwardAnchorChars = 6;
  static const int _minBackwardAnchorChars = 4;

  final List<OldChapterSnapshot> oldSnapshots;
  final Map<int, ({int start, OldChapterSnapshot snapshot})> _oldByIndex = {};
  late final bool hasOldContent;
  late final int oldTotalLen;
  late final List<ResplitChapterEntry> newEntries;
  late final List<({int index, String title})> chapterPairs;
  late final int newTotalLen;

  /// 计算旧章节偏移对应的旧全文游标，并返回夹紧后的章内偏移及旧章快照
  ({int globalPos, int clampedOffset, OldChapterSnapshot? snapshot}) locateOldOffset(
    int chapterIndex,
    int charOffset,
  ) {
    final hit = _oldByIndex[chapterIndex];
    if (hit != null) {
      final clamped = charOffset.clamp(0, hit.snapshot.content.length);
      return (globalPos: hit.start + clamped, clampedOffset: clamped, snapshot: hit.snapshot);
    }
    final ratio = oldSnapshots.isEmpty ? 0.0 : (chapterIndex.clamp(0, oldSnapshots.length) / oldSnapshots.length);
    return (globalPos: (ratio * oldTotalLen).round(), clampedOffset: 0, snapshot: null);
  }

  /// 将旧全文累计偏移按新/旧全文比例投影至新全文坐标，用作多命中歧义消解与兜底映射
  int projectToNewGlobalPos(int oldGlobalPos) {
    final projected = (oldGlobalPos * (newTotalLen / oldTotalLen)).round();
    return projected.clamp(0, math.max(0, newTotalLen - 1));
  }

  /// 按新全文绝对偏移定位所属新章节与安全对齐的章内字符偏移
  ({LocalParsedChapter chapter, int offset}) resolveNewPosition(int targetNewGlobalPos) {
    if (newEntries.isEmpty) {
      throw StateError('新章节列表为空，无法映射坐标');
    }
    final clamped = targetNewGlobalPos.clamp(0, math.max(0, newTotalLen - 1)).toInt();
    for (final entry in newEntries) {
      final end = entry.globalStart + entry.content.length;
      if (clamped <= end) {
        final localOffset = (clamped - entry.globalStart).clamp(0, entry.content.length).toInt();
        final offset = ChapterOffsetMapper.alignUtf16Boundary(entry.content, localOffset);
        return (chapter: entry.chapter, offset: offset);
      }
    }
    final last = newEntries.last;
    return (chapter: last.chapter, offset: last.content.length);
  }

  /// 在全部新章节正文检索目标片段，优先精确子串匹配，失败则折叠空白映射，多命中取最近处
  ResplitTextHit? findBestMatch(
    String query,
    int targetNewGlobalPos, {
    bool exactFirst = true,
  }) {
    if (exactFirst && query.isNotEmpty) {
      final exact = _searchAll(
        targetNewGlobalPos,
        (entry, from) => entry.content.indexOf(query, from),
        (entry, idx) => (start: idx, end: idx + query.length),
      );
      if (exact != null) return exact;
    }

    final strippedQuery = stripIgnorableSpaces(query);
    if (strippedQuery.isEmpty) return null;
    return _searchAll(
      targetNewGlobalPos,
      (entry, from) => entry.findStrippedIndex(strippedQuery, from),
      (entry, idx) => entry.resolveStrippedRange(idx, strippedQuery.length),
    );
  }

  ResplitTextHit? _searchAll(
    int targetNewGlobalPos,
    int Function(ResplitChapterEntry entry, int from) findNext,
    ({int start, int end}) Function(ResplitChapterEntry entry, int idx) resolveRange,
  ) {
    ResplitTextHit? best;
    var bestDist = 1 << 30;
    for (final entry in newEntries) {
      var from = 0;
      while (true) {
        final idx = findNext(entry, from);
        if (idx < 0) break;
        final range = resolveRange(entry, idx);
        final dist = (entry.globalStart + range.start - targetNewGlobalPos).abs();
        if (dist < bestDist) {
          bestDist = dist;
          best = (entry: entry, start: range.start, end: range.end);
        }
        from = idx + 1;
      }
    }
    return best;
  }

  /// 基于旧章给定位置的前后短非空白锚定片段，在新章节中精准还原对应偏移（同段优先防跨章标题干扰）
  ({int index, String title, int offset})? locateByOldAnchor({
    required String oldContent,
    required int oldOffset,
    required int targetNewPos,
  }) {
    final safeOld = oldOffset.clamp(0, oldContent.length);

    for (final stopAtNewline in const [true, false]) {
      final forward = _collectNonSpaceForward(oldContent, safeOld, anchorWindowChars, stopAtNewline: stopAtNewline);
      if (forward.length >= _minForwardAnchorChars) {
        final hit = findBestMatch(forward, targetNewPos);
        if (hit != null) {
          final offset = adjustOffsetForIndent(
            oldContent: oldContent,
            oldOffset: safeOld,
            newContent: hit.entry.content,
            matchedOffset: hit.start,
          );
          return (index: hit.entry.chapter.index, title: hit.entry.chapter.title, offset: offset);
        }
      }
    }

    for (final stopAtNewline in const [true, false]) {
      final backward = _collectNonSpaceBackward(oldContent, safeOld, anchorWindowChars, stopAtNewline: stopAtNewline);
      if (backward.length >= _minBackwardAnchorChars) {
        final hit = findBestMatch(backward, targetNewPos);
        if (hit != null) {
          return (
            index: hit.entry.chapter.index,
            title: hit.entry.chapter.title,
            offset: hit.end.clamp(0, hit.entry.content.length),
          );
        }
      }
    }
    return null;
  }

  /// 当旧坐标指向行首缩进（`\u3000`）时，新坐标回退到对应行首缩进位，保证页首与段首对齐
  static int adjustOffsetForIndent({
    required String? oldContent,
    required int oldOffset,
    required String newContent,
    required int matchedOffset,
  }) {
    final pointedAtIndent =
        oldContent != null && oldOffset < oldContent.length && oldContent.codeUnitAt(oldOffset) == 0x3000;
    if (!pointedAtIndent) return matchedOffset;
    var pos = matchedOffset;
    while (pos > 0 && newContent.codeUnitAt(pos - 1) == 0x3000) {
      pos--;
    }
    return (pos == 0 || newContent.codeUnitAt(pos - 1) == 0x0A) ? pos : matchedOffset;
  }

  static bool isIgnorableSpace(int unit) =>
      unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0x3000 || unit == 0x00A0;

  static String stripIgnorableSpaces(String text) {
    final buf = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (!isIgnorableSpace(unit)) buf.writeCharCode(unit);
    }
    return buf.toString();
  }

  static String _collectNonSpaceForward(
    String text,
    int startOffset,
    int maxUnits, {
    bool stopAtNewline = false,
  }) {
    final buf = StringBuffer();
    for (var i = startOffset; i < text.length && buf.length < maxUnits; i++) {
      final unit = text.codeUnitAt(i);
      if (stopAtNewline && unit == 0x0A && buf.isNotEmpty) break;
      if (isIgnorableSpace(unit)) continue;
      buf.writeCharCode(unit);
      if (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length) {
        buf.writeCharCode(text.codeUnitAt(++i));
      }
    }
    return buf.toString();
  }

  static String _collectNonSpaceBackward(
    String text,
    int endOffset,
    int maxUnits, {
    bool stopAtNewline = false,
  }) {
    final units = <int>[];
    for (var i = endOffset - 1; i >= 0 && units.length < maxUnits; i--) {
      final unit = text.codeUnitAt(i);
      if (stopAtNewline && unit == 0x0A && units.isNotEmpty) break;
      if (isIgnorableSpace(unit)) continue;
      if (unit >= 0xDC00 && unit <= 0xDFFF && i - 1 >= 0) {
        units.add(unit);
        units.add(text.codeUnitAt(--i));
      } else {
        units.add(unit);
      }
    }
    return String.fromCharCodes(units.reversed);
  }
}

/// 单个新章节的懒构建去空白索引包装
class ResplitChapterEntry {
  ResplitChapterEntry({required this.chapter, required this.globalStart});

  final LocalParsedChapter chapter;
  final int globalStart;
  _StrippedTextIndex? _strippedCache;

  String get content => chapter.serializedContent;
  _StrippedTextIndex get _strippedIndex => _strippedCache ??= _StrippedTextIndex.build(content);

  /// 在折叠空白后的正文串中检索子串起始位置
  int findStrippedIndex(String strippedQuery, int from) =>
      _strippedIndex.stripped.indexOf(strippedQuery, from);

  /// 将折叠空白串匹配范围映射回原始 `serializedContent` 的 UTF-16 起止偏移
  ({int start, int end}) resolveStrippedRange(int idx, int queryLen) {
    final indices = _strippedIndex.origIndices;
    final rawEnd = ChapterOffsetMapper.alignUtf16Boundary(
      content,
      indices[idx + queryLen - 1] + 1,
      moveForward: true,
    );
    return (start: indices[idx], end: rawEnd);
  }
}

class _StrippedTextIndex {
  const _StrippedTextIndex({required this.stripped, required this.origIndices});

  final String stripped;
  final List<int> origIndices;

  static _StrippedTextIndex build(String content) {
    final buf = StringBuffer();
    final indices = <int>[];
    for (var i = 0; i < content.length; i++) {
      final unit = content.codeUnitAt(i);
      if (ResplitTextCorpus.isIgnorableSpace(unit)) continue;
      buf.writeCharCode(unit);
      indices.add(i);
    }
    return _StrippedTextIndex(stripped: buf.toString(), origIndices: indices);
  }
}
