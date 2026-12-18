import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/core/widgets/tv_focusable.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/stremio_addon.dart';
import 'package:kroma_tv/data/models/vod_audio_subtitle_pref.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/media_metadata_service.dart';
import 'package:kroma_tv/data/services/stremio_addon_service.dart';
import 'package:kroma_tv/features/addons/stremio_addons_dialog.dart';
import 'package:kroma_tv/features/addons/stremio_streams_dialog.dart';
import 'package:kroma_tv/features/player_screen/widgets/audio_subtitle_dialog.dart';
import 'package:kroma_tv/features/player_screen/widgets/quick_search_overlay.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:kroma_tv/player/vod_stream_headers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _manifestJson({
  String id = 'torrentio',
  String name = 'Torrentio',
  List<Object?> resources = const ['stream'],
  List<String> types = const ['movie', 'series'],
}) =>
    jsonEncode({
      'id': id,
      'name': name,
      'version': '0.0.1',
      'description': 'Enlaces directos con debrid',
      'resources': resources,
      'types': types,
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Stremio addon manifest & persistence', () {
    test('validates manifest, persists addon and hides manifest URL tokens',
        () async {
      const secret = 'SECRET_DEBRID_KEY_123';
      const manifestUrl = 'https://torrentio.test/$secret/manifest.json';
      final mock = MockClient((req) async {
        expect(req.url.toString(), manifestUrl);
        return http.Response(_manifestJson(), 200);
      });

      final addon = await StremioAddonService.instance.addAddon(
        manifestUrl,
        httpClient: mock,
        timeout: const Duration(seconds: 1),
      );

      expect(addon.id, 'torrentio');
      expect(addon.name, 'Torrentio');
      expect(addon.supportsStream, isTrue);
      expect(addon.supportsMovies, isTrue);
      expect(addon.maskedManifestUrl, contains('torrentio.test'));
      expect(addon.maskedManifestUrl, isNot(contains(secret)));
      expect(addon.streamUriForMovie('tt1234567').toString(),
          'https://torrentio.test/$secret/stream/movie/tt1234567.json');

      final loaded = await StremioAddonService.instance.loadAddons();
      expect(loaded.length, 1);
      expect(loaded.single.manifestUrl, manifestUrl);

      await StremioAddonService.instance.removeAddon(manifestUrl);
      expect(await StremioAddonService.instance.loadAddons(), isEmpty);
    });

    test('rejects non-Xtream-style invalid manifests and strips secrets from errors',
        () async {
      const secret = 'PRIVATE_API_KEY_999';
      await expectLater(
        StremioAddonService.instance.addAddon(
          'ftp://addon.test/$secret/manifest.json',
        ),
        throwsA(
          isA<StremioAddonException>().having(
            (e) => e.message,
            'message',
            isNot(contains(secret)),
          ),
        ),
      );

      final noStream = MockClient(
        (_) async => http.Response(
          _manifestJson(resources: const ['catalog']),
          200,
        ),
      );
      await expectLater(
        StremioAddonService.instance.addAddon(
          'https://addon.test/$secret/manifest.json',
          httpClient: noStream,
        ),
        throwsA(
          isA<StremioAddonException>().having(
            (e) => e.message,
            'message',
            contains('recurso de streams'),
          ),
        ),
      );

      final httpError = MockClient((_) async => http.Response('down', 503));
      await expectLater(
        StremioAddonService.instance.addAddon(
          'https://addon.test/$secret/manifest.json',
          httpClient: httpError,
        ),
        throwsA(
          isA<StremioAddonException>().having(
            (e) => e.message,
            'message',
            allOf(contains('HTTP 503'), isNot(contains(secret))),
          ),
        ),
      );
    });

    test('re-adding same addon id replaces previous configuration', () async {
      final mock = MockClient(
        (_) async => http.Response(_manifestJson(), 200),
      );
      await StremioAddonService.instance.addAddon(
        'https://torrentio.test/KEY_OLD/manifest.json',
        httpClient: mock,
      );
      await StremioAddonService.instance.addAddon(
        'https://torrentio.test/KEY_NEW/manifest.json',
        httpClient: mock,
      );
      final loaded = await StremioAddonService.instance.loadAddons();
      expect(loaded.length, 1);
      expect(loaded.single.manifestUrl, contains('KEY_NEW'));
    });

    test('uses manifest stream templates when provided', () {
      final addon = StremioAddon.fromManifest(
        {
          'id': 'custom',
          'name': 'Custom',
          'resources': [
            {
              'name': 'stream',
              'template': 'https://cdn.addon.test/play/{type}/{id}.json',
            },
          ],
          'types': ['movie'],
        },
        'https://cdn.addon.test/manifest.json',
      );
      expect(addon.supportsMovies, isTrue);
      expect(
        addon.streamUriForMovie('tt7654321').toString(),
        'https://cdn.addon.test/play/movie/tt7654321.json',
      );
    });
  });

  group('Stremio stream parsing & filtering', () {
    final addon = StremioAddon.fromManifest(
      {
        'id': 'torrentio',
        'name': 'Torrentio',
        'resources': ['stream'],
        'types': ['movie'],
      },
      'https://torrentio.test/KEY/manifest.json',
    );

    test('keeps only direct http/https links and preserves headers', () async {
      final mock = MockClient((req) async {
        expect(req.url.path, '/KEY/stream/movie/tt1234567.json');
        return http.Response(
          jsonEncode({
            'streams': [
              {
                'name': 'Torrentio\n1080p',
                'title': 'Pelicula.1080p.BluRay.mkv\n2.1 GB',
                'description': 'Calidad alta',
                'url': 'https://debrid.test/video/1',
                'behaviorHints': {
                  'headers': {
                    'Referer': 'https://ref.test/',
                    'User-Agent': 'AddonPlayer/1.0',
                  },
                },
              },
              {
                'name': 'Torrent',
                'url': 'magnet:?xt=urn:btih:deadbeef',
                'infoHash': 'deadbeef',
              },
              {
                'name': 'Hashed',
                'url': 'https://debrid.test/video/2',
                'infoHash': 'deadbeef',
              },
              {
                'name': 'Torrent file',
                'url': 'https://debrid.test/file.torrent',
              },
              {
                'name': 'FTP',
                'url': 'ftp://debrid.test/video.mp4',
              },
              {
                'name': 'HTTP directo',
                'title': '720p',
                'url': 'http://debrid.test/video/3.mp4',
                'headers': {'X-Token': 'abc'},
              },
            ],
          }),
          200,
        );
      });

      final sources = await StremioAddonService.instance.fetchStreamsFromAddon(
        addon,
        imdbId: 'tt1234567',
        httpClient: mock,
      );
      expect(sources.length, 2);
      expect(sources[0].url, 'https://debrid.test/video/1');
      expect(sources[0].addonName, 'Torrentio');
      expect(sources[0].title, contains('1080p'));
      expect(sources[0].description, 'Calidad alta');
      expect(sources[0].headers['Referer'], 'https://ref.test/');
      expect(sources[0].headers['User-Agent'], 'AddonPlayer/1.0');
      expect(sources[1].url, 'http://debrid.test/video/3.mp4');
      expect(sources[1].headers['X-Token'], 'abc');
    });

    test('reports failed addons while keeping links from healthy addons',
        () async {
      final good = StremioAddon.fromManifest(
        {
          'id': 'good',
          'name': 'Bueno',
          'resources': ['stream'],
          'types': ['movie'],
        },
        'https://good.test/manifest.json',
      );
      final bad = StremioAddon.fromManifest(
        {
          'id': 'bad',
          'name': 'Caido',
          'resources': ['stream'],
          'types': ['movie'],
        },
        'https://bad.test/manifest.json',
      );
      final mock = MockClient((req) async {
        if (req.url.host == 'good.test') {
          return http.Response(
            jsonEncode({
              'streams': [
                {'name': 'OK', 'url': 'https://good.test/stream.mp4'},
              ],
            }),
            200,
          );
        }
        return http.Response('error', 500);
      });
      final result = await StremioAddonService.instance.fetchStreamsForAddons(
        addons: [bad, good],
        imdbId: 'tt1234567',
        httpClient: mock,
      );
      expect(result.sources.single.url, 'https://good.test/stream.mp4');
      expect(result.failedAddons, ['Caido']);
    });
  });

  group('MediaMetadataService Cinemeta movie search', () {
    test('searches only movie catalog and returns movie results', () async {
      final calls = <Uri>[];
      final mock = MockClient((req) async {
        calls.add(req.url);
        return http.Response(
          jsonEncode({
            'metas': [
              {
                'id': 'tt0133093',
                'name': 'Matrix',
                'releaseInfo': '1999',
                'poster': 'https://img.test/matrix.jpg',
                'description': 'Neo descubre la verdad.',
                'imdbRating': '8.7',
              },
              {
                'id': 'tt9999999',
                'type': 'series',
                'name': 'Serie no permitida',
              },
              {
                'id': 'tt1234567',
                'type': 'movie',
                'name': 'Otra película',
                'releaseInfo': '2020-05-01',
              },
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final movies =
          await MediaMetadataService.instance.searchCinemetaMovies(
        'matrix',
        httpClient: mock,
      );
      expect(calls.length, 1);
      expect(calls.single.path, contains('/catalog/movie/'));
      expect(calls.single.toString(), isNot(contains('/catalog/series/')));
      expect(movies.map((m) => m.imdbId).toList(), ['tt0133093', 'tt1234567']);
      expect(movies.first.name, 'Matrix');
      expect(movies.first.year, 1999);
      expect(movies.first.imdbRating, 8.7);
    });

    test('surfaces Cinemeta errors for the widget error state', () async {
      final mock = MockClient((_) async => http.Response('down', 502));
      await expectLater(
        MediaMetadataService.instance.searchCinemetaMovies(
          'matrix',
          httpClient: mock,
        ),
        throwsA(isA<MediaMetadataException>()),
      );
    });
  });

  group('External stream headers binding', () {
    VodItem externalMovie(String url) => VodItem(
          playlistId: 0,
          contentType: MediaContentType.movie,
          title: 'Matrix',
          cleanTitle: 'Matrix',
          normalizedTitle: 'matrix',
          groupName: 'Addons externos',
          streamUrl: url,
          metadataFetched: true,
        );

    VodItem iptvMovie(int id) => VodItem(
          id: id,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Pelicula IPTV',
          cleanTitle: 'Pelicula IPTV',
          normalizedTitle: 'pelicula iptv',
          groupName: 'Peliculas',
          streamUrl: 'https://iptv.test/movie/$id.mp4',
        );

    test('retry and software fallback keep external headers; next IPTV play does not inherit them',
        () {
      final headers = VodExtraHeaders();
      final external = externalMovie('https://debrid.test/watch/1');
      const original = {
        'User-Agent': 'AddonUA/1.0',
        'Referer': 'https://ref.test/',
        'X-Debrid-Token': 'secret-token',
      };

      final initial = headers.resolve(external, explicit: original);
      expect(initial['X-Debrid-Token'], 'secret-token');

      // Retry and software fallback call playVod without explicit headers.
      final retry = headers.resolve(external);
      final fallback = headers.resolve(external);
      expect(retry, equals(initial));
      expect(fallback, equals(initial));
      expect(fallback['X-Debrid-Token'], 'secret-token');

      // A later IPTV VOD item starts clean.
      final iptv = iptvMovie(42);
      final iptvHeaders = headers.resolve(iptv);
      expect(iptvHeaders, isEmpty);
      expect(iptvHeaders.containsKey('X-Debrid-Token'), isFalse);

      // Returning to the old external item without re-binding stays clean.
      final staleExternal = headers.resolve(external);
      expect(staleExternal, isEmpty);
    });

    test('clear resets active headers when switching to live TV', () {
      final headers = VodExtraHeaders();
      final external = externalMovie('https://debrid.test/watch/1');
      headers.resolve(external, explicit: const {'X-Token': 'abc'});
      headers.clear();
      expect(headers.resolve(external), isEmpty);
    });
  });

  group('Addons UI widgets', () {
    testWidgets('QuickSearch shows external movie results and loading/error/empty',
        (tester) async {
      final completer = Completer<List<CinemetaMovie>>();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (_) async => const UnifiedSearchResults(),
                cinemetaSearchOverride: (_) => completer.future,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'matrix');
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pump();
      expect(find.text('Buscando películas en addons...'), findsOneWidget);

      completer.complete(const [
        CinemetaMovie(
          imdbId: 'tt0133093',
          name: 'Matrix',
          year: 1999,
          imdbRating: 8.7,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('En addons'), findsOneWidget);
      expect(find.text('Matrix'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quick_search_tab_addons')),
        findsNothing,
      );
      expect(
        find.textContaining('Resultados externos de Cinemeta'),
        findsOneWidget,
      );

      // Remote D-pad can move focus into the external block and open streams.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'QuickSearchExternalFirst',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No hay addons instalados'),
        findsOneWidget,
      );
    });

    testWidgets('QuickSearch external error can retry and empty state is clear',
        (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (_) async => const UnifiedSearchResults(),
                cinemetaSearchOverride: (_) async {
                  calls++;
                  if (calls == 1) {
                    throw const MediaMetadataException('fallo');
                  }
                  return const [];
                },
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'inexistente');
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No se pudo buscar en Cinemeta'),
        findsOneWidget,
      );
      expect(find.text('Reintentar'), findsOneWidget);

      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(
        find.textContaining('Sin resultados de películas en addons'),
        findsOneWidget,
      );
    });

    testWidgets('StremioAddonsDialog adds list and removes masked addon',
        (tester) async {
      const secret = 'KEY_SECRETA_777';
      final mock = MockClient((req) async {
        return http.Response(_manifestJson(), 200);
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: StremioAddonsDialog(
              httpClient: mock,
              validationTimeout: const Duration(seconds: 1),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Instalados (0)'), findsOneWidget);
      expect(
        tester.widget<TvTextField>(find.byType(TvTextField)).obscureText,
        isTrue,
      );

      await tester.tap(find.text('URL del manifest'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).obscureText,
        isTrue,
      );
      await tester.enterText(
        find.byType(EditableText),
        'https://torrentio.test/$secret/manifest.json',
      );
      await tester.tap(find.text('Añadir addon'));
      await tester.pumpAndSettle();

      expect(find.text('Instalados (1)'), findsOneWidget);
      expect(find.text('Torrentio'), findsOneWidget);
      expect(find.textContaining(secret), findsNothing);
      expect(find.textContaining('torrentio.test'), findsOneWidget);

      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();
      expect(find.text('Instalados (0)'), findsOneWidget);
      expect(
        await StremioAddonService.instance.loadAddons(),
        isEmpty,
      );
    });

    testWidgets('StremioStreamsDialog lists https links and plays with headers',
        (tester) async {
      final addon = await StremioAddonService.instance.addAddon(
        'https://torrentio.test/manifest.json',
        httpClient: MockClient(
          (_) async => http.Response(_manifestJson(), 200),
        ),
      );
      expect(addon.id, 'torrentio');
      StremioStreamSource? played;
      final streamMock = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'streams': [
              {
                'name': 'Torrentio 1080p',
                'title': 'Matrix.1080p.mkv · 2 GB',
                'url': 'https://debrid.test/watch/1',
                'behaviorHints': {
                  'headers': {'Referer': 'https://ref.test/'},
                },
              },
              {'name': 'Magnet', 'url': 'magnet:?xt=urn:btih:abcd'},
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => StremioStreamsDialog(
                        movie: const CinemetaMovie(
                          imdbId: 'tt0133093',
                          name: 'Matrix',
                          year: 1999,
                        ),
                        httpClient: streamMock,
                        onPlay: (source) async => played = source,
                      ),
                    );
                  },
                  child: const Text('Abrir enlaces'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir enlaces'));
      await tester.pumpAndSettle();

      expect(find.text('Matrix.1080p.mkv · 2 GB'), findsOneWidget);
      expect(find.textContaining('Torrentio'), findsWidgets);
      expect(find.text('Magnet'), findsNothing);
      expect(find.textContaining('1 enlace https directo'), findsOneWidget);

      await tester.tap(find.text('Matrix.1080p.mkv · 2 GB'));
      await tester.pumpAndSettle();
      expect(played?.url, 'https://debrid.test/watch/1');
      expect(played?.headers['Referer'], 'https://ref.test/');
    });
  });

  group('Stremio subtitle addons', () {
    test('accepts subtitle-only and dual addons with standard and template URLs',
        () async {
      final mock = MockClient((req) async {
        if (req.url.host == 'subs.test') {
          return http.Response(
            _manifestJson(
              id: 'opensubs',
              name: 'OpenSubtitles',
              resources: const ['subtitles'],
              types: const ['movie'],
            ),
            200,
          );
        }
        return http.Response('not found', 404);
      });
      final addon = await StremioAddonService.instance.addAddon(
        'https://subs.test/KEY_SUB/manifest.json',
        httpClient: mock,
      );
      expect(addon.supportsSubtitles, isTrue);
      expect(addon.supportsStream, isFalse);
      expect(addon.supportsMovies, isTrue);
      expect(addon.maskedManifestUrl, isNot(contains('KEY_SUB')));
      expect(
        addon.subtitleUriForMovie('tt0133093').toString(),
        'https://subs.test/KEY_SUB/subtitles/movie/tt0133093.json',
      );
      final loaded = await StremioAddonService.instance.loadAddons();
      expect(loaded.length, 1);
      expect(loaded.single.supportsSubtitles, isTrue);
      await StremioAddonService.instance.removeAddon(addon.manifestUrl);
      expect(await StremioAddonService.instance.loadAddons(), isEmpty);

      final dual = StremioAddon.fromManifest(
        {
          'id': 'dual',
          'name': 'Dual',
          'resources': [
            'stream',
            {
              'name': 'subtitles',
              'template': 'https://cdn.subs.test/{type}/{id}.json',
            },
          ],
          'types': ['movie'],
        },
        'https://dual.test/manifest.json',
      );
      expect(dual.supportsStream, isTrue);
      expect(dual.supportsSubtitles, isTrue);
      expect(
        dual.streamUriForMovie('tt0133093').toString(),
        'https://dual.test/stream/movie/tt0133093.json',
      );
      expect(
        dual.subtitleUriForMovie('tt0133093').toString(),
        'https://cdn.subs.test/movie/tt0133093.json',
      );

      final topLevelTemplate = StremioAddon.fromManifest(
        {
          'id': 'subs-only',
          'name': 'Subs',
          'resources': ['subtitles'],
          'types': ['movie'],
          'subtitleUrlTemplate': 'https://tpl.test/subs/{imdbId}.json',
        },
        'https://subs.test/manifest.json',
      );
      expect(
        topLevelTemplate.subtitleUriForMovie('tt123').toString(),
        'https://tpl.test/subs/tt123.json',
      );
    });

    test('fetches subtitles with headers, language and id and ignores invalid entries',
        () async {
      final addon = StremioAddon.fromManifest(
        {
          'id': 'opensubtitles',
          'name': 'OpenSubtitles',
          'resources': ['subtitles'],
          'types': ['movie'],
        },
        'https://opensubs.test/KEY/manifest.json',
      );
      final mock = MockClient((req) async {
        expect(req.url.path, '/KEY/subtitles/movie/tt0133093.json');
        return http.Response(
          jsonEncode({
            'subtitles': [
              {
                'id': 'es-1',
                'url': 'https://subs.test/es.srt',
                'lang': 'spa',
                'headers': {'X-Sub': '1'},
                'behaviorHints': {
                  'headers': {'Referer': 'https://ref.test/'},
                },
              },
              {
                'id': 'en-1',
                'url': 'https://subs.test/en.srt',
                'lang': 'eng',
              },
              {'id': 'magnet', 'url': 'magnet:?xt=urn:btih:1', 'lang': 'es'},
              {'id': 'ftp', 'url': 'ftp://subs.test/es.srt', 'lang': 'es'},
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final subtitles =
          await StremioAddonService.instance.fetchSubtitlesFromAddon(
        addon,
        imdbId: 'tt0133093',
        httpClient: mock,
      );
      expect(subtitles.length, 2);
      expect(subtitles[0].id, 'es-1');
      expect(subtitles[0].language, 'spa');
      expect(subtitles[0].languageLabel, 'Español');
      expect(subtitles[0].displayLabel, 'Español · OpenSubtitles');
      expect(subtitles[0].headers['X-Sub'], '1');
      expect(subtitles[0].headers['Referer'], 'https://ref.test/');
      expect(subtitles[1].id, 'en-1');
      expect(subtitles[1].languageLabel, 'Inglés');
    });

    test('reports failed subtitle addons while keeping healthy ones', () async {
      final good = StremioAddon.fromManifest(
        {
          'id': 'good',
          'name': 'Bueno',
          'resources': ['subtitles'],
          'types': ['movie'],
        },
        'https://good.test/manifest.json',
      );
      final bad = StremioAddon.fromManifest(
        {
          'id': 'bad',
          'name': 'Caido',
          'resources': ['subtitles'],
          'types': ['movie'],
        },
        'https://bad.test/manifest.json',
      );
      final mock = MockClient((req) async {
        if (req.url.host == 'good.test') {
          return http.Response(
            jsonEncode({
              'subtitles': [
                {
                  'id': 'es',
                  'url': 'https://good.test/es.srt',
                  'lang': 'spa',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('error', 500);
      });
      final result = await StremioAddonService.instance.fetchSubtitlesForAddons(
        addons: [bad, good],
        imdbId: 'tt0133093',
        httpClient: mock,
      );
      expect(result.subtitles.single.id, 'es');
      expect(result.failedAddons, ['Caido']);
    });

    test('downloads subtitle data with headers and surfaces HTTP errors',
        () async {
      const source = StremioSubtitleSource(
        addonId: 'opensubs',
        addonName: 'OpenSubtitles',
        url: 'https://subs.test/es.srt',
        language: 'spa',
        id: 'es-1',
        headers: {'X-Sub': '1'},
      );
      final mock = MockClient((req) async {
        expect(req.headers['X-Sub'], '1');
        return http.Response(
          '1\n00:00:01,000 --> 00:00:03,000\nHola',
          200,
          headers: const {'content-type': 'text/plain; charset=utf-8'},
        );
      });
      final data = await StremioAddonService.instance.fetchSubtitleData(
        source,
        httpClient: mock,
      );
      expect(data, contains('Hola'));

      await expectLater(
        StremioAddonService.instance.fetchSubtitleData(
          source,
          httpClient: MockClient((_) async => http.Response('no', 403)),
        ),
        throwsA(isA<StremioAddonException>()),
      );
    });
  });

  group('External subtitles resolution', () {
    test('external playback auto-enables embedded Spanish subs only when audio is not Spanish',
        () {
      final englishAudioTracks = Tracks(
        audio: [const AudioTrack('1', 'English', 'en')],
        subtitle: [
          const SubtitleTrack('10', 'Español', 'es'),
          const SubtitleTrack('11', 'English', 'en'),
        ],
      );
      final englishSel =
          VodTrackMatcher.resolveForExternalPlayback(englishAudioTracks);
      expect(englishSel.subtitle.id, '10');

      final spanishAudioTracks = Tracks(
        audio: [const AudioTrack('2', 'Castellano', 'es-ES')],
        subtitle: [const SubtitleTrack('10', 'Español', 'es')],
      );
      expect(
        VodTrackMatcher.resolveForExternalPlayback(spanishAudioTracks)
            .subtitle
            .id,
        'no',
      );

      // IPTV keeps its explicit Spanish + no-subtitles default.
      expect(
        VodTrackMatcher.resolveForPreset(
          VodAudioSubtitlePreset.spanishSpainNoSubs,
          englishAudioTracks,
        ).subtitle.id,
        'no',
      );
    });

    test('external presets choose embedded or addon subtitles by language', () {
      final tracks = Tracks(
        audio: [
          const AudioTrack('1', 'English', 'en'),
          const AudioTrack('2', 'Castellano', 'es-ES'),
        ],
        subtitle: [const SubtitleTrack('11', 'English', 'en')],
      );
      const addonSubtitles = [
        StremioSubtitleSource(
          addonId: 'opensubs',
          addonName: 'OpenSubtitles',
          url: 'https://subs.test/es.srt',
          language: 'spa',
          id: 'es-1',
        ),
        StremioSubtitleSource(
          addonId: 'opensubs',
          addonName: 'OpenSubtitles',
          url: 'https://subs.test/en.srt',
          language: 'eng',
          id: 'en-1',
        ),
      ];

      final esPlan = VodTrackMatcher.resolveForExternalPreset(
        VodAudioSubtitlePreset.englishSpanishSubs,
        tracks,
        addonSubtitles,
      );
      expect(esPlan.audio?.id, '1');
      expect(esPlan.embeddedSubtitle, isNull);
      expect(esPlan.addonSubtitle?.id, 'es-1');
      expect(esPlan.missingSubtitle, isFalse);

      final enPlan = VodTrackMatcher.resolveForExternalPreset(
        VodAudioSubtitlePreset.englishEnglishSubs,
        tracks,
        addonSubtitles,
      );
      expect(enPlan.audio?.id, '1');
      // Embedded English exists, so it wins over the addon copy.
      expect(enPlan.embeddedSubtitle?.id, '11');
      expect(enPlan.addonSubtitle, isNull);
      expect(enPlan.missingSubtitle, isFalse);

      final noSubsPlan = VodTrackMatcher.resolveForExternalPreset(
        VodAudioSubtitlePreset.spanishSpainNoSubs,
        tracks,
        addonSubtitles,
      );
      expect(noSubsPlan.audio?.id, '2');
      expect(noSubsPlan.embeddedSubtitle, isNull);
      expect(noSubsPlan.addonSubtitle, isNull);
    });
  });

  group('External playback metadata', () {
    test('playExternalStream keeps Cinemeta metadata and headers in transient movie',
        () async {
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider
              .overrideWith(_TestExternalPlaybackController.new),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(kromaControllerProvider.notifier)
          as _TestExternalPlaybackController;
      await ctrl.playExternalStream(
        title: 'Primetime',
        url: 'https://debrid.test/primetime.mkv',
        headers: const {'X-Debrid-Token': 'tok'},
        imdbId: 'tt7654321',
        year: 2026,
        posterUrl: 'https://img.test/primetime.jpg',
        description: 'Sinopsis de Primetime',
        imdbRating: 7.8,
      );
      final item = ctrl.played!;
      expect(item.id, isNull);
      expect(item.contentType, MediaContentType.movie);
      expect(item.imdbId, 'tt7654321');
      expect(item.year, 2026);
      expect(item.posterUrl, 'https://img.test/primetime.jpg');
      expect(item.plot, 'Sinopsis de Primetime');
      expect(item.imdbRating, 7.8);
      expect(ctrl.headers!['X-Debrid-Token'], 'tok');
    });
  });

  group('QuickSearch Addons tab', () {
    testWidgets('shows IPTV and addon results together and is D-pad navigable',
        (tester) async {
      await StremioAddonService.instance.addAddon(
        'https://torrentio.test/KEY/manifest.json',
        httpClient: MockClient(
          (_) async => http.Response(
            _manifestJson(
              id: 'torrentio',
              name: 'Torrentio',
              resources: const ['stream'],
              types: const ['movie'],
            ),
            200,
          ),
        ),
      );
      var externalCalls = 0;
      String? searchedQuery;
      StremioStreamSource? playedSource;
      CinemetaMovie? playedMovie;
      final externalCompleter = Completer<List<CinemetaMovie>>();
      const iptvMovie = VodItem(
        id: 55,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Prime Time (2026)',
        cleanTitle: 'Prime Time',
        normalizedTitle: 'prime time',
        groupName: 'Peliculas',
        streamUrl: 'https://iptv.test/prime.mp4',
        year: 2026,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (_) async =>
                    const UnifiedSearchResults(movies: [iptvMovie]),
                cinemetaSearchOverride: (q) {
                  externalCalls++;
                  searchedQuery = q;
                  return externalCompleter.future;
                },
                stremioHttpClient: MockClient(
                  (_) async => http.Response(
                    jsonEncode({
                      'streams': [
                        {
                          'name': 'Torrentio 1080p',
                          'title': 'Primetime.2026.mkv',
                          'url': 'https://debrid.test/primetime',
                        },
                      ],
                    }),
                    200,
                    headers: const {
                      'content-type': 'application/json; charset=utf-8',
                    },
                  ),
                ),
                onPlayStremioStream: (source, movie) async {
                  playedSource = source;
                  playedMovie = movie;
                },
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'primetime');
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      // Addons are queried even though IPTV already returned "Prime Time".
      expect(externalCalls, 1);
      expect(searchedQuery, 'primetime');
      expect(find.text('Prime Time'), findsOneWidget);
      expect(find.text('Primetime'), findsNothing);
      expect(
        find.byKey(const ValueKey('quick_search_tab_addons')),
        findsOneWidget,
      );

      // Remote: down to results, up to tabs, left switches to Addons with focus.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'QuickSearchResults',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'QuickSearchTab_all',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'QuickSearchTab_addons',
      );
      expect(
        find.text('Buscando películas en addons...'),
        findsOneWidget,
      );
      expect(find.text('Prime Time'), findsNothing);

      externalCompleter.complete(const [
        CinemetaMovie(
          imdbId: 'tt7654321',
          name: 'Primetime',
          year: 2026,
          imdbRating: 7.2,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Primetime'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'QuickSearchExternalFirst',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Primetime.2026.mkv'), findsOneWidget);
      await tester.tap(find.text('Primetime.2026.mkv'));
      await tester.pumpAndSettle();
      expect(playedMovie?.imdbId, 'tt7654321');
      expect(playedSource?.url, 'https://debrid.test/primetime');
    });

    testWidgets('Addons tab stays active across query changes',
        (tester) async {
      await StremioAddonService.instance.addAddon(
        'https://torrentio.test/KEY/manifest.json',
        httpClient: MockClient(
          (_) async => http.Response(
            _manifestJson(
              id: 'torrentio',
              name: 'Torrentio',
              resources: const ['stream'],
              types: const ['movie'],
            ),
            200,
          ),
        ),
      );
      final queries = <String>[];
      const iptvMovie = VodItem(
        id: 56,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Prime Time (2026)',
        cleanTitle: 'Prime Time',
        normalizedTitle: 'prime time',
        groupName: 'Peliculas',
        streamUrl: 'https://iptv.test/prime2.mp4',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (_) async =>
                    const UnifiedSearchResults(movies: [iptvMovie]),
                cinemetaSearchOverride: (q) async {
                  queries.add(q);
                  return [
                    CinemetaMovie(
                      imdbId: 'tt0000001',
                      name: q == 'matrix' ? 'Matrix' : 'Dune',
                    ),
                  ];
                },
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'matrix');
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick_search_tab_addons')));
      await tester.pumpAndSettle();
      expect(find.text('Matrix'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'dune');
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pumpAndSettle();
      expect(queries, ['matrix', 'dune']);
      expect(find.text('Dune'), findsOneWidget);
      expect(find.text('Prime Time'), findsNothing);
    });
  });

  testWidgets('Addons tab shows error, retry and empty states with IPTV results',
      (tester) async {
    await StremioAddonService.instance.addAddon(
      'https://torrentio.test/KEY/manifest.json',
      httpClient: MockClient(
        (_) async => http.Response(
          _manifestJson(
            id: 'torrentio',
            name: 'Torrentio',
            resources: const ['stream'],
            types: const ['movie'],
          ),
          200,
        ),
      ),
    );
    var calls = 0;
    const iptvMovie = VodItem(
      id: 57,
      playlistId: 1,
      contentType: MediaContentType.movie,
      title: 'Prime Time (2026)',
      cleanTitle: 'Prime Time',
      normalizedTitle: 'prime time',
      groupName: 'Peliculas',
      streamUrl: 'https://iptv.test/prime3.mp4',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: QuickSearchOverlay(
              searchOverride: (_) async =>
                  const UnifiedSearchResults(movies: [iptvMovie]),
              cinemetaSearchOverride: (_) async {
                calls++;
                if (calls == 1) {
                  throw const MediaMetadataException('fallo');
                }
                return const [];
              },
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'primetime');
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Prime Time'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quick_search_tab_addons')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No se pudo buscar en Cinemeta'),
      findsOneWidget,
    );
    expect(find.text('Sin resultados en tu catálogo IPTV.'), findsNothing);
    expect(find.text('Reintentar'), findsOneWidget);
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(
      find.textContaining('Sin resultados de películas en addons'),
      findsOneWidget,
    );
    expect(find.text('Sin resultados en tu catálogo IPTV.'), findsNothing);
  });

  testWidgets('Addons tab discards stale Cinemeta responses after query changes',
      (tester) async {
    await _installSubtitleAddon();
    final matrixCompleter = Completer<List<CinemetaMovie>>();
    final matrix2Completer = Completer<List<CinemetaMovie>>();
    final queries = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: QuickSearchOverlay(
              searchOverride: (_) async => const UnifiedSearchResults(),
              cinemetaSearchOverride: (q) {
                queries.add(q);
                if (q == 'matrix') return matrixCompleter.future;
                return matrix2Completer.future;
              },
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'matrix');
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pump(const Duration(milliseconds: 20));
    expect(queries, ['matrix']);

    await tester.enterText(find.byType(TextField), 'matrix2');
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pump(const Duration(milliseconds: 20));
    expect(queries, ['matrix', 'matrix2']);
    expect(find.text('Buscando películas en addons...'), findsOneWidget);

    matrixCompleter.complete(const [
      CinemetaMovie(imdbId: 'tt0000001', name: 'Matrix'),
    ]);
    await tester.pump();
    expect(find.text('Matrix'), findsNothing);
    expect(find.text('Buscando películas en addons...'), findsOneWidget);

    matrix2Completer.complete(const [
      CinemetaMovie(imdbId: 'tt0000002', name: 'Matrix 2'),
    ]);
    await tester.pumpAndSettle();
    expect(queries, ['matrix', 'matrix2']);
    expect(find.text('Matrix 2'), findsOneWidget);
    expect(find.text('Matrix'), findsNothing);
  });

  group('AudioSubtitleDialog addon subtitles', () {
    testWidgets('lists embedded and addon subtitles and dispatches selection',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final tracks = Tracks(
        audio: [const AudioTrack('1', 'English', 'en')],
        subtitle: [const SubtitleTrack('10', 'Español', 'es')],
      );
      StremioSubtitleSource? chosenExternal;
      SubtitleTrack? chosenEmbedded;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: AudioSubtitleDialog(
                tracksOverride: tracks,
                activeTrackOverride: Track(
                  audio: tracks.audio.first,
                  subtitle: SubtitleTrack.no(),
                ),
                externalPlaybackOverride: true,
                externalSubtitlesOverride: const [
                  StremioSubtitleSource(
                    addonId: 'opensubs',
                    addonName: 'OpenSubtitles',
                    url: 'https://subs.test/es.srt',
                    language: 'spa',
                    id: 'es-1',
                  ),
                  StremioSubtitleSource(
                    addonId: 'opensubs',
                    addonName: 'OpenSubtitles',
                    url: 'https://subs.test/en.srt',
                    language: 'eng',
                    id: 'en-1',
                  ),
                ],
                activeExternalSubtitleIdOverride: 'es-1',
                onSelectExternalSubtitleOverride: (source) =>
                    chosenExternal = source,
                onSelectSubtitleOverride: (track) => chosenEmbedded = track,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Español · OpenSubtitles'), findsOneWidget);
      expect(find.text('Inglés · OpenSubtitles'), findsOneWidget);
      expect(find.text('Español'), findsOneWidget);

      await tester.tap(find.text('Inglés · OpenSubtitles'));
      await tester.pumpAndSettle();
      expect(chosenExternal?.id, 'en-1');

      await tester.tap(find.text('Español'));
      await tester.pumpAndSettle();
      expect(chosenEmbedded?.id, '10');
    });

    testWidgets('shows addon subtitle loading, error, retry and apply error',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var retries = 0;
      Widget buildDialog({
        bool loading = false,
        String? error,
        String? applyError,
      }) =>
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: AudioSubtitleDialog(
                  tracksOverride: const Tracks(),
                  activeTrackOverride: const Track(),
                  externalPlaybackOverride: true,
                  externalSubtitlesOverride: const [],
                  externalSubtitlesLoadingOverride: loading,
                  externalSubtitlesErrorOverride: error,
                  externalSubtitleApplyErrorOverride: applyError,
                  onRetryExternalSubtitlesOverride: () => retries++,
                ),
              ),
            ),
          );

      await tester.pumpWidget(buildDialog(loading: true));
      await tester.pump();
      expect(find.text('Buscando subtítulos en addons...'), findsOneWidget);

      await tester.pumpWidget(
        buildDialog(error: 'No se pudieron cargar los subtítulos de addons.'),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No se pudieron cargar los subtítulos de addons'),
        findsOneWidget,
      );
      await tester.tap(find.text('Reintentar subtítulos'));
      await tester.pumpAndSettle();
      expect(retries, 1);

      await tester.pumpWidget(buildDialog(loading: false));
      await tester.pumpAndSettle();
      expect(
        find.text('Sin subtítulos de addons para esta película'),
        findsOneWidget,
      );
      await tester.pumpWidget(
        buildDialog(applyError: 'No se pudo cargar el subtítulo. Prueba con otro.'),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('No se pudo cargar el subtítulo. Prueba con otro.'),
        findsOneWidget,
      );
    });
  });

  group('Real controller external playback & subtitles', () {
    test(
        'external play uses sid=auto, opend stream, enables Spanish embedded subs and applies addon SubtitleTrack.data with headers',
        () async {
      await _installSubtitleAddon();
      const srt = '1\n00:00:01,000 --> 00:00:02,000\nHola mundo\n';
      final subtitleDataRequests = <http.Request>[];
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subtitles/movie/tt7654321.json')) {
          return _jsonResponse({
            'subtitles': [
              {
                'id': 'es-1',
                'url': 'https://subs.test/es.srt',
                'lang': 'spa',
                'headers': const {'X-Sub-Token': 'sub-secret'},
              },
            ],
          });
        }
        if (req.url.toString() == 'https://subs.test/es.srt') {
          subtitleDataRequests.add(req);
          return http.Response(srt, 200);
        }
        return http.Response('not found', 404);
      });
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      final properties = <String, String>{};
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider.overrideWith(
            () => _RealController(
              player,
              addonHttpClient: client,
              onSetProperty: (key, value) => properties[key] = value,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(kromaControllerProvider.notifier)
          as _RealController;

      await ctrl.playExternalStream(
        title: 'Matrix',
        url: 'https://debrid.test/matrix.mkv',
        headers: const {
          'X-Debrid-Token': 'deb-token',
          'User-Agent': 'KromaTestAgent',
        },
        imdbId: 'tt7654321',
      );

      expect(properties['sid'], 'auto');
      expect(fake.openedMedia, hasLength(1));
      expect(fake.openedMedia.single.uri, contains('matrix.mkv'));
      expect(
        fake.openedMedia.single.httpHeaders?['X-Debrid-Token'],
        'deb-token',
      );
      expect(fake.openPlay.single, isTrue);

      await _waitUntil(() => ctrl.state.externalSubtitles.isNotEmpty);
      expect(ctrl.state.externalSubtitles.single.id, 'es-1');
      expect(ctrl.state.externalSubtitles.single.displayLabel,
          contains('OpenSubs'));

      const tracks = Tracks(
        audio: [AudioTrack('1', 'English', 'en')],
        subtitle: [
          SubtitleTrack('10', 'Español', 'es'),
          SubtitleTrack('11', 'English', 'en'),
        ],
      );
      fake.emitTracks(tracks);
      await _flush();
      expect(fake.subtitleCalls, isNotEmpty);
      expect(fake.subtitleCalls.last.id, '10');
      expect(fake.subtitleCalls.last.data, isFalse);

      final source = ctrl.state.externalSubtitles.single;
      await ctrl.setExternalSubtitle(source);
      expect(subtitleDataRequests, hasLength(1));
      expect(subtitleDataRequests.single.headers['X-Sub-Token'], 'sub-secret');
      expect(fake.subtitleCalls.last.data, isTrue);
      expect(fake.subtitleCalls.last.id, contains('Hola mundo'));
      expect(fake.subtitleCalls.last.title, contains('OpenSubs'));
      expect(ctrl.state.activeExternalSubtitleId, 'es-1');
      expect(ctrl.state.externalSubtitleApplyError, isNull);

      fake.emitTracks(const Tracks(
        audio: [
          AudioTrack('1', 'English', 'en'),
          AudioTrack('2', 'Español', 'es-ES'),
        ],
        subtitle: [
          SubtitleTrack('10', 'Español', 'es'),
          SubtitleTrack('11', 'English', 'en'),
        ],
      ));
      await _flush();
      expect(fake.subtitleCalls.last.data, isTrue);
      expect(fake.subtitleCalls.last.id, contains('Hola mundo'));
      expect(ctrl.state.activeExternalSubtitleId, 'es-1');
    });

    test(
        'IPTV playback clears external subtitle state, uses sid=no and keeps embedded subs disabled by default',
        () async {
      await _installSubtitleAddon();
      var listRequests = 0;
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subtitles/movie/tt7654321.json')) {
          listRequests++;
          return _jsonResponse({
            'subtitles': [
              {
                'id': 'es-1',
                'url': 'https://subs.test/es.srt',
                'lang': 'spa',
              },
            ],
          });
        }
        if (req.url.toString() == 'https://subs.test/es.srt') {
          return http.Response('1\n00:00:01,000 --> 00:00:02,000\nHola', 200);
        }
        return http.Response('not found', 404);
      });
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      final properties = <String, String>{};
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider.overrideWith(
            () => _RealController(
              player,
              addonHttpClient: client,
              onSetProperty: (key, value) => properties[key] = value,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(kromaControllerProvider.notifier)
          as _RealController;

      await ctrl.playExternalStream(
        title: 'Matrix',
        url: 'https://debrid.test/matrix.mkv',
        imdbId: 'tt7654321',
      );
      expect(properties['sid'], 'auto');
      await _waitUntil(() => ctrl.state.externalSubtitles.isNotEmpty);
      await ctrl.setExternalSubtitle(ctrl.state.externalSubtitles.single);
      expect(ctrl.state.activeExternalSubtitleId, 'es-1');
      properties.clear();
      final listRequestsBefore = listRequests;

      const iptvMovie = VodItem(
        id: 42,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Matrix IPTV',
        cleanTitle: 'Matrix IPTV',
        normalizedTitle: 'matrix iptv',
        groupName: 'Peliculas',
        streamUrl: 'https://iptv.test/matrix.mp4',
        imdbId: 'tt7654321',
      );
      await ctrl.playVod(iptvMovie);
      expect(properties['sid'], 'no');
      expect(fake.openedMedia.last.uri, contains('iptv.test/matrix.mp4'));
      expect(ctrl.state.playingVod?.id, 42);
      expect(ctrl.state.externalSubtitles, isEmpty);
      expect(ctrl.state.externalSubtitlesLoading, isFalse);
      expect(ctrl.state.externalSubtitlesError, isNull);
      expect(ctrl.state.activeExternalSubtitleId, isNull);
      expect(ctrl.state.externalSubtitleApplyError, isNull);
      expect(listRequests, listRequestsBefore);

      final subtitleCallsBefore = fake.subtitleCalls.length;
      fake.emitTracks(const Tracks(
        audio: [AudioTrack('1', 'English', 'en')],
        subtitle: [SubtitleTrack('10', 'Español', 'es')],
      ));
      await _flush();
      expect(fake.subtitleCalls.length, greaterThan(subtitleCallsBefore));
      expect(fake.subtitleCalls.last.id, 'no');
    });

    test(
        'manual subtitle while addon fetch is pending is not overwritten by default or later tracks',
        () async {
      await _installSubtitleAddon();
      final dataCompleter = Completer<http.Response>();
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subtitles/movie/tt7654321.json')) {
          return _jsonResponse({
            'subtitles': [
              {
                'id': 'es-1',
                'url': 'https://subs.test/es.srt',
                'lang': 'spa',
              },
            ],
          });
        }
        if (req.url.toString() == 'https://subs.test/es.srt') {
          return dataCompleter.future;
        }
        return http.Response('not found', 404);
      });
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider.overrideWith(
            () => _RealController(player, addonHttpClient: client),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(kromaControllerProvider.notifier)
          as _RealController;

      await ctrl.playExternalStream(
        title: 'Matrix',
        url: 'https://debrid.test/matrix.mkv',
        imdbId: 'tt7654321',
      );
      await _waitUntil(() => ctrl.state.externalSubtitles.isNotEmpty);
      final source = ctrl.state.externalSubtitles.single;

      final applyFuture = ctrl.setExternalSubtitle(source);
      await _flush();

      fake.emitTracks(const Tracks(
        audio: [AudioTrack('1', 'English', 'en')],
        subtitle: [SubtitleTrack('10', 'Español', 'es')],
      ));
      await _flush();
      expect(fake.subtitleCalls, isEmpty);

      dataCompleter.complete(
        http.Response('1\n00:00:01,000 --> 00:00:02,000\nHola mundo', 200),
      );
      await applyFuture;
      await _flush();
      expect(fake.subtitleCalls, hasLength(1));
      expect(fake.subtitleCalls.last.data, isTrue);
      expect(fake.subtitleCalls.last.id, contains('Hola mundo'));
      expect(ctrl.state.activeExternalSubtitleId, 'es-1');

      await ctrl.setSubtitleTrack(const SubtitleTrack('11', 'English', 'en'));
      expect(fake.subtitleCalls.last.id, '11');
      expect(ctrl.state.activeExternalSubtitleId, isNull);
      fake.emitTracks(const Tracks(
        audio: [
          AudioTrack('1', 'English', 'en'),
          AudioTrack('2', 'Español', 'es-ES'),
        ],
        subtitle: [SubtitleTrack('10', 'Español', 'es')],
      ));
      await _flush();
      expect(fake.subtitleCalls.last.id, '11');
      expect(fake.subtitleCalls.last.data, isFalse);
    });

    test(
        'external presets apply addon Spanish subtitle and then embedded English subtitle',
        () async {
      await _installSubtitleAddon();
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subtitles/movie/tt7654321.json')) {
          return _jsonResponse({
            'subtitles': [
              {
                'id': 'es-1',
                'url': 'https://subs.test/es.srt',
                'lang': 'spa',
              },
            ],
          });
        }
        if (req.url.toString() == 'https://subs.test/es.srt') {
          return http.Response('1\n00:00:01,000 --> 00:00:02,000\nHola', 200);
        }
        return http.Response('not found', 404);
      });
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider.overrideWith(
            () => _RealController(player, addonHttpClient: client),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(kromaControllerProvider.notifier)
          as _RealController;

      await ctrl.playExternalStream(
        title: 'Matrix',
        url: 'https://debrid.test/matrix.mkv',
        imdbId: 'tt7654321',
      );
      await _waitUntil(() => ctrl.state.externalSubtitles.isNotEmpty);
      fake.emitTracks(const Tracks(
        audio: [
          AudioTrack('1', 'English', 'en'),
          AudioTrack('2', 'Español', 'es-ES'),
        ],
        subtitle: [SubtitleTrack('11', 'English', 'en')],
      ));
      await _flush();

      await ctrl.applyVodAudioSubtitlePreset(
        VodAudioSubtitlePreset.englishSpanishSubs,
      );
      expect(fake.audioCalls.last.id, '1');
      expect(fake.subtitleCalls.last.data, isTrue);
      expect(fake.subtitleCalls.last.id, contains('Hola'));
      expect(ctrl.state.activeExternalSubtitleId, 'es-1');

      await ctrl.applyVodAudioSubtitlePreset(
        VodAudioSubtitlePreset.englishEnglishSubs,
      );
      expect(fake.audioCalls.last.id, '1');
      expect(fake.subtitleCalls.last.data, isFalse);
      expect(fake.subtitleCalls.last.id, '11');
      expect(ctrl.state.activeExternalSubtitleId, isNull);
    });

    test(
        'switching from external to IPTV aborts in-flight external preset without touching IPTV tracks',
        () async {
      await _installSubtitleAddon();
      final subtitleRequestStarted = Completer<void>();
      final subtitleResponse = Completer<http.Response>();
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/subtitles/movie/tt7654321.json')) {
          if (!subtitleRequestStarted.isCompleted) {
            subtitleRequestStarted.complete();
          }
          return subtitleResponse.future;
        }
        return http.Response('not found', 404);
      });
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      final properties = <String, String>{};
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider.overrideWith(
            () => _RealController(
              player,
              addonHttpClient: client,
              onSetProperty: (key, value) => properties[key] = value,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(kromaControllerProvider.notifier)
          as _RealController;

      await ctrl.playExternalStream(
        title: 'Matrix',
        url: 'https://debrid.test/matrix.mkv',
        imdbId: 'tt7654321',
      );
      await subtitleRequestStarted.future.timeout(const Duration(seconds: 2));
      fake.emitTracks(const Tracks(
        audio: [
          AudioTrack('1', 'English', 'en'),
          AudioTrack('2', 'Español', 'es-ES'),
        ],
        subtitle: [SubtitleTrack('11', 'English', 'en')],
      ));
      await _flush();

      final presetFuture = ctrl.applyVodAudioSubtitlePreset(
        VodAudioSubtitlePreset.englishSpanishSubs,
      );
      await _flush();

      const iptvMovie = VodItem(
        id: 43,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Matrix IPTV',
        cleanTitle: 'Matrix IPTV',
        normalizedTitle: 'matrix iptv',
        groupName: 'Peliculas',
        streamUrl: 'https://iptv.test/matrix2.mp4',
        imdbId: 'tt7654321',
      );
      await ctrl.playVod(iptvMovie);
      expect(properties['sid'], 'no');
      final audioAfterSwitch = fake.audioCalls.length;
      final subtitleAfterSwitch = fake.subtitleCalls.length;

      subtitleResponse.complete(_jsonResponse({'subtitles': const []}));
      await presetFuture;
      await _flush();

      expect(fake.audioCalls.length, audioAfterSwitch);
      expect(fake.subtitleCalls.length, subtitleAfterSwitch);
      expect(ctrl.state.playingVod?.id, 43);
      expect(ctrl.state.activeExternalSubtitleId, isNull);
      expect(ctrl.state.externalSubtitles, isEmpty);
    });
  });
}

Future<void> _installSubtitleAddon() async {
  await StremioAddonService.instance.addAddon(
    'https://addon.test/KEY/manifest.json',
    httpClient: MockClient(
      (_) async => http.Response(
        _manifestJson(
          id: 'subs',
          name: 'OpenSubs',
          resources: const ['stream', 'subtitles'],
          types: const ['movie'],
        ),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      ),
    ),
  );
}

http.Response _jsonResponse(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(const Duration(milliseconds: 5));
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final sw = Stopwatch()..start();
  while (!condition()) {
    if (sw.elapsed > timeout) {
      fail('Timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _RealController extends KromaController {
  _RealController(
    Player player, {
    http.Client? addonHttpClient,
    void Function(String property, String value)? onSetProperty,
  }) {
    debugPlayerOverride = player;
    debugAddonHttpClientOverride = addonHttpClient;
    debugSkipBoot = true;
    debugPropertySetter = onSetProperty;
  }
}

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer()
      : super(configuration: const PlayerConfiguration());

  final List<Media> openedMedia = [];
  final List<bool> openPlay = [];
  final List<AudioTrack> audioCalls = [];
  final List<SubtitleTrack> subtitleCalls = [];
  final List<String> stopCalls = [];

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    openPlay.add(play);
    if (playable is Media) openedMedia.add(playable);
  }

  @override
  Future<void> stop() async {
    stopCalls.add('stop');
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    audioCalls.add(track);
    state = state.copyWith(track: state.track.copyWith(audio: track));
    if (!trackController.isClosed) trackController.add(state.track);
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    subtitleCalls.add(track);
    state = state.copyWith(track: state.track.copyWith(subtitle: track));
    if (!trackController.isClosed) trackController.add(state.track);
  }

  void emitTracks(Tracks tracks) {
    state = state.copyWith(tracks: tracks);
    if (!tracksController.isClosed) tracksController.add(tracks);
  }
}

class _TestExternalPlaybackController extends KromaController {
  VodItem? played;
  Map<String, String>? headers;

  @override
  KromaAppState build() => KromaAppState(isLoadingData: false);

  @override
  Future<void> playVod(
    VodItem item, {
    bool isSoftwareFallback = false,
    bool startFromBeginning = false,
    List<VodItem>? seriesEpisodes,
    Map<String, String>? extraHeaders,
  }) async {
    played = item;
    headers = extraHeaders;
  }
}
