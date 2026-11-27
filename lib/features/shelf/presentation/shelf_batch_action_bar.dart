import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/shelf_group_dao.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/components/soft_card.dart';
import '../../../design_system/components/soft_dialog.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../download/download_manager.dart';
import '../data/shelf_repository.dart';
import 'shelf_group_bar.dart';

/// 书架多选底部悬浮批量操作条（使用 SoftSpacing.bottomClearance 与底栏及悬浮听书胶囊兼容留白）
class ShelfBatchActionBar extends StatelessWidget {
  const ShelfBatchActionBar({
    super.key,
    required this.selectedCount,
    required this.allPinned,
    required this.hasTtsCapsule,
    required this.isCaching,
    this.cachingLabel,
    required this.onMoveGroup,
    required this.onTogglePin,
    required this.onCacheLatestThree,
    required this.onRemoveSelected,
  });

  final int selectedCount;
  final bool allPinned;
  final bool hasTtsCapsule;
  final bool isCaching;
  final String? cachingLabel;
  final VoidCallback onMoveGroup;
  final VoidCallback onTogglePin;
  final VoidCallback onCacheLatestThree;
  final VoidCallback onRemoveSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final enabled = selectedCount > 0 && !isCaching;
    final bottomOffset = SoftSpacing.bottomClearance(hasTtsCapsule: hasTtsCapsule) + MediaQuery.paddingOf(context).bottom;
    final items = [
      (Icons.drive_file_move_outlined, '移动分组', onMoveGroup, null, false),
      (allPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, allPinned ? '取消置顶' : '置顶', onTogglePin, null, false),
      (Icons.download_for_offline_outlined, isCaching ? (cachingLabel ?? '缓存中') : '缓存3章', onCacheLatestThree, null, isCaching),
      (Icons.delete_outline_rounded, '移出书架', onRemoveSelected, tokens.danger, false),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(SoftSpacing.xl, 0, SoftSpacing.xl, bottomOffset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460.0),
          child: SoftCard(
            radius: SoftRadius.card,
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 8.0),
            child: Row(
              children: [
                for (final item in items)
                  Expanded(
                    child: _BatchActionItem(
                      icon: item.$1, label: item.$2, onTap: item.$3, color: item.$4, isLoading: item.$5, enabled: enabled,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BatchActionItem extends StatelessWidget {
  const _BatchActionItem({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.color,
    this.isLoading = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final Color? color;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final fg = enabled ? (color ?? tokens.textPrimary) : tokens.textTertiary.withValues(alpha: 0.45);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(SoftRadius.subCard),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 4.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isLoading)
                SizedBox(width: 20.0, height: 20.0, child: CircularProgressIndicator(strokeWidth: 2.0, valueColor: AlwaysStoppedAnimation<Color>(tokens.accent)))
              else
                Icon(icon, size: 20.0, color: fg),
              const SizedBox(height: 4.0),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: SoftTypography.micro.copyWith(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 书架多选悬浮浮层容器（内聚缓存状态进度，连接 ShelfPage 与 ShelfBatchExecutor）
class ShelfBatchOverlay extends StatefulWidget {
  const ShelfBatchOverlay({
    super.key,
    required this.db,
    required this.repo,
    required this.downloadManager,
    required this.selectedBooks,
    required this.activeGroupId,
    required this.hasTtsCapsule,
    required this.onCompleted,
  });

  final AppDatabase db;
  final ShelfRepository repo;
  final DownloadManager downloadManager;
  final List<Book> selectedBooks;
  final String? activeGroupId;
  final bool hasTtsCapsule;
  final VoidCallback onCompleted;

  @override
  State<ShelfBatchOverlay> createState() => _ShelfBatchOverlayState();
}

class _ShelfBatchOverlayState extends State<ShelfBatchOverlay> {
  bool _isCaching = false;
  String? _cachingLabel;

  Future<void> _handleCache() async {
    if (_isCaching || widget.selectedBooks.isEmpty) return;
    setState(() { _isCaching = true; _cachingLabel = '0/${widget.selectedBooks.length}'; });
    try {
      await ShelfBatchExecutor.cacheLatestThree(
        context,
        db: widget.db,
        downloadManager: widget.downloadManager,
        selectedBooks: widget.selectedBooks,
        onProgress: (label) => mounted ? setState(() => _cachingLabel = label) : null,
        onCompleted: widget.onCompleted,
      );
    } finally {
      if (mounted) setState(() { _isCaching = false; _cachingLabel = null; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final allPinned = widget.selectedBooks.isNotEmpty && widget.selectedBooks.every((b) => b.isPinned);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: ShelfBatchActionBar(
        selectedCount: widget.selectedBooks.length,
        allPinned: allPinned,
        hasTtsCapsule: widget.hasTtsCapsule,
        isCaching: _isCaching,
        cachingLabel: _cachingLabel,
        onMoveGroup: () => ShelfBatchExecutor.moveToGroup(
          context, db: widget.db, selectedBooks: widget.selectedBooks, currentGroupId: widget.activeGroupId, onCompleted: widget.onCompleted,
        ),
        onTogglePin: () => ShelfBatchExecutor.togglePinAll(
          context, repo: widget.repo, selectedBooks: widget.selectedBooks, onCompleted: widget.onCompleted,
        ),
        onCacheLatestThree: _handleCache,
        onRemoveSelected: () => ShelfBatchExecutor.removeBooks(
          context, repo: widget.repo, selectedBooks: widget.selectedBooks, hasTtsCapsule: widget.hasTtsCapsule, onCompleted: widget.onCompleted,
        ),
      ),
    );
  }
}

/// 书架批量操作执行助手（移动分组、智能置顶切换、缓存最新3章及二次确认移出）
abstract final class ShelfBatchExecutor {
  static Future<void> moveToGroup(
    BuildContext context, {
    required AppDatabase db,
    required List<Book> selectedBooks,
    required String? currentGroupId,
    required VoidCallback onCompleted,
  }) async {
    final picked = await showShelfGroupPickerSheet(context, db: db, selectedCount: selectedBooks.length, currentGroupId: currentGroupId);
    if (picked == null || !context.mounted) return;
    final ids = selectedBooks.map((b) => b.id).toList();
    if (picked.isEmpty) {
      await db.assignBooksToGroup(ids, null);
      if (context.mounted) AppFeedback.showToast(context, '已将 ${ids.length} 本书移出分组');
    } else {
      final groups = await db.getShelfGroups();
      final name = groups.where((g) => g.id == picked).map((g) => g.name).firstOrNull;
      await db.assignBooksToGroup(ids, picked);
      if (context.mounted) AppFeedback.showToast(context, name != null ? '已将 ${ids.length} 本书移至「$name」' : '已移动 ${ids.length} 本书');
    }
    onCompleted();
  }

  static Future<void> togglePinAll(
    BuildContext context, {
    required ShelfRepository repo,
    required List<Book> selectedBooks,
    required VoidCallback onCompleted,
  }) async {
    final targetPin = !selectedBooks.every((b) => b.isPinned);
    for (final book in selectedBooks) {
      if (book.isPinned != targetPin) await repo.togglePin(book.id, targetPin);
    }
    if (context.mounted) AppFeedback.showToast(context, targetPin ? '已置顶 ${selectedBooks.length} 本书' : '已取消置顶 ${selectedBooks.length} 本书');
    onCompleted();
  }

  static Future<void> cacheLatestThree(
    BuildContext context, {
    required AppDatabase db,
    required DownloadManager downloadManager,
    required List<Book> selectedBooks,
    required void Function(String label) onProgress,
    required VoidCallback onCompleted,
  }) async {
    final online = selectedBooks.where((b) => b.sourceId != kLocalBookSourceId).toList();
    if (online.isEmpty) {
      AppFeedback.showToast(context, '所选均为本地藏书，无需离线缓存');
      onCompleted();
      return;
    }
    var okCount = 0;
    var failCount = 0;
    for (var i = 0; i < online.length; i++) {
      onProgress('${i + 1}/${online.length}');
      final book = online[i];
      final chapters = await db.getChaptersByBook(book.id);
      if (chapters.isEmpty) { failCount++; continue; }
      final start = chapters.length > 3 ? chapters.length - 3 : 0;
      await downloadManager.startDownload(bookId: book.id, startIndex: start, maxCount: 3);
      final snap = downloadManager.currentOf(book.id);
      final ok = snap != null && (snap.status == DownloadTaskStatus.completed || snap.status == DownloadTaskStatus.partialFailed);
      ok ? okCount++ : failCount++;
    }
    if (context.mounted) {
      if (failCount == 0) {
        AppFeedback.showToast(context, '已缓存 $okCount 本书最新 3 章');
      } else if (okCount == 0) {
        AppFeedback.showToast(context, '缓存失败，请确认书源状态', isError: true);
      } else {
        AppFeedback.showToast(context, '缓存完成：成功 $okCount 本，失败 $failCount 本');
      }
    }
    onCompleted();
  }

  static Future<void> removeBooks(
    BuildContext context, {
    required ShelfRepository repo,
    required List<Book> selectedBooks,
    required bool hasTtsCapsule,
    required VoidCallback onCompleted,
  }) async {
    final ok = await SoftDialog.confirm(
      context,
      title: '批量移出书架',
      message: '确定将已选的 ${selectedBooks.length} 本书籍移出书架吗？',
      confirmLabel: '移出',
      isDangerous: true,
    );
    if (!ok || !context.mounted) return;
    final ids = selectedBooks.map((b) => b.id).toList();
    for (final id in ids) { await repo.setInShelf(id, false); }
    onCompleted();
    if (!context.mounted) return;
    AppFeedback.showUndoSnackBar(
      context,
      message: '已将 ${ids.length} 本书移出书架',
      extraBottomClearance: hasTtsCapsule ? SoftSpacing.ttsCapsuleExtraClearance : 0.0,
      onUndo: () async { for (final id in ids) { await repo.setInShelf(id, true); } },
      onCommitted: () async { for (final id in ids) { await repo.purgeBookDataIfNotInShelf(id); } },
    );
  }
}
