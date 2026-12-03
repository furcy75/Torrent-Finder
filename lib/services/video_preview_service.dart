import 'dart:io';

import 'package:safetorrent/models/seedr_models.dart';
import 'package:url_launcher/url_launcher.dart';

class VideoPreviewResult {
  const VideoPreviewResult({
    required this.launched,
    this.playerName,
    this.error,
  });

  final bool launched;
  final String? playerName;
  final String? error;
}

typedef FileExistsChecker = bool Function(String path);
typedef ExecutableResolver = Future<String?> Function(String binaryName);
typedef DetachedProcessLauncher = Future<void> Function(String executable, List<String> args);
typedef ExternalUriLauncher = Future<bool> Function(Uri uri);

/// Lightweight external video preview launcher (0 MB bundled native libs).
///
/// Opens Seedr direct HTTPS video stream URLs directly in the user's installed
/// video player (VLC, mpv, MPC-HC, PotPlayer, Celluloid, etc.) on Windows,
/// Linux, and Android, with clean fallback to the system handler.
class VideoPreviewService {
  VideoPreviewService({
    FileExistsChecker? fileExists,
    ExecutableResolver? findInPath,
    DetachedProcessLauncher? launchProcess,
    ExternalUriLauncher? launchUri,
    String? platformOverride,
  })  : _fileExists = fileExists ?? _defaultFileExists,
        _findInPath = findInPath ?? _defaultFindInPath,
        _launchProcess = launchProcess ?? _defaultLaunchProcess,
        _launchUri = launchUri ?? _defaultLaunchUri,
        _platformOverride = platformOverride;

  final FileExistsChecker _fileExists;
  final ExecutableResolver _findInPath;
  final DetachedProcessLauncher _launchProcess;
  final ExternalUriLauncher _launchUri;
  final String? _platformOverride;

  static const Set<String> _videoExtensions = {
    '.mkv',
    '.mp4',
    '.m4v',
    '.avi',
    '.mov',
    '.webm',
    '.ts',
    '.m2ts',
    '.wmv',
    '.flv',
    '.mpg',
    '.mpeg',
  };

  /// Returns true if [fileName] is a video file (by Seedr flag or extension).
  static bool isVideoFile(String fileName, {bool playVideoFlag = false}) {
    if (playVideoFlag) return true;
    final low = fileName.trim().toLowerCase();
    for (final ext in _videoExtensions) {
      if (low.endsWith(ext)) return true;
    }
    return false;
  }

  /// Picks the main video file inside a folder (ignoring tiny `sample` clips
  /// when a full movie/episode is present, preferring the largest video file).
  static SeedrFileEntry? pickMainVideoFile(List<SeedrFileEntry> files) {
    final videos = files
        .where((f) => isVideoFile(f.name, playVideoFlag: f.playVideo))
        .toList();
    if (videos.isEmpty) return null;

    final nonSamples = videos
        .where((f) => !RegExp(r'\bsample\b', caseSensitive: false).hasMatch(f.name))
        .toList();
    final pool = nonSamples.isNotEmpty ? nonSamples : videos;
    pool.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    return pool.first;
  }

  String get _platform => _platformOverride ?? Platform.operatingSystem;

  /// Launches [streamUrl] in an external video player for instant streaming preview.
  Future<VideoPreviewResult> openVideoStream(String streamUrl) async {
    final cleanUrl = streamUrl.trim();
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return const VideoPreviewResult(
        launched: false,
        error: 'Invalid video stream URL.',
      );
    }

    if (_platform == 'windows') {
      return _openOnWindows(cleanUrl, uri);
    }
    if (_platform == 'linux') {
      return _openOnLinux(cleanUrl, uri);
    }
    if (_platform == 'android') {
      return _openOnAndroid(cleanUrl, uri);
    }

    final ok = await _launchUri(uri);
    return VideoPreviewResult(launched: ok, playerName: ok ? 'System' : null);
  }

  Future<VideoPreviewResult> _openOnWindows(String streamUrl, Uri uri) async {
    final candidates = <({String name, List<String> paths, String? bin})>[
      (
        name: 'VLC',
        paths: const [
          r'C:\Program Files\VideoLAN\VLC\vlc.exe',
          r'C:\Program Files (x86)\VideoLAN\VLC\vlc.exe',
        ],
        bin: 'vlc.exe',
      ),
      (name: 'mpv', paths: const [], bin: 'mpv.exe'),
      (
        name: 'MPC-HC',
        paths: const [
          r'C:\Program Files\MPC-HC\mpc-hc64.exe',
          r'C:\Program Files (x86)\MPC-HC\mpc-hc.exe',
        ],
        bin: 'mpc-hc64.exe',
      ),
      (
        name: 'PotPlayer',
        paths: const [
          r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe',
          r'C:\Program Files (x86)\DAUM\PotPlayer\PotPlayerMini.exe',
        ],
        bin: null,
      ),
    ];

    for (final cand in candidates) {
      final exe = await _resolveDesktopExecutable(cand.paths, cand.bin);
      if (exe != null) {
        try {
          await _launchProcess(exe, [streamUrl]);
          return VideoPreviewResult(launched: true, playerName: cand.name);
        } catch (_) {
          // Try next candidate
        }
      }
    }

    final ok = await _launchUri(uri);
    return VideoPreviewResult(launched: ok, playerName: ok ? 'System' : null);
  }

  Future<VideoPreviewResult> _openOnLinux(String streamUrl, Uri uri) async {
    const candidates = <({String name, List<String> paths, String bin})>[
      (name: 'VLC', paths: ['/usr/bin/vlc', '/snap/bin/vlc'], bin: 'vlc'),
      (name: 'mpv', paths: ['/usr/bin/mpv'], bin: 'mpv'),
      (name: 'Celluloid', paths: ['/usr/bin/celluloid'], bin: 'celluloid'),
      (name: 'SMPlayer', paths: ['/usr/bin/smplayer'], bin: 'smplayer'),
      (name: 'Totem', paths: ['/usr/bin/totem'], bin: 'totem'),
    ];

    for (final cand in candidates) {
      final exe = await _resolveDesktopExecutable(cand.paths, cand.bin);
      if (exe != null) {
        try {
          await _launchProcess(exe, [streamUrl]);
          return VideoPreviewResult(launched: true, playerName: cand.name);
        } catch (_) {
          // Try next candidate
        }
      }
    }

    final ok = await _launchUri(uri);
    return VideoPreviewResult(launched: ok, playerName: ok ? 'System' : null);
  }

  Future<VideoPreviewResult> _openOnAndroid(String streamUrl, Uri uri) async {
    // Prefer VLC for Android via its registered `vlc://` scheme when installed
    final vlcUri = Uri.tryParse('vlc://$streamUrl');
    if (vlcUri != null) {
      try {
        final okVlc = await _launchUri(vlcUri);
        if (okVlc) {
          return const VideoPreviewResult(launched: true, playerName: 'VLC');
        }
      } catch (_) {
        // Fall back to system player / browser
      }
    }
    final ok = await _launchUri(uri);
    return VideoPreviewResult(launched: ok, playerName: ok ? 'System' : null);
  }

  Future<String?> _resolveDesktopExecutable(List<String> knownPaths, String? binName) async {
    for (final p in knownPaths) {
      if (_fileExists(p)) return p;
    }
    if (binName != null && binName.isNotEmpty) {
      final found = await _findInPath(binName);
      if (found != null && found.trim().isNotEmpty) return found.trim();
    }
    return null;
  }

  static bool _defaultFileExists(String path) {
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _defaultFindInPath(String binaryName) async {
    try {
      final cmd = Platform.isWindows ? 'where' : 'which';
      final res = await Process.run(cmd, [binaryName]);
      if (res.exitCode == 0) {
        final cwdLower = Directory.current.path.toLowerCase();
        final lines = res.stdout.toString().split(RegExp(r'\r?\n'));
        for (final raw in lines) {
          final candidate = raw.trim();
          if (candidate.isEmpty) continue;
          // On Windows, `where` checks the current working directory first —
          // skip any binary located inside CWD to prevent CWD hijacking.
          if (Platform.isWindows &&
              File(candidate).parent.path.toLowerCase() == cwdLower) {
            continue;
          }
          return candidate;
        }
      }
    } catch (_) {
      // ignore
    }
    return null;
  }

  static Future<void> _defaultLaunchProcess(String executable, List<String> args) async {
    await Process.start(
      executable,
      args,
      mode: ProcessStartMode.detached,
      runInShell: false,
    );
  }

  static Future<bool> _defaultLaunchUri(Uri uri) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
