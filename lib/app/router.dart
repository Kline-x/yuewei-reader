import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/database/app_database.dart';
import '../core/database/reading_stats_dao.dart';
import '../design_system/components/ambient_background.dart';
import '../design_system/components/sublime_floating_dock.dart';
import '../design_system/feedback/app_feedback.dart';
import '../features/book_detail/presentation/book_detail_page.dart';
import '../features/discover/presentation/discover_page.dart';
import '../features/local_import/presentation/import_and_transfer_page.dart';
import '../features/reader/presentation/reader_page.dart';
import '../features/settings/presentation/settings_page.dart';
import '../features/shelf/presentation/shelf_page.dart';
import '../features/sources/domain/book_match_models.dart';
import '../features/sources/presentation/sources_page.dart';
import '../features/stats/domain/reading_stats_models.dart';
import '../features/stats/presentation/all_notes_page.dart';
import '../features/stats/presentation/reading_stats_page.dart';
import '../features/sync/presentation/sync_and_backup_page.dart';
import '../features/tts/global_tts_mini_capsule.dart';
import '../features/tts/tts_controller.dart';
import 'providers.dart';

final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: '/shelf',
    routes: [
      StatefulShellRoute.indexedStack(
        pageBuilder: (context, state, navigationShell) {
          return NoTransitionPage(
            key: state.pageKey,
            child: RootShell(navigationShell: navigationShell),
          );
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/shelf',
                builder: (_, _) => const ShelfPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/discover',
                builder: (_, _) => const DiscoverPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, _) => const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/stats',
        parentNavigatorKey: _rootNavigatorKey,
        pageBuilder: (_, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 240),
          child: const _StatsRoutePage(),
          transitionsBuilder: (_, animation, _, child) {
            return SlideTransition(
              position: animation.drive(
                Tween<Offset>(
                  begin: const Offset(1.0, 0.0),
                  end: Offset.zero,
                ).chain(CurveTween(curve: Curves.easeOutCubic)),
              ),
              child: child,
            );
          },
        ),
      ),
      GoRoute(
        path: '/notes',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (_, _) => const _NotesRoutePage(),
      ),
      GoRoute(
        path: '/sources',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (_, _) => const SourcesPage(),
      ),
      GoRoute(
        path: '/sync',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (_, _) => const SyncAndBackupPage(),
      ),
      GoRoute(
        path: '/import',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (_, _) => const ImportAndTransferPage(),
      ),
      GoRoute(
        path: '/book',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (_, state) => BookDetailPage(
          bookId: state.uri.queryParameters['id'],
          aggregatedMatch: state.extra as AggregatedBookMatch?,
        ),
      ),
      GoRoute(
        path: '/reader/:bookId',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (_, state) => ReaderPage(
          bookId: state.pathParameters['bookId']!,
          initialChapterIndex:
              int.tryParse(state.uri.queryParameters['chapter'] ?? ''),
          initialCharOffset:
              int.tryParse(state.uri.queryParameters['offset'] ?? ''),
        ),
      ),
    ],
  );
});

/// 阅微主导航外壳：
/// 1. AmbientBackground + 透明 Scaffold(resizeToAvoidBottomInset: false)；
/// 2. 软键盘弹出自动滑落隐藏 FloatingDock，彻底杜绝底栏被键盘顶到屏幕中间；
/// 3. 返回键先切回书架再双击退出防误触；切 Tab 自动复位左滑条并收起键盘焦点。
class RootShell extends ConsumerStatefulWidget {
  const RootShell({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<RootShell> createState() => _RootShellState();
}

class _RootShellState extends ConsumerState<RootShell> {
  DateTime? _lastBackAt;

  static const _dockItems = [
    DockNavItem(
      label: '书架',
      icon: Icons.collections_bookmark_outlined,
      activeIcon: Icons.collections_bookmark_rounded,
    ),
    DockNavItem(
      label: '探索',
      icon: Icons.explore_outlined,
      activeIcon: Icons.explore_rounded,
    ),
    DockNavItem(
      label: '设置',
      icon: Icons.tune_outlined,
      activeIcon: Icons.tune_rounded,
    ),
  ];

  void _onTabTap(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    ref.read(swipeCoordinatorProvider).closeAll();
    AppFeedback.dismissSnackBar(context);
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  void _handleBack() {
    FocusManager.instance.primaryFocus?.unfocus();
    ref.read(swipeCoordinatorProvider).closeAll();
    if (widget.navigationShell.currentIndex != 0) {
      widget.navigationShell.goBranch(0);
      return;
    }
    final now = DateTime.now();
    if (_lastBackAt == null ||
        now.difference(_lastBackAt!) > const Duration(seconds: 2)) {
      _lastBackAt = now;
      AppFeedback.showToast(context, '再按一次退出阅微');
      return;
    }
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 40.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: AmbientBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          body: Stack(
            fit: StackFit.expand,
            children: [
              widget.navigationShell,
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: keyboardVisible,
                  child: AnimatedSlide(
                    offset: keyboardVisible
                        ? const Offset(0, 2.2)
                        : Offset.zero,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const GlobalTtsMiniCapsule(),
                        SublimeFloatingDock(
                          items: _dockItems,
                          currentIndex: widget.navigationShell.currentIndex,
                          onTap: _onTabTap,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatsRoutePage extends ConsumerStatefulWidget {
  const _StatsRoutePage();

  @override
  ConsumerState<_StatsRoutePage> createState() => _StatsRoutePageState();
}

class _StatsRoutePageState extends ConsumerState<_StatsRoutePage> {
  AppDatabase? _boundDb;
  late Future<List<ReadingSessionSample>> Function() _loadSamples;
  Stream<void>? _refreshSignal;

  void _ensureBound(AppDatabase db) {
    if (identical(_boundDb, db)) return;
    _boundDb = db;
    _loadSamples = () async {
      final rows = await db.getAllReadingSessionSamples();
      return rows
          .map(
            (e) => ReadingSessionSample(
              bookId: e.bookId,
              bookTitle: e.bookTitle,
              bookAuthor: e.bookAuthor,
              startedAtMs: e.startedAtMs,
              durationSeconds: e.durationSeconds,
            ),
          )
          .toList(growable: false);
    };
    _refreshSignal = db.watchReadingSessionSamples().map((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(appDatabaseProvider);
    _ensureBound(db);
    final hasTtsCapsule =
        ref.watch(ttsControllerProvider.select((s) => s.isActive));
    return ReadingStatsPage(
      loadSamples: _loadSamples,
      refreshSignal: _refreshSignal,
      hasTtsCapsule: hasTtsCapsule,
      onOpenAllNotes: () => context.push('/notes'),
      onOpenBook: (rank) async {
        final book = await db.getBookById(rank.bookId);
        if (!context.mounted) return;
        if (book == null || !book.isInShelf) {
          AppFeedback.showInfo(context, '该书已移出书架，仅保留历史阅读时长');
          return;
        }
        context.push('/reader/${rank.bookId}');
      },
    );
  }
}

/// 跨书笔记中心顶层路由页（拦截离架书籍跳阅读器，在架书直达对应章节与偏移）
class _NotesRoutePage extends ConsumerWidget {
  const _NotesRoutePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(appDatabaseProvider);
    final hasTtsCapsule =
        ref.watch(ttsControllerProvider.select((s) => s.isActive));
    return AllNotesPage(
      db: db,
      hasTtsCapsule: hasTtsCapsule,
      onOpenNoteInReader: (item) async {
        final ann = item.annotation;
        final book = await db.getBookById(ann.bookId);
        if (!context.mounted) return;
        if (book == null || !book.isInShelf) {
          AppFeedback.showInfo(context, '该书已移出书架，仅保留历史笔记内容');
          return;
        }
        context.push(
          '/reader/${book.id}?chapter=${ann.chapterIndex}&offset=${ann.startOffset}',
        );
      },
    );
  }
}
