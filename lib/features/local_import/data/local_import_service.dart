import 'dart:io';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import '../../../core/database/annotation_dao.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/bookmark_dao.dart';
import '../../../core/storage/chapter_asset_store.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../sources/domain/book_match_models.dart';
import '../engine/charset_and_txt_parser.dart';
import '../engine/epub_book_parser.dart';
import '../engine/image_dimension_probe.dart';
import '../engine/txt_split_preview.dart';

/// 本地 TXT / EPUB 书籍导入服务（幂等防重入 + 图文资产落盘 + 自定义分章/重分章 + 批注书签重映射）
class LocalImportService {
  LocalImportService({required this.db, required this.fileStore, this.maxFileBytes = maxImportFileBytes});

  static const int maxImportFileBytes = 120 * 1024 * 1024;
  static const int maxCoverBytes = 25 * 1024 * 1024;
  static const int _ioBatchSize = 16;

  final AppDatabase db;
  final ChapterFileStore fileStore;
  final int maxFileBytes;

  /// 根据文件字节生成幂等 `local_<shortHash>` 主键，防止重复导入产生多条书架记录
  static String computeBookId(List<int> bytes) {
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final b in bytes) {
      h1 ^= b;
      h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 << 5) | (h2 >>> 27)) & 0xFFFFFFFF;
      h2 ^= (b + 0x517cc1b7) & 0xFFFFFFFF;
    }
    h1 ^= bytes.length & 0xFFFFFFFF;
    h2 ^= (bytes.length * 0x85ebca6b) & 0xFFFFFFFF;
    return 'local_${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  /// 从本地沙盒临时路径读取并导入 TXT / EPUB（超 120MB 拦截，结束后自动清理 picked_books/ 副本）
  Future<Book> importFromFile(
    String filePath, {
    String? originalFileName,
    String? customPattern,
    int autoSliceChars = CharsetAndTxtParser.defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) async {
    final file = File(filePath);
    try {
      if (!await file.exists()) throw FileSystemException('本地书籍文件不存在', filePath);
      if (await file.length() > maxFileBytes) {
        throw const FormatException('所选书籍文件超过 120MB 上限，暂不支持导入');
      }
      final bytes = await file.readAsBytes();
      final name = (originalFileName != null && originalFileName.trim().isNotEmpty)
          ? originalFileName.trim()
          : p.basename(filePath);
      return await importFromBytes(
        name,
        bytes,
        customPattern: customPattern,
        autoSliceChars: autoSliceChars,
        forceAutoSlice: forceAutoSlice,
      );
    } finally {
      await _cleanupPickedTempCopy(file);
    }
  }

  /// 仅清理位于沙盒临时目录 picked_books/ 路径段下的源拷贝副本，杜绝沙盒磁盘泄漏
  static Future<void> _cleanupPickedTempCopy(File file) async {
    try {
      if (!p.split(file.path).contains('picked_books')) return;
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// 从原始字节流解析并导入本地书籍（同时供原生选择器与 Wi-Fi 传书复用）
  Future<Book> importFromBytes(
    String fileName,
    List<int> bytes, {
    String? customPattern,
    int autoSliceChars = CharsetAndTxtParser.defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) {
    return reparseBookFromBytes(
      bookId: computeBookId(bytes),
      fileName: fileName,
      bytes: bytes,
      customPattern: customPattern,
      autoSliceChars: autoSliceChars,
      forceAutoSlice: forceAutoSlice,
    );
  }

  /// 使用原始字节流对指定 `bookId` 重新解析并入库（保留分组、进度及书签批注重映射）
  Future<Book> reparseBookFromBytes({
    required String bookId,
    required String fileName,
    required List<int> bytes,
    String? customPattern,
    int autoSliceChars = CharsetAndTxtParser.defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) async {
    if (bytes.isEmpty) throw const FormatException('所选文件为空，无法导入');
    if (bytes.length > maxFileBytes) throw const FormatException('所选书籍文件超过 120MB 上限，暂不支持导入');

    final isEpub = _looksLikeEpub(fileName, bytes);
    final parsed = isEpub
        ? await EpubBookParser.parseInIsolate(bytes: bytes, fileName: fileName)
        : await CharsetAndTxtParser.parseInIsolate(
            bytes: bytes,
            fileName: fileName,
            customPattern: customPattern,
            autoSliceChars: autoSliceChars,
            forceAutoSlice: forceAutoSlice,
          );
    if (parsed.chapters.isEmpty) throw const FormatException('未能从文件中解析出可读章节正文');

    String? savedCoverPath;
    if (parsed.coverBytes != null && parsed.coverBytes!.isNotEmpty) {
      savedCoverPath = await fileStore.saveBookCoverBytes(bookId, parsed.coverBytes!, ext: parsed.coverExt);
    }
    final existing = await db.getBookById(bookId);
    return _persistParsedBook(bookId: bookId, parsed: parsed, existing: existing, overrideCoverPath: savedCoverPath);
  }

  /// 读取已有本地 TXT 缓存文本片段用于分章预览（不改动磁盘与数据库）
  Future<String> loadCachedTxtBookText(String bookId, {int? maxChars}) async {
    await _requireLocalTxtBook(bookId, actionDesc: '分章预览');
    final oldChapters = await db.getChaptersByBook(bookId);
    return _assembleTxtFromCache(bookId, oldChapters, maxChars: maxChars);
  }

  /// 对已导入的本地 TXT 藏书按新规则重新分章（保留分组、阅读进度，并同步重映射书签与批注）
  Future<Book> resplitExistingTxtBook(
    String bookId, {
    String? customPattern,
    int autoSliceChars = CharsetAndTxtParser.defaultAutoSliceChars,
    bool forceAutoSlice = false,
  }) async {
    final existing = await _requireLocalTxtBook(bookId, actionDesc: '重新分章');
    final oldChapters = await db.getChaptersByBook(bookId);
    final rawText = await _assembleTxtFromCache(bookId, oldChapters);
    if (rawText.trim().isEmpty) throw const FormatException('本地章节缓存缺失，无法重新分章');

    final parsed = await CharsetAndTxtParser.parseTextInIsolate(
      text: rawText,
      title: existing.title,
      author: existing.author == '本地文档' ? '' : existing.author,
      customPattern: customPattern,
      autoSliceChars: autoSliceChars,
      forceAutoSlice: forceAutoSlice,
    );
    if (parsed.chapters.isEmpty) throw const FormatException('未能按当前分章规则切分出有效章节');
    return _persistParsedBook(bookId: bookId, parsed: parsed, existing: existing, preserveExistingMeta: true);
  }

  /// 为指定本地藏书更新自定义封面图片并持久化至沙盒相对路径
  Future<Book> updateBookCoverBytes({required String bookId, required List<int> bytes, String ext = '.jpg'}) async {
    if (bytes.isEmpty) throw const FormatException('封面图片数据为空');
    if (bytes.length > maxCoverBytes) throw const FormatException('封面图片超过 25MB 上限');
    if (await db.getBookById(bookId) == null) throw StateError('书籍不存在，无法更换封面: $bookId');
    final resolvedExt = ImageDimensionProbe.detectImageExtension(bytes) ?? ext;
    final coverPath = await fileStore.saveBookCoverBytes(bookId, bytes, ext: resolvedExt);
    await (db.update(db.books)..where((t) => t.id.equals(bookId))).write(
      BooksCompanion(coverUrl: Value(coverPath), updatedAt: Value(DateTime.now())),
    );
    return (await db.getBookById(bookId))!;
  }

  Future<Book> _requireLocalTxtBook(String bookId, {required String actionDesc}) async {
    final existing = await db.getBookById(bookId);
    if (existing == null) throw StateError('本地藏书不存在: $bookId');
    if (existing.sourceId != kLocalBookSourceId || existing.category == 'EPUB 藏书') {
      throw FormatException('仅支持对本地 TXT 藏书进行$actionDesc');
    }
    return existing;
  }

  Future<String> _assembleTxtFromCache(String bookId, List<Chapter> oldChapters, {int? maxChars}) async {
    final items = <({String title, String content})>[];
    var collected = 0;
    for (final ch in oldChapters) {
      final cached = await fileStore.readChapter(bookId, ch.chapterIndex);
      if (cached == null || cached.trim().isEmpty) continue;
      items.add((title: ch.title, content: cached));
      collected += cached.length + ch.title.length + 2;
      if (maxChars != null && collected >= maxChars) break;
    }
    return TxtSplitPreviewEngine.assembleRestorableTxtText(items, maxChars: maxChars);
  }

  Future<Book> _persistParsedBook({
    required String bookId,
    required LocalParsedBook parsed,
    required Book? existing,
    String? overrideCoverPath,
    bool preserveExistingMeta = false,
  }) async {
    // 清理同 ID 旧章节与图片资产后再分批落盘，避免章节或插图变更后遗留孤立文件
    await fileStore.clearBookCache(bookId);
    final chapterRows = <ChaptersCompanion>[];
    final uniqueAssets = <String, List<int>>{};

    for (var i = 0; i < parsed.chapters.length; i += _ioBatchSize) {
      final slice = parsed.chapters.sublist(i, (i + _ioBatchSize).clamp(0, parsed.chapters.length));
      final writtenBytes = await Future.wait(
        slice.map((ch) => fileStore.writeChapter(bookId, ch.index, ch.serializedContent)),
      );
      for (var j = 0; j < slice.length; j++) {
        final ch = slice[j];
        for (final asset in ch.assets) {
          uniqueAssets.putIfAbsent(asset.assetName, () => asset.bytes);
        }
        chapterRows.add(ChaptersCompanion.insert(
          bookId: bookId,
          chapterIndex: ch.index,
          title: ch.title,
          url: 'local://$bookId/${ch.index}',
          isCached: const Value(true),
          cachedBytes: Value(writtenBytes[j]),
        ));
      }
    }

    if (uniqueAssets.isNotEmpty) {
      final entries = uniqueAssets.entries.toList(growable: false);
      for (var i = 0; i < entries.length; i += _ioBatchSize) {
        final slice = entries.sublist(i, (i + _ioBatchSize).clamp(0, entries.length));
        await Future.wait(slice.map((e) => fileStore.writeBookAsset(bookId, e.key, e.value)));
      }
    }

    final now = DateTime.now();
    final chapterPairs = parsed.chapters.map((c) => (index: c.index, title: c.title)).toList(growable: false);

    await db.transaction(() async {
      final total = parsed.chapters.length;
      final mappedProgress = (existing != null && existing.hasEverRead)
          ? resolveRemappedChapter(chapterPairs, existing.currentChapterTitle, existing.currentChapterIndex)
          : (index: 0, title: parsed.chapters.first.title, matched: true);
      final keptIndex = mappedProgress.index.clamp(0, total - 1);
      final keptTitle = (existing != null && existing.hasEverRead) ? mappedProgress.title : parsed.chapters.first.title;
      final keptOffset =
          (existing != null && existing.hasEverRead && keptIndex == existing.currentChapterIndex)
              ? existing.currentCharOffset
              : 0;

      final resolvedTitle = (preserveExistingMeta && existing != null) ? existing.title : parsed.title;
      final resolvedAuthor = (preserveExistingMeta && existing != null)
          ? existing.author
          : (parsed.author.isNotEmpty ? parsed.author : '本地文档');
      final resolvedIntro = (preserveExistingMeta && existing != null && existing.intro.isNotEmpty)
          ? existing.intro
          : (parsed.intro.isNotEmpty ? parsed.intro : (existing?.intro ?? ''));

      await db.into(db.books).insertOnConflictUpdate(BooksCompanion(
            id: Value(bookId),
            title: Value(resolvedTitle),
            cleanTitle: Value(SourceSearchHit.normalizeBookKey(resolvedTitle)),
            author: Value(resolvedAuthor),
            coverUrl: Value(overrideCoverPath ?? existing?.coverUrl ?? ''),
            intro: Value(resolvedIntro),
            category: Value(parsed.format == 'epub' ? 'EPUB 藏书' : 'TXT 藏书'),
            statusText: const Value('本地藏书'),
            latestChapterTitle: Value(parsed.chapters.last.title),
            lastUpdateTime: const Value('本地导入'),
            sourceId: const Value(kLocalBookSourceId),
            bookUrl: Value('local://$bookId'),
            tocUrl: Value('local://$bookId/toc'),
            totalChapters: Value(total),
            currentChapterIndex: Value(keptIndex),
            currentChapterTitle: Value(keptTitle),
            currentCharOffset: Value(keptOffset),
            hasEverRead: Value(existing?.hasEverRead ?? false),
            isPinned: Value(existing?.isPinned ?? false),
            isInShelf: const Value(true),
            hasUnreadUpdate: const Value(false),
            groupId: Value(existing?.groupId),
            lastReadAt: Value(existing?.lastReadAt),
            addedAt: Value(existing?.addedAt ?? now),
            updatedAt: Value(now),
          ));

      await (db.delete(db.chapters)..where((t) => t.bookId.equals(bookId))).go();
      await db.batch((b) => b.insertAll(db.chapters, chapterRows, mode: InsertMode.insertOrReplace));

      if (existing != null && chapterPairs.isNotEmpty) {
        await _remapBookmarksInTx(bookId, chapterPairs);
        await db.remapBookAnnotationChapters(bookId: bookId, newChapters: chapterPairs);
      }
    });

    return (await db.getBookById(bookId))!;
  }

  Future<void> _remapBookmarksInTx(String bookId, List<({int index, String title})> chapterPairs) async {
    for (final bm in await db.getBookmarksByBook(bookId)) {
      final mapped = resolveRemappedChapter(chapterPairs, bm.chapterTitle, bm.chapterIndex);
      final shouldUpdateTitle = bm.chapterTitle.trim().isEmpty ||
          (mapped.matched &&
              normalizeChapterTitleSpaces(bm.chapterTitle) == normalizeChapterTitleSpaces(mapped.title) &&
              bm.chapterTitle != mapped.title);
      if (mapped.index != bm.chapterIndex || shouldUpdateTitle) {
        await (db.update(db.bookmarks)..where((t) => t.id.equals(bm.id))).write(BookmarksCompanion(
          chapterIndex: Value(mapped.index),
          chapterTitle: shouldUpdateTitle ? Value(mapped.title) : const Value.absent(),
        ));
      }
    }
  }

  static bool _looksLikeEpub(String fileName, List<int> bytes) {
    final ext = p.extension(fileName).toLowerCase();
    if (ext == '.epub') return true;
    if (ext == '.txt') return false;
    return bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x03 && bytes[3] == 0x04;
  }
}
