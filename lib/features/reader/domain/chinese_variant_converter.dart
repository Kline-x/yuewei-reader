import 'dart:typed_data';
import 'chinese_variant_table.dart';

/// 阅读器简繁转换偏好持久化键（以 reader_ 开头，天然纳入跨设备同步）
const String kPrefChineseVariantMode = 'reader_chinese_variant_mode';

/// 阅读器正文简繁实时转换模式
enum ChineseVariantMode {
  none('原文'),
  simplified('简'),
  traditional('繁');

  const ChineseVariantMode(this.label);

  final String label;

  /// 安全解析持久化键名或展示标签（未知值平滑回落至原文）
  static ChineseVariantMode fromName(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return ChineseVariantMode.none;
    final lower = trimmed.toLowerCase();
    for (final mode in ChineseVariantMode.values) {
      if (mode.name == lower || mode.label == trimmed) {
        return mode;
      }
    }
    return ChineseVariantMode.none;
  }
}

/// 零偏移 1:1 简繁单字转换器（懒加载 BMP 映射表，严格保持 UTF-16 长度与批注偏移恒定）
class ChineseVariantConverter {
  const ChineseVariantConverter._();

  static final RegExp _imgTokenRe = RegExp(
    r'\[\[yw_img:([^\|\]]+)\|([^\|\]]*?)(?:\|([^\]]*))?\]\]',
  );

  static const int _cjkMin = 0x3400;
  static const int _cjkMax = 0x9FFF;
  static const int _lutSize = _cjkMax - _cjkMin + 1;

  static Map<int, int>? _s2tMap;
  static Map<int, int>? _t2sMap;
  static Uint16List? _s2tLut;
  static Uint16List? _t2sLut;

  /// 简体转繁体已收录单字映射条数
  static int get s2tMappingCount => _ensureS2tMap().length;

  /// 繁体转简体已收录单字映射条数
  static int get t2sMappingCount => _ensureT2sMap().length;

  static Map<int, int> _ensureS2tMap() {
    return _s2tMap ??= _buildCodeUnitMap(
      srcList: const [kBijectiveSimplifiedChars, kExtraS2tSimplifiedChars],
      dstList: const [kBijectiveTraditionalChars, kExtraS2tTraditionalChars],
    );
  }

  static Map<int, int> _ensureT2sMap() {
    return _t2sMap ??= _buildCodeUnitMap(
      srcList: const [kBijectiveTraditionalChars, kExtraT2sTraditionalChars],
      dstList: const [kBijectiveSimplifiedChars, kExtraT2sSimplifiedChars],
    );
  }

  static Uint16List _ensureS2tLut() => _s2tLut ??= _buildLut(_ensureS2tMap());

  static Uint16List _ensureT2sLut() => _t2sLut ??= _buildLut(_ensureT2sMap());

  static Uint16List _buildLut(Map<int, int> map) {
    final lut = Uint16List(_lutSize);
    map.forEach((src, dst) {
      if (src >= _cjkMin && src <= _cjkMax) {
        lut[src - _cjkMin] = dst;
      }
    });
    return lut;
  }

  static Map<int, int> _buildCodeUnitMap({
    required List<String> srcList,
    required List<String> dstList,
  }) {
    final map = <int, int>{};
    for (var part = 0; part < srcList.length; part++) {
      final src = srcList[part];
      final dst = dstList[part];
      assert(src.length == dst.length, '简繁对照串长度必须严格 1:1 对齐');
      final len = src.length < dst.length ? src.length : dst.length;
      for (var i = 0; i < len; i++) {
        map[src.codeUnitAt(i)] = dst.codeUnitAt(i);
      }
    }
    return map;
  }

  /// 按指定模式转换文本，绝对保留 `[[yw_img:file|WxH|alt]]` 前缀、文件名与尺寸不变
  static String convert(
    String text,
    ChineseVariantMode mode, {
    bool convertImageAlt = true,
  }) {
    if (mode == ChineseVariantMode.none || text.isEmpty) return text;
    final lut = mode == ChineseVariantMode.traditional
        ? _ensureS2tLut()
        : _ensureT2sLut();

    if (!text.contains('[[yw_img:')) {
      return _convertPlainText(text, lut);
    }

    final buf = StringBuffer();
    var cursor = 0;
    for (final match in _imgTokenRe.allMatches(text)) {
      if (match.start > cursor) {
        buf.write(_convertPlainText(text.substring(cursor, match.start), lut));
      }
      final fileName = match.group(1)!;
      final sizeSpec = match.group(2)!;
      final alt = match.group(3);
      buf
        ..write('[[yw_img:')
        ..write(fileName)
        ..write('|')
        ..write(sizeSpec);
      if (alt != null) {
        buf.write('|');
        buf.write(convertImageAlt ? _convertPlainText(alt, lut) : alt);
      }
      buf.write(']]');
      cursor = match.end;
    }

    if (cursor < text.length) {
      final tail = text.substring(cursor);
      final brokenIdx = tail.indexOf('[[yw_img:');
      if (brokenIdx >= 0) {
        // 保护未闭合的残缺图片协议前缀，避免误改文件名片段
        if (brokenIdx > 0) {
          buf.write(_convertPlainText(tail.substring(0, brokenIdx), lut));
        }
        buf.write(tail.substring(brokenIdx));
      } else {
        buf.write(_convertPlainText(tail, lut));
      }
    }
    return buf.toString();
  }

  /// 批量转换章节段落列表，保持段落数目与每段 UTF-16 `.length` 零偏移
  static List<String> convertParagraphs(
    List<String> paragraphs,
    ChineseVariantMode mode, {
    bool convertImageAlt = true,
  }) {
    if (mode == ChineseVariantMode.none || paragraphs.isEmpty) {
      return paragraphs;
    }
    return [
      for (final p in paragraphs)
        convert(p, mode, convertImageAlt: convertImageAlt),
    ];
  }

  static String _convertPlainText(String text, Uint16List lut) {
    final len = text.length;
    if (len == 0) return text;
    Uint16List? buffer;
    for (var i = 0; i < len; i++) {
      final cu = text.codeUnitAt(i);
      if (cu >= _cjkMin && cu <= _cjkMax) {
        final mapped = lut[cu - _cjkMin];
        if (mapped != 0 && mapped != cu) {
          if (buffer == null) {
            buffer = Uint16List(len);
            for (var j = 0; j < i; j++) {
              buffer[j] = text.codeUnitAt(j);
            }
          }
          buffer[i] = mapped;
          continue;
        }
      }
      if (buffer != null) {
        buffer[i] = cu;
      }
    }
    return buffer == null ? text : String.fromCharCodes(buffer);
  }
}
