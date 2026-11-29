import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/annotation_styles.dart';

export 'reader_annotation_detail_sheet.dart';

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
