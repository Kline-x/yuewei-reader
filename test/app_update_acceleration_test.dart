import 'dart:io';
import 'dart:typed_data';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/update/app_update_dialog_sections.dart';
import 'package:yuewei_reader/features/update/app_update_models.dart';
import 'package:yuewei_reader/features/update/app_update_service.dart';

void main() {
  group('在线更新免限流 Web 兜底与镜像竞速加速', () {
    const sampleInlineSha =
        'a317c123a5224f1dff70deec8447ec0e076ef0b50f58bc040f5178738a31c43b';

    test('parseExpandedAssetsHtml 正确提取 APK、体积、.sha256 链接与内嵌摘要', () {
      const html = '''
<ul>
  <li class="Box-row">
    <a href="/Kline-x/yuewei-reader/releases/download/v1.3.1/app-release.apk">app-release.apk</a>
    <div><input value="sha256:$sampleInlineSha" /></div>
    <span>28.7 MB</span>
  </li>
  <li class="Box-row">
    <a href="/Kline-x/yuewei-reader/releases/download/v1.3.1/app-release.apk.sha256">app-release.apk.sha256</a>
  </li>
</ul>''';

      final info = UpdateReleaseResolver.parseExpandedAssetsHtml(
        tagName: 'v1.3.1',
        expandedHtml: html,
        htmlUrl: 'https://github.com/Kline-x/yuewei-reader/releases/tag/v1.3.1',
        releaseNotes: '加速版更新日志',
      );
      expect(info, isNotNull);
      expect(info!.version, '1.3.1');
      expect(
        info.apkDownloadUrl,
        'https://github.com/Kline-x/yuewei-reader/releases/download/v1.3.1/app-release.apk',
      );
      expect(info.apkSizeBytes, (28.7 * 1024 * 1024).round());
      expect(info.inlineSha256, sampleInlineSha);
      expect(
        info.sha256AssetUrl,
        'https://github.com/Kline-x/yuewei-reader/releases/download/v1.3.1/app-release.apk.sha256',
      );
    });

    test('buildCandidates 默认仅对 GitHub 域名生效，传入显式节点时支持自定义域名', () {
      final nonGh = UpdateMirrorProber.buildCandidates('http://127.0.0.1:8080/a.apk');
      expect(nonGh.length, 1);
      expect(nonGh.first.label, '直连下载');

      final gh = UpdateMirrorProber.buildCandidates(
        'https://github.com/Kline-x/yuewei-reader/releases/download/v1.3.0/app-release.apk',
      );
      expect(gh.length, UpdateMirrorProber.defaultNodes.length);
      expect(gh.first.url, startsWith('https://gh-proxy.com/https://github.com/'));

      final custom = UpdateMirrorProber.buildCandidates(
        'http://127.0.0.1:8080/app.apk',
        nodes: const [
          UpdateDownloadNode(label: '节点A', prefix: ''),
          UpdateDownloadNode(label: '节点B', prefix: ''),
        ],
      );
      expect(custom.map((e) => e.label), ['节点A', '节点B']);
    });

    test('API 403 限流时自动切换免限流 releases/latest 302 + expanded_assets 探测', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/api/releases/latest') {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        if (path == '/web/releases/latest') {
          req.response
            ..statusCode = HttpStatus.found
            ..headers.set(
              'location',
              'http://127.0.0.1:${server.port}/web/releases/tag/v1.3.1',
            );
          await req.response.close();
          return;
        }
        if (path == '/web/releases/expanded_assets/v1.3.1') {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('''
<ul>
  <li>
    <a href="http://127.0.0.1:${server.port}/dl/app-release.apk">app-release.apk</a>
    <div><input value="sha256:$sampleInlineSha" /></div>
    <span>28.7 MB</span>
  </li>
</ul>''');
          await req.response.close();
          return;
        }
        if (path == '/web/releases/tag/v1.3.1') {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('<div data-test-selector="body-content">Web 通道实测日志</div>');
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final base = 'http://127.0.0.1:${server.port}';
      final service = AppUpdateService(
        db: db,
        httpClient: AppHttpClient(),
        latestReleaseApiUrl: '$base/api/releases/latest',
        releaseWebBaseUrl: '$base/web/releases',
        capabilitiesProvider: () => const HostCapabilities(
          platform: 'android',
          supportsVolumeKeyPaging: true,
          versionName: '1.3.0',
          versionCode: 5,
        ),
      );

      final result = await service.checkForUpdate(force: true);
      expect(result.status, AppUpdateCheckStatus.hasUpdate);
      expect(result.release?.version, '1.3.1');
      expect(result.release?.releaseNotes, 'Web 通道实测日志');
      expect(result.release?.inlineSha256, sampleInlineSha);
    });

    test('节点延迟竞速 + 6 线程 Range 分片并发 + 主节点单分片 500 自动切线与零残留清理', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      // 构造 1.2 MB 可校验伪包体（>= 512KB 阈值以触发 6 线程分片下载）
      const payloadSize = 1200 * 1024;
      final payload = Uint8List.fromList(
        List<int>.generate(payloadSize, (i) => (i * 31 + 7) & 0xFF),
      );

      var m1RangeCalls = 0;
      var m2RangeCalls = 0;
      var badNodeCalls = 0;

      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/sha256') {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('$sampleInlineSha  app-release.apk\n');
          await req.response.close();
          return;
        }
        if (path.startsWith('/bad/')) {
          badNodeCalls++;
          req.response.statusCode = HttpStatus.badGateway;
          await req.response.close();
          return;
        }
        final isM1 = path.startsWith('/m1/');
        final isM2 = path.startsWith('/m2/');
        if (!isM1 && !isM2) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }

        final rangeHeader = req.headers.value('range') ?? '';
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(rangeHeader);
        if (m == null) {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentLength = payloadSize
            ..add(payload);
          await req.response.close();
          return;
        }

        final start = int.parse(m.group(1)!);
        final end = int.parse(m.group(2)!).clamp(start, payloadSize - 1);

        // m2 在探测时故意慢 40ms，使 m1 成为优先主节点
        if (start == 0 && end == 0 && isM2) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }

        // m1 在第二个分片请求（非 bytes=0-0 探测）故意返回 500，验证跨节点自动切线重拉
        if (isM1 && !(start == 0 && end == 0)) {
          m1RangeCalls++;
          if (m1RangeCalls == 2) {
            req.response.statusCode = HttpStatus.internalServerError;
            await req.response.close();
            return;
          }
        } else if (isM2 && !(start == 0 && end == 0)) {
          m2RangeCalls++;
        }

        final slice = payload.sublist(start, end + 1);
        req.response
          ..statusCode = HttpStatus.partialContent
          ..headers.set('content-range', 'bytes $start-$end/$payloadSize')
          ..headers.contentLength = slice.length
          ..add(slice);
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('yuewei_accel_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final base = 'http://127.0.0.1:${server.port}';

      String? installedPath;
      String? installedSha;
      final service = AppUpdateService(
        db: db,
        httpClient: AppHttpClient(),
        tempDirProvider: () async => tempDir,
        downloadNodes: [
          UpdateDownloadNode(label: '坏节点', prefix: '$base/bad'),
          UpdateDownloadNode(label: '主节点M1', prefix: '$base/m1'),
          UpdateDownloadNode(label: '备用节点M2', prefix: '$base/m2'),
        ],
        installApkHandler: ({required filePath, expectedSha256}) async {
          installedPath = filePath;
          installedSha = expectedSha256;
          return 'STARTED';
        },
      );

      final release = AppReleaseInfo(
        tagName: 'v1.3.1',
        version: '1.3.1',
        name: '1.3.1',
        releaseNotes: '',
        htmlUrl: '$base/tag',
        apkDownloadUrl: '/app-release.apk',
        apkFileName: 'app-release.apk',
        apkSizeBytes: payloadSize,
        sha256AssetUrl: '$base/sha256',
      );

      final labels = <String>[];
      var lastReceived = 0;
      final outcome = await service.downloadAndInstallApk(
        release,
        onSpeedProgress: (r, t, speed, label) {
          lastReceived = r;
          labels.add(label);
        },
      );

      expect(outcome.status, ApkInstallStatus.started);
      expect(badNodeCalls, greaterThanOrEqualTo(1));
      expect(m1RangeCalls, greaterThanOrEqualTo(5));
      expect(m2RangeCalls, greaterThanOrEqualTo(1));
      expect(lastReceived, payloadSize);
      expect(labels.any((l) => l.contains('6线程')), isTrue);
      expect(installedSha, sampleInlineSha);
      expect(installedPath, isNotNull);

      final writtenBytes = await File(installedPath!).readAsBytes();
      expect(writtenBytes, equals(payload));

      // 验证分片目录与 .part 均已彻底清除
      final updatesDir = Directory('${tempDir.path}/yuewei_updates');
      final entries = await updatesDir.list().toList();
      expect(entries.length, 1);
      expect(entries.single.path, installedPath);
    });

    testWidgets('UpdateDownloadProgressBar 展示实时速率与节点标签且格式准确', (tester) async {
      expect(UpdateDownloadProgressBar.formatSpeed(0), '');
      expect(UpdateDownloadProgressBar.formatSpeed(512), '512 B/s');
      expect(UpdateDownloadProgressBar.formatSpeed(640 * 1024), '640 KB/s');
      expect(UpdateDownloadProgressBar.formatSpeed(3.45 * 1024 * 1024), '3.5 MB/s');

      await tester.pumpWidget(
        MaterialApp(
          theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(),
          home: const Scaffold(
            body: UpdateDownloadProgressBar(
              receivedBytes: 10 * 1024 * 1024,
              totalBytes: 20 * 1024 * 1024,
              bytesPerSecond: 3.45 * 1024 * 1024,
              sourceLabel: '主站加速 · 6线程',
            ),
          ),
        ),
      );

      expect(find.text('正在下载安装包 · 50%'), findsOneWidget);
      expect(find.text('主站加速 · 6线程'), findsOneWidget);
      expect(find.text('3.5 MB/s'), findsOneWidget);
    });
  });
}
