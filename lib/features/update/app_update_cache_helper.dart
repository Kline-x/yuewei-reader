import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'app_update_models.dart';

/// 更新包本地缓存校验与残留清理辅助器
abstract final class AppUpdateCacheHelper {
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  /// 构造更新安装包下载专用 Dio 实例
  static Dio buildDownloadDio() => Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(minutes: 3),
          sendTimeout: const Duration(seconds: 12),
          followRedirects: true,
          maxRedirects: 8,
          headers: const {
            'Accept': 'application/octet-stream, */*',
            'User-Agent': 'YueweiReader-Updater/1.1',
          },
        ),
      );

  /// 将日期格式化为 YYYY-MM-DD 节流键
  static String formatDayKey(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  /// 将远端 APK 文件名净化为安全本地文件名
  static String sanitizeApkName(String raw) {
    var safe = p
        .basename(raw.trim())
        .replaceAll(RegExp(r'[^a-zA-Z0-9._\-]'), '_')
        .replaceAll(RegExp(r'^\.+'), '');
    if (safe.isEmpty) safe = 'yuewei_update.apk';
    return safe.toLowerCase().endsWith('.apk') ? safe : '$safe.apk';
  }

  /// 解析目标 Release 对应的安全 APK 文件名
  static String resolveApkFileName(AppReleaseInfo release) =>
      sanitizeApkName(release.apkFileName ?? 'yuewei-${release.version}.apk');

  /// 流式计算本地文件的小写 SHA-256 十六进制摘要
  static Future<String> computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  /// 查找并校验本地已缓存的同版本 APK（不存在或校验失败返回 null）
  static Future<({String filePath, String? expectedSha256})?>
      findCachedVerifiedApk({
    required Directory updatesDir,
    required AppReleaseInfo release,
    String? expectedSha256,
  }) async {
    if (!await updatesDir.exists()) return null;
    final safeName = resolveApkFileName(release);
    final apkFile = File(p.join(updatesDir.path, safeName));
    if (!await apkFile.exists()) return null;

    final stat = await apkFile.stat();
    if (stat.type != FileSystemEntityType.file || stat.size <= 0) return null;

    final rawSha = (expectedSha256 ?? release.inlineSha256)?.trim().toLowerCase();
    final validSha =
        (rawSha != null && _sha256Pattern.hasMatch(rawSha)) ? rawSha : null;
    if (validSha != null) {
      final actualSha = await computeFileSha256(apkFile);
      if (actualSha != validSha) return null;
      return (filePath: apkFile.path, expectedSha256: validSha);
    }

    final expectedSize = release.apkSizeBytes;
    if (expectedSize != null && expectedSize > 0) {
      final diff = (stat.size - expectedSize).abs();
      final maxTolerance = expectedSize >= 1024 * 1024 ? 128 * 1024 : 0;
      if (diff > maxTolerance) return null;
      return (filePath: apkFile.path, expectedSha256: null);
    }

    if (stat.size < 1024 * 1024) return null;
    return (filePath: apkFile.path, expectedSha256: null);
  }

  /// 清理旧版本安装文件及残留分片目录，但可指定保留当前目标已完成 APK
  static Future<void> cleanupStaleUpdates(
    Directory dir, {
    String? preserveFileName,
  }) async {
    final preserve = preserveFileName?.trim();
    try {
      await for (final entity in dir.list()) {
        final name = p.basename(entity.path);
        if (entity is File) {
          if (preserve != null && preserve.isNotEmpty && name == preserve) {
            continue;
          }
          await entity.delete();
        } else if (entity is Directory) {
          await entity.delete(recursive: true);
        }
      }
    } catch (_) {}
  }

  /// 校验刚落盘的 APK 文件 SHA-256，不匹配时清理文件并返回 true 表示发生损坏
  static Future<bool> isSha256Mismatch({
    required File apkFile,
    required String expectedSha256,
  }) async {
    final actual = await computeFileSha256(apkFile);
    if (actual == expectedSha256.trim().toLowerCase()) return false;
    await safeDelete(apkFile);
    return true;
  }

  /// 构建安装包后台/缓存就绪结果
  static ApkInstallOutcome buildReadyOutcome({
    required String statusCode,
    required String filePath,
    String? expectedSha256,
  }) {
    return ApkInstallOutcome(
      status: ApkInstallStatus.started,
      statusCode: statusCode,
      message: '新版本安装包已准备就绪，点击立即安装',
      apkFilePath: filePath,
      expectedSha256: expectedSha256,
    );
  }

  /// 构建取消下载结果
  static const ApkInstallOutcome cancelledOutcome = ApkInstallOutcome(
    status: ApkInstallStatus.cancelled,
    statusCode: 'CANCELLED',
    message: '已取消下载',
  );

  /// 安全删除指定文件并吞掉 I/O 清理异常
  static Future<void> safeDelete(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
