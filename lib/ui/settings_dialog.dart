import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:safetorrent/l10n/app_l10n.dart';
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/services/custom_site_service.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/services/release_parser.dart';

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

  // Torznab controllers
  final _tzNameCtrl = TextEditingController();
  final _tzUrlCtrl = TextEditingController();
  final _tzKeyCtrl = TextEditingController();

  // Keyword RSS feed controllers
  final _rssNameCtrl = TextEditingController();
  final _rssUrlCtrl = TextEditingController();
  final _rssTestQueryCtrl = TextEditingController(text: 'ubuntu');

  bool _testingRss = false;
  String? _rssTestFeedback;
  List<String> _rssTestPreview = const [];
  bool _rssTestIsError = false;

  @override
  void initState() {
    super.initState();
    _draft = widget.storage.settings;
  }

  @override
  void dispose() {
    _tzNameCtrl.dispose();
    _tzUrlCtrl.dispose();
    _tzKeyCtrl.dispose();
    _rssNameCtrl.dispose();
    _rssUrlCtrl.dispose();
    _rssTestQueryCtrl.dispose();
    super.dispose();
  }

  void _addTorznab() {
    final name = _tzNameCtrl.text.trim();
    final url = _tzUrlCtrl.text.trim();
    final uri = Uri.tryParse(url);
    if (name.isEmpty || uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return;
    }
    final next = [
      ..._draft.torznabIndexers,
      TorznabConfig(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        baseUrl: url,
        apiKey: _tzKeyCtrl.text.trim(),
      ),
    ];
    setState(() {
      _draft = _draft.copyWith(torznabIndexers: next);
      _tzNameCtrl.clear();
      _tzUrlCtrl.clear();
      _tzKeyCtrl.clear();
    });
  }

  static String _defaultSiteNameFromUrl(String rawUrl) {
    final uri = CustomSiteService.buildSearchUri(rawUrl, 'test');
    if (uri == null || uri.host.isEmpty) return '';
    final clean = uri.host.replaceFirst(RegExp(r'^www\.'), '').split('.').first;
    if (clean.isEmpty) return uri.host;
    return clean[0].toUpperCase() + clean.substring(1);
  }

  void _addRssSite() {
    final l10n = AppL10n.of(context);
    final rawUrl = _rssUrlCtrl.text.trim();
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
    final name = _rssNameCtrl.text.trim().isNotEmpty
        ? _rssNameCtrl.text.trim()
        : _defaultSiteNameFromUrl(template);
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
      });
      return;
    }

    final testQuery = _rssTestQueryCtrl.text.trim().isNotEmpty
        ? _rssTestQueryCtrl.text.trim()
        : 'ubuntu';

    setState(() {
      _testingRss = true;
      _rssTestFeedback = null;
      _rssTestPreview = const [];
      _rssTestIsError = false;
    });

    final res = await _customSiteService.testRssSite(
      rawUrlOrTemplate: rawUrl,
      siteName: existing?.name ?? _rssNameCtrl.text.trim(),
      testQuery: testQuery,
      probeAlternatives: existing == null,
    );
    if (!mounted) return;

    final label = existing?.name ??
        (_rssNameCtrl.text.trim().isNotEmpty
            ? _rssNameCtrl.text.trim()
            : (res.detectedSiteName ?? _defaultSiteNameFromUrl(rawUrl)));

    setState(() {
      _testingRss = false;
      if (existing == null && res.resolvedFeedTemplate != null) {
        _rssUrlCtrl.text = res.resolvedFeedTemplate!;
        if (_rssNameCtrl.text.trim().isEmpty && (res.detectedSiteName?.isNotEmpty ?? false)) {
          _rssNameCtrl.text = res.detectedSiteName!;
        }
      }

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
              // 1. Sandbox rules
              Text(
                l10n.t('settings_sandbox_section'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.strictVideoOnly,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(strictVideoOnly: v)),
                title: Text(l10n.t('settings_strict_video')),
                subtitle: Text(l10n.t('settings_strict_video_sub')),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.blockArchives,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(blockArchives: v)),
                title: Text(l10n.t('settings_block_archives')),
                subtitle: Text(l10n.t('settings_block_archives_sub')),
              ),
              const Divider(),

              // 1b. Default Sort & Saved Search Filters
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

              // 3. 11 Built-in Full-Catalog Sources
              Text(
                l10n.t('settings_sources_section'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableKnaben,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableKnaben: v)),
                title: const Text('Knaben (Full catalog: 1337x, TPB, TGx, RuTracker, Nyaa...)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableApibay,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableApibay: v)),
                title: const Text('APIBay (Full catalog — full NFO)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableTorrentCsv,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableTorrentCsv: v)),
                title: const Text('TorrentCSV (Full catalog open-source JSON index)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableYts,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableYts: v)),
                title: const Text('YTS (Multi-mirror HD / 4K Movies — direct .torrent)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableEztv,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableEztv: v)),
                title: const Text('EZTV (TV Series — direct .torrent)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableBitSearch,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableBitSearch: v)),
                title: const Text('BitSearch (Full catalog meta-index)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableNyaa,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableNyaa: v)),
                title: const Text('Nyaa (Full catalog / Anime RSS — direct .torrent)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableSubsPlease,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableSubsPlease: v)),
                title: const Text('SubsPlease (Anime JSON API — direct .torrent)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableSolidTorrents,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableSolidTorrents: v)),
                title: const Text('SolidTorrents (Full catalog multi-mirror JSON)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableLimeTorrents,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableLimeTorrents: v)),
                title: const Text('LimeTorrents (Full catalog multi-mirror RSS)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _draft.enableArchiveOrg,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(enableArchiveOrg: v)),
                title: const Text('Internet Archive (Full catalog BitTorrent)'),
              ),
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
                (site) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Checkbox(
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
                  title: Text(
                    site.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    site.searchUrlTemplate,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.t('custom_site_test'),
                        icon: const Icon(Icons.rss_feed, size: 19),
                        onPressed: _testingRss ? null : () => _testRssSite(existing: site),
                      ),
                      IconButton(
                        tooltip: l10n.t('delete'),
                        icon: const Icon(Icons.close, size: 18),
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
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _rssTestQueryCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.t('custom_site_test_query'),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('test_rss_site_btn'),
                    onPressed: _testingRss ? null : () => _testRssSite(),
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
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('add_custom_site_btn'),
                    onPressed: _addRssSite,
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
              const Divider(),

              // 5. Optional Torznab (Jackett / Prowlarr)
              Text(
                l10n.t('settings_torznab_section'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              ..._draft.torznabIndexers.map(
                (tz) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tz.name),
                  subtitle: Text(tz.baseUrl, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      setState(() {
                        _draft = _draft.copyWith(
                          torznabIndexers:
                              _draft.torznabIndexers.where((e) => e.id != tz.id).toList(),
                        );
                      });
                    },
                  ),
                ),
              ),
              TextField(
                controller: _tzNameCtrl,
                decoration: InputDecoration(
                  labelText: l10n.t('settings_torznab_name'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _tzUrlCtrl,
                decoration: InputDecoration(
                  labelText: l10n.t('settings_torznab_url'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _tzKeyCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.t('settings_api_key'),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _addTorznab, child: Text(l10n.t('add'))),
                ],
              ),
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
