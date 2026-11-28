import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/annotation_styles.dart';

/// 抽屉中「划线笔记」页签内容（实时展示全书划线与心得，支持点击跳转与软删）
class ReaderAnnotationListTab extends StatelessWidget {
  const ReaderAnnotationListTab({
    super.key,
    required this.db,
    required this.annotations,
    required this.currentChapterIndex,
    required this.onSelectAnnotation,
  });

  final AppDatabase db;
  final List<Annotation> annotations;
  final int currentChapterIndex;
  final Future<void> Function(int chapterIndex, int charOffset) onSelectAnnotation;

  static String formatTimestamp(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) return '今天 $hh:$mm';
    final mo = dt.month.toString().padLeft(2, '0');
    final da = dt.day.toString().padLeft(2, '0');
    return dt.year == now.year ? '$mo-$da $hh:$mm' : '${dt.year}-$mo-$da';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    if (annotations.isEmpty) {
      return SizedBox(
        height: 240.0,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.format_quote_rounded, size: 38.0, color: tokens.textTertiary),
                const SizedBox(height: SoftSpacing.md),
                Text(
                  '暂无划线笔记，长按正文即可选词划线或写下批注',
                  textAlign: TextAlign.center,
                  style: SoftTypography.body.copyWith(color: tokens.textSecondary),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.sm, SoftSpacing.xl, 4.0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('共 ${annotations.length} 条划线笔记 · 点击跳回正文位置', style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(SoftSpacing.lg, SoftSpacing.xs, SoftSpacing.lg, SoftSpacing.lg),
            itemCount: annotations.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8.0),
            itemBuilder: (ctx, idx) => _buildRow(ctx, annotations[idx], tokens),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(BuildContext context, Annotation item, SoftTokens tokens) {
    final isCurrent = item.chapterIndex == currentChapterIndex;
    final color = AnnotationColor.fromKey(item.colorKey).solidColor(isDark: tokens.isDark);
    final chName = item.chapterTitle.trim().isEmpty ? '第 ${item.chapterIndex + 1} 章' : item.chapterTitle;
    final bgColor = isCurrent ? tokens.accentSoft.withValues(alpha: 0.14) : tokens.surface.withValues(alpha: 0.45);
    final borderColor = isCurrent ? tokens.accent.withValues(alpha: 0.35) : tokens.borderSubtle;

    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14.0),
        side: BorderSide(color: borderColor, width: isCurrent ? 1.0 : 0.7),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () { Navigator.of(context).pop(); unawaited(onSelectAnnotation(item.chapterIndex, item.startOffset)); },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(SoftSpacing.md, SoftSpacing.md, SoftSpacing.xs, SoftSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 3.5, height: 44.0, margin: const EdgeInsets.only(top: 2.0, right: 10.0),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99.0)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      if (isCurrent) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(6.0),
                            border: Border.all(color: tokens.accent.withValues(alpha: 0.35), width: 0.7),
                          ),
                          child: Text('当前章', style: SoftTypography.micro.copyWith(color: tokens.accent, fontSize: 10.0, fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(width: 6.0),
                      ],
                      Expanded(child: Text(chName, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: SoftTypography.cardTitle.copyWith(fontSize: 13.5, color: isCurrent ? tokens.accent : tokens.textPrimary))),
                      const SizedBox(width: 6.0),
                      Text(formatAnnotationStyleBadge(item.colorKey, item.styleKey), style: SoftTypography.micro.copyWith(color: color)),
                    ]),
                    const SizedBox(height: 5.0),
                    Text(item.quote, maxLines: 3, overflow: TextOverflow.ellipsis,
                      style: SoftTypography.body.copyWith(fontSize: 13.0, color: tokens.textPrimary, height: 1.45)),
                    if (item.note.trim().isNotEmpty) ...[
                      const SizedBox(height: 6.0),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 7.0),
                        decoration: BoxDecoration(
                          color: tokens.surface, borderRadius: BorderRadius.circular(10.0),
                          border: Border.all(color: tokens.borderSubtle, width: 0.7),
                        ),
                        child: Text(item.note.trim(), maxLines: 3, overflow: TextOverflow.ellipsis,
                          style: SoftTypography.caption.copyWith(color: tokens.textSecondary, height: 1.4)),
                      ),
                    ],
                    const SizedBox(height: 4.0),
                    Text(formatTimestamp(item.createdAt), style: SoftTypography.micro.copyWith(color: tokens.textSecondary)),
                  ],
                ),
              ),
              IconButton(
                tooltip: '删除划线', constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
                onPressed: () => db.softDeleteAnnotation(item.id),
                icon: Icon(Icons.delete_outline_rounded, size: 19.0, color: tokens.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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

/// 短按已划线区域弹出的详情卡片：支持即时改色改样式、编辑批注与软删除
class ReaderAnnotationDetailSheet {
  const ReaderAnnotationDetailSheet._();

  static Future<void> show(BuildContext context, {required AppDatabase db, required Annotation annotation}) {
    return SoftBottomSheet.show<void>(
      context,
      title: '划线与批注', headerIcon: Icons.format_quote_rounded, maxHeightFactor: 0.78,
      builder: (_) => _AnnotationEditorModal(
        quote: annotation.quote,
        initialColor: AnnotationColor.fromKey(annotation.colorKey),
        initialStyle: AnnotationStyle.fromKey(annotation.styleKey),
        initialNote: annotation.note,
        existingAnnotation: annotation,
        db: db,
        onSave: (ctx, note, color, style) async {
          await db.upsertAnnotation(
            id: annotation.id, bookId: annotation.bookId, chapterIndex: annotation.chapterIndex,
            chapterTitle: annotation.chapterTitle, startOffset: annotation.startOffset, endOffset: annotation.endOffset,
            quote: annotation.quote, note: note, colorKey: color.key, styleKey: style.key, createdAt: annotation.createdAt,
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
  });

  final String quote, initialNote;
  final AnnotationColor initialColor;
  final AnnotationStyle initialStyle;
  final Annotation? existingAnnotation;
  final AppDatabase? db;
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
              Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => unawaited(_instantPatch(color: c)),
                  child: Container(
                    width: 26.0, height: 26.0,
                    decoration: BoxDecoration(
                      color: c.solidColor(isDark: tokens.isDark), shape: BoxShape.circle,
                      border: c == _color ? Border.all(color: tokens.textPrimary, width: 2.2) : null,
                    ),
                  ),
                ),
              ),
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
              hintText: _isEdit ? '补充或修改批注心得…' : '写下此刻的阅读心得或想法…',
              filled: true, fillColor: tokens.surface,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14.0), borderSide: BorderSide(color: tokens.borderSubtle)),
            ),
          ),
          const SizedBox(height: SoftSpacing.lg),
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
                icon: const Icon(Icons.delete_outline_rounded, size: 18.0),
                label: const Text('删除划线'),
              ),
              const SizedBox(width: 12.0),
            ],
            Expanded(child: FilledButton(
              onPressed: () => widget.onSave(context, _noteCtrl.text.trim(), _color, _style),
              child: Text(_isEdit ? '保存修改' : '保存批注'),
            )),
          ]),
        ],
      ),
    );
  }
}
