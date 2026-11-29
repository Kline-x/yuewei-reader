import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html_parser;
import '../../core/network/app_http_client.dart';
import 'app_update_models.dart';
import 'update_mirror_prober.dart';

/// 版本探测内部结果（区分取消、404 无包与有效 Release）
typedef ReleaseLookupOutcome = ({
  AppReleaseInfo? release,
  bool is404,
  bool cancelled,
  String? errorMessage,
});

/// 双通道 GitHub Releases 版本探测器（官方 API + 免限流 Web releases/latest 并发竞速）
class UpdateReleaseResolver {
  UpdateReleaseResolver({
    required this.httpClient,
    Dio? webDio,
  }) : _webDio = webDio ?? UpdateMirrorProber.buildProbeDio();

  final AppHttpClient httpClient;
  final Dio _webDio;

  /// 并发竞速获取最新 Release；仅配置 API 地址时保持纯 API 请求行为
  Future<ReleaseLookupOutcome> raceLookup({
    required String latestReleaseApiUrl,
    required String? releaseWebBaseUrl,
    CancelToken? cancelToken,
  }) async {
    if (releaseWebBaseUrl == null || releaseWebBaseUrl.isEmpty) {
      return _fetchViaApi(latestReleaseApiUrl, cancelToken: cancelToken);
    }

    final completer = Completer<ReleaseLookupOutcome>();
    var remaining = 2;
    ReleaseLookupOutcome? lastFail;

    void onPart(ReleaseLookupOutcome part) {
      if (completer.isCompleted) return;
      if (part.cancelled || part.release != null) {
        completer.complete(part);
        return;
      }
      lastFail = part;
      remaining--;
      if (remaining == 0) {
        completer.complete(
          lastFail ??
              (release: null, is404: false, cancelled: false, errorMessage: '检查更新失败'),
        );
      }
    }

    unawaited(_fetchViaApi(latestReleaseApiUrl, cancelToken: cancelToken).then(onPart));
    unawaited(_fetchViaWebSafe(releaseWebBaseUrl, cancelToken: cancelToken).then(onPart));
    return completer.future;
  }

  Future<ReleaseLookupOutcome> _fetchViaApi(
    String apiUrl, {
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await httpClient.fetchText(
        apiUrl,
        timeout: const Duration(seconds: 8),
        cancelToken: cancelToken,
      );
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) {
        return (release: null, is404: false, cancelled: false, errorMessage: '版本响应格式异常');
      }
      return (release: AppReleaseInfo.fromGitHubJson(decoded), is404: false, cancelled: false, errorMessage: null);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        return (release: null, is404: false, cancelled: true, errorMessage: null);
      }
      final code = e.response?.statusCode;
      if (code == 404) {
        return (release: null, is404: true, cancelled: false, errorMessage: null);
      }
      return (
        release: null,
        is404: false,
        cancelled: false,
        errorMessage: code == 403 ? 'GitHub API 访问受限，请稍后重试' : '检查更新失败，请检查网络连接',
      );
    } catch (_) {
      return (release: null, is404: false, cancelled: false, errorMessage: '解析版本信息失败，请稍后重试');
    }
  }

  Future<ReleaseLookupOutcome> _fetchViaWebSafe(
    String webBase, {
    CancelToken? cancelToken,
  }) async {
    try {
      final rel = await fetchLatestReleaseViaWeb(releaseBaseUrl: webBase, cancelToken: cancelToken);
      return (
        release: rel,
        is404: false,
        cancelled: cancelToken?.isCancelled == true,
        errorMessage: rel == null ? 'Web 发布页解析失败' : null,
      );
    } on DioException catch (e) {
      return (release: null, is404: false, cancelled: CancelToken.isCancel(e), errorMessage: 'Web 发布页请求失败');
    } catch (_) {
      return (release: null, is404: false, cancelled: false, errorMessage: 'Web 发布页解析异常');
    }
  }

  /// 通过 releases/latest 302 重定向解析最新 Tag 并抓取 expanded_assets
  Future<AppReleaseInfo?> fetchLatestReleaseViaWeb({
    String releaseBaseUrl = UpdateMirrorProber.githubReleaseBase,
    CancelToken? cancelToken,
  }) async {
    final tagName = await _resolveLatestTag(
      '$releaseBaseUrl/latest',
      cancelToken: cancelToken,
    );
    if (tagName == null || tagName.isEmpty) return null;

    final expandedHtml = await _fetchHtmlWithFallback(
      '$releaseBaseUrl/expanded_assets/$tagName',
      cancelToken: cancelToken,
    );
    if (expandedHtml == null || expandedHtml.isEmpty) return null;

    final tagPageUrl = '$releaseBaseUrl/tag/$tagName';
    final notes = await _fetchReleaseNotesSafe(tagPageUrl, cancelToken: cancelToken);
    return parseExpandedAssetsHtml(
      tagName: tagName,
      expandedHtml: expandedHtml,
      htmlUrl: tagPageUrl,
      releaseNotes: notes,
    );
  }

  Future<String?> _resolveLatestTag(
    String latestUrl, {
    CancelToken? cancelToken,
  }) async {
    final urls = UpdateMirrorProber.isGitHubHost(latestUrl)
        ? [latestUrl, '${UpdateMirrorProber.defaultNodes.first.prefix}$latestUrl']
        : [latestUrl];
    for (final url in urls) {
      try {
        final resp = await _webDio.get<dynamic>(
          url,
          cancelToken: cancelToken,
          options: Options(
            followRedirects: false,
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        final locTag = extractTagFromLocation(resp.headers.value('location') ?? '');
        if (locTag != null) return locTag;
        if (resp.data is String) {
          final bodyTag = extractTagFromLocation(resp.data as String);
          if (bodyTag != null) return bodyTag;
        }
      } catch (_) {
        if (cancelToken?.isCancelled == true) rethrow;
      }
    }
    return null;
  }

  Future<String?> _fetchHtmlWithFallback(
    String rawUrl, {
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await _webDio.get<String>(
        rawUrl,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s >= 200 && s < 400,
        ),
      );
      final body = resp.data;
      if (body != null && body.trim().isNotEmpty) return body;
    } catch (_) {
      if (cancelToken?.isCancelled == true) rethrow;
    }
    return null;
  }

  Future<String> _fetchReleaseNotesSafe(
    String tagPageUrl, {
    CancelToken? cancelToken,
  }) async {
    try {
      final html = await _fetchHtmlWithFallback(tagPageUrl, cancelToken: cancelToken);
      if (html == null || html.isEmpty) return '';
      final doc = html_parser.parse(html);
      final el = doc.querySelector('[data-test-selector="body-content"]') ??
          doc.querySelector('.markdown-body');
      final text = el?.text.trim() ?? '';
      return text.length > 800 ? '${text.substring(0, 800)}…' : text;
    } catch (_) {
      return '';
    }
  }

  /// 从重定向 Location 或 HTML 提取 `/releases/tag/<tag>`
  static String? extractTagFromLocation(String raw) {
    final m = RegExp(r'/releases/tag/([^/?#\s"<>]+)').firstMatch(raw);
    final tag = m?.group(1)?.trim() ?? '';
    return tag.isEmpty ? null : Uri.decodeComponent(tag);
  }

  /// 解析 GitHub `expanded_assets` HTML 中的 APK、体积、`.sha256` 链接及内嵌摘要
  static AppReleaseInfo? parseExpandedAssetsHtml({
    required String tagName,
    required String expandedHtml,
    required String htmlUrl,
    String releaseNotes = '',
  }) {
    final cleanTag = tagName.trim();
    if (cleanTag.isEmpty) return null;
    final doc = html_parser.parse(expandedHtml);

    String? apkUrl;
    String? apkName;
    int apkScore = -1;
    int? apkSize;
    String? inlineSha256;
    final shaAssets = <({String name, String url})>[];

    for (final anchor in doc.querySelectorAll('a[href]')) {
      final href = (anchor.attributes['href'] ?? '').trim();
      if (href.isEmpty) continue;
      final fullUrl = href.startsWith('http')
          ? href
          : 'https://github.com${href.startsWith('/') ? href : '/$href'}';
      final fileName = Uri.tryParse(fullUrl)?.pathSegments.lastOrNull ?? '';
      final lower = fileName.toLowerCase();

      if (lower.endsWith('.apk')) {
        final score = _apkPriority(lower);
        if (apkUrl == null || score > apkScore) {
          apkUrl = fullUrl;
          apkName = fileName;
          apkScore = score;
          final row = _findRowElement(anchor);
          apkSize = _parseHumanByteSize(row?.text ?? '');
          inlineSha256 = _extractInlineSha256(row);
        }
      } else if (lower.endsWith('.sha256') || lower.endsWith('.sha256sum')) {
        shaAssets.add((name: fileName, url: fullUrl));
      }
    }

    if (apkUrl == null) return null;
    final shaUrl = _pickMatchingSha256Url(shaAssets, apkName);
    return AppReleaseInfo(
      tagName: cleanTag,
      version: AppVersionComparator.normalize(cleanTag),
      name: cleanTag,
      releaseNotes: releaseNotes,
      htmlUrl: htmlUrl,
      apkDownloadUrl: apkUrl,
      apkFileName: apkName,
      apkSizeBytes: apkSize,
      sha256AssetUrl: shaUrl,
      inlineSha256: inlineSha256,
    );
  }

  static int _apkPriority(String lowerName) =>
      lowerName.contains('arm64') ? 2 : (lowerName.contains('release') ? 1 : 0);

  static html_dom.Element? _findRowElement(html_dom.Element anchor) {
    html_dom.Element? current = anchor.parent;
    for (var depth = 0; depth < 4 && current != null; depth++) {
      if (current.localName == 'li') return current;
      current = current.parent;
    }
    return anchor.parent?.parent;
  }

  static String? _extractInlineSha256(html_dom.Element? row) {
    final digest =
        row?.querySelector('[value^="sha256:"]')?.attributes['value']?.trim();
    if (digest == null || !digest.startsWith('sha256:')) return null;
    final hex = digest.substring(7).trim().toLowerCase();
    return RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) ? hex : null;
  }

  static String? _pickMatchingSha256Url(
    List<({String name, String url})> candidates,
    String? apkName,
  ) {
    if (candidates.isEmpty) return null;
    final lowerApk = apkName?.toLowerCase() ?? '';
    if (lowerApk.isNotEmpty) {
      for (final c in candidates) {
        final lower = c.name.toLowerCase();
        if (lower == '$lowerApk.sha256' || lower.contains(lowerApk)) return c.url;
      }
    }
    return candidates.first.url;
  }

  static int? _parseHumanByteSize(String text) {
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*(MB|KB|GB|Bytes)\b', caseSensitive: false)
        .allMatches(text)
        .lastOrNull;
    final value = double.tryParse(m?.group(1) ?? '');
    if (value == null) return null;
    return switch ((m?.group(2) ?? '').toUpperCase()) {
      'GB' => (value * 1024 * 1024 * 1024).round(),
      'MB' => (value * 1024 * 1024).round(),
      'KB' => (value * 1024).round(),
      _ => value.round(),
    };
  }
}
