import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/media_metadata_service.dart';

void main() {
  final service = MediaMetadataService.instance;

  setUp(() {
    service.clearCache();
  });

  group('resolveImdbIdViaImdbSuggestion', () {
    test('resolves Spanish movie title to canonical IMDb ID prioritizing exact year', () async {
      final client = MockClient((req) async {
        expect(req.url.host, 'v3.sg.media-imdb.com');
        expect(req.url.path, contains('/suggestion/x/'));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'd': [
                {
                  'id': 'nm1234567',
                  'l': 'Justine Triet',
                  'q': 'person',
                },
                {
                  'id': 'tt9999999',
                  'l': 'Anatomy of a Fall (Series)',
                  'qid': 'tvSeries',
                  'q': 'TV series',
                  'y': 2023,
                },
                {
                  'id': 'tt1111111',
                  'l': 'Another Fall',
                  'qid': 'movie',
                  'q': 'feature',
                  'y': 2022,
                },
                {
                  'id': 'tt17009710',
                  'l': 'Anatomy of a Fall',
                  'qid': 'movie',
                  'q': 'feature',
                  'y': 2023,
                },
              ],
            }),
          ),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final imdbId = await service.resolveImdbIdViaImdbSuggestion(
        isSeries: false,
        query: 'Anatomía de una caída',
        year: 2023,
        httpClient: client,
      );
      expect(imdbId, 'tt17009710');
    });

    test('filters movie vs series strictly and prioritizes +-1 year before first valid fallback', () async {
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'd': [
              {
                'id': 'tt0100001',
                'l': 'La Casa Movie',
                'qid': 'movie',
                'q': 'feature',
                'y': 2017,
              },
              {
                'id': 'tt0200002',
                'l': 'La Casa Mini',
                'qid': 'tvMiniSeries',
                'q': 'TV mini-series',
                'y': 2010,
              },
              {
                'id': 'tt6468322',
                'l': 'Money Heist',
                'qid': 'tvSeries',
                'q': 'TV series',
                'y': 2018,
              },
            ],
          }),
          200,
        );
      });

      // Exact year missing (2017), +-1 year (2018) beats earlier 2010 series and ignores 2017 movie.
      expect(
        await service.resolveImdbIdViaImdbSuggestion(
          isSeries: true,
          query: 'La casa de papel',
          year: 2017,
          httpClient: client,
        ),
        'tt6468322',
      );

      // Without year, returns first matching series entry.
      expect(
        await service.resolveImdbIdViaImdbSuggestion(
          isSeries: true,
          query: 'La casa de papel',
          httpClient: client,
        ),
        'tt0200002',
      );
    });

    test('returns null cleanly on network errors, non-200 status, empty body or invalid JSON', () async {
      final errorClient = MockClient((_) async {
        throw http.ClientException('network down');
      });
      expect(
        await service.resolveImdbIdViaImdbSuggestion(
          isSeries: false,
          query: 'Anatomía de una caída',
          httpClient: errorClient,
        ),
        isNull,
      );

      final emptyClient = MockClient((_) async => http.Response('{"d":[]}', 200));
      expect(
        await service.resolveImdbIdViaImdbSuggestion(
          isSeries: false,
          query: 'Título inexistente',
          httpClient: emptyClient,
        ),
        isNull,
      );

      final badStatusClient = MockClient((_) async => http.Response('err', 503));
      expect(
        await service.resolveImdbIdViaImdbSuggestion(
          isSeries: false,
          query: 'Anatomía de una caída',
          httpClient: badStatusClient,
        ),
        isNull,
      );

      expect(
        await service.resolveImdbIdViaImdbSuggestion(
          isSeries: false,
          query: ' ',
          httpClient: emptyClient,
        ),
        isNull,
      );
    });
  });

  group('fetchMetadata Cinemeta + IMDb suggestion fallback', () {
    test('falls back to IMDb suggestion and hydrates Cinemeta meta when Cinemeta search misses localized Spanish title', () async {
      final visited = <String>[];
      final client = MockClient((req) async {
        visited.add('${req.url.host}${req.url.path}');
        if (req.url.host == 'v3-cinemeta.strem.io' &&
            req.url.path.startsWith('/catalog/movie/top/search=')) {
          // Simulate mismatched English-index search result with wrong year/title.
          return http.Response(
            jsonEncode({
              'metas': [
                {
                  'id': 'tt0187696',
                  'name': 'Anatomy',
                  'releaseInfo': '2000',
                  'poster': 'https://images.metahub.space/poster/small/tt0187696/img',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'v3.sg.media-imdb.com') {
          return http.Response(
            jsonEncode({
              'd': [
                {
                  'id': 'tt17009710',
                  'l': 'Anatomy of a Fall',
                  'qid': 'movie',
                  'q': 'feature',
                  'y': 2023,
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'v3-cinemeta.strem.io' &&
            req.url.path == '/meta/movie/tt17009710.json') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'meta': {
                  'id': 'tt17009710',
                  'name': 'Anatomy of a Fall',
                  'imdbRating': '7.7',
                  'releaseInfo': '2023',
                  'runtime': '151 min',
                  'poster':
                      'https://images.metahub.space/poster/small/tt17009710/img',
                  'background':
                      'https://images.metahub.space/background/small/tt17009710/img',
                  'description': 'A woman is suspected of her husband death.',
                  'genres': ['Crime', 'Drama', 'Thriller'],
                  'cast': ['Sandra Hüller', 'Swann Arlaud', 'Milo Machado Graner'],
                  'director': ['Justine Triet'],
                },
              }),
            ),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });

      final meta = await service.fetchMetadata(
        type: MediaContentType.movie,
        title: 'Anatomía de una caída',
        year: 2023,
        includeLetterboxd: false,
        httpClient: client,
      );

      expect(meta, isNotNull);
      expect(meta!.imdbId, 'tt17009710');
      expect(meta.imdbRating, 7.7);
      expect(meta.year, 2023);
      expect(
        meta.posterUrl,
        'https://images.metahub.space/poster/medium/tt17009710/img',
      );
      expect(
        meta.backdropUrl,
        'https://images.metahub.space/background/large/tt17009710/img',
      );
      expect(meta.director, 'Justine Triet');
      expect(meta.castNames, contains('Sandra Hüller'));
      expect(
        visited.any((u) => u.startsWith('v3.sg.media-imdb.com/suggestion/x/')),
        isTrue,
      );
      expect(
        visited,
        contains('v3-cinemeta.strem.io/meta/movie/tt17009710.json'),
      );
    });
  });

  group('Spanish metadata localization & bilingual search aliases', () {
    test('localizeGenresToSpanish translates English genres cleanly and deduplicates', () {
      expect(
        MediaMetadataService.localizeGenresToSpanish(
          'Sci-Fi & Fantasy, Drama, Action & Adventure',
        ),
        'Ciencia ficción y fantasía, Drama, Acción y aventura',
      );
      expect(
        MediaMetadataService.localizeGenresToSpanish('Adventure, Sci-Fi'),
        'Aventura, Ciencia ficción',
      );
      expect(
        MediaMetadataService.hasEnglishGenres('Adventure, Sci-Fi'),
        isTrue,
      );
      expect(
        MediaMetadataService.hasEnglishGenres('Aventura, Ciencia ficción'),
        isFalse,
      );
    });

    test('looksLikeSpanish distinguishes English synopses from Spanish synopses', () {
      expect(
        MediaMetadataService.looksLikeSpanish(
          'Two Harkonnen sisters combat forces that threaten the future of humankind.',
        ),
        isFalse,
      );
      expect(
        MediaMetadataService.looksLikeSpanish(
          'Ambientada cinco años antes de los eventos de la película, la serie sigue a un espía rebelde.',
        ),
        isTrue,
      );
    });

    test('resolveBilingualSearchAliases resolves IMDb IDs and cross-language titles from Wikidata', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'v3-cinemeta.strem.io') {
          return http.Response(
            jsonEncode({
              'metas': [
                {
                  'id': 'tt1375666',
                  'imdb_id': 'tt1375666',
                  'name': 'Inception',
                  'type': 'movie',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'www.wikidata.org' &&
            req.url.queryParameters['action'] == 'wbsearchentities') {
          return http.Response(
            jsonEncode({
              'search': [
                {
                  'id': 'Q25188',
                  'description': '2010 science fiction film by Christopher Nolan',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'www.wikidata.org' &&
            req.url.queryParameters['action'] == 'wbgetentities') {
          return http.Response(
            jsonEncode({
              'entities': {
                'Q25188': {
                  'labels': {
                    'en': {'value': 'Inception'},
                    'es': {'value': 'Origen'},
                  },
                  'aliases': {
                    'es': [
                      {'value': 'El origen'},
                    ],
                  },
                  'claims': {
                    'P345': [
                      {
                        'mainsnak': {
                          'datavalue': {'value': 'tt1375666'},
                        },
                      },
                    ],
                  },
                },
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final resolved = await service.resolveBilingualSearchAliases(
        'Inception',
        httpClient: client,
      );
      expect(resolved.imdbIds, contains('tt1375666'));
      expect(resolved.normalizedAliases, contains('origen'));
      expect(resolved.normalizedAliases, contains('elorigen'));
    });

    test('resolveBilingualSearchAliases uses JustWatch ES to map English <-> Spanish theatrical titles cleanly', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'apis.justwatch.com') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'data': {
                  'popularTitles': {
                    'edges': [
                      {
                        'node': {
                          'objectType': 'MOVIE',
                          'content': {
                            'title': 'El caballero oscuro',
                            'originalTitle': 'The Dark Knight',
                            'originalReleaseYear': 2008,
                            'shortDescription':
                                'Batman se enfrenta al Joker en Gotham City.',
                            'externalIds': {'imdbId': 'tt0468569'},
                          },
                        },
                      },
                      {
                        'node': {
                          'objectType': 'MOVIE',
                          'content': {
                            'title': 'Los inmortales',
                            'originalTitle': 'Highlander',
                            'originalReleaseYear': 1986,
                            'shortDescription': 'Un guerrero inmortal.',
                            'externalIds': {'imdbId': 'tt0091203'},
                          },
                        },
                      },
                    ],
                  },
                },
              }),
            ),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final resolved = await service.resolveBilingualSearchAliases(
        'The Dark Knight',
        type: MediaContentType.movie,
        httpClient: client,
      );
      expect(resolved.imdbIds, contains('tt0468569'));
      expect(resolved.imdbIds, isNot(contains('tt0091203')));
      expect(resolved.normalizedAliases, contains('elcaballerooscuro'));
      expect(resolved.normalizedAliases, isNot(contains('losinmortales')));
    });

    test('ensureSpanishText prefers official JustWatch ES synopsis and falls back to MyMemory', () async {
      final jwClient = MockClient((req) async {
        if (req.url.host == 'apis.justwatch.com') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'data': {
                  'popularTitles': {
                    'edges': [
                      {
                        'node': {
                          'objectType': 'MOVIE',
                          'content': {
                            'title': 'Origen',
                            'originalTitle': 'Inception',
                            'originalReleaseYear': 2010,
                            'shortDescription':
                                'Dom Cobb es un ladrón hábil especializado en extraer secretos del subconsciente.',
                            'externalIds': {'imdbId': 'tt1375666'},
                          },
                        },
                      },
                    ],
                  },
                },
              }),
            ),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final officialEs = await service.ensureSpanishText(
        'A thief who steals corporate secrets through dream-sharing technology.',
        type: MediaContentType.movie,
        title: 'Origen',
        year: 2010,
        imdbId: 'tt1375666',
        httpClient: jwClient,
      );
      expect(officialEs, contains('Dom Cobb es un ladrón hábil'));

      final mmClient = MockClient((req) async {
        if (req.url.host == 'api.mymemory.translated.net') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'responseData': {
                  'translatedText':
                      'Dos hermanas Harkonnen luchan contra fuerzas que amenazan el futuro de la humanidad.',
                },
              }),
            ),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final translatedEp = await service.ensureSpanishText(
        'Two Harkonnen sisters combat forces that threaten the future of humankind.',
        httpClient: mmClient,
      );
      expect(translatedEp, contains('Dos hermanas Harkonnen'));
    });

    test('ensureSpanishText falls back to Google translator when MyMemory is rate-limited', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'api.mymemory.translated.net') {
          return http.Response('Too Many Requests', 429);
        }
        if (req.url.host == 'clients5.google.com') {
          expect(req.url.queryParameters['sl'], 'en');
          expect(req.url.queryParameters['tl'], 'es');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode([
                'Un grupo de rebeldes descubre un secreto que cambiará la galaxia para siempre.',
              ]),
            ),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final translated = await service.ensureSpanishText(
        'A group of rebels discovers a secret that will change the galaxy forever.',
        httpClient: client,
      );
      expect(translated, contains('Un grupo de rebeldes descubre'));
    });
  });
}
