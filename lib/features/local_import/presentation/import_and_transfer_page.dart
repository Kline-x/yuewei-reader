import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/platform/host_bridge.dart';
import '../../../core/storage/chapter_file_store.dart';
import '../../../design_system/components/ambient_background.dart';
import '../../../design_system/feedback/app_feedback.dart';
import '../../../design_system/tokens/soft_metrics.dart';
import '../../../design_system/tokens/soft_tokens.dart';
import '../data/local_import_service.dart';
import '../engine/charset_and_txt_parser.dart';
import '../engine/txt_split_preview.dart';
import '../wifi/wifi_transfer_server.dart';
import 'import_transfer_cards.dart';
import 'txt_split_rule_sheet.dart';

/// 本机导入与局域网 Wi-Fi 无线传书工作台（离开页面自动关闭局域网服务）
class ImportAndTransferPage extends ConsumerStatefulWidget {
  const ImportAndTransferPage({super.key});

  @override
  ConsumerState<ImportAndTransferPage> createState() =>
      _ImportAndTransferPageState();
}

class _ImportAndTransferPageState extends ConsumerState<ImportAndTransferPage> {
  late final WifiTransferServer _server;
  StreamSubscription<WifiReceivedItem>? _sub;
  final List<WifiReceivedEntry> _received = [];
  Book? _lastImported;
  bool _picking = false;
  bool _importing = false;
  bool _togglingWifi = false;
  bool _previewTxtSplit = false;

  @override
  void initState() {
    super.initState();
    _server = ref.read(wifiTransferServerProvider);
    _sub = _server.receivedStream.listen(_onWifiItem);
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_server.isRunning) {
      unawaited(_server.stop());
    }
    super.dispose();
  }

  Future<void> _onWifiItem(WifiReceivedItem item) async {
    final directId = item.bookId?.trim();
    final bookId = item.kind == 'book'
        ? ((directId != null && directId.isNotEmpty)
            ? directId
            : await _findLocalBookId(item.displayTitle))
        : null;
    if (!mounted) return;
    setState(() => _received.insert(0, (item: item, bookId: bookId)));
    final String toastMsg;
    switch (item.kind) {
      case 'book':
        toastMsg = '收到书籍《${item.displayTitle}》（${item.itemCount} 章）';
      case 'font':
        toastMsg = '已导入字体「${item.displayTitle}」';
      default:
        toastMsg = '已导入 ${item.itemCount} 条书源规则';
    }
    AppFeedback.showToast(context, toastMsg);
  }

  Future<String?> _findLocalBookId(String title) async {
    final books = await ref.read(appDatabaseProvider).getShelfBooks();
    final matches = books
        .where((b) => b.sourceId == kLocalBookSourceId && b.title == title)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return matches.isEmpty ? null : matches.first.id;
  }

  Future<bool> _isLikelyTxtBook(File file, String fileName) async {
    final ext = p.extension(fileName).toLowerCase();
    if (ext == '.txt') return true;
    if (ext == '.epub') return false;
    if (!await file.exists()) return false;
    final raf = await file.open();
    try {
      final header = await raf.read(4);
      final isZip = header.length >= 4 &&
          header[0] == 0x50 &&
          header[1] == 0x4B &&
          header[2] == 0x03 &&
          header[3] == 0x04;
      return !isZip;
    } finally {
      await raf.close();
    }
  }

  Future<List<int>> _readPreviewPrefixBytes(File file) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, TxtSplitPreviewEngine.maxPreviewBytes)) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<void> _cleanupTempPickedBook(File file) async {
    try {
      if (!p.split(file.path).contains('picked_books')) return;
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _pickAndImport() async {
    if (_picking || _importing) return;
    _picking = true;
    File? pendingTempFile;
    try {
      final picked = await HostBridge.instance.pickLocalBookFile();
      if (picked == null) return;
      pendingTempFile = File(picked.path);

      String? customPattern;
      var autoSliceChars = CharsetAndTxtParser.defaultAutoSliceChars;
      var forceAutoSlice = false;

      if (_previewTxtSplit && await _isLikelyTxtBook(pendingTempFile, picked.name)) {
        if (!await pendingTempFile.exists()) {
          throw FileSystemException('本地书籍文件不存在', picked.path);
        }
        if (await pendingTempFile.length() > LocalImportService.maxImportFileBytes) {
          throw const FormatException('所选书籍文件超过 120MB 上限，暂不支持导入');
        }
        final sampleBytes = await _readPreviewPrefixBytes(pendingTempFile);
        if (!mounted) return;
        final rule = await showTxtSplitRuleSheet(
          context,
          title: picked.name,
          sampleBytesOrEmpty: sampleBytes,
          confirmLabel: '确认按此规则导入',
        );
        if (rule == null) return;
        customPattern = rule.customPattern;
        autoSliceChars = rule.autoSliceChars;
        forceAutoSlice = rule.forceAutoSlice;
      }

      if (mounted) setState(() => _importing = true);
      final book = await ref.read(localImportServiceProvider).importFromFile(
            picked.path,
            originalFileName: picked.name,
            customPattern: customPattern,
            autoSliceChars: autoSliceChars,
            forceAutoSlice: forceAutoSlice,
          );
      pendingTempFile = null;
      if (!mounted) return;
      setState(() => _lastImported = book);
      AppFeedback.showToast(context, '已导入《${book.title}》（${book.totalChapters} 章）');
    } catch (e) {
      final msg = e is FormatException
          ? e.message
          : (e is FileSystemException ? e.message : '导入失败，请确认文件为有效 TXT 或 EPUB');
      if (mounted) AppFeedback.showToast(context, msg, isError: true);
    } finally {
      _picking = false;
      if (pendingTempFile != null) {
        await _cleanupTempPickedBook(pendingTempFile);
      }
      if (mounted && _importing) setState(() => _importing = false);
    }
  }

  Future<void> _toggleWifi(bool enable) async {
    if (_togglingWifi) return;
    setState(() => _togglingWifi = true);
    try {
      enable ? await _server.start() : await _server.stop();
      if (mounted) {
        AppFeedback.showToast(
          context,
          enable ? 'Wi-Fi 传书服务已开启' : 'Wi-Fi 传书服务已停止',
        );
      }
    } catch (_) {
      if (mounted) {
        AppFeedback.showToast(context, '启停 Wi-Fi 服务失败，请检查网络权限', isError: true);
      }
    } finally {
      if (mounted) setState(() => _togglingWifi = false);
    }
  }

  Future<void> _copyText(String text, String toast) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) AppFeedback.showToast(context, toast);
  }

  void _goShelf() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go('/shelf');
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _openReceived(WifiReceivedEntry rec) async {
    if (rec.item.kind == 'source') {
      context.push('/sources');
      return;
    }
    if (rec.item.kind == 'font') {
      AppFeedback.showToast(context, '可在阅读器排版设置中选用该字体');
      return;
    }
    final directId = rec.item.bookId?.trim();
    final id = (directId != null && directId.isNotEmpty)
        ? directId
        : (rec.bookId ?? await _findLocalBookId(rec.item.displayTitle));
    if (!mounted) return;
    if (id != null) {
      context.push('/book?id=$id');
    } else {
      AppFeedback.showToast(context, '未在书架找到该书籍，请回到书架查看', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = SoftTokens.of(context);
    final server = ref.watch(wifiTransferServerProvider);
    return Scaffold(
      body: AmbientBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8.0, 8.0, 16.0, 8.0),
                child: Row(children: [
                  IconButton(
                    constraints: const BoxConstraints(minWidth: 44.0, minHeight: 44.0),
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 19.0,
                      color: tokens.textPrimary,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'IMPORT & TRANSFER',
                          style: SoftTypography.eyebrow
                              .copyWith(color: tokens.accent),
                        ),
                        Text(
                          '导入与传书',
                          style: SoftTypography.sectionTitle.copyWith(
                            color: tokens.textPrimary,
                            fontSize: 18.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    SoftSpacing.xl,
                    SoftSpacing.sm,
                    SoftSpacing.xl,
                    SoftSpacing.xxl,
                  ),
                  children: [
                    LocalImportCard(
                      importing: _importing,
                      lastImported: _lastImported,
                      previewTxtSplit: _previewTxtSplit,
                      onTogglePreviewTxtSplit: (v) =>
                          setState(() => _previewTxtSplit = v),
                      onPickAndImport: _pickAndImport,
                      onOpenBook: (id) => context.push('/reader/$id'),
                      onGoShelf: _goShelf,
                    ),
                    const SizedBox(height: SoftSpacing.lg),
                    WifiTransferCard(
                      server: server,
                      togglingWifi: _togglingWifi,
                      received: _received,
                      onToggleWifi: _toggleWifi,
                      onCopyText: _copyText,
                      onOpenReceived: _openReceived,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
