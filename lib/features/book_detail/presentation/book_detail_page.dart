import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/components/ambient_background.dart';
import '../../../design_system/components/empty_error_view.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../../reader/presentation/reader_download_sheet.dart';
import '../../reader/presentation/reader_gap_supplement_helper.dart';
import '../../reader/presentation/reader_source_sheet.dart';
import '../../sources/domain/book_match_models.dart';
import 'book_detail_custom_actions.dart';
import 'book_detail_loader.dart';
import 'book_detail_sections.dart';
import 'book_detail_tiles.dart';

/// 书籍详情页（污损自愈擦净、旧书自动补全简介与最新更新时间，≤ 350 行）
class BookDetailPage extends ConsumerStatefulWidget {
  const BookDetailPage({super.key, this.aggregatedMatch, this.bookId});

  final AggregatedBookMatch? aggregatedMatch;
  final String? bookId;

  @override
  ConsumerState<BookDetailPage> createState() => _BookDetailPageState();
}

class _BookDetailPageState extends ConsumerState<BookDetailPage> {
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _headerKey = GlobalKey();
  final ReaderGapSupplementController _gapCtrl = ReaderGapSupplementController();

  Book? _book;
  List<Chapter> _chapters = const [];
  String _sourceName = '';
  bool _loading = true;
  bool _refreshingMeta = false;
  bool _didAutoRefreshOnce = false;
  String? _errorMsg;
  bool _introExpanded = false;
  bool _descending = false;
  bool _processingCustom = false;
  int _loadEpoch = 0;

  String get _resolvedBookId =>
      widget.bookId ?? widget.aggregatedMatch?.canonicalBookId ?? '';

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  @override
  void dispose() {
    _gapCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDetail() async {
    final req = ++_loadEpoch;
    setState(() {
      _loading = true;
      _errorMsg = null;
    });

    try {
      final local = await BookDetailLoader.loadLocal(
        ref: ref,
        bookId: _resolvedBookId,
        aggregatedMatch: widget.aggregatedMatch,
      );
      if (!mounted || req != _loadEpoch) return;

      final currentBook = local.book;
      if (currentBook != null &&
          (local.chapters.isNotEmpty || currentBook.sourceId == kLocalBookSourceId)) {
        final needBgRefresh =
            BookDetailLoader.needsMetaRepair(currentBook) && !_didAutoRefreshOnce;
        setState(() {
          _book = currentBook;
          _chapters = local.chapters;
          _sourceName = local.sourceName;
          _loading = false;
          _refreshingMeta = needBgRefresh;
        });
        if (needBgRefresh) {
          _didAutoRefreshOnce = true;
          await _refreshFromNetwork(existing: currentBook, req: req);
        }
        return;
      }

      await _refreshFromNetwork(existing: currentBook, req: req);
    } catch (_) {
      if (mounted && req == _loadEpoch) {
        setState(() {
          _loading = false;
          _refreshingMeta = false;
          _errorMsg = '书籍目录加载失败，请检查网络或尝试换源';
        });
      }
    }
  }

  Future<void> _refreshFromNetwork({
    Book? existing,
    int? req,
    bool manual = false,
  }) async {
    final epoch = req ?? ++_loadEpoch;
    if (manual && mounted) setState(() => _refreshingMeta = true);

    try {
      final result = await BookDetailLoader.fetchAndHealFromNetwork(
        ref: ref,
        bookId: _resolvedBookId,
        aggregatedMatch: widget.aggregatedMatch,
        existing: existing,
      );
      if (!mounted || epoch != _loadEpoch) return;
      if (result == null) {
        setState(() {
          _loading = false;
          _refreshingMeta = false;
          if (_book == null) _errorMsg = '当前书源记录无效，请切换其他书源';
        });
        return;
      }
      setState(() {
        _book = result.book;
        _chapters = result.chapters;
        _sourceName = result.sourceName;
        _loading = false;
        _refreshingMeta = false;
      });
      if (manual) AppFeedback.showToast(context, '已刷新书籍简介与最新目录');
    } catch (_) {
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _loading = false;
        _refreshingMeta = false;
        if (_book == null) _errorMsg = '书籍目录加载失败，请检查网络或尝试换源';
      });
      if (manual) AppFeedback.showToast(context, '刷新失败，请检查网络或换源');
    }
  }

  Future<void> _toggleShelf() async {
    final b = _book;
    if (b == null) return;
    if (b.isInShelf && b.sourceId == kLocalBookSourceId) {
      final confirmed = await BookDetailLoader.confirmRemoveLocalBook(context, b.title);
      if (!confirmed || !mounted) return;
      await ref.read(shelfRepositoryProvider).purgeBookData(b.id);
      if (!mounted) return;
      AppFeedback.showToast(context, '已移出并清理本地藏书数据');
      Navigator.of(context).pop();
      return;
    }
    final next = !b.isInShelf;
    await ref.read(shelfRepositoryProvider).setInShelf(b.id, next);
    final updated = await ref.read(appDatabaseProvider).getBookById(b.id);
    if (mounted && updated != null) {
      setState(() => _book = updated);
      AppFeedback.showToast(context, next ? '已加入书架' : '已移出书架');
    }
  }

  Future<void> _openSourceSwitcher() async {
    final b = _book;
    if (b == null) return;
    await ReaderSourceSheet.show(
      context,
      bookTitle: b.title,
      bookAuthor: b.author,
      currentSourceId: b.sourceId,
      onSelectSource: (rule, hit, chapters) async {
        _gapCtrl.cancelActive();
        final switched = await BookDetailLoader.applySwitchedSource(
          ref: ref,
          oldBook: b,
          rule: rule,
          hit: hit,
          chapters: chapters,
        );
        if (!mounted) return;
        setState(() {
          _book = switched.book;
          _chapters = switched.chapters;
          _sourceName = switched.sourceName;
          _refreshingMeta = false;
          _introExpanded = false;
        });
        AppFeedback.showToast(context, '已换源至 ${rule.name}');
      },
    );
  }

  String _resolveLatestChapterTitle(Book book) =>
      book.latestChapterTitle.trim().isNotEmpty
          ? book.latestChapterTitle.trim()
          : (_chapters.isNotEmpty ? _chapters.last.title : '');

  void _applyBookUpdate(({Book book, List<Chapter>? chapters}) res) {
    if (!mounted) return;
    setState(() {
      _book = res.book;
      if (res.chapters != null) _chapters = res.chapters!;
    });
  }

  Future<void> _openCustomSheet(Book book, {bool coverOnly = false}) async {
    if (_processingCustom) return;
    setState(() => _processingCustom = true);
    try {
      await BookDetailCustomActions.showActionsSheet(
        context, book: book, db: ref.read(appDatabaseProvider),
        fileStore: ref.read(chapterFileStoreProvider), importService: ref.read(localImportServiceProvider),
        coverOnly: coverOnly, onBookUpdated: _applyBookUpdate,
      );
    } finally {
      if (mounted) setState(() => _processingCustom = false);
    }
  }

  Future<void> _triggerLocalAction(Book book) async {
    if (_processingCustom) return;
    setState(() => _processingCustom = true);
    try {
      final res = await BookDetailCustomActions.handleLocalBookAction(
        context, book: book, db: ref.read(appDatabaseProvider),
        fileStore: ref.read(chapterFileStoreProvider), importService: ref.read(localImportServiceProvider),
      );
      if (res != null) _applyBookUpdate((book: res.book, chapters: res.chapters));
    } finally {
      if (mounted) setState(() => _processingCustom = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final book = _book;
    final isLocal = book != null && book.sourceId == kLocalBookSourceId;
    return Scaffold(
      body: AmbientBackground(
        child: SafeArea(
          child: Column(children: [
            Row(children: [
              Expanded(
                child: BookDetailTopBar(
                  hasBook: book != null, isLocal: isLocal, refreshingMeta: _refreshingMeta, sourceName: _sourceName,
                  onBack: () => Navigator.of(context).pop(),
                  onRefresh: _refreshingMeta || book == null ? null : () => _refreshFromNetwork(existing: book, manual: true),
                  onSwitchSource: _openSourceSwitcher,
                ),
              ),
              if (book != null)
                Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: IconButton(
                    tooltip: '更多操作',
                    constraints: const BoxConstraints(minWidth: 40.0, minHeight: 40.0),
                    onPressed: _processingCustom ? null : () => _openCustomSheet(book),
                    icon: Icon(Icons.more_horiz_rounded, color: tokens.textPrimary),
                  ),
                ),
            ]),
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(color: tokens.accent))
                  : _errorMsg != null || book == null
                      ? EmptyErrorView(icon: Icons.cloud_off_rounded, title: '详情加载失败', description: _errorMsg, actionLabel: '重试', onAction: _loadDetail)
                      : _buildBody(context, book),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _pushAndReload(String route) async {
    await context.push(route);
    _loadDetail();
  }

  Widget _buildBody(BuildContext context, Book book) {
    final isLocal = book.sourceId == kLocalBookSourceId;
    final displayChapters = _descending ? _chapters.reversed.toList() : _chapters;
    return CustomScrollView(
      controller: _scrollCtrl,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(SoftSpacing.xl, SoftSpacing.sm, SoftSpacing.xl, SoftSpacing.lg),
          sliver: SliverToBoxAdapter(
            child: KeyedSubtree(
              key: _headerKey,
              child: BookDetailHeaderSection(
                book: book, chapterCount: _chapters.length, sourceName: _sourceName,
                latestChapterTitle: _resolveLatestChapterTitle(book), refreshingMeta: _refreshingMeta,
                introExpanded: _introExpanded, descending: _descending, onToggleShelf: _toggleShelf,
                onOpenDownload: () => ReaderDownloadSheet.show(
                  context, bookId: book.id, bookTitle: book.title,
                  totalChapters: _chapters.length, currentChapterIndex: book.currentChapterIndex,
                ),
                onStartReading: _chapters.isEmpty ? null : () => _pushAndReload('/reader/${book.id}'),
                onTapLatestChapter: _chapters.isEmpty ? null : () => _pushAndReload('/reader/${book.id}?chapter=${_chapters.length - 1}'),
                onToggleIntro: () => setState(() => _introExpanded = !_introExpanded),
                onTapCover: _processingCustom ? null : () => _openCustomSheet(book, coverOnly: true),
                onLocalAction: isLocal && !_processingCustom ? () => _triggerLocalAction(book) : null,
                onLocateCurrent: () => BookDetailCustomActions.scrollToCurrentChapter(
                  scrollCtrl: _scrollCtrl, headerKey: _headerKey, displayChapters: displayChapters, book: book,
                ),
                onToggleOrder: () => setState(() => _descending = !_descending),
                gapBanner: ReaderGapSupplementHelper.buildDetailGapBanner(
                  context: context, ref: ref, book: book, chapters: _chapters, controller: _gapCtrl,
                  onApplied: (b, chs) => _applyBookUpdate((book: b, chapters: chs)),
                ),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.only(bottom: SoftSpacing.xxl),
          sliver: SliverFixedExtentList.builder(
            itemExtent: BookDetailChapterTile.rowExtent,
            itemCount: displayChapters.length,
            itemBuilder: (_, i) {
              final ch = displayChapters[i];
              return BookDetailChapterTile(
                chapter: ch,
                isCurrent: book.hasEverRead && ch.chapterIndex == book.currentChapterIndex,
                showDivider: i < displayChapters.length - 1,
                onTap: () => _pushAndReload('/reader/${book.id}?chapter=${ch.chapterIndex}'),
              );
            },
          ),
        ),
      ],
    );
  }
}
