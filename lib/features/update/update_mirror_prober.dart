import 'dart:async';
import 'package:dio/dio.dart';

/// 候选加速/直连节点元数据
class UpdateDownloadNode {
  const UpdateDownloadNode({required this.label, required this.prefix});

  final String label;
  final String prefix;

  String resolveUrl(String targetUrl) =>
      prefix.isEmpty ? targetUrl : '$prefix$targetUrl';
}

/// 经过实网延迟与 Range 能力探测的候选下载目标
class ProbedDownloadTarget {
  const ProbedDownloadTarget({
    required this.label,
    required this.url,
    required this.supportsRange,
    required this.totalBytes,
    required this.latencyMs,
  });

  final String label;
  final String url;
  final bool supportsRange;
  final int totalBytes;
  final int latencyMs;
}

/// 更新节点竞速探测器（并发 `Range: bytes=0-0` 测速并按延迟动态排序）
class UpdateMirrorProber {
  UpdateMirrorProber({Dio? dio}) : _dio = dio ?? buildProbeDio();

  final Dio _dio;

  static const String githubReleaseBase =
      'https://github.com/Kline-x/yuewei-reader/releases';

  /// 经实网探测可通且支持 HTTP Range 206 的候选节点
  static const List<UpdateDownloadNode> defaultNodes = [
    UpdateDownloadNode(label: '主站加速', prefix: 'https://gh-proxy.com/'),
    UpdateDownloadNode(label: '香港节点', prefix: 'https://hk.gh-proxy.com/'),
    UpdateDownloadNode(label: 'CDN 节点', prefix: 'https://cdn.gh-proxy.com/'),
    UpdateDownloadNode(label: 'EdgeOne', prefix: 'https://edgeone.gh-proxy.com/'),
    UpdateDownloadNode(label: '官方直连', prefix: ''),
  ];

  /// 构造短超时独立探测用 Dio（避免受业务全局超时拦截影响）
  static Dio buildProbeDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 6),
        sendTimeout: const Duration(seconds: 4),
        followRedirects: true,
        maxRedirects: 8,
        headers: const {'User-Agent': 'YueweiReader-Updater/1.1', 'Accept': '*/*'},
        validateStatus: (code) => code != null && code < 500,
      ),
    );
  }

  /// 判断 URL 是否属于 GitHub 域名体系（私有/回环地址不主动拼接公共镜像）
  static bool isGitHubHost(String rawUrl) {
    final host = (Uri.tryParse(rawUrl.trim())?.host ?? '').toLowerCase();
    return host == 'github.com' ||
        host.endsWith('.github.com') ||
        host == 'githubusercontent.com' ||
        host.endsWith('.githubusercontent.com');
  }

  /// 为目标地址构建候选下载列表；显式传入 [nodes] 时可对自定义域名启用，否则仅 GitHub 域名启用镜像
  static List<({String label, String url})> buildCandidates(
    String rawUrl, {
    List<UpdateDownloadNode>? nodes,
    bool enableMirrors = true,
  }) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return const [];
    if (!enableMirrors) return [(label: '直连下载', url: clean)];
    if (nodes != null && nodes.isNotEmpty) {
      return nodes
          .map((n) => (label: n.label, url: n.resolveUrl(clean)))
          .toList(growable: false);
    }
    if (!isGitHubHost(clean)) return [(label: '直连下载', url: clean)];
    return defaultNodes
        .map((n) => (label: n.label, url: n.resolveUrl(clean)))
        .toList(growable: false);
  }

  /// 并发向各候选下载链接发起 `Range: bytes=0-0` 测速探测，按延迟从低到高排序返回可用目标
  Future<List<ProbedDownloadTarget>> probeDownloadNodes(
    String rawDownloadUrl, {
    List<UpdateDownloadNode>? nodes,
    bool enableMirrors = true,
    CancelToken? cancelToken,
  }) async {
    final candidates = buildCandidates(
      rawDownloadUrl,
      nodes: nodes,
      enableMirrors: enableMirrors,
    );
    if (candidates.isEmpty) return const [];

    final results = await Future.wait(
      candidates.map((c) => _probeSingleNode(c.label, c.url, cancelToken: cancelToken)),
    );
    final valid = results.whereType<ProbedDownloadTarget>().toList()
      ..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    if (valid.isNotEmpty) return valid;

    return candidates
        .map(
          (c) => ProbedDownloadTarget(
            label: c.label,
            url: c.url,
            supportsRange: false,
            totalBytes: -1,
            latencyMs: 9999,
          ),
        )
        .toList(growable: false);
  }

  Future<ProbedDownloadTarget?> _probeSingleNode(
    String label,
    String url, {
    CancelToken? cancelToken,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await _dio.get<List<int>>(
        url,
        cancelToken: cancelToken,
        options: Options(
          headers: const {'Range': 'bytes=0-0'},
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 4),
          validateStatus: (s) => s == 200 || s == 206,
        ),
      );
      sw.stop();
      if (resp.statusCode == 206) {
        final total = parseTotalBytesFromContentRange(
          resp.headers.value('content-range') ?? '',
        );
        return ProbedDownloadTarget(
          label: label,
          url: url,
          supportsRange: total > 0,
          totalBytes: total,
          latencyMs: sw.elapsedMilliseconds,
        );
      }
      if (resp.statusCode == 200) {
        final total =
            int.tryParse((resp.headers.value('content-length') ?? '').trim()) ?? -1;
        return ProbedDownloadTarget(
          label: label,
          url: url,
          supportsRange: false,
          totalBytes: total,
          latencyMs: sw.elapsedMilliseconds,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 从 `Content-Range: bytes 0-0/30142423` 提取精确总字节数
  static int parseTotalBytesFromContentRange(String header) {
    final slash = header.lastIndexOf('/');
    if (slash < 0 || slash + 1 >= header.length) return -1;
    return int.tryParse(header.substring(slash + 1).trim()) ?? -1;
  }
}
