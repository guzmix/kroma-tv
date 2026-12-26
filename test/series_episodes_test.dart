import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/parsers/xtream_client.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/features/vod/widgets/vod_detail_dialogs.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:material_ui/material_ui.dart';

SeriesSummary _summary({
  int playlistId = 1,
  String? xtreamSeriesId = '101',
  String seriesName = 'Serie Prueba',
}) {
  return SeriesSummary(
    playlistId: playlistId,
    seriesName: seriesName,
    normalizedTitle: 'serieprueba',
    groupName: 'Series',
    xtreamSeriesId: xtreamSeriesId,
    seasonCount: 1,
    episodeCount: 0,
    metadataFetched: true,
    castNames: 'Actor Uno',
  );
}

String _seriesInfoJson({Object episodes = const {}}) {
  return jsonEncode({
    'info': {
      'name': 'Serie Prueba',
      'plot': 'Trama',
      'cast': 'Actor Uno, Actor Dos',
    },
    'episodes': episodes,
  });
}

VodItem _episode({
  int? id,
  int playlistId = 1,
  String seriesName = 'Serie Prueba',
  int season = 1,
  int episode = 1,
}) {
  return VodItem(
    id: id,
    playlistId: playlistId,
    contentType: MediaContentType.series,
    title: '$seriesName S0${season}E0$episode',
    cleanTitle: seriesName,
    normalizedTitle: 'serieprueba',
    groupName: 'Series',
    streamUrl: 'https://vod.test/$seriesName/s${season}e$episode.mkv',
    seriesName: seriesName,
    seasonNumber: season,
    episodeNumber: episode,
    metadataFetched: true,
  );
}

class _FlakySeriesRepository extends IptvRepository {
  int calls = 0;

  @override
  Future<List<SeriesSummary>> queryUnifiedSeries({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) async =>
      const [];

  @override
  Future<List<VodItem>> getEpisodesForSeries(
    String seriesName, {
    int? playlistId,
    SeriesSummary? seriesSummary,
  }) async {
    calls++;
    if (calls == 1) {
      throw const XtreamSeriesEpisodesException(
        'Tiempo de espera agotado al cargar los episodios. Comprueba tu conexión e inténtalo de nuevo.',
      );
    }
    return [
      _episode(id: 1, season: 1, episode: 1),
      _episode(id: 2, season: 1, episode: 2),
    ];
  }
}

class _StaticSeriesRepository extends IptvRepository {
  final List<VodItem> episodes;

  _StaticSeriesRepository(this.episodes);

  @override
  Future<List<VodItem>> getEpisodesForSeries(
    String seriesName, {
    int? playlistId,
    SeriesSummary? seriesSummary,
  }) async =>
      [...episodes];

  @override
  Future<List<SeriesSummary>> queryUnifiedSeries({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) async =>
      const [];
}

class _StubKromaController extends KromaController {
  @override
  KromaAppState build() => KromaAppState(
        isLoadingData: false,
        seriesHomeData: const VodHomeData(),
      );
}

void main() {
  group('XtreamClient.fetchSeriesEpisodes robust loading', () {
    test('parses multiple seasons successfully', () async {
      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        expect(req.url.queryParameters['action'], 'get_series_info');
        expect(req.url.queryParameters['series_id'], '101');
        return http.Response(
          _seriesInfoJson(
            episodes: {
              '2': [
                {
                  'id': '202',
                  'season': 2,
                  'episode_num': 2,
                  'title': 'S02E02',
                  'container_extension': 'mp4',
                  'info': {'duration_secs': 2500},
                },
                {
                  'id': '201',
                  'season': 2,
                  'episode_num': 1,
                  'title': 'S02E01',
                  'container_extension': 'mkv',
                },
              ],
              '1': [
                {
                  'id': '101',
                  'season': 1,
                  'episode_num': 1,
                  'title': 'S01E01',
                  'container_extension': 'mkv',
                },
              ],
            },
          ),
          200,
        );
      });

      final episodes = await XtreamClient.fetchSeriesEpisodes(
        serverUrl: 'http://provider.test:8080',
        username: 'user',
        password: 'pass',
        playlistId: 7,
        series: _summary(),
        httpClient: mock,
        retryBackoff: Duration.zero,
      );

      expect(calls, 1);
      expect(episodes.length, 3);
      expect(episodes.map((e) => e.episodeCode).toList(), [
        'T01 · E01',
        'T02 · E01',
        'T02 · E02',
      ]);
      expect(episodes.first.seasonNumber, 1);
      expect(episodes.last.seasonNumber, 2);
      expect(episodes.last.xtreamSeriesId, '101');
      expect(
        episodes.first.streamUrl,
        'http://provider.test:8080/series/user/pass/101.mkv',
      );
      expect(episodes.every((e) => e.playlistId == 7), isTrue);
    });

    test('empty episodes list throws clear provider message without retrying',
        () async {
      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        return http.Response(_seriesInfoJson(episodes: const []), 200);
      });

      await expectLater(
        XtreamClient.fetchSeriesEpisodes(
          serverUrl: 'http://provider.test:8080',
          username: 'user',
          password: 'pass',
          playlistId: 1,
          series: _summary(),
          httpClient: mock,
          retryBackoff: Duration.zero,
        ),
        throwsA(
          isA<XtreamSeriesEpisodesException>().having(
            (e) => e.message,
            'message',
            'El proveedor no devolvió episodios para esta serie.',
          ),
        ),
      );
      expect(calls, 1);
    });

    test('HTTP 500 retries with backoff and propagates treated error', () async {
      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        return http.Response('server error', 500);
      });

      await expectLater(
        XtreamClient.fetchSeriesEpisodes(
          serverUrl: 'http://provider.test:8080',
          username: 'user',
          password: 'pass',
          playlistId: 1,
          series: _summary(),
          httpClient: mock,
          maxAttempts: 3,
          retryBackoff: Duration.zero,
        ),
        throwsA(
          isA<XtreamSeriesEpisodesException>().having(
            (e) => e.message,
            'message',
            contains('HTTP 500'),
          ),
        ),
      );
      expect(calls, 3);
    });

    test('timeout is retried and succeeds on second attempt', () async {
      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        if (calls == 1) {
          throw TimeoutException('slow provider');
        }
        return http.Response(
          _seriesInfoJson(
            episodes: {
              '1': [
                {
                  'id': '101',
                  'season': 1,
                  'episode_num': 1,
                  'title': 'S01E01',
                },
              ],
            },
          ),
          200,
        );
      });

      final episodes = await XtreamClient.fetchSeriesEpisodes(
        serverUrl: 'http://provider.test:8080',
        username: 'user',
        password: 'pass',
        playlistId: 1,
        series: _summary(),
        httpClient: mock,
        maxAttempts: 3,
        retryBackoff: Duration.zero,
      );
      expect(calls, 2);
      expect(episodes.single.episodeCode, 'T01 · E01');
    });

    test('persistent timeout throws actionable timeout message after retries',
        () async {
      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        throw TimeoutException('slow provider');
      });

      await expectLater(
        XtreamClient.fetchSeriesEpisodes(
          serverUrl: 'http://provider.test:8080',
          username: 'user',
          password: 'pass',
          playlistId: 1,
          series: _summary(),
          httpClient: mock,
          maxAttempts: 3,
          retryBackoff: Duration.zero,
        ),
        throwsA(
          isA<XtreamSeriesEpisodesException>().having(
            (e) => e.message,
            'message',
            contains('Tiempo de espera agotado'),
          ),
        ),
      );
      expect(calls, 3);
    });
  });

  group('IptvRepository series episode resolution & cache', () {
    test('resolves mismatched summary playlist via Xtream series row and caches',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final m3uId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Lista M3U',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://iptv.test/main.m3u',
        ),
      );
      final xtreamId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Xtream',
          type: PlaylistType.xtream,
          urlOrPath: 'http://provider.test:8080',
          xtreamServerUrl: 'http://provider.test:8080',
          xtreamUsername: 'user',
          xtreamPassword: 'pass',
        ),
      );
      await db.replacePlaylistVodItems(xtreamId, [
        VodItem(
          playlistId: xtreamId,
          contentType: MediaContentType.series,
          title: 'Serie Prueba',
          cleanTitle: 'Serie Prueba',
          normalizedTitle: 'serieprueba',
          groupName: 'Series',
          streamUrl: 'xtream-series://101',
          seriesName: 'Serie Prueba',
          xtreamSeriesId: '101',
          seasonNumber: 1,
          episodeNumber: 0,
        ),
      ]);

      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        return http.Response(
          _seriesInfoJson(
            episodes: {
              '1': [
                {
                  'id': '1001',
                  'season': 1,
                  'episode_num': 1,
                  'title': 'Piloto',
                },
                {
                  'id': '1002',
                  'season': 1,
                  'episode_num': 2,
                  'title': 'Dos',
                },
              ],
            },
          ),
          200,
        );
      });
      final repo = IptvRepository(
        db: db,
        xtreamHttpClient: mock,
        xtreamRetryBackoff: Duration.zero,
      );

      // Summary claims playlistId=m3uId (MIN across playlists) while the
      // Xtream stub lives in xtreamId (MAX xtream_series_id row).
      final episodes = await repo.getEpisodesForSeries(
        'Serie Prueba',
        playlistId: m3uId,
        seriesSummary: _summary(playlistId: m3uId, xtreamSeriesId: '101'),
      );
      expect(episodes.length, 2);
      expect(episodes.first.title, 'Piloto');
      expect(calls, 1);

      // Cached SQLite episodes are returned without another HTTP call.
      final cached = await repo.getEpisodesForSeries(
        'Serie Prueba',
        playlistId: xtreamId,
      );
      expect(cached.length, 2);
      expect(calls, 1);
      final cachedAll = await db.getEpisodesForSeries('Serie Prueba');
      expect(cachedAll.every((e) => e.xtreamSeriesId == '101'), isTrue);
    });

    test('player-style call without SeriesSummary resolves summary on-demand',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Xtream',
          type: PlaylistType.xtream,
          urlOrPath: 'http://provider.test:8080',
          xtreamServerUrl: 'http://provider.test:8080',
          xtreamUsername: 'user',
          xtreamPassword: 'pass',
        ),
      );
      await db.replacePlaylistVodItems(plId, [
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.series,
          title: 'Serie Prueba',
          cleanTitle: 'Serie Prueba',
          normalizedTitle: 'serieprueba',
          groupName: 'Series',
          streamUrl: 'xtream-series://101',
          seriesName: 'Serie Prueba',
          xtreamSeriesId: '101',
          seasonNumber: 1,
          episodeNumber: 0,
        ),
      ]);
      final mock = MockClient((req) async {
        return http.Response(
          _seriesInfoJson(
            episodes: {
              '1': [
                {
                  'id': '1001',
                  'season': 1,
                  'episode_num': 1,
                  'title': 'Piloto',
                },
              ],
            },
          ),
          200,
        );
      });
      final repo = IptvRepository(
        db: db,
        xtreamHttpClient: mock,
        xtreamRetryBackoff: Duration.zero,
      );
      final episodes = await repo.getEpisodesForSeries('Serie Prueba');
      expect(episodes.length, 1);
      expect(episodes.single.title, 'Piloto');
    });

    test('replaceSeriesEpisodes preserves watched progress and xtream id',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Xtream',
          type: PlaylistType.xtream,
          urlOrPath: 'http://provider.test:8080',
          xtreamServerUrl: 'http://provider.test:8080',
          xtreamUsername: 'user',
          xtreamPassword: 'pass',
        ),
      );
      final first = VodItem(
        playlistId: plId,
        contentType: MediaContentType.series,
        title: 'S01E01',
        cleanTitle: 'S01E01',
        normalizedTitle: 'serieprueba',
        groupName: 'Series',
        streamUrl: 'http://provider.test:8080/series/user/pass/1001.mkv',
        seriesName: 'Serie Prueba',
        xtreamSeriesId: '101',
        seasonNumber: 1,
        episodeNumber: 1,
        isWatched: true,
        lastWatchedMs: 5000,
      );
      await db.replaceSeriesEpisodes(plId, 'Serie Prueba', [first]);
      final loaded = await db.getEpisodesForSeries('Serie Prueba');
      await db.updateVodResume(
        vodId: loaded.single.id!,
        positionSec: 0,
        durationSec: 2400,
        isWatched: true,
      );
      // Replacing with fresh data keeps progress keyed by stream URL and xtream id.
      await db.replaceSeriesEpisodes(plId, 'Serie Prueba', [first]);
      final after = await db.getEpisodesForSeries('Serie Prueba');
      expect(after.single.isWatched, isTrue);
      expect(after.single.lastWatchedMs, isNotNull);
      expect(after.single.xtreamSeriesId, '101');
    });

    test('legacy NULL xtream_series_id backfills and resolves from placeholder URL',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Xtream',
          type: PlaylistType.xtream,
          urlOrPath: 'http://provider.test:8080',
          xtreamServerUrl: 'http://provider.test:8080',
          xtreamUsername: 'user',
          xtreamPassword: 'pass',
        ),
      );
      final raw = await db.database;
      await raw.insert('vod_items', {
        'playlist_id': plId,
        'content_type': 'series',
        'title': 'Serie Vieja',
        'clean_title': 'Serie Vieja',
        'normalized_title': 'serievieja',
        'group_name': 'Series',
        'stream_url': 'xtream-series://777',
        'series_name': 'Serie Vieja',
        'season_number': 1,
        'episode_number': 0,
        'metadata_fetched': 1,
      });

      // Summary query derives the id from the placeholder even before backfill.
      final summaryBefore = await db.getSeriesSummaryByName('Serie Vieja');
      expect(summaryBefore?.xtreamSeriesId, '777');

      final updated = await db.backfillXtreamSeriesIds();
      expect(updated, 1);
      final backfilledRows = await raw.query('vod_items');
      expect(backfilledRows.single['xtream_series_id'], '777');

      // A second legacy row stays NULL, and repository still resolves id from
      // the placeholder URL to fetch and cache episodes on demand.
      await raw.insert('vod_items', {
        'playlist_id': plId,
        'content_type': 'series',
        'title': 'Serie Vieja 2',
        'clean_title': 'Serie Vieja 2',
        'normalized_title': 'serievieja2',
        'group_name': 'Series',
        'stream_url': 'xtream-series://778',
        'series_name': 'Serie Vieja 2',
        'season_number': 1,
        'episode_number': 0,
        'metadata_fetched': 1,
      });
      final mock = MockClient((req) async {
        expect(req.url.queryParameters['series_id'], '778');
        return http.Response(
          _seriesInfoJson(
            episodes: {
              '1': [
                {
                  'id': '2001',
                  'season': 1,
                  'episode_num': 1,
                  'title': 'Legacy Piloto',
                },
              ],
            },
          ),
          200,
        );
      });
      final repo = IptvRepository(
        db: db,
        xtreamHttpClient: mock,
        xtreamRetryBackoff: Duration.zero,
      );
      final episodes = await repo.getEpisodesForSeries('Serie Vieja 2');
      expect(episodes.single.title, 'Legacy Piloto');
      expect(episodes.single.xtreamSeriesId, '778');
    });
  });

  group('SeriesDetailDialog error & retry state', () {
    testWidgets('shows actionable error instead of infinite spinner and retries',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = _FlakySeriesRepository();
      final series = _summary();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(_StubKromaController.new),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(body: SeriesDetailDialog(series: series)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.textContaining('Tiempo de espera agotado'),
        findsOneWidget,
      );
      expect(find.text('Reintentar'), findsOneWidget);
      expect(find.text('Cerrar'), findsOneWidget);

      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();

      expect(repo.calls, 2);
      expect(find.text('Reintentar'), findsNothing);
      expect(find.text('T01 · E01'), findsOneWidget);
      expect(find.text('T01 · E02'), findsOneWidget);
      expect(find.text('Episodio 1'), findsOneWidget);
      expect(find.text('Episodio 2'), findsOneWidget);
    });

    testWidgets('empty episode result shows retry state as well',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = _EmptySeriesRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(_StubKromaController.new),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(body: SeriesDetailDialog(series: _summary())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.textContaining('No hay episodios disponibles'),
        findsOneWidget,
      );
      expect(find.text('Reintentar'), findsOneWidget);
    });

    Future<void> pumpDialogAt960x540(
      WidgetTester tester,
      SeriesSummary series, {
      TextScaler textScaler = TextScaler.noScaling,
    }) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final episodes = [
        _episode(id: 1, season: 1, episode: 1),
        _episode(id: 2, season: 1, episode: 2),
        _episode(id: 3, season: 1, episode: 3),
        _episode(id: 4, season: 1, episode: 4),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(
              _StaticSeriesRepository(episodes),
            ),
            kromaControllerProvider.overrideWith(_StubKromaController.new),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(960, 540),
                textScaler: textScaler,
              ),
              child: Scaffold(body: SeriesDetailDialog(series: series)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final listFinder = find.byKey(const ValueKey('series_episodes_list'));
      expect(listFinder, findsOneWidget);
      final listSize = tester.getSize(listFinder);
      expect(listSize.height, greaterThan(120));
      expect(listSize.height, lessThan(540));
      expect(find.text('T01 · E01'), findsOneWidget);
      expect(
        tester.getSize(find.text('T01 · E01')).height,
        greaterThan(0),
      );
      expect(find.text('T01 · E01').hitTestable(), findsOneWidget);
    }

    testWidgets('960x540 Fire TV layout keeps episode rows visible',
        (tester) async {
      const series = SeriesSummary(
        playlistId: 1,
        seriesName: 'Serie Prueba',
        normalizedTitle: 'serieprueba',
        groupName: 'Series',
        platform: 'Netflix',
        genres: 'Drama, Thriller',
        year: 2024,
        plot:
            'Una sinopsis larga para comprobar que en pantallas bajas de Fire TV '
            'la cabecera se compacta y la lista de episodios conserva altura útil '
            'sin quedarse en negro ni salir de la pantalla.',
        castNames:
            'Actor Uno, Actor Dos, Actor Tres, Actor Cuatro, Actor Cinco, Actor Seis',
        director: 'Director Uno, Director Dos, Director Tres',
        seasonCount: 2,
        episodeCount: 12,
        metadataFetched: true,
      );
      await pumpDialogAt960x540(tester, series);
    });

    testWidgets('960x540 with high text scale still shows episode rows',
        (tester) async {
      const series = SeriesSummary(
        playlistId: 1,
        seriesName: 'Serie Prueba',
        normalizedTitle: 'serieprueba',
        groupName: 'Series',
        platform: 'Netflix',
        genres: 'Drama, Thriller',
        year: 2024,
        plot:
            'Texto largo de prueba para escalado alto de accesibilidad en la '
            'cabecera del diálogo de serie sin empujar la lista de episodios.',
        castNames:
            'Actor Uno, Actor Dos, Actor Tres, Actor Cuatro, Actor Cinco, Actor Seis',
        director: 'Director Uno, Director Dos, Director Tres',
        seasonCount: 2,
        episodeCount: 12,
        metadataFetched: true,
      );
      await pumpDialogAt960x540(
        tester,
        series,
        textScaler: const TextScaler.linear(1.6),
      );
    });
  });

  group('Series episode 404 resilience & diagnostics', () {
    test('normalizes /get.php URL and invisible chars, and sends only 1 request on HTTP 404',
        () async {
      var calls = 0;
      Uri? seenUri;
      final mock = MockClient((req) async {
        calls++;
        seenUri = req.url;
        return http.Response('not found', 404);
      });

      await expectLater(
        XtreamClient.fetchSeriesEpisodes(
          serverUrl: 'http://ma32.provider.test:8080/get.php?username=u&password=p',
          username: '\u200Buser',
          password: 'pass\uFEFF',
          playlistId: 2,
          series: _summary(xtreamSeriesId: '5881'),
          httpClient: mock,
          retryBackoff: Duration.zero,
        ),
        throwsA(
          isA<XtreamSeriesEpisodesException>()
              .having((e) => e.statusCode, 'statusCode', 404),
        ),
      );

      expect(calls, 1);
      expect(seenUri?.path, '/player_api.php');
      expect(seenUri?.queryParameters['username'], 'user');
      expect(seenUri?.queryParameters['password'], 'pass');
      expect(seenUri?.queryParameters['series_id'], '5881');
    });

    test('HTTP 404 diagnostic includes host and series_id without leaking creds',
        () async {
      final mock = MockClient((req) async => http.Response('not found', 404));

      await expectLater(
        XtreamClient.fetchSeriesEpisodes(
          serverUrl: 'http://broken.provider.test:8080',
          username: 'secret_user',
          password: 'secret_password',
          playlistId: 1,
          series: _summary(xtreamSeriesId: '5881'),
          httpClient: mock,
          retryBackoff: Duration.zero,
        ),
        throwsA(
          isA<XtreamSeriesEpisodesException>()
              .having((e) => e.statusCode, 'statusCode', 404)
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains('HTTP 404'),
                  contains('broken.provider.test:8080'),
                  contains('id=5881'),
                  isNot(contains('secret_user')),
                  isNot(contains('secret_password')),
                ),
              ),
        ),
      );
    });

    test('falls back to second Xtream playlist when first playlist returns 404',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final brokenPlId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Vieja',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://dropbox.test/lista.m3u',
          xtreamServerUrl: 'http://broken.provider.test:8080',
          xtreamUsername: 'old_u',
          xtreamPassword: 'old_p',
        ),
      );
      final workingPlId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Nueva ma32',
          type: PlaylistType.xtream,
          urlOrPath: 'http://ma32.provider.test:8080',
          xtreamServerUrl: 'http://ma32.provider.test:8080',
          xtreamUsername: 'new_u',
          xtreamPassword: 'new_p',
        ),
      );

      for (final plId in [brokenPlId, workingPlId]) {
        await db.replacePlaylistVodItems(plId, [
          VodItem(
            playlistId: plId,
            contentType: MediaContentType.series,
            title: 'Chernobyl',
            cleanTitle: 'Chernobyl',
            normalizedTitle: 'chernobyl',
            groupName: 'Series',
            streamUrl: 'xtream-series://5881',
            seriesName: 'Chernobyl',
            xtreamSeriesId: '5881',
            seasonNumber: 1,
            episodeNumber: 0,
          ),
        ]);
      }

      final hostsCalled = <String>[];
      final mock = MockClient((req) async {
        hostsCalled.add(req.url.host);
        if (req.url.host == 'broken.provider.test') {
          return http.Response('not found', 404);
        }
        return http.Response(
          _seriesInfoJson(
            episodes: {
              '1': [
                {
                  'id': '7001',
                  'season': 1,
                  'episode_num': 1,
                  'title': '1:23:45',
                },
              ],
            },
          ),
          200,
        );
      });

      final repo = IptvRepository(
        db: db,
        xtreamHttpClient: mock,
        xtreamRetryBackoff: Duration.zero,
      );

      final episodes = await repo.getEpisodesForSeries(
        'Chernobyl',
        playlistId: brokenPlId,
        seriesSummary: _summary(
          playlistId: brokenPlId,
          seriesName: 'Chernobyl',
          xtreamSeriesId: '5881',
        ),
      );

      expect(episodes.length, 1);
      expect(episodes.single.playlistId, workingPlId);
      expect(hostsCalled, contains('broken.provider.test'));
      expect(hostsCalled, contains('ma32.provider.test'));
    });
  });
}

class _EmptySeriesRepository extends IptvRepository {
  @override
  Future<List<VodItem>> getEpisodesForSeries(
    String seriesName, {
    int? playlistId,
    SeriesSummary? seriesSummary,
  }) async =>
      const [];

  @override
  Future<List<SeriesSummary>> queryUnifiedSeries({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) async =>
      const [];
}
