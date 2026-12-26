import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:media_kit/media_kit.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/latest_releases_popularity_service.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'Test'));

  @override
  Future<void> open(Playable playable, {bool play = true}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration duration) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setAudioTrack(AudioTrack track) async {}
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}
}

class _FakeHydrationRepo extends IptvRepository {
  final VodHomeData seriesHome;
  final List<SeriesSummary> resolvedSeries;
  int resolveCalls = 0;

  _FakeHydrationRepo({
    required this.seriesHome,
    required this.resolvedSeries,
  });

  @override
  Future<(int, int)> getVodCounts({int? playlistId}) async => (0, 10);

  @override
  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) async =>
      seriesHome;

  @override
  Future<List<SeriesSummary>> resolvePopularLatestSeries(
    List<PopularReleaseEntry> popular, {
    int? playlistId,
    List<SeriesSummary> fallbackPool = const [],
    DateTime? now,
  }) async {
    resolveCalls++;
    return resolvedSeries;
  }
}

class _TestHydrationController extends KromaController {
  final LatestReleasesPopularityService popularityService;

  _TestHydrationController(this.popularityService);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = true;
    debugLatestPopularityServiceOverride = popularityService;
    return super.build();
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('LatestReleasesPopularityService', () {
    test('parses JustWatch ES GraphQL response with ES + original titles, votes, and niche flags', () async {
      var requests = 0;
      final client = MockClient((req) async {
        requests++;
        expect(req.url.toString(), 'https://apis.justwatch.com/graphql');
        expect(req.method, 'POST');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final vars = body['variables'] as Map<String, dynamic>;
        expect(vars['country'], 'ES');
        expect(vars['language'], 'es');
        expect(vars['first'], 120);
        final filter = vars['filter'] as Map<String, dynamic>;
        expect(filter['objectTypes'], ['SHOW']);

        return http.Response(
          jsonEncode({
            'data': {
              'popularTitles': {
                'edges': [
                  {
                    'node': {
                      'objectType': 'SHOW',
                      'content': {
                        'title': 'Spider-Noir',
                        'originalTitle': 'Spider-Noir',
                        'originalReleaseYear': 2026,
                        'genres': [
                          {'shortName': 'act'},
                          {'shortName': 'crm'},
                        ],
                        'scoring': {
                          'imdbScore': 8.1,
                          'imdbVotes': 42000,
                          'tmdbScore': 7.9,
                        },
                        'externalIds': {'imdbId': 'tt27657135'},
                      },
                    },
                  },
                  {
                    'node': {
                      'objectType': 'SHOW',
                      'content': {
                        'title': 'Tierra de mafiosos',
                        'originalTitle': 'MobLand',
                        'originalReleaseYear': 2025,
                        'genres': [
                          {'shortName': 'drm'},
                          {'shortName': 'crm'},
                        ],
                        'scoring': {
                          'imdbScore': 8.3,
                          'imdbVotes': 58000,
                          'tmdbScore': 8.2,
                        },
                        'externalIds': {'imdbId': 'tt31510819'},
                      },
                    },
                  },
                  {
                    'node': {
                      'objectType': 'SHOW',
                      'content': {
                        'title': 'Anime Reciente',
                        'originalTitle': 'Recent Anime',
                        'originalReleaseYear': 2026,
                        'genres': [
                          {'shortName': 'ani'},
                        ],
                        'scoring': {
                          'imdbScore': 7.8,
                          'imdbVotes': 12000,
                        },
                        'externalIds': {'imdbId': 'tt9990001'},
                      },
                    },
                  },
                  // Below 6.5 -> filtered out
                  {
                    'node': {
                      'objectType': 'SHOW',
                      'content': {
                        'title': 'Baja Nota',
                        'originalReleaseYear': 2026,
                        'genres': [
                          {'shortName': 'drm'},
                        ],
                        'scoring': {'imdbScore': 5.8, 'imdbVotes': 15000},
                        'externalIds': {'imdbId': 'tt9990002'},
                      },
                    },
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = LatestReleasesPopularityService(
        httpClient: client,
        nowProvider: () => DateTime(2026, 5, 10),
      );

      final entries = await service.fetchPopularLatest(MediaContentType.series);
      expect(requests, 1);
      expect(entries, hasLength(3));

      expect(entries[0].rank, 1);
      expect(entries[0].title, 'Spider-Noir');
      expect(entries[0].imdbId, 'tt27657135');
      expect(entries[0].imdbScore, 8.1);
      expect(entries[0].imdbVotes, 42000);
      expect(entries[0].isNiche, isFalse);

      expect(entries[1].rank, 2);
      expect(entries[1].title, 'Tierra de mafiosos');
      expect(entries[1].originalTitle, 'MobLand');
      expect(entries[1].normalizedTitles, containsAll(['tierrademafiosos', 'mobland']));
      expect(entries[1].isNiche, isFalse);

      expect(entries[2].rank, 3);
      expect(entries[2].isNiche, isTrue);
    });

    test('falls back to Cinemeta top.json when JustWatch fails and filters to recent years', () async {
      final urls = <String>[];
      final client = MockClient((req) async {
        urls.add(req.url.toString());
        if (req.url.host.contains('justwatch')) {
          return http.Response('Service Unavailable', 503);
        }
        return http.Response(
          jsonEncode({
            'metas': [
              {
                'id': 'tt15398776',
                'name': 'La Odisea',
                'releaseInfo': '2026',
                'imdbRating': '8.4',
                'genres': ['Action', 'Drama'],
              },
              {
                'id': 'tt0903747',
                'name': 'Classic Old Series',
                'releaseInfo': '2008-2025',
                'imdbRating': '9.5',
                'genres': ['Drama'],
              },
              {
                'id': 'tt3221100',
                'name': 'Recent Documentary',
                'releaseInfo': '2025',
                'imdbRating': '7.7',
                'genres': ['Documentary'],
              },
              {
                'id': 'tt3221199',
                'name': 'Bad 2026 Movie',
                'releaseInfo': '2026',
                'imdbRating': '5.9',
                'genres': ['Horror'],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = LatestReleasesPopularityService(
        httpClient: client,
        nowProvider: () => DateTime(2026, 6, 1),
      );

      final entries = await service.fetchPopularLatest(MediaContentType.movie);
      expect(urls, [
        'https://apis.justwatch.com/graphql',
        'https://v3-cinemeta.strem.io/catalog/movie/top.json',
      ]);
      expect(entries.map((e) => e.title).toList(), [
        'La Odisea',
        'Recent Documentary',
      ]);
      expect(entries[0].imdbScore, 8.4);
      expect(entries[0].isNiche, isFalse);
      expect(entries[1].isNiche, isTrue);
    });

    test('caches per (type, dayKey), deduplicates in-flight calls, and fails safe on network errors', () async {
      var now = DateTime(2026, 7, 1, 10, 0);
      var callCount = 0;
      final gate = Completer<void>();

      final client = MockClient((req) async {
        callCount++;
        if (callCount == 1) {
          await gate.future;
        }
        return http.Response(
          jsonEncode({
            'data': {
              'popularTitles': {
                'edges': [
                  {
                    'node': {
                      'objectType': 'MOVIE',
                      'content': {
                        'title': 'Pelicula Popular',
                        'originalReleaseYear': 2026,
                        'genres': [
                          {'shortName': 'drm'},
                        ],
                        'scoring': {'imdbScore': 7.9, 'imdbVotes': 25000},
                        'externalIds': {'imdbId': 'tt1112223'},
                      },
                    },
                  },
                ],
              },
            },
          }),
          200,
        );
      });

      final service = LatestReleasesPopularityService(
        httpClient: client,
        nowProvider: () => now,
      );

      // Two concurrent calls share the same in-flight request.
      final f1 = service.fetchPopularLatest(MediaContentType.movie);
      final f2 = service.fetchPopularLatest(MediaContentType.movie);
      gate.complete();
      final results = await Future.wait([f1, f2]);
      expect(callCount, 1);
      expect(results[0], hasLength(1));
      expect(results[1], hasLength(1));

      // Same day hits memory cache.
      await service.fetchPopularLatest(MediaContentType.movie);
      expect(callCount, 1);

      // Next day triggers fresh fetch.
      now = DateTime(2026, 7, 2, 10, 0);
      await service.fetchPopularLatest(MediaContentType.movie);
      expect(callCount, 2);

      // Clear cache + full network outage returns empty without throwing.
      final brokenService = LatestReleasesPopularityService(
        httpClient: MockClient((_) async => throw Exception('offline')),
        nowProvider: () => now,
      );
      expect(await brokenService.fetchPopularLatest(MediaContentType.series), isEmpty);
    });
  });

  group('AppDatabase SQLite popular latest resolution', () {
    test('findSeriesByNormalizedTitles and resolvePopularLatestSeries surface unrated popular hits with real IMDb score above inflated 9.0 niche', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Test Popular',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://iptv.example.com/pop.m3u',
        ),
      );

      const curYear = 2026;
      final fixedNow = DateTime(curYear, 5, 15);

      await db.replacePlaylistVodItems(plId, [
        // Popular mainstream series with NO rating in Xtream!
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Off Campus S01E01',
          cleanTitle: 'Off Campus S01E01',
          seriesName: 'Off Campus',
          normalizedTitle: 'offcampus',
          groupName: 'Prime Video · Drama',
          platform: 'Prime Video',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/off1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear,
          rating: null,
          imdbRating: null,
          rankScore: 5.8,
        ),
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Off Campus S01E02',
          cleanTitle: 'Off Campus S01E02',
          seriesName: 'Off Campus',
          normalizedTitle: 'offcampus',
          groupName: 'Prime Video · Drama',
          platform: 'Prime Video',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/off2.mp4',
          seasonNumber: 1,
          episodeNumber: 2,
          year: curYear,
          rating: null,
          imdbRating: null,
          rankScore: 5.8,
        ),
        // Popular mainstream series matched by imdbId even with localized title
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Tierra de Mafiosos S01E01',
          cleanTitle: 'Tierra de Mafiosos S01E01',
          seriesName: 'Tierra de Mafiosos',
          normalizedTitle: 'tierrademafiosos',
          groupName: 'SkyShowtime · Crimen',
          platform: 'SkyShowtime',
          canonicalGenre: 'Thriller',
          streamUrl: 'https://iptv.example.com/mob1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear - 1,
          rating: 8.1,
          imdbId: 'tt31510819',
          rankScore: 7.4,
        ),
        // Unverified inflated 9.0 anime in Xtream
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Baki-Dou S01E01',
          cleanTitle: 'Baki-Dou S01E01',
          seriesName: 'Baki-Dou',
          normalizedTitle: 'bakidou',
          groupName: 'Netflix · Anime',
          platform: 'Netflix',
          canonicalGenre: 'Animación',
          streamUrl: 'https://iptv.example.com/baki1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear,
          rating: 9.0,
          imdbRating: null,
          voteCount: 0,
          rankScore: 7.8,
        ),
        // Excluded foreign track & kids compilation
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'EN - A Beautiful Obsession S01E01',
          cleanTitle: 'EN - A Beautiful Obsession S01E01',
          seriesName: 'EN - A Beautiful Obsession',
          normalizedTitle: 'enabeautifulobsession',
          groupName: 'EN - Series',
          platform: 'Otros',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/en1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear,
          rating: 8.9,
          rankScore: 8.0,
        ),
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Bluey Compilados S01E01',
          cleanTitle: 'Bluey Compilados S01E01',
          seriesName: 'Bluey Compilados',
          normalizedTitle: 'blueycompilados',
          groupName: 'Disney+ · Infantil',
          platform: 'Disney+',
          canonicalGenre: 'Infantil',
          streamUrl: 'https://iptv.example.com/bluey1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear,
          rating: 9.2,
          rankScore: 8.5,
        ),
      ]);

      final found = await db.findSeriesByNormalizedTitles(
        ['offcampus'],
        playlistId: plId,
      );
      expect(found, hasLength(1));
      expect(found.first.seriesName, 'Off Campus');
      expect(found.first.episodeCount, 2);

      final popular = [
        const PopularReleaseEntry(
          rank: 1,
          title: 'Off Campus',
          normalizedTitles: {'offcampus'},
          imdbId: 'tt33001122',
          year: curYear,
          imdbScore: 7.8,
          imdbVotes: 31000,
          genres: ['drm'],
        ),
        const PopularReleaseEntry(
          rank: 2,
          title: 'MobLand',
          normalizedTitles: {'mobland'},
          imdbId: 'tt31510819',
          year: curYear - 1,
          imdbScore: 8.3,
          imdbVotes: 58000,
          genres: ['drm', 'crm'],
        ),
      ];

      final homeBefore = await db.getVodHomeData(
        MediaContentType.series,
        playlistId: plId,
      );
      final resolved = await db.resolvePopularLatestSeries(
        popular,
        playlistId: plId,
        fallbackPool: homeBefore.latestQualitySeries,
        now: fixedNow,
      );

      // Off Campus (unrated in Xtream) enters with real IMDb 7.8 and ranks ahead of Baki-Dou.
      expect(resolved.map((s) => s.seriesName).toList(), [
        'Off Campus',
        'Tierra de Mafiosos',
        'Baki-Dou',
      ]);
      expect(resolved.first.imdbRating, 7.8);
      expect(resolved.first.rating, 7.8);
      expect(resolved.first.voteCount, 31000);
      expect(resolved.first.imdbId, 'tt33001122');
      // Excluded items never enter.
      expect(resolved.any((s) => s.seriesName.startsWith('EN -')), isFalse);
      expect(resolved.any((s) => s.seriesName.contains('Bluey')), isFalse);
    });

    test('resolvePopularLatestMovies injects missing IMDb rating and protects classic year mismatch', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Test Movies',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://iptv.example.com/movies.m3u',
        ),
      );

      const curYear = 2026;
      final fixedNow = DateTime(curYear, 5, 15);

      await db.replacePlaylistVodItems(plId, [
        // Mainstream hit unrated in Xtream
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'La Odisea',
          cleanTitle: 'La Odisea',
          normalizedTitle: 'laodisea',
          groupName: 'Estrenos 2026',
          platform: 'Otros',
          canonicalGenre: 'Acción',
          streamUrl: 'https://iptv.example.com/odisea.mp4',
          year: curYear,
          rating: null,
          rankScore: 5.5,
        ),
        // Old homonym from 1994 -> must NOT match 2026 release
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'La Odisea',
          cleanTitle: 'La Odisea',
          normalizedTitle: 'laodisea',
          groupName: 'Clásicos',
          platform: 'Otros',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/odisea1994.mp4',
          year: 1994,
          rating: 8.0,
          rankScore: 8.0,
        ),
        // Local documentary with inflated 9.0
        const VodItem(
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'León',
          cleanTitle: 'León',
          normalizedTitle: 'leon',
          groupName: 'Documentales',
          platform: 'Otros',
          canonicalGenre: 'Documentales',
          streamUrl: 'https://iptv.example.com/leon2026.mp4',
          year: curYear,
          rating: 9.0,
          rankScore: 6.4,
        ),
      ]);

      final popular = [
        const PopularReleaseEntry(
          rank: 1,
          title: 'La Odisea',
          originalTitle: 'The Odyssey',
          normalizedTitles: {'laodisea', 'theodyssey'},
          imdbId: 'tt33764258',
          year: curYear,
          imdbScore: 8.4,
          imdbVotes: 95000,
          genres: ['act', 'drm'],
        ),
      ];

      final homeBefore = await db.getVodHomeData(
        MediaContentType.movie,
        playlistId: plId,
      );
      final resolved = await db.resolvePopularLatestMovies(
        popular,
        playlistId: plId,
        fallbackPool: homeBefore.latestQualityMovies,
        now: fixedNow,
      );

      expect(resolved.map((m) => '${m.cleanTitle} (${m.year})').toList(), [
        'La Odisea (2026)',
        'León (2026)',
      ]);
      expect(resolved.first.imdbRating, 8.4);
      expect(resolved.first.voteCount, 95000);
    });
  });

  group('KromaController non-blocking popular latest hydration', () {
    test('hydrates latestQualitySeries in background once per (type, playlistId, dayKey)', () async {
      var fetchCalls = 0;
      final popClient = MockClient((req) async {
        fetchCalls++;
        return http.Response(
          jsonEncode({
            'data': {
              'popularTitles': {
                'edges': [
                  {
                    'node': {
                      'objectType': 'SHOW',
                      'content': {
                        'title': 'Spider-Noir',
                        'originalReleaseYear': 2026,
                        'genres': [
                          {'shortName': 'act'},
                        ],
                        'scoring': {'imdbScore': 8.2, 'imdbVotes': 45000},
                        'externalIds': {'imdbId': 'tt27657135'},
                      },
                    },
                  },
                ],
              },
            },
          }),
          200,
        );
      });

      final popService = LatestReleasesPopularityService(
        httpClient: popClient,
        nowProvider: () => DateTime(2026, 5, 15),
      );

      const initialSeries = SeriesSummary(
        playlistId: 1,
        seriesName: 'Serie Local',
        normalizedTitle: 'serielocal',
        groupName: 'Netflix',
        year: 2026,
        rating: 7.5,
        seasonCount: 1,
        episodeCount: 8,
      );
      const hydratedSeries = SeriesSummary(
        playlistId: 1,
        seriesName: 'Spider-Noir',
        normalizedTitle: 'spidernoir',
        groupName: 'Prime Video',
        year: 2026,
        rating: 8.2,
        imdbRating: 8.2,
        voteCount: 45000,
        seasonCount: 1,
        episodeCount: 8,
      );

      final fakeRepo = _FakeHydrationRepo(
        seriesHome: const VodHomeData(latestQualitySeries: [initialSeries]),
        resolvedSeries: const [hydratedSeries, initialSeries],
      );

      final container = ProviderContainer(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(fakeRepo),
          kromaControllerProvider.overrideWith(
            () => _TestHydrationController(popService),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(kromaControllerProvider.notifier);
      await ctrl.ensureSeriesLoaded(liteOnly: false);
      // Let background microtasks complete.
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final state = container.read(kromaControllerProvider);
      expect(
        state.seriesHomeData.latestQualitySeries.map((s) => s.seriesName).toList(),
        ['Spider-Noir', 'Serie Local'],
      );
      expect(fetchCalls, 1);
      expect(fakeRepo.resolveCalls, 1);

      // Calling ensureSeriesLoaded again on the same day does not re-hydrate.
      await ctrl.ensureSeriesLoaded(liteOnly: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fetchCalls, 1);
      expect(fakeRepo.resolveCalls, 1);
    });
  });
}
