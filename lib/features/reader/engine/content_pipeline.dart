import 'chapter_media_protocol.dart';

/// 单向内容处理管道：在抓包入库前执行一次清洗与分段规整
/// 严禁在排版重绘期间重复调用；严禁硬编码特定小说的角色名或剧情词；严禁误伤正常小说对白。
class ContentPipeline {
  const ContentPipeline();

  static final List<RegExp> _pureAdLinePatterns = [
    RegExp(
      r'^(?:本章未完[，,。]?请点击下一页继续阅读|请记住本书首发域名|天才一秒记住|最新网址[：:]|手机站全新改版).*$',
      caseSensitive: false,
    ),
    RegExp(
      r'^.*(?:www\.[a-z0-9\-]+\.(?:com|net|org|info|xyz|cc|la)|https?://[^\s]+).*$',
      caseSensitive: false,
    ),
    RegExp(
      r'^.*(?:求收藏|求推荐票|求月票|加入书签|投推荐票|点此报错).*$',
      caseSensitive: false,
    ),
    RegExp(
      r'^.*看最新(?:完整)?章节.{0,8}就上.*(?:阅读|小说|文学|谷|阁|网).*$',
      caseSensitive: false,
    ),
  ];

  static final RegExp _scriptStyleNoscriptRe = RegExp(
    r'<(script|style|noscript)\b[^>]*>[\s\S]*?</\1\s*>',
    caseSensitive: false,
  );
  static final RegExp _htmlTagRe = RegExp(r'<[^>]+>');
  static const String _openLt = r'(?:&amp;lt;|&lt;|<)';
  static const String _closeGt = r'(?:&amp;gt;|&gt;|>)';
  static const String _noAngle = r'(?:(?!&amp;[lg]t;|&[lg]t;|[<>])[^\r\n])';
  static final RegExp _escapedInlineNoisePairRe = RegExp(
    '$_openLt(b|i|u|s|em|strong|span|font)(?:\\s$_noAngle{0,40}?)?$_closeGt'
    r'([a-zA-Z0-9_\-\s]{0,12})'
    '$_openLt/\\1$_closeGt',
    caseSensitive: false,
  );
  static final RegExp _escapedInlineWrapperRe = RegExp(
    '$_openLt(b|i|u|s|em|strong|span|sup|sub|font)(?:\\s$_noAngle{0,40}?)?$_closeGt'
    '($_noAngle{0,120}?)'
    '$_openLt/\\1$_closeGt',
    caseSensitive: false,
  );
  static final RegExp _multiDialogueSplitRe =
      RegExp(r'([。！？!?…~][”’])\s*([“‘])');

  /// 清除上游站方残留的未转义/单转义/双转义短样式噪声标记（如 &lt;b&gt;in&lt;/b&gt;、<b>in</b>），
  /// 严禁跨尖括号实体吞字；包裹正常中文或 sub/sup 上下标时仅剥壳保留文字；最多 3 轮收敛多层嵌套空壳
  static String stripEscapedInlineMarkup(String input) {
    if (!input.contains('<') &&
        !input.contains('&lt;') &&
        !input.contains('&amp;lt;')) {
      return input;
    }
    var out = input;
    for (var round = 0; round < 3; round++) {
      final next = out
          .replaceAll(_escapedInlineNoisePairRe, '')
          .replaceAllMapped(_escapedInlineWrapperRe, (m) => m.group(2)!);
      if (next == out) break;
      out = next;
    }
    return out;
  }

  static final RegExp _leadingFullWidthRe = RegExp(r'^(\u3000+)');
  static final RegExp _zhSpaceBeforePunctRe = RegExp(
    r'([\u4E00-\u9FFF\u3000-\u303F\uFF00-\uFFEF\u2014\u2026\u2018\u2019\u201C\u201D])[ \t\u00A0]+([，。、；：？！…—”’）】》」』])',
  );
  static final RegExp _zhSpaceAfterOpenPunctRe = RegExp(
    r'([“‘（【《「『，。、；：？！…—”’）】》」』])[ \t\u00A0]+([\u4E00-\u9FFF“‘（【《「『])',
  );
  static final RegExp _multiHalfSpaceRe = RegExp(r'[ \t\u00A0]{2,}');

  /// 清理中文字符与中文标点间误夹杂的空白，保留首行全角缩进及英文词间单空格
  static String normalizeInlineSpaces(String text) {
    var indent = '';
    var body = text;
    final match = _leadingFullWidthRe.firstMatch(body);
    if (match != null) {
      indent = match.group(1)!;
      body = body.substring(indent.length);
    }
    body = body.replaceAll('\u00A0', ' ').trim();
    if (body.isEmpty) return '';

    // 最多两遍即可消除连续中文标点间（如 `" 。`）夹杂的多余空格
    for (var i = 0; i < 2; i++) {
      body = body.replaceAllMapped(
        _zhSpaceBeforePunctRe,
        (m) => '${m.group(1)}${m.group(2)}',
      );
    }
    body = body.replaceAllMapped(
      _zhSpaceAfterOpenPunctRe,
      (m) => '${m.group(1)}${m.group(2)}',
    );
    body = body.replaceAll(_multiHalfSpaceRe, ' ');
    return '$indent$body';
  }

  /// 将原始 HTML 片段或文本一次清洗为标准段落列表（带标准 2em 全角缩进）
  List<String> processHtmlToParagraphs(
    String rawHtmlOrText, {
    String? chapterTitle,
  }) {
    if (rawHtmlOrText.trim().isEmpty) return const [];

    // 1. 优先彻底剥离 script/style/noscript 整块内容，再保留块级换行结构并剥离其余标签
    var text = rawHtmlOrText
        .replaceAll(_scriptStyleNoscriptRe, '')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(
          RegExp(r'</(p|div|li|blockquote|h[1-6])>', caseSensitive: false),
          '\n',
        )
        .replaceAll(
          RegExp(r'<(p|div|li|blockquote|h[1-6])[^>]*>', caseSensitive: false),
          '\n',
        )
        .replaceAll(_htmlTagRe, '');

    text = _decodeEntities(text);

    // 2. 按行分割并洗净广告与空白
    final rawLines = text.split(RegExp(r'\r?\n'));
    final cleanTitle = _normalizeTitle(chapterTitle ?? '');
    final paragraphs = <String>[];

    for (final rawLine in rawLines) {
      var line = rawLine.replaceAll('\u00A0', ' ').trim();
      line = stripEscapedInlineMarkup(line);
      line = line.replaceFirst(RegExp(r'^[\u3000\s]+'), '').trim();
      if (line.isEmpty) continue;

      // 仅剥离首行与当前章名高度一致的重复标题（严格保护正文中含章名短词的对白）
      if (paragraphs.isEmpty &&
          cleanTitle.isNotEmpty &&
          _normalizeTitle(line) == cleanTitle) {
        continue;
      }

      if (_isPureAdLine(line)) continue;

      // 安全拆分挤在同一行里的连环台词
      final splitText = line.replaceAllMapped(
        _multiDialogueSplitRe,
        (m) => '${m.group(1)}\n${m.group(2)}',
      );

      for (final sub in splitText.split('\n')) {
        final s = normalizeInlineSpaces(sub);
        if (s.isNotEmpty) {
          paragraphs.add('\u3000\u3000$s');
        }
      }
    }

    return paragraphs;
  }

  /// 将清洗后的段落序列化为冷缓存纯文本（单换行分隔）
  String serializeParagraphs(List<String> paragraphs) {
    return paragraphs.join('\n');
  }

  /// 从已落盘冷缓存直接反序列化为段落列表并清洗标点前多余空格与历史转义噪声标记
  List<String> parseCachedText(String cachedText) {
    if (cachedText.trim().isEmpty) return const [];
    final out = <String>[];
    for (final line in cachedText.split('\n')) {
      if (isImageTokenParagraph(line)) {
        out.add(line);
        continue;
      }
      final clean = normalizeInlineSpaces(stripEscapedInlineMarkup(line));
      if (clean.isNotEmpty) out.add(clean);
    }
    return out;
  }

  static bool _isPureAdLine(String line) {
    final hasUrl = line.contains('http://') ||
        line.contains('https://') ||
        RegExp(r'\b[a-z0-9\-]+\.(com|cn|net|org|xyz|cc|info)\b',
                caseSensitive: false)
            .hasMatch(line);

    // 长段落保护：超过 45 字且不含 URL，大概率为小说正常情节，绝不误删
    if (line.length > 45 && !hasUrl) {
      return false;
    }

    for (final pattern in _pureAdLinePatterns) {
      if (pattern.hasMatch(line)) return true;
    }
    return false;
  }

  static String _normalizeTitle(String raw) {
    return raw
        .replaceAll(RegExp(r'[\s《》【】\[\]（）()\-：:第章回节]'), '')
        .toLowerCase();
  }

  static String _decodeEntities(String input) {
    var out = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&#160;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&mdash;', '—')
        .replaceAll('&hellip;', '…')
        .replaceAll('&ldquo;', '“')
        .replaceAll('&rdquo;', '”');

    out = out.replaceAllMapped(RegExp(r'&#([xX]?)([0-9a-fA-F]{1,8});'), (m) {
      final isHex = m.group(1)!.isNotEmpty;
      final code = int.tryParse(m.group(2)!, radix: isHex ? 16 : 10);
      if (code == null || code > 0x10FFFF) return '';
      if (code == 0x0A || code == 0x0D) return String.fromCharCode(code);
      if (code < 0x20 || (code >= 0xD800 && code <= 0xDFFF)) return '';
      return String.fromCharCode(code);
    });

    // 最后解码 &amp;，避免 &amp;lt; / &amp;#65; 发生双重反转义
    return out.replaceAll('&amp;', '&');
  }
}
