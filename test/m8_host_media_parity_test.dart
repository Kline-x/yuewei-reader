import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yuewei_reader/core/platform/host_bridge.dart';

const _hostChannel = MethodChannel('com.kline.yuewei/host_bridge');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M8 宿主媒体与文件扩展双端源码对齐门禁', () {
    test('Dart 契约与 Android / iOS 原生源码关键字及无感权限约束完整对齐', () {
      final hostBridgeText =
          File('lib/core/platform/host_bridge.dart').readAsStringSync();
      final mainActivityText = File(
        'android/app/src/main/kotlin/com/kline/yuewei_reader/MainActivity.kt',
      ).readAsStringSync();
      final mediaHelperFile = File(
        'android/app/src/main/kotlin/com/kline/yuewei_reader/NativeMediaHelper.kt',
      );
      final filePathsText =
          File('android/app/src/main/res/xml/file_paths.xml').readAsStringSync();
      final manifestText =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final swiftText = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      final plistText = File('ios/Runner/Info.plist').readAsStringSync();

      expect(mediaHelperFile.existsSync(), isTrue);
      final mediaHelperText = mediaHelperFile.readAsStringSync();

      for (final token in [
        'pickImageFile',
        'exportBinaryFile',
        'shareBinaryFile',
      ]) {
        expect(hostBridgeText, contains(token), reason: 'HostBridge 缺少 $token');
        expect(mainActivityText, contains(token), reason: 'MainActivity 缺少 $token');
        expect(mediaHelperText, contains(token), reason: 'NativeMediaHelper 缺少 $token');
        expect(swiftText, contains(token), reason: 'AppDelegate.swift 缺少 $token');
      }

      expect(mainActivityText, contains('NativeMediaHelper'));
      expect(mainActivityText, contains('isAnyPickerBusy'));

      expect(filePathsText, contains('yuewei_updates/'));
      expect(filePathsText, contains('yuewei_shares/'));

      for (final token in [
        'ACTION_OPEN_DOCUMENT',
        'EXTRA_MIME_TYPES',
        '"image/png"',
        '"image/jpeg"',
        '"image/webp"',
        '"image/gif"',
        '25L * 1024L * 1024L',
        'picked_images',
        'ACTION_CREATE_DOCUMENT',
        'EXTRA_TITLE',
        'ACTION_SEND',
        'ClipData',
        'FLAG_GRANT_READ_URI_PERMISSION',
        'FileProvider.getUriForFile',
        'yuewei_shares',
        'createChooser',
      ]) {
        expect(
          mediaHelperText,
          contains(token),
          reason: 'NativeMediaHelper.kt 缺少关键字 $token',
        );
      }

      for (final token in [
        'import PhotosUI',
        'PHPickerViewController',
        'config.filter = .images',
        'config.selectionLimit = 1',
        '25 * 1024 * 1024',
        'picked_images',
        'loadFileRepresentation',
        'presentationControllerDidDismiss',
        'yuewei_exports',
        'forExporting:',
        'yuewei_shares',
        'UIActivityViewController',
        'popoverPresentationController',
      ]) {
        expect(
          swiftText,
          contains(token),
          reason: 'AppDelegate.swift 缺少关键字 $token',
        );
      }
      expect(swiftText.contains('readData(ofLength:'), isFalse);

      // 验证不额外申请敏感相册或外置存储权限弹窗
      expect(manifestText.contains('READ_MEDIA_IMAGES'), isFalse);
      expect(manifestText.contains('WRITE_EXTERNAL_STORAGE'), isFalse);
      expect(plistText.contains('NSPhotoLibraryAddUsageDescription'), isFalse);
    });
  });

  group('HostBridge M8 媒体与二进制文件方法调用单测', () {
    final calls = <MethodCall>[];
    var throwPlatformError = false;
    Map<String, dynamic>? mockImagePayload;
    String? mockExportResult;
    bool? mockShareResult;

    setUp(() {
      calls.clear();
      throwPlatformError = false;
      mockImagePayload = {
        'path': '/tmp/picked_images/cover_01.png',
        'name': 'cover_01.png',
        'size': 4096,
      };
      mockExportResult = '书摘分享_20261129.png';
      mockShareResult = true;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_hostChannel, (call) async {
        calls.add(call);
        if (throwPlatformError) {
          throw PlatformException(code: 'TEST_ERR', message: '模拟宿主异常');
        }
        return switch (call.method) {
          'pickImageFile' => mockImagePayload,
          'exportBinaryFile' => mockExportResult,
          'shareBinaryFile' => mockShareResult,
          _ => null,
        };
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_hostChannel, null);
    });

    test('pickImageFile 正确解析返回结构、缺省文件名及取消与异常回落', () async {
      final picked = await HostBridge.instance.pickImageFile();
      expect(calls.last.method, 'pickImageFile');
      expect(picked?.path, '/tmp/picked_images/cover_01.png');
      expect(picked?.name, 'cover_01.png');
      expect(picked?.size, 4096);

      // name 缺省时自动从 path 提取文件名
      mockImagePayload = {'path': '/tmp/picked_images/fallback.jpg', 'size': 1024};
      final fallbackNamed = await HostBridge.instance.pickImageFile();
      expect(fallbackNamed?.name, 'fallback.jpg');
      expect(fallbackNamed?.size, 1024);

      // 取消或无效路径回落 null
      mockImagePayload = null;
      expect(await HostBridge.instance.pickImageFile(), isNull);

      mockImagePayload = {'path': '   ', 'name': 'empty.png', 'size': 10};
      expect(await HostBridge.instance.pickImageFile(), isNull);

      // PlatformException 与 MissingPluginException 回落 null
      throwPlatformError = true;
      expect(await HostBridge.instance.pickImageFile(), isNull);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_hostChannel, null);
      expect(await HostBridge.instance.pickImageFile(), isNull);
    });

    test('exportBinaryFile 透传参数、空字节拦截、取消与异常回落', () async {
      final bytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);

      final savedDefault = await HostBridge.instance.exportBinaryFile(
        fileName: '书摘分享_20261129.png',
        bytes: bytes,
      );
      expect(savedDefault, '书摘分享_20261129.png');
      expect(calls.last.method, 'exportBinaryFile');
      final args1 = calls.last.arguments as Map<Object?, Object?>;
      expect(args1['fileName'], '书摘分享_20261129.png');
      expect(args1['bytes'], bytes);
      expect(args1['mimeType'], 'image/png');

      // 自定义 mimeType 与空白名称回落
      mockExportResult = '  cover.jpg  ';
      final savedCustom = await HostBridge.instance.exportBinaryFile(
        fileName: '   ',
        bytes: bytes,
        mimeType: 'image/jpeg',
      );
      expect(savedCustom, 'cover.jpg');
      final args2 = calls.last.arguments as Map<Object?, Object?>;
      expect(args2['fileName'], 'yuewei_export.png');
      expect(args2['mimeType'], 'image/jpeg');

      // 空字节直接拦截，不触发通道调用
      final countBeforeEmpty = calls.length;
      expect(
        await HostBridge.instance.exportBinaryFile(
          fileName: 'empty.png',
          bytes: Uint8List(0),
        ),
        isNull,
      );
      expect(calls.length, countBeforeEmpty);

      // 取消（null / 空白）回落 null
      mockExportResult = null;
      expect(
        await HostBridge.instance.exportBinaryFile(
          fileName: 'cancel.png',
          bytes: bytes,
        ),
        isNull,
      );
      mockExportResult = '   ';
      expect(
        await HostBridge.instance.exportBinaryFile(
          fileName: 'blank.png',
          bytes: bytes,
        ),
        isNull,
      );

      // 异常与未注册回落 null
      throwPlatformError = true;
      expect(
        await HostBridge.instance.exportBinaryFile(
          fileName: 'err.png',
          bytes: bytes,
        ),
        isNull,
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_hostChannel, null);
      expect(
        await HostBridge.instance.exportBinaryFile(
          fileName: 'missing.png',
          bytes: bytes,
        ),
        isNull,
      );
    });

    test('shareBinaryFile 透传参数、空字节拦截、取消与异常回落', () async {
      final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);

      final ok = await HostBridge.instance.shareBinaryFile(
        fileName: 'quote_share.jpg',
        bytes: bytes,
        mimeType: 'image/jpeg',
      );
      expect(ok, isTrue);
      expect(calls.last.method, 'shareBinaryFile');
      final args1 = calls.last.arguments as Map<Object?, Object?>;
      expect(args1['fileName'], 'quote_share.jpg');
      expect(args1['bytes'], bytes);
      expect(args1['mimeType'], 'image/jpeg');

      // 空白名称与 mimeType 使用默认值
      await HostBridge.instance.shareBinaryFile(
        fileName: '  ',
        bytes: bytes,
        mimeType: '  ',
      );
      final args2 = calls.last.arguments as Map<Object?, Object?>;
      expect(args2['fileName'], 'yuewei_share.png');
      expect(args2['mimeType'], 'image/png');

      // 空字节直接拦截返回 false
      final countBeforeEmpty = calls.length;
      expect(
        await HostBridge.instance.shareBinaryFile(
          fileName: 'empty.png',
          bytes: Uint8List(0),
        ),
        isFalse,
      );
      expect(calls.length, countBeforeEmpty);

      // 宿主返回 false 或 null 时回落 false
      mockShareResult = false;
      expect(
        await HostBridge.instance.shareBinaryFile(
          fileName: 'fail.png',
          bytes: bytes,
        ),
        isFalse,
      );
      mockShareResult = null;
      expect(
        await HostBridge.instance.shareBinaryFile(
          fileName: 'null.png',
          bytes: bytes,
        ),
        isFalse,
      );

      // 异常与未注册回落 false
      throwPlatformError = true;
      expect(
        await HostBridge.instance.shareBinaryFile(
          fileName: 'err.png',
          bytes: bytes,
        ),
        isFalse,
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_hostChannel, null);
      expect(
        await HostBridge.instance.shareBinaryFile(
          fileName: 'missing.png',
          bytes: bytes,
        ),
        isFalse,
      );
    });
  });
}
