import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/data/services/person_photo_resolver.dart';

void main() {
  test('TVMaze people search is the primary photo source', () async {
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        expect(req.url.host, 'api.tvmaze.com');
        expect(req.url.path, '/search/people');
        return http.Response(
          jsonEncode([
            {
              'score': 0.9,
              'person': {
                'name': 'Bryan Cranston',
                'image': {
                  'medium': 'https://static.tvmaze.com/bryan-medium.jpg',
                  'original': 'https://static.tvmaze.com/bryan-original.jpg',
                },
              },
            },
          ]),
          200,
        );
      }),
    );

    final url = await resolver.resolve('Bryan Cranston');
    expect(url, 'https://static.tvmaze.com/bryan-original.jpg');
    expect(resolver.cachedUrl('Bryan Cranston'), url);
  });

  test('TVMaze falls back to medium when original is missing and Wikipedia upgrades small thumbs to official 500px bucket', () async {
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        if (req.url.host == 'api.tvmaze.com') {
          if (req.url.queryParameters['q'] == 'Medium Only') {
            return http.Response(
              jsonEncode([
                {
                  'score': 1.0,
                  'person': {
                    'name': 'Medium Only',
                    'image': {
                      'medium': 'https://static.tvmaze.com/actor-medium.jpg',
                    },
                  },
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        }
        if (req.url.host == 'en.wikipedia.org') {
          return http.Response(
            jsonEncode({
              'thumbnail': {
                'source':
                    'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/220px-Actor.jpg',
              },
            }),
            200,
          );
        }
        return http.Response('missing', 404);
      }),
    );

    expect(
      await resolver.resolve('Medium Only'),
      'https://static.tvmaze.com/actor-medium.jpg',
    );
    expect(
      await resolver.resolve('Wiki Actor'),
      'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/500px-Actor.jpg',
    );

    // Direct helper checks: snaps non-bucket widths up to official buckets and caps at 1280px.
    expect(
      PersonPhotoResolver.upgradeWikimediaThumbUrl(
        'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/220px-Actor.jpg',
        minWidth: 480,
      ),
      'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/500px-Actor.jpg',
    );
    expect(
      PersonPhotoResolver.upgradeWikimediaThumbUrl(
        'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/330px-Actor.jpg',
        minWidth: 700,
      ),
      'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/960px-Actor.jpg',
    );
    expect(
      PersonPhotoResolver.upgradeWikimediaThumbUrl(
        'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/330px-Actor.jpg',
        minWidth: 2000,
      ),
      'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/1280px-Actor.jpg',
    );
    expect(
      PersonPhotoResolver.upgradeWikimediaThumbUrl(
        'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/640px-Actor.jpg',
      ),
      'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Actor.jpg/640px-Actor.jpg',
    );
    expect(
      PersonPhotoResolver.upgradeWikimediaThumbUrl(
        'https://upload.wikimedia.org/wikipedia/commons/a/ab/Actor.jpg',
      ),
      'https://upload.wikimedia.org/wikipedia/commons/a/ab/Actor.jpg',
    );
  });

  test('falls back to English then Spanish Wikipedia thumbnails', () async {
    final hosts = <String>[];
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        hosts.add(req.url.host);
        if (req.url.host == 'api.tvmaze.com') {
          return http.Response('[]', 200);
        }
        if (req.url.host == 'en.wikipedia.org') {
          expect(req.headers['User-Agent'], contains('KromaTV'));
          return http.Response('{"title":"Denis Villeneuve"}', 200);
        }
        if (req.url.host == 'es.wikipedia.org') {
          expect(req.headers['User-Agent'], contains('KromaTV'));
          return http.Response(
            jsonEncode({
              'thumbnail': {
                'source': 'https://upload.wikimedia.org/denis.jpg',
              },
            }),
            200,
          );
        }
        return http.Response('missing', 404);
      }),
    );

    final url = await resolver.resolve('Denis Villeneuve');
    expect(url, 'https://upload.wikimedia.org/denis.jpg');
    expect(hosts, ['api.tvmaze.com', 'en.wikipedia.org', 'es.wikipedia.org']);
  });

  test('does not permanently cache null after transient network failures across sources',
      () async {
    var offline = true;
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        if (offline) {
          throw http.ClientException('offline');
        }
        return http.Response(
          jsonEncode([
            {
              'score': 1,
              'person': {
                'name': 'Zendaya',
                'image': {'medium': 'https://static.tvmaze.com/zendaya.jpg'},
              },
            },
          ]),
          200,
        );
      }),
    );

    expect(await resolver.resolve('Zendaya'), isNull);
    expect(resolver.hasResolved('Zendaya'), isFalse);

    offline = false;
    expect(
      await resolver.resolve('Zendaya'),
      'https://static.tvmaze.com/zendaya.jpg',
    );
    expect(resolver.hasResolved('Zendaya'), isTrue);
  });

  test('continues to Wikipedia when TVMaze returns a transient 429/500 error',
      () async {
    final hosts = <String>[];
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        hosts.add(req.url.host);
        if (req.url.host == 'api.tvmaze.com') {
          return http.Response('rate limited', 429);
        }
        if (req.url.host == 'en.wikipedia.org') {
          return http.Response(
            jsonEncode({
              'thumbnail': {
                'source':
                    'https://upload.wikimedia.org/wikipedia/commons/thumb/1/12/Justine_Triet.jpg/330px-Justine_Triet.jpg',
              },
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      }),
    );

    final url = await resolver.resolve('Justine Triet');
    expect(
      url,
      'https://upload.wikimedia.org/wikipedia/commons/thumb/1/12/Justine_Triet.jpg/500px-Justine_Triet.jpg',
    );
    expect(resolver.hasResolved('Justine Triet'), isTrue);
    expect(hosts, ['api.tvmaze.com', 'en.wikipedia.org']);
  });

  test('matches hyphenated/accented names flexibly and falls back to IMDb suggestion with UX360 optimization',
      () async {
    final hosts = <String>[];
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        hosts.add(req.url.host);
        if (req.url.host == 'api.tvmaze.com') {
          if (req.url.queryParameters['q'] == 'Timothee Chalamet') {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode([
                  {
                    'score': 1.0,
                    'person': {
                      'name': 'Timothée Chalamet',
                      'image': {
                        'original': 'https://static.tvmaze.com/timothee.jpg',
                      },
                    },
                  },
                ]),
              ),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('[]', 200);
        }
        if (req.url.host == 'en.wikipedia.org' ||
            req.url.host == 'es.wikipedia.org') {
          return http.Response('missing', 404);
        }
        if (req.url.host == 'v3.sg.media-imdb.com') {
          return http.Response(
            jsonEncode({
              'd': [
                {
                  'id': 'tt17009710',
                  'l': 'Milo Machado-Graner',
                  'i': {
                    'imageUrl': 'https://m.media-amazon.com/images/M/wrong_title._V1_.jpg',
                  },
                },
                {
                  'id': 'nm12765432',
                  'l': 'Milo Machado-Graner',
                  'i': {
                    'imageUrl':
                        'https://m.media-amazon.com/images/M/MV5BMiloHeadshot._V1_.jpg',
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('missing', 404);
      }),
    );

    // Accent-flexible match on TVMaze.
    expect(
      await resolver.resolve('Timothee Chalamet'),
      'https://static.tvmaze.com/timothee.jpg',
    );

    hosts.clear();
    // Hyphen-flexible match on IMDb suggestion fallback + UX360 rewrite.
    final miloUrl = await resolver.resolve('Milo Machado Graner');
    expect(
      miloUrl,
      'https://m.media-amazon.com/images/M/MV5BMiloHeadshot._V1_UX360_.jpg',
    );
    expect(
      hosts,
      [
        'api.tvmaze.com',
        'en.wikipedia.org',
        'es.wikipedia.org',
        'v3.sg.media-imdb.com',
      ],
    );

    // Direct helper leaves non-Amazon or already-sized URLs untouched.
    expect(
      PersonPhotoResolver.optimizeImdbImageUrl(
        'https://m.media-amazon.com/images/M/abc._V1_UX360_.jpg',
      ),
      'https://m.media-amazon.com/images/M/abc._V1_UX360_.jpg',
    );
    expect(
      PersonPhotoResolver.optimizeImdbImageUrl(
        'https://cdn.example.com/photo._V1_.jpg',
      ),
      'https://cdn.example.com/photo._V1_.jpg',
    );
  });

  test('deduplicates in-flight lookups and bounds concurrency', () async {
    var inFlight = 0;
    var peak = 0;
    final started = Completer<void>();
    final release = Completer<void>();
    var tvMazeCalls = 0;

    final resolver = PersonPhotoResolver(
      maxConcurrent: 2,
      httpClient: MockClient((req) async {
        tvMazeCalls++;
        inFlight++;
        if (inFlight > peak) peak = inFlight;
        if (!started.isCompleted && tvMazeCalls >= 2) started.complete();
        await release.future;
        inFlight--;
        final name = req.url.queryParameters['q'] ?? 'Unknown';
        return http.Response(
          jsonEncode([
            {
              'score': 1,
              'person': {
                'name': name,
                'image': {'medium': 'https://static.tvmaze.com/$name.jpg'},
              },
            },
          ]),
          200,
        );
      }),
    );

    final first = resolver.resolve('Actor Uno');
    final duplicate = resolver.resolve('Actor Uno');
    final second = resolver.resolve('Actor Dos');
    final third = resolver.resolve('Actor Tres');

    await started.future;
    expect(peak, lessThanOrEqualTo(2));
    expect(resolver.peakActive, lessThanOrEqualTo(2));
    release.complete();

    final urls = await Future.wait([first, duplicate, second, third]);
    expect(urls[0], urls[1]);
    expect(tvMazeCalls, 3);
    expect(peak, lessThanOrEqualTo(2));
  });

  test('prefetchSeriesCast seeds cache from TVMaze embed=cast images', () async {
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        expect(req.url.path, '/singlesearch/shows');
        expect(req.url.queryParameters['embed'], 'cast');
        return http.Response(
          jsonEncode({
            '_embedded': {
              'cast': [
                {
                  'person': {
                    'name': 'Aaron Paul',
                    'image': {
                      'medium': 'https://static.tvmaze.com/aaron.jpg',
                    },
                  },
                },
              ],
            },
          }),
          200,
        );
      }),
    );

    await resolver.prefetchSeriesCast('Breaking Bad');
    expect(
      resolver.cachedUrl('Aaron Paul'),
      'https://static.tvmaze.com/aaron.jpg',
    );
    expect(await resolver.resolve('Aaron Paul'), resolver.cachedUrl('Aaron Paul'));
  });

  test('TVMaze ignores a top-score hit whose name does not match exactly',
      () async {
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        if (req.url.host == 'api.tvmaze.com') {
          return http.Response(
            jsonEncode([
              {
                'score': 0.99,
                'person': {
                  'name': 'Bryan Cranston Jr',
                  'image': {'medium': 'https://static.tvmaze.com/wrong.jpg'},
                },
              },
            ]),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );

    expect(await resolver.resolve('Bryan Cranston'), isNull);
    expect(resolver.hasResolved('Bryan Cranston'), isTrue);
  });

  test('rejects non-https photo URLs from TVMaze and Wikipedia', () async {
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        if (req.url.host == 'api.tvmaze.com') {
          return http.Response(
            jsonEncode([
              {
                'score': 1,
                'person': {
                  'name': 'Zendaya',
                  'image': {'medium': 'http://static.tvmaze.com/zendaya.jpg'},
                },
              },
            ]),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'thumbnail': {'source': 'http://upload.wikimedia.org/zendaya.jpg'},
          }),
          200,
        );
      }),
    );

    expect(await resolver.resolve('Zendaya'), isNull);
  });

  test('does not overwrite a prefetched photo with a later confirmed miss',
      () async {
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        if (req.url.path == '/singlesearch/shows') {
          return http.Response(
            jsonEncode({
              '_embedded': {
                'cast': [
                  {
                    'person': {
                      'name': 'Aaron Paul',
                      'image': {
                        'medium': 'https://static.tvmaze.com/aaron.jpg',
                      },
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        if (req.url.host == 'api.tvmaze.com') {
          return http.Response('[]', 200);
        }
        return http.Response('{}', 404);
      }),
    );

    await resolver.prefetchSeriesCast('Breaking Bad');
    expect(
      await resolver.resolve('Aaron Paul'),
      'https://static.tvmaze.com/aaron.jpg',
    );
  });

  test('an in-flight miss does not erase a photo seeded while the lookup ran',
      () async {
    final lookupStarted = Completer<void>();
    final releaseLookup = Completer<void>();
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        if (req.url.path == '/singlesearch/shows') {
          return http.Response(
            jsonEncode({
              '_embedded': {
                'cast': [
                  {
                    'person': {
                      'name': 'Aaron Paul',
                      'image': {
                        'medium': 'https://static.tvmaze.com/aaron.jpg',
                      },
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        if (!lookupStarted.isCompleted) lookupStarted.complete();
        await releaseLookup.future;
        if (req.url.host == 'api.tvmaze.com') {
          return http.Response('[]', 200);
        }
        return http.Response('{}', 404);
      }),
    );

    final pending = resolver.resolve('Aaron Paul');
    await lookupStarted.future;
    await resolver.prefetchSeriesCast('Breaking Bad');
    releaseLookup.complete();

    expect(await pending, 'https://static.tvmaze.com/aaron.jpg');
    expect(
      resolver.cachedUrl('Aaron Paul'),
      'https://static.tvmaze.com/aaron.jpg',
    );
  });

  test('evicts the least recently used cache entries beyond the bound', () async {
    final resolver = PersonPhotoResolver(
      maxCacheEntries: 2,
      httpClient: MockClient((req) async {
        final name = req.url.queryParameters['q'] ?? 'Unknown';
        return http.Response(
          jsonEncode([
            {
              'score': 1,
              'person': {
                'name': name,
                'image': {'medium': 'https://static.tvmaze.com/$name.jpg'},
              },
            },
          ]),
          200,
        );
      }),
    );

    await resolver.resolve('Actor A');
    await resolver.resolve('Actor B');
    resolver.cachedUrl('Actor A');
    await resolver.resolve('Actor C');

    expect(resolver.cacheLength, 2);
    expect(resolver.hasResolved('Actor B'), isFalse);
    expect(resolver.hasResolved('Actor A'), isTrue);
    expect(resolver.hasResolved('Actor C'), isTrue);
  });

  group('Work character resolution (TVMaze embed=cast + Wikidata SPARQL)', () {
    test('prefetchSeriesCast stores TVMaze character names alongside photos',
        () async {
      final resolver = PersonPhotoResolver(
        httpClient: MockClient((req) async {
          expect(req.url.host, 'api.tvmaze.com');
          expect(req.url.path, '/singlesearch/shows');
          return http.Response(
            jsonEncode({
              '_embedded': {
                'cast': [
                  {
                    'person': {
                      'name': 'Bryan Cranston',
                      'image': {'medium': 'https://static.tvmaze.com/bryan.jpg'},
                    },
                    'character': {'name': 'Walter White'},
                  },
                  {
                    'person': {
                      'name': 'Aaron Paul',
                    },
                    'character': {'name': 'Jesse Pinkman'},
                  },
                ],
              },
            }),
            200,
          );
        }),
      );

      await resolver.prefetchSeriesCast('Breaking Bad');
      expect(
        resolver.cachedCharacter('Breaking Bad', 'Bryan Cranston'),
        'Walter White',
      );
      expect(
        resolver.cachedCharacter('Breaking Bad', 'Aaron Paul'),
        'Jesse Pinkman',
      );

      final chars = await resolver.resolveWorkCharacters(
        mediaKey: 'tt0903747',
        imdbId: 'tt0903747',
        seriesTitle: 'Breaking Bad',
      );
      expect(chars['bryan cranston'], 'Walter White');
      expect(chars['aaron paul'], 'Jesse Pinkman');
      expect(resolver.cachedCharacter('tt0903747', 'Aaron Paul'), 'Jesse Pinkman');
      expect(resolver.requestCount, 1);
    });

    test(
      'resolveWorkCharacters queries Wikidata SPARQL by imdbId, filters Q-IDs, caches and deduplicates in-flight',
      () async {
        var sparqlCalls = 0;
        final release = Completer<void>();
        final started = Completer<void>();
        final resolver = PersonPhotoResolver(
          httpClient: MockClient((req) async {
            sparqlCalls++;
            expect(req.url.host, 'query.wikidata.org');
            expect(req.url.path, '/sparql');
            expect(req.headers['Accept'], 'application/sparql-results+json');
            expect(req.headers['User-Agent'], contains('KromaTV'));
            expect(
              req.url.queryParameters['query'],
              contains('wdt:P345 "tt1160419"'),
            );
            if (!started.isCompleted) started.complete();
            await release.future;
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'results': {
                    'bindings': [
                      {
                        'actorLabel': {'value': 'Timothée Chalamet'},
                        'charLabel': {'value': 'Paul Atreides'},
                      },
                      {
                        'actorLabel': {'value': 'Zendaya'},
                        'charLabel': {'value': 'Chani'},
                      },
                      {
                        'actorLabel': {'value': 'Oscar Isaac'},
                        'charLabel': {'value': 'Q12345'},
                      },
                      {
                        'actorLabel': {'value': 'Q99999'},
                        'charLabel': {'value': 'Lady Jessica'},
                      },
                      {
                        'actorLabel': {'value': 'Rebecca Ferguson'},
                        'charLabel': {'value': '   '},
                      },
                    ],
                  },
                }),
              ),
              200,
              headers: const {
                'content-type': 'application/sparql-results+json; charset=utf-8',
              },
            );
          }),
        );

        final f1 = resolver.resolveWorkCharacters(
          mediaKey: 'tt1160419',
          imdbId: 'tt1160419',
        );
        final f2 = resolver.resolveWorkCharacters(
          mediaKey: 'tt1160419',
          imdbId: 'tt1160419',
        );
        await started.future;
        release.complete();

        final results = await Future.wait([f1, f2]);
        expect(sparqlCalls, 1);
        expect(results[0]['timothée chalamet'], 'Paul Atreides');
        expect(results[0]['zendaya'], 'Chani');
        expect(results[0].containsKey('oscar isaac'), isFalse);
        expect(results[0].containsKey('rebecca ferguson'), isFalse);
        expect(resolver.cachedCharacter('tt1160419', 'Zendaya'), 'Chani');

        final cached = await resolver.resolveWorkCharacters(
          mediaKey: 'tt1160419',
          imdbId: 'tt1160419',
        );
        expect(cached['zendaya'], 'Chani');
        expect(sparqlCalls, 1);
      },
    );

    test('Wikidata transient failure is not cached permanently', () async {
      var calls = 0;
      final resolver = PersonPhotoResolver(
        httpClient: MockClient((req) async {
          calls++;
          if (calls == 1) return http.Response('rate limited', 429);
          return http.Response(
            jsonEncode({
              'results': {
                'bindings': [
                  {
                    'actorLabel': {'value': 'Zendaya'},
                    'charLabel': {'value': 'Chani'},
                  },
                ],
              },
            }),
            200,
          );
        }),
      );

      final first = await resolver.resolveWorkCharacters(
        mediaKey: 'tt1160419',
        imdbId: 'tt1160419',
      );
      expect(first, isEmpty);

      final second = await resolver.resolveWorkCharacters(
        mediaKey: 'tt1160419',
        imdbId: 'tt1160419',
      );
      expect(second['zendaya'], 'Chani');
      expect(calls, 2);
    });
  });
}
