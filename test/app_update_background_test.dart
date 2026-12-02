import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/app/providers.dart';
import 'package:yuewei_reader/core/database/app_database.dart';
import 'package:yuewei_reader/core/network/app_http_client.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';
import 'package:yuewei_reader/design_system/components/soft_switch.dart';
import 'package:yuewei_reader/design_system/tokens/soft_tokens.dart';
import 'package:yuewei_reader/features/settings/presentation/settings_app_update_card.dart';
import 'package:yuewei_reader/features/update/app_update_dialog.dart';
import 'package:yuewei_reader/features/update/app_update_models.dart';
import 'package:yuewei_reader/features/update/app_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const androidCaps = HostCapabilities(platform: 'android', supportsVolumeKeyPaging: true, versionName: '1.3.0', versionCode: 5);

  AppReleaseInfo makeRelease({required String url, required int size, String? shaUrl, String? inlineSha}) => AppReleaseInfo(
        tagName: 'v1.3.1', version: '1.3.1', name: '阅微 v1.3.1', releaseNotes: '后台静默预下载与直连优化',
        htmlUrl: 'https://github.com/Kline-x/yuewei-reader/releases/tag/v1.3.1',
        apkDownloadUrl: url, apkFileName: 'app-arm64-release.apk', apkSizeBytes: size, sha256AssetUrl: shaUrl, inlineSha256: inlineSha);

  Widget wrapThemed(Widget child) =>
      MaterialApp(theme: SoftTokens.resolve(SoftPalette.mistyJade, isDark: false).toThemeData(), home: Scaffold(body: child));

  group('UpdateReleaseResolver 真实 DOM 与 HTML 直连', () {
    test('解析 li>div>span>a DOM 体积与 inlineSha256 且 HTML 直连不走代理', () async {
      final sha = sha256.convert(utf8.encode('real-apk-payload')).toString();
      const universalSha = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      final html = '''
<ul>
  <li class="Box-row"><div><span><a href="/Kline-x/yuewei-reader/releases/download/v1.3.1/app-universal.apk">app-universal.apk</a></span></div>
    <div><clipboard-copy value="sha256:$universalSha"></clipboard-copy><span>34.2 MB</span></div></li>
  <li class="Box-row"><div><span><a href="/Kline-x/yuewei-reader/releases/download/v1.3.1/app-arm64-release.apk">app-arm64-release.apk</a></span></div>
    <div><clipboard-copy value="sha256:$sha"></clipboard-copy><span>30.5 MB</span></div></li>
  <li class="Box-row"><div><span><a href="/Kline-x/yuewei-reader/releases/download/v1.3.1/app-arm64-release.apk.sha256">app-arm64-release.apk.sha256</a></span></div></li>
</ul>''';
      final requestedUrls = <String>[];
      final webDio = Dio()..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final url = options.uri.toString();
        requestedUrls.add(url);
        if (url.endsWith('/releases/latest')) {
          return handler.resolve(Response(requestOptions: options, statusCode: 302,
              headers: Headers.fromMap({'location': ['https://github.com/Kline-x/yuewei-reader/releases/tag/v1.3.1']})));
        }
        if (url.endsWith('/expanded_assets/v1.3.1')) {
          return handler.resolve(Response(requestOptions: options, statusCode: 200, data: html));
        }
        if (url.endsWith('/releases/tag/v1.3.1')) {
          return handler.resolve(Response(requestOptions: options, statusCode: 200, data: '<div data-test-selector="body-content">直连更新日志</div>'));
        }
        return handler.reject(DioException(requestOptions: options));
      }));

      final info = await UpdateReleaseResolver(httpClient: AppHttpClient(), webDio: webDio).fetchLatestReleaseViaWeb();
      expect((info?.apkFileName, info?.apkSizeBytes, info?.inlineSha256, info?.releaseNotes),
          ('app-arm64-release.apk', (30.5 * 1024 * 1024).round(), sha, '直连更新日志'));
      expect(info?.sha256AssetUrl, endsWith('app-arm64-release.apk.sha256'));
      expect(requestedUrls, [
        'https://github.com/Kline-x/yuewei-reader/releases/latest',
        'https://github.com/Kline-x/yuewei-reader/releases/expanded_assets/v1.3.1',
        'https://github.com/Kline-x/yuewei-reader/releases/tag/v1.3.1',
      ]);
      expect(requestedUrls.any((u) => u.contains('gh-proxy')), isFalse);
    });
  });

  group('AppUpdateService 校验、Controller 状态机与 UI 联动', () {
    late HttpServer server;
    late Directory tempDir;
    late AppDatabase db;
    late List<int> apkBytes;
    late String realSha, servedSha;
    late int apkReqCount, installCalls;
    Completer<void>? chunkGate;
    HttpOverrides? prevOverrides;

    setUp(() async {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      tempDir = await Directory.systemTemp.createTemp('yuewei_bg_test_');
      db = AppDatabase(NativeDatabase.memory());
      apkBytes = List<int>.generate(96 * 1024, (i) => (i * 17 + 3) & 0xFF);
      realSha = sha256.convert(apkBytes).toString();
      servedSha = realSha;
      apkReqCount = 0;
      installCalls = 0;
      chunkGate = null;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final base = 'http://127.0.0.1:${server.port}';
        if (req.uri.path == '/api/latest') {
          req.response..statusCode = 200..headers.contentType = ContentType.json..write(jsonEncode({
            'tag_name': 'v1.3.1', 'name': '阅微 1.3.1', 'body': '新增后台更新',
            'html_url': 'https://github.com/Kline-x/yuewei-reader/releases/tag/v1.3.1',
            'assets': [
              {'name': 'app-arm64-release.apk', 'size': apkBytes.length, 'browser_download_url': '$base/apk'},
              {'name': 'app-arm64-release.apk.sha256', 'size': 90, 'browser_download_url': '$base/sha'},
            ],
          }));
        } else if (req.uri.path == '/sha') {
          req.response..statusCode = 200..write('$servedSha  app-arm64-release.apk\n');
        } else if (req.uri.path == '/apk') {
          if (req.headers.value('range') == 'bytes=0-0') {
            req.response..statusCode = 206..headers.set('content-range', 'bytes 0-0/${apkBytes.length}')..headers.contentLength = 1..add([apkBytes.first]);
          } else {
            apkReqCount++;
            req.response..statusCode = 200..headers.contentLength = apkBytes.length;
            req.response.add(apkBytes.sublist(0, 16 * 1024));
            await req.response.flush();
            if (chunkGate != null && !chunkGate!.isCompleted) await chunkGate!.future;
            req.response.add(apkBytes.sublist(16 * 1024));
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      if (chunkGate != null && !chunkGate!.isCompleted) chunkGate!.complete();
      HttpOverrides.global = prevOverrides;
      await server.close(force: true);
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    AppUpdateService buildService() => AppUpdateService(
          db: db, httpClient: AppHttpClient(),
          capabilitiesProvider: () => androidCaps, tempDirProvider: () async => tempDir,
          latestReleaseApiUrl: 'http://127.0.0.1:${server.port}/api/latest',
          installApkHandler: ({required filePath, expectedSha256}) async { installCalls++; return 'STARTED'; },
          openExternalUrlHandler: (_) async => true,
        );

    ProviderContainer buildContainer(AppUpdateService service, {required bool Function() isWifi}) =>
        ProviderContainer(overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appUpdateServiceProvider.overrideWithValue(service),
          updateWifiNetworkCheckerProvider.overrideWithValue(() async => isWifi()),
        ]);

    Future<void> poll(bool Function() done, [int max = 80]) async {
      for (var i = 0; i < max && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test('真 SHA-256 校验命中 DOWNLOADED_READY / CACHED_READY 及篡改删包拦截', () async {
      final service = buildService();
      final base = 'http://127.0.0.1:${server.port}';
      final rel = makeRelease(url: '$base/apk', size: apkBytes.length, shaUrl: '$base/sha', inlineSha: realSha);

      final dl = await service.downloadAndInstallApk(rel, installAfterDownload: false);
      expect((dl.status, dl.statusCode, installCalls, apkReqCount), (ApkInstallStatus.started, 'DOWNLOADED_READY', 0, 1));

      final verified = await service.findCachedVerifiedApk(rel);
      expect(verified?.expectedSha256, realSha);
      final staleLegacy = File('${tempDir.path}/yuewei_updates/app-arm64-release.apk')..writeAsBytesSync(apkBytes);
      expect(staleLegacy.existsSync(), isTrue);
      final nextVer = makeRelease(url: '$base/apk', size: apkBytes.length, shaUrl: '$base/sha');
      expect(await service.findCachedVerifiedApk(AppReleaseInfo(
        tagName: 'v1.3.2', version: '1.3.2', name: '1.3.2', releaseNotes: '', htmlUrl: nextVer.htmlUrl,
        apkDownloadUrl: nextVer.apkDownloadUrl, apkFileName: nextVer.apkFileName, apkSizeBytes: nextVer.apkSizeBytes, sha256AssetUrl: nextVer.sha256AssetUrl,
      )), isNull);

      final cached = await service.downloadAndInstallApk(rel, installAfterDownload: false);
      expect((cached.statusCode, apkReqCount), ('CACHED_READY', 1));
      final webApproxRel = makeRelease(url: '$base/apk', size: apkBytes.length - 48000, shaUrl: '$base/sha', inlineSha: realSha);
      expect((await service.downloadAndInstallApk(webApproxRel, installAfterDownload: false)).statusCode, 'CACHED_READY');

      await File(verified!.filePath).writeAsBytes(List<int>.filled(apkBytes.length, 0x11));
      expect(await service.findCachedVerifiedApk(rel), isNull);

      servedSha = sha256.convert(utf8.encode('tampered')).toString();
      final mismatch = await service.downloadAndInstallApk(rel, installAfterDownload: false);
      expect(mismatch.status, ApkInstallStatus.hashMismatch);
      expect(File(verified.filePath).existsSync(), isFalse);
    });

    test('Controller 状态机：同版本防重入、Wi-Fi 预下载开关与取消清残留', () async {
      var isWifi = false;
      final container = buildContainer(buildService(), isWifi: () => isWifi);
      addTearDown(container.dispose);
      final ctrl = container.read(appUpdateControllerProvider.notifier);
      await ctrl.loadPreferences();

      expect((await ctrl.checkAuto()).hasUpdate, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect((container.read(appUpdateControllerProvider).downloading, apkReqCount), (false, 0));

      await ctrl.setWifiAutoDownloadEnabled(false);
      isWifi = true;
      await db.setPreference(kPrefUpdateLastAutoCheckDay, '');
      await ctrl.checkAuto();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(apkReqCount, 0);

      await ctrl.setWifiAutoDownloadEnabled(true);
      await db.setPreference(kPrefUpdateLastAutoCheckDay, '');
      chunkGate = Completer<void>();
      await ctrl.checkAuto();
      await poll(() => apkReqCount > 0);
      expect(container.read(appUpdateControllerProvider).downloading, isTrue);

      final rel = container.read(appUpdateControllerProvider).availableRelease!;
      final f1 = ctrl.startBackgroundDownload(rel, installWhenReady: false);
      final f2 = ctrl.startBackgroundDownload(rel, installWhenReady: false);
      expect((identical(f1, f2), apkReqCount), (true, 1));

      ctrl.cancelBackgroundDownload();
      expect((await f1).status, ApkInstallStatus.cancelled);
      final updatesDir = Directory('${tempDir.path}/yuewei_updates');
      await poll(() => !updatesDir.existsSync() || updatesDir.listSync().isEmpty);
      final st = container.read(appUpdateControllerProvider);
      expect((st.downloading, st.readyApkPath), (false, null));
      expect(updatesDir.existsSync() ? updatesDir.listSync() : const [], isEmpty);

      chunkGate = null;
      await db.setPreference(kPrefUpdateLastAutoCheckDay, '');
      await ctrl.checkAuto();
      await poll(() => container.read(appUpdateControllerProvider).readyApkPath != null);
      expect((container.read(appUpdateControllerProvider).readyApkVersion, installCalls), ('1.3.1', 0));
    });

    testWidgets('AppUpdateDialog 后台下载不中断、取消按钮与就绪秒装联动', (tester) async {
      final service = buildService();
      final container = buildContainer(service, isWifi: () => true);
      addTearDown(container.dispose);
      final base = 'http://127.0.0.1:${server.port}';
      final rel = makeRelease(url: '$base/apk', size: apkBytes.length, shaUrl: '$base/sha');
      chunkGate = Completer<void>();

      Future<void> waitIo(bool Function() done) async {
        for (var i = 0; i < 60 && !done(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: wrapThemed(Builder(builder: (ctx) => ElevatedButton(
          onPressed: () => showAppUpdateDialog(ctx, release: rel, currentVersion: '1.3.0', service: service, supportsInAppApkInstall: true),
          child: const Text('open_dialog'),
        ))),
      ));

      await tester.tap(find.text('open_dialog'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即更新'));
      await waitIo(() => find.text('后台下载').evaluate().isNotEmpty);
      expect(find.text('后台下载'), findsOneWidget);
      expect(find.text('取消下载'), findsOneWidget);

      await tester.tap(find.text('后台下载'));
      await tester.pumpAndSettle();
      expect(find.byType(AppUpdateDialog), findsNothing);
      expect(container.read(appUpdateControllerProvider).downloading, isTrue);

      chunkGate!.complete();
      await waitIo(() => !container.read(appUpdateControllerProvider).downloading);
      final st = container.read(appUpdateControllerProvider);
      expect((st.downloading, st.lastOutcome?.statusCode, installCalls), (false, 'STARTED', 1));

      await tester.tap(find.text('open_dialog'));
      await tester.pumpAndSettle();
      expect(find.text('安装包已后台准备就绪 · 点击即可秒装'), findsOneWidget);
      expect(find.text('立即安装'), findsOneWidget);
      await tester.tap(find.text('立即安装'));
      await waitIo(() => installCalls == 2);
      await tester.pumpAndSettle();
      expect(installCalls, 2);

      chunkGate = Completer<void>();
      container.read(appUpdateControllerProvider.notifier).cancelBackgroundDownload();
      await tester.tap(find.text('open_dialog'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即更新'));
      await waitIo(() => find.text('取消下载').evaluate().isNotEmpty);
      await tester.tap(find.text('取消下载'));
      await tester.pumpAndSettle();
      expect(container.read(appUpdateControllerProvider).downloading, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('SettingsAppUpdateCard 展示后台进度速率、就绪绿标并持久化 Wi-Fi 开关', (tester) async {
      final container = buildContainer(buildService(), isWifi: () => true);
      addTearDown(container.dispose);
      final rel = makeRelease(url: 'http://127.0.0.1:${server.port}/apk', size: 20 * 1024 * 1024);

      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: wrapThemed(Consumer(builder: (context, ref, _) {
          final st = ref.watch(appUpdateControllerProvider);
          return SettingsAppUpdateCard(
            caps: androidCaps,
            updateState: AppUpdateBadgeState(
              downloading: true, downloadingRelease: rel, receivedBytes: 10 * 1024 * 1024,
              totalBytes: 20 * 1024 * 1024, bytesPerSecond: 2.5 * 1024 * 1024, wifiAutoDownloadEnabled: st.wifiAutoDownloadEnabled,
            ),
            onTapUpdate: () {},
            onToggleWifiAutoDownload: (v) => ref.read(appUpdateControllerProvider.notifier).setWifiAutoDownloadEnabled(v),
          );
        })),
      ));
      await tester.pumpAndSettle();
      expect(find.text('正在后台下载 · 50% · 2.5 MB/s'), findsOneWidget);

      await tester.tap(find.descendant(of: find.byType(SettingsAppUpdateCard), matching: find.byType(SoftSwitch)));
      await tester.pumpAndSettle();
      expect(await db.getPreference(kPrefUpdateWifiAutoDownload), 'false');

      await tester.pumpWidget(wrapThemed(SettingsAppUpdateCard(
        caps: androidCaps,
        updateState: const AppUpdateBadgeState(readyApkPath: '/tmp/ready.apk', readyApkVersion: '1.3.1'),
        onTapUpdate: () {}, onToggleWifiAutoDownload: (_) {},
      )));
      await tester.pumpAndSettle();
      expect(find.text('已就绪 v1.3.1'), findsOneWidget);
      expect(find.text('新版本 v1.3.1 已就绪 · 点击立即安装'), findsOneWidget);
    });
  });
}
