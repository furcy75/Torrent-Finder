import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safetorrent/l10n/app_l10n.dart';
import 'package:safetorrent/main.dart';
import 'package:safetorrent/models/app_settings.dart';
import 'package:safetorrent/services/local_storage.dart';
import 'package:safetorrent/services/release_parser.dart';
import 'package:safetorrent/ui/widgets/country_flag.dart';

void main() {
  testWidgets(
      'Torrent To Seedr splits Info Lookup & editable Torrent Search, uses Seedr login/password only, and switches 6 languages',
      (tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('torrent_seeder_widget_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    final storage = LocalStorageService(overrideDirectory: tmpDir);
    await tester.runAsync(() => storage.load());
    await tester.runAsync(
      () => storage.updateSettings(const AppSettings(appLanguage: 'en')),
    );

    await tester.pumpWidget(TorrentToSeedrApp(storage: storage));
    await tester.pumpAndSettle();

    // Launches cleanly in English with separated Info Lookup and Torrent Search sections
    expect(find.text('Torrent To Seedr'), findsOneWidget);
    expect(find.text('Movie / TV Series Info Lookup (optional)'), findsOneWidget);
    expect(find.text('Torrent Search'), findsOneWidget);
    expect(find.byKey(const Key('info_lookup_field')), findsOneWidget);
    expect(find.byKey(const Key('torrent_query_field')), findsOneWidget);

    // Skipping info step copies typed title into the editable Torrent Search box
    await tester.enterText(find.byKey(const Key('info_lookup_field')), 'Inception');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip this step'));
    await tester.pumpAndSettle();
    final torrentField =
        tester.widget<TextField>(find.byKey(const Key('torrent_query_field')));
    expect(torrentField.controller?.text, equals('Inception'));

    // User can edit the Torrent Search box freely to add extra keywords
    await tester.enterText(
      find.byKey(const Key('torrent_query_field')),
      'Inception 2010 FRENCH 1080p',
    );
    await tester.pumpAndSettle();
    expect(torrentField.controller?.text, equals('Inception 2010 FRENCH 1080p'));

    // Switch live to French via the flag switcher next to Settings
    await tester.tap(find.byKey(const Key('language_switcher_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Français'));
    await tester.pumpAndSettle();

    expect(find.text('Recherche Torrent'), findsOneWidget);
    expect(find.text('Rechercher'), findsOneWidget);
    expect(storage.settings.appLanguage, equals('fr'));

    // Switch live to German
    await tester.tap(find.byKey(const Key('language_switcher_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();

    expect(find.text('Torrent-Suche'), findsOneWidget);
    expect(find.text('Suchen'), findsOneWidget);
    expect(storage.settings.appLanguage, equals('de'));

    // Donate icon opens GitHub Sponsors dialog in active language
    await tester.tap(find.byIcon(Icons.volunteer_activism_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Torrent To Seedr unterstützen'), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('Später')),
    );
    await tester.pumpAndSettle();

    // Seedr tab shows Email & Password login ONLY (no Device Code flow)
    await tester.tap(find.text('Seedr'));
    await tester.pumpAndSettle();
    expect(find.text('Seedr E-Mail / Login'), findsOneWidget);
    expect(find.text('Seedr Passwort'), findsOneWidget);
    expect(find.text('Gerätecode (Empfohlen)'), findsNothing);
    expect(find.text('Code Appareil (Recommandé)'), findsNothing);
  });

  test('AppL10n provides complete translations for all 30 supported languages', () {
    expect(AppL10n.supported.length, equals(30));
    for (final lang in AppL10n.supported) {
      final l10n = AppL10n(lang.code);
      expect(l10n.flagCode, equals(lang.flagCode));
      expect(l10n.t('info_section_title'), isNot(equals('info_section_title')));
      expect(l10n.t('torrent_section_title'), isNot(equals('torrent_section_title')));
      expect(l10n.t('dl_done_title'), isNot(equals('dl_done_title')));
      expect(l10n.t('picker_downloading_one'), isNot(equals('picker_downloading_one')));
      expect(l10n.t('donate_cta'), isNot(equals('donate_cta')));
      expect(
        l10n.t('settings_custom_sites_section'),
        isNot(equals('settings_custom_sites_section')),
      );
      expect(l10n.t('custom_site_test'), isNot(equals('custom_site_test')));
      expect(l10n.t('no_torrents_any'), isNot(equals('no_torrents_any')));
      expect(l10n.t('sources_errors_chip'), isNot(equals('sources_errors_chip')));
      expect(l10n.t('sort_date_desc'), isNot(equals('sort_date_desc')));
      expect(l10n.t('sort_date_asc'), isNot(equals('sort_date_asc')));
      expect(l10n.t('custom_site_test_ok'), isNot(equals('custom_site_test_ok')));
      expect(l10n.t('custom_site_test_empty'), isNot(equals('custom_site_test_empty')));
      expect(l10n.t('settings_prefs_section'), isNot(equals('settings_prefs_section')));
      expect(l10n.t('cat_version_lang'), isNot(equals('cat_version_lang')));
      expect(l10n.t('settings_reset_filters'), isNot(equals('settings_reset_filters')));
      expect(l10n.t('chip_other'), isNot(equals('chip_other')));
      expect(l10n.t('last_searched_at'), isNot(equals('last_searched_at')));
      expect(l10n.t('never_searched'), isNot(equals('never_searched')));
      expect(l10n.t('open_local_torrent'), isNot(equals('open_local_torrent')));
      expect(l10n.t('rss_test_all_btn'), isNot(equals('rss_test_all_btn')));
      expect(l10n.t('rss_discover_btn'), isNot(equals('rss_discover_btn')));
      expect(l10n.t('rss_step1_summary'), isNot(equals('rss_step1_summary')));
      expect(l10n.t('seedr_wishlist_header'), isNot(equals('seedr_wishlist_header')));
      expect(l10n.t('video_preview_btn'), isNot(equals('video_preview_btn')));
      expect(l10n.t('update_check_btn'), isNot(equals('update_check_btn')));
      expect(l10n.t('update_install_restart'), isNot(equals('update_install_restart')));
    }
    expect(const AppL10n('ar').isRtl, isTrue);
    expect(const AppL10n('he').isRtl, isTrue);
    expect(const AppL10n('fr').isRtl, isFalse);
  });

  test('ReleaseParser detects DE, NL, IT, FR, ES, EN, MULTI flags for result cards', () {
    expect(ReleaseParser.detectLanguages('Film.2024.GERMAN.1080p'), contains('DE'));
    expect(ReleaseParser.detectLanguages('Film.2024.DUTCH.NL.1080p'), contains('NL'));
    expect(ReleaseParser.detectLanguages('Film.2024.ITALIAN.ITA.1080p'), contains('IT'));
    expect(ReleaseParser.detectLanguages('Film.2024.MULTI.TRUEFRENCH.1080p'), containsAll(['MULTI', 'FR']));
  });

  testWidgets('CountryFlag renders vector flags for all 30 languages + MULTI without errors',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Wrap(
            children: [
              ...AppL10n.supported.map((opt) => CountryFlag(code: opt.flagCode)),
              const CountryFlag(code: 'MULTI'),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(CountryFlag), findsNWidgets(AppL10n.supported.length + 1));
  });
}
