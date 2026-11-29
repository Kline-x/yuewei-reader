import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../../core/platform/host_bridge.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/components/soft_button.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import 'quote_card_template.dart';

typedef QuoteCardCaptureFn = Future<Uint8List?> Function(
  GlobalKey boundaryKey,
  double pixelRatio,
);
typedef QuoteCardExportFn = Future<String?> Function({
  required String fileName,
  required Uint8List bytes,
  String mimeType,
});
typedef QuoteCardShareFn = Future<bool> Function({
  required String fileName,
  required Uint8List bytes,
  String mimeType,
});

/// 精美书摘卡片预览、模板切换与 PNG 导出分享底部抽屉
class QuoteCardPreviewSheet extends StatefulWidget {
  const QuoteCardPreviewSheet({
    super.key,
    required this.quote,
    this.note = '',
    this.bookTitle = '',
    this.bookAuthor = '',
    this.fontFamily,
    this.initialTemplate = QuoteCardTemplate.xuanPaper,
    this.captureImageOverride,
    this.exportBinaryOverride,
    this.shareBinaryOverride,
    this.nowOverride,
  });

  final String quote;
  final String note;
  final String bookTitle;
  final String bookAuthor;
  final String? fontFamily;
  final QuoteCardTemplate initialTemplate;
  final QuoteCardCaptureFn? captureImageOverride;
  final QuoteCardExportFn? exportBinaryOverride;
  final QuoteCardShareFn? shareBinaryOverride;
  final DateTime? nowOverride;

  /// 弹出书摘图预览与导出分享抽屉
  static Future<void> show(
    BuildContext context, {
    required String quote,
    String note = '',
    String bookTitle = '',
    String bookAuthor = '',
    String? fontFamily,
    QuoteCardTemplate initialTemplate = QuoteCardTemplate.xuanPaper,
    QuoteCardCaptureFn? captureImageOverride,
    QuoteCardExportFn? exportBinaryOverride,
    QuoteCardShareFn? shareBinaryOverride,
    DateTime? nowOverride,
  }) {
    return SoftBottomSheet.show<void>(
      context,
      title: '书摘卡片',
      headerIcon: Icons.style_outlined,
      maxHeightFactor: 0.90,
      builder: (_) => QuoteCardPreviewSheet(
        quote: quote,
        note: note,
        bookTitle: bookTitle,
        bookAuthor: bookAuthor,
        fontFamily: fontFamily,
        initialTemplate: initialTemplate,
        captureImageOverride: captureImageOverride,
        exportBinaryOverride: exportBinaryOverride,
        shareBinaryOverride: shareBinaryOverride,
        nowOverride: nowOverride,
      ),
    );
  }

  /// 离屏抓取 RepaintBoundary 高清 PNG 字节（默认 3x 分辨率）
  static Future<Uint8List?> defaultCapturePng(
    GlobalKey boundaryKey,
    double pixelRatio,
  ) async {
    final ctx = boundaryKey.currentContext;
    if (ctx == null) return null;
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  @override
  State<QuoteCardPreviewSheet> createState() => _QuoteCardPreviewSheetState();
}

class _QuoteCardPreviewSheetState extends State<QuoteCardPreviewSheet> {
  final GlobalKey _boundaryKey = GlobalKey();
  late QuoteCardTemplate _template;
  bool _showNote = true;
  bool _showDateWatermark = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _template = widget.initialTemplate;
    _showNote = widget.note.trim().isNotEmpty;
  }

  Future<Uint8List?> _capturePng() async {
    final capture = widget.captureImageOverride ?? QuoteCardPreviewSheet.defaultCapturePng;
    try {
      return await capture(_boundaryKey, 3.0);
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleSave() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _capturePng();
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        AppFeedback.showToast(context, '书摘图生成失败，请重试', isError: true);
        return;
      }
      final fileName = buildQuoteCardFileName(
        widget.bookTitle,
        now: widget.nowOverride,
      );
      final exporter = widget.exportBinaryOverride ?? HostBridge.instance.exportBinaryFile;
      final saved = await exporter(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'image/png',
      );
      if (!mounted) return;
      if (saved != null && saved.trim().isNotEmpty) {
        AppFeedback.showToast(context, '书摘图已保存');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleShare() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _capturePng();
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        AppFeedback.showToast(context, '书摘图生成失败，请重试', isError: true);
        return;
      }
      final fileName = buildQuoteCardFileName(
        widget.bookTitle,
        now: widget.nowOverride,
      );
      final sharer = widget.shareBinaryOverride ?? HostBridge.instance.shareBinaryFile;
      final ok = await sharer(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'image/png',
      );
      if (!mounted) return;
      if (ok) {
        AppFeedback.showToast(context, '已调起系统分享');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        SoftSpacing.lg,
        SoftSpacing.md,
        SoftSpacing.lg,
        SoftSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340.0),
              child: RepaintBoundary(
                key: _boundaryKey,
                child: QuoteCardCanvas(
                  template: _template,
                  quote: widget.quote,
                  note: widget.note,
                  bookTitle: widget.bookTitle,
                  bookAuthor: widget.bookAuthor,
                  fontFamily: widget.fontFamily,
                  showNote: _showNote,
                  showDateWatermark: _showDateWatermark,
                  date: widget.nowOverride,
                ),
              ),
            ),
          ),
          const SizedBox(height: SoftSpacing.md),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tpl in QuoteCardTemplate.values) ...[
                  _buildTemplateChip(tpl, tokens),
                  const SizedBox(width: 8.0),
                ],
              ],
            ),
          ),
          const SizedBox(height: SoftSpacing.sm),
          Wrap(
            spacing: 8.0,
            runSpacing: 4.0,
            children: [
              FilterChip(
                label: const Text('显示批注'),
                selected: _showNote,
                onSelected: widget.note.trim().isEmpty
                    ? null
                    : (v) => setState(() => _showNote = v),
              ),
              FilterChip(
                label: const Text('日期水印'),
                selected: _showDateWatermark,
                onSelected: (v) => setState(() => _showDateWatermark = v),
              ),
            ],
          ),
          const SizedBox(height: SoftSpacing.md),
          Row(
            children: [
              Expanded(
                child: SoftButton(
                  label: '保存图片',
                  icon: Icons.save_alt_rounded,
                  tone: SoftButtonTone.tonal,
                  isLoading: _busy,
                  onPressed: _busy ? null : _handleSave,
                ),
              ),
              const SizedBox(width: 12.0),
              Expanded(
                child: SoftButton(
                  label: '分享',
                  icon: Icons.ios_share_rounded,
                  tone: SoftButtonTone.primary,
                  isLoading: _busy,
                  onPressed: _busy ? null : _handleShare,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTemplateChip(QuoteCardTemplate tpl, SoftTokens tokens) {
    final selected = tpl == _template;
    return InkWell(
      borderRadius: BorderRadius.circular(SoftRadius.pill),
      onTap: () => setState(() => _template = tpl),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 7.0),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surface,
          borderRadius: BorderRadius.circular(SoftRadius.pill),
          border: Border.all(
            color: selected ? tokens.accent : tokens.borderSubtle,
            width: selected ? 1.2 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 12.0,
              height: 12.0,
              decoration: BoxDecoration(
                color: tpl.bgEnd,
                shape: BoxShape.circle,
                border: Border.all(color: tpl.accentColor, width: 1.5),
              ),
            ),
            const SizedBox(width: 6.0),
            Text(
              tpl.label,
              style: SoftTypography.caption.copyWith(
                color: selected ? tokens.accent : tokens.textPrimary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
