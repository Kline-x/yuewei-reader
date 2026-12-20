import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../engine/chapter_media_protocol.dart';
import '../engine/content_pipeline.dart';
import 'chinese_variant_converter.dart';
import 'purge_rule_engine.dart';
import 'purge_rule_models.dart';

/// 书内全文搜索单条命中记录
@immutable
class InBookSearchHit {
  const InBookSearchHit({
    required this.chapterIndex,
    required this.chapterTitle,
    required this.charOffset,
    required this.snippet,
    required this.matchStartInSnippet,
    required this.matchLength,
    required this.isTitleMatch,
  });

  final int chapterIndex, charOffset, matchStartInSnippet, matchLength;
  final String chapterTitle, snippet;
  final bool isTitleMatch;
}

/// 书内异步分批全文检索引擎（章名 + 已落盘正文，严格对齐排版引擎字符坐标与简繁/净化规则）
class InBookSearchEngine {
  const InBookSearchEngine._();
  static const int defaultMaxResults = 200;
  static const int defaultBatchSize = 20;

  static ({String text, List<int> starts, List<int> ends}) _lowerWithMap(String input) {
    if (input.isEmpty) return (text: '', starts: const [], ends: const []);
    final buf = StringBuffer();
    final starts = <int>[];
    final ends = <int>[];
    var i = 0;
    while (i < input.length) {
      final cu = input.codeUnitAt(i);
      if (cu >= 0xD800 &&
          cu <= 0xDBFF &&
          i + 1 < input.length &&
          input.codeUnitAt(i + 1) >= 0xDC00 &&
          input.codeUnitAt(i + 1) <= 0xDFFF) {
        buf.write(input.substring(i, i + 2));
        starts.addAll([i, i]);
        ends.addAll([i + 2, i + 2]);
        i += 2;
        continue;
      }
      final mapped = input[i].toLowerCase();
      buf.write(mapped);
      for (var k = 0; k < mapped.length; k++) {
        starts.add(i);
        ends.add(i + 1);
      }
      i++;
    }
    return (text: buf.toString(), starts: starts, ends: ends);
  }

  static Future<List<InBookSearchHit>> search({
    required String bookId,
    required List<Chapter> chapters,
    required String query,
    required ChapterFileStore fileStore,
    bool Function()? isCancelled,
    void Function(int scannedChapters, List<InBookSearchHit> hits)? onProgress,
    int maxResults = defaultMaxResults,
    int batchSize = defaultBatchSize,
    List<PurgeRule> purgeRules = const [],
    ChineseVariantMode chineseVariant = ChineseVariantMode.none,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty || chapters.isEmpty) return const [];
    final effectiveQuery = chineseVariant == ChineseVariantMode.none
        ? cleanQuery
        : ChineseVariantConverter.convert(cleanQuery, chineseVariant);
    final lowerQuery = effectiveQuery.toLowerCase();
    final hasActivePurge = purgeRules.any(
      (r) => r.isEnabled && !r.isDeleted && r.pattern.isNotEmpty && r.matchesBook(bookId),
    );
    const pipeline = ContentPipeline();
    final hits = <InBookSearchHit>[];
    var scannedCount = 0;
    var lastReportedCount = -1;

    for (var i = 0; i < chapters.length; i++) {
      if (isCancelled?.call() == true || hits.length >= maxResults) break;
      final ch = chapters[i];
      final displayTitle = chineseVariant == ChineseVariantMode.none
          ? ch.title
          : ChineseVariantConverter.convert(ch.title, chineseVariant);

      final titleMap = _lowerWithMap(displayTitle);
      final titleMatchIdx = titleMap.text.indexOf(lowerQuery);
      if (titleMatchIdx >= 0 && titleMatchIdx + lowerQuery.length <= titleMap.ends.length) {
        final origStart = titleMap.starts[titleMatchIdx];
        final origEnd = titleMap.ends[titleMatchIdx + lowerQuery.length - 1];
        hits.add(InBookSearchHit(
          chapterIndex: ch.chapterIndex,
          chapterTitle: displayTitle,
          charOffset: 0,
          snippet: displayTitle,
          matchStartInSnippet: origStart,
          matchLength: (origEnd - origStart).clamp(0, displayTitle.length - origStart),
          isTitleMatch: true,
        ));
      }

      if (hits.length < maxResults) {
        final rawText = await fileStore.readChapter(bookId, ch.chapterIndex);
        if (isCancelled?.call() == true) break;
        if (rawText != null && rawText.trim().isNotEmpty) {
          var paras = pipeline.parseCachedText(rawText);
          if (hasActivePurge) paras = PurgeRuleEngine.apply(paras, purgeRules, bookId: bookId);
          if (chineseVariant != ChineseVariantMode.none) {
            paras = ChineseVariantConverter.convertParagraphs(paras, chineseVariant);
          }
          _collectBodyHits(ch, displayTitle, paras, lowerQuery, hits, maxResults);
        }
      }

      scannedCount = i + 1;
      if (scannedCount % batchSize == 0) {
        lastReportedCount = scannedCount;
        onProgress?.call(scannedCount, List.unmodifiable(hits));
        await Future<void>.delayed(Duration.zero);
        if (isCancelled?.call() == true) break;
      }
    }
    if (isCancelled?.call() != true && scannedCount != lastReportedCount) {
      onProgress?.call(scannedCount, List.unmodifiable(hits));
    }
    return hits;
  }

  static void _collectBodyHits(
    Chapter ch,
    String displayTitle,
    List<String> paras,
    String lowerQuery,
    List<InBookSearchHit> hits,
    int maxResults,
  ) {
    var paraOffset = 0;
    for (final para in paras) {
      if (isImageTokenParagraph(para)) {
        paraOffset += para.length + 1;
        continue;
      }
      final mapped = _lowerWithMap(para);
      var from = 0;
      while (hits.length < maxResults) {
        final idx = mapped.text.indexOf(lowerQuery, from);
        if (idx < 0 || idx + lowerQuery.length > mapped.ends.length) break;
        final origStart = mapped.starts[idx];
        final origEnd = mapped.ends[idx + lowerQuery.length - 1];
        final origLen = (origEnd - origStart).clamp(0, para.length - origStart);
        final built = _buildSnippet(para, origStart, origLen);
        hits.add(InBookSearchHit(
          chapterIndex: ch.chapterIndex,
          chapterTitle: displayTitle,
          charOffset: paraOffset + origStart,
          snippet: built.text,
          matchStartInSnippet: built.matchStart,
          matchLength: built.matchLength,
          isTitleMatch: false,
        ));
        from = idx + lowerQuery.length;
      }
      if (hits.length >= maxResults) break;
      paraOffset += para.length + 1;
    }
  }

  static ({String text, int matchStart, int matchLength}) _buildSnippet(
    String para,
    int idx,
    int qLen,
  ) {
    final safeIdx = idx.clamp(0, para.length);
    final safeEndMatch = (safeIdx + qLen).clamp(safeIdx, para.length);
    var start = math.max(0, safeIdx - 16);
    var end = math.min(para.length, safeEndMatch + 26);
    if (start > 0 &&
        start < para.length &&
        para.codeUnitAt(start) >= 0xDC00 &&
        para.codeUnitAt(start) <= 0xDFFF) {
      start--;
    }
    if (end < para.length &&
        para.codeUnitAt(end) >= 0xDC00 &&
        para.codeUnitAt(end) <= 0xDFFF) {
      end++;
    }
    while (start < safeIdx && (para[start] == '\u3000' || para[start] == ' ')) {
      start++;
    }
    final prefix = start > 0 ? '…' : '';
    final suffix = end < para.length ? '…' : '';
    final core = para.substring(start, end).replaceAll('\u3000', ' ');
    return (
      text: '$prefix$core$suffix',
      matchStart: prefix.length + (safeIdx - start),
      matchLength: safeEndMatch - safeIdx,
    );
  }
}
