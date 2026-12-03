import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/models/movie_suggestion.dart';
import 'package:safetorrent/models/seedr_models.dart';
import 'package:safetorrent/models/torrent_result.dart';
import 'package:safetorrent/models/watchlist_item.dart';
import 'package:safetorrent/sandbox/bencode.dart';
import 'package:safetorrent/sandbox/sandbox_worker.dart';
import 'package:safetorrent/services/custom_site_service.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/services/release_parser.dart';
import 'package:safetorrent/services/seedr_service.dart';
import 'package:safetorrent/services/thumbnail_service.dart';
import 'package:safetorrent/services/video_preview_service.dart';

void main() {
  final service = CustomSiteService();

  group('CustomSiteService.buildSearchUri & buildCandidateFeedTemplates', () {
    test('expands {query}, {query_plus}, {query_dash} and defaults bare site URLs to /feed/?s=', () {
      expect(
        CustomSiteService.buildSearchUri('https://example.org/feed/?s={query}', 'dune part two')
            .toString(),
        equals('https://example.org/feed/?s=dune%20part%20two'),
      );
      expect(
        CustomSiteService.buildSearchUri(
          'https://example.org/feed/?s={query_plus}',
          'dune part two',
        ).toString(),
        equals('https://example.org/feed/?s=dune+part+two'),
      );
      expect(
        CustomSiteService.buildSearchUri(
          'https://example.org/searchrss/{query_dash}/',
          'dune part two',
        ).toString(),
        equals('https://example.org/searchrss/dune-part-two/'),
      );
      expect(
        CustomSiteService.buildSearchUri('https://example.org', 'ubuntu lts').toString(),
        equals('https://example.org/feed/?s=ubuntu+lts'),
      );
      expect(
        CustomSiteService.buildSearchUri('https://example.org/feed/', 'ubuntu lts').toString(),
        equals('https://example.org/feed/?s=ubuntu+lts'),
      );
    });

    test('builds candidate keyword RSS templates and templatizes pasted concrete feed URLs', () {
      final fromBare = CustomSiteService.buildCandidateFeedTemplates('mysite.example');
      expect(fromBare.first, equals('https://mysite.example/feed/?s={query_plus}'));
      expect(fromBare, contains('https://mysite.example/?feed=rss2&s={query_plus}'));
      expect(fromBare, contains('https://mysite.example/rss?q={query_plus}'));

      final fromConcrete = CustomSiteService.buildCandidateFeedTemplates(
        'https://mysite.example/feed/?s=inception',
      );
      expect(fromConcrete.first, equals('https://mysite.example/feed/?s={query_plus}'));

      final fromExplicit = CustomSiteService.buildCandidateFeedTemplates(
        'https://mysite.example/custom-rss?term={query}',
      );
      expect(fromExplicit, equals(['https://mysite.example/custom-rss?term={query}']));
    });

    test('rejects invalid or non-HTTP(S) schemes', () {
      expect(CustomSiteService.buildSearchUri('javascript:alert(1)', 'test'), isNull);
      expect(CustomSiteService.buildSearchUri('ftp://example.org/{query}', 'test'), isNull);
      expect(CustomSiteService.buildSearchUri('', 'test'), isNull);
      expect(CustomSiteService.buildCandidateFeedTemplates('javascript:alert(1)'), isEmpty);
      expect(CustomSiteService.buildCandidateFeedTemplates('ftp://example.org'), isEmpty);
    });
  });

  group('CustomSiteService Keyword RSS discovery & extraction', () {
    const hash1 = '0123456789ABCDEF0123456789ABCDEF01234567';
    const hash2 = 'FEDCBA9876543210FEDCBA9876543210FEDCBA98';

    test('auto-discovers /feed/?s={query_plus} from bare site URL and parses direct XML torrents',
        () async {
      const rss = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/">
        <channel>
          <title>MonTrackerRSS - Torrents FR</title>
          <item>
            <title>Debian.12.7.0.amd64.netinst.iso</title>
            <link>https://rss.example/dl/debian.torrent</link>
            <pubDate>Thu, 14 Nov 2024 18:00:00 -0000</pubDate>
            <enclosure url="https://rss.example/dl/debian.torrent" length="660602880" type="application/x-bittorrent" />
            <media:thumbnail url="https://rss.example/img/debian.jpg" />
            <description>Seeders: 512 | Hash: $hash1</description>
          </item>
        </channel>
      </rss>
      ''';

      final visited = <Uri>[];
      final res = await service.testRssSite(
        rawUrlOrTemplate: 'rss.example',
        testQuery: 'debian',
        pageFetcher: (uri) async {
          visited.add(uri);
          if (uri.toString() == 'https://rss.example/feed/?s=debian') {
            return (statusCode: 200, body: rss, contentType: 'application/rss+xml');
          }
          return (statusCode: 404, body: 'Not found', contentType: 'text/html');
        },
      );

      expect(res.error, isNull);
      expect(visited.first.toString(), equals('https://rss.example/feed/?s=debian'));
      expect(res.resolvedFeedTemplate, equals('https://rss.example/feed/?s={query_plus}'));
      expect(res.detectedSiteName, equals('MonTrackerRSS'));
      expect(res.rssItemCount, equals(1));
      expect(res.results.length, equals(1));
      expect(res.results.first.title, equals('Debian.12.7.0.amd64.netinst.iso'));
      expect(res.results.first.torrentUrl, equals('https://rss.example/dl/debian.torrent'));
      expect(res.results.first.infoHash, equals(hash1));
      expect(res.results.first.seeders, equals(512));
      expect(res.results.first.thumbnailUrl, equals('https://rss.example/img/debian.jpg'));
      expect(
        ReleaseParser.formatPublishedDate(res.results.first.publishedAt),
        equals('2024-11-14'),
      );
    });

    test('automatically follows same-host article <link> page when RSS XML omits magnet/.torrent',
        () async {
      const wpFeed = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel>
        <title>CineRSS</title>
        <item>
          <title>Severance.S02E01.1080p.MULTI.WEB-DL</title>
          <link>https://cinerss.example/post/severance-s02e01/</link>
          <pubDate>2025-02-01T12:00:00Z</pubDate>
          <description>Episode 1 disponible (1.8 GB).</description>
        </item>
      </channel></rss>
      ''';

      const articleHtml = '''
      <html>
        <head><meta property="og:image" content="https://cinerss.example/posters/severance.jpg" /></head>
        <body>
          <h1>Severance.S02E01.1080p.MULTI.WEB-DL</h1>
          <a href="magnet:?xt=urn:btih:$hash2&dn=Severance">Magnet</a>
          <a href="/files/severance.torrent">Torrent</a>
        </body>
      </html>
      ''';

      final visited = <String>[];
      final res = await service.testRssSite(
        rawUrlOrTemplate: 'https://cinerss.example/feed/?s={query_plus}',
        testQuery: 'severance',
        probeAlternatives: false,
        pageFetcher: (uri) async {
          visited.add(uri.toString());
          if (uri.path.startsWith('/feed/')) {
            return (statusCode: 200, body: wpFeed, contentType: 'application/rss+xml');
          }
          if (uri.path == '/post/severance-s02e01/') {
            return (statusCode: 200, body: articleHtml, contentType: 'text/html');
          }
          return (statusCode: 404, body: '', contentType: 'text/html');
        },
      );

      expect(res.error, isNull);
      expect(visited, contains('https://cinerss.example/post/severance-s02e01/'));
      expect(res.results.length, equals(1));
      expect(res.results.first.title, equals('Severance.S02E01.1080p.MULTI.WEB-DL'));
      expect(res.results.first.infoHash, equals(hash2));
      expect(res.results.first.torrentUrl, equals('https://cinerss.example/files/severance.torrent'));
      expect(res.results.first.thumbnailUrl, equals('https://cinerss.example/posters/severance.jpg'));
      expect(res.results.first.detectedLanguages, contains('MULTI'));
    });

    test('parses Atom <entry> feeds and filters static /rss.xml feeds by keyword', () async {
      const atomXml = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <feed xmlns="http://www.w3.org/2005/Atom">
        <title>OpenAtom</title>
        <entry>
          <title>Blender.Open.Movie.4K.HDR</title>
          <link href="magnet:?xt=urn:btih:$hash1&amp;dn=Blender" />
          <published>2025-05-10T10:00:00Z</published>
          <summary>Size: 4.2 GB | Seeders: 77</summary>
        </entry>
        <entry>
          <title>Unrelated.Audio.Archive</title>
          <link href="magnet:?xt=urn:btih:$hash2&amp;dn=Audio" />
          <summary>Size: 200 MB</summary>
        </entry>
      </feed>
      ''';

      final parsed = await service.parseRssFeed(
        siteName: 'OpenAtom',
        feedUri: Uri.parse('https://atom.example/rss.xml'),
        xmlBody: atomXml,
        filterKeyword: 'blender movie',
      );

      expect(parsed.rssItemCount, equals(2));
      expect(parsed.results.length, equals(1));
      expect(parsed.results.first.title, equals('Blender.Open.Movie.4K.HDR'));
      expect(parsed.results.first.infoHash, equals(hash1));
      expect(parsed.results.first.seeders, equals(77));
    });

    test('reports HTTP 403 anti-bot block cleanly without bypassing', () async {
      final res = await service.testRssSite(
        rawUrlOrTemplate: 'https://blocked.example/feed/?s={query}',
        testQuery: 'ubuntu',
        probeAlternatives: false,
        pageFetcher: (_) async => (statusCode: 403, body: 'Forbidden', contentType: 'text/html'),
      );

      expect(res.results, isEmpty);
      expect(res.httpStatus, equals(403));
      expect(res.error, contains('403'));
    });
  });

  group('CustomSiteConfig JSON import/export & LocalStorageService persistence', () {
    test('round-trips JSON export/import, tolerates legacy fields, and persists in LocalStorageService',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('torrent_seeder_custom_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      const original = [
        CustomSiteConfig(
          id: 'rss_1',
          name: 'OpenRss',
          searchUrlTemplate: 'https://open.example/feed/?s={query_plus}',
        ),
      ];

      final exported = CustomSiteConfig.encodeListJson(original);
      final imported = CustomSiteConfig.decodeListJson(exported);
      expect(imported.length, equals(1));
      expect(imported.first.name, equals('OpenRss'));
      expect(
        imported.first.searchUrlTemplate,
        equals('https://open.example/feed/?s={query_plus}'),
      );

      // Verify legacy v2.2 JSON with removed CSS/2-step fields still deserializes cleanly
      final legacyLoaded = CustomSiteConfig.fromJson({
        'id': 'legacy_1',
        'name': 'LegacySite',
        'searchUrlTemplate': 'https://legacy.example/feed/?s={query}',
        'followDetailPages': true,
        'maxPages': 3,
        'rowSelector': 'tr.item',
      });
      expect(legacyLoaded.name, equals('LegacySite'));
      expect(legacyLoaded.searchUrlTemplate, equals('https://legacy.example/feed/?s={query}'));

      final storage = LocalStorageService(overrideDirectory: tmpDir);
      await storage.load();
      await storage.updateSettings(
        storage.settings.copyWith(enableSubsPlease: false, customSites: imported),
      );

      final reloaded = LocalStorageService(overrideDirectory: tmpDir);
      await reloaded.load();
      expect(reloaded.settings.enableSubsPlease, isFalse);
      expect(reloaded.settings.customSites.length, equals(1));
      expect(reloaded.settings.customSites.first.name, equals('OpenRss'));
    });
  });

  group('ReleaseParser.parsePublishedDate & formatPublishedDate', () {
    test('parses ISO, Unix timestamps, RFC 2822, English text, slash, relative ages, and year', () {
      final ref = DateTime.utc(2025, 11, 20, 12, 0);

      expect(
        ReleaseParser.formatPublishedDate('2025-03-14T18:22:00+00:00'),
        equals('2025-03-14'),
      );
      expect(
        ReleaseParser.formatPublishedDate('1731542400'), // 2024-11-14 UTC
        equals('2024-11-14'),
      );
      expect(
        ReleaseParser.formatPublishedDate('Thu, 14 Nov 2024 18:00:00 -0000'),
        equals('2024-11-14'),
      );
      expect(
        ReleaseParser.formatPublishedDate('Nov 12, 2024'),
        equals('2024-11-12'),
      );
      expect(
        ReleaseParser.formatPublishedDate('11/24/25'),
        equals('2025-11-24'),
      );
      expect(
        ReleaseParser.formatPublishedDate('3d 2h', now: ref),
        equals('2025-11-17'),
      );
      expect(
        ReleaseParser.formatPublishedDate('2023'),
        equals('2023-01-01'),
      );
      expect(ReleaseParser.parsePublishedDate(''), isNull);
      expect(ReleaseParser.parsePublishedDate(null), isNull);
    });
  });

  group('Persistent SavedSearchFilters, defaultSortMode & tag filters', () {
    TorrentResult makeResult(
      String title, {
      int seeders = 60,
      int sizeGb = 2,
      String? torrentUrl,
    }) {
      final (q, tags) = ReleaseParser.parseQuality(title);
      return TorrentResult(
        id: title.hashCode.toString(),
        title: title,
        quality: q,
        qualityTags: tags,
        sizeBytes: sizeGb * 1024 * 1024 * 1024,
        sizeHuman: '$sizeGb Go',
        seeders: seeders,
        leechers: 2,
        detectedLanguages: ReleaseParser.detectLanguages(title),
        languageMatch: true,
        indexer: 'Test',
        torrentUrl: torrentUrl,
      );
    }

    test('matches HDTV, DVDRip, WEBRip, HDRip, H264, x265, AV1, 480p/SD, MULTI/FRENCH/VO/ENGLISH',
        () {
      final av1Webrip = makeResult(
        'Dune.2024.1080p.WEBRip.AV1.MULTI.TRUEFRENCH',
        seeders: 25,
        sizeGb: 1,
      );
      final sdDvd = makeResult(
        'Classic.1999.480p.DVDRip.XviD.VO.ENGLISH',
        seeders: 12,
        sizeGb: 2,
      );
      final hdtvH264 = makeResult(
        'Show.S01E01.HDTV.720p.H264.FRENCH',
        seeders: 5,
        sizeGb: 4,
      );
      final hdripX265 = makeResult(
        'Movie.2025.HDRip.x265.ENGLISH',
        seeders: 18,
        sizeGb: 5,
      );

      expect(
        ReleaseParser.matchesTagFilters(
          av1Webrip,
          const SavedSearchFilters(
            minTenSeeders: true,
            maxSizeGb: 1,
            formats: ['AV1'],
            versions: ['MULTI'],
          ),
        ),
        isTrue,
      );
      expect(
        ReleaseParser.matchesTagFilters(
          av1Webrip,
          const SavedSearchFilters(formats: ['WEBRip'], versions: ['FRENCH']),
        ),
        isTrue,
      );
      expect(
        ReleaseParser.matchesTagFilters(
          sdDvd,
          const SavedSearchFilters(
            resolutions: ['480p / SD'],
            formats: ['DVDRip'],
            versions: ['VO'],
          ),
        ),
        isTrue,
      );
      expect(
        ReleaseParser.matchesTagFilters(
          hdtvH264,
          const SavedSearchFilters(formats: ['HDTV'], maxSizeGb: 5),
        ),
        isTrue,
      );
      expect(
        ReleaseParser.matchesTagFilters(
          hdtvH264,
          const SavedSearchFilters(formats: ['H.264 / x264'], minTenSeeders: true),
        ),
        isFalse,
      );
      expect(
        ReleaseParser.matchesTagFilters(
          hdripX265,
          const SavedSearchFilters(formats: ['HDRip'], versions: ['ENGLISH']),
        ),
        isTrue,
      );
      expect(
        ReleaseParser.matchesTagFilters(
          hdripX265,
          const SavedSearchFilters(formats: ['x265'], maxSizeGb: 2),
        ),
        isFalse,
      );
    });

    test('persists defaultSortMode & savedFilters and drops removed legacy filter values',
        () async {
      final tmpDir = Directory.systemTemp.createTempSync('torrent_seeder_prefs_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final storage = LocalStorageService(overrideDirectory: tmpDir);
      await storage.load();
      await storage.updateSettings(
        storage.settings.copyWith(
          defaultSortMode: 'dateDesc',
          savedFilters: const SavedSearchFilters(
            minTenSeeders: true,
            maxSizeGb: 5,
            resolutions: ['1080p', '480p / SD'],
            formats: ['HDTV', 'AV1'],
            versions: ['MULTI', 'FRENCH'],
          ),
        ),
      );

      final reloaded = LocalStorageService(overrideDirectory: tmpDir);
      await reloaded.load();
      expect(reloaded.settings.defaultSortMode, equals('dateDesc'));
      expect(reloaded.settings.savedFilters.minTenSeeders, isTrue);
      expect(reloaded.settings.savedFilters.maxSizeGb, equals(5));
      expect(reloaded.settings.savedFilters.resolutions, containsAll(['1080p', '480p / SD']));
      expect(reloaded.settings.savedFilters.formats, containsAll(['HDTV', 'AV1']));
      expect(reloaded.settings.savedFilters.versions, containsAll(['MULTI', 'FRENCH']));

      // Verify legacy values removed in v2.3.1 are sanitized cleanly on load
      final sanitized = SavedSearchFilters.fromJson({
        'maxSizeGb': 20,
        'formats': ['BluRay', 'AV1', 'REMUX'],
        'versions': ['MULTI', 'VOSTFR'],
      });
      expect(sanitized.maxSizeGb, isNull);
      expect(sanitized.formats, equals(['AV1']));
      expect(sanitized.versions, equals(['MULTI']));
    });

    test('persists WatchlistItem with MediaType.other and lastCheckedAt', () async {
      final tmpDir = Directory.systemTemp.createTempSync('torrent_seeder_watch_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final checkedAt = DateTime.utc(2026, 12, 2, 22, 30);
      final storage = LocalStorageService(overrideDirectory: tmpDir);
      await storage.load();
      await storage.addToWatchlist(
        WatchlistItem(
          id: 'w_other_1',
          titleFr: 'Ubuntu 24.04 LTS',
          mediaType: MediaType.other,
          languages: const [LanguageFilter.all],
          found: true,
          lastResultCount: 14,
          createdAt: checkedAt,
          lastCheckedAt: checkedAt,
        ),
      );

      final reloaded = LocalStorageService(overrideDirectory: tmpDir);
      await reloaded.load();
      expect(reloaded.watchlist.length, equals(1));
      expect(reloaded.watchlist.first.mediaType, equals(MediaType.other));
      expect(reloaded.watchlist.first.lastCheckedAt, equals(checkedAt));
      expect(reloaded.watchlist.first.lastResultCount, equals(14));
    });
  });

  group('ThumbnailService & local .torrent Sandbox inspection', () {
    test('extractCleanQuery cleans movies, series, anime & music torrent titles', () {
      final dune = ThumbnailService.extractCleanQuery(
        'Dune.Part.Two.2024.1080p.WEBRip.AV1.MULTI.TRUEFRENCH',
      );
      expect(dune.cleanTitle, equals('Dune Part Two'));
      expect(dune.year, equals(2024));
      expect(dune.isSeries, isFalse);

      final sev = ThumbnailService.extractCleanQuery(
        'Severance.S02E01.FRENCH.720p.HDTV.x264-GROUP',
      );
      expect(sev.cleanTitle, equals('Severance'));
      expect(sev.isSeries, isTrue);

      final anime = ThumbnailService.extractCleanQuery(
        '[SubsPlease] Solo Leveling - 12 (1080p) [ABCDEF12].mkv',
      );
      expect(anime.cleanTitle, equals('Solo Leveling'));
    });

    test('pickBestImdbImage picks the matching release year poster', () {
      final payload = <String, dynamic>{
        'd': [
          {
            'l': 'Dune',
            'y': 1984,
            'qid': 'movie',
            'i': {'imageUrl': 'https://m.media-amazon.com/images/M/dune1984._V1_.jpg'},
          },
          {
            'l': 'Dune',
            'y': 2021,
            'qid': 'movie',
            'i': {'imageUrl': 'https://m.media-amazon.com/images/M/dune2021._V1_.jpg'},
          },
        ],
      };

      expect(
        ThumbnailService.pickBestImdbImage(payload, cleanTitle: 'Dune', year: 2021),
        equals('https://m.media-amazon.com/images/M/dune2021._V1_UX300_.jpg'),
      );
      expect(
        ThumbnailService.pickBestImdbImage(payload, cleanTitle: 'Dune', year: 1984),
        equals('https://m.media-amazon.com/images/M/dune1984._V1_UX300_.jpg'),
      );
    });

    test('SandboxWorker.inspectLocalBytes accepts safe video .torrent and blocks .exe & >2MB',
        () async {
      final safeTorrent = Bencode.encode({
        'announce': 'udp://tracker.example:1337/announce',
        'info': {
          'name': 'Big.Buck.Bunny.1080p.mkv',
          'piece length': 262144,
          'pieces': Uint8List(20),
          'length': 1024 * 1024 * 500,
        },
      });
      final safeRes = await SandboxWorker.inspectLocalBytes(safeTorrent);
      expect(safeRes.report.status, equals(SafetyStatus.safe));
      expect(safeRes.report.safeToDownload, isTrue);
      expect(safeRes.sanitizedBytes, isNotNull);

      final malwareTorrent = Bencode.encode({
        'announce': 'udp://tracker.example:1337/announce',
        'info': {
          'name': 'Movie.2025.mkv.exe',
          'piece length': 262144,
          'pieces': Uint8List(20),
          'length': 1024 * 500,
        },
      });
      final blockedRes = await SandboxWorker.inspectLocalBytes(malwareTorrent);
      expect(blockedRes.report.status, equals(SafetyStatus.blocked));
      expect(blockedRes.report.safeToDownload, isFalse);

      final oversized = Uint8List(Bencode.maxPayloadBytes + 10);
      final tooBigRes = await SandboxWorker.inspectLocalBytes(oversized);
      expect(tooBigRes.report.status, equals(SafetyStatus.blocked));
      expect(tooBigRes.report.safeToDownload, isFalse);
    });
  });

  group('Multi-format RSS testing, Torrent Queue & Seedr Wishlist (v2.6.0)', () {
    const hash1 = '0123456789ABCDEF0123456789ABCDEF01234567';

    test('applyPresetToSite applies RSS search suffixes cleanly to site URLs', () {
      expect(
        CustomSiteService.applyPresetToSite('https://test', '/feed/?s={query_plus}'),
        equals('https://test/feed/?s={query_plus}'),
      );
      expect(
        CustomSiteService.applyPresetToSite('test.example/old?q={query}', '/?feed=rss2&s={query_plus}'),
        equals('https://test.example/?feed=rss2&s={query_plus}'),
      );
      expect(CustomSiteService.applyPresetToSite('ftp://bad.example', '/feed/?s={query_plus}'), isNull);
    });

    test('testMultipleRssFormats probes multiple RSS patterns and ranks working formats first',
        () async {
      const rssHit = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel>
        <title>TestSite</title>
        <item>
          <title>Ubuntu.24.04.LTS.iso</title>
          <link>magnet:?xt=urn:btih:$hash1&amp;dn=Ubuntu</link>
        </item>
      </channel></rss>
      ''';
      const rssEmpty = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel><title>TestSite</title></channel></rss>
      ''';

      final attempts = await service.testMultipleRssFormats(
        rawSiteOrTemplate: 'https://test.example',
        testQuery: 'ubuntu lts',
        pageFetcher: (uri) async {
          if (uri.toString() == 'https://test.example/feed/?s=ubuntu+lts') {
            return (statusCode: 200, body: rssHit, contentType: 'application/rss+xml');
          }
          if (uri.path == '/rss.xml') {
            return (statusCode: 200, body: rssEmpty, contentType: 'application/rss+xml');
          }
          return (statusCode: 404, body: 'Not found', contentType: 'text/html');
        },
      );

      expect(attempts.length, equals(CustomSiteService.rssSearchPresets.length));
      expect(attempts.first.template, equals('https://test.example/feed/?s={query_plus}'));
      expect(attempts.first.isValidRss, isTrue);
      expect(attempts.first.torrentCount, equals(1));
      expect(attempts.first.detectedSiteName, equals('TestSite'));
      expect(attempts[1].template, equals('https://test.example/rss.xml'));
      expect(attempts[1].isValidRss, isTrue);
      expect(attempts[1].torrentCount, equals(0));
    });

    test('discoverBestRssFeed runs 2-step probe with 720 x265 and scores keyword matches', () async {
      const rssMatching = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel>
        <title>CineFeed</title>
        <item>
          <title>Dune.2024.720p.x265.FRENCH</title>
          <link>magnet:?xt=urn:btih:$hash1&amp;dn=Dune</link>
        </item>
      </channel></rss>
      ''';
      const rssUnrelated = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel>
        <title>CineFeed</title>
        <item>
          <title>Latest.1080p.H264.Random.Release</title>
          <link>magnet:?xt=urn:btih:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB&amp;dn=Random</link>
        </item>
      </channel></rss>
      ''';

      final report = await service.discoverBestRssFeed(
        rawSiteOrTemplate: 'https://cinefeed.example',
        testQuery: '720 x265',
        pageFetcher: (uri) async {
          if (uri.toString() == 'https://cinefeed.example/feed/?s=720+x265') {
            return (statusCode: 200, body: rssMatching, contentType: 'application/rss+xml');
          }
          if (uri.toString() == 'https://cinefeed.example/feed/?s=720%20x265' ||
              uri.toString() == 'https://cinefeed.example/feed/?s=720-x265') {
            return (statusCode: 200, body: rssUnrelated, contentType: 'application/rss+xml');
          }
          return (statusCode: 404, body: 'Not found', contentType: 'text/html');
        },
      );

      expect(report.error, isNull);
      expect(report.step1WorkingPaths.length, equals(1));
      expect(report.step2RankedFeeds.length, equals(3));
      expect(report.step2RankedFeeds.first.template, equals('https://cinefeed.example/feed/?s={query_plus}'));
      expect(report.step2RankedFeeds.first.matchedTorrentCount, equals(1));
      expect(report.step2RankedFeeds.first.previewTitles, contains('Dune.2024.720p.x265.FRENCH'));
      expect(report.step2RankedFeeds[1].matchedTorrentCount, equals(0));
    });

    test('parses Seedr Wishlist items from get_settings JSON and tolerates legacy torznab JSON', () {
      final parsed = SeedrService.parseWishlistFromSettingsJson({
        'result': true,
        'account': {
          'username': 'demo',
          'wishlist': [
            {
              'id': 9876,
              'title': 'Inception.2010.1080p.MULTI',
              'size': 3200000000,
              'torrent_hash': hash1.toLowerCase(),
              'torrent_magnet': 'magnet:?xt=urn:btih:$hash1&dn=Inception',
            },
          ],
        },
      });

      expect(parsed.length, equals(1));
      expect(parsed.first.id, equals('9876'));
      expect(parsed.first.title, equals('Inception.2010.1080p.MULTI'));
      expect(parsed.first.sizeBytes, equals(3200000000));
      expect(parsed.first.infoHash, equals(hash1));
      expect(parsed.first.magnetUrl, contains(hash1));

      // Verify old settings JSON containing removed torznabIndexers still loads cleanly
      final settings = AppSettings.fromJson({
        'torznabIndexers': [
          {'id': '1', 'name': 'Jackett', 'baseUrl': 'http://localhost:9117'},
        ],
        'defaultSortMode': 'seeders',
      });
      expect(settings.defaultSortMode, equals('seeders'));
    });

    test('VideoPreviewService detects videos, skips samples, and launches VLC/mpv/Android fallback',
        () async {
      expect(VideoPreviewService.isVideoFile('Dune.2024.1080p.mkv'), isTrue);
      expect(VideoPreviewService.isVideoFile('subtitles.srt'), isFalse);
      expect(VideoPreviewService.isVideoFile('unknown.bin', playVideoFlag: true), isTrue);

      final picked = VideoPreviewService.pickMainVideoFile(const [
        SeedrFileEntry(folderFileId: '1', name: 'sample.mkv', sizeBytes: 50 * 1024 * 1024, playVideo: true),
        SeedrFileEntry(folderFileId: '2', name: 'Movie.2024.1080p.mkv', sizeBytes: 1800 * 1024 * 1024, playVideo: true),
        SeedrFileEntry(folderFileId: '3', name: 'Movie.2024.srt', sizeBytes: 45 * 1024),
      ]);
      expect(picked?.folderFileId, equals('2'));

      // Windows launches VLC directly when installed
      final launchedCmds = <(String, List<String>)>[];
      final winPreview = VideoPreviewService(
        platformOverride: 'windows',
        fileExists: (p) => p == r'C:\Program Files\VideoLAN\VLC\vlc.exe',
        findInPath: (_) async => null,
        launchProcess: (exe, args) async => launchedCmds.add((exe, args)),
        launchUri: (_) async => false,
      );
      final winRes = await winPreview.openVideoStream('https://cdn.seedr.cc/video.mkv');
      expect(winRes.launched, isTrue);
      expect(winRes.playerName, equals('VLC'));
      expect(launchedCmds.single.$1, equals(r'C:\Program Files\VideoLAN\VLC\vlc.exe'));

      // Android tries vlc:// first and falls back to HTTPS when VLC is absent
      final triedUris = <String>[];
      final androidPreview = VideoPreviewService(
        platformOverride: 'android',
        launchUri: (uri) async {
          triedUris.add(uri.toString());
          return uri.scheme == 'https';
        },
      );
      final andRes = await androidPreview.openVideoStream('https://cdn.seedr.cc/video.mp4');
      expect(andRes.launched, isTrue);
      expect(andRes.playerName, equals('System'));
      expect(triedUris.first, startsWith('vlc://'));
      expect(triedUris.last, equals('https://cdn.seedr.cc/video.mp4'));

      // Rejects non-HTTP(S) schemes
      final bad = await winPreview.openVideoStream('file:///etc/passwd');
      expect(bad.launched, isFalse);
    });
  });
}
