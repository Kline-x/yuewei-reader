/// 章节正文图文混排协议常量：图片占位段落前缀与后缀
const String kChapterImageTokenPrefix = '[[yw_img:';
const String kChapterImageTokenSuffix = ']]';

final RegExp _safeAssetFileNameRe = RegExp(
  r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,120}\.(?:png|jpe?g|webp|gif)$',
  caseSensitive: false,
);
final RegExp _dimensionPairRe = RegExp(r'^(\d+)x(\d+)$', caseSensitive: false);
final RegExp _inlineImageTokenRe = RegExp(r'\[\[yw_img:[^\]]*\]\]');

/// 章节内嵌插图令牌值对象（对应 `[[yw_img:<safeFileName>|<width>x<height>|<alt>]]`）
class ChapterImageToken {
  const ChapterImageToken({
    required this.assetName,
    required this.width,
    required this.height,
    this.alt = '',
  });

  final String assetName;
  final int width;
  final int height;
  final String alt;

  /// 图片宽高比（高度异常时回退 1.0，供阅读器按比例占位排版）
  double get aspectRatio => height > 0 ? width / height : 1.0;

  /// 序列化为标准章节图文令牌段落文本
  String format() => formatImageToken(
        assetName: assetName,
        width: width,
        height: height,
        alt: alt,
      );

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ChapterImageToken &&
            other.assetName == assetName &&
            other.width == width &&
            other.height == height &&
            other.alt == alt);
  }

  @override
  int get hashCode => Object.hash(assetName, width, height, alt);

  @override
  String toString() => format();
}

/// 清洗插图说明文本：剥离协议分隔符、方括号与换行，并折叠多余空白
String sanitizeImageTokenAlt(String raw) {
  if (raw.isEmpty) return '';
  final cleaned = raw
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .replaceAll('\t', ' ')
      .replaceAll('|', ' ')
      .replaceAll('[', ' ')
      .replaceAll(']', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.length <= 120) return cleaned;
  return cleaned.substring(0, 120).trim();
}

/// 校验并提取合法的图片资产文件名（严防路径穿越与非法字符）
String? normalizeSafeImageAssetName(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.contains('/') ||
      trimmed.contains('\\') ||
      trimmed.contains('..')) {
    return null;
  }
  if (!_safeAssetFileNameRe.hasMatch(trimmed)) {
    return null;
  }
  return trimmed;
}

/// 格式化生成标准图片占位令牌字符串：`[[yw_img:<safeFileName>|<width>x<height>|<alt>]]`
String formatImageToken({
  required String assetName,
  required int width,
  required int height,
  String alt = '',
}) {
  final safeName = normalizeSafeImageAssetName(assetName) ??
      _fallbackSafeAssetName(assetName);
  final safeW = width.clamp(1, 65535);
  final safeH = height.clamp(1, 65535);
  final safeAlt = sanitizeImageTokenAlt(alt);
  return '$kChapterImageTokenPrefix$safeName|${safeW}x$safeH|$safeAlt$kChapterImageTokenSuffix';
}

String _fallbackSafeAssetName(String raw) {
  final base = raw.split(RegExp(r'[/\\]')).last.trim();
  final replaced = base
      .replaceAll('..', '_')
      .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')
      .replaceFirst(RegExp(r'^[._-]+'), '');
  if (_safeAssetFileNameRe.hasMatch(replaced)) {
    return replaced;
  }
  return 'img_asset.png';
}

/// 判断单段文本是否为独立合法的图片占位段落
bool isImageTokenParagraph(String paragraph) =>
    parseImageToken(paragraph) != null;

/// 尝试将段落文本解析为 [ChapterImageToken]，格式非法或非纯图片段返回 null
ChapterImageToken? parseImageToken(String paragraph) {
  final clean = paragraph.replaceAll('\u3000', '').trim();
  if (!clean.startsWith(kChapterImageTokenPrefix) ||
      !clean.endsWith(kChapterImageTokenSuffix)) {
    return null;
  }
  final inner = clean.substring(
    kChapterImageTokenPrefix.length,
    clean.length - kChapterImageTokenSuffix.length,
  );
  if (inner.contains(']]') || inner.contains('[[')) {
    return null;
  }
  final parts = inner.split('|');
  if (parts.length < 2 || parts.length > 3) {
    return null;
  }
  final safeName = normalizeSafeImageAssetName(parts[0]);
  if (safeName == null) {
    return null;
  }
  final dimMatch = _dimensionPairRe.firstMatch(parts[1].trim());
  if (dimMatch == null) {
    return null;
  }
  final width = int.tryParse(dimMatch.group(1)!);
  final height = int.tryParse(dimMatch.group(2)!);
  if (width == null ||
      height == null ||
      width <= 0 ||
      height <= 0 ||
      width > 65535 ||
      height > 65535) {
    return null;
  }
  final alt = parts.length == 3 ? sanitizeImageTokenAlt(parts[2]) : '';
  return ChapterImageToken(
    assetName: safeName,
    width: width,
    height: height,
    alt: alt,
  );
}

/// 剥离或描述段落中的图片令牌，供 TTS 朗读、全文检索与文本选词安全调用：
/// - 独立图片令牌段落默认返回空串（使 TTS/选词直接跳过）；
/// - 若设置 `describeImage: true`，图片段落返回可读安全提示（如 `[插图：alt]` 或 `[插图]`）。
String stripOrDescribeToken(
  String paragraph, {
  bool describeImage = false,
  String defaultImageLabel = '[插图]',
}) {
  final token = parseImageToken(paragraph);
  if (token != null) {
    if (!describeImage) return '';
    return token.alt.isNotEmpty ? '[插图：${token.alt}]' : defaultImageLabel;
  }
  if (!paragraph.contains(kChapterImageTokenPrefix)) {
    return paragraph;
  }
  return paragraph
      .replaceAllMapped(_inlineImageTokenRe, (m) {
        final inline = parseImageToken(m.group(0)!);
        if (inline == null || !describeImage) return '';
        return inline.alt.isNotEmpty ? '[插图：${inline.alt}]' : defaultImageLabel;
      })
      .trim();
}
