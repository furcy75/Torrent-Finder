import 'package:flutter/material.dart';
import 'package:safetorrent/l10n/app_l10n.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/ui/home_shell.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  String? initialTorrentPath;
  for (final arg in args) {
    final clean = arg.trim();
    if (clean.toLowerCase().endsWith('.torrent')) {
      initialTorrentPath = clean;
      break;
    }
  }
  runApp(TorrentToSeedrApp(initialTorrentPath: initialTorrentPath));
}

class TorrentToSeedrApp extends StatefulWidget {
  const TorrentToSeedrApp({super.key, this.storage, this.initialTorrentPath});

  final LocalStorageService? storage;
  final String? initialTorrentPath;

  @override
  State<TorrentToSeedrApp> createState() => _TorrentToSeedrAppState();
}

class _TorrentToSeedrAppState extends State<TorrentToSeedrApp> {
  late final LocalStorageService _storage = widget.storage ?? LocalStorageService();
  late String _langCode = AppL10n.resolveCode(_storage.settings.appLanguage);

  void _handleLanguageChanged(String code) {
    final resolved = AppL10n.resolveCode(code);
    if (resolved != _langCode) {
      setState(() => _langCode = resolved);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF38BDF8),
      brightness: Brightness.dark,
      surface: const Color(0xFF0F172A),
    );

    final l10n = AppL10n(_langCode);

    return AppL10nScope(
      l10n: l10n,
      child: MaterialApp(
        title: 'Torrent To Seedr',
        debugShowCheckedModeBanner: false,
        builder: (context, child) => Directionality(
          textDirection: l10n.isRtl ? TextDirection.rtl : TextDirection.ltr,
          child: child ?? const SizedBox.shrink(),
        ),
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: scheme,
          scaffoldBackgroundColor: const Color(0xFF0B1120),
          cardTheme: CardThemeData(
            color: const Color(0xFF111C33),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFF243559)),
            ),
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFF0B1120),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFF243559)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFF243559)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.5),
            ),
          ),
        ),
        home: HomeShell(
          storage: _storage,
          initialTorrentPath: widget.initialTorrentPath,
          onLanguageChanged: _handleLanguageChanged,
        ),
      ),
    );
  }
}
