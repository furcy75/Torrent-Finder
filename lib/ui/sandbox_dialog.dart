import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:safetorrent/l10n/app_l10n.dart';
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/models/safety_report.dart';
import 'package:safetorrent/models/torrent_result.dart';
import 'package:safetorrent/sandbox/bencode.dart';
import 'package:safetorrent/sandbox/sandbox_worker.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/services/release_parser.dart';
import 'package:safetorrent/services/seedr_service.dart';
import 'package:safetorrent/ui/seedr_picker_dialog.dart';
import 'package:share_plus/share_plus.dart';

class SandboxDialog extends StatefulWidget {
  const SandboxDialog({
    super.key,
    required this.torrent,
    required this.settings,
    this.localTorrentBytes,
    this.storage,
    this.onSentToSeedr,
    this.onSeedrTransferStarted,
  });

  final TorrentResult torrent;
  final AppSettings settings;
  final Uint8List? localTorrentBytes;
  final LocalStorageService? storage;
  final VoidCallback? onSentToSeedr;
  final ValueChanged<String>? onSeedrTransferStarted;

  /// Opens the native OS file picker (Windows / Linux / Android) to select a
  /// local `.torrent` file, scans it in the Sandbox, and lets the user send it
  /// to Seedr or export a sanitized copy.
  /// Picks a local `.torrent` file and sends it straight to the currently active
  /// Seedr account without an intermediate dialog (falling back to SandboxDialog
  /// only if no Seedr account is connected or if a threat is detected).
  static Future<void> pickAndInspectLocalTorrent(
    BuildContext context, {
    required LocalStorageService storage,
    VoidCallback? onSentToSeedr,
    ValueChanged<String>? onSeedrTransferStarted,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    try {
      const typeGroup = XTypeGroup(
        label: 'BitTorrent (.torrent)',
        extensions: <String>['torrent'],
      );
      final file = await openFile(acceptedTypeGroups: const <XTypeGroup>[typeGroup]);
      if (file == null || !context.mounted) return;

      final length = await file.length();
      if (length > Bencode.maxPayloadBytes) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(l10n.t('local_torrent_too_large')),
            ),
          );
        return;
      }

      final bytes = await file.readAsBytes();
      if (!context.mounted) return;
      await _sendDirectlyOrOpenDialog(
        context,
        fileName: file.name,
        bytes: bytes,
        storage: storage,
        onSentToSeedr: onSentToSeedr,
        onSeedrTransferStarted: onSeedrTransferStarted,
      );
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(l10n.t('local_torrent_read_error', {'err': '$e'})),
          ),
        );
    }
  }

  /// Sends a local `.torrent` file path directly to the active Seedr account
  /// (e.g. passed via Windows/Linux "Open with Torrent To Seedr").
  static Future<void> inspectLocalFilePath(
    BuildContext context, {
    required String filePath,
    required LocalStorageService storage,
    VoidCallback? onSentToSeedr,
    ValueChanged<String>? onSeedrTransferStarted,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    try {
      final f = File(filePath);
      if (!f.existsSync()) return;
      final length = await f.length();
      if (length > Bencode.maxPayloadBytes) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(l10n.t('local_torrent_too_large')),
            ),
          );
        return;
      }
      final bytes = await f.readAsBytes();
      if (!context.mounted) return;
      final fileName = filePath.split(RegExp(r'[/\\]')).last;
      await _sendDirectlyOrOpenDialog(
        context,
        fileName: fileName,
        bytes: bytes,
        storage: storage,
        onSentToSeedr: onSentToSeedr,
        onSeedrTransferStarted: onSeedrTransferStarted,
      );
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(l10n.t('local_torrent_read_error', {'err': '$e'})),
          ),
        );
    }
  }

  static Future<void> _sendDirectlyOrOpenDialog(
    BuildContext context, {
    required String fileName,
    required Uint8List bytes,
    required LocalStorageService storage,
    VoidCallback? onSentToSeedr,
    ValueChanged<String>? onSeedrTransferStarted,
  }) async {
    final active = storage.activeSeedrAccount;
    if (active == null) {
      await _openLocalBytesDialog(
        context,
        fileName: fileName,
        bytes: bytes,
        storage: storage,
        onSentToSeedr: onSentToSeedr,
        onSeedrTransferStarted: onSeedrTransferStarted,
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(l10n.t('sending_to_seedr', {'account': active.displayName})),
        ),
      );

    try {
      final res = await SandboxWorker.inspectLocalBytes(
        bytes,
        strictVideoOnly: false,
        blockArchives: false,
      );
      if (!res.report.safeToDownload || res.sanitizedBytes == null) {
        if (!context.mounted) return;
        await _openLocalBytesDialog(
          context,
          fileName: fileName,
          bytes: bytes,
          storage: storage,
          onSentToSeedr: onSentToSeedr,
          onSeedrTransferStarted: onSeedrTransferStarted,
        );
        return;
      }
      final seedr = SeedrService(storage: storage);
      final msg = await seedr.addTorrentBytes(
        res.sanitizedBytes!,
        fileName,
        account: active,
      );
      onSeedrTransferStarted?.call(active.id);
      onSentToSeedr?.call();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 3),
            content: Text(
              msg == SeedrService.queuedSentinel
                  ? l10n.t('seedr_queued_snack', {'account': active.displayName})
                  : l10n.t('sent_to_seedr', {
                      'account': active.displayName,
                      'msg': msg,
                    }),
            ),
          ),
        );
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text('$e'),
          ),
        );
    }
  }

  static Future<void> _openLocalBytesDialog(
    BuildContext context, {
    required String fileName,
    required Uint8List bytes,
    required LocalStorageService storage,
    VoidCallback? onSentToSeedr,
    ValueChanged<String>? onSeedrTransferStarted,
  }) async {
    final l10n = AppL10n.of(context);
    final cleanTitle = fileName.replaceFirst(RegExp(r'\.torrent$', caseSensitive: false), '');
    final (quality, tags) = ReleaseParser.parseQuality(cleanTitle);
    final synthetic = TorrentResult(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      title: cleanTitle.isNotEmpty ? cleanTitle : fileName,
      quality: quality,
      qualityTags: tags,
      sizeBytes: 0,
      sizeHuman: '—',
      seeders: 0,
      leechers: 0,
      detectedLanguages: ReleaseParser.detectLanguages(cleanTitle),
      languageMatch: true,
      indexer: l10n.t('local_torrent_source'),
    );
    await showDialog<void>(
      context: context,
      builder: (_) => SandboxDialog(
        torrent: synthetic,
        settings: storage.settings,
        localTorrentBytes: bytes,
        storage: storage,
        onSentToSeedr: onSentToSeedr,
        onSeedrTransferStarted: onSeedrTransferStarted,
      ),
    );
  }

  @override
  State<SandboxDialog> createState() => _SandboxDialogState();
}

class _SandboxDialogState extends State<SandboxDialog> {
  SandboxExecutionResult? _result;
  bool _saving = false;
  bool _sendingSeedr = false;
  String? _savedMessage;

  @override
  void initState() {
    super.initState();
    _runSandbox();
  }

  Future<void> _runSandbox() async {
    SandboxExecutionResult res;
    try {
      if (widget.localTorrentBytes != null) {
        res = await SandboxWorker.inspectLocalBytes(
          widget.localTorrentBytes!,
          strictVideoOnly: false,
          blockArchives: false,
        );
      } else {
        res = await SandboxWorker.fetchAndSanitize(
          torrentUrl: widget.torrent.torrentUrl,
          infoHash: widget.torrent.infoHash,
          strictVideoOnly: false,
          blockArchives: false,
        );
      }
    } catch (e) {
      res = SandboxExecutionResult(
        report: SafetyReport(
          status: SafetyStatus.blocked,
          safeToDownload: false,
          blockedReasons: ['Erreur du bac à sable : $e'],
          sandboxMode: 'Isolate mémoire isolé',
        ),
      );
    }
    if (mounted) {
      setState(() => _result = res);
    }
  }

  static const Set<String> _winReserved = {
    'CON', 'PRN', 'AUX', 'NUL',
    'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
    'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
  };

  String _safeFileName(String raw) {
    var clean = raw.replaceAll(RegExp(r'[^A-Za-z0-9._ -]+'), '_').trim();
    // Strip leading/trailing dots & spaces (Win32 normalises them away)
    clean = clean.replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
    if (clean.toLowerCase().endsWith('.torrent')) {
      clean = clean.substring(0, clean.length - '.torrent'.length);
    }
    if (clean.isEmpty || RegExp(r'^[_.\s-]*$').hasMatch(clean)) {
      clean = 'verified_video';
    }
    if (_winReserved.contains(clean.split('.').first.toUpperCase())) {
      clean = '_$clean';
    }
    if (clean.length > 92) clean = clean.substring(0, 92);
    return '$clean.torrent';
  }

  /// Returns a path that does not overwrite an existing file.
  Future<File> _uniqueFile(String dirPath, String fileName) async {
    var file = File('$dirPath${Platform.pathSeparator}$fileName');
    if (!await file.exists()) return file;
    final base = fileName.substring(0, fileName.length - '.torrent'.length);
    for (var i = 1; i < 1000; i++) {
      file = File('$dirPath${Platform.pathSeparator}$base ($i).torrent');
      if (!await file.exists()) return file;
    }
    return File('$dirPath${Platform.pathSeparator}$base-${DateTime.now().millisecondsSinceEpoch}.torrent');
  }

  Future<void> _exportSanitizedTorrent(Uint8List bytes, String rawName) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    setState(() => _saving = true);
    try {
      final fileName = _safeFileName(rawName);
      String doneMsg;
      if (Platform.isAndroid || Platform.isIOS) {
        final tmpDir = await getTemporaryDirectory();
        final file = File('${tmpDir.path}${Platform.pathSeparator}$fileName');
        await file.writeAsBytes(bytes, flush: true);
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/x-bittorrent', name: fileName)],
          subject: fileName,
        );
        doneMsg = l10n.t('sandbox_ready_mobile', {'name': fileName});
      } else {
        final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
        final file = await _uniqueFile(dir.path, fileName);
        await file.writeAsBytes(bytes, flush: true);
        doneMsg = l10n.t('sandbox_saved_desktop', {'path': file.path});
      }
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(doneMsg),
          ),
        );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _savedMessage = l10n.t('sandbox_save_error', {'err': '$e'});
        });
      }
    }
  }

  Future<void> _sendSanitizedToSeedr(
    Uint8List bytes,
    String rawName,
    int totalSizeBytes,
  ) async {
    final storage = widget.storage;
    if (storage == null || storage.seedrAccounts.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);

    final effectiveSize = totalSizeBytes > 0 ? totalSizeBytes : widget.torrent.sizeBytes;
    final chosen = await SeedrPickerDialog.show(
      context,
      storage: storage,
      torrentTitle: rawName,
      torrentSizeBytes: effectiveSize,
    );
    if (chosen == null || !mounted) return;

    setState(() => _sendingSeedr = true);
    try {
      final seedr = SeedrService(storage: storage);
      final msg = await seedr.addTorrentBytes(
        bytes,
        _safeFileName(rawName),
        account: chosen,
      );
      await storage.setActiveSeedrAccount(chosen.id);
      widget.onSeedrTransferStarted?.call(chosen.id);
      widget.onSentToSeedr?.call();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 3),
            content: Text(
              msg == SeedrService.queuedSentinel
                  ? l10n.t('seedr_queued_snack', {'account': chosen.displayName})
                  : l10n.t('sent_to_seedr', {
                      'account': chosen.displayName,
                      'msg': msg,
                    }),
            ),
          ),
        );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sendingSeedr = false;
        _savedMessage = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final res = _result;
    final report = res?.report;
    final seedrReady = (widget.storage?.seedrAccounts.isNotEmpty ?? false);

    void confirmPrimary() {
      if (_saving || _sendingSeedr) return;
      if (report != null && report.safeToDownload && res?.sanitizedBytes != null) {
        if (seedrReady) {
          _sendSanitizedToSeedr(res!.sanitizedBytes!, widget.torrent.title, report.totalSizeBytes);
        } else {
          _exportSanitizedTorrent(res!.sanitizedBytes!, widget.torrent.title);
        }
      }
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.enter): confirmPrimary,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): confirmPrimary,
        const SingleActivator(LogicalKeyboardKey.space): confirmPrimary,
        const SingleActivator(LogicalKeyboardKey.select): confirmPrimary,
        const SingleActivator(LogicalKeyboardKey.gameButtonA): confirmPrimary,
      },
      child: Focus(
        autofocus: true,
        child: AlertDialog(
      backgroundColor: const Color(0xFF111C33),
      title: Row(
        children: [
          const Icon(Icons.shield_outlined, color: Color(0xFF22C55E)),
          const SizedBox(width: 8),
          Expanded(child: Text(l10n.t('sandbox_title'))),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: res == null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 12),
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(l10n.t('sandbox_loading'), textAlign: TextAlign.center),
                ],
              )
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _statusBanner(l10n, report!),
                    const SizedBox(height: 8),
                    Text(
                      l10n.t('sandbox_isolation', {'mode': report.sandboxMode}),
                      style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                    ),
                    if (report.infoHash != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'SHA-1 : ${report.infoHash} • ${report.fileCount} (${report.videoFileCount} video) • ${ReleaseParser.formatSize(report.totalSizeBytes)}',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                      ),
                    ],
                    if (report.blockedReasons.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF450A0A),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          report.blockedReasons.join('\n'),
                          style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13),
                        ),
                      ),
                    ],
                    if (report.warnings.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF451A03),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          report.warnings.join('\n'),
                          style: const TextStyle(color: Color(0xFFFCD34D), fontSize: 13),
                        ),
                      ),
                    ],
                    if (report.sanitizedFieldsRemoved.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        l10n.t('sandbox_removed_meta', {
                          'fields': report.sanitizedFieldsRemoved.join(', '),
                        }),
                        style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                      ),
                    ],
                    if (report.files.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        l10n.t('sandbox_files_header'),
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                      const SizedBox(height: 6),
                      ...report.files.map(
                        (f) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Text(_categoryIcon(f.category)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: SelectableText(
                                  f.flaggedReason != null
                                      ? '${f.path} (${f.flaggedReason})'
                                      : f.path,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: f.category == FileCategory.blocked
                                        ? const Color(0xFFFCA5A5)
                                        : null,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                ReleaseParser.formatSize(f.sizeBytes),
                                style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (_savedMessage != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF052E16),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _savedMessage!,
                          style: const TextStyle(color: Color(0xFF86EFAC), fontSize: 12.5),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.t('close')),
        ),
        if (report != null && report.safeToDownload && res?.sanitizedBytes != null) ...[
          if (seedrReady)
            OutlinedButton.icon(
              onPressed: _sendingSeedr
                  ? null
                  : () => _sendSanitizedToSeedr(
                        res!.sanitizedBytes!,
                        widget.torrent.title,
                        report.totalSizeBytes,
                      ),
              icon: _sendingSeedr
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_upload_outlined, size: 17),
              label: Text(l10n.t('send_to_seedr')),
            ),
          FilledButton.icon(
            onPressed: _saving
                ? null
                : () => _exportSanitizedTorrent(res!.sanitizedBytes!, widget.torrent.title),
            icon: const Icon(Icons.download_done),
            label: Text(
              Platform.isAndroid || Platform.isIOS
                  ? l10n.t('sandbox_save_mobile')
                  : l10n.t('sandbox_save_desktop'),
            ),
          ),
        ],
      ],
        ),
      ),
    );
  }

  Widget _statusBanner(AppL10n l10n, SafetyReport report) {
    final (label, bg, fg) = switch (report.status) {
      SafetyStatus.safe => (
          l10n.t('sandbox_safe'),
          const Color(0xFF14532D),
          const Color(0xFF86EFAC),
        ),
      SafetyStatus.warning => (
          l10n.t('sandbox_warning'),
          const Color(0xFF78350F),
          const Color(0xFFFCD34D),
        ),
      SafetyStatus.blocked => (
          l10n.t('sandbox_blocked'),
          const Color(0xFF7F1D1D),
          const Color(0xFFFCA5A5),
        ),
      SafetyStatus.unverified => (
          l10n.t('sandbox_unverified'),
          const Color(0xFF1E293B),
          const Color(0xFFCBD5E1),
        ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13)),
    );
  }

  String _categoryIcon(FileCategory c) {
    return switch (c) {
      FileCategory.video => '🎬',
      FileCategory.subtitle => '💬',
      FileCategory.metadata => '📄',
      FileCategory.blocked => '⛔',
      FileCategory.unknown => '⚠️',
    };
  }
}
