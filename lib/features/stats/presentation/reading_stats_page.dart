import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../../design_system/components/ambient_background.dart';
import '../../../design_system/components/empty_error_view.dart';
import '../../../design_system/components/soft_card.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/reading_stats_aggregator.dart';
import '../domain/reading_stats_models.dart';
import 'reading_heatmap_widget.dart';
import 'reading_hourly_chart.dart';

/// 阅微心流阅读统计与洞察中心（通过 loadSamples 解耦数据库，适配明/暗双主题与底部净空）
class ReadingStatsPage extends StatefulWidget {
  const ReadingStatsPage({
    super.key,
    required this.loadSamples,
    this.refreshSignal,
    this.initialSummary,
    this.nowProvider,
    this.hasTtsCapsule = false,
    this.onOpenBook,
    this.onOpenAllNotes,
  });

  final Future<List<ReadingSessionSample>> Function() loadSamples;
  final Stream<void>? refreshSignal;
  final ReadingStatsSummary? initialSummary;
  final DateTime Function()? nowProvider;
  final bool hasTtsCapsule;
  final ValueChanged<BookReadingRank>? onOpenBook;
  final VoidCallback? onOpenAllNotes;

  @override
  State<ReadingStatsPage> createState() => _ReadingStatsPageState();
}

class _ReadingStatsPageState extends State<ReadingStatsPage> {
  ReadingStatsSummary? _summary;
  bool _loading = false;
  Object? _error;
  StreamSubscription<void>? _refreshSub;
  var _loadEpoch = 0;

  @override
  void initState() {
    super.initState();
    _summary = widget.initialSummary;
    _bindRefresh();
    if (_summary == null) unawaited(_reload());
  }

  @override
  void didUpdateWidget(covariant ReadingStatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _refreshSub?.cancel();
      _bindRefresh();
    }
    if (oldWidget.initialSummary != widget.initialSummary && widget.initialSummary != null) {
      _summary = widget.initialSummary;
      _error = null;
    } else if (oldWidget.loadSamples != widget.loadSamples && widget.initialSummary == null) {
      unawaited(_reload());
    }
  }

  @override
  void dispose() {
    _loadEpoch++;
    _refreshSub?.cancel();
    _refreshSub = null;
    super.dispose();
  }

  void _bindRefresh() {
    _refreshSub = widget.refreshSignal?.listen((_) {
      if (mounted) unawaited(_reload(silent: true));
    });
  }

  Future<void> _reload({bool silent = false}) async {
    final epoch = ++_loadEpoch;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final samples = await widget.loadSamples();
      final summary = ReadingStatsAggregator.aggregate(
        samples,
        now: widget.nowProvider?.call(),
      );
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _summary = summary;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _loading = false;
        if (_summary == null) _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: AmbientBackground(
        child: SafeArea(
          bottom: false,
          child: Column(children: [_buildTopBar(tokens), Expanded(child: _buildBody(tokens))]),
        ),
      ),
    );
  }

  Widget _buildTopBar(SoftTokens tokens) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8.0, 8.0, 12.0, 6.0),
      child: Row(children: [
        IconButton(
          constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: Icon(Icons.arrow_back_ios_new_rounded, size: 19.0, color: tokens.textPrimary),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('READING FLOW', style: SoftTypography.eyebrow.copyWith(color: tokens.accent)),
            Text('心流阅读洞察',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SoftTypography.sectionTitle.copyWith(color: tokens.textPrimary, fontSize: 18.0)),
          ]),
        ),
        if (widget.onOpenAllNotes != null)
          TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0)),
            onPressed: widget.onOpenAllNotes,
            icon: Icon(Icons.bookmarks_outlined, size: 17.0, color: tokens.accent),
            label: Text('全部笔记', style: SoftTypography.caption.copyWith(color: tokens.accent)),
          ),
        IconButton(
          constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
          tooltip: '刷新统计',
          onPressed: _loading ? null : () => _reload(),
          icon: _loading
              ? SizedBox(width: 18.0, height: 18.0, child: CircularProgressIndicator(strokeWidth: 2.0, valueColor: AlwaysStoppedAnimation<Color>(tokens.accent)))
              : Icon(Icons.refresh_rounded, size: 21.0, color: tokens.textSecondary),
        ),
      ]),
    );
  }

  Widget _buildBody(SoftTokens tokens) {
    if (_summary == null && _loading) {
      return Center(child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation<Color>(tokens.accent)));
    }
    if (_summary == null && _error != null) {
      return EmptyErrorView(
        icon: Icons.insights_outlined,
        title: '统计数据读取失败',
        description: '暂时无法汇总阅读记录，请稍后重试。',
        actionLabel: '重新加载',
        onAction: () => _reload(),
      );
    }
    final summary = _summary ?? ReadingStatsSummary.empty(now: widget.nowProvider?.call());
    final bottomPad = SoftSpacing.bottomClearance(hasTtsCapsule: widget.hasTtsCapsule);

    return RefreshIndicator(
      color: tokens.accent,
      backgroundColor: tokens.card,
      onRefresh: _reload,
      child: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(600.0),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.sm, SoftSpacing.xl, bottomPad),
        children: [
          _buildOverviewGrid(tokens, summary),
          const SizedBox(height: SoftSpacing.lg),
          SoftCard(padding: const EdgeInsets.all(SoftSpacing.lg), child: ReadingHeatmapWidget(cells: summary.dailyHeatmap)),
          const SizedBox(height: SoftSpacing.lg),
          SoftCard(
              padding: const EdgeInsets.all(SoftSpacing.lg),
              child: ReadingHourlyChart(buckets: summary.hourlyFlow, peakHour: summary.peakHour)),
          const SizedBox(height: SoftSpacing.xl),
          Text('藏书心流榜 · TOP 10', style: SoftTypography.eyebrow.copyWith(color: tokens.textSecondary)),
          const SizedBox(height: SoftSpacing.sm),
          _buildTopBooksSection(tokens, summary.topBooks),
        ],
      ),
    );
  }

  Widget _buildOverviewGrid(SoftTokens tokens, ReadingStatsSummary s) {
    final streakSub = s.todayDurationSeconds > 0
        ? '今日已打卡保持中'
        : (s.currentStreakDays > 0 ? '昨日连续中 · 今日待读' : '今日开启阅读打卡');
    final todayText = ReadingStatsAggregator.formatCompactMinutes(s.todayDurationSeconds);
    final weekText = ReadingStatsAggregator.formatCompactMinutes(s.weekDurationSeconds);

    Widget card(IconData icon, String label, String value, String sub) => Expanded(
          child: SoftCard(
            padding: const EdgeInsets.all(SoftSpacing.md),
            radius: SoftRadius.subCard,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, size: 15.0, color: tokens.accent),
                const SizedBox(width: 5.0),
                Expanded(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SoftTypography.micro.copyWith(color: tokens.textSecondary)),
                ),
              ]),
              const SizedBox(height: SoftSpacing.sm),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value,
                    maxLines: 1,
                    style: SoftTypography.sectionTitle
                        .copyWith(color: tokens.textPrimary, fontSize: 19.0, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: SoftSpacing.xs),
              Text(sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: SoftTypography.micro.copyWith(color: tokens.textTertiary, fontWeight: FontWeight.w500)),
            ]),
          ),
        );

    Widget row(Widget a, Widget b) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(width: SoftSpacing.md), b]));

    return Column(children: [
      row(
        card(Icons.hourglass_bottom_rounded, '累计总时长',
            ReadingStatsAggregator.formatDuration(s.totalDurationSeconds), '今日 $todayText · 本周 $weekText'),
        card(Icons.local_fire_department_rounded, '连续打卡', '${s.currentStreakDays} 天', streakSub),
      ),
      const SizedBox(height: SoftSpacing.md),
      row(
        card(Icons.emoji_events_outlined, '历史最长连续', '${s.longestStreakDays} 天', '个人最高专注连读纪录'),
        card(Icons.event_available_rounded, '活跃阅读天数', '${s.activeDaysCount} 天', '累计有阅读记录的自然日'),
      ),
    ]);
  }

  Widget _buildTopBooksSection(SoftTokens tokens, List<BookReadingRank> books) {
    if (books.isEmpty) {
      return SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.xl, vertical: SoftSpacing.xxl),
        child: Column(children: [
          Container(
            width: 50.0,
            height: 50.0,
            decoration: BoxDecoration(color: tokens.accentSoft, shape: BoxShape.circle),
            child: Icon(Icons.menu_book_rounded, size: 24.0, color: tokens.accent),
          ),
          const SizedBox(height: SoftSpacing.md),
          Text('尚无单书阅读榜单', style: SoftTypography.cardTitle.copyWith(color: tokens.textPrimary)),
          const SizedBox(height: SoftSpacing.xs),
          Text('打开任意藏书沉浸阅读或听书后，心流时长将自动汇聚成你的专属书单。',
              textAlign: TextAlign.center, style: SoftTypography.caption.copyWith(color: tokens.textSecondary)),
        ]),
      );
    }
    final maxSec = books.first.totalSeconds > 0 ? books.first.totalSeconds : 1;
    return SoftCard(
      padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.lg, vertical: SoftSpacing.sm),
      child: Column(children: [
        for (var i = 0; i < books.length; i++) ...[
          _buildTopBookRow(tokens, i + 1, books[i], maxSec),
          if (i < books.length - 1) Divider(height: 1.0, color: tokens.borderSubtle),
        ],
      ]),
    );
  }

  Widget _buildTopBookRow(SoftTokens tokens, int rank, BookReadingRank book, int maxSeconds) {
    final isTop3 = rank <= 3;
    final ratio = (book.totalSeconds / maxSeconds).clamp(0.06, 1.0);
    final title = book.bookTitle.trim().isNotEmpty ? book.bookTitle.trim() : '未命名藏书';
    final barColor = isTop3 ? tokens.accent : Color.lerp(tokens.surface, tokens.accent, 0.5)!;

    return InkWell(
      onTap: widget.onOpenBook == null ? null : () => widget.onOpenBook!(book),
      borderRadius: BorderRadius.circular(SoftRadius.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: SoftSpacing.md),
        child: Column(children: [
          Row(children: [
            Container(
              width: 24.0,
              height: 24.0,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: isTop3 ? tokens.accent : tokens.surface, borderRadius: BorderRadius.circular(8.0)),
              child: Text('$rank',
                  style: SoftTypography.micro.copyWith(
                      color: isTop3 ? tokens.onAccent : tokens.textSecondary, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: SoftSpacing.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SoftTypography.cardTitle.copyWith(color: tokens.textPrimary, fontSize: 14.0)),
                if (book.bookAuthor.trim().isNotEmpty)
                  Text(book.bookAuthor.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SoftTypography.micro.copyWith(color: tokens.textTertiary, fontWeight: FontWeight.w500)),
              ]),
            ),
            const SizedBox(width: SoftSpacing.sm),
            Text(ReadingStatsAggregator.formatDuration(book.totalSeconds),
                style: SoftTypography.caption
                    .copyWith(color: isTop3 ? tokens.accent : tokens.textSecondary, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: SoftSpacing.sm),
          LinearProgressIndicator(
            value: ratio,
            minHeight: 4.0,
            borderRadius: BorderRadius.circular(SoftRadius.pill),
            backgroundColor: tokens.surface,
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ]),
      ),
    );
  }
}
