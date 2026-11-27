import 'package:flutter/material.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../domain/annotation_styles.dart';
import '../domain/chapter_offset_mapper.dart';
import '../engine/page_models.dart';
import '../engine/reader_page_slot.dart';
import 'reader_text_hit_tester.dart';

/// 阅读器正文当前活跃选区状态快照（含跨行视觉矩形与首尾水滴手柄锚点）
@immutable
class ReaderTextSelection {
  const ReaderTextSelection({
    required this.chapterIndex,
    required this.chapterTitle,
    required this.startOffset,
    required this.endOffset,
    required this.quote,
    required this.rects,
  });

  final int chapterIndex;
  final String chapterTitle;
  final int startOffset;
  final int endOffset;
  final String quote;
  final List<Rect> rects;

  Offset? get startHandleAnchor =>
      rects.isEmpty ? null : Offset(rects.first.left, rects.first.bottom);

  Offset? get endHandleAnchor =>
      rects.isEmpty ? null : Offset(rects.last.right, rects.last.bottom);

  ReaderTextSelection copyWith({
    int? startOffset,
    int? endOffset,
    String? quote,
    List<Rect>? rects,
  }) {
    return ReaderTextSelection(
      chapterIndex: chapterIndex,
      chapterTitle: chapterTitle,
      startOffset: startOffset ?? this.startOffset,
      endOffset: endOffset ?? this.endOffset,
      quote: quote ?? this.quote,
      rects: rects ?? this.rects,
    );
  }
}

/// 阅读器批注选词与持久化状态控制器（统一协调分页与滚动两种选区交互与音量键拦截）
class ReaderAnnotationController extends ChangeNotifier {
  ReaderAnnotationController({required this.db, required this.bookId});

  final AppDatabase db;
  final String bookId;

  ReaderTextSelection? _selection;
  AnnotationColor _activeColor = AnnotationColor.amber;
  AnnotationStyle _activeStyle = AnnotationStyle.highlight;
  bool _isEditorOpen = false;
  bool _disposed = false;

  ReaderTextSelection? get selection => _selection;
  AnnotationColor get activeColor => _activeColor;
  AnnotationStyle get activeStyle => _activeStyle;
  bool get hasSelection => _selection != null;
  bool get isEditorOpen => _isEditorOpen;

  /// 当选区激活或批注编辑弹窗打开时返回 true，通知 ReaderPage 暂停音量键拦截与误触返回
  bool get isOverlayActive => _selection != null || _isEditorOpen;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  /// 将整本书批注平铺列表按章号分组索引（自动剔除软删除记录）
  static Map<int, List<Annotation>> groupByChapter(List<Annotation> items) {
    if (items.isEmpty) return const {};
    final map = <int, List<Annotation>>{};
    for (final item in items) {
      if (item.isDeleted) continue;
      map.putIfAbsent(item.chapterIndex, () => <Annotation>[]).add(item);
    }
    return map;
  }

  void setActiveColor(AnnotationColor color) {
    if (_activeColor == color) return;
    _activeColor = color;
    _emit();
  }

  void setActiveStyle(AnnotationStyle style) {
    if (_activeStyle == style) return;
    _activeStyle = style;
    _emit();
  }

  void setEditorOpen(bool open) {
    if (_isEditorOpen == open) return;
    _isEditorOpen = open;
    _emit();
  }

  /// 分页/双页模式长按屏幕坐标发起选词
  bool startPageSelection({
    required Offset localPos,
    required PageRenderItem? slot,
    required TypographyConfig config,
    required List<String> paragraphs,
  }) {
    if (slot == null) return false;
    final hit = ReaderTextHitTester.hitTestPageOffset(item: slot, config: config, localPos: localPos);
    if (hit == null) return false;
    return startSelection(
      chapterIndex: slot.chapterIndex,
      chapterTitle: slot.chapterTitle,
      paragraphs: paragraphs,
      anchorOffset: hit,
      computeRects: (s, e) => ReaderTextHitTester.computePageSelectionRects(
        item: slot, config: config, startOffset: s, endOffset: e,
      ),
    );
  }

  /// 拖动手柄在分页或滚动模式下微调选区起点/终点
  void dragHandle({
    required bool isStart,
    required Offset localPos,
    required bool isScrollMode,
    required PageRenderItem? slot,
    required TypographyConfig config,
    required List<String> paragraphs,
    required ({int chapterIndex, int charOffset})? Function(Offset) hitTestScroll,
    required List<Rect> Function(int ch, int s, int e) computeScrollRects,
  }) {
    final cur = _selection;
    if (cur == null || paragraphs.isEmpty) return;
    int? nextOffset;
    List<Rect> Function(int s, int e) computeRects;
    if (!isScrollMode && slot != null) {
      nextOffset = ReaderTextHitTester.hitTestPageOffset(
        item: slot, config: config, localPos: localPos, clampToPage: true,
      );
      computeRects = (s, e) => ReaderTextHitTester.computePageSelectionRects(
            item: slot, config: config, startOffset: s, endOffset: e,
          );
    } else {
      final hit = hitTestScroll(localPos);
      if (hit == null) return;
      nextOffset = hit.chapterIndex < cur.chapterIndex
          ? 0
          : (hit.chapterIndex > cur.chapterIndex
              ? ChapterOffsetMapper.joinParagraphs(paragraphs).length
              : hit.charOffset);
      computeRects = (s, e) => computeScrollRects(cur.chapterIndex, s, e);
    }
    if (nextOffset == null) return;
    if (isStart) {
      updateSelectionStart(candidateStart: nextOffset, paragraphs: paragraphs, computeRects: computeRects);
    } else {
      updateSelectionEnd(candidateEnd: nextOffset, paragraphs: paragraphs, computeRects: computeRects);
    }
  }

  /// 在指定章节字符偏移处发起智能长按选词
  bool startSelection({
    required int chapterIndex,
    required String chapterTitle,
    required List<String> paragraphs,
    required int anchorOffset,
    required List<Rect> Function(int start, int end) computeRects,
  }) {
    if (paragraphs.isEmpty) return false;
    final range = ChapterOffsetMapper.smartWordRangeAt(paragraphs, anchorOffset);
    if (range.end <= range.start) return false;
    final quote = ChapterOffsetMapper.extractQuote(paragraphs, range.start, range.end);
    if (quote.isEmpty) return false;

    _selection = ReaderTextSelection(
      chapterIndex: chapterIndex,
      chapterTitle: chapterTitle,
      startOffset: range.start,
      endOffset: range.end,
      quote: quote,
      rects: computeRects(range.start, range.end),
    );
    _emit();
    return true;
  }

  /// 拖动左手柄微调选区起点（确保至少保留 1 个完整字素簇且不越过终点）
  void updateSelectionStart({
    required int candidateStart,
    required List<String> paragraphs,
    required List<Rect> Function(int start, int end) computeRects,
  }) {
    final cur = _selection;
    if (cur == null || paragraphs.isEmpty) return;
    final full = ChapterOffsetMapper.joinParagraphs(paragraphs);
    if (full.isEmpty) return;
    var safeStart = ChapterOffsetMapper.alignUtf16Boundary(full, candidateStart);
    final maxAllowedStart = ChapterOffsetMapper.stepByCluster(full, cur.endOffset, delta: -1);
    if (safeStart > maxAllowedStart) safeStart = maxAllowedStart;
    if (safeStart == cur.startOffset) return;

    final nextQuote = ChapterOffsetMapper.extractQuote(paragraphs, safeStart, cur.endOffset);
    if (nextQuote.isEmpty) return;
    _selection = cur.copyWith(startOffset: safeStart, quote: nextQuote, rects: computeRects(safeStart, cur.endOffset));
    _emit();
  }

  /// 拖动右手柄微调选区终点（确保至少保留 1 个完整字素簇且不低于起点）
  void updateSelectionEnd({
    required int candidateEnd,
    required List<String> paragraphs,
    required List<Rect> Function(int start, int end) computeRects,
  }) {
    final cur = _selection;
    if (cur == null || paragraphs.isEmpty) return;
    final full = ChapterOffsetMapper.joinParagraphs(paragraphs);
    if (full.isEmpty) return;
    var safeEnd = ChapterOffsetMapper.alignUtf16Boundary(full, candidateEnd, moveForward: true);
    final minAllowedEnd = ChapterOffsetMapper.stepByCluster(full, cur.startOffset, delta: 1);
    if (safeEnd < minAllowedEnd) safeEnd = minAllowedEnd;
    if (safeEnd == cur.endOffset) return;

    final nextQuote = ChapterOffsetMapper.extractQuote(paragraphs, cur.startOffset, safeEnd);
    if (nextQuote.isEmpty) return;
    _selection = cur.copyWith(endOffset: safeEnd, quote: nextQuote, rects: computeRects(cur.startOffset, safeEnd));
    _emit();
  }

  void refreshRects(List<Rect> rects) {
    final cur = _selection;
    if (cur == null) return;
    _selection = cur.copyWith(rects: rects);
    _emit();
  }

  void clearSelection() {
    if (_selection == null) return;
    _selection = null;
    _emit();
  }

  /// 保存当前选区为持久化划线批注并退出选区态
  Future<Annotation?> saveCurrentSelection({
    String note = '',
    AnnotationColor? color,
    AnnotationStyle? style,
  }) async {
    final cur = _selection;
    if (cur == null) return null;
    final usedColor = color ?? _activeColor;
    final usedStyle = style ?? _activeStyle;
    _activeColor = usedColor;
    _activeStyle = usedStyle;
    final saved = await db.upsertAnnotation(
      bookId: bookId,
      chapterIndex: cur.chapterIndex,
      chapterTitle: cur.chapterTitle,
      startOffset: cur.startOffset,
      endOffset: cur.endOffset,
      quote: cur.quote,
      note: note.trim(),
      colorKey: usedColor.key,
      styleKey: usedStyle.key,
    );
    _selection = null;
    _emit();
    return saved;
  }
}
