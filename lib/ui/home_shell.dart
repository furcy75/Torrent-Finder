import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:safetorrent/l10n/app_l10n.dart';
import 'package:safetorrent/models/movie_suggestion.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/services/seedr_service.dart';
import 'package:safetorrent/services/update_service.dart';
import 'package:safetorrent/ui/media_info_screen.dart';
import 'package:safetorrent/ui/sandbox_dialog.dart';
import 'package:safetorrent/ui/search_screen.dart';
import 'package:safetorrent/ui/seedr_screen.dart';
import 'package:safetorrent/ui/settings_dialog.dart';
import 'package:safetorrent/ui/update_dialog.dart';
import 'package:safetorrent/ui/watchlist_screen.dart';
import 'package:safetorrent/ui/widgets/country_flag.dart';
import 'package:url_launcher/url_launcher.dart';

class PendingSearchRequest {
  const PendingSearchRequest({
    required this.movie,
    this.watchlistId,
    this.customQuery,
  });

  final MovieSuggestion movie;
  final String? watchlistId;
  final String? customQuery;
}

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.storage,
    this.initialTorrentPath,
    this.onLanguageChanged,
  });

  static const String sponsorUrl = 'https://github.com/sponsors/furcy75';

  final LocalStorageService storage;
  final String? initialTorrentPath;
  final ValueChanged<String>? onLanguageChanged;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tabIndex = 0;
  bool _ready = false;
  bool _handledInitialTorrent = false;
  PendingSearchRequest? _pendingSearch;
  int _searchTriggerId = 0;
  int _seedrRefreshSignal = 0;
  int _settingsRevision = 0;

  // Discreet global Seedr download-completion monitor
  final Map<String, Set<String>> _activeTransfersByAccount = {};
  final Map<String, int> _pendingNewTransferTicks = {};
  final Map<String, int> _baselineItemCountByAccount = {};
  final Set<String> _manuallyCancelledTransferIds = {};
  final Set<String> _autoStartingWishlistAccounts = {};
  Timer? _completionPollTimer;
  bool _pollingCompletion = false;

  // Automatic background update check (once per launch)
  AppUpdateInfo? _availableUpdate;
  bool _checkedUpdateOnLaunch = false;

  @override
  void initState() {
    super.initState();
    _ready = widget.storage.isLoaded;
    if (!_ready) {
      _initStorage();
    } else {
      _maybeOpenInitialTorrent();
      _checkUpdateSilently();
    }
  }

  @override
  void dispose() {
    _completionPollTimer?.cancel();
    super.dispose();
  }

  Future<void> _initStorage() async {
    await widget.storage.load();
    if (mounted) {
      widget.onLanguageChanged?.call(widget.storage.settings.appLanguage);
      setState(() => _ready = true);
      _maybeOpenInitialTorrent();
      _checkUpdateSilently();
    }
  }

  Future<void> _checkUpdateSilently() async {
    if (_checkedUpdateOnLaunch) return;
    _checkedUpdateOnLaunch = true;
    try {
      final info = await UpdateService().checkForUpdate();
      if (!mounted || info == null) return;
      setState(() => _availableUpdate = info);
      // Prompt once automatically when a newer release is found
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _availableUpdate == null) return;
        UpdateDialog.show(context, info: info);
      });
    } catch (_) {
      // Ignore offline / rate-limit errors silently on startup
    }
  }

  void _maybeOpenInitialTorrent() {
    final path = widget.initialTorrentPath;
    if (_handledInitialTorrent || path == null || path.isEmpty) return;
    _handledInitialTorrent = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SandboxDialog.inspectLocalFilePath(
        context,
        filePath: path,
        storage: widget.storage,
        onSentToSeedr: () => setState(() => _seedrRefreshSignal++),
        onSeedrTransferStarted: _onSeedrTransferStarted,
      );
    });
  }

  Future<void> _selectLanguage(String code) async {
    widget.onLanguageChanged?.call(code);
    if (mounted) setState(() {});
    await widget.storage.updateSettings(
      widget.storage.settings.copyWith(appLanguage: code),
    );
  }

  void _triggerSearch(PendingSearchRequest req) {
    setState(() {
      _pendingSearch = req;
      _searchTriggerId++;
      _tabIndex = 0;
    });
  }

  void _openSeedrTab({bool refresh = true}) {
    setState(() {
      if (refresh) _seedrRefreshSignal++;
      _tabIndex = 3;
    });
  }

  // -------------------------------------------------------------------
  // Global Discreet Download Completion Monitor (zero file details shown)
  // -------------------------------------------------------------------
  void _onSeedrTransferStarted(String accountId) {
    _pendingNewTransferTicks[accountId] = 15;
    _ensureCompletionPolling();
  }

  void _onSeedrTransfersObserved(
    String accountId,
    Set<String> currentIds,
    int rootItemCount,
  ) {
    final prevIds = _activeTransfersByAccount[accountId] ?? const <String>{};
    final completed = prevIds.where(
      (id) => !currentIds.contains(id) && !_manuallyCancelledTransferIds.contains(id),
    );
    var finishedNow = false;
    if (completed.isNotEmpty) {
      _pendingNewTransferTicks.remove(accountId);
      _showDiscreetDownloadFinishedPopup();
      finishedNow = true;
    } else if (_pendingNewTransferTicks.containsKey(accountId) && currentIds.isEmpty) {
      final baseline = _baselineItemCountByAccount[accountId];
      if (baseline != null && rootItemCount > baseline) {
        _pendingNewTransferTicks.remove(accountId);
        _showDiscreetDownloadFinishedPopup();
        finishedNow = true;
      }
    }

    _baselineItemCountByAccount[accountId] = rootItemCount;
    if (currentIds.isEmpty) {
      _activeTransfersByAccount.remove(accountId);
    } else {
      _activeTransfersByAccount[accountId] = Set<String>.from(currentIds);
      _pendingNewTransferTicks.remove(accountId);
    }
    if (finishedNow && currentIds.isEmpty) {
      _autoStartNextWishlistItem(accountId);
    }
    _ensureCompletionPolling();
  }

  Future<void> _autoStartNextWishlistItem(String accountId) async {
    if (!mounted || _autoStartingWishlistAccounts.contains(accountId)) return;
    final acc = widget.storage.seedrAccountById(accountId);
    if (acc == null) return;
    _autoStartingWishlistAccounts.add(accountId);
    try {
      final seedr = SeedrService(storage: widget.storage);
      final wishlist = await seedr.fetchWishlist(account: acc);
      if (!mounted || wishlist.isEmpty) return;
      final next = wishlist.first;
      await seedr.startWishlistItem(next.id, account: acc);
      if (!mounted) return;
      _onSeedrTransferStarted(accountId);
      setState(() => _seedrRefreshSignal++);
      final l10n = AppL10n.of(context);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              l10n.t('seedr_wishlist_auto_started', {
                'account': acc.displayName,
                'title': next.title,
              }),
            ),
          ),
        );
    } catch (_) {
      // Ignore if quota is still full or wishlist item cannot be started yet
    } finally {
      _autoStartingWishlistAccounts.remove(accountId);
    }
  }

  void _onSeedrTransferCancelled(String transferId) {
    _manuallyCancelledTransferIds.add(transferId);
  }

  void _ensureCompletionPolling() {
    final hasWork =
        _activeTransfersByAccount.isNotEmpty || _pendingNewTransferTicks.isNotEmpty;
    if (hasWork && _completionPollTimer == null) {
      _completionPollTimer = Timer.periodic(
        const Duration(seconds: 8),
        (_) => _pollMonitoredAccounts(),
      );
    } else if (!hasWork) {
      _completionPollTimer?.cancel();
      _completionPollTimer = null;
    }
  }

  Future<void> _pollMonitoredAccounts() async {
    if (!mounted || _pollingCompletion) return;
    final monitoredIds = <String>{
      ..._activeTransfersByAccount.keys,
      ..._pendingNewTransferTicks.keys,
    };
    if (monitoredIds.isEmpty) {
      _ensureCompletionPolling();
      return;
    }

    _pollingCompletion = true;
    try {
      final seedr = SeedrService(storage: widget.storage);
      for (final accountId in monitoredIds) {
        final acc = widget.storage.seedrAccountById(accountId);
        if (acc == null) {
          _activeTransfersByAccount.remove(accountId);
          _pendingNewTransferTicks.remove(accountId);
          continue;
        }
        try {
          final contents = await seedr.listContents(account: acc, folderId: '0');
          if (!mounted) return;
          final currentIds = contents.torrents.map((t) => t.id).toSet();
          final itemCount = contents.folders.length + contents.files.length;

          if (_pendingNewTransferTicks.containsKey(accountId)) {
            final remaining = (_pendingNewTransferTicks[accountId] ?? 1) - 1;
            if (remaining <= 0) {
              _pendingNewTransferTicks.remove(accountId);
            } else {
              _pendingNewTransferTicks[accountId] = remaining;
            }
          }

          _onSeedrTransfersObserved(accountId, currentIds, itemCount);
        } catch (_) {
          // Ignore transient network hiccups during background polling
        }
      }
    } finally {
      _pollingCompletion = false;
      _ensureCompletionPolling();
    }
  }

  void _showDiscreetDownloadFinishedPopup() {
    if (!mounted) return;
    final l10n = AppL10n.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF14532D),
          content: Row(
            children: [
              const Icon(Icons.check_circle_outline, color: Color(0xFF86EFAC), size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l10n.t('dl_done_title'),
                  style: const TextStyle(
                    color: Color(0xFFECFDF5),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
  }

  // -------------------------------------------------------------------
  // Donate / GitHub Sponsors Dialog
  // -------------------------------------------------------------------
  Future<void> _openDonateDialog() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111C33),
        title: Row(
          children: [
            const Icon(Icons.volunteer_activism_outlined, color: Color(0xFFF472B6), size: 26),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.t('donate_title'))),
          ],
        ),
        content: Text(l10n.t('donate_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.t('donate_later')),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDB2777)),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final uri = Uri.parse(HomeShell.sponsorUrl);
              final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
              if (!ok) {
                await Clipboard.setData(const ClipboardData(text: HomeShell.sponsorUrl));
                messenger
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      duration: const Duration(seconds: 2),
                      content: Text(l10n.t('donate_copied')),
                    ),
                  );
              }
            },
            icon: const Icon(Icons.favorite_outline, size: 17),
            label: Text(l10n.t('donate_cta')),
          ),
        ],
      ),
    );
  }

  Future<void> _openSettings() async {
    await showDialog<void>(
      context: context,
      builder: (_) => SettingsDialog(
        storage: widget.storage,
        onOpenSeedrTab: () => _openSeedrTab(refresh: true),
      ),
    );
    if (mounted) {
      setState(() {
        _seedrRefreshSignal++;
        _settingsRevision++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final watchlistCount = widget.storage.watchlist.length;
    final seedrCount = widget.storage.seedrAccounts.length;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xAA38BDF8), width: 1.2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x4438BDF8),
                    blurRadius: 6,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Transform.scale(
                scale: 1.32,
                child: Image.asset(
                  'assets/icon/app_icon.png',
                  width: 36,
                  height: 36,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.shield_outlined,
                    color: Color(0xFF22C55E),
                    size: 26,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Torrent To Seedr',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
                  ),
                  Text(
                    l10n.t('app_subtitle'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF22C55E),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (_availableUpdate != null)
            IconButton(
              tooltip: l10n.t('update_available_title', {
                'version': _availableUpdate!.latestVersion,
              }),
              icon: const Badge(
                backgroundColor: Color(0xFF22C55E),
                smallSize: 8,
                child: Icon(
                  Icons.system_update_alt,
                  color: Color(0xFF22C55E),
                ),
              ),
              onPressed: () => UpdateDialog.show(context, info: _availableUpdate!),
            ),
          IconButton(
            tooltip: l10n.t('tooltip_donate'),
            icon: const Icon(
              Icons.volunteer_activism_outlined,
              color: Color(0xFFF472B6),
            ),
            onPressed: _openDonateDialog,
          ),
          PopupMenuButton<String>(
            key: const Key('language_switcher_btn'),
            tooltip: l10n.t('tooltip_language'),
            color: const Color(0xFF111C33),
            constraints: const BoxConstraints(maxHeight: 420),
            initialValue: l10n.code,
            onSelected: _selectLanguage,
            itemBuilder: (_) => AppL10n.supported.map((opt) {
              final selected = opt.code == l10n.code;
              return PopupMenuItem<String>(
                value: opt.code,
                child: Row(
                  children: [
                    CountryFlag(code: opt.flagCode, width: 22, height: 15),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        opt.nativeName,
                        style: TextStyle(
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                          color: selected ? const Color(0xFF38BDF8) : null,
                        ),
                      ),
                    ),
                    if (selected)
                      const Icon(Icons.check, size: 16, color: Color(0xFF22C55E)),
                  ],
                ),
              );
            }).toList(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CountryFlag(code: l10n.flagCode, width: 22, height: 15),
                  const Icon(Icons.arrow_drop_down, size: 18, color: Color(0xFF94A3B8)),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.t('tooltip_settings'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: _ready ? _openSettings : null,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : IndexedStack(
              index: _tabIndex,
              children: [
                SearchScreen(
                  storage: widget.storage,
                  pendingRequest: _pendingSearch,
                  triggerId: _searchTriggerId,
                  settingsRevision: _settingsRevision,
                  onDataChanged: () => setState(() {}),
                  onOpenSeedr: () => _openSeedrTab(refresh: true),
                  onSeedrTransferStarted: _onSeedrTransferStarted,
                ),
                MediaInfoScreen(
                  storage: widget.storage,
                  onSearchTorrentQuery: (query, media) => _triggerSearch(
                    PendingSearchRequest(movie: media, customQuery: query),
                  ),
                  onDataChanged: () => setState(() {}),
                ),
                WatchlistScreen(
                  storage: widget.storage,
                  onRerunSearch: _triggerSearch,
                  onDataChanged: () => setState(() {}),
                ),
                SeedrScreen(
                  storage: widget.storage,
                  refreshSignal: _seedrRefreshSignal,
                  onSessionChanged: () => setState(() {}),
                  onTransferStarted: _onSeedrTransferStarted,
                  onTransfersObserved: _onSeedrTransfersObserved,
                  onTransferCancelled: _onSeedrTransferCancelled,
                ),
              ],
            ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF0F172A),
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) {
          setState(() {
            _tabIndex = idx;
            if (idx == 3) _seedrRefreshSignal++;
          });
        },
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.search),
            label: l10n.t('tab_search'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.movie_filter_outlined),
            label: l10n.t('tab_info'),
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: watchlistCount > 0,
              label: Text('$watchlistCount'),
              child: const Icon(Icons.bookmark_outline),
            ),
            label: l10n.t('tab_watchlist'),
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: seedrCount > 0,
              backgroundColor: const Color(0xFF22C55E),
              label: seedrCount > 1 ? Text('$seedrCount') : null,
              smallSize: 8,
              child: const Icon(Icons.cloud_outlined),
            ),
            label: l10n.t('tab_seedr'),
          ),
        ],
      ),
    );
  }
}
