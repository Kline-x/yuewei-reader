import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:characters/characters.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:path/path.dart' as p;
import '../../reader/engine/content_pipeline.dart';
import 'txt_split_preview.dart';

/// 本地解析产出的单章结构（纯 Dart 值，可安全跨 Isolate 传递）
class LocalParsedChapter {
  const LocalParsedChapter({
    required this.index,
    required this.title,
    required this.serializedContent,
    this.rawLength = 0,
    this.assets = const [],
  });

  final int index;
  final String title;
  final String serializedContent;
  final int rawLength;
  final List<({String assetName, List<int> bytes})> assets;
}

/// 本地 TXT / EPUB 解析产出的整书结构（纯 Dart 值，可安全跨 Isolate 传递）
class LocalParsedBook {
  const LocalParsedBook({
    required this.title,
    required this.author,
    required this.intro,
    required this.format,
    required this.chapters,
    this.coverBytes,
    this.coverExt = '.jpg',
  });

  final String title;
  final String author;
  final String intro;
  final String format;
  final List<LocalParsedChapter> chapters;
  final List<int>? coverBytes;
  final String coverExt;
}

/// 字符集自动探测与本地 TXT 后台分章引擎（支持自定义分章正则与字数切分）
class CharsetAndTxtParser {
  const CharsetAndTxtParser._();

  static const int defaultAutoSliceChars = 3500;
  static const ContentPipeline _pipeline = ContentPipeline();

  /// BOM + 严格 UTF-8 + fast_gbk 自动探测解码
  static String decodeTextBytes(List<int> bytes) {
    if (bytes.isEmpty) return '';
    if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _decodeUtf16(bytes, littleEndian: true);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return _decodeUtf16(bytes, littleEndian: false);
    }
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return gbk.decode(bytes, allowMalformed: true);
    }
  }

  static String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
    final len = (bytes.length - 2) ~/ 2;
    final units = Uint16List(len);
    for (var i = 0; i < len; i++) {
      final b0 = bytes[2 + i * 2];
      final b1 = bytes[2 + i * 2 + 1];
      units[i] = littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1);
    }
    return String.fromCharCodes(units);
  }

  /// 从文件名推断书名与作者（剔除校对版/全本标签与常见书名号）
  static ({String title, String author}) inferMetaFromFileName(String fileName) {
    var stem = p.basenameWithoutExtension(fileName).trim();
    var author = '';
    final authorMatch = RegExp(r'[\s_\-\(（\[]*作者[：:]\s*([^\s\)）\]]+)').firstMatch(stem);
    if (authorMatch != null) {
      author = (authorMatch.group(1) ?? '').trim();
      stem = stem.replaceRange(authorMatch.start, authorMatch.end, '').trim();
    }
    final quoted = RegExp(r'《([^》]+)》').firstMatch(stem);
    if (quoted != null && (quoted.group(1) ?? '').trim().isNotEmpty) {
      stem = quoted.group(1)!.trim();
    } else {
      stem = stem
          .replaceAll(
            RegExp(r'[\(\[（【][^)\]）】]*(?:全本|校对|精校|完结|TXT)[^)\]）】]*[\)\]）】]', caseSensitive: false),
            '',
          )
          .replaceAll(RegExp(r'[《》]'), '')
          .trim();
    }
    return (title: stem.isEmpty ? '未命名藏书' : stem, author: author);
  }

  /// 在独立 Isolate 中解析 TXT 字节流，确保不阻塞主线程 UI
  static Future<LocalParsedBook> parseInIsolate({
    required List<int> bytes,
    required String fileName,
    String? customPattern,
    int autoSliceChars = defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) {
    final safeBytes = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    return Isolate.run(
      () => parseSync(
        bytes: safeBytes,
        fileName: fileName,
        customPattern: customPattern,
        autoSliceChars: autoSliceChars,
        forceAutoSlice: forceAutoSlice,
      ),
    );
  }

  /// 在独立 Isolate 中直接按新分章规则重切已解码全文（供既有本地 TXT 重分章复用）
  static Future<LocalParsedBook> parseTextInIsolate({
    required String text,
    required String title,
    String author = '',
    String? customPattern,
    int autoSliceChars = defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) {
    return Isolate.run(
      () => parseTextSync(
        text: text,
        title: title,
        author: author,
        customPattern: customPattern,
        autoSliceChars: autoSliceChars,
        forceAutoSlice: forceAutoSlice,
      ),
    );
  }

  /// 同步解析 TXT 字节流为分章书籍结构
  static LocalParsedBook parseSync({
    required List<int> bytes,
    required String fileName,
    String? customPattern,
    int autoSliceChars = defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) {
    final meta = inferMetaFromFileName(fileName);
    final rawText = decodeTextBytes(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return parseTextSync(
      text: rawText,
      title: meta.title,
      author: meta.author,
      customPattern: customPattern,
      autoSliceChars: autoSliceChars,
      forceAutoSlice: forceAutoSlice,
    );
  }

  /// 同步将已解码全文按指定分章规则切分为章节列表
  static LocalParsedBook parseTextSync({
    required String text,
    required String title,
    String author = '',
    String? customPattern,
    int autoSliceChars = defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) {
    final rawText = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (rawText.trim().isEmpty) {
      return LocalParsedBook(title: title, author: author, intro: '', format: 'txt', chapters: const []);
    }

    final safeSliceChars = autoSliceChars.clamp(100, 50000);
    final List<({String title, String body})> sections;
    if (forceAutoSlice) {
      sections = splitByParagraphLength(rawText, targetChars: safeSliceChars);
    } else {
      final hasCustom = customPattern != null && customPattern.trim().isNotEmpty;
      final compiled = TxtSplitPreviewEngine.compileRuleRegex(customPattern, allowEmptyAsDefault: true);
      if (compiled.error != null || compiled.regex == null) {
        throw FormatException(compiled.error ?? '无效的分章正则表达式');
      }
      final rawChapters = _splitByHeadings(
        rawText,
        compiled.regex!,
        maxHeadingLen: hasCustom ? 72 : 45,
        guardQuotes: !hasCustom,
      );
      sections = rawChapters.length >= (hasCustom ? 1 : 2)
          ? rawChapters
          : splitByParagraphLength(rawText, targetChars: safeSliceChars);
    }

    final chapters = <LocalParsedChapter>[];
    for (final sec in sections) {
      final cleaned = _pipeline.processHtmlToParagraphs(sec.body, chapterTitle: sec.title);
      if (cleaned.isEmpty) continue;
      final serialized = _pipeline.serializeParagraphs(cleaned);
      chapters.add(LocalParsedChapter(
        index: chapters.length,
        title: sec.title,
        serializedContent: serialized,
        rawLength: serialized.length,
      ));
    }

    // 极端短文本兜底，确保非空文件至少拥有一章可读内容
    if (chapters.isEmpty) {
      final fallback = _pipeline.processHtmlToParagraphs(rawText);
      final serialized = fallback.isNotEmpty ? _pipeline.serializeParagraphs(fallback) : '\u3000\u3000${rawText.trim()}';
      chapters.add(LocalParsedChapter(
        index: 0,
        title: '第 1 节',
        serializedContent: serialized,
        rawLength: serialized.length,
      ));
    }

    return LocalParsedBook(
      title: title,
      author: author,
      intro: _extractPreviewIntro(chapters.first.serializedContent),
      format: 'txt',
      chapters: chapters,
    );
  }

  /// 按目标字数软分节（供文本切分与自定义预设复用）
  static List<({String title, String body})> splitByParagraphLength(
    String text, {
    int targetChars = defaultAutoSliceChars,
  }) =>
      TxtSplitPreviewEngine.splitByParagraphLength(text, targetChars: targetChars);

  static List<({String title, String body})> _splitByHeadings(
    String text,
    RegExp headingRe, {
    required int maxHeadingLen,
    required bool guardQuotes,
  }) {
    final result = <({String title, String body})>[];
    String? currentTitle;
    final buffer = StringBuffer();

    void flushCurrent() {
      final content = buffer.toString().trim();
      buffer.clear();
      if (content.isEmpty) return;
      final title = currentTitle;
      if (title != null) {
        result.add((title: title, body: content));
      } else if (content.length >= 20) {
        result.add((title: '序章', body: content));
      }
    }

    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (TxtSplitPreviewEngine.isHeadingLine(trimmed, headingRe, maxLength: maxHeadingLen, guardQuotes: guardQuotes)) {
        flushCurrent();
        currentTitle = trimmed;
      } else {
        buffer.writeln(line);
      }
    }
    flushCurrent();
    return result;
  }

  static String _extractPreviewIntro(String firstChapterSerialized) {
    final clean = firstChapterSerialized.replaceAll('\u3000', '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final chars = clean.characters;
    return chars.length <= 120 ? clean : '${chars.take(120)}…';
  }
}
