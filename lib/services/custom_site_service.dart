import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/models/torrent_result.dart';
import 'package:safetorrent/sandbox/sandbox_worker.dart';
import 'package:safetorrent/services/release_parser.dart';
import 'package:xml/xml.dart';

typedef HttpPageResponse = ({int statusCode, String body, String contentType});
typedef HttpPageFetcher = Future<HttpPageResponse> Function(Uri uri);

class RssSearchPreset {
  const RssSearchPreset({
    required this.label,
    required this.pathSuffix,
  });

  final String label;
  final String pathSuffix;
}

class RssProbeAttempt {
  const RssProbeAttempt({
    required this.template,
    required this.testedUri,
    this.httpStatus,
    this.isValidRss = false,
    this.rssItemCount = 0,
    this.torrentCount = 0,
    this.matchedTorrentCount = 0,
    this.isStaticFeed = false,
    this.detectedSiteName,
    this.previewTitles = const [],
    this.error,
  });

  final String template;
  final Uri testedUri;
  final int? httpStatus;
  final bool isValidRss;
  final int rssItemCount;
  final int torrentCount;

  /// Number of extracted torrents whose title matches ALL keywords of the test query
  /// (e.g. both `720` and `x265`), distinguishing real search feeds from generic feeds.
  final int matchedTorrentCount;
  final bool isStaticFeed;
  final String? detectedSiteName;
  final List<String> previewTitles;
  final String? error;

  String get separatorType {
    if (template.contains('{query_plus}')) return 'plus';
    if (template.contains('{query_dash}')) return 'dash';
    if (template.contains('{query}')) return 'percent';
    return 'static';
  }
}

/// Structured 2-step RSS discovery report:
/// - Step 1: Identify which RSS endpoint URLs actually respond on the site.
/// - Step 2: Compare query encodings (`+`, `%20`, `-`) with a multi-word keyword
///   (default `720 x265`) and rank them to pick the best RSS feed.
class RssDiscoveryReport {
  const RssDiscoveryReport({
    required this.testQuery,
    required this.step1TestedCount,
    required this.step1WorkingPaths,
    required this.step2RankedFeeds,
    this.bestFeed,
    this.error,
  });

  final String testQuery;
  final int step1TestedCount;
  final List<RssProbeAttempt> step1WorkingPaths;
  final List<RssProbeAttempt> step2RankedFeeds;
  final RssProbeAttempt? bestFeed;
  final String? error;
}

class RssTestResult {
  const RssTestResult({
    required this.results,
    this.resolvedFeedTemplate,
    this.detectedSiteName,
    this.rssItemCount = 0,
    this.httpStatus,
    this.error,
  });

  final List<TorrentResult> results;
  final String? resolvedFeedTemplate;
  final String? detectedSiteName;
  final int rssItemCount;
  final int? httpStatus;
  final String? error;
}

/// Pure-HTTP keyword RSS / Atom feed search & discovery service.
///
/// Supports:
/// - Direct RSS URL templates with `{query}`, `{query_plus}`, `{query_dash}`
///   (e.g. `https://example.org/feed/?s={query}`)
/// - Automatic RSS endpoint discovery when the user only enters a site address
///   (probes `/feed/?s={query}`, `/?feed=rss2&s={query}`, `/search/{query}/feed/rss2/`,
///   `/rss?q={query}`, `/?page=rss&q={query}`, `/searchrss/{query}/`, etc.)
/// - Extracting `magnet:`, `.torrent`, info-hash, size, seeders, date, and cover image
///   directly from RSS/Atom XML (`<item>` / `<entry>`)
/// - Automatically fetching the article `<link>` page in pure HTTP when an RSS item
///   does not embed a direct `magnet:` or `.torrent` link in the XML.
/// - Strictly respects anti-bot / CAPTCHA / HTTP 403-503 blocks (never bypasses them).
class CustomSiteService {
  static const Duration _timeout = Duration(seconds: 12);
  static const int _maxArticleLookups = 10;
  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'application/rss+xml, application/atom+xml, application/xml, text/xml;q=0.9, text/html;q=0.8, */*;q=0.5',
    'Accept-Language': 'fr-FR,fr;q=0.9,en-US;q=0.8,en;q=0.7',
  };

  static const List<String> _publicTrackers = [
    'udp://tracker.opentrackr.org:1337/announce',
    'udp://open.stealth.si:80/announce',
    'udp://tracker.torrent.eu.org:451/announce',
    'udp://exodus.desync.com:6969/announce',
    'udp://tracker.openbittorrent.com:6969/announce',
  ];

  static String buildMagnet(String infoHash, String title) {
    final cleanHash = infoHash.trim().toUpperCase();
    final dn = Uri.encodeQueryComponent(title);
    final tr = _publicTrackers.map((t) => '&tr=${Uri.encodeQueryComponent(t)}').join();
    return 'magnet:?xt=urn:btih:$cleanHash&dn=$dn$tr';
  }

  static final RegExp _explicitSchemeRe = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

  /// Expands `{query}`, `{query_plus}`, `{query_dash}` in an RSS URL [template].
  /// If a bare site URL (no query placeholder and no `feed`/`rss` path) is passed,
  /// defaults to `<origin>/feed/?s=<query>`.
  static Uri? buildSearchUri(String template, String query) {
    var cleanTemplate = template.trim();
    final cleanQuery = query.trim();
    if (cleanTemplate.isEmpty || cleanQuery.isEmpty) return null;

    if (_explicitSchemeRe.hasMatch(cleanTemplate)) {
      if (!cleanTemplate.startsWith('http://') && !cleanTemplate.startsWith('https://')) {
        return null;
      }
    } else {
      cleanTemplate = 'https://$cleanTemplate';
    }

    final encoded = Uri.encodeComponent(cleanQuery);
    final plus = Uri.encodeQueryComponent(cleanQuery);
    final dash = Uri.encodeComponent(cleanQuery.replaceAll(RegExp(r'\s+'), '-'));

    String built;
    if (cleanTemplate.contains('{query}') ||
        cleanTemplate.contains('{query_plus}') ||
        cleanTemplate.contains('{query_dash}')) {
      built = cleanTemplate
          .replaceAll('{query}', encoded)
          .replaceAll('{query_plus}', plus)
          .replaceAll('{query_dash}', dash);
    } else {
      final parsed = Uri.tryParse(cleanTemplate);
      if (parsed == null || (parsed.scheme != 'http' && parsed.scheme != 'https') || parsed.host.isEmpty) {
        return null;
      }
      final low = cleanTemplate.toLowerCase();
      if (low.contains('feed') || low.contains('rss') || low.contains('.xml')) {
        final sep = cleanTemplate.contains('?') ? '&' : '?';
        final param = low.contains('feed') ? 's' : 'q';
        built = '$cleanTemplate$sep$param=$plus';
      } else {
        final origin = '${parsed.scheme}://${parsed.authority}';
        built = '$origin/feed/?s=$plus';
      }
    }

    final uri = Uri.tryParse(built);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    return uri;
  }

  static const String defaultDiscoveryQuery = '720 x265';

  static const List<RssSearchPreset> rssSearchPresets = [
    RssSearchPreset(label: 'feed/?s={query_plus}', pathSuffix: '/feed/?s={query_plus}'),
    RssSearchPreset(label: 'feed/?s={query}', pathSuffix: '/feed/?s={query}'),
    RssSearchPreset(label: 'feed/?s={query_dash}', pathSuffix: '/feed/?s={query_dash}'),
    RssSearchPreset(label: '?feed=rss2&s={query_plus}', pathSuffix: '/?feed=rss2&s={query_plus}'),
    RssSearchPreset(label: 'search/{query}/feed/rss2/', pathSuffix: '/search/{query}/feed/rss2/'),
    RssSearchPreset(label: 'rss?q={query_plus}', pathSuffix: '/rss?q={query_plus}'),
    RssSearchPreset(label: '?page=rss&q={query_plus}', pathSuffix: '/?page=rss&q={query_plus}'),
    RssSearchPreset(label: 'searchrss/{query}/', pathSuffix: '/searchrss/{query}/'),
    RssSearchPreset(label: 'rss.xml', pathSuffix: '/rss.xml'),
  ];

  /// Distinct base RSS endpoint paths probed in Step 1 before testing
  /// space-encoding variants (`+`, `%20`, `-`) in Step 2.
  static const List<String> _step1BasePathSuffixes = [
    '/feed/?s={query_plus}',
    '/?feed=rss2&s={query_plus}',
    '/search/{query}/feed/rss2/',
    '/rss?q={query_plus}',
    '/?page=rss&q={query_plus}',
    '/searchrss/{query}/',
    '/rss.xml',
  ];

  static int countKeywordMatches(List<TorrentResult> results, String query) {
    final tokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toList();
    if (tokens.isEmpty) return results.length;
    var matched = 0;
    for (final r in results) {
      final lowTitle = r.title.toLowerCase();
      if (tokens.every(lowTitle.contains)) matched++;
    }
    return matched;
  }

  static List<String> _expandSeparatorVariants(String template) {
    const placeholders = ['{query_plus}', '{query}', '{query_dash}'];
    final used = placeholders.where(template.contains).toList();
    if (used.isEmpty) return [template];
    final active = used.first;
    final out = <String>[];
    final seen = <String>{};
    for (final p in placeholders) {
      final variant = template.replaceAll(active, p);
      if (seen.add(variant.toLowerCase())) out.add(variant);
    }
    return out;
  }

  Future<RssProbeAttempt> _probeSingleTemplate({
    required String template,
    required String siteName,
    required String query,
    required HttpPageFetcher fetcher,
  }) async {
    final uri = buildSearchUri(template, query);
    if (uri == null) {
      return RssProbeAttempt(
        template: template,
        testedUri: Uri.parse('about:blank'),
        error: 'Invalid URL',
      );
    }

    HttpPageResponse resp;
    try {
      resp = await fetcher(uri);
    } catch (e) {
      return RssProbeAttempt(
        template: template,
        testedUri: uri,
        error: '$e',
      );
    }

    if (resp.statusCode == 403 || resp.statusCode == 503) {
      return RssProbeAttempt(
        template: template,
        testedUri: uri,
        httpStatus: resp.statusCode,
        error: 'HTTP ${resp.statusCode} (blocked / anti-bot)',
      );
    }
    if (resp.statusCode >= 400) {
      return RssProbeAttempt(
        template: template,
        testedUri: uri,
        httpStatus: resp.statusCode,
        error: 'HTTP ${resp.statusCode}',
      );
    }

    if (!_looksLikeRssOrAtom(resp.body, resp.contentType)) {
      return RssProbeAttempt(
        template: template,
        testedUri: uri,
        httpStatus: resp.statusCode,
        error: 'Not RSS/Atom XML',
      );
    }

    final effectiveName = siteName.trim().isNotEmpty
        ? siteName.trim()
        : (_extractFeedTitle(resp.body) ?? _humanizeHost(uri.host));
    final isStaticFeed = !template.contains('{query}') &&
        !template.contains('{query_plus}') &&
        !template.contains('{query_dash}');

    final parsed = await parseRssFeed(
      siteName: effectiveName,
      feedUri: uri,
      xmlBody: resp.body,
      filterKeyword: isStaticFeed ? query : null,
      articleFetcher: fetcher,
    );

    final matched = countKeywordMatches(parsed.results, query);
    return RssProbeAttempt(
      template: template,
      testedUri: uri,
      httpStatus: resp.statusCode,
      isValidRss: true,
      rssItemCount: parsed.rssItemCount,
      torrentCount: parsed.results.length,
      matchedTorrentCount: matched,
      isStaticFeed: isStaticFeed,
      detectedSiteName: effectiveName,
      previewTitles: parsed.results.take(3).map((r) => r.title).toList(),
    );
  }

  static void _sortProbeAttempts(List<RssProbeAttempt> list) {
    list.sort((a, b) {
      int tier(RssProbeAttempt x) {
        if (x.isValidRss && x.matchedTorrentCount > 0) return 0;
        if (x.isValidRss && x.torrentCount > 0) return 1;
        if (x.isValidRss && x.rssItemCount > 0) return 2;
        if (x.isValidRss) return 3;
        return 4;
      }

      final cmp = tier(a).compareTo(tier(b));
      if (cmp != 0) return cmp;
      if (a.matchedTorrentCount != b.matchedTorrentCount) {
        return b.matchedTorrentCount.compareTo(a.matchedTorrentCount);
      }
      if (a.isStaticFeed != b.isStaticFeed) {
        return a.isStaticFeed ? 1 : -1;
      }
      if (a.torrentCount != b.torrentCount) {
        return b.torrentCount.compareTo(a.torrentCount);
      }
      return b.rssItemCount.compareTo(a.rssItemCount);
    });
  }

  /// 2-step RSS discovery so the user can inspect real returned titles and
  /// pick the exact feed manually:
  /// - Step 1: Probes distinct base RSS endpoints on the site to find which URLs
  ///   actually respond with valid RSS/Atom XML.
  /// - Step 2: For each working RSS search URL, tests all space-encoding variants
  ///   (`{query_plus}`, `{query}`, `{query_dash}`) with [testQuery] (default
  ///   `'720 x265'`) and reports keyword match counts + 3 preview titles per feed.
  Future<RssDiscoveryReport> discoverBestRssFeed({
    required String rawSiteOrTemplate,
    String siteName = '',
    String testQuery = defaultDiscoveryQuery,
    HttpPageFetcher? pageFetcher,
  }) async {
    final cleanQuery = testQuery.trim().isNotEmpty ? testQuery.trim() : defaultDiscoveryQuery;
    final cleanInput = rawSiteOrTemplate.trim();
    if (cleanInput.isEmpty) {
      return RssDiscoveryReport(
        testQuery: cleanQuery,
        step1TestedCount: 0,
        step1WorkingPaths: const [],
        step2RankedFeeds: const [],
        error: 'Invalid URL.',
      );
    }

    final step1Templates = <String>[];
    final seenStep1 = <String>{};
    void addStep1(String t) {
      if (seenStep1.add(t.toLowerCase())) step1Templates.add(t);
    }

    // If the user pasted a specific RSS URL or template, test it in Step 1 too
    final directCandidates = buildCandidateFeedTemplates(cleanInput, includeAllPresets: false);
    if (directCandidates.isEmpty) {
      return RssDiscoveryReport(
        testQuery: cleanQuery,
        step1TestedCount: 0,
        step1WorkingPaths: const [],
        step2RankedFeeds: const [],
        error: 'Invalid URL.',
      );
    }
    if (cleanInput.contains('{query}') ||
        cleanInput.contains('{query_plus}') ||
        cleanInput.contains('{query_dash}') ||
        cleanInput.toLowerCase().contains('feed') ||
        cleanInput.toLowerCase().contains('rss')) {
      addStep1(directCandidates.first);
    }

    for (final suffix in _step1BasePathSuffixes) {
      final full = applyPresetToSite(cleanInput, suffix);
      if (full != null) addStep1(full);
    }

    final fetcher = pageFetcher ?? _defaultPageFetcher;

    // Step 1: Identify which base RSS URLs respond with valid RSS/Atom XML
    final step1Results = await Future.wait(
      step1Templates.map(
        (t) => _probeSingleTemplate(
          template: t,
          siteName: siteName,
          query: cleanQuery,
          fetcher: fetcher,
        ),
      ),
    );

    final step1Working = step1Results.where((r) => r.isValidRss).toList();
    if (step1Working.isEmpty) {
      final blocked = step1Results.where((r) => r.httpStatus == 403 || r.httpStatus == 503);
      return RssDiscoveryReport(
        testQuery: cleanQuery,
        step1TestedCount: step1Results.length,
        step1WorkingPaths: const [],
        step2RankedFeeds: const [],
        error: blocked.isNotEmpty
            ? blocked.first.error
            : 'No valid RSS/Atom feed responded on this website.',
      );
    }

    // Step 2: Test space-encoding variants (+, %20, -) on every working URL
    final byTemplate = <String, RssProbeAttempt>{
      for (final r in step1Working) r.template.toLowerCase(): r,
    };
    final extraVariants = <String>[];
    for (final w in step1Working) {
      if (w.isStaticFeed) continue;
      for (final variant in _expandSeparatorVariants(w.template)) {
        if (!byTemplate.containsKey(variant.toLowerCase()) &&
            !extraVariants.any((e) => e.toLowerCase() == variant.toLowerCase())) {
          extraVariants.add(variant);
        }
      }
    }

    if (extraVariants.isNotEmpty) {
      final variantResults = await Future.wait(
        extraVariants.map(
          (t) => _probeSingleTemplate(
            template: t,
            siteName: siteName,
            query: cleanQuery,
            fetcher: fetcher,
          ),
        ),
      );
      for (final vr in variantResults) {
        if (vr.isValidRss) {
          byTemplate[vr.template.toLowerCase()] = vr;
        }
      }
    }

    final ranked = byTemplate.values.toList();
    _sortProbeAttempts(ranked);

    return RssDiscoveryReport(
      testQuery: cleanQuery,
      step1TestedCount: step1Results.length,
      step1WorkingPaths: step1Working,
      step2RankedFeeds: ranked,
      bestFeed: ranked.isNotEmpty ? ranked.first : null,
    );
  }

  /// Applies an RSS [pathSuffix] preset (e.g. `/feed/?s={query_plus}`) to the
  /// host/origin of [rawSiteOrTemplate]. Returns `null` if the URL is invalid.
  static String? applyPresetToSite(String rawSiteOrTemplate, String pathSuffix) {
    var clean = rawSiteOrTemplate.trim();
    if (clean.isEmpty) return null;
    if (_explicitSchemeRe.hasMatch(clean)) {
      if (!clean.startsWith('http://') && !clean.startsWith('https://')) return null;
    } else {
      clean = 'https://$clean';
    }
    final sanitizedForParse = clean
        .replaceAll('{query_plus}', 'test')
        .replaceAll('{query_dash}', 'test')
        .replaceAll('{query}', 'test');
    final uri = Uri.tryParse(sanitizedForParse);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    final origin = '${uri.scheme}://${uri.authority}';
    final normSuffix = pathSuffix.startsWith('/') ? pathSuffix : '/$pathSuffix';
    return '$origin$normSuffix';
  }

  /// Generates candidate keyword RSS templates for a site URL or partial template.
  static List<String> buildCandidateFeedTemplates(
    String rawInput, {
    bool includeAllPresets = false,
  }) {
    var clean = rawInput.trim();
    if (clean.isEmpty) return const [];
    if (_explicitSchemeRe.hasMatch(clean)) {
      if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
        return const [];
      }
    } else {
      clean = 'https://$clean';
    }

    final candidates = <String>[];
    final seen = <String>{};
    void addCand(String t) {
      if (seen.add(t.toLowerCase())) candidates.add(t);
    }

    final hasPlaceholder = clean.contains('{query}') ||
        clean.contains('{query_plus}') ||
        clean.contains('{query_dash}');

    if (hasPlaceholder) {
      addCand(clean);
      if (!includeAllPresets) return candidates;
    }

    final sanitizedForParse = clean
        .replaceAll('{query_plus}', 'test')
        .replaceAll('{query_dash}', 'test')
        .replaceAll('{query}', 'test');
    final uri = Uri.tryParse(sanitizedForParse);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return candidates;
    }

    // If the user pasted a concrete search RSS URL like `https://site/feed/?s=dune`, templatize it!
    const searchParams = {'s', 'q', 'search', 'query', 'k', 'keyword'};
    if (!hasPlaceholder && uri.queryParameters.isNotEmpty) {
      for (final entry in uri.queryParameters.entries) {
        if (searchParams.contains(entry.key.toLowerCase())) {
          final baseNoQ = uri.replace(queryParameters: {}).toString().replaceAll(RegExp(r'\?$'), '');
          final parts = <String>[
            for (final e in uri.queryParameters.entries)
              if (e.key != entry.key)
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
            '${Uri.encodeQueryComponent(entry.key)}={query_plus}',
          ];
          addCand('$baseNoQ?${parts.join('&')}');
        }
      }
    }

    final lowPath = uri.path.toLowerCase();
    if (!hasPlaceholder &&
        (lowPath.contains('feed') || lowPath.contains('rss') || lowPath.endsWith('.xml'))) {
      final noTrail = clean.replaceAll(RegExp(r'[?&]$'), '');
      final sep = noTrail.contains('?') ? '&' : '?';
      addCand('$noTrail${sep}s={query_plus}');
      addCand('$noTrail${sep}q={query_plus}');
    }

    final origin = '${uri.scheme}://${uri.authority}';
    for (final preset in rssSearchPresets) {
      addCand('$origin${preset.pathSuffix}');
    }

    return candidates;
  }

  /// Tests multiple RSS search URL formats (e.g. `/feed/?s={query_plus}`,
  /// `/?feed=rss2&s={query_plus}`, `/rss?q={query_plus}`, etc.) on the same site
  /// in parallel and returns a per-format diagnostic list sorted with working
  /// feeds first.
  Future<List<RssProbeAttempt>> testMultipleRssFormats({
    required String rawSiteOrTemplate,
    String siteName = '',
    String testQuery = 'ubuntu',
    List<String>? customTemplates,
    HttpPageFetcher? pageFetcher,
  }) async {
    final cleanQuery = testQuery.trim().isNotEmpty ? testQuery.trim() : 'ubuntu';
    final templates = (customTemplates != null && customTemplates.isNotEmpty)
        ? customTemplates
        : buildCandidateFeedTemplates(rawSiteOrTemplate, includeAllPresets: true);
    if (templates.isEmpty) return const [];

    final fetcher = pageFetcher ?? _defaultPageFetcher;

    final attempts = await Future.wait(
      templates.map((template) async {
        final uri = buildSearchUri(template, cleanQuery);
        if (uri == null) {
          return RssProbeAttempt(
            template: template,
            testedUri: Uri.parse('about:blank'),
            error: 'Invalid URL',
          );
        }

        HttpPageResponse resp;
        try {
          resp = await fetcher(uri);
        } catch (e) {
          return RssProbeAttempt(
            template: template,
            testedUri: uri,
            error: '$e',
          );
        }

        if (resp.statusCode == 403 || resp.statusCode == 503) {
          return RssProbeAttempt(
            template: template,
            testedUri: uri,
            httpStatus: resp.statusCode,
            error: 'HTTP ${resp.statusCode} (blocked / anti-bot)',
          );
        }
        if (resp.statusCode >= 400) {
          return RssProbeAttempt(
            template: template,
            testedUri: uri,
            httpStatus: resp.statusCode,
            error: 'HTTP ${resp.statusCode}',
          );
        }

        if (!_looksLikeRssOrAtom(resp.body, resp.contentType)) {
          return RssProbeAttempt(
            template: template,
            testedUri: uri,
            httpStatus: resp.statusCode,
            error: 'Not RSS/Atom XML',
          );
        }

        final effectiveName = siteName.trim().isNotEmpty
            ? siteName.trim()
            : (_extractFeedTitle(resp.body) ?? _humanizeHost(uri.host));
        final isStaticFeed = !template.contains('{query}') &&
            !template.contains('{query_plus}') &&
            !template.contains('{query_dash}');

        final parsed = await parseRssFeed(
          siteName: effectiveName,
          feedUri: uri,
          xmlBody: resp.body,
          filterKeyword: isStaticFeed ? cleanQuery : null,
          articleFetcher: fetcher,
        );

        return RssProbeAttempt(
          template: template,
          testedUri: uri,
          httpStatus: resp.statusCode,
          isValidRss: true,
          rssItemCount: parsed.rssItemCount,
          torrentCount: parsed.results.length,
          detectedSiteName: effectiveName,
          previewTitles: parsed.results.take(2).map((r) => r.title).toList(),
        );
      }),
    );

    attempts.sort((a, b) {
      int score(RssProbeAttempt x) {
        if (x.isValidRss && x.torrentCount > 0) return 0;
        if (x.isValidRss && x.rssItemCount > 0) return 1;
        if (x.isValidRss) return 2;
        return 3;
      }

      final cmp = score(a).compareTo(score(b));
      if (cmp != 0) return cmp;
      if (a.torrentCount != b.torrentCount) return b.torrentCount.compareTo(a.torrentCount);
      return b.rssItemCount.compareTo(a.rssItemCount);
    });
    return attempts;
  }

  static const int _maxRssResponseBytes = 3 * 1024 * 1024;
  static const int _maxRedirects = 5;

  Future<HttpPageResponse> _defaultPageFetcher(Uri uri) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    var current = uri;
    final sw = Stopwatch()..start();

    Duration remaining() {
      final rem = _timeout - sw.elapsed;
      if (rem <= Duration.zero) {
        throw TimeoutException('RSS request timed out');
      }
      return rem;
    }

    try {
      for (var hop = 0; hop <= _maxRedirects; hop++) {
        final (ok, reason) = await SandboxWorker.isUrlSafeToFetch(current.toString());
        if (!ok) {
          throw Exception(reason.isNotEmpty ? reason : 'Blocked URL');
        }
        final req = await client.getUrl(current).timeout(remaining());
        req.followRedirects = false;
        _headers.forEach((k, v) => req.headers.set(k, v));

        final resp = await req.close().timeout(remaining());
        final remoteAddr = resp.connectionInfo?.remoteAddress;
        if (remoteAddr != null && SandboxWorker.isRestrictedIp(remoteAddr)) {
          await resp.drain<void>();
          throw Exception('Blocked redirect or DNS rebinding to private address');
        }

        if (resp.statusCode >= 300 &&
            resp.statusCode < 400 &&
            resp.headers.value(HttpHeaders.locationHeader) != null) {
          await resp.drain<void>();
          current = current.resolve(resp.headers.value(HttpHeaders.locationHeader)!);
          continue;
        }

        if (resp.contentLength > _maxRssResponseBytes) {
          await resp.drain<void>();
          throw Exception('RSS response too large (> 3 MB)');
        }

        final builder = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in resp.timeout(remaining())) {
          if (sw.elapsed > _timeout) {
            throw TimeoutException('RSS request timed out');
          }
          total += chunk.length;
          if (total > _maxRssResponseBytes) {
            throw Exception('RSS response too large (> 3 MB)');
          }
          builder.add(chunk);
        }

        final bytes = builder.toBytes();
        final body = utf8.decode(bytes, allowMalformed: true);
        return (
          statusCode: resp.statusCode,
          body: body,
          contentType: resp.headers.value(HttpHeaders.contentTypeHeader) ?? '',
        );
      }
      throw Exception('Too many HTTP redirects');
    } finally {
      client.close(force: true);
    }
  }

  Future<List<TorrentResult>> searchSite(
    CustomSiteConfig config,
    String query,
  ) async {
    final res = await testRssSite(
      rawUrlOrTemplate: config.searchUrlTemplate,
      siteName: config.name,
      testQuery: query,
      probeAlternatives: false,
    );
    if (res.error != null) {
      throw Exception(res.error);
    }
    return res.results;
  }

  /// Tests a site's RSS feed with [testQuery].
  ///
  /// When [probeAlternatives] is true and the user enters a bare website URL (e.g.
  /// `https://example.org`), automatically probes `/feed/?s={query}` and common RSS
  /// endpoints, validates XML, extracts results (falling back to article page lookup
  /// for magnets/torrents), and returns the working RSS URL template.
  Future<RssTestResult> testRssSite({
    required String rawUrlOrTemplate,
    String siteName = '',
    String testQuery = 'ubuntu',
    bool probeAlternatives = true,
    HttpPageFetcher? pageFetcher,
  }) async {
    final cleanQuery = testQuery.trim().isNotEmpty ? testQuery.trim() : 'ubuntu';
    final candidates = probeAlternatives
        ? buildCandidateFeedTemplates(rawUrlOrTemplate)
        : [rawUrlOrTemplate.trim()];

    if (candidates.isEmpty) {
      return const RssTestResult(
        results: [],
        error: 'Invalid URL (enter a site like https://example.org or https://example.org/feed/?s={query}).',
      );
    }

    final fetcher = pageFetcher ?? _defaultPageFetcher;
    int? lastStatus;
    String? lastError;
    RssTestResult? fallbackEmptyFeed;

    for (final template in candidates) {
      final uri = buildSearchUri(template, cleanQuery);
      if (uri == null) continue;

      HttpPageResponse resp;
      try {
        resp = await fetcher(uri);
      } catch (e) {
        lastError = '$e';
        continue;
      }

      lastStatus = resp.statusCode;
      if (resp.statusCode == 403 || resp.statusCode == 503) {
        lastError = 'HTTP ${resp.statusCode} (site blocked or anti-bot protected).';
        // Respect anti-bot / Cloudflare blocks immediately on the host
        if (candidates.length == 1) {
          return RssTestResult(
            results: const [],
            httpStatus: resp.statusCode,
            error: lastError,
          );
        }
        continue;
      }
      if (resp.statusCode >= 400) {
        lastError = 'HTTP ${resp.statusCode}';
        continue;
      }

      if (!_looksLikeRssOrAtom(resp.body, resp.contentType)) {
        lastError = 'Not a valid RSS/Atom XML feed.';
        continue;
      }

      final effectiveName = siteName.trim().isNotEmpty
          ? siteName.trim()
          : (_extractFeedTitle(resp.body) ?? _humanizeHost(uri.host));

      final isStaticFeed = !template.contains('{query}') &&
          !template.contains('{query_plus}') &&
          !template.contains('{query_dash}');

      final parsed = await parseRssFeed(
        siteName: effectiveName,
        feedUri: uri,
        xmlBody: resp.body,
        filterKeyword: isStaticFeed ? cleanQuery : null,
        articleFetcher: fetcher,
      );

      // Valid RSS feed with items/results wins immediately.
      if (parsed.results.isNotEmpty || parsed.rssItemCount > 0 || !probeAlternatives) {
        return RssTestResult(
          results: parsed.results,
          resolvedFeedTemplate: template,
          detectedSiteName: effectiveName,
          rssItemCount: parsed.rssItemCount,
          httpStatus: resp.statusCode,
        );
      }

      // Valid RSS XML with 0 items on this keyword — remember as fallback
      // in case another candidate URL returns actual items.
      fallbackEmptyFeed ??= RssTestResult(
        results: parsed.results,
        resolvedFeedTemplate: template,
        detectedSiteName: effectiveName,
        rssItemCount: 0,
        httpStatus: resp.statusCode,
      );
    }

    if (fallbackEmptyFeed != null) {
      return fallbackEmptyFeed;
    }

    return RssTestResult(
      results: const [],
      httpStatus: lastStatus,
      error: lastError ?? 'No valid RSS feed found on this website.',
    );
  }

  /// Parses an RSS 2.0 or Atom XML feed and extracts torrent results.
  ///
  /// For any item whose XML does not directly contain a `magnet:`, `.torrent`, or
  /// 40-char info-hash, fetches its article `<link>` page (same host, pure HTTP)
  /// to locate the magnet or `.torrent` download link.
  Future<({List<TorrentResult> results, int rssItemCount})> parseRssFeed({
    required String siteName,
    required Uri feedUri,
    required String xmlBody,
    String? filterKeyword,
    HttpPageFetcher? articleFetcher,
  }) async {
    XmlDocument doc;
    try {
      doc = XmlDocument.parse(xmlBody.trim());
    } catch (_) {
      return (results: const <TorrentResult>[], rssItemCount: 0);
    }

    final rssItems = doc.findAllElements('item').toList();
    final atomEntries = rssItems.isEmpty ? doc.findAllElements('entry').toList() : const <XmlElement>[];
    final nodes = rssItems.isNotEmpty ? rssItems : atomEntries;
    if (nodes.isEmpty) {
      return (results: const <TorrentResult>[], rssItemCount: 0);
    }

    final keywordTokens = (filterKeyword ?? '')
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toList();

    final directResults = <TorrentResult>[];
    final pendingArticles = <({
      Uri articleUri,
      String title,
      int sizeBytes,
      int seeders,
      String? pubDate,
      String? thumbnailUrl,
    })>[];
    final seenKeys = <String>{};

    for (final node in nodes.take(50)) {
      final title = node.getElement('title')?.innerText.trim() ?? '';
      if (title.isEmpty) continue;

      if (keywordTokens.isNotEmpty) {
        final hay = '${title.toLowerCase()} ${node.innerText.toLowerCase()}';
        if (!keywordTokens.every((tok) => hay.contains(tok))) continue;
      }

      // Gather candidate links from <link>, <enclosure>, <guid>, <description>, <content:encoded>
      final linkEl = node.getElement('link');
      final linkText = (linkEl?.innerText.trim().isNotEmpty == true)
          ? linkEl!.innerText.trim()
          : (linkEl?.getAttribute('href')?.trim() ?? '');
      final enc = node.getElement('enclosure');
      final encUrl = enc?.getAttribute('url')?.trim();
      final encType = (enc?.getAttribute('type') ?? '').toLowerCase();
      final descr = node.getElement('description')?.innerText ??
          node.getElement('summary')?.innerText ??
          '';
      final contentEncoded = _firstXmlText(node, 'encoded') ?? node.getElement('content')?.innerText ?? '';
      final fullBlob = '$descr\n$contentEncoded\n${node.innerXml}';

      String? magnet;
      String? torrentUrl;

      for (final cand in [encUrl, linkText]) {
        if (cand == null || cand.isEmpty) continue;
        if (cand.startsWith('magnet:?') &&
            RegExp(r'^magnet:\?.*xt=urn:btih:([0-9a-fA-F]{40}|[A-Za-z2-7]{32})\b',
                    caseSensitive: false)
                .hasMatch(cand)) {
          magnet ??= cand;
        } else if (_looksLikeTorrentUrl(cand) || encType.contains('bittorrent')) {
          torrentUrl ??= _resolveUrl(feedUri, cand);
        }
      }

      // Check inline magnet or .torrent links inside description / content:encoded
      if (magnet == null) {
        final magM = RegExp(r'magnet:\?xt=urn:btih:[A-Za-z0-9]{32,40}[^"\x27\s<>]*')
            .firstMatch(fullBlob);
        if (magM != null) {
          magnet = magM.group(0)!.replaceAll('&amp;', '&');
        }
      }
      if (torrentUrl == null) {
        final torM = RegExp(r'''https?://[^"'\s<>]+\.torrent(?:\?[^"'\s<>]*)?''', caseSensitive: false)
            .firstMatch(fullBlob);
        if (torM != null) {
          torrentUrl = torM.group(0)!.replaceAll('&amp;', '&');
        }
      }

      final hash = _extractHash(magnet ?? '') ??
          _extractHash(torrentUrl ?? '') ??
          _firstXmlText(node, 'infoHash')?.toUpperCase() ??
          _extractHash(node.innerXml);
      final validHash = (hash != null && RegExp(r'^[0-9A-F]{40}$').hasMatch(hash)) ? hash : null;

      final sizeBytes = int.tryParse(enc?.getAttribute('length') ?? '') ??
          parseHumanSizeToBytes(_firstXmlText(node, 'size') ?? '');
      final effectiveSize = sizeBytes > 0 ? sizeBytes : parseHumanSizeToBytes(fullBlob);

      final seedStr = _firstXmlText(node, 'seeders') ??
          RegExp(r'seed(?:er)?s?\s*[:=]?\s*(\d+)', caseSensitive: false)
              .firstMatch(fullBlob)
              ?.group(1);
      final seeders = int.tryParse(seedStr ?? '0') ?? 0;

      final pubDate = node.getElement('pubDate')?.innerText.trim() ??
          node.getElement('published')?.innerText.trim() ??
          node.getElement('updated')?.innerText.trim();

      final thumbUrl = _extractImageFromXmlItem(feedUri, node, fullBlob);

      if (magnet != null || torrentUrl != null || validHash != null) {
        magnet ??= (validHash != null ? buildMagnet(validHash, title) : null);
        final key = (validHash ?? torrentUrl ?? magnet ?? title).toLowerCase();
        if (seenKeys.add(key)) {
          directResults.add(
            _buildResult(
              siteName: siteName,
              title: title,
              sizeBytes: effectiveSize,
              seeders: seeders,
              leechers: 0,
              infoHash: validHash,
              torrentUrl: torrentUrl,
              magnetUrl: magnet,
              thumbnailUrl: thumbUrl,
              publishedAt: pubDate,
            ),
          );
        }
      } else if (linkText.isNotEmpty) {
        final resolved = _resolveUrl(feedUri, linkText);
        final articleUri = resolved != null ? Uri.tryParse(resolved) : null;
        if (articleUri != null &&
            articleUri.host == feedUri.host &&
            pendingArticles.length < _maxArticleLookups) {
          pendingArticles.add((
            articleUri: articleUri,
            title: title,
            sizeBytes: effectiveSize,
            seeders: seeders,
            pubDate: pubDate,
            thumbnailUrl: thumbUrl,
          ));
        }
      }
    }

    // Automatically follow article pages (pure HTTP) for items missing direct magnet/torrent in XML
    if (pendingArticles.isNotEmpty) {
      final fetcher = articleFetcher ?? _defaultPageFetcher;
      final fetched = await Future.wait(
        pendingArticles.map((art) async {
          try {
            final resp = await fetcher(art.articleUri);
            if (resp.statusCode != 200 || resp.body.isEmpty) return null;
            return _extractFromArticleHtml(
              siteName: siteName,
              articleUri: art.articleUri,
              title: art.title,
              fallbackSize: art.sizeBytes,
              fallbackSeeders: art.seeders,
              fallbackDate: art.pubDate,
              fallbackThumb: art.thumbnailUrl,
              htmlBody: resp.body,
            );
          } catch (_) {
            return null;
          }
        }),
      );

      for (final item in fetched.whereType<TorrentResult>()) {
        final key = (item.infoHash ?? item.torrentUrl ?? item.magnetUrl ?? item.title).toLowerCase();
        if (seenKeys.add(key)) {
          directResults.add(item);
        }
      }
    }

    return (results: directResults, rssItemCount: nodes.length);
  }

  TorrentResult? _extractFromArticleHtml({
    required String siteName,
    required Uri articleUri,
    required String title,
    required int fallbackSize,
    required int fallbackSeeders,
    String? fallbackDate,
    String? fallbackThumb,
    required String htmlBody,
  }) {
    final doc = html_parser.parse(htmlBody);
    String? magnet;
    String? torrentUrl;

    for (final a in doc.querySelectorAll('a[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (magnet == null && href.startsWith('magnet:?')) {
        magnet = href;
      } else if (torrentUrl == null && _looksLikeTorrentUrl(href)) {
        torrentUrl = _resolveUrl(articleUri, href);
      }
    }

    if (magnet == null) {
      final magM = RegExp(r'magnet:\?xt=urn:btih:[A-Za-z0-9]{32,40}[^"\x27\s<>]*')
          .firstMatch(htmlBody);
      if (magM != null) {
        magnet = magM.group(0)!.replaceAll('&amp;', '&');
      }
    }

    final hash = _extractHash(magnet ?? '') ?? _extractHash(torrentUrl ?? '');
    if (magnet == null && torrentUrl == null && hash == null) return null;
    magnet ??= (hash != null ? buildMagnet(hash, title) : null);

    final sizeBytes = fallbackSize > 0
        ? fallbackSize
        : parseHumanSizeToBytes(doc.body?.text ?? '');

    String? thumbUrl = fallbackThumb;
    if (thumbUrl == null) {
      final ogImg = doc.querySelector('meta[property="og:image"]')?.attributes['content']?.trim();
      final ogUri = ogImg != null ? Uri.tryParse(ogImg) : null;
      if (ogUri != null &&
          ogUri.scheme == 'https' &&
          ogUri.host.isNotEmpty &&
          ogUri.host.toLowerCase() != 'localhost' &&
          !ogUri.host.toLowerCase().endsWith('.local')) {
        thumbUrl = ogImg;
      }
    }

    return _buildResult(
      siteName: siteName,
      title: title,
      sizeBytes: sizeBytes,
      seeders: fallbackSeeders,
      leechers: 0,
      infoHash: hash,
      torrentUrl: torrentUrl,
      magnetUrl: magnet,
      thumbnailUrl: thumbUrl,
      publishedAt: fallbackDate,
    );
  }

  TorrentResult _buildResult({
    required String siteName,
    required String title,
    required int sizeBytes,
    required int seeders,
    required int leechers,
    String? infoHash,
    String? torrentUrl,
    String? magnetUrl,
    String? thumbnailUrl,
    String? publishedAt,
  }) {
    final (quality, tags) = ReleaseParser.parseQuality(title);
    final langs = ReleaseParser.detectLanguages(title);
    final (preStatus, preWarn) = ReleaseParser.preScanTitle(title, sizeBytes, seeders);
    final uid = (infoHash ?? torrentUrl ?? title).hashCode.abs();

    return TorrentResult(
      id: 'rss-${siteName.hashCode.abs()}-$uid',
      title: title,
      quality: quality,
      qualityTags: tags,
      sizeBytes: sizeBytes,
      sizeHuman: ReleaseParser.formatSize(sizeBytes),
      seeders: seeders,
      leechers: leechers,
      detectedLanguages: langs,
      languageMatch: true,
      indexer: siteName,
      infoHash: infoHash,
      torrentUrl: torrentUrl,
      magnetUrl: magnetUrl,
      thumbnailUrl: thumbnailUrl,
      preScanStatus: preStatus,
      preScanWarnings: preWarn,
      publishedAt: publishedAt,
    );
  }

  static bool _looksLikeRssOrAtom(String body, String contentType) {
    final trimmed = body.trimLeft();
    if (trimmed.isEmpty) return false;
    final lowStart = trimmed.substring(0, trimmed.length > 400 ? 400 : trimmed.length).toLowerCase();
    final ct = contentType.toLowerCase();
    if (lowStart.contains('<rss') || lowStart.contains('<feed') || lowStart.contains('<rdf:rdf')) {
      return true;
    }
    return (ct.contains('xml') || ct.contains('rss') || ct.contains('atom')) &&
        (lowStart.contains('<channel') || lowStart.contains('<item') || lowStart.contains('<entry'));
  }

  static String? _extractFeedTitle(String xmlBody) {
    try {
      final doc = XmlDocument.parse(xmlBody.trim());
      final raw = doc.findAllElements('channel').firstOrNull?.getElement('title')?.innerText.trim() ??
          doc.findAllElements('feed').firstOrNull?.getElement('title')?.innerText.trim() ??
          '';
      if (raw.isEmpty) return null;
      final clean = raw.split(RegExp(r'\s*[-|–—»:]\s*')).first.trim();
      return (clean.length >= 2 && clean.length <= 28) ? clean : null;
    } catch (_) {
      return null;
    }
  }

  static String? _extractImageFromXmlItem(Uri feedUri, XmlElement node, String htmlBlob) {
    final enc = node.getElement('enclosure');
    if (enc != null && (enc.getAttribute('type') ?? '').toLowerCase().startsWith('image/')) {
      final u = _resolveUrl(feedUri, enc.getAttribute('url') ?? '');
      if (u != null) return u;
    }
    for (final tag in ['thumbnail', 'content']) {
      for (final el in node.findElements(tag, namespace: '*')) {
        final url = el.getAttribute('url')?.trim() ?? '';
        final medium = (el.getAttribute('medium') ?? '').toLowerCase();
        final type = (el.getAttribute('type') ?? '').toLowerCase();
        if (url.isNotEmpty &&
            (tag == 'thumbnail' ||
                medium == 'image' ||
                type.startsWith('image/') ||
                RegExp(r'\.(jpe?g|png|webp)(\?|$)', caseSensitive: false).hasMatch(url))) {
          final resolved = _resolveUrl(feedUri, url);
          if (resolved != null) return resolved;
        }
      }
    }
    final imgM = RegExp(r'''<img[^>]+src=["']([^"']+)["']''', caseSensitive: false).firstMatch(htmlBlob);
    if (imgM != null) {
      final raw = imgM.group(1)!.trim();
      if (!raw.startsWith('data:') && !raw.toLowerCase().endsWith('.svg')) {
        return _resolveUrl(feedUri, raw);
      }
    }
    return null;
  }

  static String? _firstXmlText(XmlElement item, String tagName) {
    final matches = item.findElements(tagName, namespace: '*');
    if (matches.isEmpty) return null;
    final text = matches.first.innerText.trim();
    return text.isEmpty ? null : text;
  }

  static String _humanizeHost(String host) {
    final clean = host.replaceFirst(RegExp(r'^www\.'), '').split('.').first;
    if (clean.isEmpty) return 'RSS';
    return clean[0].toUpperCase() + clean.substring(1);
  }

  static bool _looksLikeTorrentUrl(String href) {
    final low = href.toLowerCase();
    return low.endsWith('.torrent') ||
        low.contains('.torrent?') ||
        (low.contains('/download/') && low.contains('torrent'));
  }

  static String? _resolveUrl(Uri base, String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final resolved = base.resolve(trimmed);
      if (resolved.scheme == 'http' || resolved.scheme == 'https') {
        return resolved.toString();
      }
    } catch (_) {
      // ignore
    }
    return null;
  }

  static String? _extractHash(String text) {
    final btih = RegExp(r'btih:([0-9a-fA-F]{40})').firstMatch(text);
    if (btih != null) return btih.group(1)!.toUpperCase();
    final hex = RegExp(r'(?<![0-9a-fA-F])([0-9a-fA-F]{40})(?![0-9a-fA-F])').firstMatch(text);
    return hex?.group(1)?.toUpperCase();
  }

  static int parseHumanSizeToBytes(String raw) {
    final m = RegExp(
      r'([\d.,]+)\s*(TB|To|TiB|GB|Go|GiB|MB|Mo|MiB|KB|Ko|KiB)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (m == null) return 0;
    final numVal = double.tryParse(m.group(1)!.replaceAll(',', '.')) ?? 0;
    final unit = m.group(2)!.toLowerCase();
    if (unit.startsWith('t')) return (numVal * 1024 * 1024 * 1024 * 1024).round();
    if (unit.startsWith('g')) return (numVal * 1024 * 1024 * 1024).round();
    if (unit.startsWith('m')) return (numVal * 1024 * 1024).round();
    if (unit.startsWith('k')) return (numVal * 1024).round();
    return numVal.round();
  }
}
