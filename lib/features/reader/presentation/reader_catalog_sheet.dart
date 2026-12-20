import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/components/soft_text_field.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/catalog_search_helper.dart';

/// 阅读器目录底部抽屉（固定行高零漂移居中定位、中阿数字高亮搜索、正倒序与键盘收起复校）
class ReaderCatalogSheet extends StatefulWidget {
  const ReaderCatalogSheet({
    super.key,
    required this.chapters,
    required this.currentChapterIndex,
    required this.onSelectChapter,
  });

  static const double rowExtent = 52.0;

  final List<Chapter> chapters;
  final int currentChapterIndex;
  final ValueChanged<int> onSelectChapter;

  static Future<void> show(
    BuildContext context, {
    required List<Chapter> chapters,
    required int currentChapterIndex,
    required ValueChanged<int> onSelectChapter,
  }) => SoftBottomSheet.show(
    context, title: '全书目录', subtitle: '共 ${chapters.length} 章',
    headerIcon: Icons.format_list_bulleted_rounded, maxHeightFactor: 0.84,
    builder: (_) => ReaderCatalogSheet(
      chapters: chapters, currentChapterIndex: currentChapterIndex, onSelectChapter: onSelectChapter,
    ),
  );

  @override
  State<ReaderCatalogSheet> createState() => _ReaderCatalogSheetState();
}

class _ReaderCatalogSheetState extends State<ReaderCatalogSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  late List<CatalogSearchEntry> _index;
  late List<CatalogSearchMatch> _matches;
  bool _descending = false;
  bool _recenterAfterInsetSettled = false;
  double _lastBottomInset = 0.0;
  String _query = '';
  int _scrollEpoch = 0;

  @override
  void initState() {
    super.initState();
    _index = CatalogSearchHelper.buildIndex(widget.chapters);
    _rebuildMatches();
    _scheduleScrollToCurrent(animate: false);
  }

  @override
  void didUpdateWidget(covariant ReaderCatalogSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final chaptersChanged = !identical(oldWidget.chapters, widget.chapters);
    if (chaptersChanged) {
      _index = CatalogSearchHelper.buildIndex(widget.chapters);
      _rebuildMatches();
    }
    if ((chaptersChanged || oldWidget.currentChapterIndex != widget.currentChapterIndex) && _query.isEmpty) {
      _scheduleScrollToCurrent(animate: false);
    }
  }

  @override
  void dispose() {
    _scrollEpoch++;
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _rebuildMatches() {
    _matches = CatalogSearchHelper.filter(_index, query: _query, descending: _descending);
  }

  int _findCurrentMatchIndex(List<CatalogSearchMatch> matches) {
    final byChapterIndex = matches.indexWhere((m) => m.chapter.chapterIndex == widget.currentChapterIndex);
    if (byChapterIndex >= 0 || _query.isNotEmpty) return byChapterIndex;
    return matches.indexWhere((m) => m.listIndex == widget.currentChapterIndex);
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
                    itemCount: matches.length, itemBuilder: (ctx, i) => _buildRow(ctx, matches[i], tokens, i < matches.length - 1),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildRow(BuildContext context, CatalogSearchMatch match, SoftTokens tokens, bool showDivider) {
    final ch = match.chapter;
    final isCurrent = ch.chapterIndex == widget.currentChapterIndex;
    return SizedBox(
      height: ReaderCatalogSheet.rowExtent,
      child: Material(
        color: isCurrent ? tokens.accentSoft : Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.of(context).pop();
            widget.onSelectChapter(ch.chapterIndex);
          },
          child: Column(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.xl),
                child: Row(children: [
                  _buildOrderBadge(match, isCurrent, tokens),
                  const SizedBox(width: 10.0),
                  Expanded(child: _buildHighlightedTitle(match, isCurrent, tokens)),
                  const SizedBox(width: 8.0),
                  if (isCurrent)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0),
                      decoration: BoxDecoration(color: tokens.accent, borderRadius: BorderRadius.circular(SoftRadius.pill)),
                      child: Text('在读', style: SoftTypography.micro.copyWith(color: tokens.onAccent, fontSize: 10.0, fontWeight: FontWeight.w700)),
                    )
                  else if (ch.isCached)
                    Icon(Icons.offline_pin_rounded, size: 16.0, color: tokens.textTertiary),
                ]),
              ),
            ),
            if (showDivider) Divider(height: 1.0, thickness: 1.0, indent: 20.0, endIndent: 20.0, color: tokens.borderSubtle),
          ]),
        ),
      ),
    );
  }

  Widget _buildOrderBadge(CatalogSearchMatch match, bool isCurrent, SoftTokens tokens) {
    final highlightOrder = match.matchedByOrder;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 28.0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
        decoration: highlightOrder
            ? BoxDecoration(
                color: tokens.accentSoft, borderRadius: BorderRadius.circular(6.0),
                border: Border.all(color: tokens.accent.withValues(alpha: 0.45), width: 0.8),
              )
            : null,
        child: Text(
          '${match.displayOrder}', textAlign: TextAlign.center, maxLines: 1, softWrap: false,
          style: SoftTypography.micro.copyWith(
            color: highlightOrder || isCurrent ? tokens.accent : tokens.textTertiary,
            fontWeight: highlightOrder || isCurrent ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  Widget _buildHighlightedTitle(CatalogSearchMatch match, bool isCurrent, SoftTokens tokens) {
    final title = match.chapter.title;
    final baseStyle = SoftTypography.body.copyWith(
      color: isCurrent ? tokens.accent : tokens.textPrimary,
      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w400,
    );
    final span = match.titleHighlight;
    if (span == null || span.start < 0 || span.end <= span.start || span.end > title.length) {
      return Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: baseStyle);
    }
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (span.start > 0) TextSpan(text: title.substring(0, span.start)),
          TextSpan(
            text: title.substring(span.start, span.end),
            style: baseStyle.copyWith(color: tokens.accent, backgroundColor: tokens.accentSoft, fontWeight: FontWeight.w700),
          ),
          if (span.end < title.length) TextSpan(text: title.substring(span.end)),
        ],
      ),
      maxLines: 1, overflow: TextOverflow.ellipsis,
    );
  }
}
