import 'dart:async';

/// 按 bookId 隔离的单书存储与目录变更异步串行锁
/// 统一串行化单本书的「目录重排 + 磁盘缓存迁移 + 事务落库」与「单章校验 + 写盘 + markChapterCached」，
/// 从根源消除写盘冲突、幽灵脏文件串章及换源/追更与补全并发撕裂；不同书籍之间完全并发无阻塞。
class BookStorageLock {
  const BookStorageLock._();

  static final Map<String, Future<void>> _tails = <String, Future<void>>{};

  /// 在对应 [bookId] 的串行临界区内执行 [action]
  static Future<T> run<T>(String bookId, Future<T> Function() action) {
    final prev = _tails[bookId];
    final done = Completer<void>();
    final nextTail = done.future;
    _tails[bookId] = nextTail;

    Future<T> execute() async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      try {
        return await action();
      } finally {
        if (identical(_tails[bookId], nextTail)) {
          _tails.remove(bookId);
        }
        if (!done.isCompleted) done.complete();
      }
    }

    return execute();
  }
}
