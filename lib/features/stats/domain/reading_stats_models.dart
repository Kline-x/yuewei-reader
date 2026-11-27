import 'package:flutter/foundation.dart';

/// 单条阅读会话样本（供数据库层或测试映射注入，彻底解耦底层表结构）
@immutable
class ReadingSessionSample {
  const ReadingSessionSample({
    required this.bookId,
    required this.bookTitle,
    this.bookAuthor = '',
    required this.startedAtMs,
    required this.durationSeconds,
  });

  final String bookId;
  final String bookTitle;
  final String bookAuthor;
  final int startedAtMs;
  final int durationSeconds;

  /// 将毫秒时间戳转为本地时区时间
  DateTime get startedAtLocal =>
      DateTime.fromMillisecondsSinceEpoch(startedAtMs).toLocal();

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReadingSessionSample &&
        other.bookId == bookId &&
        other.bookTitle == bookTitle &&
        other.bookAuthor == bookAuthor &&
        other.startedAtMs == startedAtMs &&
        other.durationSeconds == durationSeconds;
  }

  @override
  int get hashCode => Object.hash(
        bookId,
        bookTitle,
        bookAuthor,
        startedAtMs,
        durationSeconds,
      );
}

/// 近 90 天热力图单日网格单元
@immutable
class DailyHeatmapCell {
  const DailyHeatmapCell({
    required this.date,
    required this.durationSeconds,
    required this.level,
  });

  /// 本地时区自然日（零点对齐）
  final DateTime date;
  final int durationSeconds;

  /// 热力强度等级：0（无阅读）.. 4（高强度心流）
  final int level;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DailyHeatmapCell &&
        other.date == date &&
        other.durationSeconds == durationSeconds &&
        other.level == level;
  }

  @override
  int get hashCode => Object.hash(date, durationSeconds, level);
}

/// 24 小时心流分布单个小时桶
@immutable
class HourlyFlowBucket {
  const HourlyFlowBucket({
    required this.hour,
    required this.durationSeconds,
    required this.ratio,
  });

  /// 小时索引（0..23）
  final int hour;
  final int durationSeconds;

  /// 相对峰值小时的归一化比例（0.0..1.0，无阅读时为 0.0）
  final double ratio;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is HourlyFlowBucket &&
        other.hour == hour &&
        other.durationSeconds == durationSeconds &&
        other.ratio == ratio;
  }

  @override
  int get hashCode => Object.hash(hour, durationSeconds, ratio);
}

/// 单书阅读时长排行条目
@immutable
class BookReadingRank {
  const BookReadingRank({
    required this.bookId,
    required this.bookTitle,
    required this.bookAuthor,
    required this.totalSeconds,
    required this.lastReadAtMs,
  });

  final String bookId;
  final String bookTitle;
  final String bookAuthor;
  final int totalSeconds;
  final int lastReadAtMs;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BookReadingRank &&
        other.bookId == bookId &&
        other.bookTitle == bookTitle &&
        other.bookAuthor == bookAuthor &&
        other.totalSeconds == totalSeconds &&
        other.lastReadAtMs == lastReadAtMs;
  }

  @override
  int get hashCode => Object.hash(
        bookId,
        bookTitle,
        bookAuthor,
        totalSeconds,
        lastReadAtMs,
      );
}

/// 心流统计聚合汇总结果
@immutable
class ReadingStatsSummary {
  const ReadingStatsSummary({
    required this.totalDurationSeconds,
    required this.todayDurationSeconds,
    required this.weekDurationSeconds,
    required this.activeDaysCount,
    required this.currentStreakDays,
    required this.longestStreakDays,
    required this.dailyHeatmap,
    required this.hourlyFlow,
    required this.peakHour,
    required this.topBooks,
  });

  /// 构造空态摘要（含近 90 天零值热力格与 24 个零值小时桶）
  factory ReadingStatsSummary.empty({DateTime? now}) {
    final base = (now ?? DateTime.now()).toLocal();
    final today = DateTime(base.year, base.month, base.day);
    final cells = List<DailyHeatmapCell>.generate(90, (index) {
      final offset = index - 89;
      return DailyHeatmapCell(
        date: DateTime(today.year, today.month, today.day + offset),
        durationSeconds: 0,
        level: 0,
      );
    }, growable: false);
    final buckets = List<HourlyFlowBucket>.generate(
      24,
      (hour) => HourlyFlowBucket(hour: hour, durationSeconds: 0, ratio: 0.0),
      growable: false,
    );
    return ReadingStatsSummary(
      totalDurationSeconds: 0,
      todayDurationSeconds: 0,
      weekDurationSeconds: 0,
      activeDaysCount: 0,
      currentStreakDays: 0,
      longestStreakDays: 0,
      dailyHeatmap: cells,
      hourlyFlow: buckets,
      peakHour: null,
      topBooks: const <BookReadingRank>[],
    );
  }

  final int totalDurationSeconds;
  final int todayDurationSeconds;
  final int weekDurationSeconds;
  final int activeDaysCount;
  final int currentStreakDays;
  final int longestStreakDays;
  final List<DailyHeatmapCell> dailyHeatmap;
  final List<HourlyFlowBucket> hourlyFlow;
  final int? peakHour;
  final List<BookReadingRank> topBooks;
}
