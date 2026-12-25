import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:fast_gbk/fast_gbk.dart';

/// 全局共享网络客户端（单例复用连接池、透传 CancelToken、单次无损编码解码）
class AppHttpClient {
  AppHttpClient({Dio? dio}) : _dio = dio ?? _buildDefaultDio();

  final Dio _dio;

  static Dio _buildDefaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
        sendTimeout: const Duration(seconds: 6),
        followRedirects: true,
        maxRedirects: 5,
        responseType: ResponseType.bytes,
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 15; 23013RK75C) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,application/json;q=0.8,*/*;q=0.7',
          'Accept-Language': 'zh-CN,zh;q=0.9',
        },
        validateStatus: (status) => status != null && status < 500,
      ),
    );
  }

  /// 安全将文本编码为 GBK 字节流（超出 GBK 字符集的字符自动降级为 UTF-8，绝不抛异常）
  static Uint8List _encodeGbkSafe(String input) {
    final out = BytesBuilder(copy: false);
    for (final rune in input.runes) {
      if (rune < 0x80) {
        out.addByte(rune);
        continue;
      }
      final ch = String.fromCharCode(rune);
      if (rune > 0xFFFF || (rune >= 0xD800 && rune <= 0xDFFF)) {
        out.add(utf8.encode(ch));
        continue;
      }
      try {
        final encoded = gbk.encode(ch);
        final isReplacement = encoded.length == 2 &&
            encoded[0] == 0xA7 &&
            encoded[1] == 0xF6 &&
            rune != 0xE7B3;
        if (encoded.isEmpty || isReplacement) {
          out.add(utf8.encode(ch));
        } else {
          out.add(encoded);
        }
      } catch (_) {
        out.add(utf8.encode(ch));
      }
    }
    return out.takeBytes();
  }

  /// 按指定字符集对搜索关键词执行 URL 百分比编码（完美兼容 GBK 老牌网文站）
  static String encodeQuery(String input, String charset) {
    final lower = charset.trim().toLowerCase();
    if (lower.contains('gb')) {
      final bytes = _encodeGbkSafe(input);
      final buf = StringBuffer();
      for (final b in bytes) {
        if ((b >= 0x30 && b <= 0x39) ||
            (b >= 0x41 && b <= 0x5A) ||
            (b >= 0x61 && b <= 0x7A) ||
            b == 0x2D ||
            b == 0x5F ||
            b == 0x2E) {
          buf.writeCharCode(b);
        } else {
          buf.write('%${b.toRadixString(16).padLeft(2, '0').toUpperCase()}');
        }
      }
      return buf.toString();
    }
    return Uri.encodeQueryComponent(input);
  }

  static const Set<int> _redirectStatuses = {301, 302, 303, 307, 308};

  static bool _isSameOrigin(Uri a, Uri b) =>
      a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
      a.host.toLowerCase() == b.host.toLowerCase() &&
      a.port == b.port;

  static String? _resolveRedirectReferer(Uri from, Uri to) {
    if (from.scheme.toLowerCase() == 'https' &&
        to.scheme.toLowerCase() == 'http') {
      return null;
    }
    return _isSameOrigin(from, to) ? from.toString() : '${from.origin}/';
  }

  static String _canonicalVisitKey(Uri uri) => uri.removeFragment().toString();

  /// 发起请求并自动解码响应体（禁用底层跟跳并由受控 3xx 循环接管，校验协议白名单与防 Referer 泄漏）
  Future<HttpFetchResult> fetchText(
    String url, {
    String method = 'GET',
    String? body,
    String? referer,
    String charsetHint = 'auto',
    Duration? timeout,
    CancelToken? cancelToken,
  }) async {
    final sw = Stopwatch()..start();
    final isGbkHint = charsetHint.trim().toLowerCase().contains('gb');
    var currentUrl = url;
    var currentMethod = method.toUpperCase() == 'POST' ? 'POST' : 'GET';
    String? currentBody = currentMethod == 'POST' ? body : null;
    var currentReferer = referer;
    final initialUri = Uri.tryParse(currentUrl);
    final visitedRedirects = <String>{
      initialUri != null ? _canonicalVisitKey(initialUri) : currentUrl,
    };

    late Response<List<int>> resp;
    String? redirectError;
    for (var hop = 0; hop <= 5; hop++) {
      final isPost = currentMethod == 'POST';
      final headers = <String, dynamic>{};
      if (currentReferer != null && currentReferer.isNotEmpty) {
        headers['Referer'] = currentReferer;
      }
      if (isPost) {
        headers['Content-Type'] = isGbkHint
            ? 'application/x-www-form-urlencoded; charset=gbk'
            : 'application/x-www-form-urlencoded';
      }

      final Object? requestData;
      if (!isPost || currentBody == null) {
        requestData = null;
      } else if (isGbkHint) {
        requestData = _encodeGbkSafe(currentBody);
      } else {
        requestData = currentBody;
      }

      final options = Options(
        method: currentMethod,
        headers: headers,
        followRedirects: false,
        maxRedirects: 0,
        responseType: ResponseType.bytes,
        sendTimeout: timeout,
        receiveTimeout: timeout,
      );

      resp = await _dio.request<List<int>>(
        currentUrl,
        data: requestData,
        options: options,
        cancelToken: cancelToken,
      );

      final code = resp.statusCode ?? 0;
      if (_redirectStatuses.contains(code)) {
        if (hop >= 5) {
          redirectError = '重定向超过 5 次';
          break;
        }
        final locList = resp.headers['location'];
        final loc =
            (locList != null && locList.isNotEmpty) ? locList.first.trim() : '';
        if (loc.isEmpty) {
          redirectError = '重定向缺少 Location 头';
          break;
        }
        final baseUri = resp.realUri.hasScheme
            ? resp.realUri
            : Uri.tryParse(currentUrl);
        if (baseUri == null) {
          redirectError = '非法重定向源地址';
          break;
        }
        Uri nextUri;
        try {
          nextUri = baseUri.resolve(loc);
        } catch (_) {
          redirectError = '非法重定向 Location: $loc';
          break;
        }
        final isHttp =
            nextUri.isScheme('http') || nextUri.isScheme('https');
        if (!isHttp || nextUri.host.isEmpty) {
          redirectError = '拒绝非 HTTP(S) 重定向目标: ${nextUri.scheme}';
          break;
        }
        if ((code == 307 || code == 308) &&
            isPost &&
            !_isSameOrigin(baseUri, nextUri)) {
          redirectError = '拒绝跨源重发 POST 请求体';
          break;
        }
        if (!visitedRedirects.add(_canonicalVisitKey(nextUri))) {
          redirectError = '检测到循环重定向';
          break;
        }
        currentReferer = _resolveRedirectReferer(baseUri, nextUri);
        currentUrl = nextUri.toString();
        if (code == 301 || code == 302 || code == 303) {
          currentMethod = 'GET';
          currentBody = null;
        }
        continue;
      }
      break;
    }
    sw.stop();

    final statusCode = resp.statusCode ?? 0;
    final bytes = resp.data ?? const <int>[];
    if (redirectError != null || statusCode >= 300 || bytes.isEmpty) {
      throw DioException(
        requestOptions: resp.requestOptions,
        response: resp,
        message: redirectError ?? 'HTTP $statusCode',
      );
    }

    final contentType = resp.headers.value('content-type') ?? '';
    final decoded = decodeBytes(
      bytes,
      contentType: contentType,
      charsetHint: charsetHint,
    );
    final resolvedFinalUrl = resp.realUri.toString().isNotEmpty
        ? resp.realUri.toString()
        : currentUrl;
    return HttpFetchResult(
      body: decoded,
      latencyMs: sw.elapsedMilliseconds,
      statusCode: statusCode,
      finalUrl: resolvedFinalUrl,
    );
  }

  /// 轻量 HEAD/GET 探活测速
  Future<int> ping(String url, {Duration timeout = const Duration(seconds: 8)}) async {
    final sw = Stopwatch()..start();
    final resp = await _dio.get<List<int>>(
      url,
      options: Options(
        receiveTimeout: timeout,
        sendTimeout: timeout,
        responseType: ResponseType.bytes,
      ),
    );
    sw.stop();
    if ((resp.statusCode ?? 0) >= 400) {
      throw StateError('HTTP ${resp.statusCode}');
    }
    return sw.elapsedMilliseconds;
  }

  /// 单次无损字符集探测与解码（BOM → Header → 前4KB meta → 严格UTF8探测 → 安全回退）
  static String decodeBytes(
    List<int> bytes, {
    String contentType = '',
    String charsetHint = 'auto',
  }) {
    if (bytes.isEmpty) return '';

    // 1. UTF-8 BOM
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }

    final detected = _resolveCharset(bytes, contentType, charsetHint);
    if (detected == 'gbk') {
      return gbk.decode(bytes, allowMalformed: true);
    }
    if (detected == 'utf-8') {
      return utf8.decode(bytes, allowMalformed: true);
    }

    // 2. 先尝试严格 UTF-8，若遇非法字节序列再安全降级为 GBK（兼容无声明的老站点）
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } catch (_) {
      return gbk.decode(bytes, allowMalformed: true);
    }
  }

  static String _resolveCharset(
    List<int> bytes,
    String contentType,
    String charsetHint,
  ) {
    final ctLower = contentType.toLowerCase();
    if (ctLower.contains('gbk') ||
        ctLower.contains('gb2312') ||
        ctLower.contains('gb18030')) {
      return 'gbk';
    }
    if (ctLower.contains('utf-8') || ctLower.contains('utf8')) {
      return 'utf-8';
    }

    final headLen = bytes.length > 4096 ? 4096 : bytes.length;
    final head = latin1.decode(bytes.sublist(0, headLen), allowInvalid: true).toLowerCase();
    final metaMatch = RegExp(
      r'''charset\s*=\s*["']?\s*([a-z0-9\-_]+)''',
      caseSensitive: false,
    ).firstMatch(head);
    if (metaMatch != null) {
      final cs = metaMatch.group(1) ?? '';
      if (cs.contains('gb')) return 'gbk';
      if (cs.contains('utf')) return 'utf-8';
    }

    final hint = charsetHint.trim().toLowerCase();
    if (hint.contains('gb')) return 'gbk';
    if (hint.contains('utf')) return 'utf-8';
    return 'auto';
  }
}

class HttpFetchResult {
  const HttpFetchResult({
    required this.body,
    required this.latencyMs,
    required this.statusCode,
    required this.finalUrl,
  });

  final String body;
  final int latencyMs;
  final int statusCode;
  final String finalUrl;
}
