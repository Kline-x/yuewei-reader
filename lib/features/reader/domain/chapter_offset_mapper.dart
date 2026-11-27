import 'package:characters/characters.dart';

/// 章节段落与整章绝对字符偏移 `[startOffset, endOffset)` 互转与安全截取工具
/// 与 `TypographyEngine` 及 `ReaderScrollLayout` 保持一致：每段之间以 1 个 `\n` 字符分隔。
class ChapterOffsetMapper {
  const ChapterOffsetMapper._();

  /// 计算整章拼接后的标准全文（各段以单个 `\n` 连接）
  static String joinParagraphs(List<String> paragraphs) {
    if (paragraphs.isEmpty) return '';
    return paragraphs.join('\n');
  }

  /// 计算每一段在整章绝对坐标体系下的起始偏移列表
  static List<int> paragraphStartOffsets(List<String> paragraphs) {
    if (paragraphs.isEmpty) return const [];
    final starts = List<int>.filled(paragraphs.length, 0);
    var acc = 0;
    for (var i = 0; i < paragraphs.length; i++) {
      starts[i] = acc;
      acc += paragraphs[i].length + 1;
    }
    return starts;
  }

  /// 根据整章字符偏移量二分查找所属段落索引
  static int paragraphIndexAtOffset(List<String> paragraphs, int charOffset) {
    if (paragraphs.isEmpty || charOffset <= 0) return 0;
    final starts = paragraphStartOffsets(paragraphs);
    var lo = 0;
    var hi = paragraphs.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >>> 1;
      final start = starts[mid];
      final end = start + paragraphs[mid].length + 1;
      if (charOffset < start) {
        hi = mid - 1;
      } else if (charOffset >= end) {
        lo = mid + 1;
      } else {
        return mid;
      }
    }
    return paragraphs.length - 1;
  }

  /// 对齐 UTF-16 代理对边界，防止偏移落在 Emoji 或生僻扩展字的半个编码单元上
  static int alignUtf16Boundary(
    String text,
    int offset, {
    bool moveForward = false,
  }) {
    if (text.isEmpty) return 0;
    var safe = offset.clamp(0, text.length);
    if (safe > 0 && safe < text.length) {
      final unit = text.codeUnitAt(safe);
      if (unit >= 0xDC00 && unit <= 0xDFFF) {
        safe = moveForward ? safe + 1 : safe - 1;
      }
    }
    return safe.clamp(0, text.length);
  }

  /// 以完整字素簇为单位移动光标偏移（用于拖拽选区手柄时保持至少选中 1 个完整字）
  static int stepByCluster(
    String text,
    int offset, {
    required int delta,
  }) {
    if (text.isEmpty) return 0;
    final safe = alignUtf16Boundary(text, offset);
    if (delta == 0) return safe;
    if (delta > 0) {
      final tail = text.substring(safe);
      if (tail.isEmpty) return text.length;
      final taken = tail.characters.take(delta).toString();
      return (safe + taken.length).clamp(0, text.length);
    }
    final head = text.substring(0, safe);
    if (head.isEmpty) return 0;
    final chars = head.characters;
    final skip = chars.length + delta;
    if (skip <= 0) return 0;
    return chars.take(skip).toString().length.clamp(0, text.length);
  }

  /// 从段落集合按整章 `[startOffset, endOffset)` 安全截取引用原文
  static String extractQuote(
    List<String> paragraphs,
    int startOffset,
    int endOffset,
  ) {
    final full = joinParagraphs(paragraphs);
    if (full.isEmpty) return '';
    final lo = alignUtf16Boundary(full, startOffset < endOffset ? startOffset : endOffset);
    final hi = alignUtf16Boundary(
      full,
      startOffset < endOffset ? endOffset : startOffset,
      moveForward: true,
    );
    if (hi <= lo) return '';
    final raw = full.substring(lo, hi);
    return raw
        .replaceAll(RegExp(r'\n\u3000+'), '\n')
        .replaceAll(RegExp(r'^\u3000+'), '')
        .trim();
  }

  static final RegExp _asciiWordRe = RegExp(r'^[A-Za-z0-9_]+$');
  static final RegExp _punctOrBreakRe =
      RegExp(r'^[\s\u3000\n，。、；：？！…—·“”‘’（）【】《》「」『』,.!?;:()\[\]{}]+$');

  /// 长按指定字符位置时计算智能初始选词区间 `[start, end)`
  static ({int start, int end}) smartWordRangeAt(
    List<String> paragraphs,
    int anchorOffset,
  ) {
    final full = joinParagraphs(paragraphs);
    if (full.isEmpty) return (start: 0, end: 0);

    var safe = alignUtf16Boundary(full, anchorOffset);
    if (safe >= full.length) {
      safe = stepByCluster(full, full.length, delta: -1);
    }
    // 若点击处恰为换行符或全角空格，优先向左寻找紧邻的有效字符
    while (safe > 0 && (full[safe] == '\n' || full[safe] == '\u3000')) {
      safe = stepByCluster(full, safe, delta: -1);
    }
    if (full[safe] == '\n') {
      final next = stepByCluster(full, safe, delta: 1);
      if (next > safe) return (start: safe, end: next);
      return (start: 0, end: 0);
    }

    // 读取当前字素簇
    final curEnd = stepByCluster(full, safe, delta: 1);
    final curChar = full.substring(safe, curEnd);

    // 1. 连续英文单词或数字串：自动扩张为完整词
    if (_asciiWordRe.hasMatch(curChar)) {
      var s = safe;
      while (s > 0) {
        final prevS = stepByCluster(full, s, delta: -1);
        final prevG = full.substring(prevS, s);
        if (_asciiWordRe.hasMatch(prevG)) {
          s = prevS;
        } else {
          break;
        }
      }
      var e = curEnd;
      while (e < full.length) {
        final nextE = stepByCluster(full, e, delta: 1);
        final nextG = full.substring(e, nextE);
        if (_asciiWordRe.hasMatch(nextG)) {
          e = nextE;
        } else {
          break;
        }
      }
      return (start: s, end: e);
    }

    // 2. 若点在标点上，尽量囊括前 1 个非换行非空白字（或仅选当前字）
    if (_punctOrBreakRe.hasMatch(curChar)) {
      final prevS = stepByCluster(full, safe, delta: -1);
      if (prevS < safe && full[prevS] != '\n' && full[prevS] != '\u3000') {
        return (start: prevS, end: curEnd);
      }
      return (start: safe, end: curEnd);
    }

    // 3. 普通汉字/内容字符：向前取 0 字、向后取最多 1 个非标点非换行字符形成 2 字短词
    var end = curEnd;
    final nextE = stepByCluster(full, end, delta: 1);
    if (nextE > end) {
      final nextG = full.substring(end, nextE);
      if (nextG != '\n' && !_punctOrBreakRe.hasMatch(nextG)) {
        end = nextE;
      }
    }
    return (start: safe, end: end);
  }
}
