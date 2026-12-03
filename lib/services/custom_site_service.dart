import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/models/torrent_result.dart';
import 'package:safetorrent/services/release_parser.dart';
import 'package:xml/xml.dart';

typedef HttpPageResponse = ({int statusCode, String body, String contentType});
typedef HttpPageFetcher = Future<HttpPageResponse> Function(Uri uri);

class CustomSiteTestResult {
  const CustomSiteTestResult({
    required this.results,
    this.httpStatus,
    this.pagesFetched = 0,
    this.nextPageDetected = false,
    this.error,
  });

  final List<TorrentResult> results;
  final int? httpStatus;
  final int pagesFetched;
  final bool nextPageDetected;
  final String? error;
}

class SiteAnalysisResult {
  const SiteAnalysisResult({
    this.suggestedConfig,
    this.detectedFormat = '',
    this.previewTitles = const [],
    this.sampleCount = 0,
    this.hasPagination = false,
    this.usedTwoStep = false,
    this.error,
  });

  final CustomSiteConfig? suggestedConfig;
  final String detectedFormat;
  final List<String> previewTitles;
  final int sampleCount;
  final bool hasPagination;
  final bool usedTwoStep;
  final String? error;
}

/// Pure-HTTP generic torrent search extractor & site analyzer for user-configured websites.
///
/// Works like Cardigann / qBittorrent search plugins without executing any
/// browser engine or JavaScript:
/// - Auto-analyzes a website's `<form>` search bar, RSS/JSON endpoints, magnet/detail links,
///   and multi-page pagination
/// - Supports `{query}`, `{query_plus}`, `{query_dash}`, `{page}`, `{page0}` placeholders
/// - Supports multi-page crawling (1–5 pages) via `{page}` OR auto-detected "Next page" link
/// - Auto-detects RSS/Atom XML, JSON APIs, and standard HTML result lists/tables
/// - Supports optional CSS selectors (`row`, `title`, `link`, `size`, `seeders`, `nextPage`)
/// - Supports optional 2-step extraction (`followDetailPages`) for sites where
///   magnet or `.torrent` links are only present on the detail page.
/// - Respects anti-bot / CAPTCHA pages (never attempts to bypass them).
class CustomSiteService {
  static const Duration _timeout = Duration(seconds: 12);
  static const int _maxDetailPages = 8;
  static const int _maxAllowedPages = 5;
  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'text/html,application/xhtml+xml,application/xml,application/json;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9,fr;q=0.8',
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

  /// Expands `{query}`, `{query_plus}`, `{query_dash}`, `{page}`, `{page0}` in [template].
  /// If no query placeholder is present, appends `?q=<encoded>` (or `&q=<encoded>`).
  static Uri? buildSearchUri(String template, String query, {int page = 1}) {
    final cleanTemplate = template.trim();
    final cleanQuery = query.trim();
    if (cleanTemplate.isEmpty || cleanQuery.isEmpty) return null;

    final safePage = page < 1 ? 1 : page;
    final encoded = Uri.encodeComponent(cleanQuery);
    final plus = Uri.encodeQueryComponent(cleanQuery);
    final dash = Uri.encodeComponent(cleanQuery.replaceAll(RegExp(r'\s+'), '-'));

    String built = cleanTemplate
        .replaceAll('{page}', '$safePage')
        .replaceAll('{page0}', '${safePage - 1}');

    if (built.contains('{query}') ||
        built.contains('{query_plus}') ||
        built.contains('{query_dash}')) {
      built = built
          .replaceAll('{query}', encoded)
          .replaceAll('{query_plus}', plus)
          .replaceAll('{query_dash}', dash);
    } else {
      final sep = built.contains('?') ? '&' : '?';
      built = '$built${sep}q=$plus';
    }

    final uri = Uri.tryParse(built);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    return uri;
  }

  static bool hasPagePlaceholder(String template) =>
      template.contains('{page}') || template.contains('{page0}');

  Future<HttpPageResponse> _defaultPageFetcher(Uri uri) async {
    final resp = await http.get(uri, headers: _headers).timeout(_timeout);
    return (
      statusCode: resp.statusCode,
      body: resp.body,
      contentType: resp.headers['content-type'] ?? '',
    );
  }

  Future<List<TorrentResult>> searchSite(
    CustomSiteConfig config,
    String query,
  ) async {
    final res = await testSite(config, testQuery: query);
    if (res.error != null) {
      throw Exception(res.error);
    }
    return res.results;
  }

  /// Executes a 1-to-N page search on [config] and returns results + pagination metadata.
  /// Accepts optional [pageFetcher] / [detailFetcher] overrides for offline unit tests.
  Future<CustomSiteTestResult> testSite(
    CustomSiteConfig config, {
    String testQuery = 'ubuntu',
    HttpPageFetcher? pageFetcher,
    Future<String?> Function(Uri detailUri)? detailFetcher,
  }) async {
    final firstUri = buildSearchUri(config.searchUrlTemplate, testQuery, page: 1);
    if (firstUri == null) {
      return const CustomSiteTestResult(
        results: [],
        error: 'Invalid search URL template (must start with http:// or https://).',
      );
    }

    final fetcher = pageFetcher ?? _defaultPageFetcher;
    final maxPages = config.maxPages.clamp(1, _maxAllowedPages);
    final usesPageTemplate = hasPagePlaceholder(config.searchUrlTemplate);

    final allResults = <TorrentResult>[];
    final seenKeys = <String>{};
    final visitedPages = <String>{};

    Uri? currentUri = firstUri;
    int? firstStatus;
    var pagesFetched = 0;
    var nextPageDetected = usesPageTemplate;

    for (var page = 1; page <= maxPages && currentUri != null; page++) {
      if (!visitedPages.add(currentUri.toString())) break;

      HttpPageResponse resp;
      try {
        resp = await fetcher(currentUri);
      } catch (e) {
        if (page == 1) {
          return CustomSiteTestResult(results: const [], error: '$e');
        }
        break;
      }

      firstStatus ??= resp.statusCode;

      if (resp.statusCode == 403 || resp.statusCode == 503) {
        if (page == 1) {
          return CustomSiteTestResult(
            results: const [],
            httpStatus: resp.statusCode,
            error: 'HTTP ${resp.statusCode} (site blocked or anti-bot protected).',
          );
        }
        break;
      }
      if (resp.statusCode >= 400) {
        if (page == 1) {
          return CustomSiteTestResult(
            results: const [],
            httpStatus: resp.statusCode,
            error: 'HTTP ${resp.statusCode}',
          );
        }
        break;
      }

      pagesFetched++;
      final pageResults = await extractFromResponse(
        config: config,
        pageUri: currentUri,
        body: resp.body,
        contentType: resp.contentType,
        detailFetcher: detailFetcher,
      );

      var addedThisPage = 0;
      for (final item in pageResults) {
        final key = (item.infoHash ?? item.torrentUrl ?? item.title).toLowerCase();
        if (seenKeys.add(key)) {
          allResults.add(item);
          addedThisPage++;
        }
      }

      // Check for next page link on HTML responses
      Uri? nextUri;
      if (usesPageTemplate) {
        nextUri = buildSearchUri(config.searchUrlTemplate, testQuery, page: page + 1);
      } else {
        nextUri = findNextPageUri(
          config,
          currentUri,
          resp.body,
          currentPage: page,
        );
        if (nextUri != null) {
          nextPageDetected = true;
        }
      }

      if (page > 1 && addedThisPage == 0) break;
      currentUri = nextUri;
    }

    return CustomSiteTestResult(
      results: allResults,
      httpStatus: firstStatus,
      pagesFetched: pagesFetched,
      nextPageDetected: nextPageDetected,
    );
  }

  /// Automatically inspects a website URL (homepage or search URL) to discover:
  /// 1. Its search URL template (`{query}`),
  /// 2. Whether magnets / `.torrent` links are 1-step or require 2-step detail pages,
  /// 3. Whether multi-page pagination is available (`next` link or `{page}`).
  Future<SiteAnalysisResult> analyzeWebsite(
    String rawUrl, {
    String sampleQuery = 'ubuntu',
    String? preferredName,
    HttpPageFetcher? pageFetcher,
    Future<String?> Function(Uri detailUri)? detailFetcher,
  }) async {
    var normalized = rawUrl.trim();
    if (normalized.isEmpty) {
      return const SiteAnalysisResult(
        error: 'Enter a website URL (e.g. https://example.org).',
      );
    }
    if (!normalized.startsWith('http://') && !normalized.startsWith('https://')) {
      normalized = 'https://$normalized';
    }

    final fetcher = pageFetcher ?? _defaultPageFetcher;
    final cleanSample = sampleQuery.trim().isNotEmpty ? sampleQuery.trim() : 'ubuntu';
    String searchTemplate;
    String detectedName = (preferredName ?? '').trim();

    if (normalized.contains('{query}') ||
        normalized.contains('{query_plus}') ||
        normalized.contains('{query_dash}')) {
      final probeUri = buildSearchUri(normalized, cleanSample, page: 1);
      if (probeUri == null) {
        return const SiteAnalysisResult(
          error: 'Invalid URL format (must be http:// or https://).',
        );
      }
      searchTemplate = normalized;
      if (detectedName.isEmpty) {
        detectedName = _humanizeHost(probeUri.host);
      }
    } else {
      final homeUri = Uri.tryParse(normalized);
      if (homeUri == null ||
          (homeUri.scheme != 'http' && homeUri.scheme != 'https') ||
          homeUri.host.isEmpty) {
        return const SiteAnalysisResult(
          error: 'Invalid URL format (must be http:// or https://).',
        );
      }

      HttpPageResponse homeResp;
      try {
        homeResp = await fetcher(homeUri);
      } catch (e) {
        return SiteAnalysisResult(error: '$e');
      }

      if (homeResp.statusCode == 403 || homeResp.statusCode == 503) {
        return SiteAnalysisResult(
          error: 'HTTP ${homeResp.statusCode} (site blocked or anti-bot protected).',
        );
      }
      if (homeResp.statusCode >= 400) {
        return SiteAnalysisResult(error: 'HTTP ${homeResp.statusCode}');
      }

      final discovered = discoverSearchTemplateFromHtml(homeUri, homeResp.body);
      searchTemplate = discovered.template;
      if (detectedName.isEmpty) {
        detectedName = discovered.siteName.isNotEmpty
            ? discovered.siteName
            : _humanizeHost(homeUri.host);
      }
    }

    // Step 2: Test the discovered template (1-step first)
    var candidate = CustomSiteConfig(
      id: 'cs_${DateTime.now().microsecondsSinceEpoch}',
      name: detectedName,
      searchUrlTemplate: searchTemplate,
      followDetailPages: false,
      maxPages: 1,
    );

    final firstUri = buildSearchUri(searchTemplate, cleanSample, page: 1);
    if (firstUri == null) {
      return const SiteAnalysisResult(error: 'Could not build a valid search URL.');
    }

    HttpPageResponse searchResp;
    try {
      searchResp = await fetcher(firstUri);
    } catch (e) {
      return SiteAnalysisResult(
        suggestedConfig: candidate,
        error: '$e',
      );
    }

    if (searchResp.statusCode == 403 || searchResp.statusCode == 503) {
      return SiteAnalysisResult(
        suggestedConfig: candidate,
        error: 'HTTP ${searchResp.statusCode} (site blocked or anti-bot protected).',
      );
    }
    if (searchResp.statusCode >= 400) {
      return SiteAnalysisResult(
        suggestedConfig: candidate,
        error: 'HTTP ${searchResp.statusCode}',
      );
    }

    final format = _detectResponseFormat(searchResp.body, searchResp.contentType);
    final hasPagination = hasPagePlaceholder(searchTemplate) ||
        (format == 'HTML' &&
            findNextPageUri(candidate, firstUri, searchResp.body, currentPage: 1) != null);

    // 1-step extraction attempt
    var extracted = await extractFromResponse(
      config: candidate,
      pageUri: firstUri,
      body: searchResp.body,
      contentType: searchResp.contentType,
      detailFetcher: detailFetcher,
    );

    var usedTwoStep = false;
    if (extracted.isEmpty && format == 'HTML') {
      final twoStepConfig = candidate.copyWith(followDetailPages: true);
      final twoStepResults = await extractFromResponse(
        config: twoStepConfig,
        pageUri: firstUri,
        body: searchResp.body,
        contentType: searchResp.contentType,
        detailFetcher: detailFetcher,
      );
      if (twoStepResults.isNotEmpty) {
        extracted = twoStepResults;
        candidate = twoStepConfig;
        usedTwoStep = true;
      }
    }

    if (hasPagination) {
      candidate = candidate.copyWith(maxPages: 3);
    }

    return SiteAnalysisResult(
      suggestedConfig: candidate,
      detectedFormat: format,
      sampleCount: extracted.length,
      previewTitles: extracted
          .take(3)
          .map((r) => '• ${r.title} (${r.sizeHuman}, ▲${r.seeders})')
          .toList(),
      hasPagination: hasPagination,
      usedTwoStep: usedTwoStep,
    );
  }

  /// Pure HTML analyzer that discovers a site's search URL template from `<form>` tags,
  /// existing query parameters, or RSS search links.
  static ({String siteName, String template}) discoverSearchTemplateFromHtml(
    Uri pageUri,
    String htmlBody,
  ) {
    final doc = html_parser.parse(htmlBody);
    final rawTitle = doc.querySelector('title')?.text.trim() ?? '';
    final cleanTitle = rawTitle
        .split(RegExp(r'\s*[-|–—:]\s*'))
        .first
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final siteName = (cleanTitle.length >= 2 && cleanTitle.length <= 28)
        ? cleanTitle
        : _humanizeHost(pageUri.host);

    // 1. If the user already pasted a search URL with a known search param, templatize it!
    const knownParams = {
      'q',
      's',
      'search',
      'query',
      'keyword',
      'keywords',
      'k',
      'term',
      'text',
      'find',
      'word',
    };
    if (pageUri.queryParameters.isNotEmpty) {
      for (final entry in pageUri.queryParameters.entries) {
        if (knownParams.contains(entry.key.toLowerCase())) {
          final rebuilt = _buildTemplateFromAction(
            baseUri: pageUri,
            action: pageUri.path.isEmpty ? '/' : pageUri.path,
            queryParamName: entry.key,
            extraParams: Map.fromEntries(
              pageUri.queryParameters.entries.where((e) => e.key != entry.key),
            ),
          );
          return (siteName: siteName, template: rebuilt);
        }
      }
    }

    // 2. Inspect <form> elements (prefer GET forms with search input)
    String? bestTemplate;
    var bestScore = -1;

    for (final form in doc.querySelectorAll('form')) {
      final method = (form.attributes['method'] ?? 'get').trim().toLowerCase();
      if (method == 'post') continue;

      final action = (form.attributes['action'] ?? '').trim();
      final inputs = form.querySelectorAll('input');

      dom.Element? queryInput;
      var score = 0;

      for (final input in inputs) {
        final type = (input.attributes['type'] ?? 'text').trim().toLowerCase();
        if (type != 'text' && type != 'search' && type.isNotEmpty) continue;
        final name = (input.attributes['name'] ?? '').trim();
        if (name.isEmpty) continue;

        final lowName = name.toLowerCase();
        final placeholder = (input.attributes['placeholder'] ?? '').toLowerCase();
        final idAttr = (input.attributes['id'] ?? '').toLowerCase();
        final aria = (input.attributes['aria-label'] ?? '').toLowerCase();
        final hints = '$placeholder $idAttr $aria';

        var inputScore = 1;
        if (type == 'search') inputScore += 5;
        if (knownParams.contains(lowName)) inputScore += 6;
        if (RegExp(r'search|cherch|recherch|find|buscar|suche|zoek|cerca|torrent')
            .hasMatch(hints)) {
          inputScore += 4;
        }
        if (action.toLowerCase().contains('search') ||
            action.toLowerCase().contains('find') ||
            action.toLowerCase().contains('torrent')) {
          inputScore += 3;
        }

        if (inputScore > score) {
          score = inputScore;
          queryInput = input;
        }
      }

      if (queryInput != null && score > bestScore) {
        final qName = queryInput.attributes['name']!.trim();
        final extra = <String, String>{};
        for (final hidden in form.querySelectorAll('input[type="hidden"]')) {
          final hName = (hidden.attributes['name'] ?? '').trim();
          final hVal = (hidden.attributes['value'] ?? '').trim();
          if (hName.isNotEmpty && hName != qName && hVal.isNotEmpty) {
            extra[hName] = hVal;
          }
        }
        bestScore = score;
        bestTemplate = _buildTemplateFromAction(
          baseUri: pageUri,
          action: action,
          queryParamName: qName,
          extraParams: extra,
        );
      }
    }

    if (bestTemplate != null) {
      return (siteName: siteName, template: bestTemplate);
    }

    // 3. Fallback: RSS alternate link if it includes a search parameter
    for (final link in doc.querySelectorAll('link[rel="alternate"][href]')) {
      final type = (link.attributes['type'] ?? '').toLowerCase();
      final href = (link.attributes['href'] ?? '').trim();
      if (type.contains('rss') || type.contains('xml')) {
        final resolved = _resolveUrl(pageUri, href);
        if (resolved != null) {
          final sep = resolved.contains('?') ? '&' : '?';
          return (siteName: siteName, template: '$resolved${sep}q={query}');
        }
      }
    }

    // 4. Generic fallback on the site's origin
    final origin = '${pageUri.scheme}://${pageUri.authority}';
    return (siteName: siteName, template: '$origin/search?q={query}');
  }

  static String _buildTemplateFromAction({
    required Uri baseUri,
    required String action,
    required String queryParamName,
    Map<String, String> extraParams = const {},
  }) {
    final target = action.isEmpty ? baseUri : baseUri.resolve(action);
    final baseNoQuery = target.replace(queryParameters: {}).toString().replaceAll(RegExp(r'\?$'), '');

    final parts = <String>[];
    for (final e in target.queryParameters.entries) {
      if (e.key == queryParamName) continue;
      parts.add('${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}');
    }
    for (final e in extraParams.entries) {
      if (e.key == queryParamName || target.queryParameters.containsKey(e.key)) continue;
      parts.add('${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}');
    }
    parts.add('${Uri.encodeQueryComponent(queryParamName)}={query}');
    return '$baseNoQuery?${parts.join('&')}';
  }

  static String _humanizeHost(String host) {
    final clean = host.replaceFirst(RegExp(r'^www\.'), '').split('.').first;
    if (clean.isEmpty) return 'CustomSite';
    return clean[0].toUpperCase() + clean.substring(1);
  }

  static String _detectResponseFormat(String body, String contentType) {
    final trimmed = body.trimLeft();
    final ct = contentType.toLowerCase();
    if (ct.contains('json') || trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return 'JSON';
    }
    if (ct.contains('xml') ||
        trimmed.startsWith('<?xml') ||
        trimmed.startsWith('<rss') ||
        trimmed.startsWith('<feed')) {
      return 'RSS/XML';
    }
    return 'HTML';
  }

  /// Detects the "Next page" URL from a listing page for multi-page crawling.
  static Uri? findNextPageUri(
    CustomSiteConfig config,
    Uri pageUri,
    String htmlBody, {
    int currentPage = 1,
  }) {
    final trimmed = htmlBody.trimLeft();
    if (trimmed.isEmpty || trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return null;
    }

    final doc = html_parser.parse(htmlBody);
    final nextPageNum = currentPage + 1;

    Uri? validateCandidate(String? rawHref) {
      if (rawHref == null) return null;
      final resolvedStr = _resolveUrl(pageUri, rawHref);
      if (resolvedStr == null) return null;
      final uri = Uri.tryParse(resolvedStr);
      if (uri == null || uri.host != pageUri.host) return null;
      if (uri.toString() == pageUri.toString()) return null;
      return uri;
    }

    // 1. Explicit CSS selector provided by the user
    if (config.nextPageSelector.isNotEmpty) {
      final matches = _safeQueryAll(doc, config.nextPageSelector);
      for (final el in matches) {
        final cand = validateCandidate(el.attributes['href']);
        if (cand != null) return cand;
      }
      return null;
    }

    // 2. Standard semantic rel="next" (<link> or <a>)
    for (final el in doc.querySelectorAll('a[rel="next"], link[rel="next"]')) {
      final cand = validateCandidate(el.attributes['href']);
      if (cand != null) return cand;
    }

    // 3. Anchor with "next" / "suivant" class, aria-label, title, or label text
    final nextLabelRe = RegExp(
      r'^(next|suivant|siguiente|weiter|volgende|avanti|page\s*suivante|next\s*page)(\s*[>»›→])?$|^[»›→]$',
      caseSensitive: false,
    );
    final nextAttrRe = RegExp(r'\b(next|suivant|siguiente|weiter|volgende|avanti)\b', caseSensitive: false);

    for (final a in doc.querySelectorAll('a[href]')) {
      final cls = (a.attributes['class'] ?? '').toLowerCase();
      if (cls.contains('disabled') || cls.contains('prev')) continue;
      final aria = (a.attributes['aria-label'] ?? '').trim();
      final title = (a.attributes['title'] ?? '').trim();
      final text = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();

      if (nextLabelRe.hasMatch(text) ||
          nextAttrRe.hasMatch(cls) ||
          nextAttrRe.hasMatch(aria) ||
          nextAttrRe.hasMatch(title)) {
        final cand = validateCandidate(a.attributes['href']);
        if (cand != null) return cand;
      }
    }

    // 4. Numbered pagination link for `currentPage + 1` inside a pagination container
    for (final container
        in doc.querySelectorAll('nav, [class*="pag"], [id*="pag"], ul.pages, div.pages')) {
      for (final a in container.querySelectorAll('a[href]')) {
        final text = a.text.trim();
        if (text == '$nextPageNum') {
          final cand = validateCandidate(a.attributes['href']);
          if (cand != null) return cand;
        }
      }
    }

    // 5. Fallback: URL query param `page=<N>` or `p=<N>` matching `nextPageNum`
    for (final a in doc.querySelectorAll('a[href]')) {
      final cand = validateCandidate(a.attributes['href']);
      if (cand == null) continue;
      final pVal = cand.queryParameters['page'] ?? cand.queryParameters['p'];
      if (pVal == '$nextPageNum' && cand.path == pageUri.path) {
        return cand;
      }
    }

    return null;
  }

  /// Pure parser entry point (also directly unit-testable without network!).
  Future<List<TorrentResult>> extractFromResponse({
    required CustomSiteConfig config,
    required Uri pageUri,
    required String body,
    String contentType = '',
    Future<String?> Function(Uri detailUri)? detailFetcher,
  }) async {
    final trimmed = body.trimLeft();
    final ct = contentType.toLowerCase();

    // 1. JSON API response
    if (ct.contains('json') || trimmed.startsWith('{') || trimmed.startsWith('[')) {
      final fromJson = _extractFromJson(config, trimmed);
      if (fromJson.isNotEmpty) return fromJson;
    }

    // 2. RSS / Atom XML feed
    if (ct.contains('xml') ||
        trimmed.startsWith('<?xml') ||
        trimmed.startsWith('<rss') ||
        trimmed.startsWith('<feed')) {
      final fromXml = _extractFromXml(config, pageUri, trimmed);
      if (fromXml.isNotEmpty) return fromXml;
    }

    // 3. HTML search page (1-step direct extraction, with optional 2-step detail follow)
    final direct = extractFromHtml(config: config, pageUri: pageUri, htmlBody: body);
    if (direct.isNotEmpty || !config.followDetailPages) {
      return direct;
    }

    // 4. Optional 2-step extraction: follow candidate detail links from the listing page
    final detailLinks = _extractCandidateDetailLinks(config, pageUri, body);
    if (detailLinks.isEmpty) return const [];

    final fetcher = detailFetcher ?? _defaultFetchHtml;
    final fetched = await Future.wait(
      detailLinks.take(_maxDetailPages).map((entry) async {
        final html = await fetcher(entry.$1);
        if (html == null || html.isEmpty) return null;
        return _extractSingleDetailPage(
          config: config,
          detailUri: entry.$1,
          fallbackTitle: entry.$2,
          fallbackSize: entry.$3,
          fallbackSeeders: entry.$4,
          fallbackDate: entry.$5,
          htmlBody: html,
        );
      }),
    );

    final out = <TorrentResult>[];
    final seen = <String>{};
    for (final item in fetched.whereType<TorrentResult>()) {
      final key = (item.infoHash ?? item.torrentUrl ?? item.title).toLowerCase();
      if (seen.add(key)) out.add(item);
    }
    return out;
  }

  Future<String?> _defaultFetchHtml(Uri uri) async {
    try {
      final resp = await http.get(uri, headers: _headers).timeout(_timeout);
      if (resp.statusCode == 200) return resp.body;
    } catch (_) {
      // ignore individual detail page failure
    }
    return null;
  }

  /// Synchronous HTML 1-step extractor supporting both custom CSS selectors and
  /// smart zero-config extraction.
  List<TorrentResult> extractFromHtml({
    required CustomSiteConfig config,
    required Uri pageUri,
    required String htmlBody,
  }) {
    final doc = html_parser.parse(htmlBody);
    final out = <TorrentResult>[];
    final seen = <String>{};

    // Case A: User provided an explicit rowSelector (Cardigann style)
    if (config.rowSelector.isNotEmpty) {
      final rows = _safeQueryAll(doc, config.rowSelector);
      for (final row in rows.take(60)) {
        final item = _parseRowElement(config, pageUri, row);
        if (item == null) continue;
        final key = (item.infoHash ?? item.torrentUrl ?? item.title).toLowerCase();
        if (seen.add(key)) out.add(item);
      }
      if (out.isNotEmpty) return out;
    }

    // Case B: Smart Auto-Extraction around magnet: or .torrent links
    final linkNodes = doc.querySelectorAll('a[href]');
    for (final a in linkNodes) {
      final href = (a.attributes['href'] ?? '').trim();
      final isMagnet = href.startsWith('magnet:?');
      final isTorrent = _looksLikeTorrentUrl(href);
      if (!isMagnet && !isTorrent) continue;

      final container = _findRowContainer(a) ?? a.parent ?? a;
      final item = _parseRowElement(config, pageUri, container, forcedLinkHref: href);
      if (item == null) continue;
      final key = (item.infoHash ?? item.torrentUrl ?? item.title).toLowerCase();
      if (seen.add(key)) out.add(item);
      if (out.length >= 60) break;
    }

    return out;
  }

  TorrentResult? _parseRowElement(
    CustomSiteConfig config,
    Uri pageUri,
    dom.Element row, {
    String? forcedLinkHref,
  }) {
    String? magnet;
    String? torrentUrl;
    String? infoHash;

    if (forcedLinkHref != null) {
      if (forcedLinkHref.startsWith('magnet:?')) {
        magnet = forcedLinkHref;
      } else if (_looksLikeTorrentUrl(forcedLinkHref)) {
        torrentUrl = _resolveUrl(pageUri, forcedLinkHref);
      }
    }

    if (config.linkSelector.isNotEmpty) {
      final customLink = _safeQueryOne(row, config.linkSelector);
      final href = customLink?.attributes['href']?.trim() ?? '';
      if (href.startsWith('magnet:?')) {
        magnet ??= href;
      } else if (_looksLikeTorrentUrl(href)) {
        torrentUrl ??= _resolveUrl(pageUri, href);
      }
    }

    for (final a in row.querySelectorAll('a[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (magnet == null && href.startsWith('magnet:?')) {
        magnet = href;
      } else if (torrentUrl == null && _looksLikeTorrentUrl(href)) {
        torrentUrl = _resolveUrl(pageUri, href);
      }
      if (infoHash == null) {
        final h = _extractHash(href);
        if (h != null) infoHash = h;
      }
    }

    infoHash ??= _extractHash(magnet ?? '') ??
        _extractHash(torrentUrl ?? '') ??
        _extractHash(row.outerHtml);

    if (magnet == null && torrentUrl == null && infoHash == null) {
      return null;
    }

    // Extract title
    String title = '';
    if (config.titleSelector.isNotEmpty) {
      title = _safeQueryOne(row, config.titleSelector)?.text.trim() ?? '';
    }
    if (title.isEmpty) {
      title = _guessTitleFromRow(row, magnet);
    }
    if (title.isEmpty) return null;

    magnet ??= (infoHash != null ? buildMagnet(infoHash, title) : null);

    // Extract size
    var sizeBytes = 0;
    if (config.sizeSelector.isNotEmpty) {
      final szTxt = _safeQueryOne(row, config.sizeSelector)?.text.trim() ?? '';
      sizeBytes = parseHumanSizeToBytes(szTxt);
    }
    if (sizeBytes == 0) {
      sizeBytes = parseHumanSizeToBytes(row.text);
    }

    // Extract seeders
    var seeders = 0;
    if (config.seedersSelector.isNotEmpty) {
      final sTxt = _safeQueryOne(row, config.seedersSelector)?.text ?? '';
      seeders = int.tryParse(sTxt.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    } else {
      seeders = _guessSeedersFromRow(row);
    }

    final publishedAt = _guessDateFromRow(row);
    final thumbnailUrl = _guessImageFromRow(pageUri, row);

    return _buildResult(
      siteName: config.name,
      title: title,
      sizeBytes: sizeBytes,
      seeders: seeders,
      leechers: 0,
      infoHash: infoHash,
      torrentUrl: torrentUrl,
      magnetUrl: magnet,
      thumbnailUrl: thumbnailUrl,
      publishedAt: publishedAt,
    );
  }

  List<(Uri, String, int, int, String?)> _extractCandidateDetailLinks(
    CustomSiteConfig config,
    Uri pageUri,
    String htmlBody,
  ) {
    final doc = html_parser.parse(htmlBody);
    final out = <(Uri, String, int, int, String?)>[];
    final seen = <String>{};

    final rows = config.rowSelector.isNotEmpty
        ? _safeQueryAll(doc, config.rowSelector)
        : doc.querySelectorAll('tr, li, article');

    for (final row in rows) {
      dom.Element? linkEl;
      if (config.linkSelector.isNotEmpty) {
        linkEl = _safeQueryOne(row, config.linkSelector);
      } else {
        for (final a in row.querySelectorAll('a[href]')) {
          final href = (a.attributes['href'] ?? '').trim();
          final text = a.text.trim();
          if (text.length < 4) continue;
          if (href.startsWith('#') ||
              href.startsWith('javascript:') ||
              href.startsWith('mailto:')) {
            continue;
          }
          if (RegExp(r'/(torrent|torrents|t|details|view|download|info|file)/', caseSensitive: false)
                  .hasMatch(href) ||
              href.endsWith('.html')) {
            linkEl = a;
            break;
          }
        }
      }

      if (linkEl == null) continue;
      final resolvedStr = _resolveUrl(pageUri, linkEl.attributes['href'] ?? '');
      if (resolvedStr == null) continue;
      final resolvedUri = Uri.tryParse(resolvedStr);
      if (resolvedUri == null || resolvedUri.host != pageUri.host) continue;
      if (!seen.add(resolvedStr)) continue;

      final title = config.titleSelector.isNotEmpty
          ? (_safeQueryOne(row, config.titleSelector)?.text.trim() ?? linkEl.text.trim())
          : linkEl.text.trim();
      final sizeBytes = config.sizeSelector.isNotEmpty
          ? parseHumanSizeToBytes(_safeQueryOne(row, config.sizeSelector)?.text ?? '')
          : parseHumanSizeToBytes(row.text);
      final seeders = config.seedersSelector.isNotEmpty
          ? (int.tryParse(
                  (_safeQueryOne(row, config.seedersSelector)?.text ?? '')
                      .replaceAll(RegExp(r'[^0-9]'), ''),
                ) ??
                0)
          : _guessSeedersFromRow(row);
      final date = _guessDateFromRow(row);

      out.add((resolvedUri, title, sizeBytes, seeders, date));
      if (out.length >= _maxDetailPages) break;
    }

    return out;
  }

  TorrentResult? _extractSingleDetailPage({
    required CustomSiteConfig config,
    required Uri detailUri,
    required String fallbackTitle,
    required int fallbackSize,
    required int fallbackSeeders,
    String? fallbackDate,
    required String htmlBody,
  }) {
    final doc = html_parser.parse(htmlBody);
    String? magnet;
    String? torrentUrl;
    String? infoHash;

    for (final a in doc.querySelectorAll('a[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (magnet == null && href.startsWith('magnet:?')) {
        magnet = href;
      } else if (torrentUrl == null && _looksLikeTorrentUrl(href)) {
        torrentUrl = _resolveUrl(detailUri, href);
      }
    }

    if (magnet == null) {
      final magMatch = RegExp(r'magnet:\?xt=urn:btih:[A-Za-z0-9]{32,40}[^"\x27\s<>]*')
          .firstMatch(htmlBody);
      if (magMatch != null) magnet = magMatch.group(0);
    }

    infoHash = _extractHash(magnet ?? '') ?? _extractHash(torrentUrl ?? '');
    if (magnet == null && torrentUrl == null && infoHash == null) return null;

    var title = fallbackTitle.trim();
    if (title.isEmpty) {
      title = doc.querySelector('h1')?.text.trim() ??
          doc.querySelector('title')?.text.trim() ??
          _extractDnFromMagnet(magnet) ??
          'Torrent';
    }
    magnet ??= (infoHash != null ? buildMagnet(infoHash, title) : null);

    final sizeBytes = fallbackSize > 0 ? fallbackSize : parseHumanSizeToBytes(doc.body?.text ?? '');
    final detailDate = fallbackDate ??
        doc.querySelector('time')?.attributes['datetime']?.trim() ??
        doc.querySelector('time')?.text.trim();

    return _buildResult(
      siteName: config.name,
      title: title,
      sizeBytes: sizeBytes,
      seeders: fallbackSeeders,
      leechers: 0,
      infoHash: infoHash,
      torrentUrl: torrentUrl,
      magnetUrl: magnet,
      publishedAt: detailDate,
    );
  }

  List<TorrentResult> _extractFromXml(CustomSiteConfig config, Uri pageUri, String xmlBody) {
    final out = <TorrentResult>[];
    final seen = <String>{};
    try {
      final doc = XmlDocument.parse(xmlBody);
      for (final item in doc.findAllElements('item').take(50)) {
        final title = item.getElement('title')?.innerText.trim() ?? '';
        if (title.isEmpty) continue;
        final link = item.getElement('link')?.innerText.trim();
        final enc = item.getElement('enclosure');
        final encUrl = enc?.getAttribute('url')?.trim();
        final descr = item.getElement('description')?.innerText ?? '';

        String? magnet;
        String? torrentUrl;
        for (final cand in [link, encUrl]) {
          if (cand == null || cand.isEmpty) continue;
          if (cand.startsWith('magnet:?')) {
            magnet ??= cand;
          } else if (_looksLikeTorrentUrl(cand)) {
            torrentUrl ??= _resolveUrl(pageUri, cand);
          }
        }
        final hash = _extractHash(magnet ?? '') ??
            _extractHash(torrentUrl ?? '') ??
            _extractHash(item.innerXml);
        if (magnet == null && torrentUrl == null && hash == null) continue;
        magnet ??= (hash != null ? buildMagnet(hash, title) : null);

        final key = (hash ?? torrentUrl ?? title).toLowerCase();
        if (!seen.add(key)) continue;

        final sizeBytes = int.tryParse(enc?.getAttribute('length') ?? '0') ??
            parseHumanSizeToBytes(descr);
        final seedsM = RegExp(r'seed(?:er)?s?\s*[:=]?\s*(\d+)', caseSensitive: false).firstMatch(
          item.innerXml,
        );
        final seeders = int.tryParse(seedsM?.group(1) ?? '0') ?? 0;

        out.add(
          _buildResult(
            siteName: config.name,
            title: title,
            sizeBytes: sizeBytes,
            seeders: seeders,
            leechers: 0,
            infoHash: hash,
            torrentUrl: torrentUrl,
            magnetUrl: magnet,
            publishedAt: item.getElement('pubDate')?.innerText.trim() ??
                item.getElement('published')?.innerText.trim(),
          ),
        );
      }
    } catch (_) {
      return const [];
    }
    return out;
  }

  List<TorrentResult> _extractFromJson(CustomSiteConfig config, String jsonBody) {
    final out = <TorrentResult>[];
    final seen = <String>{};
    try {
      final decoded = jsonDecode(jsonBody);
      final List<dynamic> list;
      if (decoded is List) {
        list = decoded;
      } else if (decoded is Map<String, dynamic>) {
        list = (decoded['results'] ??
                decoded['hits'] ??
                decoded['torrents'] ??
                decoded['data'] ??
                decoded['items'] ??
                const []) as List<dynamic>;
      } else {
        return const [];
      }

      for (final raw in list.whereType<Map<String, dynamic>>().take(60)) {
        final title = (raw['title'] ?? raw['name'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final hash = (raw['info_hash'] ?? raw['infohash'] ?? raw['hash'] ?? '')
            .toString()
            .trim()
            .toUpperCase();
        final validHash = RegExp(r'^[0-9A-F]{40}$').hasMatch(hash) ? hash : null;
        var magnet = (raw['magnet'] ?? raw['magnetUrl'] ?? raw['magnet_url'])?.toString();
        if (magnet != null && !magnet.startsWith('magnet:?')) magnet = null;
        final link = (raw['torrent'] ?? raw['torrent_url'] ?? raw['link'])?.toString();
        final torrentUrl =
            (link != null && _looksLikeTorrentUrl(link) && link.startsWith('http')) ? link : null;

        if (magnet == null && torrentUrl == null && validHash == null) continue;
        magnet ??= (validHash != null ? buildMagnet(validHash, title) : null);

        final key = (validHash ?? torrentUrl ?? title).toLowerCase();
        if (!seen.add(key)) continue;

        final sizeBytes = (raw['size_bytes'] as num?)?.toInt() ??
            (raw['bytes'] as num?)?.toInt() ??
            (raw['size'] is num
                ? (raw['size'] as num).toInt()
                : parseHumanSizeToBytes(raw['size']?.toString() ?? ''));
        final seeders = int.tryParse((raw['seeders'] ?? raw['seeds'] ?? '0').toString()) ?? 0;
        final leechers =
            int.tryParse((raw['leechers'] ?? raw['peers'] ?? '0').toString()) ?? 0;
        final publishedAt = (raw['date'] ??
                raw['created_unix'] ??
                raw['added'] ??
                raw['uploaded'] ??
                raw['pubDate'] ??
                raw['publishedAt'])
            ?.toString();
        final rawImg = (raw['poster'] ??
                raw['image'] ??
                raw['thumbnail'] ??
                raw['cover'] ??
                raw['medium_cover_image'])
            ?.toString()
            .trim();
        final thumbnailUrl = (rawImg != null && rawImg.startsWith('http')) ? rawImg : null;

        out.add(
          _buildResult(
            siteName: config.name,
            title: title,
            sizeBytes: sizeBytes,
            seeders: seeders,
            leechers: leechers,
            infoHash: validHash,
            torrentUrl: torrentUrl,
            magnetUrl: magnet,
            thumbnailUrl: thumbnailUrl,
            publishedAt: publishedAt,
          ),
        );
      }
    } catch (_) {
      return const [];
    }
    return out;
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
      id: 'cs-${siteName.hashCode.abs()}-$uid',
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

  static dom.Element? _findRowContainer(dom.Element node) {
    dom.Element? cur = node.parent;
    for (var depth = 0; depth < 6 && cur != null; depth++) {
      final tag = cur.localName?.toLowerCase();
      if (tag == 'tr' || tag == 'li' || tag == 'article') return cur;
      if (tag == 'div' &&
          (cur.classes.any(
            (c) =>
                c.contains('result') ||
                c.contains('card') ||
                c.contains('item') ||
                c.contains('row') ||
                c.contains('torrent'),
          ))) {
        return cur;
      }
      cur = cur.parent;
    }
    return null;
  }

  static String _guessTitleFromRow(dom.Element row, String? magnet) {
    for (final h in row.querySelectorAll('h1, h2, h3, h4, h5')) {
      final t = h.text.trim();
      if (t.length >= 3) return t;
    }
    String best = '';
    for (final a in row.querySelectorAll('a')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (href.startsWith('magnet:?') || _looksLikeTorrentUrl(href)) continue;
      final t = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.length > best.length && t.length >= 3) {
        best = t;
      }
    }
    if (best.isNotEmpty) return best;

    return _extractDnFromMagnet(magnet) ?? '';
  }

  static int _guessSeedersFromRow(dom.Element row) {
    for (final el in row.querySelectorAll('[class*="seed"], [class*="green"]')) {
      final n = int.tryParse(el.text.replaceAll(RegExp(r'[^0-9]'), ''));
      if (n != null && n < 1000000) return n;
    }
    final cells = row.querySelectorAll('td');
    if (cells.length >= 4) {
      for (var i = cells.length - 1; i >= 2; i--) {
        final raw = cells[i].text.trim();
        if (RegExp(r'^\d{1,6}$').hasMatch(raw)) {
          return int.tryParse(raw) ?? 0;
        }
      }
    }
    return 0;
  }

  static String? _guessDateFromRow(dom.Element row) {
    final timeEl = row.querySelector('time');
    if (timeEl != null) {
      final dtAttr = (timeEl.attributes['datetime'] ?? '').trim();
      if (dtAttr.isNotEmpty && ReleaseParser.parsePublishedDate(dtAttr) != null) {
        return dtAttr;
      }
      final tText = timeEl.text.trim();
      if (tText.isNotEmpty && ReleaseParser.parsePublishedDate(tText) != null) {
        return tText;
      }
    }
    for (final cell in row.querySelectorAll('td, [class*="date"], [class*="time"], [class*="age"]')) {
      final txt = cell.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (txt.isEmpty || txt.length > 35) continue;
      if (RegExp(r'^\d+$').hasMatch(txt)) continue;
      if (RegExp(r'\b(TB|GB|MB|KB|To|Go|Mo|Ko|GiB|MiB)\b', caseSensitive: false).hasMatch(txt)) {
        continue;
      }
      if (RegExp(r'(\d{4}[-/]\d{1,2}[-/]\d{1,2}|[A-Za-z]{3}\s+\d{1,2},?\s+\d{4}|\d{1,2}\s+[A-Za-z]{3}\s+\d{4}|\b\d+\s*(?:d|day|days|h|hour|hours|w|week|weeks|mo|month|months|y|year|years)\b)',
              caseSensitive: false)
          .hasMatch(txt)) {
        if (ReleaseParser.parsePublishedDate(txt) != null) return txt;
      }
    }
    return null;
  }

  static String? _guessImageFromRow(Uri pageUri, dom.Element row) {
    for (final img in row.querySelectorAll('img')) {
      final raw = (img.attributes['data-src'] ??
              img.attributes['data-original'] ??
              img.attributes['src'] ??
              '')
          .trim();
      if (raw.isEmpty || raw.startsWith('data:')) continue;
      final low = raw.toLowerCase();
      if (low.contains('icon') ||
          low.contains('logo') ||
          low.contains('flag') ||
          low.contains('avatar') ||
          low.contains('magnet') ||
          low.endsWith('.svg')) {
        continue;
      }
      final resolved = _resolveUrl(pageUri, raw);
      if (resolved != null) return resolved;
    }
    return null;
  }

  static List<dom.Element> _safeQueryAll(dom.Document doc, String selector) {
    try {
      return doc.querySelectorAll(selector);
    } catch (_) {
      return const [];
    }
  }

  static dom.Element? _safeQueryOne(dom.Element root, String selector) {
    try {
      return root.querySelector(selector);
    } catch (_) {
      return null;
    }
  }

  static bool _looksLikeTorrentUrl(String href) {
    final low = href.toLowerCase();
    return low.endsWith('.torrent') ||
        low.contains('.torrent?') ||
        low.contains('/download/') && low.contains('torrent');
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

  static String? _extractDnFromMagnet(String? magnet) {
    if (magnet == null || magnet.isEmpty) return null;
    final uri = Uri.tryParse(magnet);
    final dn = uri?.queryParameters['dn']?.trim();
    return (dn != null && dn.isNotEmpty) ? dn : null;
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
