import 'package:flutter/material.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/components/soft_button.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../engine/charset_and_txt_parser.dart';
import '../engine/txt_split_preview.dart';

/// TXT 分章规则选择结果（供导入或既有本地藏书重分章使用）
@immutable
class TxtSplitRuleResult {
  const TxtSplitRuleResult({this.customPattern, required this.autoSliceChars, required this.forceAutoSlice});

  final String? customPattern;
  final int autoSliceChars;
  final bool forceAutoSlice;
}

/// 打开 TXT 自定义分章规则与前 200KB 实时预览抽屉，取消返回 null
Future<TxtSplitRuleResult?> showTxtSplitRuleSheet(
  BuildContext context, {
  required String title,
  required List<int> sampleBytesOrEmpty,
  String? sampleText,
  String confirmLabel = '确认按此规则导入',
}) {
  return SoftBottomSheet.show<TxtSplitRuleResult>(
    context,
    title: 'TXT 分章规则设置',
    subtitle: title,
    headerIcon: Icons.rule_folder_outlined,
    maxHeightFactor: 0.9,
    builder: (_) => _TxtSplitRuleSheetBody(
      sampleBytesOrEmpty: sampleBytesOrEmpty,
      sampleText: sampleText,
      confirmLabel: confirmLabel,
    ),
  );
}

class _TxtSplitRuleSheetBody extends StatefulWidget {
  const _TxtSplitRuleSheetBody({
    required this.sampleBytesOrEmpty,
    required this.sampleText,
    required this.confirmLabel,
  });

  final List<int> sampleBytesOrEmpty;
  final String? sampleText;
  final String confirmLabel;

  @override
  State<_TxtSplitRuleSheetBody> createState() => _TxtSplitRuleSheetBodyState();
}

class _TxtSplitRuleSheetBodyState extends State<_TxtSplitRuleSheetBody> {
  static const List<int> _sliceOptions = [1500, 3500, 5000, 8000];

  final TextEditingController _patternCtrl = TextEditingController();
  TxtSplitRulePreset _preset = TxtSplitRulePreset.standardChinese;
  int _autoSliceChars = CharsetAndTxtParser.defaultAutoSliceChars;

  late final String _sampleText;
  late final int _sampledBytes;
  late final bool _isTruncated;
  late TxtSplitPreviewResult _preview;

  @override
  void initState() {
    super.initState();
    if (widget.sampleBytesOrEmpty.isNotEmpty) {
      final decoded = TxtSplitPreviewEngine.decodePrefixBytesForPreview(widget.sampleBytesOrEmpty);
      _sampleText = decoded.text;
      _sampledBytes = decoded.sampledBytes;
      _isTruncated = decoded.isTruncated;
    } else {
      final raw = (widget.sampleText ?? '').replaceAll('\r\n', '\n');
      const maxChars = 100000;
      _isTruncated = raw.length > maxChars;
      _sampleText = _isTruncated ? raw.substring(0, maxChars) : raw;
      _sampledBytes = 0;
    }
    _preview = _computePreview();
  }

  @override
  void dispose() {
    _patternCtrl.dispose();
    super.dispose();
  }

  bool get _hasSample => _sampleText.trim().isNotEmpty;

  TxtSplitPreviewResult _computePreview() {
    final rawCustom = _patternCtrl.text;
    final hasCustom = !_preset.isLengthSplit && rawCustom.isNotEmpty;
    return TxtSplitPreviewEngine.previewFromText(
      text: _sampleText,
      sampledBytes: _sampledBytes,
      isTruncated: _isTruncated,
      preset: _preset,
      customPattern: hasCustom ? rawCustom : null,
      autoSliceChars: _autoSliceChars,
    );
  }

  void _refreshPreview({bool unfocus = false}) {
    if (unfocus) FocusScope.of(context).unfocus();
    setState(() => _preview = _computePreview());
  }

  void _selectPreset(TxtSplitRulePreset preset) {
    _patternCtrl.clear();
    setState(() {
      _preset = preset;
      _preview = _computePreview();
    });
  }

  void _confirmRule() {
    if (_preview.hasError) return;
    final rawCustom = _patternCtrl.text.trim();
    final String? finalPattern;
    if (_preset.isLengthSplit) {
      finalPattern = null;
    } else if (rawCustom.isNotEmpty) {
      finalPattern = rawCustom;
    } else if (_preset == TxtSplitRulePreset.standardChinese) {
      finalPattern = null;
    } else {
      finalPattern = _preset.pattern;
    }
    Navigator.of(context).pop(TxtSplitRuleResult(
      customPattern: finalPattern,
      autoSliceChars: _autoSliceChars,
      forceAutoSlice: _preset.isLengthSplit,
    ));
  }

  BoxDecoration _surfaceDecor(SoftTokens tokens, {Color? bg, double radius = SoftRadius.control}) => BoxDecoration(
        color: bg ?? tokens.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      );

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final isUsingCustom = !_preset.isLengthSplit && _patternCtrl.text.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.xl, SoftSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('分章策略预设', style: SoftTypography.caption.copyWith(color: tokens.textSecondary, fontWeight: FontWeight.w700)),
                const SizedBox(height: SoftSpacing.sm),
                Wrap(
                  spacing: SoftSpacing.sm,
                  runSpacing: SoftSpacing.sm,
                  children: TxtSplitRulePreset.values.map((p) {
                    final selected = _preset == p && !isUsingCustom;
                    return ChoiceChip(
                      label: Text(p.label),
                      selected: selected,
                      onSelected: (_) => _selectPreset(p),
                      selectedColor: tokens.accentSoft,
                      backgroundColor: tokens.surface,
                      side: BorderSide(color: selected ? tokens.accent : tokens.borderSubtle, width: 0.8),
                      labelStyle: SoftTypography.caption.copyWith(
                        color: selected ? tokens.accent : tokens.textPrimary,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    );
                  }).toList(growable: false),
                ),
                const SizedBox(height: SoftSpacing.md),
                if (_preset.isLengthSplit) _buildSliceSlider(tokens) else _buildCustomPatternField(tokens),
                const SizedBox(height: SoftSpacing.md),
                Row(children: [
                  Expanded(child: _buildPreviewStatusBar(tokens)),
                  const SizedBox(width: SoftSpacing.sm),
                  SoftButton(
                    label: '预览分章',
                    icon: Icons.preview_rounded,
                    tone: SoftButtonTone.tonal,
                    compact: true,
                    onPressed: () => _refreshPreview(unfocus: true),
                  ),
                ]),
                const SizedBox(height: SoftSpacing.md),
                _buildPreviewList(tokens),
              ],
            ),
          ),
        ),
        Divider(height: 1.0, thickness: 0.8, color: tokens.borderSubtle),
        Padding(
          padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.xl, SoftSpacing.lg),
          child: Row(children: [
            SoftButton(label: '取消', tone: SoftButtonTone.ghost, onPressed: () => Navigator.of(context).pop()),
            const SizedBox(width: SoftSpacing.sm),
            Expanded(
              child: SoftButton(
                label: widget.confirmLabel,
                icon: Icons.check_rounded,
                expand: true,
                onPressed: _preview.hasError ? null : _confirmRule,
              ),
            ),
          ]),
        ),
      ],
    );
  }

  Widget _buildCustomPatternField(SoftTokens tokens) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(SoftRadius.control),
      borderSide: BorderSide(color: tokens.borderSubtle, width: 0.8),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('自定义正则表达式 (RegExp，可选)', style: SoftTypography.caption.copyWith(color: tokens.textSecondary, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6.0),
      TextField(
        controller: _patternCtrl,
        onChanged: (_) => _refreshPreview(),
        style: SoftTypography.body.copyWith(color: tokens.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: tokens.surface,
          hintText: '留空使用所选预设，例如 ^【\\d+】.* 或 ^§\\d+.*',
          hintStyle: SoftTypography.caption.copyWith(color: tokens.textTertiary),
          contentPadding: const EdgeInsets.symmetric(horizontal: SoftSpacing.md, vertical: 11.0),
          suffixIcon: _patternCtrl.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除自定义正则',
                  onPressed: () {
                    _patternCtrl.clear();
                    _refreshPreview();
                  },
                  icon: Icon(Icons.clear_rounded, size: 18.0, color: tokens.textSecondary),
                ),
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(borderSide: BorderSide(color: tokens.accent, width: 1.2)),
        ),
      ),
    ]);
  }

  Widget _buildSliceSlider(SoftTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(SoftSpacing.md),
      decoration: _surfaceDecor(tokens, radius: SoftRadius.subCard),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('单节目标字数', style: SoftTypography.caption.copyWith(color: tokens.textSecondary, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text('$_autoSliceChars 字 / 节', style: SoftTypography.caption.copyWith(color: tokens.accent, fontWeight: FontWeight.w700)),
        ]),
        Slider(
          value: _autoSliceChars.toDouble().clamp(500.0, 10000.0),
          min: 500.0,
          max: 10000.0,
          divisions: 19,
          activeColor: tokens.accent,
          onChanged: (v) => setState(() {
            _autoSliceChars = v.round();
            _preview = _computePreview();
          }),
        ),
        Wrap(
          spacing: SoftSpacing.xs,
          children: _sliceOptions.map((chars) {
            final hit = _autoSliceChars == chars;
            return ChoiceChip(
              label: Text('$chars 字'),
              selected: hit,
              onSelected: (_) => setState(() {
                _autoSliceChars = chars;
                _preview = _computePreview();
              }),
              selectedColor: tokens.accentSoft,
              labelStyle: SoftTypography.micro.copyWith(color: hit ? tokens.accent : tokens.textSecondary),
            );
          }).toList(growable: false),
        ),
      ]),
    );
  }

  Widget _buildPreviewStatusBar(SoftTokens tokens) {
    if (_preview.hasError) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.md, vertical: 8.0),
        decoration: BoxDecoration(color: tokens.dangerSoft, borderRadius: BorderRadius.circular(SoftRadius.control)),
        child: Text(_preview.errorMessage!, style: SoftTypography.caption.copyWith(color: tokens.danger, fontWeight: FontWeight.w600)),
      );
    }
    final String msg;
    if (!_hasSample) {
      msg = '暂无预览样本文本，确认后将按所选规则处理';
    } else if (_preview.usedAutoSliceFallback && !_preset.isLengthSplit) {
      msg = '未匹配足够标题，已回退按 $_autoSliceChars 字切分（共 ${_preview.totalMatchedInSample} 节）';
    } else if (_preset.isLengthSplit) {
      msg = '按约 $_autoSliceChars 字/节切分（样本共 ${_preview.totalMatchedInSample} 节）';
    } else {
      msg = '${_preview.isTruncated ? '前 200KB ' : ''}样本匹配 ${_preview.totalMatchedInSample} 章，预览前 ${_preview.chapterTitles.length} 条';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.md, vertical: 8.0),
      decoration: _surfaceDecor(tokens),
      child: Text(msg, style: SoftTypography.caption.copyWith(color: tokens.textSecondary)),
    );
  }

  Widget _buildPreviewList(SoftTokens tokens) {
    if (_preview.hasError || !_hasSample || _preview.chapterTitles.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(SoftSpacing.md),
      decoration: _surfaceDecor(tokens, radius: SoftRadius.subCard),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < _preview.chapterTitles.length; i++) ...[
          if (i > 0) Divider(height: 10.0, thickness: 0.6, color: tokens.borderSubtle),
          Row(children: [
            SizedBox(width: 28.0, child: Text('${i + 1}.', style: SoftTypography.micro.copyWith(color: tokens.textTertiary))),
            Expanded(
              child: Text(
                _preview.chapterTitles[i],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SoftTypography.caption.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w500),
              ),
            ),
          ]),
        ],
      ]),
    );
  }
}
