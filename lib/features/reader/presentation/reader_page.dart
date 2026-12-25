import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers.dart';
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/bookmark_dao.dart';
import '../../../core/platform/host_bridge.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../sync/webdav_auto_sync_scheduler.dart';
import '../../tts/tts_controller.dart';
import '../domain/annotation_styles.dart';
import '../domain/chinese_variant_converter.dart';
import '../domain/purge_rule_repository.dart';
import '../engine/chapter_media_protocol.dart';
import '../engine/page_models.dart';
import '../engine/reader_page_slot.dart';
import 'reader_annotation_controller.dart';
import 'reader_body_view.dart';
import 'reader_bookmark_helper.dart';
import 'reader_gap_supplement_helper.dart';
import 'reader_image_viewer_sheet.dart';
import 'reader_pager_views.dart';
import 'reader_session_controller.dart';
import 'reader_settings_provider.dart';
import 'reader_sheets_launcher.dart';
import 'reader_text_hit_tester.dart';
import 'reader_tts_binding.dart';

part 'reader_page_body_builder.dart';

/// 沉浸纸感阅读器主视图（宿主机控制 + 生命周期计时 + 翻页视口装配，≤ 350 行）
class ReaderPage extends ConsumerStatefulWidget {
  const ReaderPage({
    super.key,
    required this.bookId,
    this.initialChapterIndex,
    this.initialCharOffset,
    this.bookTitle,
    this.bookAuthor,
  });

  final String bookId;
  final int? initialChapterIndex;
  final int? initialCharOffset;
  final String? bookTitle;
  final String? bookAuthor;

  @override
  ConsumerState<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends ConsumerState<ReaderPage>
    with WidgetsBindingObserver {
  final GlobalKey<ReaderPagerViewsState> _pagerKey = GlobalKey();
  late final ReaderSessionController _session;
  late final ReaderAnnotationController _annCtrl;
  final ReaderGapSupplementController _gapCtrl = ReaderGapSupplementController();
  late final TtsController _ttsNotifier;
  late final WebdavAutoSyncController _webdavAutoSync;
  late final Stream<List<Bookmark>> _bookmarksStream;
  late final Stream<List<Annotation>> _annotationsStream;
  late final ProviderSubscription<TtsState> _ttsSub;
  late final ProviderSubscription<ReaderSettingsState> _settingsSub;
  late final ProviderSubscription<WebdavAutoSyncState> _webdavSyncSub;
  WebdavAutoSyncState _webdavSyncState = const WebdavAutoSyncState();
  StreamSubscription<VolumeKeyEvent>? _volumeSub;

  bool _menuVisible = false, _sheetOpen = false;
  bool? _lastIntercept, _lastKeepOn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _volumeSub = HostBridge.instance.volumeKeyStream.listen(_onVolumeKey);
    _ttsNotifier = ref.read(ttsControllerProvider.notifier);
    _webdavAutoSync = ref.read(webdavAutoSyncControllerProvider.notifier);
    _webdavSyncSub = ref.listenManual<WebdavAutoSyncState>(
      webdavAutoSyncControllerProvider,
      (_, next) => _webdavSyncState = next,
      fireImmediately: true,
    );
    final db = ref.read(appDatabaseProvider);
    _bookmarksStream = db.watchBookmarksByBook(widget.bookId);
    _annotationsStream = db.watchBookAnnotations(widget.bookId);
    _session = ReaderSessionController(bookId: widget.bookId, ref: ref, db: db);
    _annCtrl = ReaderAnnotationController(db: db, bookId: widget.bookId);
    _ttsSub = ref.listenManual<TtsState>(ttsControllerProvider, (_, next) {
      if (!mounted) return;
      if (next.isActive &&
          next.bookId == widget.bookId &&
          !next.isReaderAttached) {
        ReaderTtsBinding.attach(
          owner: this,
          tts: _ttsNotifier,
          session: _session,
          onLocate: (chIdx, offset) =>
              _locateReader(chIdx, offset, animate: true),
        );
      }
    });
    _settingsSub = ref.listenManual<ReaderSettingsState>(
      readerSettingsProvider,
      (prev, next) {
        if (!mounted || prev == null) return;
        if (prev.chineseVariant != next.chineseVariant ||
            prev.purgeRulesVersion != next.purgeRulesVersion) {
          _pagerKey.currentState?.clearPictureCache();
          unawaited(_session.reloadCurrentChapterForTransform());
        }
      },
    );
    final initialTts = ref.read(ttsControllerProvider);
    if (!initialTts.isActive || initialTts.bookId == widget.bookId) {
      ReaderTtsBinding.attach(
        owner: this,
        tts: _ttsNotifier,
        session: _session,
        onLocate: (chIdx, offset) => _locateReader(chIdx, offset, animate: true),
        deferStateNotify: true,
      );
    }
    unawaited(_bootstrapAndSyncTts());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ttsSub.close();
    _settingsSub.close();
    _webdavSyncSub.close();
    // 退出阅读器仅脱离回调，若当前处于活跃听书态绝不调用 ttsStop，实现后台无缝续播
    _ttsNotifier.detachReader(this, deferStateNotify: true);
    _volumeSub?.cancel();
    HostBridge.instance.setVolumeKeyIntercept(false);
    HostBridge.instance.keepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _annCtrl.dispose();
    _gapCtrl.dispose();
    _session.dispose();
    // 仅在启用且已配置 WebDAV 时触发防抖同步，避免未配置环境下挂起无用 Timer
    if (_webdavSyncState.enabled &&
        _webdavSyncState.onReaderExit &&
        _webdavSyncState.isConfigured) {
      try {
        _webdavAutoSync.notifyReaderExited();
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    state == AppLifecycleState.resumed
        ? _session.resumeReadingTimer()
        : _session.pauseReadingTimer();
  }

  void _syncHostControls(
    ReaderSettingsState settings, {
    required bool isTtsActive,
  }) {
    final allowIntercept = settings.volumeKeyPaging &&
        !_menuVisible &&
        !_sheetOpen &&
        !_annCtrl.isOverlayActive &&
        !isTtsActive &&
        !_session.loading &&
        _session.errorMsg == null;
    if (_lastIntercept != allowIntercept) {
      _lastIntercept = allowIntercept;
      HostBridge.instance.setVolumeKeyIntercept(allowIntercept);
    }
    if (_lastKeepOn != settings.keepScreenOn) {
      _lastKeepOn = settings.keepScreenOn;
      HostBridge.instance.keepScreenOn(settings.keepScreenOn);
    }
  }

  void _onVolumeKey(VolumeKeyEvent event) {
    final tts = ref.read(ttsControllerProvider);
    final isTtsActive = tts.isActive && tts.bookId == widget.bookId;
    if (!mounted ||
        _session.loading ||
        _session.errorMsg != null ||
        _menuVisible ||
        _sheetOpen ||
        _annCtrl.isOverlayActive ||
        isTtsActive) {
      return;
    }
    event == VolumeKeyEvent.down
        ? _pagerKey.currentState?.turnNextAnimated()
        : _pagerKey.currentState?.turnPrevAnimated();
  }

  void _setMenuVisible(bool visible) {
    if (visible) _annCtrl.clearSelection();
    if (_menuVisible == visible) return;
    setState(() => _menuVisible = visible);
    SystemChrome.setEnabledSystemUIMode(
      visible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    );
  }

  Future<void> _runWithSheetGuard(Future<void> Function() task) async {
    setState(() => _sheetOpen = true);
    await task();
    if (mounted) setState(() => _sheetOpen = false);
  }

  Future<void> _locateReader(
    int chapterIndex,
    int charOffset, {
    bool animate = false,
  }) async {
    _annCtrl.clearSelection();
    final isScroll =
        ref.read(readerSettingsProvider).turnMode == PageTurnMode.scroll;
    final sameChapterInBlocks = isScroll &&
        !_session.loading &&
        _session.errorMsg == null &&
        chapterIndex == _session.chapterIndex &&
        _session.scrollBlocks.any((b) => b.chapterIndex == chapterIndex);
    final expectedSeq = _session.jumpSequence + 1;
    await _session.jumpToLocation(
      chapterIndex,
      charOffset,
      animateScroll: animate,
      emitScrollCommand: !sameChapterInBlocks,
    );
    if (sameChapterInBlocks &&
        mounted &&
        _session.jumpSequence == expectedSeq &&
        !_session.loading &&
        _session.errorMsg == null &&
        _session.chapterIndex == chapterIndex) {
      _pagerKey.currentState
          ?.scrollToLocation(chapterIndex, charOffset, animate: animate);
    }
  }

  Future<void> _jumpToBookmark(int listIndex, int charOffset) async {
    if (listIndex < 0 || listIndex >= _session.chapters.length) return;
    _setMenuVisible(false);
    await _locateReader(listIndex, charOffset);
  }

  Future<void> _jumpToSearchHit(int chapterKey, int charOffset) async {
    final targetIdx = _resolveChapterListIndex(chapterKey);
    if (targetIdx < 0) return;
    _setMenuVisible(false);
    await _locateReader(targetIdx, charOffset);
  }

  Future<void> _handleSourceSwitched({
    required Book? updatedBook,
    required List<Chapter> updatedChapters,
    required int jumpIndex,
    required String ruleName,
  }) async {
    final curTts = ref.read(ttsControllerProvider);
    if (curTts.isActive && curTts.bookId == widget.bookId) {
      await _ttsNotifier.stop();
    }
    if (!mounted) return;
    _pagerKey.currentState?.clearPictureCache();
    _gapCtrl.cancelActive();
    _gapCtrl.resetDismissed();
    _session.updateSourceData(updatedBook, updatedChapters);
    _setMenuVisible(false);
    await _session.loadChapter(jumpIndex);
    if (!mounted) return;
    AppFeedback.showToast(context, '已切换至 $ruleName');
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(readerSettingsProvider);
    final tts = ref.watch(ttsControllerProvider);
    final ttsForBook = tts.isActive && tts.bookId == widget.bookId;
    final systemBrightness = MediaQuery.platformBrightnessOf(context);
    final paper = settings.effectiveTheme(systemBrightness);
    final overlayStyle =
        (paper.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: StreamBuilder<List<Bookmark>>(
        stream: _bookmarksStream,
        builder: (context, bookmarkSnap) {
          final bookmarks = bookmarkSnap.data ?? const <Bookmark>[];
          return StreamBuilder<List<Annotation>>(
            stream: _annotationsStream,
            builder: (context, annSnap) {
              final annotations = annSnap.data ?? const <Annotation>[];
              return AnimatedBuilder(
                animation: Listenable.merge([_session, _annCtrl, _gapCtrl]),
                builder: (context, _) {
                  _syncHostControls(settings, isTtsActive: ttsForBook);
                  return PopScope(
                    canPop: !_menuVisible && !_annCtrl.hasSelection,
                    onPopInvokedWithResult: (didPop, _) {
                      if (!didPop) {
                        if (_annCtrl.hasSelection) {
                          _annCtrl.clearSelection();
                        } else if (_menuVisible) {
                          _setMenuVisible(false);
                        }
                      }
                    },
                    child: Scaffold(
                      resizeToAvoidBottomInset: false,
                      backgroundColor: paper.background,
                      body: LayoutBuilder(
                        builder: (context, constraints) => _buildBody(
                          context: context,
                          constraints: constraints,
                          settings: settings,
                          tts: tts,
                          ttsForBook: ttsForBook,
                          systemBrightness: systemBrightness,
                          paper: paper,
                          bookmarks: bookmarks,
                          annotations: annotations,
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
