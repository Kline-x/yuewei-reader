import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'app_database.dart';

/// 阅读会话统计轻量样本（关联书籍元信息，供心流聚合引擎消费）
@immutable
class DbReadingSessionSample {
  const DbReadingSessionSample({
    required this.bookId,
    required this.bookTitle,
    this.bookAuthor = '',
    required this.startedAtMs,
    required this.durationSeconds,
  });

  final String bookId;
  final String bookTitle;
  final String bookAuthor;
  final int startedAtMs;
  final int durationSeconds;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DbReadingSessionSample &&
          runtimeType == other.runtimeType &&
          bookId == other.bookId &&
          bookTitle == other.bookTitle &&
          bookAuthor == other.bookAuthor &&
          startedAtMs == other.startedAtMs &&
          durationSeconds == other.durationSeconds;

  @override
  int get hashCode =>
      Object.hash(bookId, bookTitle, bookAuthor, startedAtMs, durationSeconds);
}

/// 阅读统计 DAO 扩展（左连接 ReadingSessions 与 Books 输出轻量统计样本）
extension ReadingStatsDaoExt on AppDatabase {
  JoinedSelectStatement<HasResultSet, dynamic> _buildSessionJoinQuery() {
    return select(readingSessions).join([
      leftOuterJoin(books, books.id.equalsExp(readingSessions.bookId)),
    ])
      ..where(readingSessions.durationSeconds.isBiggerThanValue(0))
      ..orderBy([OrderingTerm.desc(readingSessions.createdAt)]);
  }

  DbReadingSessionSample _mapJoinedRow(TypedResult row) {
    final session = row.readTable(readingSessions);
    final book = row.readTableOrNull(books);
    final rawTitle = book?.title.trim() ?? '';
    return DbReadingSessionSample(
      bookId: session.bookId,
      bookTitle: rawTitle.isNotEmpty ? rawTitle : '未知书籍',
      bookAuthor: book?.author ?? '',
      startedAtMs: session.createdAt.millisecondsSinceEpoch,
      durationSeconds: session.durationSeconds,
    );
  }

  /// 获取全部阅读会话统计样本（左连接书籍信息，已清理书籍仍保留历史时长）
  Future<List<DbReadingSessionSample>> getAllReadingSessionSamples() async {
    final rows = await _buildSessionJoinQuery().get();
    return rows.map(_mapJoinedRow).toList(growable: false);
  }

  /// 实时监听阅读会话统计样本变化
  Stream<List<DbReadingSessionSample>> watchReadingSessionSamples() {
    return _buildSessionJoinQuery().watch().map(
          (rows) => rows.map(_mapJoinedRow).toList(growable: false),
        );
  }
}
