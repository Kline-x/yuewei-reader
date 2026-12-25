import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../design_system/components/soft_text_field.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/catalog_search_helper.dart';
import '../domain/chapter_gap_detector.dart';
import 'reader_catalog_gap_banner.dart';
import 'reader_catalog_row_content.dart';
import 'reader_gap_supplement_helper.dart';

typedef CatalogSupplementCallback = Future<({List<Chapter> chapters, int currentChapterIndex})?>
    Function(void Function(String progress) onProgress);

/// 阅读器目录底部抽屉（固定行高零漂移居中定位、中阿数字高亮搜索、缺章一键补全与正倒序）
class ReaderCatalogSheet extends StatefulWidget {
  const ReaderCatalogSheet({
    super.key,
    required this.chapters,
    required this.currentChapterIndex,
    required this.onSelectChapter,
    this.enableGapDetection = false,
    this.onSupplementGaps,
    this.gapController,
    this.subtitleNotifier,
  });

  static const double rowExtent = 52.0;

  final List<Chapter> chapters;
  final int currentChapterIndex;
  final ValueChanged<int> onSelectChapter;
  final bool enableGapDetection;
  final CatalogSupplementCallback? onSupplementGaps;
  final ReaderGapSupplementController? gapController;
  final ValueNotifier<String>? subtitleNotifier;

  static Future<void> show(
    BuildContext context, {
    required List<Chapter> chapters,
    required int currentChapterIndex,
    required ValueChanged<int> onSelectChapter,
    bool enableGapDetection = false,
    CatalogSupplementCallback? onSupplementGaps,
    ReaderGapSupplementController? gapController,
  }) => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DynamicCatalogSheetHost(
      title: '全书目录',
      initialSubtitle: '共 ${chapters.length} 章',
      headerIcon: Icons.format_list_bulleted_rounded,
      maxHeightFactor: 0.84,
      bodyBuilder: (_, subtitle) => ReaderCatalogSheet(
        chapters: chapters, currentChapterIndex: currentChapterIndex,
        onSelectChapter: onSelectChapter, enableGapDetection: enableGapDetection,
        onSupplementGaps: onSupplementGaps, gapController: gapController,
        subtitleNotifier: subtitle,
      ),
    ),
  );

  @override
  State<ReaderCatalogSheet> createState() => _ReaderCatalogSheetState();
}

class _ReaderCatalogSheetState extends State<ReaderCatalogSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  late List<Chapter> _chapters;
  late int _currentChapterIndex;
  late List<CatalogSearchEntry> _index;
  late List<CatalogSearchMatch> _matches;
  ChapterGapReport _gapReport = ChapterGapReport.empty;
  bool _supplementing = false;
  String _supplementProgress = '';
  int _lastSeenAppliedSeq = 0;
  bool _descending = false;
  bool _recenterAfterInsetSettled = false;
  double _lastBottomInset = 0.0;
  String _query = '';
  int _scrollEpoch = 0;

  @override
  void initState() {
    super.initState();
    _lastSeenAppliedSeq = widget.gapController?.appliedSeq ?? 0;
    widget.gapController?.addListener(_onGapControllerChanged);
    _syncChapterData(widget.chapters, widget.currentChapterIndex);
    _scheduleScrollToCurrent(animate: false);
  }

  @override
  void didUpdateWidget(covariant ReaderCatalogSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gapController != widget.gapController) {
      oldWidget.gapController?.removeListener(_onGapControllerChanged);
      _lastSeenAppliedSeq = widget.gapController?.appliedSeq ?? 0;
      widget.gapController?.addListener(_onGapControllerChanged);
    }
    final chaptersChanged = !identical(oldWidget.chapters, widget.chapters);
    if (chaptersChanged || oldWidget.currentChapterIndex != widget.currentChapterIndex) {
      _syncChapterData(widget.chapters, widget.currentChapterIndex);
      if (_query.isEmpty) _scheduleScrollToCurrent(animate: false);
    }
  }

  void _onGapControllerChanged() {
    final ctrl = widget.gapController;
    if (!mounted || ctrl == null) return;
    if (ctrl.appliedSeq != _lastSeenAppliedSeq &&
        ctrl.appliedChapters != null &&
        ctrl.appliedCurrentIndex != null) {
      _lastSeenAppliedSeq = ctrl.appliedSeq;
      setState(() => _syncChapterData(ctrl.appliedChapters!, ctrl.appliedCurrentIndex!));
      if (_query.isEmpty) _scheduleScrollToCurrent(animate: false);
      return;
    }
    setState(() {});
  }

  void _syncChapterData(List<Chapter> nextChapters, int nextCurrentIndex) {
    _chapters = nextChapters;
    _currentChapterIndex = nextCurrentIndex;
    widget.subtitleNotifier?.value = '共 ${_chapters.length} 章';
    _index = CatalogSearchHelper.buildIndex(_chapters);
    _gapReport = widget.enableGapDetection
        ? ChapterGapDetector.detectFromTitles(_chapters.map((c) => c.title).toList(growable: false))
        : ChapterGapReport.empty;
    _rebuildMatches();
  }

  bool get _isSupplementRunning => _supplementing || (widget.gapController?.running ?? false);
  String get _effectiveProgress =>
      _supplementing ? _supplementProgress : (widget.gapController?.progressText ?? '');

  Future<void> _handleSupplementPressed() async {
    final cb = widget.onSupplementGaps;
    if (cb == null || _isSupplementRunning) return;
    setState(() { _supplementing = true; _supplementProgress = '正在探活其他书源…'; });
    try {
      final res = await cb((msg) {
        if (mounted) setState(() => _supplementProgress = msg);
      });
      if (!mounted) return;
      if (res != null) {
        _lastSeenAppliedSeq = widget.gapController?.appliedSeq ?? _lastSeenAppliedSeq;
        setState(() => _syncChapterData(res.chapters, res.currentChapterIndex));
        if (_query.isEmpty) _scheduleScrollToCurrent(animate: false);
      }
    } finally {
      if (mounted) setState(() { _supplementing = false; _supplementProgress = ''; });
    }
  }

  @override
  void dispose() {
    widget.gapController?.removeListener(_onGapControllerChanged);
    _scrollEpoch++;
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _rebuildMatches() {
    _matches = CatalogSearchHelper.filter(_index, query: _query, descending: _descending);
  }

  int _findCurrentMatchIndex(List<CatalogSearchMatch> matches) {
    final byChapterIndex = matches.indexWhere((m) => m.chapter.chapterIndex == _currentChapterIndex);
    if (byChapterIndex >= 0 || _query.isNotEmpty) return byChapterIndex;
    return matches.indexWhere((m) => m.listIndex == _currentChapterIndex);
  }

  void _scheduleScrollToCurrent({required bool animate}) {
    final epoch = ++_scrollEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && epoch == _scrollEpoch) _scrollToCurrent(animate: animate, allowRetry: false);
    });
  }

  void _scheduleScrollToTop() {
    final epoch = ++_scrollEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && epoch == _scrollEpoch) _jumpToTopIfReady();
    });
  }

  void _jumpToTopIfReady() {
    if (_matches.isEmpty || !_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    if (pos.hasPixels && pos.pixels != 0.0) _scrollCtrl.jumpTo(0.0);
  }

  void _scrollToCurrent({required bool animate, bool allowRetry = true}) {
    if (!mounted || _matches.isEmpty) return;
    if (!_scrollCtrl.hasClients) {
      if (allowRetry) _scheduleScrollToCurrent(animate: animate);
      return;
    }
    final pos = _scrollCtrl.position;
    if (!pos.hasViewportDimension || !pos.hasContentDimensions) {
      if (allowRetry) _scheduleScrollToCurrent(animate: animate);
      return;
    }
    final idx = _findCurrentMatchIndex(_matches);
    if (idx < 0) return;

    _scrollEpoch++;
    final viewport = pos.viewportDimension;
    final raw = idx * ReaderCatalogSheet.rowExtent - (viewport - ReaderCatalogSheet.rowExtent) / 2.0;
    final target = raw.clamp(0.0, pos.maxScrollExtent);

    if (!animate || !pos.hasPixels || (pos.pixels - target).abs() > viewport * 3.0) {
      _scrollCtrl.jumpTo(target);
    } else {
      unawaited(_scrollCtrl.animateTo(target, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic).catchError((_) {}));
    }
  }

  void _onSearchChanged(String raw) {
    final wasEmpty = _query.isEmpty;
    final next = raw.trim();
    if (next == _query) return;
    _recenterAfterInsetSettled = false;

    setState(() {
      _query = next;
      _rebuildMatches();
    });
    if (next.isNotEmpty) {
      _jumpToTopIfReady();
      _scheduleScrollToTop();
    } else if (!wasEmpty) {
      _scheduleScrollToCurrent(animate: false);
    }
  }

  void _handleLocateCurrentPressed() {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0.0;
    FocusScope.of(context).unfocus();
    _recenterAfterInsetSettled = keyboardOpen;

    if (_query.isNotEmpty && _findCurrentMatchIndex(_matches) < 0) {
      _searchCtrl.clear();
      setState(() { _query = ''; _rebuildMatches(); });
      _scheduleScrollToCurrent(animate: true);
      return;
    }
    _scrollToCurrent(animate: true);
  }

  void _toggleDescending() {
    _recenterAfterInsetSettled = false;
    setState(() { _descending = !_descending; _rebuildMatches(); });
    if (_query.isEmpty) {
      _scheduleScrollToCurrent(animate: false);
    } else {
      _jumpToTopIfReady();
      _scheduleScrollToTop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    if (_recenterAfterInsetSettled && _lastBottomInset > 0.0 && bottomInset == 0.0) {
      _recenterAfterInsetSettled = false;
      _scheduleScrollToCurrent(animate: false);
    }
    _lastBottomInset = bottomInset;
    final matches = _matches;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SoftSpacing.lg, SoftSpacing.md, SoftSpacing.lg, SoftSpacing.sm),
          child: Row(children: [
            Expanded(
              child: SoftTextField(
                controller: _searchCtrl, hintText: '搜索章节名或章号…',
                onChanged: _onSearchChanged, onSubmitted: (_) => FocusScope.of(context).unfocus(),
              ),
            ),
            const SizedBox(width: SoftSpacing.sm),
            IconButton(
              tooltip: '定位当前章', constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
              onPressed: _handleLocateCurrentPressed, icon: Icon(Icons.my_location_rounded, color: tokens.accent),
            ),
            IconButton(
              tooltip: _descending ? '切回正序' : '切为倒序', constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
              onPressed: _toggleDescending,
              icon: Icon(_descending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, color: tokens.textSecondary),
            ),
          ]),
        ),
        if (widget.enableGapDetection && widget.onSupplementGaps != null && (_gapReport.hasGaps || _isSupplementRunning))
          CatalogGapBanner(
            report: _gapReport, running: _isSupplementRunning, progressText: _effectiveProgress,
            onSupplement: _handleSupplementPressed,
          ),
        if (_query.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, 0.0, SoftSpacing.xl, SoftSpacing.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                matches.isEmpty ? '未匹配到相关章节，点右侧准星可返回当前章' : '找到 ${matches.length} 章',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: SoftTypography.micro.copyWith(color: tokens.textTertiary),
              ),
            ),
          ),
        Expanded(
          child: matches.isEmpty
              ? Center(child: Text('未匹配到相关章节', style: SoftTypography.body.copyWith(color: tokens.textTertiary)))
              : NotificationListener<ScrollStartNotification>(
                  onNotification: (n) { if (n.dragDetails != null) _recenterAfterInsetSettled = false; return false; },
                  child: ListView.builder(
                    controller: _scrollCtrl, itemExtent: ReaderCatalogSheet.rowExtent,
                    itemCount: matches.length,
                    itemBuilder: (ctx, i) {
                      final match = matches[i];
                      return CatalogChapterRow(
                        match: match,
                        isCurrent: match.chapter.chapterIndex == _currentChapterIndex,
                        rowExtent: ReaderCatalogSheet.rowExtent,
                        showDivider: i < matches.length - 1,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          widget.onSelectChapter(match.chapter.chapterIndex);
                        },
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
