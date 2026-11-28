import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import 'annotation_styles.dart';

/// 书籍划线批注结构化 Markdown 导出器
class AnnotationMarkdownExporter {
  const AnnotationMarkdownExporter._();

  static String _formatDateYmd(DateTime? now) {
    final dt = now ?? DateTime.now();
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }

  /// 生成单本书安全导出文件名（移除跨平台路径非法字符）
  static String buildFileName(String bookTitle, {DateTime? now}) {
    final cleanTitle = bookTitle
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_')
        .trim();
    final safeTitle = cleanTitle.isEmpty ? '阅读笔记' : cleanTitle;
    return '${safeTitle}_读书笔记_${_formatDateYmd(now)}.md';
  }

  /// 生成全书架多书汇总导出文件名（阅微_全部读书笔记_YYYYMMDD.md）
  static String buildMultiBookFileName({DateTime? now}) =>
      '阅微_全部读书笔记_${_formatDateYmd(now)}.md';

  static List<Annotation> _filterAndSort(List<Annotation> annotations) {
    return annotations.where((a) => !a.isDeleted).toList()
      ..sort((a, b) {
        final byChapter = a.chapterIndex.compareTo(b.chapterIndex);
        if (byChapter != 0) return byChapter;
        final byStart = a.startOffset.compareTo(b.startOffset);
        if (byStart != 0) return byStart;
        return a.createdAt.compareTo(b.createdAt);
      });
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
    final active = _filterAndSort(annotations);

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

    _writeGroupedChapters(buf, active, chapterPrefix: '##');
    return buf.toString();
  }

  /// 将跨书全部有效划线批注按书籍汇总、再按章号升序导出为结构化 Markdown
  static String exportMultiBook(
    List<AnnotationWithBook> items, {
    DateTime? now,
  }) {
    final exportTime = _formatDateTime(now ?? DateTime.now());
    // 过滤软删墓碑及全空内容（quote 与 note 皆空）
    final filtered = items.where((item) {
      final ann = item.annotation;
      if (ann.isDeleted) return false;
      return ann.quote.trim().isNotEmpty || ann.note.trim().isNotEmpty;
    }).toList(growable: false);

    final byBook = <String, List<AnnotationWithBook>>{};
    for (final item in filtered) {
      byBook
          .putIfAbsent(item.annotation.bookId, () => <AnnotationWithBook>[])
          .add(item);
    }

    final buf = StringBuffer()
      ..writeln('# 阅微全部读书笔记')
      ..writeln()
      ..writeln('- 导出时间：$exportTime')
      ..writeln('- 涉及书籍：共 ${byBook.length} 本')
      ..writeln('- 划线批注：共 ${filtered.length} 条')
      ..writeln();

    if (filtered.isEmpty) {
      buf.writeln('> 暂无划线与批注记录。');
      return buf.toString();
    }

    for (final entry in byBook.entries) {
      final group = entry.value;
      final head = group.first;
      final safeTitle =
          head.bookTitle.trim().isEmpty ? '离架藏书' : head.bookTitle.trim();
      final safeAuthor = head.bookAuthor.trim();
      buf
        ..writeln('## 《$safeTitle》')
        ..writeln();
      if (safeAuthor.isNotEmpty) {
        buf.writeln('- 作者：$safeAuthor');
      }
      buf
        ..writeln('- 本书批注：共 ${group.length} 条')
        ..writeln();

      final sortedAnns = _filterAndSort(
        group.map((e) => e.annotation).toList(growable: false),
      );
      _writeGroupedChapters(buf, sortedAnns, chapterPrefix: '###');
    }

    return buf.toString();
  }

  static void _writeGroupedChapters(
    StringBuffer buf,
    List<Annotation> active, {
    required String chapterPrefix,
  }) {
    final grouped = <int, List<Annotation>>{};
    for (final item in active) {
      grouped.putIfAbsent(item.chapterIndex, () => <Annotation>[]).add(item);
    }

    for (final entry in grouped.entries) {
      final chItems = entry.value;
      final heading = _resolveChapterHeading(entry.key, chItems);
      buf
        ..writeln('$chapterPrefix $heading')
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
