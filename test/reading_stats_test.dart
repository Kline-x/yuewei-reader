import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/stats/domain/reading_stats_aggregator.dart';
import 'package:yuewei_reader/features/stats/domain/reading_stats_models.dart';
import 'package:yuewei_reader/features/stats/presentation/reading_stats_page.dart';

ReadingSessionSample _sample({
  required String id,
  String title = '测试书籍',
  String author = '作者',
  required DateTime at,
  required int sec,
}) {
  return ReadingSessionSample(
    bookId: id,
    bookTitle: title,
    bookAuthor: author,
    startedAtMs: at.millisecondsSinceEpoch,
    durationSeconds: sec,
  );
}

void main() {
  group('ReadingStatsAggregator 核心聚合算法测试', () {
    test('空样本与零/负时长脏样本过滤：全零汇总且生成 90 天与 24 小时完整容器', () {
      final now = DateTime(2026, 11, 27, 14, 30);
      final summary = ReadingStatsAggregator.aggregate([
        _sample(id: 'b0', at: now, sec: 0),
        _sample(id: 'b1', at: now, sec: -120),
      ], now: now);

      expect(summary.totalDurationSeconds, 0);
      expect(summary.todayDurationSeconds, 0);
      expect(summary.weekDurationSeconds, 0);
      expect(summary.activeDaysCount, 0);
      expect(summary.currentStreakDays, 0);
      expect(summary.longestStreakDays, 0);
      expect(summary.peakHour, isNull);
      expect(summary.topBooks, isEmpty);
      expect(summary.dailyHeatmap.length, 90);
      expect(summary.dailyHeatmap.every((c) => c.level == 0), isTrue);
      expect(summary.dailyHeatmap.last.date, DateTime(2026, 11, 27));
      expect(summary.hourlyFlow.length, 24);
      expect(summary.hourlyFlow.every((b) => b.ratio == 0.0), isTrue);
    });

    test('连续打卡边界：今日已读、今日未读保留昨日、断签归零与跨年跨闰月', () {
      final now = DateTime(2026, 1, 2, 18, 0);
      final crossYearSamples = [
        _sample(id: 'a', at: DateTime(2024, 2, 28, 9), sec: 600),
        _sample(id: 'a', at: DateTime(2024, 2, 29, 9), sec: 600),
        _sample(id: 'a', at: DateTime(2024, 3, 1, 9), sec: 600),
        _sample(id: 'a', at: DateTime(2025, 12, 30, 21), sec: 900),
        _sample(id: 'a', at: DateTime(2025, 12, 31, 22), sec: 900),
        _sample(id: 'a', at: DateTime(2026, 1, 1, 10), sec: 900),
        _sample(id: 'a', at: DateTime(2026, 1, 2, 10), sec: 1200),
      ];
      final s1 = ReadingStatsAggregator.aggregate(crossYearSamples, now: now);
      expect(s1.currentStreakDays, 4);
      expect(s1.longestStreakDays, 4);
      expect(s1.activeDaysCount, 7);

      // 今日暂未读但昨日有连续 3 天记录 -> 保留昨日连续天数
      final yesterdaySamples = [
        _sample(id: 'a', at: DateTime(2025, 12, 30, 20), sec: 500),
        _sample(id: 'a', at: DateTime(2025, 12, 31, 20), sec: 500),
        _sample(id: 'a', at: DateTime(2026, 1, 1, 20), sec: 500),
      ];
      final s2 = ReadingStatsAggregator.aggregate(yesterdaySamples, now: now);
      expect(s2.todayDurationSeconds, 0);
      expect(s2.currentStreakDays, 3);
      expect(s2.longestStreakDays, 3);

      // 昨日与今日均未读 -> 当前连读归零，历史最长保留
      final brokenSamples = [
        _sample(id: 'a', at: DateTime(2025, 12, 29, 20), sec: 500),
        _sample(id: 'a', at: DateTime(2025, 12, 30, 20), sec: 500),
        _sample(id: 'a', at: DateTime(2025, 12, 31, 20), sec: 500),
      ];
      final s3 = ReadingStatsAggregator.aggregate(brokenSamples, now: now);
      expect(s3.currentStreakDays, 0);
      expect(s3.longestStreakDays, 3);
    });

    test('90 天热力色阶、24 小时峰值分布与今日/本周汇总验证', () {
      final now = DateTime(2026, 11, 27, 23, 0);
      final samples = [
        _sample(id: 'b1', at: DateTime(2026, 8, 1, 8), sec: 5000), // >90天外
        _sample(id: 'b1', at: DateTime(2026, 11, 24, 21, 10), sec: 300), // 1级
        _sample(id: 'b1', at: DateTime(2026, 11, 25, 21, 30), sec: 1500), // 2级
        _sample(id: 'b1', at: DateTime(2026, 11, 26, 9, 15), sec: 2400), // 3级
        _sample(id: 'b1', at: DateTime(2026, 11, 27, 21, 45), sec: 4200), // 4级
      ];

      final summary = ReadingStatsAggregator.aggregate(samples, now: now);
      expect(summary.totalDurationSeconds, 13400);
      expect(summary.todayDurationSeconds, 4200);
      expect(summary.weekDurationSeconds, 8400);
      expect(summary.activeDaysCount, 5);
      expect(summary.dailyHeatmap.length, 90);
      expect(summary.dailyHeatmap[86].level, 1);
      expect(summary.dailyHeatmap[87].level, 2);
      expect(summary.dailyHeatmap[88].level, 3);
      expect(summary.dailyHeatmap[89].level, 4);
      expect(summary.peakHour, 21);
      expect(summary.hourlyFlow[21].durationSeconds, 6000);
      expect(summary.hourlyFlow[21].ratio, 1.0);
      expect(summary.hourlyFlow[9].durationSeconds, 2400);
      expect(summary.hourlyFlow[9].ratio, closeTo(0.4, 1e-9));
    });

    test('单书阅读时长 Top 10 合并、排序与裁剪验证', () {
      final now = DateTime(2026, 11, 27, 12, 0);
      final samples = <ReadingSessionSample>[
        for (var i = 1; i <= 12; i++)
          _sample(
            id: 'book_$i',
            title: '第$i本藏书',
            author: '作者$i',
            at: now.subtract(Duration(hours: i)),
            sec: i * 120,
          ),
        _sample(id: 'book_1', title: '第1本藏书', author: '作者1', at: now, sec: 3000),
      ];

      final summary = ReadingStatsAggregator.aggregate(samples, now: now);
      expect(summary.topBooks.length, 10);
      expect(summary.topBooks.first.bookId, 'book_1');
      expect(summary.topBooks.first.totalSeconds, 3120);
      expect(summary.topBooks[1].bookId, 'book_12');
      expect(summary.topBooks.last.bookId, 'book_4');
      expect(summary.topBooks.any((b) => b.bookId == 'book_2'), isFalse);
      expect(summary.topBooks.any((b) => b.bookId == 'book_3'), isFalse);
    });
  });

  group('ReadingStatsPage 组件与交互渲染测试', () {
    testWidgets('空态及暗黑极夜主题渲染无异常，滚动展示空榜单引导', (tester) async {
      final fixedNow = DateTime(2026, 11, 27, 20, 0);
      await tester.pumpWidget(
        MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.auroraInk, isDark: true)
              .toThemeData(),
          home: ReadingStatsPage(
            loadSamples: () async => const <ReadingSessionSample>[],
            nowProvider: () => fixedNow,
            hasTtsCapsule: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('心流阅读洞察'), findsOneWidget);
      expect(find.text('累计总时长'), findsOneWidget);
      expect(find.text('0 分钟'), findsOneWidget);
      expect(find.text('近 90 天心流热力'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(find.text('24 小时心流时段'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.text('尚无单书阅读榜单'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('错误态重试恢复与 initialSummary 直显测试', (tester) async {
      var fail = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.twilightAmber, isDark: false)
              .toThemeData(),
          home: ReadingStatsPage(
            loadSamples: () async {
              if (fail) throw StateError('db error');
              return [
                _sample(
                    id: 'b1',
                    title: '三体',
                    at: DateTime(2026, 11, 27, 10),
                    sec: 1800),
              ];
            },
            nowProvider: () => DateTime(2026, 11, 27, 12),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('统计数据读取失败'), findsOneWidget);

      fail = false;
      await tester.tap(find.text('重新加载'));
      await tester.pumpAndSettle();
      expect(find.text('30 分钟'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 验证 initialSummary 首帧直显（不依赖 loadSamples 完成即可立即呈现）
      final presetSummary = ReadingStatsAggregator.aggregate([
        _sample(
            id: 'preset',
            title: '预设书目',
            at: DateTime(2026, 11, 27, 8),
            sec: 3600),
      ], now: DateTime(2026, 11, 27, 12));
      await tester.pumpWidget(
        MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.violetOrchid, isDark: true)
              .toThemeData(),
          home: ReadingStatsPage(
            loadSamples: () async => const <ReadingSessionSample>[],
            initialSummary: presetSummary,
            nowProvider: () => DateTime(2026, 11, 27, 12),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('1 小时'), findsOneWidget);
      expect(find.text('黄金时段 08:00', skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('丰富样本态：点击热力格子、点击时段柱条与刷新流联动无溢出', (tester) async {
      final fixedNow = DateTime(2026, 11, 27, 21, 30);
      final refreshController = StreamController<void>();
      addTearDown(refreshController.close);

      final currentSamplesBase = [
        _sample(
          id: 'b_top',
          title: '雪中悍刀行',
          author: '烽火戏诸侯',
          at: fixedNow,
          sec: 2700, // 今日 21 点阅读 45 分钟
        ),
        for (var i = 1; i <= 10; i++)
          _sample(
            id: 'extra_$i',
            title: '榜单书$i',
            at: DateTime(2026, 11, 27 - i, i.isEven ? 10 : 14, 0),
            sec: (11 - i) * 60,
          ),
      ];
      var currentSamples = currentSamplesBase;

      await tester.pumpWidget(
        MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false)
              .toThemeData(),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 780)),
            child: ReadingStatsPage(
              loadSamples: () async => currentSamples,
              refreshSignal: refreshController.stream,
              nowProvider: () => fixedNow,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('1 小时 40 分'), findsOneWidget);
      expect(find.text('今日 · '), findsOneWidget);
      expect(find.text('0分'), findsOneWidget);
      expect(find.text('60分+'), findsOneWidget);
      for (final w in ['周一', '周二', '周三', '周四', '周五', '周六', '周日']) {
        expect(find.text(w), findsOneWidget);
      }

      // 切换上个月胶囊再切回 11 月，验证日期展示精准切换
      await tester.tap(find.byKey(const Key('reading_heatmap_month_10')));
      await tester.pump();
      expect(find.byKey(const Key('reading_heatmap_day_2026_10_15')), findsOneWidget);
      await tester.tap(find.byKey(const Key('reading_heatmap_month_11')));
      await tester.pump();

      // 点击昨日 2026-11-26 再点回今日 2026-11-27
      await tester.tap(find.byKey(const Key('reading_heatmap_day_2026_11_26')));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('reading_heatmap_selected_info')),
          matching: find.text('2026-11-26 · 10 分钟'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('reading_heatmap_day_2026_11_27')));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('reading_heatmap_selected_info')),
          matching: find.text('2026-11-27 · 45 分钟'),
        ),
        findsOneWidget,
      );

      // 点击 24 小时图表中的 21:00 柱条
      final chartFinder = find.byKey(const Key('reading_hourly_canvas'), skipOffstage: false);
      await tester.ensureVisible(chartFinder);
      await tester.pumpAndSettle();
      expect(find.text('黄金时段 21:00'), findsOneWidget);
      final chartRect = tester.getRect(chartFinder);
      await tester.tapAt(
          Offset(chartRect.left + (chartRect.width / 24.0) * 21.5, chartRect.center.dy));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('reading_hourly_selected_info')),
          matching: find.text('21:00 - 21:59 · 累计 45 分钟'),
        ),
        findsOneWidget,
      );

      // 滚动验证榜单第 1 名存在且第 11 本已被 Top 10 裁剪
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('雪中悍刀行'), findsOneWidget);
      expect(find.text('榜单书10'), findsNothing);

      // 触发 refreshSignal 静默刷新并回到顶部验证总时长增长至 1 小时 55 分
      currentSamples = [
        ...currentSamples,
        _sample(id: 'b_top', title: '雪中悍刀行', at: fixedNow, sec: 900),
      ];
      refreshController.add(null);
      await tester.pumpAndSettle();
      tester.state<ScrollableState>(find.byType(Scrollable)).position.jumpTo(0.0);
      await tester.pumpAndSettle();
      expect(find.text('1 小时 55 分'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
