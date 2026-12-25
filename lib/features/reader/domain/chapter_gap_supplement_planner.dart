import '../../../core/database/app_database.dart';
import '../../sources/domain/book_match_models.dart';
import '../../sources/domain/book_source_rule.dart';
import 'chapter_gap_detector.dart';

/// 候选补全书源及其已探活目录
class SupplementCandidateSource {
  const SupplementCandidateSource({
    required this.rule,
    required this.chapters,
    required this.latencyMs,
  });

  final BookSourceRule rule;
  final List<ParsedChapterEntry> chapters;
  final int latencyMs;
}

/// 合并重排后的单条目录项（既可来自原有章节，也可为新补全章节）
class MergedChapterEntry {
  const MergedChapterEntry({
    required this.newIndex,
    required this.title,
    required this.url,
    this.oldChapterIndex,
    this.isCached = false,
    this.cachedBytes = 0,
    this.supplementSourceId,
  });

  final int newIndex;
  final int? oldChapterIndex;
  final String title;
  final String url;
  final bool isCached;
  final int cachedBytes;
  final String? supplementSourceId;

  bool get isNewlyFilled => oldChapterIndex == null;
}

/// 纯函数生成的目录缺章补全方案
class SupplementPlan {
  const SupplementPlan({
    required this.mergedEntries,
    required this.filledCount,
    required this.remainingMissingCount,
    required this.usedSourceNames,
    required this.firstFilledIndex,
    required this.oldToNewIndex,
  });

  static const SupplementPlan empty = SupplementPlan(
    mergedEntries: <MergedChapterEntry>[],
    filledCount: 0,
    remainingMissingCount: 0,
    usedSourceNames: <String>[],
    firstFilledIndex: null,
    oldToNewIndex: <int, int>{},
  );

  final List<MergedChapterEntry> mergedEntries;
  final int filledCount;
  final int remainingMissingCount;
  final List<String> usedSourceNames;
  final int? firstFilledIndex;
  final Map<int, int> oldToNewIndex;

  bool get hasChanges => filledCount > 0;
}

/// 端到端一键补全执行结果
class SupplementRunResult {
  const SupplementRunResult({
    required this.filledCount,
    required this.remainingMissingCount,
    required this.usedSourceNames,
    required this.updatedBook,
    required this.updatedChapters,
    required this.newCurrentChapterIndex,
    required this.firstFilledIndex,
    this.abortedByConflict = false,
  });

  final int filledCount;
  final int remainingMissingCount;
  final List<String> usedSourceNames;
  final Book? updatedBook;
  final List<Chapter> updatedChapters;
  final int newCurrentChapterIndex;
  final int? firstFilledIndex;
  final bool abortedByConflict;
}

class _FilledDraft {
  const _FilledDraft({
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.url,
  });

  final String sourceId;
  final String sourceName;
  final String title;
  final String url;
}

class _ScoredCandidate {
  const _ScoredCandidate({
    required this.candidate,
    required this.numberMap,
    required this.hitCount,
    required this.anchorScore,
  });

  final SupplementCandidateSource candidate;
  final Map<int, ParsedChapterEntry> numberMap;
  final int hitCount;
  final int anchorScore;
}

/// 多源缺章补全纯函数规划器（锚点标题交叉校验 + 择优多源拼齐 + 原主源零破坏）
class ChapterGapSupplementPlanner {
  const ChapterGapSupplementPlanner._();

  /// 解析单章真正应使用的书源 ID（补全章走其补全源，普通章走书籍主源）
  static String resolveEffectiveSourceId(Book book, Chapter chapter) {
    final sup = chapter.supplementSourceId?.trim();
    if (sup != null && sup.isNotEmpty) return sup;
    return book.sourceId;
  }

  /// 判断单章是否为跨源补全章
  static bool isSupplementChapter(Chapter chapter) {
    final sup = chapter.supplementSourceId?.trim();
    return sup != null && sup.isNotEmpty;
  }

  /// 根据缺章报告与已探活候选源，生成严格保序、零破坏主源章节的补全插入方案
  static SupplementPlan plan({
    required List<Chapter> currentChapters,
    required ChapterGapReport report,
    required List<SupplementCandidateSource> candidates,
  }) {
    if (currentChapters.isEmpty || !report.hasGaps || candidates.isEmpty) {
      return SupplementPlan(
        mergedEntries: const [],
        filledCount: 0,
        remainingMissingCount: report.totalMissingCount,
        usedSourceNames: const [],
        firstFilledIndex: null,
        oldToNewIndex: const {},
      );
    }

    final existingUrls = <String>{
      for (final ch in currentChapters)
        if (ch.url.trim().isNotEmpty) ch.url.trim(),
    };

    // 收集断层前后锚点章节剥离章号后的核心副标题，杜绝纯章号伪造锚点得分
    final anchorSubTitleByNum = <int, String>{};
    for (final gap in report.gaps) {
      if (gap.afterListIndex >= 0 && gap.afterListIndex < currentChapters.length) {
        final sub = ChapterGapDetector.extractCleanSubTitle(
          currentChapters[gap.afterListIndex].title,
        );
        if (sub.isNotEmpty) anchorSubTitleByNum[gap.prevNumber] = sub;
      }
      if (gap.beforeListIndex >= 0 &&
          gap.beforeListIndex < currentChapters.length) {
        final sub = ChapterGapDetector.extractCleanSubTitle(
          currentChapters[gap.beforeListIndex].title,
        );
        if (sub.isNotEmpty) anchorSubTitleByNum[gap.nextNumber] = sub;
      }
    }

    final scored = <_ScoredCandidate>[];
    for (final cand in candidates) {
      if (cand.chapters.isEmpty) continue;
      final titles = cand.chapters.map((c) => c.title).toList(growable: false);
      final idxByNum = ChapterGapDetector.buildNumberIndex(
        titles,
        preferredUnit: report.primaryUnit,
      );
      if (idxByNum.isEmpty) continue;

      final numberMap = <int, ParsedChapterEntry>{};
      var hitCount = 0;
      for (final n in report.missingNumbers) {
        final idx = idxByNum[n];
        if (idx == null) continue;
        final entry = cand.chapters[idx];
        final cleanUrl = entry.url.trim();
        if (cleanUrl.isEmpty || existingUrls.contains(cleanUrl)) continue;
        numberMap[n] = entry;
        hitCount++;
      }
      if (hitCount == 0) continue;

      var anchorScore = 0;
      for (final a in anchorSubTitleByNum.entries) {
        final idx = idxByNum[a.key];
        if (idx == null) continue;
        final candSub =
            ChapterGapDetector.extractCleanSubTitle(cand.chapters[idx].title);
        if (candSub.isEmpty) continue;
        if (candSub == a.value ||
            (candSub.length >= 3 &&
                a.value.length >= 3 &&
                (candSub.contains(a.value) || a.value.contains(candSub)))) {
          anchorScore++;
        }
      }
      scored.add(
        _ScoredCandidate(
          candidate: cand,
          numberMap: numberMap,
          hitCount: hitCount,
          anchorScore: anchorScore,
        ),
      );
    }

    if (scored.isEmpty) {
      return SupplementPlan(
        mergedEntries: const [],
        filledCount: 0,
        remainingMissingCount: report.totalMissingCount,
        usedSourceNames: const [],
        firstFilledIndex: null,
        oldToNewIndex: const {},
      );
    }

    // 排序：有锚点验证的同书对齐源严格优先于零锚点源 → 覆盖空洞最多 → 锚点分最高 → 延迟最低 → 目录更完整
    scored.sort((a, b) {
      final aHasAnchor = a.anchorScore > 0 ? 1 : 0;
      final bHasAnchor = b.anchorScore > 0 ? 1 : 0;
      if (aHasAnchor != bHasAnchor) return bHasAnchor.compareTo(aHasAnchor);
      final cmpHit = b.hitCount.compareTo(a.hitCount);
      if (cmpHit != 0) return cmpHit;
      final cmpAnchor = b.anchorScore.compareTo(a.anchorScore);
      if (cmpAnchor != 0) return cmpAnchor;
      final cmpLat = a.candidate.latencyMs.compareTo(b.candidate.latencyMs);
      if (cmpLat != 0) return cmpLat;
      return b.candidate.chapters.length.compareTo(a.candidate.chapters.length);
    });

    final remaining = Set<int>.of(report.missingNumbers);
    final filledByNumber = <int, _FilledDraft>{};
    final usedSourceNames = <String>[];
    final usedUrls = Set<String>.of(existingUrls);

    for (final item in scored) {
      if (remaining.isEmpty) break;
      var contributed = false;
      for (final n in remaining.toList()) {
        final entry = item.numberMap[n];
        if (entry == null) continue;
        final cleanUrl = entry.url.trim();
        if (cleanUrl.isEmpty || !usedUrls.add(cleanUrl)) continue;
        filledByNumber[n] = _FilledDraft(
          sourceId: item.candidate.rule.id,
          sourceName: item.candidate.rule.name,
          title: entry.title.trim(),
          url: cleanUrl,
        );
        remaining.remove(n);
        contributed = true;
      }
      if (contributed && !usedSourceNames.contains(item.candidate.rule.name)) {
        usedSourceNames.add(item.candidate.rule.name);
      }
    }

    if (filledByNumber.isEmpty) {
      return SupplementPlan(
        mergedEntries: const [],
        filledCount: 0,
        remainingMissingCount: report.totalMissingCount,
        usedSourceNames: const [],
        firstFilledIndex: null,
        oldToNewIndex: const {},
      );
    }

    final merged = <MergedChapterEntry>[];
    final oldToNew = <int, int>{};
    int? firstFilledIdx;
    var filledCount = 0;

    for (var i = 0; i < currentChapters.length; i++) {
      final oldCh = currentChapters[i];
      final mappedIdx = merged.length;
      oldToNew[oldCh.chapterIndex] = mappedIdx;
      merged.add(
        MergedChapterEntry(
          newIndex: mappedIdx,
          oldChapterIndex: oldCh.chapterIndex,
          title: oldCh.title,
          url: oldCh.url,
          isCached: oldCh.isCached,
          cachedBytes: oldCh.cachedBytes,
          supplementSourceId: oldCh.supplementSourceId,
        ),
      );

      final gap = report.gapAfterIndex[i];
      if (gap != null) {
        for (final n in gap.missingNumbers) {
          final draft = filledByNumber.remove(n);
          if (draft == null) continue;
          final insIdx = merged.length;
          firstFilledIdx ??= insIdx;
          filledCount++;
          merged.add(
            MergedChapterEntry(
              newIndex: insIdx,
              title: draft.title,
              url: draft.url,
              supplementSourceId: draft.sourceId,
            ),
          );
        }
      }
    }

    return SupplementPlan(
      mergedEntries: List.unmodifiable(merged),
      filledCount: filledCount,
      remainingMissingCount: remaining.length,
      usedSourceNames: List.unmodifiable(usedSourceNames),
      firstFilledIndex: firstFilledIdx,
      oldToNewIndex: Map.unmodifiable(oldToNew),
    );
  }
}
