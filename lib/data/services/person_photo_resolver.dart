import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';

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
  static const int _maxPrefetchedShows = 120;

  final LinkedHashMap<String, String?> _cache = LinkedHashMap<String, String?>();
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};
  final LinkedHashSet<String> _prefetchedShows = LinkedHashSet<String>();
  final Map<String, Future<void>> _inFlightPrefetches = <String, Future<void>>{};
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  int _active = 0;
  int peakActive = 0;
  int requestCount = 0;

  int get cacheLength => _cache.length;

  static String cacheKey(String name) =>
      name.trim().toLowerCase().replaceAll(_multiSpaceRegex, ' ');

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
      for (final entry in embedded['cast'] as List) {
        if (entry is! Map || entry['person'] is! Map) continue;
        final person = entry['person'] as Map;
        final name = (person['name']?.toString() ?? '').trim();
        final url = _imageFromTvMaze(person['image']);
        if (name.length >= 2 && url != null) {
          _store(cacheKey(name), url);
        }
      }
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: TVMaze embed=cast', e, st);
    }
  }

  Future<String?> _resolveUncached(String name, String key) async {
    await _acquireSlot();
    try {
      if (_cache.containsKey(key)) return cachedUrl(name);

      final tvMaze = await _lookupTvMaze(name);
      if (tvMaze.transientFailure) {
        return _cache[key];
      }
      if (tvMaze.url != null) {
        _store(key, tvMaze.url);
        return _cache[key];
      }

      final wikiEn = await _lookupWikipedia(name, language: 'en');
      if (wikiEn.transientFailure) return _cache[key];
      if (wikiEn.url != null) {
        _store(key, wikiEn.url);
        return _cache[key];
      }

      final wikiEs = await _lookupWikipedia(name, language: 'es');
      if (wikiEs.transientFailure) return _cache[key];

      // Confirmed miss across all sources: cache the empty result unless a
      // concurrent prefetch already stored a valid photo.
      _store(key, wikiEs.url);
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
      final wanted = cacheKey(name);
      for (final row in decoded) {
        if (row is! Map || row['person'] is! Map) continue;
        final person = row['person'] as Map;
        final candidate = (person['name']?.toString() ?? '').trim();
        if (candidate.isEmpty || cacheKey(candidate) != wanted) continue;
        final url = _imageFromTvMaze(person['image']);
        return url == null ? const _LookupResult.miss() : _LookupResult.hit(url);
      }
      return const _LookupResult.miss();
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: TVMaze people search', e, st);
      return const _LookupResult.transient();
    }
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
        return _LookupResult.hit(source!);
      }
      return const _LookupResult.miss();
    } catch (e, st) {
      AppLog.swallowed('PersonPhotoResolver: Wikipedia $language summary', e, st);
      return const _LookupResult.transient();
    }
  }

  String? _imageFromTvMaze(Object? image) {
    if (image is! Map) return null;
    final medium = image['medium']?.toString().trim();
    if (isHttpsUrl(medium)) return medium;
    final original = image['original']?.toString().trim();
    if (isHttpsUrl(original)) return original;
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
