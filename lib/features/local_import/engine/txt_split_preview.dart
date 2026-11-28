import 'dart:math' as math;
import 'charset_and_txt_parser.dart';

/// 默认中文小说标准章回匹配正则
const String kDefaultChineseChapterPattern =
    r'^(?:'
    r'第\s*[零一二三四五六七八九十百千万两0-9]+\s*[章节回卷集部篇]'
    r'(?:[\s：:、.\-—]+[^\n]{0,40})?'
    r'|(?:序[章言曲]?|前言|楔子|引子|尾声|后记|番外|终章|内容简介)'
    r'(?:[\s：:、.\-—]+[^\n]{0,36})?'
    r'|Chapter\s*\d+(?:[\s：:.\-—]+[^\n]{0,40})?'
    r')$';

/// 数字序号分章匹配正则（如 `001 初遇`、`1. 序幕`、`[12] 尾声`）
const String kNumericIndexChapterPattern =
    r'^(?:[【\[]?\d{1,5}[】\]]?(?:[\s、.．:：\-—]+[^\n]{0,40})?)$';

/// 英文 Chapter / Part / Prologue 匹配正则
const String kEnglishChapterPattern =
    r'^(?:(?:Chapter|Part|Book|Section|Prologue|Epilogue)\b'
    r'(?:\s+[0-9IVXLCDM]+)?(?:[\s:.\-—]+[^\n]{0,45})?)$';

/// TXT 分章内置预设规则（对应设置/导入 UI 的 4 种分章策略）
enum TxtSplitRulePreset {
  standardChinese('标准中文章回', kDefaultChineseChapterPattern),
  numericIndex('数字序号章', kNumericIndexChapterPattern),
  englishChapter('英文 Chapter', kEnglishChapterPattern),
  fixedLength('按字数切分', null);

  const TxtSplitRulePreset(this.label, this.pattern);

  final String label;
  final String? pattern;

  /// 是否强制按固定字数分段切分（不匹配章回标题）
  bool get isLengthSplit => this == TxtSplitRulePreset.fixedLength;
}

/// TXT 分章前 200KB 快速预览结果
class TxtSplitPreviewResult {
  const TxtSplitPreviewResult({
    required this.chapterTitles,
    required this.totalMatchedInSample,
    required this.sampledBytes,
    required this.isTruncated,
    this.errorMessage,
    this.usedAutoSliceFallback = false,
  });

  final List<String> chapterTitles;
  final int totalMatchedInSample;
  final int sampledBytes;
  final bool isTruncated;
  final String? errorMessage;
  final bool usedAutoSliceFallback;

  bool get hasError => errorMessage != null && errorMessage!.isNotEmpty;
}

/// TXT 分章正则校验、前 200KB 快速预览与分段/重拼工具
class TxtSplitPreviewEngine {
  const TxtSplitPreviewEngine._();

  static const int maxPreviewBytes = 200 * 1024;
  static const int maxPreviewTitles = 20;
  static const int maxPatternLength = 400;

  static final RegExp _nestedQuantifierRe = RegExp(r'\([^)]*[+*][^)]*\)\s*[+*{]');
  static final RegExp _autoSliceTitleRe = RegExp(r'^第 \d+ 节$');
  static final RegExp _leadingFullWidthRe = RegExp(r'^\u3000+');

  /// 校验并安全编译自定义分章正则；`allowEmptyAsDefault: true` 时空串回退标准中文章回正则
  static ({RegExp? regex, String? error}) compileRuleRegex(
    String? customPattern, {
    bool allowEmptyAsDefault = true,
  }) {
    final trimmed = customPattern?.trim() ?? '';
    if (trimmed.isEmpty) {
      if (!allowEmptyAsDefault) return (regex: null, error: '请输入分章正则表达式');
      return (regex: RegExp(kDefaultChineseChapterPattern, caseSensitive: false), error: null);
    }
    if (trimmed.length > maxPatternLength) {
      return (regex: null, error: '正则表达式过长（最多 $maxPatternLength 个字符）');
    }
    if (_nestedQuantifierRe.hasMatch(trimmed)) {
      return (regex: null, error: '正则表达式存在回溯风险，请简化嵌套量词');
    }
    try {
      return (regex: RegExp(trimmed, caseSensitive: false), error: null);
    } on FormatException catch (e) {
      return (regex: null, error: '正则表达式语法错误：${e.message}');
    }
  }

  /// 判定单行是否符合当前分章正则（附带行长与引号对白保护，避免正文对话误切）
  static bool isHeadingLine(String trimmed, RegExp patternRe, {int maxLength = 45, bool guardQuotes = true}) {
    if (trimmed.isEmpty || trimmed.length > maxLength) return false;
    if (guardQuotes && (trimmed.contains('“') || trimmed.contains('”')) && !trimmed.startsWith('第')) {
      return false;
    }
    return patternRe.hasMatch(trimmed);
  }

  /// 安全截取并解码前 200KB 文本字节（防截断半个 UTF-8 多字节字符导致误回退 GBK 乱码）
  static ({String text, int sampledBytes, bool isTruncated}) decodePrefixBytesForPreview(
    List<int> bytes, {
    int maxBytes = maxPreviewBytes,
  }) {
    if (bytes.isEmpty) return (text: '', sampledBytes: 0, isTruncated: false);
    if (bytes.length <= maxBytes) {
      final decoded = CharsetAndTxtParser.decodeTextBytes(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      return (text: decoded, sampledBytes: bytes.length, isTruncated: false);
    }

    var cut = maxBytes;
    final isUtf16 = bytes.length >= 2 &&
        ((bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF));
    if (isUtf16) {
      if (cut.isOdd) cut--;
    } else {
      // 优先截在最后一个换行符处，天然避开任意多字节 UTF-8 / GBK 字符中间截断
      final searchStart = math.max(0, cut - 4096);
      var lastNewline = -1;
      for (var i = cut - 1; i >= searchStart; i--) {
        if (bytes[i] == 0x0A) {
          lastNewline = i;
          break;
        }
      }
      if (lastNewline > 0) {
        cut = lastNewline;
      } else {
        var back = 0;
        while (cut > 0 && back < 4 && (bytes[cut - 1] & 0xC0) == 0x80) {
          cut--;
          back++;
        }
        if (cut > 0 && (bytes[cut - 1] & 0xC0) == 0xC0) cut--;
      }
    }

    final slice = cut > 0 ? bytes.sublist(0, cut) : const <int>[];
    final decoded = CharsetAndTxtParser.decodeTextBytes(slice).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return (text: decoded, sampledBytes: slice.length, isTruncated: true);
  }

  /// 仅解码前 200KB 字节流并快速匹配返回前 20 条章名预览或正则校验错误提示
  static TxtSplitPreviewResult previewFromBytes({
    required List<int> bytes,
    TxtSplitRulePreset preset = TxtSplitRulePreset.standardChinese,
    String? customPattern,
    int autoSliceChars = 3500,
    int maxBytes = maxPreviewBytes,
    int maxTitles = maxPreviewTitles,
  }) {
    final prefix = decodePrefixBytesForPreview(bytes, maxBytes: maxBytes);
    return previewFromText(
      text: prefix.text,
      sampledBytes: prefix.sampledBytes,
      isTruncated: prefix.isTruncated,
      preset: preset,
      customPattern: customPattern,
      autoSliceChars: autoSliceChars,
      maxTitles: maxTitles,
    );
  }

  /// 对已解码样本文本执行快速分章规则预览（供既有本地书重分章前复用）
  static TxtSplitPreviewResult previewFromText({
    required String text,
    int sampledBytes = 0,
    bool isTruncated = false,
    TxtSplitRulePreset preset = TxtSplitRulePreset.standardChinese,
    String? customPattern,
    int autoSliceChars = 3500,
    int maxTitles = maxPreviewTitles,
  }) {
    final safeSlice = autoSliceChars.clamp(100, 50000);
    if (preset.isLengthSplit) {
      final sections = splitByParagraphLength(text, targetChars: safeSlice);
      return TxtSplitPreviewResult(
        chapterTitles: sections.take(maxTitles).map((s) => s.title).toList(growable: false),
        totalMatchedInSample: sections.length,
        sampledBytes: sampledBytes,
        isTruncated: isTruncated,
        usedAutoSliceFallback: true,
      );
    }

    final hasExplicitCustom = customPattern != null;
    final compiled = compileRuleRegex(
      hasExplicitCustom ? customPattern : preset.pattern,
      allowEmptyAsDefault: !hasExplicitCustom,
    );
    if (compiled.error != null || compiled.regex == null) {
      return TxtSplitPreviewResult(
        chapterTitles: const [],
        totalMatchedInSample: 0,
        sampledBytes: sampledBytes,
        isTruncated: isTruncated,
        errorMessage: compiled.error ?? '无效的分章正则表达式',
      );
    }

    final isCustomOrPreset = hasExplicitCustom || preset != TxtSplitRulePreset.standardChinese;
    final maxLen = isCustomOrPreset ? 72 : 45;
    final matchedTitles = <String>[];
    var totalMatched = 0;
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (isHeadingLine(trimmed, compiled.regex!, maxLength: maxLen, guardQuotes: !hasExplicitCustom)) {
        totalMatched++;
        if (matchedTitles.length < maxTitles) matchedTitles.add(trimmed);
      }
    }

    if (totalMatched < (hasExplicitCustom ? 1 : 2) && text.trim().isNotEmpty) {
      final fallback = splitByParagraphLength(text, targetChars: safeSlice);
      return TxtSplitPreviewResult(
        chapterTitles: fallback.take(maxTitles).map((s) => s.title).toList(growable: false),
        totalMatchedInSample: fallback.length,
        sampledBytes: sampledBytes,
        isTruncated: isTruncated,
        usedAutoSliceFallback: true,
      );
    }

    return TxtSplitPreviewResult(
      chapterTitles: matchedTitles,
      totalMatchedInSample: totalMatched,
      sampledBytes: sampledBytes,
      isTruncated: isTruncated,
    );
  }

  /// 按目标字数软分节（当无匹配章回或明确选择按字数切分时使用）
  static List<({String title, String body})> splitByParagraphLength(
    String text, {
    int targetChars = 3500,
  }) {
    final safeTarget = targetChars.clamp(100, 50000);
    final sections = <({String title, String body})>[];
    final buf = StringBuffer();
    var accChars = 0;

    void emitSection() {
      final content = buf.toString().trim();
      buf.clear();
      accChars = 0;
      if (content.isNotEmpty) sections.add((title: '第 ${sections.length + 1} 节', body: content));
    }

    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.length > safeTarget * 1.6) {
        if (accChars > 0) emitSection();
        for (final piece in _sliceOversizedParagraph(line, safeTarget)) {
          sections.add((title: '第 ${sections.length + 1} 节', body: piece));
        }
        continue;
      }
      buf.writeln(line);
      accChars += line.length;
      if (accChars >= safeTarget) emitSection();
    }
    emitSection();
    return sections;
  }

  static List<String> _sliceOversizedParagraph(String text, int targetChars) {
    final out = <String>[];
    var start = 0;
    while (start < text.length) {
      var end = start + targetChars;
      if (end >= text.length) {
        out.add(text.substring(start));
        break;
      }
      final searchLimit = (end + 300).clamp(0, text.length);
      var splitAt = -1;
      for (var i = end; i < searchLimit; i++) {
        final ch = text[i];
        if (ch == '。' || ch == '！' || ch == '？' || ch == '.' || ch == '!' || ch == '?') {
          splitAt = i + 1;
          break;
        }
      }
      end = splitAt > start ? splitAt : end;
      if (end < text.length) {
        final prevUnit = text.codeUnitAt(end - 1);
        if (prevUnit >= 0xD800 && prevUnit <= 0xDBFF) end++;
      }
      out.add(text.substring(start, end));
      start = end;
    }
    return out;
  }

  /// 将多章已缓存纯文本拼回可重分章全文（剥离排版缩进并还原非人造分节的章名行）
  static String assembleRestorableTxtText(
    Iterable<({String title, String content})> cachedChapters, {
    int? maxChars,
  }) {
    final buf = StringBuffer();
    for (final ch in cachedChapters) {
      final lines = ch.content
          .split('\n')
          .map((l) => l.replaceFirst(_leadingFullWidthRe, '').trimRight())
          .where((l) => l.trim().isNotEmpty)
          .toList(growable: false);
      if (lines.isEmpty) continue;
      final cleanTitle = ch.title.trim().replaceAll(RegExp(r'\s+'), ' ');
      final firstClean = lines.first.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (!_autoSliceTitleRe.hasMatch(cleanTitle) && cleanTitle.isNotEmpty && firstClean != cleanTitle) {
        buf.writeln(cleanTitle);
      }
      for (final line in lines) {
        buf.writeln(line);
      }
      if (maxChars != null && buf.length >= maxChars) break;
    }
    final combined = buf.toString();
    return (maxChars != null && combined.length > maxChars) ? combined.substring(0, maxChars) : combined;
  }
}
