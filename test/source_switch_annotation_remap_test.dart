import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/annotation_dao.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/database/bookmark_dao.dart';
import 'package:yuewei_reader/core/database/shelf_group_dao.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/storage/chapter_file_store.dart';
import 'package:yuewei_reader/features/download/download_manager.dart';
import 'package:yuewei_reader/features/shelf/data/shelf_repository.dart';
import 'package:yuewei_reader/features/sources/data/source_repository.dart';
import 'package:yuewei_reader/features/sources/domain/book_match_models.dart';
import 'package:yuewei_reader/features/sources/engine/source_crawler_service.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ChapterFileStore fileStore;
  late DownloadManager downloadMgr;
  late ShelfRepository shelfRepo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('yuewei_switch_test_');
    db = AppDatabase(NativeDatabase.memory());
    fileStore = ChapterFileStore(rootDirProvider: () async => tempDir);
    final httpClient = AppHttpClient();
    downloadMgr = DownloadManager(
      db: db,
      fileStore: fileStore,
      sourceRepo: SourceRepository(db: db, httpClient: httpClient),
      crawler: SourceCrawlerService(httpClient: httpClient),
    );
    shelfRepo = ShelfRepository(
      db: db,
      fileStore: fileStore,
      downloadManager: downloadMgr,
    );
  });

  tearDown(() async {
    downloadMgr.dispose();
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('换源单事务重映射书签与未删除批注（含空白规范化、越界回退与墓碑保护）', () async {
    final grp = await db.createShelfGroup('在读长篇');
    await shelfRepo.ensureBookWithChapters(
      bookId: 'book_remap',
      title: '雪夜钟声',
      author: '唐宁',
      coverUrl: '',
      intro: '',
      category: '奇幻',
      statusText: '连载中',
      sourceId: 'src_1',
      bookUrl: 'https://a.test/book',
      tocUrl: 'https://a.test/toc',
      putInShelf: true,
      chapters: const [
        ParsedChapterEntry(index: 0, title: '第一章 启程', url: 'https://a.test/0'),
        ParsedChapterEntry(index: 1, title: '第二章 雾港', url: 'https://a.test/1'),
        ParsedChapterEntry(index: 2, title: '第三章 回响', url: 'https://a.test/2'),
        ParsedChapterEntry(index: 3, title: '第四章 远航', url: 'https://a.test/3'),
        ParsedChapterEntry(index: 4, title: '第五章 归来', url: 'https://a.test/4'),
      ],
    );
    await db.assignBooksToGroup(['book_remap'], grp.id);

    await db.addBookmark(
      bookId: 'book_remap',
      chapterIndex: 1,
      chapterTitle: '  第二章   雾港 ',
      charOffset: 24,
    );

    final matchedAnn = await db.upsertAnnotation(
      bookId: 'book_remap',
      chapterIndex: 1,
      chapterTitle: '  第二章   雾港 ',
      startOffset: 10,
      endOffset: 28,
      quote: '钟声回荡在码头上空',
      updatedAt: 1000,
    );
    final unmatchedAnn = await db.upsertAnnotation(
      bookId: 'book_remap',
      chapterIndex: 4,
      chapterTitle: '绝版番外篇',
      startOffset: 0,
      endOffset: 12,
      quote: '未被新源收录的番外',
      updatedAt: 1000,
    );
    final deletedAnn = await db.upsertAnnotation(
      bookId: 'book_remap',
      chapterIndex: 1,
      chapterTitle: '  第二章   雾港 ',
      startOffset: 40,
      endOffset: 55,
      quote: '已删除批注',
      updatedAt: 1500,
      isDeleted: true,
    );

    // 换源：新目录总计仅 3 章（maxIndex = 2），前面新增楔子使第二章顺延至 index 2
    final targetIdx = await shelfRepo.switchBookSource(
      bookId: 'book_remap',
      newSourceId: 'src_2',
      newBookUrl: 'https://b.test/book',
      newTocUrl: 'https://b.test/toc',
      preferredChapterTitle: '第二章 雾港',
      fallbackChapterIndex: 0,
      newChapters: const [
        ParsedChapterEntry(index: 0, title: '楔子', url: 'https://b.test/0'),
        ParsedChapterEntry(index: 1, title: '第一章 启程', url: 'https://b.test/1'),
        ParsedChapterEntry(index: 2, title: '第二章 雾港', url: 'https://b.test/2'),
      ],
    );

    expect(targetIdx, 2);
    final bookAfter = (await db.getBookById('book_remap'))!;
    expect(bookAfter.sourceId, 'src_2');
    expect(bookAfter.groupId, grp.id);

    final bms = await db.getBookmarksByBook('book_remap');
    expect(bms.single.chapterIndex, 2);
    expect(bms.single.chapterTitle, '第二章 雾港');

    final activeAnns = await db.getBookAnnotations('book_remap');
    expect(activeAnns, hasLength(2));
    final byId = {for (final a in activeAnns) a.id: a};
    // 命中标题：精确更新 chapterIndex 与规范化 chapterTitle
    expect(byId[matchedAnn.id]!.chapterIndex, 2);
    expect(byId[matchedAnn.id]!.chapterTitle, '第二章 雾港');
    expect(byId[matchedAnn.id]!.updatedAt, greaterThan(1000));

    // 未命中标题：原 index 4 安全回退 clamp 到 maxIndex = 2，数据完整保留
    expect(byId[unmatchedAnn.id]!.chapterIndex, 2);
    expect(byId[unmatchedAnn.id]!.chapterTitle, '绝版番外篇');
    expect(byId[unmatchedAnn.id]!.quote, '未被新源收录的番外');

    // 已软删除批注保持原墓碑状态不改写
    final allSync = await db.getAllAnnotationsForSync();
    final deletedAfter = allSync.firstWhere((a) => a.id == deletedAnn.id);
    expect(deletedAfter.isDeleted, isTrue);
    expect(deletedAfter.chapterIndex, 1);
    expect(deletedAfter.updatedAt, 1500);

    // 彻底清理书籍同时清理其关联批注
    await shelfRepo.purgeBookData('book_remap');
    expect(await db.getAllAnnotationsForSync(), isEmpty);
  });
}
