import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/shelf_group_dao.dart';
import '../../../design_system/components/soft_bottom_sheet.dart';
import '../../../design_system/components/soft_button.dart';
import '../../../design_system/components/soft_dialog.dart';
import '../../../design_system/components/soft_text_field.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';

/// 呼出书架分组管理底部抽屉（新建、重命名、上移/下移排序、安全删组保留全部书籍）
Future<void> showShelfGroupManageSheet(
  BuildContext context, {
  required AppDatabase db,
  required Map<String, int> groupBookCounts,
}) {
  return SoftBottomSheet.show<void>(
    context,
    title: '管理书架分组',
    subtitle: '仅组织展示分类，删除分组将保留全部书籍',
    headerIcon: Icons.folder_copy_outlined,
    maxHeightFactor: 0.8,
    builder: (_) => _ShelfGroupManageBody(db: db, groupBookCounts: groupBookCounts),
  );
}

class _ShelfGroupManageBody extends StatefulWidget {
  const _ShelfGroupManageBody({required this.db, required this.groupBookCounts});
  final AppDatabase db;
  final Map<String, int> groupBookCounts;

  @override
  State<_ShelfGroupManageBody> createState() => _ShelfGroupManageBodyState();
}

class _ShelfGroupManageBodyState extends State<_ShelfGroupManageBody> {
  final TextEditingController _createCtrl = TextEditingController();
  String? _createError;
  bool _submitting = false;

  @override
  void dispose() {
    _createCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleCreate(List<ShelfGroup> existing) async {
    if (_submitting) return;
    final clean = _createCtrl.text.trim();
    if (clean.isEmpty) {
      setState(() => _createError = '分组名称不能为空');
      return;
    }
    if (existing.any((g) => g.name.trim() == clean)) {
      setState(() => _createError = '已存在同名分组');
      return;
    }
    setState(() {
      _submitting = true;
      _createError = null;
    });
    try {
      await widget.db.createShelfGroup(clean);
      _createCtrl.clear();
      if (mounted) AppFeedback.showToast(context, '已创建分组「$clean」');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _handleMove(List<ShelfGroup> groups, int index, int delta) async {
    final target = index + delta;
    if (target < 0 || target >= groups.length) return;
    final ids = groups.map((g) => g.id).toList();
    final moving = ids.removeAt(index);
    ids.insert(target, moving);
    await widget.db.reorderShelfGroups(ids);
  }

  Future<void> _handleRename(ShelfGroup group, List<ShelfGroup> existing) async {
    final nextName = await showDialog<String>(
      context: context,
      builder: (_) => _RenameGroupDialog(current: group, existing: existing),
    );
    if (nextName == null || !mounted) return;
    await widget.db.renameShelfGroup(group.id, nextName);
    if (mounted) AppFeedback.showToast(context, '已重命名为「$nextName」');
  }

  Future<void> _handleDelete(ShelfGroup group) async {
    final count = widget.groupBookCounts[group.id] ?? 0;
    final hint = count > 0 ? '该分组内共有 $count 本书，删除后将转为未分组。' : '';
    final ok = await SoftDialog.confirm(
      context,
      title: '删除分组「${group.name}」',
      message: '仅移除分组，保留全部书籍。$hint',
      confirmLabel: '删除分组',
      isDangerous: true,
    );
    if (!ok || !mounted) return;
    await widget.db.deleteShelfGroup(group.id);
    if (mounted) AppFeedback.showToast(context, '已移除分组「${group.name}」');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return StreamBuilder<List<ShelfGroup>>(
      stream: widget.db.watchShelfGroups(),
      builder: (context, snap) {
        final groups = snap.data ?? const <ShelfGroup>[];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.xl, SoftSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SoftTextField(
                          controller: _createCtrl,
                          hintText: '输入新分组名称',
                          prefixIcon: Icons.create_new_folder_outlined,
                          textInputAction: TextInputAction.done,
                          onChanged: (_) { if (_createError != null) setState(() => _createError = null); },
                          onSubmitted: (_) => _handleCreate(groups),
                        ),
                      ),
                      const SizedBox(width: SoftSpacing.sm),
                      SoftButton(label: '新建', compact: true, isLoading: _submitting, onPressed: () => _handleCreate(groups)),
                    ],
                  ),
                  if (_createError != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 10.0, top: 6.0),
                      child: Text(_createError!, style: SoftTypography.micro.copyWith(color: tokens.danger)),
                    ),
                ],
              ),
            ),
            if (groups.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.xl, SoftSpacing.xl, SoftSpacing.xxl),
                child: Text(
                  '暂无自定义分组，可在上方输入名称新建后，通过长按书籍批量归类。',
                  textAlign: TextAlign.center,
                  style: SoftTypography.body.copyWith(color: tokens.textSecondary),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.xs, SoftSpacing.xl, SoftSpacing.xl),
                  itemCount: groups.length,
                  separatorBuilder: (_, _) => const SizedBox(height: SoftSpacing.sm),
                  itemBuilder: (context, index) {
                    final group = groups[index];
                    return _GroupManageTile(
                      group: group,
                      bookCount: widget.groupBookCounts[group.id] ?? 0,
                      canMoveUp: index > 0,
                      canMoveDown: index < groups.length - 1,
                      onMoveUp: () => _handleMove(groups, index, -1),
                      onMoveDown: () => _handleMove(groups, index, 1),
                      onRename: () => _handleRename(group, groups),
                      onDelete: () => _handleDelete(group),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _GroupManageTile extends StatelessWidget {
  const _GroupManageTile({
    required this.group,
    required this.bookCount,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRename,
    required this.onDelete,
  });

  final ShelfGroup group;
  final int bookCount;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  Widget _iconBtn(IconData icon, String tip, Color color, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
        icon: Icon(icon, size: 18.0, color: color),
      );

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final off = tokens.textTertiary.withValues(alpha: 0.35);
    return Container(
      padding: const EdgeInsets.fromLTRB(14.0, 8.0, 6.0, 8.0),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(SoftRadius.subCard),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(group.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: SoftTypography.cardTitle.copyWith(color: tokens.textPrimary, fontSize: 14.5)),
                Text('$bookCount 本书', style: SoftTypography.micro.copyWith(color: tokens.textTertiary)),
              ],
            ),
          ),
          _iconBtn(Icons.arrow_upward_rounded, '上移', canMoveUp ? tokens.textSecondary : off, canMoveUp ? onMoveUp : null),
          _iconBtn(Icons.arrow_downward_rounded, '下移', canMoveDown ? tokens.textSecondary : off, canMoveDown ? onMoveDown : null),
          _iconBtn(Icons.edit_outlined, '重命名', tokens.accent, onRename),
          _iconBtn(Icons.delete_outline_rounded, '删除分组', tokens.danger, onDelete),
        ],
      ),
    );
  }
}

class _RenameGroupDialog extends StatefulWidget {
  const _RenameGroupDialog({required this.current, required this.existing});
  final ShelfGroup current;
  final List<ShelfGroup> existing;

  @override
  State<_RenameGroupDialog> createState() => _RenameGroupDialogState();
}

class _RenameGroupDialogState extends State<_RenameGroupDialog> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.current.name);
  String? _errorText;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final clean = _ctrl.text.trim();
    if (clean.isEmpty) {
      setState(() => _errorText = '分组名称不能为空');
      return;
    }
    if (widget.existing.any((g) => g.id != widget.current.id && g.name.trim() == clean)) {
      setState(() => _errorText = '已存在同名分组');
      return;
    }
    Navigator.of(context).pop(clean);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360.0),
        child: Container(
          padding: const EdgeInsets.all(SoftSpacing.xl),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: BorderRadius.circular(SoftRadius.card),
            border: Border.all(color: tokens.borderSubtle, width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('重命名分组', style: SoftTypography.sectionTitle.copyWith(color: tokens.textPrimary)),
              const SizedBox(height: SoftSpacing.md),
              SoftTextField(
                controller: _ctrl,
                hintText: '输入新分组名称',
                prefixIcon: Icons.edit_outlined,
                textInputAction: TextInputAction.done,
                onChanged: (_) { if (_errorText != null) setState(() => _errorText = null); },
                onSubmitted: (_) => _submit(),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 6.0),
                Text(_errorText!, style: SoftTypography.micro.copyWith(color: tokens.danger)),
              ],
              const SizedBox(height: SoftSpacing.lg),
              Row(
                children: [
                  Expanded(child: SoftButton(label: '取消', tone: SoftButtonTone.tonal, onPressed: () => Navigator.of(context).pop())),
                  const SizedBox(width: SoftSpacing.md),
                  Expanded(child: SoftButton(label: '保存', onPressed: _submit)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
