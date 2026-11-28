/// 纯 Dart 常见光栅图片字节头解析器（无第三方图像库依赖，安全防越界防死循环）
class ImageDimensionProbe {
  const ImageDimensionProbe._();

  static const int _maxDimension = 65535;
  static const int _maxScanIterations = 512;

  /// 解析 PNG / JPEG / GIF / WEBP 字节头并返回真实像素尺寸，损坏或不支持的格式返回 null
  static ({int width, int height})? measure(List<int> bytes) {
    if (bytes.length < 10) return null;
    if (_looksLikePng(bytes)) return _measurePng(bytes);
    if (_looksLikeGif(bytes)) return _measureGif(bytes);
    if (_looksLikeWebp(bytes)) return _measureWebp(bytes);
    if (_looksLikeJpeg(bytes)) return _measureJpeg(bytes);
    return null;
  }

  /// 根据图片魔数识别规范文件扩展名，无法识别时返回 null
  static String? detectImageExtension(List<int> bytes) {
    if (_looksLikePng(bytes)) return '.png';
    if (_looksLikeJpeg(bytes)) return '.jpg';
    if (_looksLikeGif(bytes)) return '.gif';
    if (_looksLikeWebp(bytes)) return '.webp';
    return null;
  }

  static bool _looksLikePng(List<int> b) =>
      b.length >= 24 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47 &&
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A;

  static bool _looksLikeGif(List<int> b) =>
      b.length >= 10 &&
      b[0] == 0x47 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x38 &&
      (b[4] == 0x37 || b[4] == 0x39) &&
      b[5] == 0x61;

  static bool _looksLikeWebp(List<int> b) =>
      b.length >= 20 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50;

  static bool _looksLikeJpeg(List<int> b) =>
      b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8;

  static ({int width, int height})? _valid(int width, int height) {
    if (width <= 0 ||
        height <= 0 ||
        width > _maxDimension ||
        height > _maxDimension) {
      return null;
    }
    return (width: width, height: height);
  }

  static ({int width, int height})? _measurePng(List<int> b) {
    // 校验 IHDR 关键头标识
    if (b[12] != 0x49 || b[13] != 0x48 || b[14] != 0x44 || b[15] != 0x52) {
      return null;
    }
    final width = _readUint32Be(b, 16);
    final height = _readUint32Be(b, 20);
    return _valid(width, height);
  }

  static ({int width, int height})? _measureGif(List<int> b) {
    final width = _readUint16Le(b, 6);
    final height = _readUint16Le(b, 8);
    return _valid(width, height);
  }

  static ({int width, int height})? _measureWebp(List<int> b) {
    var offset = 12;
    var chunks = 0;
    while (offset + 8 <= b.length && chunks < 32) {
      chunks++;
      final c0 = b[offset];
      final c1 = b[offset + 1];
      final c2 = b[offset + 2];
      final c3 = b[offset + 3];
      final chunkSize = _readUint32Le(b, offset + 4);
      final dataStart = offset + 8;

      // VP8 （有损帧：偏移 3..5 处含 0x9D 0x01 0x2A 起始码）
      if (c0 == 0x56 && c1 == 0x50 && c2 == 0x38 && c3 == 0x20) {
        if (dataStart + 10 > b.length) return null;
        if (b[dataStart + 3] != 0x9D ||
            b[dataStart + 4] != 0x01 ||
            b[dataStart + 5] != 0x2A) {
          return null;
        }
        final w = _readUint16Le(b, dataStart + 6) & 0x3FFF;
        final h = _readUint16Le(b, dataStart + 8) & 0x3FFF;
        return _valid(w, h);
      }

      // VP8L（无损帧：首字节为 0x2F 特征位，后续 28 位分别编码宽高减 1）
      if (c0 == 0x56 && c1 == 0x50 && c2 == 0x38 && c3 == 0x4C) {
        if (dataStart + 5 > b.length || b[dataStart] != 0x2F) return null;
        final bits = _readUint32Le(b, dataStart + 1);
        final w = (bits & 0x3FFF) + 1;
        final h = ((bits >> 14) & 0x3FFF) + 1;
        return _valid(w, h);
      }

      // VP8X（扩展帧：偏移 4..6 与 7..9 分别为 24 位小端宽高减 1）
      if (c0 == 0x56 && c1 == 0x50 && c2 == 0x38 && c3 == 0x58) {
        if (dataStart + 10 > b.length) return null;
        final w = _readUint24Le(b, dataStart + 4) + 1;
        final h = _readUint24Le(b, dataStart + 7) + 1;
        return _valid(w, h);
      }

      final padded = chunkSize + (chunkSize & 1);
      final next = dataStart + padded;
      if (next <= offset) break;
      offset = next;
    }
    return null;
  }

  static ({int width, int height})? _measureJpeg(List<int> b) {
    var offset = 2;
    var steps = 0;
    while (offset < b.length && steps < _maxScanIterations) {
      steps++;
      while (offset < b.length && b[offset] != 0xFF) {
        offset++;
      }
      while (offset < b.length && b[offset] == 0xFF) {
        offset++;
      }
      if (offset >= b.length) return null;
      final marker = b[offset++];

      // EOI / SOS 之后不再包含帧头；0x00 表示转义填充
      if (marker == 0x00 || marker == 0xD9 || marker == 0xDA) {
        return null;
      }
      // 无长度字段的独立标记（TEM / RST0~7 / SOI）
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
        continue;
      }

      if (offset + 2 > b.length) return null;
      final segLen = _readUint16Be(b, offset);
      if (segLen < 2 || offset + segLen > b.length) return null;

      if (_isJpegSofMarker(marker)) {
        if (segLen < 7 || offset + 7 > b.length) return null;
        final height = _readUint16Be(b, offset + 3);
        final width = _readUint16Be(b, offset + 5);
        return _valid(width, height);
      }
      offset += segLen;
    }
    return null;
  }

  static bool _isJpegSofMarker(int marker) {
    // 覆盖 SOF0~SOF2（基线、扩展顺序、渐进）及其他标准 SOF 帧头，排除 DHT(C4)/JPG(C8)/DAC(CC)
    return marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
  }

  static int _readUint16Be(List<int> b, int o) => (b[o] << 8) | b[o + 1];
  static int _readUint16Le(List<int> b, int o) => b[o] | (b[o + 1] << 8);
  static int _readUint24Le(List<int> b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16);
  static int _readUint32Be(List<int> b, int o) =>
      ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) &
      0xFFFFFFFF;
  static int _readUint32Le(List<int> b, int o) =>
      (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) &
      0xFFFFFFFF;
}
