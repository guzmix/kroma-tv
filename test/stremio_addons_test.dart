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
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/media_metadata_service.dart';
import 'package:kroma_tv/data/services/stremio_addon_service.dart';
import 'package:kroma_tv/features/addons/stremio_addons_dialog.dart';
import 'package:kroma_tv/features/addons/stremio_streams_dialog.dart';
import 'package:kroma_tv/features/player_screen/widgets/quick_search_overlay.dart';
import 'package:kroma_tv/player/vod_stream_headers.dart';
import 'package:material_ui/material_ui.dart';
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
}
