import '../../../core/database/app_database.dart';
import 'annotation_styles.dart';

/// 书籍划线批注结构化 Markdown 导出器
class AnnotationMarkdownExporter {
  const AnnotationMarkdownExporter._();

  /// 生成安全导出文件名（移除跨平台路径非法字符）
  static String buildFileName(String bookTitle, {DateTime? now}) {
    final cleanTitle = bookTitle
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_')
        .trim();
    final safeTitle = cleanTitle.isEmpty ? '阅读笔记' : cleanTitle;
    final dt = now ?? DateTime.now();
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${safeTitle}_读书笔记_$y$m$d.md';
  }

  /// 将全部划线批注按章节序号分组导出为结构化 Markdown 文本
  static String export(
    String bookTitle,
    String author,
    List<Annotation> annotations, {
    DateTime? now,
  }) {
    final safeTitle = bookTitle.trim().isEmpty ? '未命名书籍' : bookTitle.trim();
    final safeAuthor = author.trim();
    final exportTime = _formatDateTime(now ?? DateTime.now());

    // 过滤墓碑记录并严格按章节序号 -> 段内起点 -> 创建时间排序
    final active = annotations.where((a) => !a.isDeleted).toList()
      ..sort((a, b) {
        final byChapter = a.chapterIndex.compareTo(b.chapterIndex);
        if (byChapter != 0) return byChapter;
        final byStart = a.startOffset.compareTo(b.startOffset);
        if (byStart != 0) return byStart;
        return a.createdAt.compareTo(b.createdAt);
      });

    final buf = StringBuffer()
      ..writeln('# 《$safeTitle》读书笔记')
      ..writeln();
    if (safeAuthor.isNotEmpty) {
      buf.writeln('- 作者：$safeAuthor');
    }
    buf
      ..writeln('- 导出时间：$exportTime')
      ..writeln('- 划线批注：共 ${active.length} 条')
      ..writeln();

    if (active.isEmpty) {
      buf.writeln('> 暂无划线与批注记录。');
      return buf.toString();
    }

    // 按 chapterIndex 分组并保留升序章节顺序
    final grouped = <int, List<Annotation>>{};
    for (final item in active) {
      grouped.putIfAbsent(item.chapterIndex, () => <Annotation>[]).add(item);
    }

    for (final entry in grouped.entries) {
      final chItems = entry.value;
      final heading = _resolveChapterHeading(entry.key, chItems);
      buf
        ..writeln('## $heading')
        ..writeln();

      for (final ann in chItems) {
        final quoteLines = ann.quote.trim().isEmpty
            ? const ['（原文片段）']
            : ann.quote.trim().split('\n');
        for (final qLine in quoteLines) {
          buf.writeln('> ${qLine.trimRight()}');
        }
        buf.writeln();

        final styleBadge = formatAnnotationStyleBadge(ann.colorKey, ann.styleKey);
        final createdLabel = _formatDateTime(
          DateTime.fromMillisecondsSinceEpoch(ann.createdAt),
        );
        buf.writeln('- 样式：$styleBadge · 时间：$createdLabel');
        final note = ann.note.trim();
        if (note.isNotEmpty) {
          buf.writeln('- **批注**：$note');
        }
        buf.writeln();
      }
    }

    return buf.toString();
  }

  static String _resolveChapterHeading(
    int chapterIndex,
    List<Annotation> items,
  ) {
    for (final item in items) {
      final t = item.chapterTitle.trim();
      if (t.isNotEmpty) return t;
    }
    return '第 ${chapterIndex + 1} 章';
  }

  static String _formatDateTime(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final da = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$mo-$da $hh:$mm';
  }
}
