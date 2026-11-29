import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/annotation_styles.dart';
import 'quote_card_preview_sheet.dart';

/// 弹出「写批注」编辑窗（供长按选区保存批注与颜色样式）
Future<({String note, AnnotationColor color, AnnotationStyle style})?> showAnnotationNoteEditor(
  BuildContext context, {
  required String quote,
  required AnnotationColor initialColor,
  required AnnotationStyle initialStyle,
  String initialNote = '',
  String title = '写批注',
}) {
  return SoftBottomSheet.show<({String note, AnnotationColor color, AnnotationStyle style})>(
    context,
    title: title, headerIcon: Icons.edit_note_rounded, maxHeightFactor: 0.76,
    builder: (_) => _AnnotationEditorModal(
      quote: quote, initialColor: initialColor, initialStyle: initialStyle, initialNote: initialNote,
      onSave: (ctx, note, color, style) async => Navigator.of(ctx).pop((note: note, color: color, style: style)),
    ),
  );
}

/// 短按已划线区域弹出的详情卡片：支持即时改色改样式、编辑批注、生成书摘图与软删除
class ReaderAnnotationDetailSheet {
  const ReaderAnnotationDetailSheet._();

  static Future<void> show(
    BuildContext context, {
    required AppDatabase db,
    required Annotation annotation,
    String bookTitle = '',
    String bookAuthor = '',
    String? fontFamily,
    QuoteCardCaptureFn? captureImageOverride,
    QuoteCardExportFn? exportBinaryOverride,
    QuoteCardShareFn? shareBinaryOverride,
  }) {
    return SoftBottomSheet.show<void>(
      context,
      title: '划线与批注', headerIcon: Icons.format_quote_rounded, maxHeightFactor: 0.80,
      builder: (_) => _AnnotationEditorModal(
        quote: annotation.quote,
        initialColor: AnnotationColor.fromKey(annotation.colorKey),
        initialStyle: AnnotationStyle.fromKey(annotation.styleKey),
        initialNote: annotation.note,
        existingAnnotation: annotation,
        db: db, bookTitle: bookTitle, bookAuthor: bookAuthor, fontFamily: fontFamily,
        captureImageOverride: captureImageOverride, exportBinaryOverride: exportBinaryOverride, shareBinaryOverride: shareBinaryOverride,
        onSave: (ctx, note, color, style) async {
          await db.upsertAnnotation(
            id: annotation.id, bookId: annotation.bookId, chapterIndex: annotation.chapterIndex, chapterTitle: annotation.chapterTitle,
            startOffset: annotation.startOffset, endOffset: annotation.endOffset, quote: annotation.quote,
            note: note, colorKey: color.key, styleKey: style.key, createdAt: annotation.createdAt,
          );
          if (!ctx.mounted) return;
          Navigator.of(ctx).pop();
          AppFeedback.showToast(ctx, '批注已更新');
        },
      ),
    );
  }
}

/// 统一的新建/编辑批注表单组件（消除重复 UI 状态逻辑）
class _AnnotationEditorModal extends StatefulWidget {
  const _AnnotationEditorModal({
    required this.quote, required this.initialColor, required this.initialStyle,
    required this.initialNote, required this.onSave, this.existingAnnotation, this.db,
    this.bookTitle = '', this.bookAuthor = '', this.fontFamily,
    this.captureImageOverride, this.exportBinaryOverride, this.shareBinaryOverride,
  });

  final String quote, initialNote, bookTitle, bookAuthor;
  final String? fontFamily;
  final AnnotationColor initialColor;
  final AnnotationStyle initialStyle;
  final Annotation? existingAnnotation;
  final AppDatabase? db;
  final QuoteCardCaptureFn? captureImageOverride;
  final QuoteCardExportFn? exportBinaryOverride;
  final QuoteCardShareFn? shareBinaryOverride;
  final Future<void> Function(BuildContext ctx, String note, AnnotationColor color, AnnotationStyle style) onSave;

  @override
  State<_AnnotationEditorModal> createState() => _AnnotationEditorModalState();
}

class _AnnotationEditorModalState extends State<_AnnotationEditorModal> {
  late final TextEditingController _noteCtrl;
  late AnnotationColor _color;
  late AnnotationStyle _style;
  bool get _isEdit => widget.existingAnnotation != null && widget.db != null;

  @override
  void initState() {
    super.initState();
    _noteCtrl = TextEditingController(text: widget.initialNote);
    _color = widget.initialColor;
    _style = widget.initialStyle;
  }

  @override
  void dispose() { _noteCtrl.dispose(); super.dispose(); }

  Future<void> _instantPatch({AnnotationColor? color, AnnotationStyle? style}) async {
    setState(() { if (color != null) _color = color; if (style != null) _style = style; });
    if (!_isEdit) return;
    final ann = widget.existingAnnotation!;
    await widget.db!.upsertAnnotation(
      id: ann.id, bookId: ann.bookId, chapterIndex: ann.chapterIndex, chapterTitle: ann.chapterTitle,
      startOffset: ann.startOffset, endOffset: ann.endOffset, quote: ann.quote,
      note: _noteCtrl.text.trim(), colorKey: _color.key, styleKey: _style.key, createdAt: ann.createdAt,
    );
  }

  Future<void> _openQuoteCard() async {
    var resolvedTitle = widget.bookTitle.trim();
    var resolvedAuthor = widget.bookAuthor.trim();
    if (resolvedTitle.isEmpty && widget.existingAnnotation != null && widget.db != null) {
      final book = await widget.db!.getBookById(widget.existingAnnotation!.bookId);
      resolvedTitle = book?.title ?? '';
      if (resolvedAuthor.isEmpty) resolvedAuthor = book?.author ?? '';
    }
    if (!mounted) return;
    await QuoteCardPreviewSheet.show(
      context, quote: widget.quote, note: _noteCtrl.text.trim(),
      bookTitle: resolvedTitle, bookAuthor: resolvedAuthor, fontFamily: widget.fontFamily,
      captureImageOverride: widget.captureImageOverride, exportBinaryOverride: widget.exportBinaryOverride, shareBinaryOverride: widget.shareBinaryOverride,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final accentColor = _color.solidColor(isDark: tokens.isDark);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.xl, SoftSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12.0, 10.0, 12.0, 10.0),
            decoration: BoxDecoration(
              color: tokens.surface, borderRadius: BorderRadius.circular(12.0),
              border: Border(left: BorderSide(color: accentColor, width: 3.5)),
            ),
            child: Text(widget.quote, maxLines: 4, overflow: TextOverflow.ellipsis,
              style: SoftTypography.body.copyWith(color: tokens.textPrimary, height: 1.5)),
          ),
          const SizedBox(height: SoftSpacing.md),
          Row(children: [
            for (final c in AnnotationColor.values)
              Padding(padding: const EdgeInsets.only(right: 8.0), child: InkWell(
                customBorder: const CircleBorder(), onTap: () => unawaited(_instantPatch(color: c)),
                child: Container(width: 26.0, height: 26.0, decoration: BoxDecoration(
                  color: c.solidColor(isDark: tokens.isDark), shape: BoxShape.circle,
                  border: c == _color ? Border.all(color: tokens.textPrimary, width: 2.2) : null,
                )),
              )),
            const Spacer(),
            SegmentedButton<AnnotationStyle>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              segments: [for (final s in AnnotationStyle.values) ButtonSegment(value: s, label: Text(s.label, style: SoftTypography.micro))],
              selected: {_style},
              onSelectionChanged: (set) => unawaited(_instantPatch(style: set.first)),
            ),
          ]),
          const SizedBox(height: SoftSpacing.md),
          TextField(
            controller: _noteCtrl, maxLines: 4, minLines: 2, autofocus: !_isEdit,
            decoration: InputDecoration(
              hintText: _isEdit ? '补充或修改批注心得…' : '写下此刻的阅读心得或想法…', filled: true, fillColor: tokens.surface,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14.0), borderSide: BorderSide(color: tokens.borderSubtle)),
            ),
          ),
          if (_isEdit) ...[
            const SizedBox(height: SoftSpacing.xs),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: _openQuoteCard,
              icon: Icon(Icons.style_outlined, size: 17.0, color: tokens.accent),
              label: Text('生成书摘图', style: SoftTypography.caption.copyWith(color: tokens.accent)),
            )),
          ],
          const SizedBox(height: SoftSpacing.md),
          Row(children: [
            if (_isEdit) ...[
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: tokens.danger, side: BorderSide(color: tokens.danger.withValues(alpha: 0.45))),
                onPressed: () async {
                  await widget.db!.softDeleteAnnotation(widget.existingAnnotation!.id);
                  if (!context.mounted) return;
                  Navigator.of(context).pop();
                  AppFeedback.showToast(context, '已删除划线');
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 18.0), label: const Text('删除划线'),
              ),
              const SizedBox(width: 12.0),
            ],
            Expanded(child: FilledButton(onPressed: () => widget.onSave(context, _noteCtrl.text.trim(), _color, _style), child: Text(_isEdit ? '保存修改' : '保存批注'))),
          ]),
        ],
      ),
    );
  }
}
