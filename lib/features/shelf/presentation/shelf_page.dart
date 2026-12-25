import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/shelf_group_dao.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/components/single_swipe_tile.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../tts/tts_controller.dart';
import '../data/shelf_repository.dart';
import '../data/shelf_update_checker.dart';
import 'shelf_batch_action_bar.dart';
import 'shelf_book_action_sheet.dart';
import 'shelf_book_cards.dart';
import 'shelf_group_bar.dart';
import 'shelf_group_manage_sheet.dart';
import 'shelf_header_sections.dart';

/// 阅微书架工作台（Bento 看板跳转统计、自定义分组筛选、长按多选与批量管理，单文件严控 ≤ 350 行）
class ShelfPage extends ConsumerStatefulWidget {
  const ShelfPage({super.key});

  @override
  ConsumerState<ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends ConsumerState<ShelfPage> with WidgetsBindingObserver {
  bool _checkingUpdates = false;
  String? _selectedGroupId;
  bool _selectionMode = false;
  final Set<String> _selectedBookIds = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) ref.read(swipeCoordinatorProvider).closeAll();
  }

  void _go(String route, {bool tab = false}) {
    AppFeedback.dismissSnackBar(context);
    tab ? context.go(route) : context.push(route);
  }

  void _selectGroup(String? groupId) {
    ref.read(swipeCoordinatorProvider).closeAll();
    setState(() {
      _selectedGroupId = groupId;
      if (_selectionMode) _selectedBookIds.clear();
    });
  }

  void _enterSelection(Book book) {
    ref.read(swipeCoordinatorProvider).closeAll();
    AppFeedback.dismissSnackBar(context);
    setState(() { _selectionMode = true; _selectedBookIds..clear()..add(book.id); });
  }

  void _exitSelection() {
    if (!_selectionMode || !mounted) return;
    setState(() { _selectionMode = false; _selectedBookIds.clear(); });
  }

  void _toggleSelection(String bookId) {
    setState(() { if (!_selectedBookIds.add(bookId)) _selectedBookIds.remove(bookId); });
  }

  void _toggleSelectAll(List<Book> visible) {
    final allSelected = visible.isNotEmpty && visible.every((b) => _selectedBookIds.contains(b.id));
    setState(() {
      _selectedBookIds.clear();
      if (!allSelected) _selectedBookIds.addAll(visible.map((b) => b.id));
    });
  }

  void _invertSelection(List<Book> visible) {
    setState(() {
      for (final b in visible) {
        if (!_selectedBookIds.add(b.id)) _selectedBookIds.remove(b.id);
      }
    });
  }

  Future<void> _removeBookWithUndo(Book book) async {
    final repo = ref.read(shelfRepositoryProvider);
    ref.read(swipeCoordinatorProvider).closeAll();
    await repo.setInShelf(book.id, false);
    if (!mounted) return;
    AppFeedback.showUndoSnackBar(
      context,
      message: '已将《${book.title}》移出书架',
      extraBottomClearance: ref.read(ttsControllerProvider).isActive ? SoftSpacing.ttsCapsuleExtraClearance : 0.0,
      onUndo: () => repo.setInShelf(book.id, true),
      onCommitted: () => repo.purgeBookDataIfNotInShelf(book.id),
    );
  }

  void _openBookMenu(Book book) {
    final repo = ref.read(shelfRepositoryProvider);
    showShelfBookActionSheet(
      context,
      book: book,
      db: ref.read(appDatabaseProvider),
      fileStore: ref.read(chapterFileStoreProvider),
      onTogglePin: () async {
        await repo.togglePin(book.id, !book.isPinned);
        if (mounted) AppFeedback.showToast(context, book.isPinned ? '已取消置顶' : '已置顶《${book.title}》');
      },
      onClearBookCache: () async {
        await repo.clearBookChapterFiles(book.id);
        if (mounted) AppFeedback.showToast(context, '已清理《${book.title}》离线缓存');
      },
      onRemoveBook: () => _removeBookWithUndo(book),
    );
  }

  Future<void> _checkShelfUpdates() async {
    if (_checkingUpdates || _selectionMode) return;
    _checkingUpdates = true;
    try {
      final db = ref.read(appDatabaseProvider);
      final books = await db.getShelfBooks();
      if (!books.any((b) => b.sourceId != kLocalBookSourceId && b.bookUrl.trim().isNotEmpty)) {
        if (mounted) AppFeedback.showToast(context, '当前书架暂无在线连载书');
        return;
      }
      final res = await ShelfUpdateChecker(
        db: db,
        sourceRepo: ref.read(sourceRepositoryProvider),
        crawler: ref.read(crawlerServiceProvider),
        fileStore: ref.read(chapterFileStoreProvider),
        downloadManager: ref.read(downloadManagerProvider),
      ).checkAll();
      if (!mounted) return;
      if (res.updated > 0) {
        AppFeedback.showToast(context, '检查完成 · 发现 ${res.updated} 部更新');
      } else if (res.checked == 0) {
        AppFeedback.showToast(context, '检查失败，请确认网络或书源状态', isError: true);
      } else {
        AppFeedback.showToast(context, '已是最新章节');
      }
    } finally {
      _checkingUpdates = false;
    }
  }

  Widget _buildBooksSliver(List<Book> books, bool isGridView, double bottomPad, SwipeCoordinator coordinator) {
    final pad = EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.sm, SoftSpacing.xl, bottomPad);
    final delegate = SliverChildBuilderDelegate((ctx, i) {
      final book = books[i];
      void onTap() => _selectionMode ? _toggleSelection(book.id) : _go('/reader/${book.id}');
      void onLongPress() => _selectionMode ? _toggleSelection(book.id) : _enterSelection(book);
      final selected = _selectedBookIds.contains(book.id);
      return isGridView
          ? ShelfGridBookCard(
              book: book, selectionMode: _selectionMode, isSelected: selected,
              onTapRead: onTap, onOpenActions: () => _openBookMenu(book), onLongPressSelect: onLongPress,
            )
          : ShelfListBookCard(
              book: book, coordinator: coordinator, selectionMode: _selectionMode, isSelected: selected,
              onTapRead: onTap, onOpenActions: () => _openBookMenu(book), onSwipeRemove: () => _removeBookWithUndo(book), onLongPressSelect: onLongPress,
            );
    }, childCount: books.length);

    return SliverPadding(
      padding: pad,
      sliver: isGridView
          ? SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, crossAxisSpacing: 14.0, mainAxisSpacing: 16.0, childAspectRatio: 0.56,
              ),
              delegate: delegate,
            )
          : SliverList(delegate: delegate),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final db = ref.watch(appDatabaseProvider);
    final coordinator = ref.watch(swipeCoordinatorProvider);
    final viewPrefs = ref.watch(shelfViewPrefsProvider);
    final hasTtsCapsule = ref.watch(ttsControllerProvider.select((s) => s.isActive));
    final baseBottomClearance = SoftSpacing.bottomClearance(hasTtsCapsule: hasTtsCapsule);
    final listBottomClearance = baseBottomClearance + (_selectionMode ? 88.0 : 0.0);

    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) { if (!didPop && _selectionMode) _exitSelection(); },
      child: SafeArea(
        bottom: false,
        child: StreamBuilder<List<Book>>(
          stream: db.watchShelfBooks(),
          builder: (context, booksSnap) {
            final allBooks = ShelfRepository.sortBooks(booksSnap.data ?? const <Book>[], viewPrefs.sortMode);
            return StreamBuilder<List<ShelfGroup>>(
              stream: db.watchShelfGroups(),
              builder: (context, groupsSnap) {
                final groups = groupsSnap.data ?? const <ShelfGroup>[];
                final activeGroupId = (_selectedGroupId != null && groups.any((g) => g.id == _selectedGroupId)) ? _selectedGroupId : null;
                if (_selectedGroupId != null && activeGroupId == null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _selectedGroupId != null) setState(() => _selectedGroupId = null); });
                }
                final groupCounts = <String, int>{};
                for (final b in allBooks) {
                  if (b.groupId != null) groupCounts[b.groupId!] = (groupCounts[b.groupId!] ?? 0) + 1;
                }
                final books = activeGroupId == null ? allBooks : allBooks.where((b) => b.groupId == activeGroupId).toList();
                final selectedBooks = books.where((b) => _selectedBookIds.contains(b.id)).toList();
                final allVisibleSelected = books.isNotEmpty && books.every((b) => _selectedBookIds.contains(b.id));

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    RefreshIndicator(
                      color: tokens.accent,
                      backgroundColor: tokens.card,
                      onRefresh: _checkShelfUpdates,
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(
                            child: _selectionMode
                                ? ShelfSelectionTopBar(
                                    selectedCount: selectedBooks.length, allVisibleSelected: allVisibleSelected, hasVisibleBooks: books.isNotEmpty,
                                    onCancel: _exitSelection, onToggleSelectAll: () => _toggleSelectAll(books), onInvertSelection: () => _invertSelection(books),
                                  )
                                : ShelfHeaderBar(
                                    isGridView: viewPrefs.isGridView,
                                    onTapSearch: () => _go('/discover', tab: true), onTapImport: () => _go('/import'), onTapSources: () => _go('/sources'),
                                    onToggleView: () { ref.read(swipeCoordinatorProvider).closeAll(); ref.read(shelfViewPrefsProvider.notifier).toggleGridView(); },
                                  ),
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: SoftSpacing.xl),
                              child: ShelfBentoBoard(db: db, books: allBooks, onTapStats: () => _go('/stats')),
                            ),
                          ),
                          if (allBooks.isNotEmpty || groups.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(top: SoftSpacing.lg),
                                child: ShelfGroupBar(
                                  groups: groups, selectedGroupId: activeGroupId, totalBookCount: allBooks.length, groupBookCounts: groupCounts,
                                  onSelectGroup: _selectGroup,
                                  onManageGroups: () => showShelfGroupManageSheet(context, db: db, groupBookCounts: groupCounts),
                                ),
                              ),
                            ),
                          if (books.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.md, SoftSpacing.xl, SoftSpacing.sm),
                                child: ShelfSortBar(
                                  currentMode: viewPrefs.sortMode,
                                  onSelect: (m) => ref.read(shelfViewPrefsProvider.notifier).setSortMode(m),
                                ),
                              ),
                            ),
                          if (booksSnap.connectionState == ConnectionState.waiting && !booksSnap.hasData)
                            SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator(color: tokens.accent)))
                          else if (books.isEmpty)
                            ShelfEmptyStateSliver(
                              isGroupEmpty: allBooks.isNotEmpty, bottomClearance: baseBottomClearance,
                              onDiscover: () => _go('/discover', tab: true), onImport: () => _go('/import'), onResetGroup: () => _selectGroup(null),
                            )
                          else
                            _buildBooksSliver(books, viewPrefs.isGridView, listBottomClearance, coordinator),
                        ],
                      ),
                    ),
                    if (_selectionMode)
                      ShelfBatchOverlay(
                        db: db, repo: ref.read(shelfRepositoryProvider), downloadManager: ref.read(downloadManagerProvider),
                        selectedBooks: selectedBooks, activeGroupId: activeGroupId, hasTtsCapsule: hasTtsCapsule, onCompleted: _exitSelection,
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
