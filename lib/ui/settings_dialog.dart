import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:safetorrent/app_version.dart';
import 'package:safetorrent/l10n/app_l10n.dart';
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/services/custom_site_service.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/services/release_parser.dart';
import 'package:safetorrent/services/update_service.dart';
import 'package:safetorrent/ui/update_dialog.dart';

class SettingsDialog extends StatefulWidget {
  const SettingsDialog({
    super.key,
    required this.storage,
    this.onOpenSeedrTab,
  });

  final LocalStorageService storage;
  final VoidCallback? onOpenSeedrTab;

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  static const Set<String> _validSortModes = {
    'seeders',
    'dateDesc',
    'dateAsc',
    'quality',
    'sizeDesc',
    'sizeAsc',
  };

  late AppSettings _draft;
  final _customSiteService = CustomSiteService();

  // Keyword RSS feed controllers
  final _rssNameCtrl = TextEditingController();
  final _rssUrlCtrl = TextEditingController();
  final _rssTestQueryCtrl = TextEditingController(
    text: CustomSiteService.defaultDiscoveryQuery,
  );

  bool _testingRss = false;
  bool _discoveringRss = false;
  bool _checkingUpdate = false;
  String? _updateStatusMsg;
  bool _updateStatusIsError = false;
  String? _rssTestFeedback;
  List<String> _rssTestPreview = const [];
  bool _rssTestIsError = false;
  RssDiscoveryReport? _discoveryReport;

  @override
  void initState() {
    super.initState();
    _draft = widget.storage.settings;
  }

  @override
  void dispose() {
    _rssNameCtrl.dispose();
    _rssUrlCtrl.dispose();
    _rssTestQueryCtrl.dispose();
    super.dispose();
  }

  static String _defaultSiteNameFromUrl(String rawUrl) {
    final uri = CustomSiteService.buildSearchUri(rawUrl, 'test');
    if (uri == null || uri.host.isEmpty) return '';
    final clean = uri.host.replaceFirst(RegExp(r'^www\.'), '').split('.').first;
    if (clean.isEmpty) return uri.host;
    return clean[0].toUpperCase() + clean.substring(1);
  }

  void _addRssSite({String? overrideTemplate, String? overrideName}) {
    final l10n = AppL10n.of(context);
    final rawUrl = (overrideTemplate ?? _rssUrlCtrl.text).trim();
    final candidates = CustomSiteService.buildCandidateFeedTemplates(rawUrl);
    if (candidates.isEmpty || CustomSiteService.buildSearchUri(candidates.first, 'test') == null) {
      setState(() {
        _rssTestIsError = true;
        _rssTestFeedback = l10n.t('custom_site_invalid_url');
        _rssTestPreview = const [];
      });
      return;
    }
    final template = candidates.first;
    final preferredName = (overrideName ?? _rssNameCtrl.text).trim();
    final name = preferredName.isNotEmpty ? preferredName : _defaultSiteNameFromUrl(template);
    if (name.isEmpty) {
      setState(() {
        _rssTestIsError = true;
        _rssTestFeedback = l10n.t('custom_site_invalid_url');
        _rssTestPreview = const [];
      });
      return;
    }

    final cfg = CustomSiteConfig(
      id: 'rss_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      searchUrlTemplate: template,
    );
    setState(() {
      _draft = _draft.copyWith(customSites: [..._draft.customSites, cfg]);
      _rssNameCtrl.clear();
      _rssUrlCtrl.clear();
      _rssTestFeedback = null;
      _rssTestPreview = const [];
      _discoveryReport = null;
      _rssTestIsError = false;
    });
  }

  Future<void> _testRssSite({CustomSiteConfig? existing}) async {
    final l10n = AppL10n.of(context);
    final rawUrl = existing?.searchUrlTemplate ?? _rssUrlCtrl.text.trim();
    if (rawUrl.isEmpty || CustomSiteService.buildCandidateFeedTemplates(rawUrl).isEmpty) {
      setState(() {
        _rssTestIsError = true;
        _rssTestFeedback = l10n.t('custom_site_invalid_url');
        _rssTestPreview = const [];
        _discoveryReport = null;
      });
      return;
    }

    final testQuery = _rssTestQueryCtrl.text.trim().isNotEmpty
        ? _rssTestQueryCtrl.text.trim()
        : CustomSiteService.defaultDiscoveryQuery;

    setState(() {
      _testingRss = true;
      _rssTestFeedback = null;
      _rssTestPreview = const [];
      _discoveryReport = null;
      _rssTestIsError = false;
    });

    final res = await _customSiteService.testRssSite(
      rawUrlOrTemplate: rawUrl,
      siteName: existing?.name ?? _rssNameCtrl.text.trim(),
      testQuery: testQuery,
      probeAlternatives: false,
    );
    if (!mounted) return;

    final label = existing?.name ??
        (_rssNameCtrl.text.trim().isNotEmpty
            ? _rssNameCtrl.text.trim()
            : (res.detectedSiteName ?? _defaultSiteNameFromUrl(rawUrl)));

    setState(() {
      _testingRss = false;
      if (res.error != null) {
        _rssTestIsError = true;
        _rssTestFeedback = label.isNotEmpty ? '$label: ${res.error}' : res.error;
        _rssTestPreview = const [];
      } else if (res.results.isEmpty) {
        _rssTestIsError = true;
        _rssTestFeedback =
            '$label: ${l10n.t('custom_site_test_empty', {'items': '${res.rssItemCount}'})}';
        _rssTestPreview = res.resolvedFeedTemplate != null
            ? ['📡 ${res.resolvedFeedTemplate}']
            : const [];
      } else {
        _rssTestIsError = false;
        _rssTestFeedback =
            '$label: ${l10n.t('custom_site_test_ok', {'count': '${res.results.length}', 'items': '${res.rssItemCount}'})}';
        _rssTestPreview = [
          if (res.resolvedFeedTemplate != null) '📡 ${res.resolvedFeedTemplate}',
          ...res.results
              .take(3)
              .map((r) => '• ${r.title}${r.sizeBytes > 0 ? ' (${r.sizeHuman})' : ''}'),
        ];
      }
    });
  }

  /// Step 1: identifies working RSS URLs on the site.
  /// Step 2: tests +, %20, - variants with `720 x265` (or custom test keyword)
  /// and lets the user inspect the real returned titles to pick manually.
  Future<void> _discoverRssFeeds() async {
    final l10n = AppL10n.of(context);
    final rawUrl = _rssUrlCtrl.text.trim();
    if (rawUrl.isEmpty ||
        CustomSiteService.buildCandidateFeedTemplates(rawUrl, includeAllPresets: true).isEmpty) {
      setState(() {
        _rssTestIsError = true;
        _rssTestFeedback = l10n.t('custom_site_invalid_url');
        _rssTestPreview = const [];
        _discoveryReport = null;
      });
      return;
    }

    final testQuery = _rssTestQueryCtrl.text.trim().isNotEmpty
        ? _rssTestQueryCtrl.text.trim()
        : CustomSiteService.defaultDiscoveryQuery;

    setState(() {
      _discoveringRss = true;
      _rssTestFeedback = null;
      _rssTestPreview = const [];
      _discoveryReport = null;
      _rssTestIsError = false;
    });

    final report = await _customSiteService.discoverBestRssFeed(
      rawSiteOrTemplate: rawUrl,
      siteName: _rssNameCtrl.text.trim(),
      testQuery: testQuery,
    );
    if (!mounted) return;

    setState(() {
      _discoveringRss = false;
      _discoveryReport = report;
      if (report.error != null) {
        _rssTestIsError = true;
        _rssTestFeedback = report.error;
      } else {
        _rssTestIsError = false;
        _rssTestFeedback = null;
      }
    });
  }

  String _separatorBadge(AppL10n l10n, String sepType) {
    return switch (sepType) {
      'plus' => l10n.t('rss_sep_plus'),
      'percent' => l10n.t('rss_sep_percent'),
      'dash' => l10n.t('rss_sep_dash'),
      _ => l10n.t('rss_sep_static'),
    };
  }

  Future<void> _exportCustomSites() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    final payload = CustomSiteConfig.encodeListJson(_draft.customSites);
    await Clipboard.setData(ClipboardData(text: payload));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(l10n.t('custom_site_exported')),
        ),
      );
  }

  Future<void> _importCustomSites() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    var pasted = '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111C33),
        title: Text(l10n.t('custom_site_import_title')),
        content: SizedBox(
          width: 460,
          child: TextField(
            maxLines: 7,
            autofocus: true,
            onChanged: (v) => pasted = v,
            decoration: InputDecoration(
              hintText: l10n.t('custom_site_import_hint'),
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.t('custom_site_import')),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final imported = CustomSiteConfig.decodeListJson(pasted);
    if (imported.isEmpty) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(l10n.t('custom_site_invalid_json')),
          ),
        );
      return;
    }

    final existingUrls = _draft.customSites.map((s) => s.searchUrlTemplate.toLowerCase()).toSet();
    final merged = [..._draft.customSites];
    var addedCount = 0;
    for (final site in imported) {
      if (existingUrls.add(site.searchUrlTemplate.toLowerCase())) {
        merged.add(site);
        addedCount++;
      }
    }
    setState(() => _draft = _draft.copyWith(customSites: merged));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(l10n.t('custom_site_imported', {'count': '$addedCount'})),
        ),
      );
  }

  Widget _sourceChip({
    required String label,
    required String tooltip,
    required bool selected,
    required ValueChanged<bool> onSelected,
  }) {
    return Tooltip(
      message: tooltip,
      child: FilterChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        selectedColor: const Color(0xFF14532D),
        checkmarkColor: const Color(0xFF86EFAC),
        onSelected: onSelected,
      ),
    );
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    final l10n = AppL10n.of(context);
    setState(() {
      _checkingUpdate = true;
      _updateStatusMsg = null;
      _updateStatusIsError = false;
    });
    try {
      final info = await UpdateService().checkForUpdate();
      if (!mounted) return;
      if (info == null) {
        setState(() {
          _checkingUpdate = false;
          _updateStatusMsg = l10n.t('update_up_to_date', {'version': kAppVersion});
          _updateStatusIsError = false;
        });
      } else {
        setState(() {
          _checkingUpdate = false;
          _updateStatusMsg = l10n.t('update_available_title', {
            'version': info.latestVersion,
          });
          _updateStatusIsError = false;
        });
        await UpdateDialog.show(context, info: info);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        _updateStatusMsg = l10n.t('update_error', {'err': '$e'});
        _updateStatusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final seedrAccounts = widget.storage.seedrAccounts;

    return AlertDialog(
      backgroundColor: const Color(0xFF111C33),
      title: Text(l10n.t('settings_title')),
      content: SizedBox(
        width: 590,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // 0. App Updates
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.t('update_section_title'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.t('update_current_version', {'version': kAppVersion}),
                          style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _checkingUpdate ? null : _checkForUpdates,
                    icon: _checkingUpdate
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.system_update_alt, size: 17),
                    label: Text(
                      _checkingUpdate
                          ? l10n.t('update_checking')
                          : l10n.t('update_check_btn'),
                    ),
                  ),
                ],
              ),
              if (_updateStatusMsg != null) ...[
                const SizedBox(height: 6),
                Text(
                  _updateStatusMsg!,
                  style: TextStyle(
                    fontSize: 12,
                    color: _updateStatusIsError
                        ? const Color(0xFFFCA5A5)
                        : const Color(0xFF86EFAC),
                  ),
                ),
              ],
              const Divider(height: 22),

              // 1. Default Sort & Saved Search Filters
              Text(
                l10n.t('settings_prefs_section'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: const Key('default_sort_dropdown'),
                initialValue: _validSortModes.contains(_draft.defaultSortMode)
                    ? _draft.defaultSortMode
                    : 'seeders',
                decoration: InputDecoration(
                  labelText: l10n.t('settings_default_sort'),
                  isDense: true,
                ),
                dropdownColor: const Color(0xFF111C33),
                items: [
                  DropdownMenuItem(value: 'seeders', child: Text(l10n.t('sort_seeders'))),
                  DropdownMenuItem(value: 'dateDesc', child: Text(l10n.t('sort_date_desc'))),
                  DropdownMenuItem(value: 'dateAsc', child: Text(l10n.t('sort_date_asc'))),
                  DropdownMenuItem(value: 'quality', child: Text(l10n.t('sort_quality'))),
                  DropdownMenuItem(value: 'sizeDesc', child: Text(l10n.t('sort_size_desc'))),
                  DropdownMenuItem(value: 'sizeAsc', child: Text(l10n.t('sort_size_asc'))),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _draft = _draft.copyWith(defaultSortMode: v));
                  }
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _draft.savedFilters.hasAny
                          ? l10n.t(
                              'settings_saved_filters_summary',
                              {'count': '${_draft.savedFilters.activeCount}'},
                            )
                          : l10n.t('settings_saved_filters_none'),
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _draft = _draft.copyWith(savedFilters: const SavedSearchFilters());
                      });
                    },
                    icon: const Icon(Icons.restart_alt, size: 16),
                    label: Text(l10n.t('settings_reset_filters')),
                  ),
                ],
              ),
              const Divider(),

              // 2. Seedr accounts
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.t('settings_seedr_section'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (widget.onOpenSeedrTab != null)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onOpenSeedrTab!.call();
                      },
                      icon: const Icon(Icons.person_add_alt_1_outlined, size: 17),
                      label: Text(l10n.t('settings_manage_add')),
                    ),
                ],
              ),
              if (seedrAccounts.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    l10n.t('settings_no_seedr'),
                    style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                )
              else
                ...seedrAccounts.map(
                  (acc) => ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cloud_done_outlined, color: Color(0xFF22C55E)),
                    title: Text(acc.displayName),
                    subtitle: Text(
                      [
                        if (acc.username != null && acc.username != acc.displayName) acc.username!,
                        if (acc.lastSpaceFree != null && acc.lastSpaceMax != null)
                          '${l10n.t('space_free', {'free': ReleaseParser.formatSize(acc.lastSpaceFree!)})} / ${ReleaseParser.formatSize(acc.lastSpaceMax!)}',
                      ].join(' • '),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: IconButton(
                      tooltip: l10n.t('delete'),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () async {
                        await widget.storage.deleteSeedrAccount(acc.id);
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
                ),
              const Divider(),

              // 3. 11 Built-in Full-Catalog Sources (compact chip grid)
              Text(
                l10n.t('settings_sources_section'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _sourceChip(
                    label: 'Knaben',
                    tooltip: '1337x, TPB, TGx, RuTracker, Nyaa...',
                    selected: _draft.enableKnaben,
                    onSelected: (v) => setState(() => _draft = _draft.copyWith(enableKnaben: v)),
                  ),
                  _sourceChip(
                    label: 'APIBay',
                    tooltip: 'Full catalog — full NFO',
                    selected: _draft.enableApibay,
                    onSelected: (v) => setState(() => _draft = _draft.copyWith(enableApibay: v)),
                  ),
                  _sourceChip(
                    label: 'TorrentCSV',
                    tooltip: 'Open-source JSON index',
                    selected: _draft.enableTorrentCsv,
                    onSelected: (v) =>
                        setState(() => _draft = _draft.copyWith(enableTorrentCsv: v)),
                  ),
                  _sourceChip(
                    label: 'YTS',
                    tooltip: 'HD / 4K Movies — direct .torrent',
                    selected: _draft.enableYts,
                    onSelected: (v) => setState(() => _draft = _draft.copyWith(enableYts: v)),
                  ),
                  _sourceChip(
                    label: 'EZTV',
                    tooltip: 'TV Series — direct .torrent',
                    selected: _draft.enableEztv,
                    onSelected: (v) => setState(() => _draft = _draft.copyWith(enableEztv: v)),
                  ),
                  _sourceChip(
                    label: 'BitSearch',
                    tooltip: 'Meta-index',
                    selected: _draft.enableBitSearch,
                    onSelected: (v) => setState(() => _draft = _draft.copyWith(enableBitSearch: v)),
                  ),
                  _sourceChip(
                    label: 'Nyaa',
                    tooltip: 'Anime / Full catalog RSS',
                    selected: _draft.enableNyaa,
                    onSelected: (v) => setState(() => _draft = _draft.copyWith(enableNyaa: v)),
                  ),
                  _sourceChip(
                    label: 'SubsPlease',
                    tooltip: 'Anime JSON API',
                    selected: _draft.enableSubsPlease,
                    onSelected: (v) =>
                        setState(() => _draft = _draft.copyWith(enableSubsPlease: v)),
                  ),
                  _sourceChip(
                    label: 'SolidTorrents',
                    tooltip: 'Multi-mirror JSON',
                    selected: _draft.enableSolidTorrents,
                    onSelected: (v) =>
                        setState(() => _draft = _draft.copyWith(enableSolidTorrents: v)),
                  ),
                  _sourceChip(
                    label: 'LimeTorrents',
                    tooltip: 'Multi-mirror RSS',
                    selected: _draft.enableLimeTorrents,
                    onSelected: (v) =>
                        setState(() => _draft = _draft.copyWith(enableLimeTorrents: v)),
                  ),
                  _sourceChip(
                    label: 'Archive.org',
                    tooltip: 'Internet Archive BitTorrent',
                    selected: _draft.enableArchiveOrg,
                    onSelected: (v) =>
                        setState(() => _draft = _draft.copyWith(enableArchiveOrg: v)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Divider(),

              // 4. Keyword RSS Feeds (feed/?s={query})
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    l10n.t('settings_custom_sites_section'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: _importCustomSites,
                        icon: const Icon(Icons.file_download_outlined, size: 16),
                        label: Text(
                          l10n.t('custom_site_import'),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      if (_draft.customSites.isNotEmpty)
                        TextButton.icon(
                          onPressed: _exportCustomSites,
                          icon: const Icon(Icons.file_upload_outlined, size: 16),
                          label: Text(
                            l10n.t('custom_site_export'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                l10n.t('settings_custom_sites_hint'),
                style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 8),
              ..._draft.customSites.map(
                (site) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        height: 28,
                        child: Checkbox(
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          value: site.enabled,
                          onChanged: (v) {
                            setState(() {
                              _draft = _draft.copyWith(
                                customSites: _draft.customSites
                                    .map((s) => s.id == site.id ? s.copyWith(enabled: v ?? true) : s)
                                    .toList(),
                              );
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              site.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            Text(
                              site.searchUrlTemplate,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.t('custom_site_test'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.rss_feed, size: 18),
                        onPressed: (_testingRss || _discoveringRss)
                            ? null
                            : () => _testRssSite(existing: site),
                      ),
                      IconButton(
                        tooltip: l10n.t('delete'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 17),
                        onPressed: () {
                          setState(() {
                            _draft = _draft.copyWith(
                              customSites:
                                  _draft.customSites.where((s) => s.id != site.id).toList(),
                            );
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
              TextField(
                key: const Key('custom_site_name_field'),
                controller: _rssNameCtrl,
                decoration: InputDecoration(
                  labelText: l10n.t('custom_site_name'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const Key('custom_site_url_field'),
                controller: _rssUrlCtrl,
                decoration: InputDecoration(
                  labelText: l10n.t('custom_site_url_label'),
                  hintText: l10n.t('custom_site_url_hint'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 150,
                    child: TextField(
                      controller: _rssTestQueryCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.t('custom_site_test_query'),
                        isDense: true,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('test_all_rss_btn'),
                    onPressed: (_testingRss || _discoveringRss) ? null : _discoverRssFeeds,
                    icon: _discoveringRss
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search_outlined, size: 17),
                    label: Text(
                      _discoveringRss
                          ? l10n.t('rss_testing_all')
                          : l10n.t('rss_discover_btn'),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('test_rss_site_btn'),
                    onPressed: (_testingRss || _discoveringRss) ? null : () => _testRssSite(),
                    icon: _testingRss
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.rss_feed, size: 17),
                    label: Text(
                      _testingRss
                          ? l10n.t('custom_site_testing')
                          : l10n.t('custom_site_test'),
                    ),
                  ),
                  FilledButton(
                    key: const Key('add_custom_site_btn'),
                    onPressed: () => _addRssSite(),
                    child: Text(l10n.t('add')),
                  ),
                ],
              ),
              if (_rssTestFeedback != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _rssTestIsError
                        ? const Color(0xFF451A03)
                        : const Color(0xFF052E16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _rssTestIsError
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF22C55E),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _rssTestFeedback!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _rssTestIsError
                              ? const Color(0xFFFDE68A)
                              : const Color(0xFF86EFAC),
                        ),
                      ),
                      if (_rssTestPreview.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        ..._rssTestPreview.map(
                          (line) => Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (_discoveryReport != null && _discoveryReport!.step2RankedFeeds.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0C1E38),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF1D4ED8)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.t('rss_step1_summary', {
                          'found': '${_discoveryReport!.step1WorkingPaths.length}',
                          'tested': '${_discoveryReport!.step1TestedCount}',
                        }),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF93C5FD),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.t('rss_step2_manual_hint', {
                          'query': _discoveryReport!.testQuery,
                          'count': '${_discoveryReport!.step2RankedFeeds.length}',
                        }),
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFFCBD5E1)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ..._discoveryReport!.step2RankedFeeds.map((a) {
                  final hasMatches = a.matchedTorrentCount > 0;
                  final hasTorrents = a.torrentCount > 0;
                  final borderColor = hasMatches
                      ? const Color(0xFF22C55E)
                      : hasTorrents
                          ? const Color(0xFF78350F)
                          : const Color(0xFF1E293B);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0B1120),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: borderColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              hasMatches
                                  ? Icons.check_circle
                                  : hasTorrents
                                      ? Icons.info_outline
                                      : Icons.rss_feed,
                              size: 16,
                              color: hasMatches
                                  ? const Color(0xFF22C55E)
                                  : hasTorrents
                                      ? const Color(0xFFF59E0B)
                                      : const Color(0xFF94A3B8),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                a.template,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _separatorBadge(l10n, a.separatorType),
                                style: const TextStyle(fontSize: 10.5, color: Color(0xFFCBD5E1)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.t('rss_match_line', {
                            'matched': '${a.matchedTorrentCount}',
                            'torrents': '${a.torrentCount}',
                            'items': '${a.rssItemCount}',
                            'query': _discoveryReport!.testQuery,
                          }),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: hasMatches
                                ? const Color(0xFF86EFAC)
                                : hasTorrents
                                    ? const Color(0xFFFDE68A)
                                    : const Color(0xFF94A3B8),
                          ),
                        ),
                        if (a.previewTitles.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          ...a.previewTitles.map(
                            (title) => Text(
                              '• $title',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFFE2E8F0)),
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                minimumSize: const Size(0, 30),
                              ),
                              onPressed: () {
                                setState(() {
                                  _rssUrlCtrl.text = a.template;
                                  if (_rssNameCtrl.text.trim().isEmpty &&
                                      (a.detectedSiteName?.isNotEmpty ?? false)) {
                                    _rssNameCtrl.text = a.detectedSiteName!;
                                  }
                                });
                              },
                              child: Text(
                                l10n.t('rss_use_format'),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            const SizedBox(width: 6),
                            FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                minimumSize: const Size(0, 30),
                              ),
                              onPressed: () => _addRssSite(
                                overrideTemplate: a.template,
                                overrideName: _rssNameCtrl.text.trim().isNotEmpty
                                    ? _rssNameCtrl.text.trim()
                                    : a.detectedSiteName,
                              ),
                              child: Text(
                                l10n.t('add'),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: () async {
            await widget.storage.updateSettings(_draft);
            if (context.mounted) Navigator.of(context).pop();
          },
          child: Text(l10n.t('save')),
        ),
      ],
    );
  }
}
