import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/models/movie_suggestion.dart';
import 'package:safetorrent/models/torrent_result.dart';
import 'package:safetorrent/models/watchlist_item.dart';
import 'package:safetorrent/sandbox/bencode.dart';
import 'package:safetorrent/sandbox/sandbox_worker.dart';
import 'package:safetorrent/services/custom_site_service.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/services/release_parser.dart';
import 'package:safetorrent/services/thumbnail_service.dart';

void main() {
  final service = CustomSiteService();

  group('CustomSiteService.buildSearchUri', () {
    test('expands {query}, {query_plus}, and {query_dash}', () {
      expect(
        CustomSiteService.buildSearchUri('https://example.org/search?q={query}', 'dune part two')
            .toString(),
        equals('https://example.org/search?q=dune%20part%20two'),
      );
      expect(
        CustomSiteService.buildSearchUri(
          'https://example.org/find?s={query_plus}',
          'dune part two',
        ).toString(),
        equals('https://example.org/find?s=dune+part+two'),
      );
      expect(
        CustomSiteService.buildSearchUri(
          'https://example.org/search/{query_dash}/1/',
          'dune part two',
        ).toString(),
        equals('https://example.org/search/dune-part-two/1/'),
      );
    });

    test('appends ?q= or &q= when no placeholder is provided', () {
      expect(
        CustomSiteService.buildSearchUri('https://example.org/search', 'ubuntu lts').toString(),
        equals('https://example.org/search?q=ubuntu+lts'),
      );
      expect(
        CustomSiteService.buildSearchUri('https://example.org/search?cat=all', 'ubuntu lts')
            .toString(),
        equals('https://example.org/search?cat=all&q=ubuntu+lts'),
      );
    });

    test('rejects invalid or non-HTTP(S) schemes', () {
      expect(CustomSiteService.buildSearchUri('javascript:alert(1)', 'test'), isNull);
      expect(CustomSiteService.buildSearchUri('ftp://example.org/{query}', 'test'), isNull);
      expect(CustomSiteService.buildSearchUri('', 'test'), isNull);
    });
  });

  group('CustomSiteService HTML / CSS / 2-step / RSS / JSON extraction', () {
    const hash1 = '0123456789ABCDEF0123456789ABCDEF01234567';
    const hash2 = 'FEDCBA9876543210FEDCBA9876543210FEDCBA98';

    test('smart auto-extracts torrents from standard HTML table without CSS selectors', () async {
      const html = '''
      <html><body>
        <table>
          <tr>
            <td><a href="/torrent/1">Ubuntu.24.04.LTS.Desktop.amd64.iso</a></td>
            <td><a href="magnet:?xt=urn:btih:$hash1&dn=Ubuntu">Magnet</a></td>
            <td>5.7 GB</td>
            <td class="seeders">412</td>
          </tr>
          <tr>
            <td><a href="/torrent/2">Big.Buck.Bunny.2008.1080p.FRENCH.BluRay</a></td>
            <td><a href="/download/bunny.torrent">DL</a></td>
            <td>1.25 Go</td>
            <td>88</td>
          </tr>
        </table>
      </body></html>
      ''';

      const cfg = CustomSiteConfig(
        id: 'auto_1',
        name: 'AutoTracker',
        searchUrlTemplate: 'https://tracker.example/search?q={query}',
      );

      final results = await service.extractFromResponse(
        config: cfg,
        pageUri: Uri.parse('https://tracker.example/search?q=ubuntu'),
        body: html,
        contentType: 'text/html',
      );

      expect(results.length, equals(2));
      expect(results[0].indexer, equals('AutoTracker'));
      expect(results[0].title, equals('Ubuntu.24.04.LTS.Desktop.amd64.iso'));
      expect(results[0].infoHash, equals(hash1));
      expect(results[0].seeders, equals(412));
      expect(results[0].sizeBytes, greaterThan(5 * 1024 * 1024 * 1024));

      expect(results[1].title, equals('Big.Buck.Bunny.2008.1080p.FRENCH.BluRay'));
      expect(results[1].torrentUrl, equals('https://tracker.example/download/bunny.torrent'));
      expect(results[1].detectedLanguages, contains('FR'));
      expect(results[1].seeders, equals(88));
    });

    test('supports explicit Cardigann-style CSS selectors', () async {
      const html = '''
      <html><body>
        <div class="listing">
          <div class="card-row">
            <span class="release-name">Linux.Mint.22.Cinnamon.64bit</span>
            <a class="mag-btn" href="magnet:?xt=urn:btih:$hash2">M</a>
            <span class="sz">2.8 GB</span>
            <span class="sd">195</span>
          </div>
        </div>
      </body></html>
      ''';

      const cfg = CustomSiteConfig(
        id: 'css_1',
        name: 'CssTracker',
        searchUrlTemplate: 'https://css.example/s?q={query}',
        rowSelector: 'div.card-row',
        titleSelector: '.release-name',
        linkSelector: 'a.mag-btn',
        sizeSelector: '.sz',
        seedersSelector: '.sd',
      );

      final results = await service.extractFromResponse(
        config: cfg,
        pageUri: Uri.parse('https://css.example/s?q=mint'),
        body: html,
        contentType: 'text/html',
      );

      expect(results.length, equals(1));
      expect(results.first.title, equals('Linux.Mint.22.Cinnamon.64bit'));
      expect(results.first.infoHash, equals(hash2));
      expect(results.first.seeders, equals(195));
      expect(results.first.sizeBytes, greaterThan(2 * 1024 * 1024 * 1024));
    });

    test('supports 2-step detail page extraction when followDetailPages is true', () async {
      const listingHtml = '''
      <html><body>
        <table>
          <tr>
            <td><a href="/torrent/detail-42.html">Severance.S02E01.1080p.MULTI.WEB-DL</a></td>
            <td>1.8 GB</td>
            <td class="seeds">340</td>
          </tr>
        </table>
      </body></html>
      ''';

      const detailHtml = '''
      <html><body>
        <h1>Severance.S02E01.1080p.MULTI.WEB-DL</h1>
        <a href="magnet:?xt=urn:btih:$hash1&dn=Severance">Download Magnet</a>
        <a href="/files/severance.torrent">Direct .torrent</a>
      </body></html>
      ''';

      const cfg = CustomSiteConfig(
        id: 'two_step',
        name: 'TwoStepSite',
        searchUrlTemplate: 'https://twostep.example/search?q={query}',
        followDetailPages: true,
      );

      final visited = <Uri>[];
      final results = await service.extractFromResponse(
        config: cfg,
        pageUri: Uri.parse('https://twostep.example/search?q=severance'),
        body: listingHtml,
        contentType: 'text/html',
        detailFetcher: (uri) async {
          visited.add(uri);
          return detailHtml;
        },
      );

      expect(visited, equals([Uri.parse('https://twostep.example/torrent/detail-42.html')]));
      expect(results.length, equals(1));
      expect(results.first.title, equals('Severance.S02E01.1080p.MULTI.WEB-DL'));
      expect(results.first.infoHash, equals(hash1));
      expect(results.first.torrentUrl, equals('https://twostep.example/files/severance.torrent'));
      expect(results.first.seeders, equals(340));
    });

    test('auto-detects RSS XML feeds', () async {
      const rss = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel>
        <item>
          <title>Debian.12.7.0.amd64.netinst.iso</title>
          <link>https://rss.example/dl/debian.torrent</link>
          <enclosure url="https://rss.example/dl/debian.torrent" length="660602880" type="application/x-bittorrent" />
          <description>Seeders: 512 | Hash: $hash1</description>
        </item>
      </channel></rss>
      ''';

      const cfg = CustomSiteConfig(
        id: 'rss_1',
        name: 'RssFeed',
        searchUrlTemplate: 'https://rss.example/rss?q={query}',
      );

      final results = await service.extractFromResponse(
        config: cfg,
        pageUri: Uri.parse('https://rss.example/rss?q=debian'),
        body: rss,
        contentType: 'application/rss+xml',
      );

      expect(results.length, equals(1));
      expect(results.first.title, equals('Debian.12.7.0.amd64.netinst.iso'));
      expect(results.first.torrentUrl, equals('https://rss.example/dl/debian.torrent'));
      expect(results.first.infoHash, equals(hash1));
      expect(results.first.seeders, equals(512));
    });

    test('auto-detects JSON search endpoints', () async {
      const jsonBody = '''
      {
        "results": [
          {
            "title": "Blender.Open.Movie.4K.HDR",
            "info_hash": "$hash2",
            "size_bytes": 4294967296,
            "seeders": 77,
            "leechers": 9
          }
        ]
      }
      ''';

      const cfg = CustomSiteConfig(
        id: 'json_1',
        name: 'JsonApi',
        searchUrlTemplate: 'https://api.example/search?q={query}',
      );

      final results = await service.extractFromResponse(
        config: cfg,
        pageUri: Uri.parse('https://api.example/search?q=blender'),
        body: jsonBody,
        contentType: 'application/json',
      );

      expect(results.length, equals(1));
      expect(results.first.title, equals('Blender.Open.Movie.4K.HDR'));
      expect(results.first.infoHash, equals(hash2));
      expect(results.first.seeders, equals(77));
      expect(results.first.leechers, equals(9));
      expect(results.first.magnetUrl, contains(hash2));
    });
  });

  group('CustomSiteConfig JSON import/export & LocalStorageService persistence', () {
    test('round-trips JSON export/import and persists in LocalStorageService', () async {
      final tmpDir = Directory.systemTemp.createTempSync('torrent_seeder_custom_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      const original = [
        CustomSiteConfig(
          id: 'site_1',
          name: 'OpenIndex',
          searchUrlTemplate: 'https://open.example/search?q={query}',
          followDetailPages: true,
          rowSelector: 'tr.item',
          titleSelector: 'td.title a',
        ),
      ];

      final exported = CustomSiteConfig.encodeListJson(original);
      final imported = CustomSiteConfig.decodeListJson(exported);
      expect(imported.length, equals(1));
      expect(imported.first.name, equals('OpenIndex'));
      expect(imported.first.followDetailPages, isTrue);
      expect(imported.first.rowSelector, equals('tr.item'));

      final storage = LocalStorageService(overrideDirectory: tmpDir);
      await storage.load();
      await storage.updateSettings(
        storage.settings.copyWith(enableSubsPlease: false, customSites: imported),
      );

      final reloaded = LocalStorageService(overrideDirectory: tmpDir);
      await reloaded.load();
      expect(reloaded.settings.enableSubsPlease, isFalse);
      expect(reloaded.settings.customSites.length, equals(1));
      expect(reloaded.settings.customSites.first.name, equals('OpenIndex'));
      expect(reloaded.settings.customSites.first.followDetailPages, isTrue);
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

  group('Multi-page pagination & automatic site analyzer', () {
    const hashA = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    const hashB = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
    const hashC = 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC';

    test('expands {page} and {page0} placeholders in buildSearchUri', () {
      expect(
        CustomSiteService.buildSearchUri(
          'https://example.org/search/{query}/{page}/',
          'ubuntu',
          page: 3,
        ).toString(),
        equals('https://example.org/search/ubuntu/3/'),
      );
      expect(
        CustomSiteService.buildSearchUri(
          'https://example.org/s?q={query}&p={page0}',
          'ubuntu',
          page: 2,
        ).toString(),
        equals('https://example.org/s?q=ubuntu&p=1'),
      );
    });

    test('detects next page links via rel="next", text label, and custom CSS selector', () {
      const cfg = CustomSiteConfig(
        id: 'p1',
        name: 'Site',
        searchUrlTemplate: 'https://site.example/search?q={query}',
      );
      final base = Uri.parse('https://site.example/search?q=ubuntu');

      expect(
        CustomSiteService.findNextPageUri(
          cfg,
          base,
          '<html><body><a rel="next" href="/search?q=ubuntu&page=2">Next</a></body></html>',
          currentPage: 1,
        ).toString(),
        equals('https://site.example/search?q=ubuntu&page=2'),
      );
      expect(
        CustomSiteService.findNextPageUri(
          cfg,
          base,
          '<html><body><div class="pager"><a href="/search?q=ubuntu&page=2">Suivant »</a></div></body></html>',
          currentPage: 1,
        ).toString(),
        equals('https://site.example/search?q=ubuntu&page=2'),
      );
      expect(
        CustomSiteService.findNextPageUri(
          cfg.copyWith(nextPageSelector: 'a.go-next'),
          base,
          '<html><body><a class="go-next" href="/p/2">More</a></body></html>',
          currentPage: 1,
        ).toString(),
        equals('https://site.example/p/2'),
      );
    });

    test('crawls multiple pages and deduplicates results across pages', () async {
      const page1Html = '''
      <html><body>
        <table>
          <tr>
            <td><a href="/t/1">Ubuntu.Page1.ISO</a></td>
            <td><a href="magnet:?xt=urn:btih:$hashA">M</a></td>
            <td><time datetime="2025-11-15">2025-11-15</time></td>
            <td>2.0 GB</td>
            <td class="seeders">100</td>
          </tr>
        </table>
        <a rel="next" href="/search?q=ubuntu&page=2">Next</a>
      </body></html>
      ''';
      const page2Html = '''
      <html><body>
        <table>
          <tr>
            <td><a href="/t/1">Ubuntu.Page1.ISO</a></td>
            <td><a href="magnet:?xt=urn:btih:$hashA">M</a></td>
            <td>2.0 GB</td>
            <td class="seeders">100</td>
          </tr>
          <tr>
            <td><a href="/t/2">Ubuntu.Page2.ISO</a></td>
            <td><a href="magnet:?xt=urn:btih:$hashB">M</a></td>
            <td>3.1 GB</td>
            <td class="seeders">55</td>
          </tr>
        </table>
        <a rel="next" href="/search?q=ubuntu&page=3">Next</a>
      </body></html>
      ''';
      const page3Html = '''
      <html><body>
        <table>
          <tr>
            <td><a href="/t/3">Ubuntu.Page3.ISO</a></td>
            <td><a href="magnet:?xt=urn:btih:$hashC">M</a></td>
            <td>1.5 GB</td>
            <td class="seeders">20</td>
          </tr>
        </table>
      </body></html>
      ''';

      const cfg = CustomSiteConfig(
        id: 'mp',
        name: 'MultiPageSite',
        searchUrlTemplate: 'https://multi.example/search?q={query}',
        maxPages: 3,
      );

      final visited = <String>[];
      final res = await service.testSite(
        cfg,
        testQuery: 'ubuntu',
        pageFetcher: (uri) async {
          visited.add(uri.toString());
          if (uri.queryParameters['page'] == '2') {
            return (statusCode: 200, body: page2Html, contentType: 'text/html');
          }
          if (uri.queryParameters['page'] == '3') {
            return (statusCode: 200, body: page3Html, contentType: 'text/html');
          }
          return (statusCode: 200, body: page1Html, contentType: 'text/html');
        },
      );

      expect(res.error, isNull);
      expect(res.pagesFetched, equals(3));
      expect(res.nextPageDetected, isTrue);
      expect(visited.length, equals(3));
      expect(res.results.length, equals(3));
      expect(res.results[0].publishedAt, equals('2025-11-15'));
      expect(res.results.map((r) => r.infoHash), containsAll([hashA, hashB, hashC]));
    });

    test('discoverSearchTemplateFromHtml finds search <form> and preserves hidden params', () {
      const homeHtml = '''
      <html>
        <head><title>OpenMirror - Free Torrents</title></head>
        <body>
          <form action="/find" method="get">
            <input type="hidden" name="cat" value="all" />
            <input type="search" name="s" placeholder="Search torrents..." />
          </form>
        </body>
      </html>
      ''';

      final res = CustomSiteService.discoverSearchTemplateFromHtml(
        Uri.parse('https://openmirror.example/'),
        homeHtml,
      );
      expect(res.siteName, equals('OpenMirror'));
      expect(res.template, equals('https://openmirror.example/find?cat=all&s={query}'));
    });

    test('analyzeWebsite auto-detects search form, 2-step detail magnet, and pagination', () async {
      const homeHtml = '''
      <html>
        <head><title>DeepIndex</title></head>
        <body>
          <form action="/search" method="get">
            <input type="text" name="q" placeholder="Search..." />
          </form>
        </body>
      </html>
      ''';
      const searchHtml = '''
      <html><body>
        <table>
          <tr>
            <td><a href="/torrent/ubuntu-24.html">Ubuntu.24.04.LTS</a></td>
            <td>4.2 GB</td>
            <td class="seeds">220</td>
          </tr>
        </table>
        <a rel="next" href="/search?q=ubuntu&page=2">Next</a>
      </body></html>
      ''';
      const detailHtml = '''
      <html><body>
        <h1>Ubuntu.24.04.LTS</h1>
        <a href="magnet:?xt=urn:btih:$hashA&dn=Ubuntu">Magnet</a>
      </body></html>
      ''';

      final analysis = await service.analyzeWebsite(
        'deepindex.example',
        sampleQuery: 'ubuntu',
        pageFetcher: (uri) async {
          if (uri.path == '/search') {
            return (statusCode: 200, body: searchHtml, contentType: 'text/html');
          }
          return (statusCode: 200, body: homeHtml, contentType: 'text/html');
        },
        detailFetcher: (uri) async => detailHtml,
      );

      expect(analysis.error, isNull);
      expect(analysis.detectedFormat, equals('HTML'));
      expect(analysis.sampleCount, equals(1));
      expect(analysis.usedTwoStep, isTrue);
      expect(analysis.hasPagination, isTrue);
      expect(analysis.suggestedConfig?.name, equals('DeepIndex'));
      expect(
        analysis.suggestedConfig?.searchUrlTemplate,
        equals('https://deepindex.example/search?q={query}'),
      );
      expect(analysis.suggestedConfig?.followDetailPages, isTrue);
      expect(analysis.suggestedConfig?.maxPages, equals(3));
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
}
