import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import '../../reader/engine/chapter_media_protocol.dart';
import '../../reader/engine/content_pipeline.dart';
import 'epub_archive_utils.dart';
import 'image_dimension_probe.dart';

/// 全书维度的 EPUB 内嵌插图抽取上下文：统一负责图片命名、尺寸过滤、去重与字节上限管控
class EpubIllustrationContext {
  EpubIllustrationContext({
    this.minSidePx = defaultMinSidePx,
    this.maxSingleImageBytes = defaultMaxSingleImageBytes,
    this.maxTotalImageBytes = defaultMaxTotalImageBytes,
  });

  static const int defaultMinSidePx = 24;
  static const int defaultMaxSingleImageBytes = 10 * 1024 * 1024;
  static const int defaultMaxTotalImageBytes = 60 * 1024 * 1024;

  final int minSidePx;
  final int maxSingleImageBytes;
  final int maxTotalImageBytes;

  int _nextSeq = 1;
  int _consumedImageBytes = 0;

  final Map<String, ({String assetName, int width, int height})> _accepted = {};
  final Set<String> _rejected = {};

  int get totalImageBytes => _consumedImageBytes;

  /// 解析 HTML/SVG 相对图片引用：命中缓存直接复用；新图校验配额与真实尺寸后生成规范资产名
  ({ChapterImageToken token, List<int>? newAssetBytes})? resolveImage({
    required String chapterDir,
    required String rawSrc,
    required String alt,
    required ArchiveFile? Function(String) lookup,
    required EpubByteBudget budget,
  }) {
    final cleanedSrc = rawSrc.trim();
    if (cleanedSrc.isEmpty || _isExternalOrDataUri(cleanedSrc)) {
      return null;
    }
    final zipPath = EpubArchiveUtils.resolveRelative(chapterDir, cleanedSrc);
    if (zipPath.isEmpty || _rejected.contains(zipPath)) {
      return null;
    }

    final cached = _accepted[zipPath];
    if (cached != null) {
      return (
        token: ChapterImageToken(
          assetName: cached.assetName,
          width: cached.width,
          height: cached.height,
          alt: alt,
        ),
        newAssetBytes: null,
      );
    }

    final archiveFile = lookup(zipPath);
    if (archiveFile == null) {
      _rejected.add(zipPath);
      return null;
    }
    if (archiveFile.size > maxSingleImageBytes ||
        _consumedImageBytes + archiveFile.size > maxTotalImageBytes) {
      _rejected.add(zipPath);
      return null;
    }

    final rawBytes = budget.readFileBytes(archiveFile);
    if (rawBytes.isEmpty ||
        rawBytes.length > maxSingleImageBytes ||
        _consumedImageBytes + rawBytes.length > maxTotalImageBytes) {
      _rejected.add(zipPath);
      return null;
    }

    final dims = ImageDimensionProbe.measure(rawBytes);
    if (dims == null ||
        dims.width < minSidePx ||
        dims.height < minSidePx) {
      _rejected.add(zipPath);
      return null;
    }

    final ext = ImageDimensionProbe.detectImageExtension(rawBytes) ??
        _inferExtension(zipPath);
    final assetName = 'img_${(_nextSeq++).toString().padLeft(4, '0')}$ext';
    _consumedImageBytes += rawBytes.length;
    _accepted[zipPath] = (
      assetName: assetName,
      width: dims.width,
      height: dims.height,
    );

    return (
      token: ChapterImageToken(
        assetName: assetName,
        width: dims.width,
        height: dims.height,
        alt: alt,
      ),
      newAssetBytes: rawBytes,
    );
  }

  static bool _isExternalOrDataUri(String src) {
    final lower = src.toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('data:') ||
        lower.startsWith('mailto:') ||
        lower.startsWith('javascript:') ||
        lower.startsWith('#');
  }

  static String _inferExtension(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return '.png';
    if (lower.endsWith('.webp')) return '.webp';
    if (lower.endsWith('.gif')) return '.gif';
    return '.jpg';
  }
}

/// EPUB 章节 DOM 图文混合提取器：按出现顺序交替输出纯文本段落与 `[[yw_img:...]]` 令牌段落
class EpubIllustrationExtractor {
  const EpubIllustrationExtractor._();

  static const int _maxDomDepth = 256;
  static const Set<String> _skipTags = {
    'script',
    'style',
    'noscript',
    'template',
  };
  static const Set<String> _blockTags = {
    'p',
    'div',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'li',
    'blockquote',
    'figure',
    'figcaption',
    'section',
    'article',
    'aside',
    'header',
    'footer',
    'main',
    'nav',
    'pre',
    'tr',
    'dt',
    'dd',
  };

  /// 从单章 XHTML 源码抽取图文混排段落列表与待落盘插图资产
  static ({
    String titleHeading,
    List<String> paragraphs,
    List<({String assetName, List<int> bytes})> assets,
  }) extractChapter({
    required String rawXhtml,
    required String chapterDir,
    required ArchiveFile? Function(String) lookup,
    required EpubByteBudget budget,
    required EpubIllustrationContext context,
    required String Function(String domHeading) resolveTitle,
    ContentPipeline pipeline = const ContentPipeline(),
  }) {
    final doc = html_parser.parse(rawXhtml);
    for (final junk in doc.querySelectorAll('script, style, noscript')) {
      junk.remove();
    }
    final heading = doc.querySelector('h1, h2, h3, title')?.text.trim() ?? '';
    final title = resolveTitle(heading);
    final root = doc.body ?? doc.documentElement;
    if (root == null) {
      return (
        titleHeading: title,
        paragraphs: pipeline.processHtmlToParagraphs(
          rawXhtml,
          chapterTitle: title,
        ),
        assets: const [],
      );
    }

    final paragraphs = <String>[];
    final assets = <({String assetName, List<int> bytes})>[];
    final textBuffer = StringBuffer();
    var hasEmittedText = false;

    void flushTextBuffer() {
      final buffered = textBuffer.toString();
      textBuffer.clear();
      if (buffered.trim().isEmpty) return;
      final cleaned = pipeline.processHtmlToParagraphs(
        buffered,
        chapterTitle: hasEmittedText ? null : title,
      );
      if (cleaned.isNotEmpty) {
        hasEmittedText = true;
        paragraphs.addAll(cleaned);
      }
    }

    void emitResolvedImage(String src, String alt) {
      final resolved = context.resolveImage(
        chapterDir: chapterDir,
        rawSrc: src,
        alt: alt,
        lookup: lookup,
        budget: budget,
      );
      if (resolved == null) return;
      flushTextBuffer();
      paragraphs.add(resolved.token.format());
      if (resolved.newAssetBytes != null) {
        assets.add((
          assetName: resolved.token.assetName,
          bytes: resolved.newAssetBytes!,
        ));
      }
    }

    void visit(dom.Node node, int depth) {
      if (depth > _maxDomDepth) return;
      if (node is dom.Text) {
        textBuffer.write(_escapeHtmlText(node.data));
        return;
      }
      if (node is! dom.Element) return;
      final tag = (node.localName ?? '').toLowerCase();
      if (_skipTags.contains(tag)) return;
      if (tag == 'br' || tag == 'hr') {
        textBuffer.write('\n');
        return;
      }
      if (tag == 'img' || tag == 'image') {
        emitResolvedImage(
          _extractImageSrc(node),
          node.attributes['alt'] ?? '',
        );
        return;
      }
      if (tag == 'svg') {
        for (final imageEl in node.querySelectorAll('image, img')) {
          emitResolvedImage(
            _extractImageSrc(imageEl),
            imageEl.attributes['alt'] ?? node.attributes['aria-label'] ?? '',
          );
        }
        return;
      }

      final isBlock = _blockTags.contains(tag);
      if (isBlock) textBuffer.write('\n');
      for (final child in node.nodes) {
        visit(child, depth + 1);
      }
      if (isBlock) textBuffer.write('\n');
    }

    for (final child in root.nodes) {
      visit(child, 0);
    }
    flushTextBuffer();

    return (
      titleHeading: title,
      paragraphs: paragraphs,
      assets: assets,
    );
  }

  static String _extractImageSrc(dom.Element el) {
    final direct = el.attributes['src'] ??
        el.attributes['xlink:href'] ??
        el.attributes['href'];
    if (direct != null && direct.trim().isNotEmpty) return direct;
    for (final entry in el.attributes.entries) {
      final k = entry.key.toString().toLowerCase();
      if (k == 'href' || k.endsWith(':href') || k == 'src') {
        if (entry.value.trim().isNotEmpty) return entry.value;
      }
    }
    return '';
  }

  static String _escapeHtmlText(String data) {
    if (!data.contains('&') && !data.contains('<') && !data.contains('>')) {
      return data;
    }
    return data
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
  }
}
