import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/components/soft_button.dart';
import '../../../design_system/components/soft_dialog.dart';
import '../../../design_system/components/soft_switch.dart';
import '../../../design_system/components/soft_text_field.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../domain/purge_rule_models.dart';
import '../domain/purge_rule_repository.dart';
import 'reader_settings_provider.dart';
import 'reader_typography_sliders.dart';

/// 阅读器正文净化规则管理底部抽屉（内置模板开关、全局/仅本书增删改与安全正则校验）
class ReaderPurgeRulesSheet extends ConsumerStatefulWidget {
  const ReaderPurgeRulesSheet({super.key, this.bookId, this.bookTitle});
  final String? bookId, bookTitle;

  static Future<void> show(BuildContext context, {String? bookId, String? bookTitle}) =>
      SoftBottomSheet.show(
        context,
        title: '正文净化规则',
        subtitle: '非破坏性实时过滤广告、求票尾缀与站点水印',
        headerIcon: Icons.cleaning_services_outlined,
        maxHeightFactor: 0.85,
        builder: (_) => ReaderPurgeRulesSheet(bookId: bookId, bookTitle: bookTitle),
      );

  @override
  ConsumerState<ReaderPurgeRulesSheet> createState() => _ReaderPurgeRulesSheetState();
}

class _ReaderPurgeRulesSheetState extends ConsumerState<ReaderPurgeRulesSheet> {
  List<PurgeRule> _rules = const [];
  bool _loading = true;

  PurgeRuleRepository get _repo => PurgeRuleRepository(db: ref.read(appDatabaseProvider));

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final loaded = await _repo.loadAllRules();
    if (mounted) setState(() { _rules = loaded; _loading = false; });
  }

  Future<void> _toggleRule(PurgeRule rule, bool enabled) async {
    try {
      final updated = await _repo.toggleRuleEnabled(rule.id, enabled);
      ref.read(readerSettingsProvider.notifier).bumpPurgeRulesVersion();
      if (mounted) setState(() => _rules = updated);
    } on FormatException catch (e) {
      if (mounted) AppFeedback.showToast(context, e.message, isError: true);
    }
  }

  Future<void> _deleteRule(PurgeRule rule) async {
    final ok = await SoftDialog.confirm(
      context, title: '删除净化规则', message: '确认移除「${rule.name}」？删除后正文将立即恢复原始内容。',
      confirmLabel: '删除', isDangerous: true,
    );
    if (!ok || !mounted) return;
    final updated = await _repo.softDeleteRule(rule.id);
    ref.read(readerSettingsProvider.notifier).bumpPurgeRulesVersion();
    if (!mounted) return;
    setState(() => _rules = updated);
    AppFeedback.showToast(context, '已删除净化规则');
  }

  Future<void> _openEditor({PurgeRule? editing}) async {
    final saved = await showDialog<PurgeRule>(
      context: context,
      builder: (_) => _PurgeRuleEditorDialog(
        editing: editing, currentBookId: widget.bookId, currentBookTitle: widget.bookTitle,
      ),
    );
    if (saved == null || !mounted) return;
    try {
      final updated = await _repo.upsertRule(saved);
      ref.read(readerSettingsProvider.notifier).bumpPurgeRulesVersion();
      if (!mounted) return;
      setState(() => _rules = updated);
      AppFeedback.showToast(context, editing == null ? '已添加净化规则' : '已更新净化规则');
    } on FormatException catch (e) {
      if (mounted) AppFeedback.showToast(context, e.message, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.xl, SoftSpacing.sm),
          child: SoftButton(
            key: const Key('purge_add_rule_button'),
            label: '新建净化规则', icon: Icons.add_rounded, compact: true, expand: true,
            onPressed: () => _openEditor(),
          ),
        ),
        Expanded(
          child: _loading
              ? Center(child: CircularProgressIndicator(color: tokens.accent))
              : _rules.isEmpty
                  ? Center(child: Text('暂无净化规则，点击上方按钮添加', style: SoftTypography.body.copyWith(color: tokens.textSecondary)))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.xs, SoftSpacing.xl, SoftSpacing.xl),
                      itemCount: _rules.length,
                      separatorBuilder: (_, _) => const SizedBox(height: SoftSpacing.sm),
                      itemBuilder: (_, i) => _buildRuleCard(_rules[i], tokens),
                    ),
        ),
      ],
    );
  }

  Widget _buildRuleCard(PurgeRule rule, SoftTokens tokens) {
    final isCurrentBook = widget.bookId != null && rule.scopeBookId == widget.bookId;
    final scopeLabel = rule.isGlobal ? '全局' : (isCurrentBook ? '仅本书' : '指定书籍');
    return Container(
      padding: const EdgeInsets.fromLTRB(SoftSpacing.md, SoftSpacing.sm, SoftSpacing.sm, SoftSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(SoftRadius.subCard),
        border: Border.all(color: rule.isEnabled ? tokens.accent.withValues(alpha: 0.4) : tokens.borderSubtle, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6.0, runSpacing: 4.0, crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(rule.name, style: SoftTypography.body.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w700)),
                    _chip(tokens, scopeLabel, !rule.isGlobal),
                    _chip(tokens, rule.isRegex ? '正则' : '文本', false),
                  ],
                ),
              ),
              SoftSwitch(
                key: Key('purge_toggle_${rule.id}'), value: rule.isEnabled,
                semanticLabel: '切换 ${rule.name}', onChanged: (v) => _toggleRule(rule, v),
              ),
            ],
          ),
          Text(rule.pattern, maxLines: 1, overflow: TextOverflow.ellipsis, style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
          const SizedBox(height: 4.0),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: () => _openEditor(editing: rule),
                icon: const Icon(Icons.edit_outlined, size: 15.0), label: const Text('编辑'),
                style: TextButton.styleFrom(foregroundColor: tokens.textSecondary, visualDensity: VisualDensity.compact),
              ),
              TextButton.icon(
                onPressed: () => _deleteRule(rule),
                icon: const Icon(Icons.delete_outline_rounded, size: 15.0), label: const Text('删除'),
                style: TextButton.styleFrom(foregroundColor: tokens.danger, visualDensity: VisualDensity.compact),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(SoftTokens tokens, String label, bool accent) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
        decoration: BoxDecoration(
          color: accent ? tokens.accentSoft : tokens.card,
          borderRadius: BorderRadius.circular(6.0),
          border: Border.all(color: accent ? tokens.accent.withValues(alpha: 0.35) : tokens.borderSubtle, width: 0.7),
        ),
        child: Text(label, style: SoftTypography.micro.copyWith(color: accent ? tokens.accent : tokens.textSecondary, fontWeight: FontWeight.w600)),
      );
}

class _PurgeRuleEditorDialog extends StatefulWidget {
  const _PurgeRuleEditorDialog({this.editing, this.currentBookId, this.currentBookTitle});
  final PurgeRule? editing;
  final String? currentBookId, currentBookTitle;

  @override
  State<_PurgeRuleEditorDialog> createState() => _PurgeRuleEditorDialogState();
}

class _PurgeRuleEditorDialogState extends State<_PurgeRuleEditorDialog> {
  late final TextEditingController _nameCtrl, _patternCtrl, _replaceCtrl;
  late bool _isRegex, _onlyCurrentBook;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _patternCtrl = TextEditingController(text: e?.pattern ?? '');
    _replaceCtrl = TextEditingController(text: e?.replacement ?? '');
    _isRegex = e?.isRegex ?? false;
    _onlyCurrentBook = widget.currentBookId != null && e?.scopeBookId == widget.currentBookId;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _patternCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final pattern = _patternCtrl.text;
    final check = PurgeRuleRepository.validatePattern(pattern, isRegex: _isRegex);
    if (!check.isValid) {
      setState(() => _errorText = check.errorMessage ?? '规则格式无效');
      return;
    }
    final e = widget.editing;
    final scope = _onlyCurrentBook
        ? widget.currentBookId
        : (e?.scopeBookId == widget.currentBookId ? null : e?.scopeBookId);
    final rawName = _nameCtrl.text.trim();
    Navigator.of(context).pop(PurgeRule(
      id: e?.id ?? PurgeRuleRepository.generateRuleId(),
      name: rawName.isEmpty ? '自定义净化' : rawName,
      pattern: pattern, replacement: _replaceCtrl.text, isRegex: _isRegex,
      isEnabled: e?.isEnabled ?? true, scopeBookId: scope,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  Widget _field(Key key, TextEditingController ctrl, String hint, IconData icon, {int maxLines = 1, TextInputAction action = TextInputAction.next, ValueChanged<String>? onChanged}) =>
      SoftTextField(key: key, controller: ctrl, hintText: hint, prefixIcon: icon, radius: SoftRadius.subCard, maxLines: maxLines, textInputAction: action, onChanged: onChanged);

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Dialog(
      backgroundColor: Colors.transparent, elevation: 0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400.0),
        child: Container(
          padding: const EdgeInsets.all(SoftSpacing.xl),
          decoration: BoxDecoration(color: tokens.card, borderRadius: BorderRadius.circular(SoftRadius.card), border: Border.all(color: tokens.borderSubtle, width: 0.8)),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.editing == null ? '新建净化规则' : '编辑净化规则', style: SoftTypography.sectionTitle.copyWith(color: tokens.textPrimary)),
                const SizedBox(height: SoftSpacing.md),
                _field(const Key('purge_rule_name_field'), _nameCtrl, '规则名称（如：去除广告尾缀）', Icons.label_outline_rounded),
                const SizedBox(height: SoftSpacing.sm),
                _field(const Key('purge_rule_pattern_field'), _patternCtrl, '匹配关键词或正则表达式', Icons.filter_alt_outlined, maxLines: 2, onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                }),
                const SizedBox(height: SoftSpacing.sm),
                _field(const Key('purge_rule_replacement_field'), _replaceCtrl, '替换为（留空即直接删除）', Icons.find_replace_rounded, action: TextInputAction.done),
                if (_errorText != null) ...[
                  const SizedBox(height: 8.0),
                  Text(_errorText!, key: const Key('purge_rule_error_text'), style: SoftTypography.caption.copyWith(color: tokens.danger, fontWeight: FontWeight.w600)),
                ],
                const SizedBox(height: SoftSpacing.sm),
                Row(children: [
                  Expanded(child: Text('启用正则表达式', style: SoftTypography.body.copyWith(color: tokens.textPrimary))),
                  SoftSwitch(key: const Key('purge_rule_regex_switch'), value: _isRegex, onChanged: (v) => setState(() { _isRegex = v; _errorText = null; })),
                ]),
                if (widget.currentBookId != null) ...[
                  const SizedBox(height: SoftSpacing.xs),
                  Text('生效范围', style: SoftTypography.caption.copyWith(color: tokens.textSecondary)),
                  const SizedBox(height: 6.0),
                  Row(children: [
                    Expanded(child: TypographyChoicePill(label: '全局通用', selected: !_onlyCurrentBook, onTap: () => setState(() => _onlyCurrentBook = false))),
                    const SizedBox(width: 8.0),
                    Expanded(child: TypographyChoicePill(
                      label: widget.currentBookTitle?.isNotEmpty == true ? '仅本书' : '仅当前书籍',
                      selected: _onlyCurrentBook, onTap: () => setState(() => _onlyCurrentBook = true),
                    )),
                  ]),
                ],
                const SizedBox(height: SoftSpacing.lg),
                Row(children: [
                  Expanded(child: SoftButton(label: '取消', tone: SoftButtonTone.tonal, onPressed: () => Navigator.of(context).pop())),
                  const SizedBox(width: SoftSpacing.md),
                  Expanded(child: SoftButton(key: const Key('purge_rule_save_button'), label: '保存规则', onPressed: _save)),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
