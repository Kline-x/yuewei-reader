import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import '../../../core/storage/chapter_asset_store.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../engine/chapter_media_protocol.dart';
import '../engine/reader_page_slot.dart';

/// 阅读器插图异步预解码与 LRU 内存缓存（上限 16 张 ui.Image，安全释放 GPU 纹理资源）
class ReaderImageCache extends ChangeNotifier {
  ReaderImageCache({
    required this.fileStore,
    this.maxEntries = 16,
    this.onImageDecoded,
  });

  final ChapterFileStore fileStore;
  final int maxEntries;
  final VoidCallback? onImageDecoded;

  final LinkedHashMap<String, ui.Image> _images = LinkedHashMap();
  final Map<String, Future<ui.Image?>> _inFlight = {};
  final Set<String> _failedKeys = {};
  final List<ui.Image> _pendingDispose = [];

  Map<String, ui.Image> _snapshot = const {};
  int _version = 0;
  bool _disposed = false;

  /// 当前缓存版本号（每次新图解码落位或淘汰递增，驱动矢量缓存刷新重绘）
  int get version => _version;

  /// 当前已解码插图只读快照（键支持 `bookId::assetName`）
  Map<String, ui.Image> get snapshot => _snapshot;

  static String cacheKeyFor(String bookId, String assetName) =>
      bookId.isEmpty ? assetName : '$bookId::$assetName';

  /// 同步查询已缓存的插图，并刷新 LRU 访问顺序
  ui.Image? getImage(String bookId, String assetName) {
    if (_disposed) return null;
    final key = cacheKeyFor(bookId, assetName);
    final existing = _images.remove(key);
    if (existing != null) {
      _images[key] = existing;
    }
    return existing;
  }

  /// 预解码段落列表中出现的全部插图令牌
  void predecodeForParagraphs(
    String bookId,
    List<String> paragraphs, {
    int maxCount = 8,
  }) {
    if (_disposed || bookId.isEmpty || paragraphs.isEmpty) return;
    var scheduled = 0;
    for (final para in paragraphs) {
      final token = parseImageToken(para);
      if (token == null) continue;
      scheduleDecode(bookId, token.assetName);
      scheduled++;
      if (scheduled >= maxCount) break;
    }
  }

  /// 预解码分页槽位内当前单页/对开双页包含的所有插图
  void predecodeForSlot(String bookId, PageRenderItem? item) {
    if (_disposed || bookId.isEmpty || item == null) return;
    for (final line in item.page.lines) {
      final token = line.imageToken;
      if (token != null) scheduleDecode(bookId, token.assetName);
    }
    final right = item.rightPage;
    if (right != null) {
      for (final line in right.lines) {
        final token = line.imageToken;
        if (token != null) scheduleDecode(bookId, token.assetName);
      }
    }
  }

  /// 异步调度单张插图读取与解码（去重并发请求，失败资产记录后不重复死循环读盘）
  void scheduleDecode(String bookId, String assetName) {
    unawaited(loadImage(bookId, assetName));
  }

  /// 读取并解码单张章节插图，落入 LRU 后自增版本号并通知刷新
  Future<ui.Image?> loadImage(String bookId, String assetName) {
    if (_disposed || bookId.isEmpty) return Future<ui.Image?>.value(null);
    final safeName = normalizeSafeImageAssetName(assetName);
    if (safeName == null) return Future<ui.Image?>.value(null);

    final key = cacheKeyFor(bookId, safeName);
    final cached = getImage(bookId, safeName);
    if (cached != null) return Future<ui.Image?>.value(cached);
    if (_failedKeys.contains(key)) return Future<ui.Image?>.value(null);

    final existingTask = _inFlight[key];
    if (existingTask != null) return existingTask;

    final task = _decodeFromAssetStore(bookId, safeName, key);
    _inFlight[key] = task;
    task.whenComplete(() => _inFlight.remove(key));
    return task;
  }

  Future<ui.Image?> _decodeFromAssetStore(
    String bookId,
    String assetName,
    String key,
  ) async {
    ui.Codec? codec;
    try {
      final bytes = await fileStore.readBookAssetBytes(bookId, assetName);
      if (_disposed) return null;
      if (bytes == null || bytes.isEmpty) {
        _failedKeys.add(key);
        return null;
      }
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      if (_disposed) {
        image.dispose();
        return null;
      }

      _images.remove(key);
      _images[key] = image;
      _evictOverflowIfNeeded();
      _version++;
      _snapshot = Map<String, ui.Image>.unmodifiable(_images);
      onImageDecoded?.call();
      if (!_disposed) notifyListeners();
      return image;
    } catch (_) {
      _failedKeys.add(key);
      return null;
    } finally {
      codec?.dispose();
    }
  }

  void _evictOverflowIfNeeded() {
    while (_images.length > maxEntries) {
      final oldestKey = _images.keys.first;
      final removed = _images.remove(oldestKey);
      if (removed != null) {
        _scheduleSafeDispose(removed);
      }
    }
  }

  void _scheduleSafeDispose(ui.Image image) {
    if (_disposed) {
      image.dispose();
      return;
    }
    _pendingDispose.add(image);
    try {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _flushPendingDispose();
      });
    } catch (_) {
      _flushPendingDispose();
    }
  }

  void _flushPendingDispose() {
    if (_pendingDispose.isEmpty) return;
    final batch = List<ui.Image>.of(_pendingDispose);
    _pendingDispose.clear();
    for (final img in batch) {
      img.dispose();
    }
  }

  /// 清空全部缓存与失败记录（用于重新解析 EPUB 插图资产后重试加载）
  void clear() {
    _failedKeys.clear();
    if (_images.isEmpty && _pendingDispose.isEmpty) return;
    final oldImages = List<ui.Image>.of(_images.values);
    _images.clear();
    _snapshot = const {};
    _version++;
    for (final img in oldImages) {
      _scheduleSafeDispose(img);
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _inFlight.clear();
    _failedKeys.clear();
    for (final img in _images.values) {
      img.dispose();
    }
    _images.clear();
    _snapshot = const {};
    _flushPendingDispose();
    super.dispose();
  }
}
