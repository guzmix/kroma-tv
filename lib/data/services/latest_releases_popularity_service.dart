import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../models/vod_item.dart';
import 'vod_taxonomy.dart';

/// A trending/popular recent movie or series release returned by an external
/// popularity signal (JustWatch Spain primary, Cinemeta `top.json` fallback).
class PopularReleaseEntry implements LatestPopularitySignal {
  @override
  final int rank;
  final String title;
  final String? originalTitle;
  final Set<String> normalizedTitles;
  final String? imdbId;
  final int? year;
  @override
  final double? imdbScore;
  @override
  final int imdbVotes;
  final List<String> genres;
  @override
  final bool isNiche;

  const PopularReleaseEntry({
    required this.rank,
    required this.title,
    this.originalTitle,
    required this.normalizedTitles,
    this.imdbId,
    this.year,
    this.imdbScore,
    this.imdbVotes = 0,
    this.genres = const [],
    this.isNiche = false,
  });

  bool isYearCompatible(int? candidateYear) {
    if (year == null || candidateYear == null) return true;
    return (candidateYear - year!).abs() <= 1;
  }
}

/// Fetches real-world popularity rankings for recent quality Movies & Series
/// in Spain (JustWatch GraphQL ES, falling back to Stremio Cinemeta `top.json`).
///
/// Designed to be completely non-blocking and fail-safe: caches per
/// `(MediaContentType, dayKey)`, deduplicates concurrent in-flight requests,
/// and always returns an empty list on any network/parse error.
class LatestReleasesPopularityService {
  static final LatestReleasesPopularityService instance =
      LatestReleasesPopularityService();

  static const String _justWatchEndpoint = 'https://apis.justwatch.com/graphql';
  static const String _cinemetaBaseUrl = 'https://v3-cinemeta.strem.io/catalog';
  static const Duration _requestTimeout = Duration(seconds: 5);
  static const double _minImdbScore = 6.5;
  static const int _lookbackYears = 2;
  static const int _justWatchLimit = 120;

  static const String _browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const String _justWatchQuery = r'''
query GetPopularTitles($country: Country!, $language: Language!, $first: Int!, $filter: TitleFilter) {
  popularTitles(country: $country, first: $first, filter: $filter) {
    edges {
      node {
        objectType
        content(country: $country, language: $language) {
          title
          originalTitle
          originalReleaseYear
          genres {
            shortName
          }
          scoring {
            imdbScore
            imdbVotes
            tmdbScore
          }
          externalIds {
            imdbId
          }
        }
      }
    }
  }
}
''';

  static final RegExp _imdbIdRegex = RegExp(r'^tt\d+$');
  static final RegExp _firstYearRegex = RegExp(r'(19\d{2}|20\d{2})');
  static final RegExp _trailingYearParenRegex = RegExp(r'\s*\((19|20)\d{2}\)\s*$');

  static const Set<String> _nicheGenreCodes = {
    'ani',
    'doc',
    'animation',
    'anime',
    'documentary',
    'documental',
    'documentales',
  };

  final http.Client? _injectedClient;
  final DateTime Function() _nowProvider;
  static final http.Client _sharedClient = http.Client();

  final Map<String, List<PopularReleaseEntry>> _cache = {};
  final Map<String, Future<List<PopularReleaseEntry>>> _inFlight = {};

  LatestReleasesPopularityService({
    http.Client? httpClient,
    DateTime Function()? nowProvider,
  })  : _injectedClient = httpClient,
        _nowProvider = nowProvider ?? DateTime.now;

  http.Client get _client => _injectedClient ?? _sharedClient;

  @visibleForTesting
  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  /// Fetches popular recent releases for [type] (Movies or Series).
  /// Returns an empty list on any error or unsupported type.
  Future<List<PopularReleaseEntry>> fetchPopularLatest(
    MediaContentType type, {
    int? referenceYear,
  }) async {
    if (type != MediaContentType.movie && type != MediaContentType.series) {
      return const [];
    }
    final now = _nowProvider();
    final curYear = referenceYear ?? now.year;
    final dayKey = now.year * 10000 + now.month * 100 + now.day;
    final cacheKey = '${type.name}|$dayKey|$curYear';

    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    final existing = _inFlight[cacheKey];
    if (existing != null) return existing;

    final future = _fetchAndCache(type, curYear: curYear, cacheKey: cacheKey);
    _inFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[cacheKey], future)) {
        _inFlight.remove(cacheKey);
      }
    }
  }

  Future<List<PopularReleaseEntry>> _fetchAndCache(
    MediaContentType type, {
    required int curYear,
    required String cacheKey,
  }) async {
    try {
      final jw = await _fetchFromJustWatch(type, curYear: curYear);
      if (jw.isNotEmpty) {
        _cache[cacheKey] = jw;
        return jw;
      }
    } catch (e, st) {
      AppLog.swallowed('latest_popularity.justwatch', e, st);
    }

    try {
      final cinemeta = await _fetchFromCinemeta(type, curYear: curYear);
      if (cinemeta.isNotEmpty) {
        _cache[cacheKey] = cinemeta;
        return cinemeta;
      }
    } catch (e, st) {
      AppLog.swallowed('latest_popularity.cinemeta', e, st);
    }

    return const [];
  }

  Future<List<PopularReleaseEntry>> _fetchFromJustWatch(
    MediaContentType type, {
    required int curYear,
  }) async {
    final minYear = curYear - _lookbackYears;
    final objectType = type == MediaContentType.series ? 'SHOW' : 'MOVIE';
    final payload = <String, Object?>{
      'operationName': 'GetPopularTitles',
      'query': _justWatchQuery,
      'variables': {
        'country': 'ES',
        'language': 'es',
        'first': _justWatchLimit,
        'filter': {
          'objectTypes': [objectType],
          'releaseYear': {'min': minYear, 'max': curYear},
          'imdbScore': {'min': _minImdbScore},
        },
      },
    };

    final resp = await _client
        .post(
          Uri.parse(_justWatchEndpoint),
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': _browserUserAgent,
          },
          body: jsonEncode(payload),
        )
        .timeout(_requestTimeout);

    if (resp.statusCode != 200) return const [];
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) return const [];

    final data = decoded['data'];
    if (data is! Map<String, dynamic>) return const [];
    final popularTitles = data['popularTitles'];
    if (popularTitles is! Map<String, dynamic>) return const [];
    final edges = popularTitles['edges'];
    if (edges is! List) return const [];

    final seenImdb = <String>{};
    final seenTitles = <String>{};
    final entries = <PopularReleaseEntry>[];

    for (final rawEdge in edges) {
      if (rawEdge is! Map) continue;
      final node = rawEdge['node'];
      if (node is! Map) continue;
      final content = node['content'];
      if (content is! Map) continue;

      final title = (content['title'] as String?)?.trim() ?? '';
      final originalTitleRaw = (content['originalTitle'] as String?)?.trim();
      final originalTitle = (originalTitleRaw != null &&
              originalTitleRaw.isNotEmpty &&
              originalTitleRaw != title)
          ? originalTitleRaw
          : null;
      if (title.isEmpty && originalTitle == null) continue;
      final displayTitle = title.isNotEmpty ? title : originalTitle!;

      final year = _parseInt(content['originalReleaseYear']);
      if (year != null && (year < minYear || year > curYear + 1)) continue;

      final scoring = content['scoring'];
      double? imdbScore;
      int imdbVotes = 0;
      if (scoring is Map) {
        imdbScore = _parsePositiveRating(scoring['imdbScore']) ??
            _parsePositiveRating(scoring['tmdbScore']);
        imdbVotes = _parseInt(scoring['imdbVotes']) ?? 0;
      }
      if (imdbScore != null && imdbScore < _minImdbScore) continue;

      String? imdbId;
      final externalIds = content['externalIds'];
      if (externalIds is Map) {
        imdbId = _normalizeImdbId(externalIds['imdbId']);
      }

      final genres = <String>[];
      final rawGenres = content['genres'];
      if (rawGenres is List) {
        for (final g in rawGenres) {
          if (g is Map) {
            final shortName = (g['shortName'] as String?)?.trim();
            if (shortName != null && shortName.isNotEmpty) {
              genres.add(shortName.toLowerCase());
            }
          } else if (g is String && g.trim().isNotEmpty) {
            genres.add(g.trim().toLowerCase());
          }
        }
      }

      final normTitles = _buildNormalizedTitleSet(displayTitle, originalTitle);
      if (normTitles.isEmpty && imdbId == null) continue;

      if (imdbId != null && !seenImdb.add(imdbId)) continue;
      final primaryNorm = normTitles.isNotEmpty ? normTitles.first : null;
      if (primaryNorm != null && !seenTitles.add(primaryNorm)) continue;

      entries.add(
        PopularReleaseEntry(
          rank: entries.length + 1,
          title: displayTitle,
          originalTitle: originalTitle,
          normalizedTitles: Set.unmodifiable(normTitles),
          imdbId: imdbId,
          year: year,
          imdbScore: imdbScore,
          imdbVotes: imdbVotes < 0 ? 0 : imdbVotes,
          genres: List.unmodifiable(genres),
          isNiche: _isNicheGenres(genres),
        ),
      );
    }

    return List.unmodifiable(entries);
  }

  Future<List<PopularReleaseEntry>> _fetchFromCinemeta(
    MediaContentType type, {
    required int curYear,
  }) async {
    final minYear = curYear - _lookbackYears;
    final catalogType = type == MediaContentType.series ? 'series' : 'movie';
    final uri = Uri.parse('$_cinemetaBaseUrl/$catalogType/top.json');

    final resp = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': _browserUserAgent,
          },
        )
        .timeout(_requestTimeout);

    if (resp.statusCode != 200) return const [];
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) return const [];
    final metas = decoded['metas'];
    if (metas is! List) return const [];

    final seenImdb = <String>{};
    final seenTitles = <String>{};
    final entries = <PopularReleaseEntry>[];

    for (final rawMeta in metas) {
      if (rawMeta is! Map) continue;
      final title = (rawMeta['name'] as String?)?.trim() ?? '';
      if (title.isEmpty) continue;

      final year = _extractReleaseYear(rawMeta['year'], rawMeta['releaseInfo']);
      if (year == null || year < minYear || year > curYear + 1) continue;

      final imdbScore = _parsePositiveRating(rawMeta['imdbRating']);
      if (imdbScore != null && imdbScore < _minImdbScore) continue;

      final imdbId =
          _normalizeImdbId(rawMeta['imdb_id']) ?? _normalizeImdbId(rawMeta['id']);

      final genres = <String>[];
      final rawGenres = rawMeta['genres'] ?? rawMeta['genre'];
      if (rawGenres is List) {
        for (final g in rawGenres) {
          if (g is String && g.trim().isNotEmpty) {
            genres.add(g.trim());
          }
        }
      }

      final normTitles = _buildNormalizedTitleSet(title, null);
      if (normTitles.isEmpty && imdbId == null) continue;

      if (imdbId != null && !seenImdb.add(imdbId)) continue;
      final primaryNorm = normTitles.isNotEmpty ? normTitles.first : null;
      if (primaryNorm != null && !seenTitles.add(primaryNorm)) continue;

      entries.add(
        PopularReleaseEntry(
          rank: entries.length + 1,
          title: title,
          originalTitle: null,
          normalizedTitles: Set.unmodifiable(normTitles),
          imdbId: imdbId,
          year: year,
          imdbScore: imdbScore,
          imdbVotes: 0,
          genres: List.unmodifiable(genres),
          isNiche: _isNicheGenres(genres),
        ),
      );
    }

    return List.unmodifiable(entries);
  }

  static Set<String> _buildNormalizedTitleSet(
    String title,
    String? originalTitle,
  ) {
    final out = <String>{};
    void addVariant(String? raw) {
      if (raw == null || raw.trim().isEmpty) return;
      final stripped = raw.replaceAll(_trailingYearParenRegex, '').trim();
      final norm = ChannelNameNormalizer.normalize(stripped);
      if (norm.isNotEmpty) out.add(norm);
    }

    addVariant(title);
    addVariant(originalTitle);
    return out;
  }

  static bool _isNicheGenres(List<String> genres) {
    for (final raw in genres) {
      final lower = raw.trim().toLowerCase();
      if (_nicheGenreCodes.contains(lower)) return true;
    }
    return false;
  }

  static int? _extractReleaseYear(Object? yearField, Object? releaseInfo) {
    final direct = _parseInt(yearField);
    if (direct != null && direct >= 1900 && direct <= 2100) return direct;
    if (releaseInfo is String) {
      final match = _firstYearRegex.firstMatch(releaseInfo);
      if (match != null) return int.tryParse(match.group(1)!);
    }
    return null;
  }

  static String? _normalizeImdbId(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim().toLowerCase();
    return _imdbIdRegex.hasMatch(trimmed) ? trimmed : null;
  }

  static int? _parseInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static double? _parsePositiveRating(Object? raw) {
    double? parsed;
    if (raw is num) {
      parsed = raw.toDouble();
    } else if (raw is String) {
      parsed = double.tryParse(raw.trim().replaceAll(',', '.'));
    }
    if (parsed == null || !parsed.isFinite || parsed <= 0 || parsed > 10) {
      return null;
    }
    return double.parse(parsed.toStringAsFixed(1));
  }
}
