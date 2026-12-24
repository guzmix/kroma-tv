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
    expect(url, 'https://static.tvmaze.com/bryan-medium.jpg');
    expect(resolver.cachedUrl('Bryan Cranston'), url);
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

  test('does not permanently cache null after a transient network failure',
      () async {
    var calls = 0;
    final resolver = PersonPhotoResolver(
      httpClient: MockClient((req) async {
        calls++;
        if (calls == 1) {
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

    expect(
      await resolver.resolve('Zendaya'),
      'https://static.tvmaze.com/zendaya.jpg',
    );
    expect(calls, 2);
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
}
