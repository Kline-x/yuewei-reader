package com.kline.yuewei_reader

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.ExecutorService

/**
 * Android 原生图片选择、二进制导出与系统分享辅助器
 * 负责 SAF 选图（<= 25MB 限流拷贝至 cacheDir/picked_images/）、二进制导出与 FileProvider 分享。
 */
class NativeMediaHelper(
    private val activity: Activity,
    private val ioExecutor: ExecutorService
) {
    companion object {
        const val PICK_IMAGE_REQUEST_CODE = 9505
        const val EXPORT_BINARY_REQUEST_CODE = 9506
        private const val MAX_IMAGE_FILE_BYTES = 25L * 1024L * 1024L
        private const val PICKED_IMAGES_SUBDIR = "picked_images"
        private const val SHARES_SUBDIR = "yuewei_shares"
    }

    @Volatile
    private var isShutdown: Boolean = false

    private var pendingPickImageResult: MethodChannel.Result? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportBytes: ByteArray? = null
    private var pendingExportFallbackName: String = "yuewei_export.png"

    val isBusy: Boolean
        get() = pendingPickImageResult != null || pendingExportResult != null

    /**
     * 调起 SAF 图片选择器（仅限常用位图格式，无需申请 READ_MEDIA_IMAGES 权限）
     */
    fun pickImageFile(isHostBusy: Boolean, result: MethodChannel.Result) {
        if (isShutdown) {
            result.success(null)
            return
        }
        if (isHostBusy || isBusy) {
            result.error("PICKER_BUSY", "已有文件选择请求正在进行", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("image/png", "image/jpeg", "image/webp", "image/gif")
            )
        }
        pendingPickImageResult = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, PICK_IMAGE_REQUEST_CODE)
        } catch (e: Exception) {
            pendingPickImageResult = null
            result.error("PICKER_UNAVAILABLE", e.message ?: "无法打开图片选择器", null)
        }
    }

    /**
     * 调起 SAF 文件保存器导出二进制字节流（如书摘分享图）
     */
    fun exportBinaryFile(
        fileName: String,
        bytes: ByteArray?,
        mimeType: String?,
        isHostBusy: Boolean,
        result: MethodChannel.Result
    ) {
        if (isShutdown) {
            result.success(null)
            return
        }
        if (isHostBusy || isBusy) {
            result.error("PICKER_BUSY", "已有文件选择请求正在进行", null)
            return
        }
        if (bytes == null || bytes.isEmpty()) {
            result.success(null)
            return
        }

        val safeTitle = sanitizeRawTitle(fileName, "yuewei_export.png")
        val resolvedMime = resolveMimeType(safeTitle, mimeType, "image/png")
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = resolvedMime
            putExtra(Intent.EXTRA_TITLE, safeTitle)
        }
        pendingExportResult = result
        pendingExportBytes = bytes
        pendingExportFallbackName = safeTitle
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, EXPORT_BINARY_REQUEST_CODE)
        } catch (e: Exception) {
            pendingExportResult = null
            pendingExportBytes = null
            result.error("PICKER_UNAVAILABLE", e.message ?: "无法打开文件保存器", null)
        }
    }

    /**
     * 写入安全临时分享目录 yuewei_shares/ 并通过 FileProvider 调起系统分享面板
     */
    fun shareBinaryFile(
        fileName: String,
        bytes: ByteArray?,
        mimeType: String?,
        result: MethodChannel.Result
    ) {
        if (isShutdown || bytes == null || bytes.isEmpty()) {
            result.success(false)
            return
        }
        val safeName = sanitizeSafeFileName(
            rawName = fileName,
            mimeType = mimeType,
            fallbackBase = "yuewei_share",
            defaultExt = ".png"
        )
        val resolvedMime = resolveMimeType(safeName, mimeType, "image/png")

        try {
            ioExecutor.execute {
                try {
                    val shareDir = File(activity.cacheDir, SHARES_SUBDIR)
                    if (shareDir.exists()) {
                        shareDir.listFiles()?.forEach { child ->
                            runCatching { child.deleteRecursively() }
                        }
                    }
                    shareDir.mkdirs()

                    val targetFile = File(shareDir, safeName)
                    val allowedPrefix =
                        shareDir.canonicalPath.trimEnd(File.separatorChar) + File.separator
                    if (!targetFile.canonicalPath.startsWith(allowedPrefix)) {
                        throw SecurityException("非法分享文件路径")
                    }
                    FileOutputStream(targetFile).use { out ->
                        out.write(bytes)
                        out.flush()
                    }

                    activity.runOnUiThread {
                        if (isShutdown || activity.isFinishing || activity.isDestroyed) {
                            return@runOnUiThread
                        }
                        launchShareChooser(targetFile, safeName, resolvedMime, result)
                    }
                } catch (_: Exception) {
                    deliverBoolOnUiThread(result, false)
                }
            }
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun launchShareChooser(
        targetFile: File,
        safeName: String,
        mimeType: String,
        result: MethodChannel.Result
    ) {
        try {
            val authority = "${activity.packageName}.fileprovider"
            val contentUri = FileProvider.getUriForFile(activity, authority, targetFile)
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = mimeType
                putExtra(Intent.EXTRA_STREAM, contentUri)
                clipData = ClipData.newUri(activity.contentResolver, safeName, contentUri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(sendIntent, "分享图片").apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (chooser.resolveActivity(activity.packageManager) == null) {
                result.success(false)
                return
            }
            activity.startActivity(chooser)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        return when (requestCode) {
            PICK_IMAGE_REQUEST_CODE -> {
                handlePickImageResult(resultCode, data)
                true
            }
            EXPORT_BINARY_REQUEST_CODE -> {
                handleExportBinaryResult(resultCode, data)
                true
            }
            else -> false
        }
    }

    private fun handlePickImageResult(resultCode: Int, data: Intent?) {
        val pending = pendingPickImageResult
        pendingPickImageResult = null
        if (pending == null) return

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
            return
        }

        try {
            ioExecutor.execute {
                var destFile: File? = null
                try {
                    val knownSize = resolveFileSize(uri)
                    if (knownSize > MAX_IMAGE_FILE_BYTES) {
                        throw IllegalArgumentException("图片文件体积超过 25MB 安全上限")
                    }
                    val mime = activity.contentResolver.getType(uri)
                    val displayName = resolveDisplayName(uri, "image_${System.currentTimeMillis()}.png")
                    val targetDir = File(activity.cacheDir, PICKED_IMAGES_SUBDIR).apply { mkdirs() }
                    val safeName = sanitizeSafeFileName(
                        rawName = displayName,
                        mimeType = mime,
                        fallbackBase = "image",
                        defaultExt = ".png"
                    )
                    val candidate = File(targetDir, "${System.currentTimeMillis()}_$safeName")
                    val allowedPrefix =
                        targetDir.canonicalPath.trimEnd(File.separatorChar) + File.separator
                    if (!candidate.canonicalPath.startsWith(allowedPrefix)) {
                        throw SecurityException("非法目标文件路径")
                    }
                    destFile = candidate

                    activity.contentResolver.openInputStream(uri)?.use { input ->
                        FileOutputStream(candidate).use { output ->
                            val buffer = ByteArray(16 * 1024)
                            var total = 0L
                            while (true) {
                                val count = input.read(buffer)
                                if (count <= 0) break
                                total += count
                                if (total > MAX_IMAGE_FILE_BYTES) {
                                    throw IllegalArgumentException("图片文件体积超过 25MB 安全上限")
                                }
                                output.write(buffer, 0, count)
                            }
                            output.flush()
                            if (total <= 0L) {
                                throw IllegalArgumentException("选中图片内容为空")
                            }
                        }
                    } ?: throw IllegalStateException("无法打开选中图片输入流")

                    val payload = mapOf(
                        "path" to candidate.absolutePath,
                        "name" to displayName,
                        "size" to candidate.length()
                    )
                    activity.runOnUiThread {
                        if (!isShutdown && !activity.isFinishing && !activity.isDestroyed) {
                            pending.success(payload)
                        }
                    }
                } catch (e: Exception) {
                    runCatching {
                        if (destFile?.exists() == true) destFile?.delete()
                    }
                    activity.runOnUiThread {
                        if (!isShutdown && !activity.isFinishing && !activity.isDestroyed) {
                            pending.error("COPY_FAILED", e.message ?: "读取选中图片失败", null)
                        }
                    }
                }
            }
        } catch (e: Exception) {
            pending.error("COPY_FAILED", e.message ?: "读取选中图片失败", null)
        }
    }

    private fun handleExportBinaryResult(resultCode: Int, data: Intent?) {
        val pending = pendingExportResult
        val bytes = pendingExportBytes
        val fallbackName = pendingExportFallbackName
        pendingExportResult = null
        pendingExportBytes = null
        if (pending == null) return

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || bytes == null) {
            pending.success(null)
            return
        }

        try {
            ioExecutor.execute {
                try {
                    val outStream = try {
                        activity.contentResolver.openOutputStream(uri, "wt")
                    } catch (_: Exception) {
                        activity.contentResolver.openOutputStream(uri)
                    } ?: throw IllegalStateException("无法打开目标文件输出流")

                    outStream.use { out ->
                        out.write(bytes)
                        out.flush()
                    }
                    val displayName = resolveDisplayName(uri, fallbackName)
                    activity.runOnUiThread {
                        if (!isShutdown && !activity.isFinishing && !activity.isDestroyed) {
                            pending.success(displayName)
                        }
                    }
                } catch (e: Exception) {
                    activity.runOnUiThread {
                        if (!isShutdown && !activity.isFinishing && !activity.isDestroyed) {
                            pending.error("EXPORT_FAILED", e.message ?: "写入导出文件失败", null)
                        }
                    }
                }
            }
        } catch (e: Exception) {
            pending.error("EXPORT_FAILED", e.message ?: "写入导出文件失败", null)
        }
    }

    fun shutdown() {
        isShutdown = true
        pendingPickImageResult?.success(null)
        pendingPickImageResult = null
        pendingExportResult?.success(null)
        pendingExportResult = null
        pendingExportBytes = null
    }

    private fun deliverBoolOnUiThread(result: MethodChannel.Result, value: Boolean) {
        activity.runOnUiThread {
            if (!isShutdown && !activity.isFinishing && !activity.isDestroyed) {
                result.success(value)
            }
        }
    }

    private fun sanitizeRawTitle(rawName: String, fallback: String): String {
        val base = rawName.trim()
            .substringAfterLast('/')
            .substringAfterLast('\\')
            .replace(Regex("[\\r\\n\\u0000]"), "")
            .trim()
            .replace(Regex("^\\.+"), "")
        return base.ifEmpty { fallback }
    }

    private fun sanitizeSafeFileName(
        rawName: String,
        mimeType: String?,
        fallbackBase: String,
        defaultExt: String
    ): String {
        val base = rawName.substringAfterLast('/').substringAfterLast('\\').trim()
        var safe = base.replace(Regex("[^a-zA-Z0-9._\\-\\u4E00-\\u9FFF]"), "_")
            .replace(Regex("^\\.+"), "")
        if (safe.isEmpty()) {
            safe = fallbackBase
        }
        if (!safe.contains('.')) {
            safe += extensionFromMime(mimeType, defaultExt)
        }
        return safe
    }

    private fun resolveMimeType(
        fileName: String,
        rawMimeType: String?,
        fallback: String
    ): String {
        val lowerName = fileName.lowercase(Locale.ROOT)
        val cleanMime = rawMimeType?.trim()?.lowercase(Locale.ROOT).orEmpty()
        return when {
            lowerName.endsWith(".png") -> "image/png"
            lowerName.endsWith(".jpg") || lowerName.endsWith(".jpeg") -> "image/jpeg"
            lowerName.endsWith(".webp") -> "image/webp"
            lowerName.endsWith(".gif") -> "image/gif"
            cleanMime.isNotEmpty() -> cleanMime
            else -> fallback
        }
    }

    private fun extensionFromMime(mimeType: String?, defaultExt: String): String {
        val lower = mimeType?.lowercase(Locale.ROOT).orEmpty()
        return when {
            lower.contains("png") -> ".png"
            lower.contains("jpeg") || lower.contains("jpg") -> ".jpg"
            lower.contains("webp") -> ".webp"
            lower.contains("gif") -> ".gif"
            else -> defaultExt
        }
    }

    private fun resolveDisplayName(uri: Uri, fallback: String): String {
        activity.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    val name = cursor.getString(idx)?.trim()
                    if (!name.isNullOrEmpty()) return name
                }
            }
        }
        val seg = uri.lastPathSegment?.substringAfterLast('/')?.trim()
        return if (!seg.isNullOrEmpty()) seg else fallback
    }

    private fun resolveFileSize(uri: Uri): Long {
        activity.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.SIZE),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (idx >= 0 && !cursor.isNull(idx)) {
                    return cursor.getLong(idx)
                }
            }
        }
        return -1L
    }
}
