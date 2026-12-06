import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:safetorrent/app_version.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.releaseUrl,
    this.assetName,
    this.assetUrl,
    this.sha256,
    this.sizeBytes = 0,
    this.notes = '',
  });

  final String latestVersion;
  final String releaseUrl;
  final String? assetName;
  final String? assetUrl;

  /// Lower-case hex SHA-256 published by GitHub for the asset (if available).
  final String? sha256;
  final int sizeBytes;
  final String notes;

  /// True when the update can be downloaded, verified and installed silently
  /// by the app itself (installed Windows version).
  bool get canAutoInstall =>
      UpdateService.isWindowsInstalledBuild &&
      assetUrl != null &&
      sha256 != null &&
      (assetName ?? '').toLowerCase().endsWith('.exe');
}

class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Checks GitHub Releases for a newer version and installs it.
///
/// Security:
/// - Only the official repository is queried and only its release asset URLs
///   are accepted.
/// - The downloaded installer is verified against the SHA-256 digest published
///   by GitHub before it is ever executed.
/// - Download size is capped.
class UpdateService {
  UpdateService({http.Client? client}) : _client = client ?? http.Client();

  static const String repo = 'furcy75/Torrent-To-Seedr';
  static const String _assetPrefix = 'https://github.com/$repo/releases/download/';
  static const int _maxDownloadBytes = 300 * 1024 * 1024;
  static const Duration _timeout = Duration(seconds: 15);

  final http.Client _client;

  /// Returns >0 if [a] is newer than [b], 0 if equal, <0 if older.
  static int compareVersions(String a, String b) {
    List<int> parse(String v) {
      final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[+\-]')).first;
      return clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x - y;
    }
    return 0;
  }

  /// Installed (Inno Setup) Windows build: an uninstaller sits next to the exe.
  static bool get isWindowsInstalledBuild {
    if (!Platform.isWindows) return false;
    try {
      final dir = File(Platform.resolvedExecutable).parent.path;
      return File('$dir${Platform.pathSeparator}unins000.exe').existsSync();
    } catch (_) {
      return false;
    }
  }

  static String? preferredAssetName() {
    if (Platform.isAndroid) return 'TorrentToSeedr-Android.apk';
    if (Platform.isWindows) {
      return isWindowsInstalledBuild
          ? 'TorrentToSeedr-Windows-Setup.exe'
          : 'TorrentToSeedr-Windows-Portable.zip';
    }
    if (Platform.isLinux) {
      // .deb installs live under /usr or /opt; otherwise portable tarball.
      final exe = Platform.resolvedExecutable;
      return (exe.startsWith('/usr/') || exe.startsWith('/opt/'))
          ? 'TorrentToSeedr-Linux-amd64.deb'
          : 'TorrentToSeedr-Linux-x64.tar.gz';
    }
    return null;
  }

  /// Returns update info when a newer release exists, `null` when up to date.
  Future<AppUpdateInfo?> checkForUpdate({String currentVersion = kAppVersion}) async {
    final uri = Uri.https('api.github.com', '/repos/$repo/releases/latest');
    final resp = await _client.get(uri, headers: const {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'TorrentToSeedr-Updater',
    }).timeout(_timeout);
    if (resp.statusCode != 200) {
      throw UpdateException('GitHub HTTP ${resp.statusCode}');
    }
    final data = jsonDecode(resp.body);
    if (data is! Map<String, dynamic>) {
      throw UpdateException('Invalid GitHub response');
    }
    if (data['draft'] == true || data['prerelease'] == true) return null;

    final tag = (data['tag_name'] ?? '').toString();
    if (tag.isEmpty || compareVersions(tag, currentVersion) <= 0) return null;

    final releaseUrl = (data['html_url'] ?? 'https://github.com/$repo/releases/latest').toString();
    final wanted = preferredAssetName();
    String? assetUrl;
    String? sha;
    var size = 0;
    if (wanted != null && data['assets'] is List) {
      for (final a in (data['assets'] as List).whereType<Map<String, dynamic>>()) {
        if (a['name'] != wanted) continue;
        final url = (a['browser_download_url'] ?? '').toString();
        if (!url.startsWith(_assetPrefix)) break; // only official assets
        assetUrl = url;
        size = (a['size'] as num?)?.toInt() ?? 0;
        final digest = (a['digest'] ?? '').toString().toLowerCase();
        if (RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest)) {
          sha = digest.substring(7);
        }
        break;
      }
    }

    final notes = (data['body'] ?? '').toString().trim();
    return AppUpdateInfo(
      latestVersion: tag.replaceFirst(RegExp(r'^[vV]'), ''),
      releaseUrl: releaseUrl,
      assetName: assetUrl != null ? wanted : null,
      assetUrl: assetUrl,
      sha256: sha,
      sizeBytes: size,
      notes: notes.length > 1200 ? '${notes.substring(0, 1200)}…' : notes,
    );
  }

  /// Windows installed build: download, verify SHA-256, run silent installer
  /// (which closes this app, upgrades in place and relaunches it).
  /// Other platforms: open the official download in the browser.
  ///
  /// Returns `true` when the silent installer was started (caller should exit).
  Future<bool> applyUpdate(
    AppUpdateInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    if (!info.canAutoInstall) {
      final target = Uri.parse(info.assetUrl ?? info.releaseUrl);
      final ok = await launchUrl(target, mode: LaunchMode.externalApplication);
      if (!ok) throw UpdateException('Unable to open ${target.toString()}');
      return false;
    }

    final file = await _downloadVerified(info, onProgress: onProgress);
    await Process.start(
      file.path,
      const ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS'],
      mode: ProcessStartMode.detached,
      runInShell: false,
    );
    return true;
  }

  Future<File> _downloadVerified(
    AppUpdateInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    final url = info.assetUrl!;
    if (!url.startsWith(_assetPrefix)) {
      throw UpdateException('Untrusted update URL');
    }
    final req = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = 'TorrentToSeedr-Updater';
    final resp = await _client.send(req).timeout(_timeout);
    if (resp.statusCode != 200) {
      throw UpdateException('Download HTTP ${resp.statusCode}');
    }
    final expected = info.sizeBytes > 0 ? info.sizeBytes : (resp.contentLength ?? 0);
    if (expected > _maxDownloadBytes) {
      throw UpdateException('Update file too large');
    }

    final tmpDir = await Directory.systemTemp.createTemp('torrenttoseedr_update_');
    final file = File(
      '${tmpDir.path}${Platform.pathSeparator}TorrentToSeedr-Setup-${info.latestVersion}.exe',
    );
    final sink = file.openWrite();
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    var received = 0;
    try {
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
        received += chunk.length;
        if (received > _maxDownloadBytes) {
          throw UpdateException('Update file too large');
        }
        hasher.add(chunk);
        sink.add(chunk);
        if (expected > 0) onProgress?.call((received / expected).clamp(0.0, 1.0));
      }
    } finally {
      hasher.close();
      await sink.close();
    }

    final actual = digestSink.value?.toString().toLowerCase();
    if (actual == null || actual != info.sha256) {
      try {
        await tmpDir.delete(recursive: true);
      } catch (_) {}
      throw UpdateException('SHA-256 verification failed — update rejected.');
    }
    return file;
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
