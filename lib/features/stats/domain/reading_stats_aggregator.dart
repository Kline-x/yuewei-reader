import 'reading_stats_models.dart';

/// 阅读心流统计纯函数聚合引擎（零数据库依赖、本地自然日与跨 DST 安全）
class ReadingStatsAggregator {
  const ReadingStatsAggregator._();

  /// 热力图窗口天数（含今日）
  static const int heatmapWindowDays = 90;

  /// 单书时长榜单最大保留条数
  static const int topBooksLimit = 10;

  /// 将原始阅读样本集合聚合为多维心流统计摘要
  static ReadingStatsSummary aggregate(
    List<ReadingSessionSample> samples, {
    DateTime? now,
  }) {
    final reference = (now ?? DateTime.now()).toLocal();
    final today = localDayOf(reference);
    final yesterday = addLocalDays(today, -1);
    final weekStart = addLocalDays(today, -(today.weekday - 1));

    var totalSeconds = 0;
    final dailyMap = <DateTime, int>{};
    final hourSeconds = List<int>.filled(24, 0);
    final bookAccMap = <String, _BookAccumulator>{};

    for (final sample in samples) {
      if (sample.durationSeconds <= 0) continue;
      totalSeconds += sample.durationSeconds;

      final dt = sample.startedAtLocal;
      final day = localDayOf(dt);
      dailyMap[day] = (dailyMap[day] ?? 0) + sample.durationSeconds;
      hourSeconds[dt.hour] += sample.durationSeconds;

      final acc = bookAccMap.putIfAbsent(
        sample.bookId,
        () => _BookAccumulator(bookId: sample.bookId),
      );
      acc.add(sample);
    }

    final todayDurationSeconds = dailyMap[today] ?? 0;
    var weekDurationSeconds = 0;
    for (final entry in dailyMap.entries) {
      final day = entry.key;
      if (!day.isBefore(weekStart) && !day.isAfter(today)) {
        weekDurationSeconds += entry.value;
      }
    }

    final activeDaysCount = dailyMap.length;
    final currentStreakDays = _computeCurrentStreak(
      dailyMap: dailyMap,
      today: today,
      yesterday: yesterday,
    );
    final longestStreakDays = _computeLongestStreak(dailyMap);

    final dailyHeatmap = List<DailyHeatmapCell>.generate(heatmapWindowDays, (i) {
      final day = addLocalDays(today, i - (heatmapWindowDays - 1));
      final sec = dailyMap[day] ?? 0;
      return DailyHeatmapCell(
        date: day,
        durationSeconds: sec,
        level: heatmapLevelForSeconds(sec),
      );
    }, growable: false);

    final hourlyResult = _buildHourlyFlow(hourSeconds);
    final topBooks = _buildTopBooks(bookAccMap);

    return ReadingStatsSummary(
      totalDurationSeconds: totalSeconds,
      todayDurationSeconds: todayDurationSeconds,
      weekDurationSeconds: weekDurationSeconds,
      activeDaysCount: activeDaysCount,
      currentStreakDays: currentStreakDays,
      longestStreakDays: longestStreakDays,
      dailyHeatmap: dailyHeatmap,
      hourlyFlow: hourlyResult.buckets,
      peakHour: hourlyResult.peakHour,
      topBooks: topBooks,
    );
  }

  /// 将日期规范化为本地时区零点，避免跨日比较误差
  static DateTime localDayOf(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  /// 使用日历构造增减本地自然日，彻底规避夏令时 23/25 小时偏移问题
  static DateTime addLocalDays(DateTime day, int delta) =>
      DateTime(day.year, day.month, day.day + delta);

  /// 通过 UTC 零点差值精确计算两个本地自然日间隔天数
  static int localDayDifference(DateTime earlier, DateTime later) {
    final utcA = DateTime.utc(earlier.year, earlier.month, earlier.day);
    final utcB = DateTime.utc(later.year, later.month, later.day);
    return utcB.difference(utcA).inDays;
  }

  /// 根据单日有效阅读秒数计算 0..4 五级热力色阶
  static int heatmapLevelForSeconds(int seconds) {
    if (seconds <= 0) return 0;
    if (seconds <= 15 * 60) return 1;
    if (seconds <= 30 * 60) return 2;
    if (seconds <= 60 * 60) return 3;
    return 4;
  }

  /// 统一阅读时长中文格式化（<=0 返回 '0 分钟'，不足 1 分钟显示秒数）
  static String formatDuration(int totalSeconds) {
    if (totalSeconds <= 0) return '0 分钟';
    if (totalSeconds < 60) return '$totalSeconds 秒';
    final totalMin = totalSeconds ~/ 60;
    if (totalMin < 60) return '$totalMin 分钟';
    final hours = totalMin ~/ 60;
    final remMin = totalMin % 60;
    return remMin == 0 ? '$hours 小时' : '$hours 小时 $remMin 分';
  }

  /// 统一紧凑分钟文本（用于图表提示栏与子指标副文）
  static String formatCompactMinutes(int totalSeconds) {
    if (totalSeconds <= 0) return '0 分钟';
    if (totalSeconds < 60) return '$totalSeconds 秒';
    return '${totalSeconds ~/ 60} 分钟';
  }

  static int _computeCurrentStreak({
    required Map<DateTime, int> dailyMap,
    required DateTime today,
    required DateTime yesterday,
  }) {
    DateTime? cursor;
    if ((dailyMap[today] ?? 0) > 0) {
      cursor = today;
    } else if ((dailyMap[yesterday] ?? 0) > 0) {
      cursor = yesterday;
    } else {
      return 0;
    }

    var streak = 0;
    while ((dailyMap[cursor] ?? 0) > 0) {
      streak++;
      cursor = addLocalDays(cursor!, -1);
    }
    return streak;
  }

  static int _computeLongestStreak(Map<DateTime, int> dailyMap) {
    if (dailyMap.isEmpty) return 0;
    final days = dailyMap.keys.toList()..sort();
    var longest = 1;
    var current = 1;
    for (var i = 1; i < days.length; i++) {
      if (localDayDifference(days[i - 1], days[i]) == 1) {
        current++;
        if (current > longest) longest = current;
      } else {
        current = 1;
      }
    }
    return longest;
  }

  static ({List<HourlyFlowBucket> buckets, int? peakHour}) _buildHourlyFlow(
    List<int> hourSeconds,
  ) {
    var maxSec = 0;
    int? peakHour;
    for (var h = 0; h < 24; h++) {
      final sec = hourSeconds[h];
      if (sec > maxSec) {
        maxSec = sec;
        peakHour = h;
      }
    }
    final buckets = List<HourlyFlowBucket>.generate(24, (h) {
      final sec = hourSeconds[h];
      return HourlyFlowBucket(
        hour: h,
        durationSeconds: sec,
        ratio: maxSec > 0 ? sec / maxSec : 0.0,
      );
    }, growable: false);
    return (buckets: buckets, peakHour: peakHour);
  }

  static List<BookReadingRank> _buildTopBooks(
    Map<String, _BookAccumulator> bookMap,
  ) {
    final ranked = bookMap.values
        .map((acc) => acc.toRank())
        .toList(growable: false)
      ..sort((a, b) {
        final bySec = b.totalSeconds.compareTo(a.totalSeconds);
        if (bySec != 0) return bySec;
        final byLast = b.lastReadAtMs.compareTo(a.lastReadAtMs);
        if (byLast != 0) return byLast;
        return a.bookId.compareTo(b.bookId);
      });
    if (ranked.length <= topBooksLimit) return ranked;
    return ranked.sublist(0, topBooksLimit);
  }
}

class _BookAccumulator {
  _BookAccumulator({required this.bookId});

  final String bookId;
  String _title = '';
  String _author = '';
  int _totalSeconds = 0;
  int _lastReadAtMs = 0;
  bool _hasTime = false;

  void add(ReadingSessionSample sample) {
    _totalSeconds += sample.durationSeconds;
    final cleanTitle = sample.bookTitle.trim();
    final cleanAuthor = sample.bookAuthor.trim();

    if (!_hasTime || sample.startedAtMs >= _lastReadAtMs) {
      _lastReadAtMs = sample.startedAtMs;
      _hasTime = true;
      if (cleanTitle.isNotEmpty) _title = cleanTitle;
      if (cleanAuthor.isNotEmpty) _author = cleanAuthor;
    } else {
      if (_title.isEmpty && cleanTitle.isNotEmpty) _title = cleanTitle;
      if (_author.isEmpty && cleanAuthor.isNotEmpty) _author = cleanAuthor;
    }
  }

  BookReadingRank toRank() => BookReadingRank(
        bookId: bookId,
        bookTitle: _title,
        bookAuthor: _author,
        totalSeconds: _totalSeconds,
        lastReadAtMs: _lastReadAtMs,
      );
}
