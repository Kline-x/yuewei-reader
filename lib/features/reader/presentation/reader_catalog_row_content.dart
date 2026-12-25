import 'package:flutter/material.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/catalog_search_helper.dart';
import 'reader_catalog_gap_banner.dart';

/// 托管动态副标题 [ValueNotifier] 生命周期的底部抽屉包装壳，
/// 确保副标题通知器严格存活至抽屉退场动画完全结束、子树 unmount 后才释放，杜绝 used-after-disposed 崩溃。
class DynamicCatalogSheetHost extends StatefulWidget {
  const DynamicCatalogSheetHost({
    super.key,
    required this.initialSubtitle,
    required this.title,
    required this.headerIcon,
    required this.maxHeightFactor,
    required this.bodyBuilder,
  });

  final String initialSubtitle;
  final String title;
  final IconData headerIcon;
  final double maxHeightFactor;
  final Widget Function(BuildContext context, ValueNotifier<String> subtitle)
      bodyBuilder;

  @override
  State<DynamicCatalogSheetHost> createState() =>
      _DynamicCatalogSheetHostState();
}

class _DynamicCatalogSheetHostState extends State<DynamicCatalogSheetHost> {
  late final ValueNotifier<String> _subtitle =
      ValueNotifier<String>(widget.initialSubtitle);

  @override
  void dispose() {
    _subtitle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SoftBottomSheet(
      title: widget.title,
      subtitleListenable: _subtitle,
      headerIcon: widget.headerIcon,
      maxHeightFactor: widget.maxHeightFactor,
      child: widget.bodyBuilder(context, _subtitle),
    );
  }
}

/// 目录抽屉单行序号徽标与关键词高亮标题组件（拆分自 reader_catalog_sheet.dart 严守 ≤ 350 行）
class CatalogChapterRowContent extends StatelessWidget {
  const CatalogChapterRowContent({
    super.key,
    required this.match,
    required this.isCurrent,
  });

  final CatalogSearchMatch match;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final highlightOrder = match.matchedByOrder;
    final title = match.chapter.title;
    final baseStyle = SoftTypography.body.copyWith(
      color: isCurrent ? tokens.accent : tokens.textPrimary,
      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w400,
    );
    final span = match.titleHighlight;
    final hasSpan = span != null &&
        span.start >= 0 &&
        span.end > span.start &&
        span.end <= title.length;

    return Row(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 28.0),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
            decoration: highlightOrder
                ? BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(6.0),
                    border: Border.all(
                      color: tokens.accent.withValues(alpha: 0.45),
                      width: 0.8,
                    ),
                  )
                : null,
            child: Text(
              '${match.displayOrder}',
              textAlign: TextAlign.center,
              maxLines: 1,
              softWrap: false,
              style: SoftTypography.micro.copyWith(
                color: highlightOrder || isCurrent
                    ? tokens.accent
                    : tokens.textTertiary,
                fontWeight: highlightOrder || isCurrent
                    ? FontWeight.w700
                    : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10.0),
        Expanded(
          child: hasSpan
              ? Text.rich(
                  TextSpan(
                    style: baseStyle,
                    children: [
                      if (span.start > 0)
                        TextSpan(text: title.substring(0, span.start)),
                      TextSpan(
                        text: title.substring(span.start, span.end),
                        style: baseStyle.copyWith(
                          color: tokens.accent,
                          backgroundColor: tokens.accentSoft,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (span.end < title.length)
                        TextSpan(text: title.substring(span.end)),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              : Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: baseStyle,
                ),
        ),
      ],
    );
  }
}

/// 目录抽屉整行封装（含在读高亮、补全角标、缓存状态与分隔线）
class CatalogChapterRow extends StatelessWidget {
  const CatalogChapterRow({
    super.key,
    required this.match,
    required this.isCurrent,
    required this.rowExtent,
    required this.showDivider,
    required this.onTap,
  });

  final CatalogSearchMatch match;
  final bool isCurrent;
  final double rowExtent;
  final bool showDivider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final ch = match.chapter;
    return SizedBox(
      height: rowExtent,
      child: Material(
        color: isCurrent ? tokens.accentSoft : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Column(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.xl),
                child: Row(children: [
                  Expanded(child: CatalogChapterRowContent(match: match, isCurrent: isCurrent)),
                  const SizedBox(width: 8.0),
                  ChapterSupplementBadge(chapter: ch),
                  if (isCurrent)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0),
                      decoration: BoxDecoration(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(SoftRadius.pill),
                      ),
                      child: Text(
                        '在读',
                        style: SoftTypography.micro.copyWith(
                          color: tokens.onAccent,
                          fontSize: 10.0,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  else if (ch.isCached)
                    Icon(Icons.offline_pin_rounded, size: 16.0, color: tokens.textTertiary),
                ]),
              ),
            ),
            if (showDivider)
              Divider(
                height: 1.0,
                thickness: 1.0,
                indent: 20.0,
                endIndent: 20.0,
                color: tokens.borderSubtle,
              ),
          ]),
        ),
      ),
    );
  }
}
