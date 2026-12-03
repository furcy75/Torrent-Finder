import 'dart:convert';

import 'package:http/http.dart' as http;

typedef CleanMediaQuery = ({String cleanTitle, int? year, bool isSeries});

/// Lightweight pure-HTTP thumbnail/poster resolver for torrent search results.
///
/// Cleans raw scene/torrent filenames (strips resolution, codec, language, release group),
/// deduplicates lookups in an in-memory cache, and queries fast public metadata APIs
/// (IMDb Suggest, TVMaze, iTunes Search) to attach the right cover art to each result.
class ThumbnailService {
  static const Duration _timeout = Duration(seconds: 5);
  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Accept': 'application/json',
  };

  final Map<String, String?> _cache = {};

  /// Extracts a clean searchable title, optional release year, and series flag
  /// from a raw torrent release name.
  static CleanMediaQuery extractCleanQuery(String rawTitle) {
    var text = rawTitle.trim();
    if (text.isEmpty) return (cleanTitle: '', year: null, isSeries: false);

    // Strip leading release group tags like "[SubsPlease] ", "(YTS) ", "www.site.com - "
    text = text.replaceFirst(RegExp(r'^(?:\[[^\]]+\]\s*|\([^)]+\)\s*)+'), '');
    text = text.replaceFirst(
      RegExp(r'^(?:www\.)?[a-z0-9-]+\.[a-z]{2,6}\s*[-–—:]\s*', caseSensitive: false),
      '',
    );

    // Detect series markers (S01E02, S01, 1x02, Season 2, Saison 3, Episode 12, " - 12 ")
    final isSeries = RegExp(
      r'\b(s\d{1,2}e\d{1,3}|s\d{1,2}|season\s*\d+|saison\s*\d+|\d{1,2}x\d{1,2}|ep\.?\s*\d+)\b',
      caseSensitive: false,
    ).hasMatch(text);

    // Normalize separators to spaces while preserving apostrophes and hyphens inside words
    text = text.replaceAll(RegExp(r'[._]+'), ' ');
    text = text.replaceAll(RegExp(r'[\[\](){}]'), ' ');

    // Find a release year (1920–2035) — ignore if it's the very first word (e.g. "1917", "2001")
    int? year;
    int? cutIndex;
    final yearMatches = RegExp(r'\b(19[2-9]\d|20[0-3]\d)\b').allMatches(text);
    for (final m in yearMatches) {
      if (m.start > 1) {
        year = int.tryParse(m.group(1)!);
        cutIndex = m.start;
        break;
      }
    }

    // Cut before season/episode or technical release markers
    final techMatch = RegExp(
      r'\b(s\d{1,2}e\d{1,3}|s\d{1,2}|season\s*\d+|saison\s*\d+|\d{1,2}x\d{1,2}|2160p|1080[pi]|720p|480p|576p|4k|uhd|web[\s-]?dl|web[\s-]?rip|bluray|blu[\s-]?ray|bdrip|brrip|hdrip|dvdrip|hdtv|remux|x264|x265|h\.?264|h\.?265|hevc|av1|xvid|divx|multi|truefrench|french|vff|vfq|vostfr|english|german|spanish|italian|dutch|complete|integrale|intégrale|hdlight|mhd|hdr|hdr10|atmos|dts|ac3|eac3|aac|flac|mp3|320kbps|epub|pdf|cbr|cbz|repack|proper|cam|hdcam|ts)\b',
      caseSensitive: false,
    ).firstMatch(text);

    if (techMatch != null && techMatch.start > 1) {
      if (cutIndex == null || techMatch.start < cutIndex) {
        cutIndex = techMatch.start;
      }
    }

    // Also strip trailing anime episode numbers like "Solo Leveling - 12"
    var clean = (cutIndex != null ? text.substring(0, cutIndex) : text).trim();
    clean = clean.replaceFirst(RegExp(r'\s*[-–—]\s*\d{1,4}\s*$'), '').trim();
    clean = clean.replaceFirst(RegExp(r'[-–—:,]+$'), '').trim();
    clean = clean.replaceAll(RegExp(r'\s+'), ' ');

    if (clean.length > 64) {
      clean = clean.substring(0, 64).trim();
    }
    return (cleanTitle: clean, year: year, isSeries: isSeries);
  }

  static String cacheKeyFor(CleanMediaQuery q) =>
      '${q.cleanTitle.toLowerCase()}|${q.year ?? ''}|${q.isSeries ? 's' : 'm'}';

  /// Returns a cached thumbnail URL immediately if already resolved.
  String? getCached(String torrentTitle) {
    final q = extractCleanQuery(torrentTitle);
    if (q.cleanTitle.length < 2) return null;
    return _cache[cacheKeyFor(q)];
  }

  /// Resolves a thumbnail/cover image URL for [torrentTitle] using fast public APIs.
  Future<String?> resolveForTitle(String torrentTitle) async {
    final q = extractCleanQuery(torrentTitle);
    if (q.cleanTitle.length < 2) return null;
    final key = cacheKeyFor(q);
    if (_cache.containsKey(key)) return _cache[key];

    String? url = await _lookupImdb(q);
    if (url == null && q.isSeries) {
      url = await _lookupTvMaze(q.cleanTitle);
    }
    url ??= await _lookupItunes(q);

    _cache[key] = url;
    return url;
  }

  /// Picks the best matching IMDb suggestion image from a decoded JSON payload.
  /// Pure static helper so it is directly unit-testable.
  static String? pickBestImdbImage(
    Map<String, dynamic> decoded, {
    required String cleanTitle,
    int? year,
    bool isSeries = false,
  }) {
    final items = (decoded['d'] as List? ?? const []).whereType<Map<String, dynamic>>();
    final targetLow = cleanTitle.toLowerCase();

    String? bestUrl;
    var bestScore = -1;

    for (final item in items) {
      final imgMap = item['i'];
      if (imgMap is! Map) continue;
      final rawUrl = (imgMap['imageUrl'] ?? '').toString().trim();
      if (!rawUrl.startsWith('http')) continue;

      final title = (item['l'] ?? '').toString().trim().toLowerCase();
      final itemYear = (item['y'] as num?)?.toInt();
      final kind = (item['qid'] ?? item['q'] ?? '').toString().toLowerCase();
      final isTv = kind.contains('tv') || kind.contains('series');

      var score = 10;
      if (title == targetLow) {
        score += 30;
      } else if (title.contains(targetLow) || targetLow.contains(title)) {
        score += 15;
      }
      if (year != null && itemYear != null) {
        final diff = (itemYear - year).abs();
        if (diff == 0) {
          score += 40;
        } else if (diff == 1) {
          score += 20;
        } else {
          score -= 15;
        }
      }
      if (isSeries == isTv) {
        score += 10;
      }

      if (score > bestScore) {
        bestScore = score;
        bestUrl = _shrinkAmazonImage(rawUrl);
      }
    }

    return bestUrl;
  }

  static String _shrinkAmazonImage(String url) {
    // Request a crisp lightweight 300px wide thumbnail from IMDb/Amazon CDN
    if (url.contains('media-amazon.com') && url.endsWith('._V1_.jpg')) {
      return url.replaceFirst('._V1_.jpg', '._V1_UX300_.jpg');
    }
    return url;
  }

  Future<String?> _lookupImdb(CleanMediaQuery q) async {
    try {
      final slug = q.cleanTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
      final cleanSlug = slug.replaceAll(RegExp(r'^_+|_+$'), '');
      if (cleanSlug.isEmpty) return null;
      final first = cleanSlug[0];
      final queryText = q.year != null ? '${q.cleanTitle} ${q.year}' : q.cleanTitle;
      final uri = Uri.https(
        'v3.sg.media-imdb.com',
        '/suggestion/$first/${Uri.encodeComponent(queryText)}.json',
      );
      final resp = await http.get(uri, headers: _headers).timeout(_timeout);
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return null;
      return pickBestImdbImage(
        decoded,
        cleanTitle: q.cleanTitle,
        year: q.year,
        isSeries: q.isSeries,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _lookupTvMaze(String cleanTitle) async {
    try {
      final uri = Uri.https('api.tvmaze.com', '/singlesearch/shows', {'q': cleanTitle});
      final resp = await http.get(uri, headers: _headers).timeout(_timeout);
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return null;
      final img = decoded['image'];
      if (img is Map) {
        final medium = (img['medium'] ?? img['original'] ?? '').toString().trim();
        if (medium.startsWith('http')) return medium;
      }
    } catch (_) {
      // ignore
    }
    return null;
  }

  Future<String?> _lookupItunes(CleanMediaQuery q) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': q.cleanTitle,
        'limit': '5',
      });
      final resp = await http.get(uri, headers: _headers).timeout(_timeout);
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return null;
      final results = (decoded['results'] as List? ?? const []).whereType<Map<String, dynamic>>();
      final targetLow = q.cleanTitle.toLowerCase();
      for (final item in results) {
        final name = (item['trackName'] ?? item['collectionName'] ?? '').toString().toLowerCase();
        final art = (item['artworkUrl100'] ?? '').toString().trim();
        if (!art.startsWith('http')) continue;
        if (name.contains(targetLow) || targetLow.contains(name)) {
          return art.replaceAll('100x100bb', '300x300bb');
        }
      }
      for (final item in results) {
        final art = (item['artworkUrl100'] ?? '').toString().trim();
        if (art.startsWith('http')) {
          return art.replaceAll('100x100bb', '300x300bb');
        }
      }
    } catch (_) {
      // ignore
    }
    return null;
  }
}
