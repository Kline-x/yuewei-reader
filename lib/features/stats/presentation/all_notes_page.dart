import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/platform/host_bridge.dart';
import '../../../design_system/components/ambient_background.dart';
import '../../../design_system/components/empty_error_view.dart';
import '../../../design_system/components/soft_card.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../reader/domain/annotation_markdown_exporter.dart';
import '../../reader/domain/annotation_styles.dart';
import '../../reader/presentation/quote_card_preview_sheet.dart';
import '../../reader/presentation/reader_annotation_sheet.dart';

/// 跨书笔记中心页面（/notes）：聚合全书架划线批注，支持搜索、按色筛选、书摘图、软删撤销与多书 Markdown 导出
class AllNotesPage extends StatefulWidget {
  const AllNotesPage({
    super.key,
    required this.db,
    this.onOpenNoteInReader,
    this.hasTtsCapsule = false,
    this.exportTextOverride,
    this.captureCardOverride,
    this.exportCardOverride,
    this.shareCardOverride,
  });

  final AppDatabase db;
  final ValueChanged<AnnotationWithBook>? onOpenNoteInReader;
  final bool hasTtsCapsule;
  final Future<String?> Function({required String fileName, required String content})? exportTextOverride;
  final QuoteCardCaptureFn? captureCardOverride;
  final QuoteCardExportFn? exportCardOverride;
  final QuoteCardShareFn? shareCardOverride;

  @override
  State<AllNotesPage> createState() => _AllNotesPageState();
}

class _AllNotesPageState extends State<AllNotesPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  late Stream<List<AnnotationWithBook>> _notesStream;
  String _query = '';
  AnnotationColor? _selectedColor;

  @override
  void initState() {
    super.initState();
    _notesStream = widget.db.watchAllAnnotationsWithBook();
  }

  @override
  void didUpdateWidget(covariant AllNotesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.db != widget.db) _notesStream = widget.db.watchAllAnnotationsWithBook();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<AnnotationWithBook> _applyFilters(List<AnnotationWithBook> all) {
    final q = _query.trim().toLowerCase();
    return all.where((item) {
      final ann = item.annotation;
      if (_selectedColor != null && AnnotationColor.fromKey(ann.colorKey) != _selectedColor) return false;
      if (q.isEmpty) return true;
      return ann.quote.toLowerCase().contains(q) ||
          ann.note.toLowerCase().contains(q) ||
          item.bookTitle.toLowerCase().contains(q) ||
          ann.chapterTitle.toLowerCase().contains(q);
    }).toList(growable: false);
  }

  Future<void> _exportMarkdown(List<AnnotationWithBook> filtered) async {
    if (filtered.isEmpty) {
      AppFeedback.showToast(context, '暂无可导出的划线笔记');
      return;
    }
    final content = AnnotationMarkdownExporter.exportMultiBook(filtered);
    final fileName = AnnotationMarkdownExporter.buildMultiBookFileName();
    final saved = await (widget.exportTextOverride ?? HostBridge.instance.exportTextFile)(
      fileName: fileName, content: content,
    );
    if (!mounted) return;
    if (saved != null && saved.trim().isNotEmpty) AppFeedback.showToast(context, '笔记已导出为 Markdown');
  }

  Future<void> _copyFullNote(AnnotationWithBook item) async {
    final ann = item.annotation;
    final title = item.bookTitle.trim().isEmpty ? '离架藏书' : item.bookTitle.trim();
    final buf = StringBuffer(ann.quote.trim());
    if (ann.note.trim().isNotEmpty) buf.write('\n批注：${ann.note.trim()}');
    buf.write('\n——《$title》');
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (mounted) AppFeedback.showToast(context, '已复制笔记内容');
  }

  Future<void> _softDeleteWithUndo(AnnotationWithBook item) async {
    final ann = item.annotation;
    await widget.db.softDeleteAnnotation(ann.id);
    if (!mounted) return;
    AppFeedback.showUndoSnackBar(
      context,
      message: '已删除划线笔记',
      extraBottomClearance: widget.hasTtsCapsule ? SoftSpacing.ttsCapsuleExtraClearance : 0.0,
      onUndo: () => unawaited(widget.db.upsertAnnotation(
        id: ann.id, bookId: ann.bookId, chapterIndex: ann.chapterIndex, chapterTitle: ann.chapterTitle,
        startOffset: ann.startOffset, endOffset: ann.endOffset, quote: ann.quote, note: ann.note,
        colorKey: ann.colorKey, styleKey: ann.styleKey, createdAt: ann.createdAt, isDeleted: false,
      )),
      onCommitted: () {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return StreamBuilder<List<AnnotationWithBook>>(
      stream: _notesStream,
      builder: (context, snap) {
        final waiting = snap.connectionState == ConnectionState.waiting && !snap.hasData;
        final all = snap.data ?? const <AnnotationWithBook>[];
        final filtered = _applyFilters(all);
        return Scaffold(
          backgroundColor: tokens.canvas,
          body: AmbientBackground(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                _buildTopBar(tokens, filtered),
                _buildFilterPanel(tokens),
                Expanded(child: waiting ? Center(child: CircularProgressIndicator(color: tokens.accent)) : _buildListBody(tokens, all, filtered)),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(SoftTokens tokens, List<AnnotationWithBook> filtered) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8.0, 8.0, 12.0, 4.0),
      child: Row(children: [
        IconButton(
          constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0), tooltip: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: Icon(Icons.arrow_back_ios_new_rounded, size: 19.0, color: tokens.textPrimary),
        ),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('READING NOTES', style: SoftTypography.eyebrow.copyWith(color: tokens.accent)),
          Text('跨书笔记中心', maxLines: 1, overflow: TextOverflow.ellipsis, style: SoftTypography.sectionTitle.copyWith(color: tokens.textPrimary, fontSize: 18.0)),
        ])),
        TextButton.icon(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 6.0)),
          onPressed: () => _exportMarkdown(filtered),
          icon: Icon(Icons.ios_share_rounded, size: 17.0, color: tokens.accent),
          label: Text('导出', style: SoftTypography.caption.copyWith(color: tokens.accent)),
        ),
      ]),
    );
  }

  Widget _buildFilterPanel(SoftTokens tokens) {
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(SoftRadius.control), borderSide: BorderSide(color: tokens.borderSubtle));
    return Padding(
      padding: const EdgeInsets.fromLTRB(SoftSpacing.lg, SoftSpacing.xs, SoftSpacing.lg, SoftSpacing.sm),
      child: Column(children: [
        TextField(
          controller: _searchCtrl, onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            hintText: '搜索摘录、批注、书名或章节…', isDense: true, filled: true, fillColor: tokens.card,
            prefixIcon: Icon(Icons.search_rounded, size: 19.0, color: tokens.textSecondary),
            suffixIcon: _query.isNotEmpty ? IconButton(tooltip: '清空搜索', onPressed: () { _searchCtrl.clear(); setState(() => _query = ''); }, icon: Icon(Icons.close_rounded, size: 18.0, color: tokens.textSecondary)) : null,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0), border: border, enabledBorder: border,
          ),
        ),
        const SizedBox(height: SoftSpacing.sm),
        SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              _buildColorChip(null, '全部', null, tokens),
              for (final c in AnnotationColor.values) ...[const SizedBox(width: 8.0), _buildColorChip(c, c.label, c.solidColor(isDark: tokens.isDark), tokens)],
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _buildColorChip(AnnotationColor? color, String label, Color? dotColor, SoftTokens tokens) {
    final selected = _selectedColor == color;
    return InkWell(
      borderRadius: BorderRadius.circular(SoftRadius.pill),
      onTap: () => setState(() => _selectedColor = color),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.card,
          borderRadius: BorderRadius.circular(SoftRadius.pill),
          border: Border.all(color: selected ? tokens.accent : tokens.borderSubtle, width: selected ? 1.1 : 0.8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dotColor != null) ...[
            Container(width: 8.0, height: 8.0, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
            const SizedBox(width: 6.0),
          ],
          Text(label, style: SoftTypography.caption.copyWith(
            color: selected ? tokens.accent : tokens.textSecondary,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          )),
        ]),
      ),
    );
  }

  Widget _buildListBody(SoftTokens tokens, List<AnnotationWithBook> all, List<AnnotationWithBook> filtered) {
    final bottomPad = SoftSpacing.bottomClearance(hasTtsCapsule: widget.hasTtsCapsule);
    if (all.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomPad),
        child: const EmptyErrorView(
          icon: Icons.format_quote_rounded, title: '暂无跨书划线笔记',
          description: '在阅读器中长按正文选词划线或写下感悟，所有藏书笔记都会汇总于此。',
        ),
      );
    }
    if (filtered.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomPad),
        child: EmptyErrorView(
          icon: Icons.search_off_rounded, title: '没有匹配的笔记',
          description: '试试更换关键词或切换其他划线颜色筛选。', actionLabel: '清空筛选',
          onAction: () { _searchCtrl.clear(); setState(() { _query = ''; _selectedColor = null; }); },
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(SoftSpacing.lg, SoftSpacing.xs, SoftSpacing.lg, bottomPad),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: SoftSpacing.md),
      itemBuilder: (ctx, idx) => _buildNoteCard(ctx, filtered[idx], tokens),
    );
  }

  Widget _buildNoteCard(BuildContext context, AnnotationWithBook item, SoftTokens tokens) {
    final ann = item.annotation;
    final color = AnnotationColor.fromKey(ann.colorKey).solidColor(isDark: tokens.isDark);
    final chName = ann.chapterTitle.trim().isEmpty ? '第 ${ann.chapterIndex + 1} 章' : ann.chapterTitle;
    final bookMeta = item.bookAuthor.trim().isEmpty ? '《${item.bookTitle}》' : '《${item.bookTitle}》· ${item.bookAuthor.trim()}';

    return SoftCard(
      padding: const EdgeInsets.fromLTRB(SoftSpacing.md, SoftSpacing.md, SoftSpacing.sm, SoftSpacing.xs),
      radius: SoftRadius.subCard,
      onTap: widget.onOpenNoteInReader == null ? null : () => widget.onOpenNoteInReader!(item),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(bookMeta, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: SoftTypography.cardTitle.copyWith(fontSize: 13.5, color: tokens.textPrimary))),
          if (!item.isInShelf) ...[
            const SizedBox(width: 6.0),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
              decoration: BoxDecoration(
                color: tokens.surface, borderRadius: BorderRadius.circular(6.0),
                border: Border.all(color: tokens.borderSubtle, width: 0.7),
              ),
              child: Text('离架', style: SoftTypography.micro.copyWith(color: tokens.textTertiary, fontSize: 10.0)),
            ),
          ],
          const SizedBox(width: 6.0),
          Text(formatAnnotationStyleBadge(ann.colorKey, ann.styleKey), style: SoftTypography.micro.copyWith(color: color)),
        ]),
        const SizedBox(height: 3.0),
        Text(chName, maxLines: 1, overflow: TextOverflow.ellipsis, style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
        const SizedBox(height: SoftSpacing.sm),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(width: 3.5, margin: const EdgeInsets.only(right: 10.0),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99.0))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ann.quote, style: SoftTypography.body.copyWith(color: tokens.textPrimary, height: 1.5)),
                if (ann.note.trim().isNotEmpty) ...[
                  const SizedBox(height: 6.0),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 7.0),
                    decoration: BoxDecoration(
                      color: tokens.surface, borderRadius: BorderRadius.circular(10.0),
                      border: Border.all(color: tokens.borderSubtle, width: 0.7),
                    ),
                    child: Text(ann.note.trim(), style: SoftTypography.caption.copyWith(color: tokens.textSecondary, height: 1.45)),
                  ),
                ],
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 4.0),
        Row(children: [
          Text(ReaderAnnotationListTab.formatTimestamp(ann.updatedAt), style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
          const Spacer(),
          IconButton(
            tooltip: '生成书摘图', constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
            onPressed: () => QuoteCardPreviewSheet.show(
              context, quote: ann.quote, note: ann.note, bookTitle: item.bookTitle, bookAuthor: item.bookAuthor,
              captureImageOverride: widget.captureCardOverride,
              exportBinaryOverride: widget.exportCardOverride,
              shareBinaryOverride: widget.shareCardOverride,
            ),
            icon: Icon(Icons.style_outlined, size: 18.0, color: tokens.accent),
          ),
          IconButton(
            tooltip: '复制全文', constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
            onPressed: () => _copyFullNote(item),
            icon: Icon(Icons.copy_rounded, size: 18.0, color: tokens.textSecondary),
          ),
          IconButton(
            tooltip: '删除笔记', constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
            onPressed: () => _softDeleteWithUndo(item),
            icon: Icon(Icons.delete_outline_rounded, size: 19.0, color: tokens.textSecondary),
          ),
        ]),
      ]),
    );
  }
}
