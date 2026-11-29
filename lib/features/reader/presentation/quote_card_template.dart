import 'package:flutter/material.dart';
import '../../../design_system/tokens/soft_metrics.dart';

/// 书摘分享卡片 4 套静谧纸感意境模板（严格保障明暗对比度）
enum QuoteCardTemplate {
  xuanPaper(
    label: '宣纸墨韵',
    isDark: false,
    bgStart: Color(0xFFF6F3EB),
    bgEnd: Color(0xFFECE6D8),
    cardBg: Color(0xFFFBF9F4),
    textColor: Color(0xFF1F2421),
    secondaryText: Color(0xFF66706A),
    accentColor: Color(0xFF236B58),
    borderColor: Color(0xFFDAD3C3),
    noteBg: Color(0xFFF2EFE6),
  ),
  twilightAmber(
    label: '暮色暖珀',
    isDark: false,
    bgStart: Color(0xFFF5E7D2),
    bgEnd: Color(0xFFEAD4B4),
    cardBg: Color(0xFFFAF2E4),
    textColor: Color(0xFF322518),
    secondaryText: Color(0xFF7A634B),
    accentColor: Color(0xFFB35D15),
    borderColor: Color(0xFFDCC3A1),
    noteBg: Color(0xFFF2E5CE),
  ),
  mossGreen(
    label: '林间青苔',
    isDark: false,
    bgStart: Color(0xFFE3EFE5),
    bgEnd: Color(0xFFD1E3D6),
    cardBg: Color(0xFFF3F8F4),
    textColor: Color(0xFF1A2920),
    secondaryText: Color(0xFF566E5F),
    accentColor: Color(0xFF287359),
    borderColor: Color(0xFFBDD4C3),
    noteBg: Color(0xFFE8F2EA),
  ),
  auroraNight(
    label: '极夜星芒',
    isDark: true,
    bgStart: Color(0xFF101620),
    bgEnd: Color(0xFF1A2433),
    cardBg: Color(0xFF161F2D),
    textColor: Color(0xFFE3ECF7),
    secondaryText: Color(0xFF8FA2B8),
    accentColor: Color(0xFF4CD6AC),
    borderColor: Color(0xFF2C3B50),
    noteBg: Color(0xFF1E293A),
  );

  const QuoteCardTemplate({
    required this.label,
    required this.isDark,
    required this.bgStart,
    required this.bgEnd,
    required this.cardBg,
    required this.textColor,
    required this.secondaryText,
    required this.accentColor,
    required this.borderColor,
    required this.noteBg,
  });

  final String label;
  final bool isDark;
  final Color bgStart;
  final Color bgEnd;
  final Color cardBg;
  final Color textColor;
  final Color secondaryText;
  final Color accentColor;
  final Color borderColor;
  final Color noteBg;
}

/// 生成安全书摘图导出文件名：<安全书名>_书摘_YYYYMMDD.png
String buildQuoteCardFileName(String bookTitle, {DateTime? now}) {
  final dt = now ?? DateTime.now();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final clean = bookTitle.replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_').trim();
  final safeTitle = clean.isEmpty ? '阅微' : clean;
  return '${safeTitle}_书摘_$y$m$d.png';
}

/// 精美书摘分享画布组件（支持继承阅读自定义字体、批注显隐与日期水印）
class QuoteCardCanvas extends StatelessWidget {
  const QuoteCardCanvas({
    super.key,
    required this.template,
    required this.quote,
    this.note = '',
    this.bookTitle = '',
    this.bookAuthor = '',
    this.fontFamily,
    this.showNote = true,
    this.showDateWatermark = true,
    this.date,
  });

  final QuoteCardTemplate template;
  final String quote;
  final String note;
  final String bookTitle;
  final String bookAuthor;
  final String? fontFamily;
  final bool showNote;
  final bool showDateWatermark;
  final DateTime? date;

  static String formatCardDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y.$m.$d';
  }

  @override
  Widget build(BuildContext context) {
    final cleanFamily =
        (fontFamily != null && fontFamily!.trim().isNotEmpty) ? fontFamily!.trim() : null;
    final cleanQuote = quote.trim().isEmpty ? '（空白书摘）' : quote.trim();
    final cleanNote = note.trim();
    final hasNote = showNote && cleanNote.isNotEmpty;
    final cleanTitle = bookTitle.trim().isEmpty ? '阅微书摘' : bookTitle.trim();
    final cleanAuthor = bookAuthor.trim();
    final dateStr = formatCardDate(date ?? DateTime.now());

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [template.bgStart, template.bgEnd],
        ),
        borderRadius: BorderRadius.circular(20.0),
      ),
      padding: const EdgeInsets.all(18.0),
      child: Container(
        decoration: BoxDecoration(
          color: template.cardBg,
          borderRadius: BorderRadius.circular(16.0),
          border: Border.all(color: template.borderColor, width: 0.9),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: template.isDark ? 0.36 : 0.08),
              blurRadius: 18.0,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(20.0, 18.0, 20.0, 16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.format_quote_rounded,
                  size: 30.0,
                  color: template.accentColor.withValues(alpha: 0.85),
                ),
                const SizedBox(width: 8.0),
                Expanded(
                  child: Container(
                    height: 1.0,
                    color: template.borderColor.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(width: 8.0),
                Text(
                  template.label,
                  style: SoftTypography.micro.copyWith(
                    color: template.secondaryText,
                    letterSpacing: 1.1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14.0),
            Text(
              cleanQuote,
              style: TextStyle(
                fontFamily: cleanFamily,
                fontSize: 16.0,
                height: 1.75,
                letterSpacing: 0.35,
                fontWeight: FontWeight.w500,
                color: template.textColor,
              ),
            ),
            if (hasNote) ...[
              const SizedBox(height: 14.0),
              Container(
                padding: const EdgeInsets.fromLTRB(12.0, 9.0, 12.0, 9.0),
                decoration: BoxDecoration(
                  color: template.noteBg,
                  borderRadius: BorderRadius.circular(10.0),
                  border: Border(
                    left: BorderSide(color: template.accentColor, width: 3.0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '批注',
                      style: SoftTypography.micro.copyWith(
                        color: template.accentColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      cleanNote,
                      style: TextStyle(
                        fontFamily: cleanFamily,
                        fontSize: 13.0,
                        height: 1.55,
                        color: template.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18.0),
            Divider(height: 1.0, color: template.borderColor),
            const SizedBox(height: 12.0),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '《$cleanTitle》',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: SoftTypography.caption.copyWith(
                          color: template.textColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (cleanAuthor.isNotEmpty) ...[
                        const SizedBox(height: 2.0),
                        Text(
                          cleanAuthor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: SoftTypography.micro.copyWith(
                            color: template.secondaryText,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (showDateWatermark) ...[
                  const SizedBox(width: 10.0),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.menu_book_rounded,
                            size: 12.0,
                            color: template.accentColor,
                          ),
                          const SizedBox(width: 4.0),
                          Text(
                            '阅微',
                            style: SoftTypography.micro.copyWith(
                              color: template.accentColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        dateStr,
                        style: SoftTypography.micro.copyWith(
                          color: template.secondaryText,
                          fontSize: 10.0,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
