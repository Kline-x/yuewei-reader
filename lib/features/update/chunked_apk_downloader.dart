import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'update_mirror_prober.dart';

/// 携带实时速率与节点信息的下载进度回调
typedef SpeedProgressCallback = void Function(
  int receivedBytes,
  int totalBytes,
  double bytesPerSecond,
  String sourceLabel,
);

/// 多线程 HTTP Range 分片并发下载器（支持自动容灾切线、单流兜底、100ms 速率平滑与零残留取消）
class ChunkedApkDownloader {
  ChunkedApkDownloader({
    required this.dio,
    this.concurrency = 6,
    this.minChunkThresholdBytes = 512 * 1024,
  });

  final Dio dio;
  final int concurrency;
  final int minChunkThresholdBytes;

  /// 下载目标文件至 [destPartFile]；当节点支持 Range 且包体足够大时自动启用并发分片
  Future<void> download({
    required List<ProbedDownloadTarget> targets,
    required File destPartFile,
    int fallbackTotalBytes = -1,
    SpeedProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (targets.isEmpty) {
      throw DioException(
        requestOptions: RequestOptions(path: ''),
        message: '无可用下载节点',
      );
    }

    final primary = targets.first;
    final effectiveTotal =
        primary.totalBytes > 0 ? primary.totalBytes : fallbackTotalBytes;

    if (primary.supportsRange &&
        primary.totalBytes >= minChunkThresholdBytes &&
        concurrency > 1) {
      final chunkOk = await _tryChunkedDownload(
        targets: targets,
        totalBytes: primary.totalBytes,
        destPartFile: destPartFile,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      if (chunkOk) return;
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: primary.url),
          reason: cancelToken?.cancelError?.message,
        );
      }
    }

    // 回落稳健单流下载：按测速顺序逐个尝试可用节点
    Object? lastError;
    for (final target in targets) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: target.url),
          reason: cancelToken?.cancelError?.message,
        );
      }
      try {
        await _downloadSingleStream(
          target: target,
          destPartFile: destPartFile,
          fallbackTotalBytes: effectiveTotal,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        return;
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        lastError = e;
      }
    }
    throw lastError ?? StateError('所有下载节点均不可用');
  }

  Future<bool> _tryChunkedDownload({
    required List<ProbedDownloadTarget> targets,
    required int totalBytes,
    required File destPartFile,
    required SpeedProgressCallback? onProgress,
    required CancelToken? cancelToken,
  }) async {
    final rangeTargets =
        targets.where((t) => t.supportsRange).toList(growable: false);
    if (rangeTargets.isEmpty) return false;

    final workerCount = concurrency.clamp(2, 8);
    final chunkSize = (totalBytes / workerCount).ceil();
    final ranges = <({int index, int start, int end})>[];
    for (var i = 0; i < workerCount; i++) {
      final start = i * chunkSize;
      if (start >= totalBytes) break;
      final end = ((i + 1) * chunkSize - 1).clamp(start, totalBytes - 1);
      ranges.add((index: i, start: start, end: end));
    }

    final chunksDir = Directory('${destPartFile.path}_chunks');
    if (await chunksDir.exists()) {
      await chunksDir.delete(recursive: true);
    }
    await chunksDir.create(recursive: true);

    final chunkReceived = List<int>.filled(ranges.length, 0);
    final tracker = _SpeedTracker();
    var activeLabel = '${rangeTargets.first.label} · ${ranges.length}线程';

    void emitProgress({bool force = false}) {
      if (onProgress == null) return;
      final totalRec = chunkReceived.fold<int>(0, (a, b) => a + b);
      final sample = tracker.sample(totalRec, force: force);
      if (sample != null) {
        onProgress(totalRec, totalBytes, sample, activeLabel);
      }
    }

    emitProgress(force: true);

    try {
      await Future.wait(
        ranges.map((r) async {
          final partChunk = File('${chunksDir.path}/part_${r.index}.bin');
          Object? chunkErr;
          final maxAttempts = rangeTargets.length.clamp(1, 4);
          for (var attempt = 0; attempt < maxAttempts; attempt++) {
            final node = rangeTargets[attempt % rangeTargets.length];
            if (cancelToken?.isCancelled == true) {
              throw DioException.requestCancelled(
                requestOptions: RequestOptions(path: node.url),
                reason: cancelToken?.cancelError?.message,
              );
            }
            try {
              chunkReceived[r.index] = 0;
              await _fetchRangeChunk(
                url: node.url,
                start: r.start,
                end: r.end,
                outFile: partChunk,
                cancelToken: cancelToken,
                onBytes: (delta) {
                  chunkReceived[r.index] += delta;
                  emitProgress();
                },
              );
              chunkErr = null;
              break;
            } catch (e) {
              if (cancelToken?.isCancelled == true) rethrow;
              chunkErr = e;
              activeLabel = '自动切线重试 · ${ranges.length}线程';
            }
          }
          if (chunkErr != null) throw chunkErr;
        }),
      );

      if (await destPartFile.exists()) await destPartFile.delete();
      final sink = destPartFile.openWrite();
      try {
        for (final r in ranges) {
          final f = File('${chunksDir.path}/part_${r.index}.bin');
          await sink.addStream(f.openRead());
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (await destPartFile.length() != totalBytes) {
        return false;
      }
      emitProgress(force: true);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        if (await chunksDir.exists()) {
          await chunksDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  Future<void> _fetchRangeChunk({
    required String url,
    required int start,
    required int end,
    required File outFile,
    required CancelToken? cancelToken,
    required ValueChanged<int> onBytes,
  }) async {
    final expectedLen = end - start + 1;
    final resp = await dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        headers: {'Range': 'bytes=$start-$end'},
        responseType: ResponseType.stream,
        validateStatus: (s) => s == 206 || (start == 0 && s == 200),
      ),
    );
    final body = resp.data;
    if (body == null) throw StateError('空分片响应流');

    if (await outFile.exists()) await outFile.delete();
    final sink = outFile.openWrite();
    var written = 0;
    try {
      await for (final bytes in body.stream) {
        if (cancelToken?.isCancelled == true) {
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: url),
            reason: cancelToken?.cancelError?.message,
          );
        }
        sink.add(bytes);
        written += bytes.length;
        onBytes(bytes.length);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (written != expectedLen) {
      throw StateError('分片长度校验不一致: $written != $expectedLen');
    }
  }

  Future<void> _downloadSingleStream({
    required ProbedDownloadTarget target,
    required File destPartFile,
    required int fallbackTotalBytes,
    required SpeedProgressCallback? onProgress,
    required CancelToken? cancelToken,
  }) async {
    if (await destPartFile.exists()) await destPartFile.delete();
    final tracker = _SpeedTracker();
    await dio.download(
      target.url,
      destPartFile.path,
      cancelToken: cancelToken,
      deleteOnError: true,
      onReceiveProgress: (received, total) {
        if (onProgress == null) return;
        final resolvedTotal = total > 0 ? total : fallbackTotalBytes;
        final isDone = resolvedTotal > 0 && received >= resolvedTotal;
        final speed = tracker.sample(received, force: isDone);
        if (speed != null) {
          onProgress(received, resolvedTotal, speed, target.label);
        }
      },
    );
  }
}

typedef ValueChanged<T> = void Function(T value);

/// 100ms 滑动窗口速率平滑器，避免高频进度包刷爆主线程重建
class _SpeedTracker {
  final Stopwatch _sw = Stopwatch()..start();
  final List<({int ms, int bytes})> _window = [];
  int _lastEmitMs = -200;

  double? sample(int currentBytes, {bool force = false}) {
    final nowMs = _sw.elapsedMilliseconds;
    _window.add((ms: nowMs, bytes: currentBytes));
    while (_window.length > 2 && nowMs - _window.first.ms > 1500) {
      _window.removeAt(0);
    }
    if (!force && nowMs - _lastEmitMs < 100) return null;
    _lastEmitMs = nowMs;

    if (_window.length < 2) return 0.0;
    final dtMs = nowMs - _window.first.ms;
    final db = currentBytes - _window.first.bytes;
    if (dtMs <= 0 || db <= 0) return 0.0;
    return (db * 1000.0) / dtMs;
  }
}
