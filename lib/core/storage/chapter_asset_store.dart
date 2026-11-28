import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../features/reader/engine/chapter_media_protocol.dart';
import 'chapter_file_store.dart';

/// 章节内嵌插图异步沙盒存储服务：读写路径固定为 `yuewei_chapters/<safeBookDir>/assets/<safeAssetName>`，
/// 严防路径穿越并限制安全图片文件名与扩展名。
class ChapterAssetStore {
  ChapterAssetStore({Future<Directory> Function()? rootDirProvider})
      : _rootDirProvider = rootDirProvider ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _rootDirProvider;

  static final Expando<Future<Directory>> _storeRootCache =
      Expando<Future<Directory>>();
  static final Expando<Directory> _resolvedSyncRoots = Expando<Directory>();

  /// 通过零磁盘写入的封面探测反推与 [ChapterFileStore] 一致的根沙盒目录，避免改动受保护的存储基类
  static Future<Directory> resolveRootDirFor(ChapterFileStore store) {
    final existing = _storeRootCache[store];
    if (existing != null) return existing;
    final future = () async {
      final probe = await store.resolveLocalCoverFile(
        '${kLocalCoverScheme}_asset_probe/probe.png',
      );
      if (probe == null) {
        return getApplicationDocumentsDirectory();
      }
      final root = Directory(p.dirname(p.dirname(p.dirname(probe.path))));
      _resolvedSyncRoots[store] = root;
      return root;
    }();
    _storeRootCache[store] = future;
    return future;
  }

  /// 清理或重置 [ChapterFileStore] 实例的根目录缓存（用于极少数场景动态切换沙盒）
  static Directory? peekResolvedRootSync(ChapterFileStore store) =>
      _resolvedSyncRoots[store];

  /// 严格校验安全插图文件名并构建目标路径，失败返回 null
  static File? buildSafeAssetFileInBase(
    Directory baseDir,
    String bookId,
    String assetName,
  ) {
    final safeName = normalizeSafeImageAssetName(assetName);
    if (safeName == null) return null;
    final chaptersRoot = p.normalize(p.join(baseDir.path, 'yuewei_chapters'));
    final bookDirPath = p.normalize(
      p.join(chaptersRoot, ChapterFileStore.safeBookDirName(bookId)),
    );
    if (!p.isWithin(chaptersRoot, bookDirPath)) return null;
    final assetsDirPath = p.normalize(p.join(bookDirPath, 'assets'));
    if (!p.isWithin(bookDirPath, assetsDirPath)) return null;
    final filePath = p.normalize(p.join(assetsDirPath, safeName));
    if (!p.isWithin(assetsDirPath, filePath)) return null;
    return File(filePath);
  }

  Future<Directory> _assetsDir(String bookId) async {
    final base = await _rootDirProvider();
    final chaptersRoot = p.normalize(p.join(base.path, 'yuewei_chapters'));
    final bookDirPath = p.normalize(
      p.join(chaptersRoot, ChapterFileStore.safeBookDirName(bookId)),
    );
    if (!p.isWithin(chaptersRoot, bookDirPath)) {
      throw ArgumentError('非法书籍插图目录标识: $bookId');
    }
    final assetsDir = Directory(p.join(bookDirPath, 'assets'));
    if (!p.isWithin(bookDirPath, p.normalize(assetsDir.path))) {
      throw ArgumentError('非法插图子目录标识: $bookId');
    }
    return assetsDir;
  }

  /// 写入单本藏书的章节插图资产，严格校验安全文件名与路径边界
  Future<File> writeBookAsset(
    String bookId,
    String assetName,
    List<int> bytes,
  ) async {
    final safeName = normalizeSafeImageAssetName(assetName);
    if (safeName == null) {
      throw ArgumentError('非法插图文件名: $assetName');
    }
    if (bytes.isEmpty) {
      throw ArgumentError('插图字节流为空: $safeName');
    }
    final dir = await _assetsDir(bookId);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File(p.normalize(p.join(dir.path, safeName)));
    if (!p.isWithin(p.normalize(dir.path), file.path)) {
      throw ArgumentError('非法插图文件路径: $assetName');
    }
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// 解析单张章节插图的本地沙盒文件；若传 `requireExists: true`，仅当文件存在时返回
  Future<File?> resolveBookAssetFile(
    String bookId,
    String assetName, {
    bool requireExists = false,
  }) async {
    final base = await _rootDirProvider();
    final file = buildSafeAssetFileInBase(base, bookId, assetName);
    if (file == null) return null;
    if (requireExists && !await file.exists()) return null;
    return file;
  }

  /// 异步读取已落盘的章节插图字节流，不存在、为空或文件名非法时安全返回 null
  Future<Uint8List?> readBookAssetBytes(
    String bookId,
    String assetName,
  ) async {
    final file = await resolveBookAssetFile(
      bookId,
      assetName,
      requireExists: true,
    );
    if (file == null) return null;
    try {
      final data = await file.readAsBytes();
      return data.isEmpty ? null : data;
    } catch (_) {
      return null;
    }
  }

  /// 确保章节插图已落盘就绪：已存在且非空则直接返回；缺失且提供备用字节/加载器时自动回填
  Future<File?> ensureBookAssetFile(
    String bookId,
    String assetName, {
    List<int>? fallbackBytes,
    FutureOr<List<int>?> Function()? bytesLoader,
  }) async {
    final existing = await resolveBookAssetFile(
      bookId,
      assetName,
      requireExists: false,
    );
    if (existing == null) return null;
    try {
      if (await existing.exists() && await existing.length() > 0) {
        return existing;
      }
    } catch (_) {}

    final payload =
        (fallbackBytes != null && fallbackBytes.isNotEmpty)
            ? fallbackBytes
            : (bytesLoader != null ? await bytesLoader() : null);
    if (payload == null || payload.isEmpty) return null;
    return writeBookAsset(bookId, assetName, payload);
  }

  /// 列出单本书已存储的安全插图文件名列表
  Future<List<String>> listBookAssetNames(String bookId) async {
    final base = await _rootDirProvider();
    final chaptersRoot = p.normalize(p.join(base.path, 'yuewei_chapters'));
    final bookDirPath = p.normalize(
      p.join(chaptersRoot, ChapterFileStore.safeBookDirName(bookId)),
    );
    final dir = Directory(p.join(bookDirPath, 'assets'));
    if (!await dir.exists()) return const [];
    final out = <String>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final safe = normalizeSafeImageAssetName(p.basename(entity.path));
      if (safe != null) out.add(safe);
    }
    out.sort();
    return out;
  }

  /// 清空单本书全部插图资产目录
  Future<void> clearBookAssets(String bookId) async {
    final dir = await _assetsDir(bookId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}

/// 在不改动 `ChapterFileStore` 源码的前提下为其无缝扩展章节图片资产读写能力
extension ChapterAssetStoreExt on ChapterFileStore {
  ChapterAssetStore _asAssetStore() => ChapterAssetStore(
        rootDirProvider: () => ChapterAssetStore.resolveRootDirFor(this),
      );

  /// 写入章节插图资产至 `yuewei_chapters/<safeBookDir>/assets/<safeAssetName>`
  Future<File> writeBookAsset(
    String bookId,
    String assetName,
    List<int> bytes,
  ) =>
      _asAssetStore().writeBookAsset(bookId, assetName, bytes);

  /// 解析章节插图沙盒文件（自动校验安全文件名与 `p.isWithin` 边界）
  Future<File?> resolveBookAssetFile(
    String bookId,
    String assetName, {
    bool requireExists = false,
  }) =>
      _asAssetStore().resolveBookAssetFile(
        bookId,
        assetName,
        requireExists: requireExists,
      );

  /// 同步解析章节插图文件（仅当此前已异步初始化过同一 `ChapterFileStore` 根目录时命中）
  File? resolveBookAssetFileSync(String bookId, String assetName) {
    final root = ChapterAssetStore.peekResolvedRootSync(this);
    if (root == null) return null;
    return ChapterAssetStore.buildSafeAssetFileInBase(root, bookId, assetName);
  }

  /// 读取单张章节插图字节流
  Future<Uint8List?> readBookAssetBytes(String bookId, String assetName) =>
      _asAssetStore().readBookAssetBytes(bookId, assetName);

  /// 确保插图资产已在磁盘就绪（缺失时可选从备用字节流恢复）
  Future<File?> ensureBookAssetFile(
    String bookId,
    String assetName, {
    List<int>? fallbackBytes,
    FutureOr<List<int>?> Function()? bytesLoader,
  }) =>
      _asAssetStore().ensureBookAssetFile(
        bookId,
        assetName,
        fallbackBytes: fallbackBytes,
        bytesLoader: bytesLoader,
      );

  /// 列出单本书全部已落盘的插图资产文件名
  Future<List<String>> listBookAssetNames(String bookId) =>
      _asAssetStore().listBookAssetNames(bookId);

  /// 清空单本书全部插图资产目录
  Future<void> clearBookAssets(String bookId) =>
      _asAssetStore().clearBookAssets(bookId);
}
