import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/chapter_gap_detector.dart';
import '../domain/chapter_gap_supplement_planner.dart';
import '../engine/page_models.dart';

/// 补全章节精巧角标（「补」胶囊，供目录抽屉与书籍详情页统一复用）
class ChapterSupplementBadge extends StatelessWidget {
  const ChapterSupplementBadge({super.key, required this.chapter});

  final Chapter chapter;

  @override
  Widget build(BuildContext context) {
    if (!ChapterGapSupplementPlanner.isSupplementChapter(chapter)) {
      return const SizedBox.shrink();
    }
    final tokens = SoftTokens.of(context);
    return Container(
      margin: const EdgeInsets.only(right: 6.0),
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(5.0),
        border: Border.all(
          color: tokens.accent.withValues(alpha: 0.35),
          width: 0.7,
        ),
      ),
      child: Text(
        '补',
        style: SoftTypography.micro.copyWith(
          color: tokens.accent,
          fontSize: 10.0,
          fontWeight: FontWeight.w700,
          height: 1.15,
        ),
      ),
    );
  }
}

/// 目录缺章智能检测横幅（复用于阅读器目录抽屉与书籍详情页）
class CatalogGapBanner extends StatelessWidget {
  const CatalogGapBanner({
    super.key,
    required this.report,
    required this.running,
    required this.progressText,
    required this.onSupplement,
    this.margin = const EdgeInsets.fromLTRB(
      SoftSpacing.lg,
      0.0,
      SoftSpacing.lg,
      SoftSpacing.sm,
    ),
  });

  final ChapterGapReport report;
  final bool running;
  final String progressText;
  final VoidCallback onSupplement;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    if (!report.hasGaps && !running) return const SizedBox.shrink();
    final tokens = SoftTokens.of(context);
    final preview = report.formatPreview(maxSegments: 3, includeUnit: true);
    final headline = running
        ? (progressText.isNotEmpty ? progressText : '正在查找其他书源补全缺失章节…')
        : '检测到缺失 ${report.totalMissingCount} ${report.primaryUnit}';
    final subline = running
        ? '仅补齐缺失空洞，原有主源章节不受影响'
        : (preview.isNotEmpty
            ? '缺第 $preview · 可从其他书源无缝补齐'
            : '可自动从其他可用书源补齐缺章');

    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(
        horizontal: SoftSpacing.md,
        vertical: 10.0,
      ),
      decoration: BoxDecoration(
        color: tokens.accentSoft.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14.0),
        border: Border.all(
          color: tokens.accent.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_fix_high_rounded,
                size: 18.0,
                color: tokens.accent,
              ),
              const SizedBox(width: 8.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SoftTypography.caption.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2.0),
                    Text(
                      subline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SoftTypography.micro.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8.0),
              if (running)
                SizedBox(
                  width: 18.0,
                  height: 18.0,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.0,
                    color: tokens.accent,
                  ),
                )
              else
                Material(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(SoftRadius.pill),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(SoftRadius.pill),
                    onTap: onSupplement,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12.0,
                        vertical: 6.0,
                      ),
                      child: Text(
                        '一键补全',
                        style: SoftTypography.micro.copyWith(
                          color: tokens.onAccent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (running) ...[
            const SizedBox(height: 8.0),
            ClipRRect(
              borderRadius: BorderRadius.circular(2.0),
              child: LinearProgressIndicator(
                minHeight: 2.5,
                color: tokens.accent,
                backgroundColor: tokens.accent.withValues(alpha: 0.16),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 阅读器菜单展开时的邻近缺章断层轻提示浮条（仅浮于顶栏下方，零遮挡沉浸阅读）
class ReaderGapMenuBanner extends StatelessWidget {
  const ReaderGapMenuBanner({
    super.key,
    required this.paper,
    required this.topSafe,
    required this.report,
    required this.nearbyGap,
    required this.isAfterGap,
    required this.running,
    required this.progressText,
    required this.onSupplement,
    required this.onDismiss,
  });

  final ReaderPaperTheme paper;
  final double topSafe;
  final ChapterGapReport report;
  final ChapterGap nearbyGap;
  final bool isAfterGap;
  final bool running;
  final String progressText;
  final VoidCallback onSupplement;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final range = nearbyGap.formatRange();
    final title = running
        ? (progressText.isNotEmpty ? progressText : '正在多源补全缺章…')
        : (isAfterGap
            ? '前文跳过了第 $range ${report.primaryUnit}'
            : '下一章将跳过第 $range ${report.primaryUnit}');
    final subtitle = running
        ? '补全后保留当前页与主源正文'
        : '全书共缺 ${report.totalMissingCount} ${report.primaryUnit} · 支持其他书源无感补全';
    final onAccent = paper.isDark ? const Color(0xFF062119) : Colors.white;

    return Positioned(
      top: topSafe + 64.0,
      left: 14.0,
      right: 14.0,
      child: Material(
        color: paper.menuBg,
        elevation: 4.0,
        shadowColor: const Color(0x22000000),
        borderRadius: BorderRadius.circular(14.0),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12.0, 9.0, 6.0, 9.0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14.0),
            border: Border.all(
              color: paper.accent.withValues(alpha: 0.32),
              width: 0.9,
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.auto_fix_high_rounded, size: 17.0, color: paper.accent),
              const SizedBox(width: 8.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SoftTypography.caption.copyWith(
                        color: paper.textColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SoftTypography.micro.copyWith(
                        color: paper.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6.0),
              if (running)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10.0),
                  child: SizedBox(
                    width: 16.0,
                    height: 16.0,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.0,
                      color: paper.accent,
                    ),
                  ),
                )
              else ...[
                InkWell(
                  borderRadius: BorderRadius.circular(SoftRadius.pill),
                  onTap: onSupplement,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10.0,
                      vertical: 5.0,
                    ),
                    decoration: BoxDecoration(
                      color: paper.accent,
                      borderRadius: BorderRadius.circular(SoftRadius.pill),
                    ),
                    child: Text(
                      '一键补全',
                      style: SoftTypography.micro.copyWith(
                        color: onAccent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '暂不提示',
                  constraints: const BoxConstraints(minWidth: 32.0, minHeight: 32.0),
                  padding: EdgeInsets.zero,
                  onPressed: onDismiss,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16.0,
                    color: paper.secondaryText,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
