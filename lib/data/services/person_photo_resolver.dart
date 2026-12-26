import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';

/// Resolves actor/director headshots from free, keyless APIs.
///
/// Lookups are cached in memory, deduplicated per person name, and limited to a
/// small concurrent pool so opening a detail view never waits on photos.
class PersonPhotoResolver {
  PersonPhotoResolver({
    http.Client? httpClient,
    this.maxConcurrent = 3,
    this.maxCacheEntries = 300,
    this.timeout = const Duration(seconds: 4),
    this.userAgent = 'KromaTV/${AppConstants.appVersion} (https://github.com/guzmix/kroma-tv)',
  }) : _client = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  static PersonPhotoResolver instance = PersonPhotoResolver();

  final http.Client _client;
  final bool _ownsClient;
  final int maxConcurrent;
  final int maxCacheEntries;
  final Duration timeout;
  final String userAgent;

  static final RegExp _multiSpaceRegex = RegExp(r'\s+');
  static final RegExp _personPunctuationRegex = RegExp(r"[-–—'’`]+");
  static final RegExp _imdbIdRegex = RegExp(r'^tt\d+$');
  static final RegExp _imdbPersonIdRegex = RegExp(r'^nm\d+$');
  static final RegExp _imdbV1SuffixRegex =
      RegExp(r'\._V1_\.jpg$', caseSensitive: false);
  static final RegExp _wikidataQidRegex = RegExp(r'^Q\d+$');
  static final RegExp _wikimediaThumbWidthRegex =
      RegExp(r'(/thumb/.+/)(\d+)(px-[^/]+)$', caseSensitive: false);
  static const List<int> wikimediaThumbBuckets = <int>[
    250,
    330,
    500,
    960,
    1280,
  ];
  static const int _maxPrefetchedShows = 120;
  static const int _maxWorkCharacterEntries = 150;

  final LinkedHashMap<String, String?> _cache = LinkedHashMap<String, String?>();
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};
  final LinkedHashSet<String> _prefetchedShows = LinkedHashSet<String>();
  final Map<String, Future<void>> _inFlightPrefetches = <String, Future<void>>{};
  final LinkedHashMap<String, Map<String, String>> _workCharactersCache =
      LinkedHashMap<String, Map<String, String>>();
  final Map<String, Future<Map<String, String>>> _inFlightWorkCharacters =
      <String, Future<Map<String, String>>>{};
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  int _active = 0;
  int peakActive = 0;
  int requestCount = 0;

  int get cacheLength => _cache.length;

  static String cacheKey(String name) =>
      name.trim().toLowerCase().replaceAll(_multiSpaceRegex, ' ');

  /// Normalizes person names for flexible matching across sources by folding
  /// diacritics and treating hyphens/apostrophes as spaces (e.g.
  /// `"Milo Machado Graner"` matches `"Milo Machado-Graner"`).
  static String normalizePersonNameForMatch(String name) {
    final folded = ChannelNameNormalizer.foldForSearch(name.trim());
    return folded
        .replaceAll(_personPunctuationRegex, ' ')
        .replaceAll(_multiSpaceRegex, ' ')
        .trim();
  }

  static bool isHttpsUrl(String? raw) {
    final uri = Uri.tryParse((raw ?? '').trim());
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }

  /// Returns a cached URL immediately when present. `null` means unknown or
  /// confirmed missing; callers should keep showing initials.
  String? cachedUrl(String name) {
    final key = cacheKey(name);
    if (key.isEmpty || !_cache.containsKey(key)) return null;
    final value = _cache.remove(key);
    _cache[key] = value;
    return value;
  }

  bool hasResolved(String name) => _cache.containsKey(cacheKey(name));

  Future<String?> resolve(String name) {
    final key = cacheKey(name);
    if (key.length < 2) return Future<String?>.value(null);
    if (_cache.containsKey(key)) return Future<String?>.value(cachedUrl(name));
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = _resolveUncached(name.trim(), key);
    _inFlight[key] = future;
    return future.whenComplete(() => _inFlight.remove(key));
  }

  static String _foldedCharacterKey(String name) =>
      ChannelNameNormalizer.foldForSearch(cacheKey(name));

  /// Returns a cached character name for [personName] in [mediaKey], or `null`
  /// when not yet resolved or unavailable.
  String? cachedCharacter(String mediaKey, String personName) {
    final wKey = cacheKey(mediaKey);
    final pKey = cacheKey(personName);
    if (wKey.isEmpty || pKey.isEmpty) return null;
    final map = _workCharactersCache[wKey];
    if (map == null) return null;
    // Promote LRU entry.
    _workCharactersCache.remove(wKey);
    _workCharactersCache[wKey] = map;
    return map[pKey] ?? map[_foldedCharacterKey(personName)];
  }

  /// Resolves actor -> character mappings for a movie or series using TVMaze
  /// `embed=cast` (for series) and Wikidata SPARQL by [imdbId] (for movies or
  /// series without TVMaze cast characters). Cached with LRU eviction and
  /// deduplicated in flight.
  Future<Map<String, String>> resolveWorkCharacters({
    required String mediaKey,
    String? imdbId,
    String? seriesTitle,
  }) {
    final wKey = cacheKey(mediaKey);
    if (wKey.isEmpty) return Future<Map<String, String>>.value(const {});
    final cached = _workCharactersCache[wKey];
    if (cached != null) {
      _workCharactersCache.remove(wKey);
      _workCharactersCache[wKey] = cached;
      return Future<Map<String, String>>.value(Map.unmodifiable(cached));
    }
    final existing = _inFlightWorkCharacters[wKey];
    if (existing != null) return existing;

    final future = _resolveWorkCharactersUncached(
      wKey: wKey,
      imdbId: imdbId?.trim(),
      seriesTitle: seriesTitle?.trim(),
    );
    _inFlightWorkCharacters[wKey] = future;
    return future.whenComplete(() => _inFlightWorkCharacters.remove(wKey));
  }

  Future<Map<String, String>> _resolveWorkCharactersUncached({
    required String wKey,
    String? imdbId,
    String? seriesTitle,
  }) async {
    var confirmedResponse = false;

    if (seriesTitle != null && seriesTitle.length >= 2) {
      final showKey = cacheKey(seriesTitle);
      if (!_prefetchedShows.contains(showKey)) {
        await prefetchSeriesCast(seriesTitle);
      }
      if (_prefetchedShows.contains(showKey)) {
        confirmedResponse = true;
      }
      final fromShow = _workCharactersCache[showKey];
      if (fromShow != null && fromShow.isNotEmpty) {
        _storeWorkCharacters(wKey, fromShow);
        return Map.unmodifiable(fromShow);
      }
    }

    if (imdbId != null && _imdbIdRegex.hasMatch(imdbId)) {
      final wiki = await _lookupWikidataCharacters(imdbId);
      if (wiki.transientFailure) {
        return const {};
      }
      _storeWorkCharacters(wKey, wiki.characters);
      return Map.unmodifiable(wiki.characters);
    }

    if (confirmedResponse) {
      _storeWorkCharacters(wKey, const {});
    }
    return const {};
  }

  Future<_WorkCharactersResult> _lookupWikidataCharacters(String imdbId) async {
    await _acquireSlot();
    try {
      final query =
          'SELECT ?actorLabel ?charLabel WHERE { '
          '?work wdt:P345 "$imdbId" . '
          '?work p:P161 ?stmt . '
          '?stmt ps:P161 ?actor ; pq:P453 ?char . '
          'SERVICE wikibase:label { bd:serviceParam wikibase:language "es,en". } '
          '} LIMIT 40';
      final uri = Uri.https('query.wikidata.org', '/sparql', {
        'format': 'json',
        'query': query,
      });
      requestCount++;
      final resp = await _client
          .get(
            uri,
            headers: {
              'Accept': 'application/sparql-results+json',
              'User-Agent': userAgent,
            },
          )
          .timeout(timeout);
      if (resp.statusCode != 200) {
        AppLog.warn(
          'PersonPhotoResolver: Wikidata SPARQL HTTP ${resp.statusCode}',
        );
        return const _WorkCharactersResult.transient();
      }
      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) return const _WorkCharactersResult.ok({});
      final results = decoded['results'];
      final bindings = results is Map ? results['bindings'] : null;
      if (bindings is! List) return const _WorkCharactersResult.ok({});

      final map = <String, String>{};
      for (final row in bindings) {
        if (row is! Map) continue;
        final actorObj = row['actorLabel'];
        final charObj = row['charLabel'];
        final actorName =
            actorObj is Map ? (actorObj['value']?.toString() ?? '').trim() : '';
        final charName =
            charObj is Map ? (charObj['value']?.toString() ?? '').trim() : '';
        if (actorName.isEmpty ||
            charName.isEmpty ||
            _wikidataQidRegex.hasMatch(actorName) ||
            _wikidataQidRegex.hasMatch(charName)) {
          continue;
        }
        map.putIfAbsent(cacheKey(actorName), () => charName);
        map.putIfAbsent(_foldedCharacterKey(actorName), () => charName);
      }
      return _WorkCharactersResult.ok(map);
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: Wikidata SPARQL characters', e, st);
      return const _WorkCharactersResult.transient();
    } finally {
      _releaseSlot();
    }
  }

  void _storeWorkCharacters(String wKey, Map<String, String> characters) {
    final copy = Map<String, String>.unmodifiable(characters);
    _workCharactersCache.remove(wKey);
    _workCharactersCache[wKey] = copy;
    while (_workCharactersCache.length > _maxWorkCharacterEntries) {
      _workCharactersCache.remove(_workCharactersCache.keys.first);
    }
  }

  /// Seeds the cache from TVMaze `singlesearch/shows?...&embed=cast` when the
  /// series payload already includes person images.
  Future<void> prefetchSeriesCast(String seriesTitle) {
    final query = seriesTitle.trim();
    if (query.length < 2) return Future<void>.value();
    final showKey = cacheKey(query);
    if (_prefetchedShows.contains(showKey)) return Future<void>.value();
    final existing = _inFlightPrefetches[showKey];
    if (existing != null) return existing;

    final future = _prefetchSeriesCastUncached(query, showKey);
    _inFlightPrefetches[showKey] = future;
    return future.whenComplete(() => _inFlightPrefetches.remove(showKey));
  }

  Future<void> _prefetchSeriesCastUncached(String query, String showKey) async {
    try {
      final uri = Uri.parse(
        'https://api.tvmaze.com/singlesearch/shows?q=${Uri.encodeQueryComponent(query)}&embed=cast',
      );
      requestCount++;
      final resp = await _client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(timeout);
      if (resp.statusCode != 200) {
        AppLog.warn(
          'PersonPhotoResolver: TVMaze embed=cast HTTP ${resp.statusCode}',
        );
        return;
      }
      _prefetchedShows.add(showKey);
      while (_prefetchedShows.length > _maxPrefetchedShows) {
        _prefetchedShows.remove(_prefetchedShows.first);
      }
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      if (decoded is! Map) return;
      final embedded = decoded['_embedded'];
      if (embedded is! Map || embedded['cast'] is! List) return;
      final showChars = <String, String>{};
      for (final entry in embedded['cast'] as List) {
        if (entry is! Map || entry['person'] is! Map) continue;
        final person = entry['person'] as Map;
        final name = (person['name']?.toString() ?? '').trim();
        final url = _imageFromTvMaze(person['image']);
        if (name.length >= 2 && url != null) {
          _store(cacheKey(name), url);
        }
        final character = entry['character'];
        if (name.length >= 2 && character is Map) {
          final charName = (character['name']?.toString() ?? '').trim();
          if (charName.isNotEmpty) {
            showChars.putIfAbsent(cacheKey(name), () => charName);
            showChars.putIfAbsent(_foldedCharacterKey(name), () => charName);
          }
        }
      }
      if (showChars.isNotEmpty) {
        _storeWorkCharacters(showKey, showChars);
      }
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: TVMaze embed=cast', e, st);
    }
  }

  Future<String?> _resolveUncached(String name, String key) async {
    await _acquireSlot();
    try {
      if (_cache.containsKey(key)) return cachedUrl(name);
      var hadTransientFailure = false;

      final tvMaze = await _lookupTvMaze(name);
      if (tvMaze.transientFailure) {
        hadTransientFailure = true;
      } else if (tvMaze.url != null) {
        _store(key, tvMaze.url);
        return _cache[key];
      }

      final wikiEn = await _lookupWikipedia(name, language: 'en');
      if (wikiEn.transientFailure) {
        hadTransientFailure = true;
      } else if (wikiEn.url != null) {
        _store(key, wikiEn.url);
        return _cache[key];
      }

      final wikiEs = await _lookupWikipedia(name, language: 'es');
      if (wikiEs.transientFailure) {
        hadTransientFailure = true;
      } else if (wikiEs.url != null) {
        _store(key, wikiEs.url);
        return _cache[key];
      }

      final imdb = await _lookupImdbPerson(name);
      if (imdb.transientFailure) {
        hadTransientFailure = true;
      } else if (imdb.url != null) {
        _store(key, imdb.url);
        return _cache[key];
      }

      if (hadTransientFailure) {
        return _cache[key];
      }

      // Confirmed miss across all sources: cache the empty result unless a
      // concurrent prefetch already stored a valid photo.
      _store(key, null);
      return _cache[key];
    } finally {
      _releaseSlot();
    }
  }

  Future<_LookupResult> _lookupTvMaze(String name) async {
    try {
      final uri = Uri.parse(
        'https://api.tvmaze.com/search/people?q=${Uri.encodeQueryComponent(name)}',
      );
      requestCount++;
      final resp = await _client
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(timeout);
      if (resp.statusCode != 200) {
        AppLog.warn('PersonPhotoResolver: TVMaze people HTTP ${resp.statusCode}');
        return const _LookupResult.transient();
      }
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      if (decoded is! List || decoded.isEmpty) {
        return const _LookupResult.miss();
      }
      final wanted = normalizePersonNameForMatch(name);
      for (final row in decoded) {
        if (row is! Map || row['person'] is! Map) continue;
        final person = row['person'] as Map;
        final candidate = (person['name']?.toString() ?? '').trim();
        if (candidate.isEmpty ||
            normalizePersonNameForMatch(candidate) != wanted) {
          continue;
        }
        final url = _imageFromTvMaze(person['image']);
        return url == null ? const _LookupResult.miss() : _LookupResult.hit(url);
      }
      return const _LookupResult.miss();
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: TVMaze people search', e, st);
      return const _LookupResult.transient();
    }
  }

  Future<_LookupResult> _lookupImdbPerson(String name) async {
    try {
      final uri = Uri.parse(
        'https://v3.sg.media-imdb.com/suggestion/x/${Uri.encodeComponent(name)}.json',
      );
      requestCount++;
      final resp = await _client
          .get(
            uri,
            headers: {
              'Accept': 'application/json',
              'User-Agent': userAgent,
            },
          )
          .timeout(timeout);
      if (resp.statusCode == 404) return const _LookupResult.miss();
      if (resp.statusCode != 200) {
        AppLog.warn('PersonPhotoResolver: IMDb person HTTP ${resp.statusCode}');
        return const _LookupResult.transient();
      }
      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      final entries = decoded is Map ? decoded['d'] : null;
      if (entries is! List || entries.isEmpty) {
        return const _LookupResult.miss();
      }
      final wanted = normalizePersonNameForMatch(name);
      for (final item in entries) {
        if (item is! Map) continue;
        final id = (item['id']?.toString() ?? '').trim();
        if (!_imdbPersonIdRegex.hasMatch(id)) continue;
        final label = (item['l']?.toString() ?? '').trim();
        if (label.isEmpty || normalizePersonNameForMatch(label) != wanted) {
          continue;
        }
        final imageObj = item['i'];
        final rawUrl =
            imageObj is Map ? imageObj['imageUrl']?.toString().trim() : null;
        if (isHttpsUrl(rawUrl)) {
          return _LookupResult.hit(optimizeImdbImageUrl(rawUrl!));
        }
      }
      return const _LookupResult.miss();
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: IMDb suggestion person', e, st);
      return const _LookupResult.transient();
    }
  }

  /// Rewrites raw multi-MB `m.media-amazon.com` IMDb headshots ending in
  /// `._V1_.jpg` to lightweight `._V1_UX360_.jpg` thumbnails.
  static String optimizeImdbImageUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'm.media-amazon.com') {
      return url;
    }
    if (!_imdbV1SuffixRegex.hasMatch(uri.path)) return url;
    final upgradedPath = uri.path.replaceFirst(
      _imdbV1SuffixRegex,
      '._V1_UX360_.jpg',
    );
    return uri.replace(path: upgradedPath).toString();
  }

  Future<_LookupResult> _lookupWikipedia(
    String name, {
    required String language,
  }) async {
    try {
      final uri = Uri.parse(
        'https://$language.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(name)}',
      );
      requestCount++;
      final resp = await _client
          .get(
            uri,
            headers: {
              'Accept': 'application/json',
              'User-Agent': userAgent,
              'Api-User-Agent': userAgent,
            },
          )
          .timeout(timeout);
      if (resp.statusCode == 404) return const _LookupResult.miss();
      if (resp.statusCode != 200) {
        AppLog.warn(
          'PersonPhotoResolver: Wikipedia $language HTTP ${resp.statusCode}',
        );
        return const _LookupResult.transient();
      }
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      if (decoded is! Map) return const _LookupResult.miss();
      final thumb = decoded['thumbnail'];
      final source = thumb is Map ? thumb['source']?.toString().trim() : null;
      if (isHttpsUrl(source)) {
        return _LookupResult.hit(upgradeWikimediaThumbUrl(source!));
      }
      return const _LookupResult.miss();
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: Wikipedia $language summary', e, st);
      return const _LookupResult.transient();
    }
  }

  static int _officialWikimediaBucket(int minWidth) {
    for (final bucket in wikimediaThumbBuckets) {
      if (bucket >= minWidth) return bucket;
    }
    return wikimediaThumbBuckets.last;
  }

  /// Upgrades undersized Wikimedia thumbnail URLs (`/thumb/.../<N>px-...`) to
  /// an official Wikimedia thumbnail bucket (`>= minWidth`, default `500px`,
  /// capped at `1280px`) so cast avatars stay sharp without triggering HTTP 400
  /// on non-standard sizes. Leaves non-thumb URLs and thumbnails already
  /// `>= targetWidth` untouched.
  static String upgradeWikimediaThumbUrl(String url, {int minWidth = 500}) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return url;
    final host = uri.host.toLowerCase();
    if (!host.endsWith('wikimedia.org') && !host.endsWith('wikipedia.org')) {
      return url;
    }
    final match = _wikimediaThumbWidthRegex.firstMatch(uri.path);
    if (match == null) return url;
    final currentWidth = int.tryParse(match.group(2) ?? '');
    final targetWidth = _officialWikimediaBucket(minWidth);
    if (currentWidth == null || currentWidth >= targetWidth) return url;
    final upgradedPath = uri.path.replaceRange(
      match.start,
      match.end,
      '${match.group(1)}$targetWidth${match.group(3)}',
    );
    return uri.replace(path: upgradedPath).toString();
  }

  String? _imageFromTvMaze(Object? image) {
    if (image is! Map) return null;
    final original = image['original']?.toString().trim();
    if (isHttpsUrl(original)) return original;
    final medium = image['medium']?.toString().trim();
    if (isHttpsUrl(medium)) return medium;
    return null;
  }

  void _store(String key, String? url) {
    final existing = _cache[key];
    if (existing != null &&
        existing.isNotEmpty &&
        (url == null || url.isEmpty)) {
      cachedUrl(key);
      return;
    }
    _cache.remove(key);
    _cache[key] = url;
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  Future<void> _acquireSlot() async {
    if (_active < maxConcurrent) {
      _active++;
      if (_active > peakActive) peakActive = _active;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
    if (_active > peakActive) peakActive = _active;
  }

  void _releaseSlot() {
    if (_waiters.isNotEmpty) {
      // Hand the occupied slot directly to the next waiter.
      _waiters.removeFirst().complete();
      return;
    }
    _active = (_active - 1).clamp(0, maxConcurrent);
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}

class _LookupResult {
  final String? url;
  final bool transientFailure;

  const _LookupResult.hit(this.url) : transientFailure = false;
  const _LookupResult.miss() : url = null, transientFailure = false;
  const _LookupResult.transient() : url = null, transientFailure = true;
}

class _WorkCharactersResult {
  final Map<String, String> characters;
  final bool transientFailure;

  const _WorkCharactersResult.ok(this.characters) : transientFailure = false;
  const _WorkCharactersResult.transient()
      : characters = const {},
        transientFailure = true;
}
