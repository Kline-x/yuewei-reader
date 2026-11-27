import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/bookmark_dao.dart';
import '../../../core/platform/host_bridge.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/annotation_markdown_exporter.dart';
import 'reader_annotation_sheet.dart';

/// 阅读器「书签 | 划线笔记」双页签底部抽屉（实时响应增删、当前章高亮、精确跳转与 Markdown 导出）
class ReaderBookmarkSheet extends StatefulWidget {
  const ReaderBookmarkSheet({
    super.key,
    required this.db,
    required this.bookId,
    required this.currentChapterIndex,
    required this.onSelectBookmark,
    this.bookTitle = '',
    this.bookAuthor = '',
    this.initialTabIndex = 0,
    this.onExportMarkdown,
  });

  final AppDatabase db;
  final String bookId;
  final int currentChapterIndex;
  final Future<void> Function(int chapterIndex, int charOffset) onSelectBookmark;
  final String bookTitle, bookAuthor;
  final int initialTabIndex;
  final Future<String?> Function({required String fileName, required String content})? onExportMarkdown;

  static Future<void> show(
    BuildContext context, {
    required AppDatabase db,
    required String bookId,
    required int currentChapterIndex,
    required Future<void> Function(int chapterIndex, int charOffset) onSelectBookmark,
    String bookTitle = '',
    String bookAuthor = '',
    int initialTabIndex = 0,
    Future<String?> Function({required String fileName, required String content})? onExportMarkdown,
  }) {
    return SoftBottomSheet.show(
      context,
      title: '书签与笔记',
      headerIcon: Icons.bookmarks_rounded,
      maxHeightFactor: 0.80,
      headerAction: TextButton.icon(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 6.0),
        ),
        onPressed: () => _handleExportMarkdown(
          context, db: db, bookId: bookId, bookTitle: bookTitle,
          bookAuthor: bookAuthor, exporter: onExportMarkdown,
        ),
        icon: const Icon(Icons.ios_share_rounded, size: 17.0),
        label: const Text('导出'),
      ),
      builder: (_) => ReaderBookmarkSheet(
        db: db, bookId: bookId, currentChapterIndex: currentChapterIndex,
        onSelectBookmark: onSelectBookmark, bookTitle: bookTitle, bookAuthor: bookAuthor,
        initialTabIndex: initialTabIndex, onExportMarkdown: onExportMarkdown,
      ),
    );
  }

  static Future<void> _handleExportMarkdown(
    BuildContext context, {
    required AppDatabase db,
    required String bookId,
    required String bookTitle,
    required String bookAuthor,
    Future<String?> Function({required String fileName, required String content})? exporter,
  }) async {
    final anns = await db.getBookAnnotations(bookId);
    if (!context.mounted) return;
    if (anns.isEmpty) {
      AppFeedback.showToast(context, '暂无可导出的划线笔记');
      return;
    }
    var resolvedTitle = bookTitle.trim();
    var resolvedAuthor = bookAuthor.trim();
    if (resolvedTitle.isEmpty) {
      final book = await db.getBookById(bookId);
      resolvedTitle = book?.title ?? '';
      if (resolvedAuthor.isEmpty) resolvedAuthor = book?.author ?? '';
    }
    final content = AnnotationMarkdownExporter.export(resolvedTitle, resolvedAuthor, anns);
    final fileName = AnnotationMarkdownExporter.buildFileName(resolvedTitle);
    final saved = await (exporter ?? HostBridge.instance.exportTextFile)(fileName: fileName, content: content);
    if (!context.mounted) return;
    if (saved != null && saved.trim().isNotEmpty) {
      AppFeedback.showToast(context, '笔记已导出为 Markdown');
    }
  }

  @override
  State<ReaderBookmarkSheet> createState() => _ReaderBookmarkSheetState();
}

class _ReaderBookmarkSheetState extends State<ReaderBookmarkSheet> {
  late final Stream<List<Bookmark>> _bookmarkStream;
  late final Stream<List<Annotation>> _annotationStream;
  late int _tabIndex;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex.clamp(0, 1);
    _bookmarkStream = widget.db.watchBookmarksByBook(widget.bookId);
    _annotationStream = widget.db.watchBookAnnotations(widget.bookId);
  }

  static String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final sameYear = dt.year == now.year;
    if (sameYear && dt.month == now.month && dt.day == now.day) return '今天 $hh:$mm';
    final y = now.subtract(const Duration(days: 1));
    if (dt.year == y.year && dt.month == y.month && dt.day == y.day) return '昨天 $hh:$mm';
    final mo = dt.month.toString().padLeft(2, '0');
    final da = dt.day.toString().padLeft(2, '0');
    return sameYear ? '$mo-$da $hh:$mm' : '${dt.year}-$mo-$da';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return StreamBuilder<List<Bookmark>>(
      stream: _bookmarkStream,
      builder: (context, bmSnap) {
        return StreamBuilder<List<Annotation>>(
          stream: _annotationStream,
          builder: (context, annSnap) {
            final waitingInitial = (bmSnap.connectionState == ConnectionState.waiting && !bmSnap.hasData) ||
                (annSnap.connectionState == ConnectionState.waiting && !annSnap.hasData);
            if (waitingInitial) {
              return SizedBox(height: 220.0, child: Center(child: CircularProgressIndicator(color: tokens.accent)));
            }
            final bookmarks = bmSnap.data ?? const <Bookmark>[];
            final annotations = annSnap.data ?? const <Annotation>[];

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.xl, SoftSpacing.xs),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: 0, label: Text('书签 (${bookmarks.length})')),
                        ButtonSegment(value: 1, label: Text('划线笔记 (${annotations.length})')),
                      ],
                      selected: {_tabIndex},
                      onSelectionChanged: (sel) => setState(() => _tabIndex = sel.first),
                    ),
                  ),
                ),
                Expanded(
                  child: _tabIndex == 0
                      ? _buildBookmarkTab(context, bookmarks, tokens)
                      : ReaderAnnotationListTab(
                          db: widget.db, annotations: annotations,
                          currentChapterIndex: widget.currentChapterIndex, onSelectAnnotation: widget.onSelectBookmark,
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildBookmarkTab(BuildContext context, List<Bookmark> list, SoftTokens tokens) {
    if (list.isEmpty) {
      return SizedBox(
        height: 240.0,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.bookmark_border_rounded, size: 38.0, color: tokens.textTertiary),
                const SizedBox(height: SoftSpacing.md),
                Text(
                  '暂无书签，点击阅读顶栏书签图标即可随手标记',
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
            child: Text('共 ${list.length} 条书签 · 点击跳回对应位置', style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: SoftSpacing.xs),
            itemCount: list.length,
            separatorBuilder: (_, _) => Divider(
              height: 1.0, indent: SoftSpacing.xl, endIndent: SoftSpacing.xl, color: tokens.borderSubtle,
            ),
            itemBuilder: (ctx, idx) => _buildBookmarkRow(ctx, list[idx], tokens),
          ),
        ),
      ],
    );
  }

  Widget _buildBookmarkRow(BuildContext context, Bookmark item, SoftTokens tokens) {
    final isCurrent = item.chapterIndex == widget.currentChapterIndex;
    return Material(
      color: isCurrent ? tokens.accentSoft : Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.of(context).pop();
          unawaited(widget.onSelectBookmark(item.chapterIndex, item.charOffset));
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.sm, SoftSpacing.md),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (isCurrent) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
                            decoration: BoxDecoration(color: tokens.accent, borderRadius: BorderRadius.circular(6.0)),
                            child: Text('当前章', style: SoftTypography.micro.copyWith(color: tokens.onAccent, fontSize: 10.0)),
                          ),
                          const SizedBox(width: 6.0),
                        ],
                        Expanded(
                          child: Text(
                            item.chapterTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: SoftTypography.cardTitle.copyWith(
                              fontSize: 14.0, color: isCurrent ? tokens.accent : tokens.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8.0),
                        Text(_formatTime(item.createdAt), style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
                      ],
                    ),
                    if (item.excerpt.isNotEmpty) ...[
                      const SizedBox(height: 5.0),
                      Text(
                        item.excerpt, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: SoftTypography.caption.copyWith(color: tokens.textSecondary, height: 1.45),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4.0),
              IconButton(
                tooltip: '删除书签',
                constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
                onPressed: () => widget.db.deleteBookmark(item.id),
                icon: Icon(Icons.delete_outline_rounded, size: 19.0, color: tokens.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
