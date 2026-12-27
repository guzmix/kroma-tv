import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/platform_capabilities.dart';
import '../models/vod_item.dart';
import 'vod_taxonomy.dart';
import '../../core/utils/app_log.dart';

class MediaMetadataException implements Exception {
  final String message;

  const MediaMetadataException(this.message);

  @override
  String toString() => message;
}

class EnrichedMediaMetadata {
  final double? compositeRating;
  final double? imdbRating;
  final double? letterboxdRating5;
  final int voteCount;
  final String? ratingSource;
  final String? posterUrl;
  final String? backdropUrl;
  final int? year;
  final String? plot;
  final String? genres;
  final String? castNames;
  final String? director;
  final String? runtime;
  final String? imdbId;

  const EnrichedMediaMetadata({
    this.compositeRating,
    this.imdbRating,
    this.letterboxdRating5,
    this.voteCount = 0,
    this.ratingSource,
    this.posterUrl,
    this.backdropUrl,
    this.year,
    this.plot,
    this.genres,
    this.castNames,
    this.director,
    this.runtime,
    this.imdbId,
  });

  bool get hasUsefulData =>
      compositeRating != null ||
      imdbRating != null ||
      letterboxdRating5 != null ||
      (plot != null && plot!.isNotEmpty) ||
      (posterUrl != null && posterUrl!.isNotEmpty);
}

/// Free, keyless multi-source metadata & ratings engine:
/// 1. Stremio Cinemeta -> IMDb ID, IMDb rating (0..10), HD poster, backdrop, runtime, genres, plot
/// 2. Letterboxd (`/imdb/<ttId>/`) -> Letterboxd rating (0..5) AND real community `ratingCount` votes!
/// 3. TVMaze -> fallback for Series ratings & details
/// Combines IMDb + Letterboxd + TMDB into a weighted composite rating + Bayesian vote-weighted rank.
class MediaMetadataService {
  MediaMetadataService._();
  static final MediaMetadataService instance = MediaMetadataService._();

  static final http.Client _sharedClient = http.Client();
  static final RegExp _imdbIdRegex = RegExp(r'^tt\d+$');
  static const Set<String> _imdbSeriesTypes = {
    'tvseries',
    'tvminiseries',
    'tv series',
    'tv mini-series',
  };
  static const Set<String> _imdbMovieTypes = {
    'movie',
    'tvmovie',
    'feature',
    'tv movie',
  };
  static final RegExp _letterboxdRatingRegex = RegExp(
    r'"ratingValue"\s*:\s*([0-9]+(?:\.[0-9]+)?).*?"ratingCount"\s*:\s*(\d+)',
    dotAll: true,
  );
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');

  static const int _maxCacheEntries = 250;
  static const int _maxTranslationCacheEntries = 400;
  static const int _maxBilingualSearchCacheEntries = 150;
  static int get _maxConcurrent => PlatformCapabilities.isAndroid ? 1 : 3;
  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
  static const String _appUa =
      'KromaTV/1.0 (https://github.com/kroma-tv; contact@kromatv.local)';
  static const String _justWatchEndpoint = 'https://apis.justwatch.com/graphql';
  static const String _justWatchBilingualQuery = r'''
query SearchTitlesEs($search: String!, $types: [ObjectType!]) {
  popularTitles(country: "ES", first: 8, filter: {searchQuery: $search, objectTypes: $types}) {
    edges {
      node {
        objectType
        content(country: "ES", language: "es") {
          title
          originalTitle
          originalReleaseYear
          shortDescription
          externalIds {
            imdbId
          }
        }
      }
    }
  }
}
''';

  static final RegExp _genreSplitRegex = RegExp(r'[,·/|;•]+');
  static final RegExp _spanishDiacriticRegex = RegExp(r'[áéíóúñü¿¡ÁÉÍÓÚÑÜ]');
  static final RegExp _wordTokenRegex = RegExp(r"[a-zA-ZáéíóúñüÁÉÍÓÚÑÜ']+");

  static const Map<String, String> _genreTranslations = {
    'action & adventure': 'Acción y aventura',
    'action and adventure': 'Acción y aventura',
    'sci-fi & fantasy': 'Ciencia ficción y fantasía',
    'sci-fi and fantasy': 'Ciencia ficción y fantasía',
    'science fiction & fantasy': 'Ciencia ficción y fantasía',
    'war & politics': 'Bélico y política',
    'war and politics': 'Bélico y política',
    'science fiction': 'Ciencia ficción',
    'sci-fi': 'Ciencia ficción',
    'action': 'Acción',
    'adventure': 'Aventura',
    'animation': 'Animación',
    'anime': 'Anime',
    'biography': 'Biografía',
    'comedy': 'Comedia',
    'crime': 'Crimen',
    'documentary': 'Documental',
    'drama': 'Drama',
    'family': 'Familia',
    'fantasy': 'Fantasía',
    'film-noir': 'Cine negro',
    'history': 'Historia',
    'horror': 'Terror',
    'kids': 'Infantil',
    'music': 'Música',
    'musical': 'Musical',
    'mystery': 'Misterio',
    'news': 'Noticias',
    'reality': 'Reality',
    'reality-tv': 'Reality',
    'romance': 'Romance',
    'short': 'Cortometraje',
    'soap': 'Telenovela',
    'sport': 'Deportes',
    'sports': 'Deportes',
    'supernatural': 'Sobrenatural',
    'talk': 'Entrevistas',
    'talk-show': 'Entrevistas',
    'thriller': 'Thriller',
    'tv movie': 'Película de TV',
    'war': 'Bélico',
    'western': 'Western',
  };

  static const Set<String> _spanishStopwords = {
    'el', 'la', 'los', 'las', 'de', 'del', 'que', 'en', 'por', 'para', 'con',
    'una', 'uno', 'un', 'su', 'sus', 'pero', 'tras', 'cuando', 'mientras',
    'sobre', 'entre', 'hacia', 'desde', 'hasta', 'donde', 'como', 'este',
    'esta', 'estos', 'estas', 'son', 'está', 'están', 'han', 'sido', 'vida',
    'mundo', 'años', 'historia', 'quien', 'quienes', 'sin', 'todo', 'toda',
    'todos', 'todas', 'después', 'antes', 'durante', 'contra', 'junto',
    'descubre', 'intenta', 'debe', 'encuentra', 'sigue', 'misterioso',
    'familia', 'joven', 'hombre', 'mujer', 'ciudad',
  };

  static const Set<String> _englishStopwords = {
    'the', 'and', 'with', 'from', 'that', 'this', 'their', 'his', 'her', 'who',
    'when', 'where', 'while', 'into', 'after', 'before', 'however', 'about',
    'through', 'against', 'between', 'becomes', 'must', 'finds', 'world',
    'life', 'story', 'years', 'they', 'them', 'she', 'he', 'him', 'has',
    'have', 'been', 'are', 'was', 'were', 'will', 'would', 'out', 'over',
    'under', 'young', 'man', 'woman', 'family', 'whose', 'which',
    'society', 'forces', 'future', 'humankind', 'city', 'fight', 'struggles',
    'follows', 'discovers', 'tries', 'attempting', 'trying', 'during',
  };

  int _activeRequests = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  final LinkedHashMap<String, EnrichedMediaMetadata?> _resultCache =
      LinkedHashMap<String, EnrichedMediaMetadata?>();
  final Map<String, Future<EnrichedMediaMetadata?>> _inFlight = {};
  final LinkedHashMap<String, String> _translationCache =
      LinkedHashMap<String, String>();
  final Map<String, Future<String?>> _inFlightTranslations = {};
  final LinkedHashMap<
      String,
      ({Set<String> imdbIds, Set<String> normalizedAliases})> _bilingualCache =
      LinkedHashMap<String,
          ({Set<String> imdbIds, Set<String> normalizedAliases})>();

  @visibleForTesting
  void clearCache() {
    _resultCache.clear();
    _translationCache.clear();
    _bilingualCache.clear();
  }

  /// Translates known English genre names (from Cinemeta, TMDB, TVMaze, or
  /// English Xtream servers) into clean Spanish instantly with zero latency.
  static String? localizeGenresToSpanish(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return raw;
    final seen = <String>{};
    final out = <String>[];
    for (final piece in trimmed.split(_genreSplitRegex)) {
      final clean = piece.trim();
      if (clean.isEmpty) continue;
      final mapped = _genreTranslations[clean.toLowerCase()] ?? clean;
      if (seen.add(mapped.toLowerCase())) {
        out.add(mapped);
      }
    }
    return out.isEmpty ? null : out.join(', ');
  }

  /// Returns `true` when [raw] contains at least one untranslated English genre.
  static bool hasEnglishGenres(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return false;
    for (final piece in trimmed.split(_genreSplitRegex)) {
      final lower = piece.trim().toLowerCase();
      if (lower.isEmpty) continue;
      final mapped = _genreTranslations[lower];
      if (mapped != null && mapped.toLowerCase() != lower) {
        return true;
      }
    }
    return false;
  }

  /// Fast heuristic detecting whether [raw] is already in Spanish (or too short
  /// to reliably translate) vs clearly in English/non-Spanish.
  static bool looksLikeSpanish(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.length < 18) return true;

    final diacriticMatches = _spanishDiacriticRegex.allMatches(text).length;
    var esHits = diacriticMatches * 2;
    var enHits = 0;

    for (final m in _wordTokenRegex.allMatches(text)) {
      final w = m.group(0)!.toLowerCase();
      if (_spanishStopwords.contains(w)) esHits++;
      if (_englishStopwords.contains(w)) enHits++;
    }

    if (enHits >= 2 && enHits > esHits) return false;
    return true;
  }

  /// Returns `true` when [plot] or [genres] still contains untranslated English
  /// metadata and should be contrasted/localized into Spanish.
  static bool needsSpanishLocalization({String? plot, String? genres}) {
    final hasPlot = plot != null && plot.trim().isNotEmpty;
    if (hasPlot && !looksLikeSpanish(plot)) return true;
    if (hasEnglishGenres(genres)) return true;
    return false;
  }

  /// Fetches the official Spain Spanish synopsis (`shortDescription`) from
  /// JustWatch GraphQL ES for a movie or series. Returns `null` if unavailable.
  Future<String?> fetchSpanishSynopsis({
    required MediaContentType type,
    required String title,
    int? year,
    String? imdbId,
    http.Client? httpClient,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.length < 2) return null;
    final client = httpClient ?? _sharedClient;
    final cleanImdb = imdbId?.trim().toLowerCase();
    final normTarget = ChannelNameNormalizer.normalize(cleanTitle);

    try {
      final resp = await client
          .post(
            Uri.parse(_justWatchEndpoint),
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'User-Agent': _browserUa,
            },
            body: jsonEncode({
              'query': _justWatchBilingualQuery,
              'variables': {
                'search': cleanTitle,
                'types': [type == MediaContentType.series ? 'SHOW' : 'MOVIE'],
              },
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;

      final decoded = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      final dataMap = decoded is Map ? decoded['data'] : null;
      final popularMap = dataMap is Map ? dataMap['popularTitles'] : null;
      final edges = popularMap is Map ? popularMap['edges'] : null;
      if (edges is! List || edges.isEmpty) return null;

      String? bestDesc;
      var bestScore = -1;
      for (final edge in edges) {
        final node = edge is Map ? edge['node'] : null;
        final content = node is Map ? node['content'] : null;
        if (content is! Map) continue;
        final desc = (content['shortDescription']?.toString() ?? '').trim();
        if (desc.length < 20 || !looksLikeSpanish(desc)) continue;

        final extIds = content['externalIds'];
        final extImdb = (extIds is Map ? extIds['imdbId']?.toString() : null)
                ?.trim()
                .toLowerCase() ??
            '';
        final esTitle = (content['title']?.toString() ?? '').trim();
        final origTitle = (content['originalTitle']?.toString() ?? '').trim();
        final esNorm = ChannelNameNormalizer.normalize(esTitle);
        final origNorm = ChannelNameNormalizer.normalize(origTitle);
        final relYear = (content['originalReleaseYear'] as num?)?.toInt();

        var score = 0;
        if (cleanImdb != null && cleanImdb.isNotEmpty && extImdb == cleanImdb) {
          score += 1000;
        }
        if (esNorm == normTarget || origNorm == normTarget) {
          score += 300;
        } else if (normTarget.length >= 4 &&
            (esNorm.contains(normTarget) ||
                origNorm.contains(normTarget) ||
                normTarget.contains(esNorm) ||
                normTarget.contains(origNorm))) {
          score += 120;
        } else if (score == 0) {
          continue;
        }

        if (year != null && relYear != null) {
          final diff = (relYear - year).abs();
          if (diff == 0) {
            score += 150;
          } else if (diff == 1) {
            score += 80;
          } else if (diff > 2 && score < 1000) {
            continue;
          }
        }

        if (score > bestScore) {
          bestScore = score;
          bestDesc = desc;
        }
      }
      return bestDesc;
    } catch (e, st) {
      AppLog.swallowed('media_metadata.justwatch_es_synopsis', e, st);
      return null;
    }
  }

  /// Ensures [raw] text (e.g. a movie/series/episode synopsis) is in Spanish.
  /// Already-Spanish text returns synchronously with zero network traffic.
  /// For movies/series, prefers the official Spain Spanish synopsis from
  /// JustWatch ES first, then falls back to MyMemory Translation API (`en|es`),
  /// cached in memory, gracefully falling back to [raw] if offline.
  Future<String?> ensureSpanishText(
    String? raw, {
    MediaContentType? type,
    String? title,
    int? year,
    String? imdbId,
    http.Client? httpClient,
  }) async {
    final text = raw?.trim() ?? '';
    if (text.isNotEmpty && looksLikeSpanish(text)) return raw;

    final cacheKey = text.isNotEmpty
        ? text
        : '${type?.name ?? "x"}|${(imdbId ?? title ?? "").trim().toLowerCase()}';
    if (cacheKey.isEmpty) return raw;

    if (httpClient == null && _translationCache.containsKey(cacheKey)) {
      final hit = _translationCache.remove(cacheKey)!;
      _translationCache[cacheKey] = hit;
      return hit;
    }
    if (httpClient == null && _inFlightTranslations.containsKey(cacheKey)) {
      return await _inFlightTranslations[cacheKey] ?? raw;
    }

    final future = () async {
      if (type != null && title != null && title.trim().length >= 2) {
        final officialEs = await fetchSpanishSynopsis(
          type: type,
          title: title,
          year: year,
          imdbId: imdbId,
          httpClient: httpClient,
        );
        if (officialEs != null && officialEs.isNotEmpty) {
          return officialEs;
        }
      }
      if (text.isEmpty) return null;
      return _translateToSpanish(text, httpClient: httpClient);
    }();
    if (httpClient == null) {
      _inFlightTranslations[cacheKey] = future;
    }
    try {
      final translated = await future;
      if (translated != null && translated.isNotEmpty) {
        if (httpClient == null) {
          _translationCache.remove(cacheKey);
          _translationCache[cacheKey] = translated;
          while (_translationCache.length > _maxTranslationCacheEntries) {
            _translationCache.remove(_translationCache.keys.first);
          }
        }
        return translated;
      }
      return raw;
    } finally {
      if (httpClient == null) {
        _inFlightTranslations.remove(cacheKey);
      }
    }
  }

  static List<String> _chunkForTranslation(String text, {int maxLen = 440}) {
    if (text.length <= maxLen) return [text];
    final chunks = <String>[];
    final sentences = text.split(RegExp(r'(?<=[.!?])\s+'));
    var current = StringBuffer();
    for (final s in sentences) {
      if (current.isNotEmpty && current.length + 1 + s.length > maxLen) {
        chunks.add(current.toString().trim());
        current = StringBuffer();
      }
      if (s.length > maxLen) {
        if (current.isNotEmpty) {
          chunks.add(current.toString().trim());
          current = StringBuffer();
        }
        chunks.add(s.substring(0, maxLen).trim());
      } else {
        if (current.isNotEmpty) current.write(' ');
        current.write(s);
      }
    }
    if (current.isNotEmpty) {
      chunks.add(current.toString().trim());
    }
    return chunks.take(3).toList(growable: false);
  }

  Future<String?> _translateChunkWithMyMemory(
    String chunk,
    http.Client client,
  ) async {
    try {
      final uri = Uri.https('api.mymemory.translated.net', '/get', {
        'q': chunk,
        'langpair': 'en|es',
      });
      final resp = await client
          .get(uri, headers: const {'User-Agent': _appUa})
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final decoded =
          jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      if (decoded is! Map) return null;
      final data = decoded['responseData'];
      final translated =
          (data is Map ? data['translatedText']?.toString() : null)?.trim() ??
              '';
      if (translated.isEmpty ||
          translated.toUpperCase().contains('MYMEMORY WARNING')) {
        return null;
      }
      return translated;
    } catch (e, st) {
      AppLog.swallowed('media_metadata.translate_es_mymemory', e, st);
      return null;
    }
  }

  /// Secondary free EN→ES fallback used whenever MyMemory is rate-limited
  /// (HTTP 429) or unavailable, so episode synopses still end up in Spanish.
  Future<String?> _translateChunkWithGoogle(
    String chunk,
    http.Client client,
  ) async {
    try {
      final uri = Uri.https('clients5.google.com', '/translate_a/t', {
        'client': 'dict-chrome-ex',
        'sl': 'en',
        'tl': 'es',
        'q': chunk,
      });
      final resp = await client
          .get(uri, headers: const {'User-Agent': _browserUa})
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final decoded =
          jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      final buffer = StringBuffer();
      if (decoded is List) {
        for (final part in decoded) {
          if (part is String) buffer.write(part);
          if (part is List) {
            for (final sub in part) {
              if (sub is String) buffer.write(sub);
            }
          }
        }
      } else if (decoded is Map) {
        final translated = decoded['translatedText']?.toString() ?? '';
        buffer.write(translated);
      }
      final out = buffer.toString().trim();
      if (out.isEmpty || out.toUpperCase().contains('MYMEMORY WARNING')) {
        return null;
      }
      return out;
    } catch (e, st) {
      AppLog.swallowed('media_metadata.translate_es_google', e, st);
      return null;
    }
  }

  Future<String?> _translateToSpanish(
    String text, {
    http.Client? httpClient,
  }) async {
    final client = httpClient ?? _sharedClient;
    final chunks = _chunkForTranslation(text);
    final translatedParts = <String>[];
    try {
      for (final chunk in chunks) {
        final translated =
            await _translateChunkWithMyMemory(chunk, client) ??
                await _translateChunkWithGoogle(chunk, client);
        if (translated == null || translated.isEmpty) return null;
        translatedParts.add(translated);
      }
      final out = translatedParts.join(' ').trim();
      return out.isNotEmpty ? out : null;
    } catch (e, st) {
      AppLog.swallowed('media_metadata.translate_es', e, st);
      return null;
    }
  }

  static bool _matchesBilingualQuery(
    String candidate,
    String normQ,
    Set<String> queryTokens,
  ) {
    final normC = ChannelNameNormalizer.normalize(candidate);
    if (normC.isEmpty) return false;
    if (normC == normQ || normC.contains(normQ) || normQ.contains(normC)) {
      return true;
    }
    if (queryTokens.isEmpty) return false;
    final candTokens = ChannelNameNormalizer.foldForSearch(candidate)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length >= 2)
        .toSet();
    if (candTokens.isEmpty) return false;
    final overlap = queryTokens.intersection(candTokens).length;
    return overlap >= queryTokens.length;
  }

  /// Resolves cross-language (EN ↔ ES) IMDb IDs and normalized title aliases
  /// for a movie/series search query so searching `"Inception"` finds `"Origen"`
  /// and searching `"El caballero oscuro"` finds `"The Dark Knight"`.
  Future<({Set<String> imdbIds, Set<String> normalizedAliases})>
      resolveBilingualSearchAliases(
    String query, {
    MediaContentType? type,
    http.Client? httpClient,
  }) async {
    final clean = query.trim();
    if (clean.length < 2) {
      return (imdbIds: const <String>{}, normalizedAliases: const <String>{});
    }
    final normQ = ChannelNameNormalizer.normalize(clean);
    final queryTokens = ChannelNameNormalizer.foldForSearch(clean)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length >= 2)
        .toSet();
    final cacheKey = '${type?.name ?? "all"}|$normQ';
    if (httpClient == null && _bilingualCache.containsKey(cacheKey)) {
      final hit = _bilingualCache.remove(cacheKey)!;
      _bilingualCache[cacheKey] = hit;
      return hit;
    }

    final client = httpClient ?? _sharedClient;
    final imdbIds = <String>{};
    final aliases = <String>{};

    void addAlias(String? rawTitle) {
      final t = rawTitle?.trim() ?? '';
      if (t.length < 2) return;
      final n = ChannelNameNormalizer.normalize(t);
      if (n.length >= 2 && n != normQ) {
        aliases.add(n);
      }
    }

    final tasks = <Future<void>>[
      // 1. JustWatch GraphQL ES -> exact Spain theatrical title <-> original title + IMDb ID
      () async {
        try {
          final types = <String>[
            if (type == null || type == MediaContentType.movie) 'MOVIE',
            if (type == null || type == MediaContentType.series) 'SHOW',
          ];
          final resp = await client
              .post(
                Uri.parse(_justWatchEndpoint),
                headers: const {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                  'User-Agent': _browserUa,
                },
                body: jsonEncode({
                  'query': _justWatchBilingualQuery,
                  'variables': {
                    'search': clean,
                    'types': types,
                  },
                }),
              )
              .timeout(const Duration(seconds: 3));
          if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return;
          final decoded =
              jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
          final dataMap = decoded is Map ? decoded['data'] : null;
          final popularMap = dataMap is Map ? dataMap['popularTitles'] : null;
          final edges = popularMap is Map ? popularMap['edges'] : null;
          if (edges is! List) return;
          for (final edge in edges) {
            final node = edge is Map ? edge['node'] : null;
            final content = node is Map ? node['content'] : null;
            if (content is! Map) continue;
            final esTitle = (content['title']?.toString() ?? '').trim();
            final origTitle =
                (content['originalTitle']?.toString() ?? '').trim();
            final matched =
                _matchesBilingualQuery(esTitle, normQ, queryTokens) ||
                    _matchesBilingualQuery(origTitle, normQ, queryTokens);
            if (!matched) continue;
            final extIds = content['externalIds'];
            final extImdb =
                (extIds is Map ? extIds['imdbId']?.toString() : null)?.trim() ??
                    '';
            if (_imdbIdRegex.hasMatch(extImdb)) imdbIds.add(extImdb);
            addAlias(esTitle);
            addAlias(origTitle);
          }
        } catch (e, st) {
          AppLog.swallowed('bilingual.justwatch', e, st);
        }
      }(),

      // 2. Cinemeta catalog search -> IMDb IDs + original/English titles
      () async {
        final typesToQuery = <String>[
          if (type == null || type == MediaContentType.movie) 'movie',
          if (type == null || type == MediaContentType.series) 'series',
        ];
        final encoded = Uri.encodeComponent(clean);
        for (final t in typesToQuery) {
          try {
            final uri = Uri.parse(
              'https://v3-cinemeta.strem.io/catalog/$t/top/search=$encoded.json',
            );
            final resp = await client
                .get(uri, headers: const {'User-Agent': _browserUa})
                .timeout(const Duration(seconds: 3));
            if (resp.statusCode != 200) continue;
            final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
            final metas = decoded is Map ? decoded['metas'] : null;
            if (metas is! List) continue;
            for (final raw in metas.take(6)) {
              if (raw is! Map) continue;
              final name = raw['name']?.toString() ?? '';
              final id = (raw['imdb_id'] ?? raw['id'])?.toString().trim() ?? '';
              if (_imdbIdRegex.hasMatch(id)) imdbIds.add(id);
              addAlias(name);
            }
          } catch (e, st) {
            AppLog.swallowed('bilingual.cinemeta', e, st);
          }
        }
      }(),

      // 3. Wikidata bilingual lookup -> maps EN <-> ES localized titles + IMDb ID (P345)
      () async {
        try {
          final searchLangs = const ['en', 'es'];
          final qIds = <String>{};
          for (final lang in searchLangs) {
            final uri = Uri.https('www.wikidata.org', '/w/api.php', {
              'action': 'wbsearchentities',
              'search': clean,
              'language': lang,
              'format': 'json',
              'limit': '5',
            });
            final resp = await client
                .get(uri, headers: const {'User-Agent': _appUa})
                .timeout(const Duration(seconds: 3));
            if (resp.statusCode != 200) continue;
            final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
            final results = decoded is Map ? decoded['search'] : null;
            if (results is! List) continue;
            for (final item in results) {
              if (item is! Map) continue;
              final desc = (item['description']?.toString() ?? '').toLowerCase();
              final isMedia = desc.contains('film') ||
                  desc.contains('movie') ||
                  desc.contains('película') ||
                  desc.contains('pelicula') ||
                  desc.contains('series') ||
                  desc.contains('serie') ||
                  desc.contains('television') ||
                  desc.contains('televisión') ||
                  desc.contains('anime') ||
                  desc.contains('miniserie');
              if (!isMedia) continue;
              final qid = item['id']?.toString().trim() ?? '';
              if (qid.startsWith('Q')) qIds.add(qid);
            }
            if (qIds.length >= 4) break;
          }
          if (qIds.isEmpty) return;

          final entUri = Uri.https('www.wikidata.org', '/w/api.php', {
            'action': 'wbgetentities',
            'ids': qIds.take(5).join('|'),
            'props': 'labels|aliases|claims',
            'languages': 'es|en',
            'format': 'json',
          });
          final entResp = await client
              .get(entUri, headers: const {'User-Agent': _appUa})
              .timeout(const Duration(seconds: 3));
          if (entResp.statusCode != 200) return;
          final entDecoded = jsonDecode(utf8.decode(entResp.bodyBytes));
          final entities = entDecoded is Map ? entDecoded['entities'] : null;
          if (entities is! Map) return;
          for (final ent in entities.values) {
            if (ent is! Map) continue;
            final labels = ent['labels'];
            if (labels is Map) {
              addAlias((labels['es'] as Map?)?['value']?.toString());
              addAlias((labels['en'] as Map?)?['value']?.toString());
            }
            final rawAliases = ent['aliases'];
            if (rawAliases is Map) {
              for (final langKey in const ['es', 'en']) {
                final list = rawAliases[langKey];
                if (list is List) {
                  for (final a in list.take(3)) {
                    if (a is Map) addAlias(a['value']?.toString());
                  }
                }
              }
            }
            final claims = ent['claims'];
            if (claims is Map && claims['P345'] is List) {
              for (final c in claims['P345'] as List) {
                final val = ((c as Map?)?['mainsnak'] as Map?)?['datavalue']
                    ?['value']
                    ?.toString()
                    .trim();
                if (val != null && _imdbIdRegex.hasMatch(val)) {
                  imdbIds.add(val);
                }
              }
            }
          }
        } catch (e, st) {
          AppLog.swallowed('bilingual.wikidata', e, st);
        }
      }(),
    ];

    await Future.wait(tasks);
    final result = (imdbIds: imdbIds, normalizedAliases: aliases);
    if (httpClient == null &&
        (imdbIds.isNotEmpty || aliases.isNotEmpty)) {
      _bilingualCache.remove(cacheKey);
      _bilingualCache[cacheKey] = result;
      while (_bilingualCache.length > _maxBilingualSearchCacheEntries) {
        _bilingualCache.remove(_bilingualCache.keys.first);
      }
    }
    return result;
  }

  Future<EnrichedMediaMetadata?> fetchMetadata({
    required MediaContentType type,
    required String title,
    int? year,
    double? existingTmdbRating,
    bool includeLetterboxd = true,
    http.Client? httpClient,
  }) async {
    final cleanQuery = title.trim();
    if (cleanQuery.length < 2) return null;

    final tmdbKey = existingTmdbRating?.toStringAsFixed(1) ?? '';
    final cacheKey =
        '${type.name}|${cleanQuery.toLowerCase()}|${year ?? ""}|$includeLetterboxd|$tmdbKey';
    if (httpClient == null && _resultCache.containsKey(cacheKey)) {
      final hit = _resultCache.remove(cacheKey);
      _resultCache[cacheKey] = hit;
      return hit;
    }
    if (httpClient == null) {
      final existing = _inFlight[cacheKey];
      if (existing != null) return existing;
    }

    final future = _queuedFetch(
      type: type,
      query: cleanQuery,
      year: year,
      existingTmdbRating: existingTmdbRating,
      includeLetterboxd: includeLetterboxd,
      httpClient: httpClient,
    );
    if (httpClient == null) {
      _inFlight[cacheKey] = future;
    }
    try {
      final result = await future;
      if (httpClient == null && result != null) {
        _resultCache.remove(cacheKey);
        _resultCache[cacheKey] = result;
        while (_resultCache.length > _maxCacheEntries) {
          _resultCache.remove(_resultCache.keys.first);
        }
      }
      return result;
    } finally {
      if (httpClient == null) {
        _inFlight.remove(cacheKey);
      }
    }
  }

  Future<void> _acquireSlot() async {
    if (_activeRequests < _maxConcurrent) {
      _activeRequests++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
  }

  void _releaseSlot() {
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
      return;
    }
    if (_activeRequests > 0) {
      _activeRequests--;
    }
  }

  Future<EnrichedMediaMetadata?> _queuedFetch({
    required MediaContentType type,
    required String query,
    int? year,
    double? existingTmdbRating,
    required bool includeLetterboxd,
    http.Client? httpClient,
  }) async {
    await _acquireSlot();
    try {
      final isSeries = type == MediaContentType.series;
      final cinemeta = await _fetchFromCinemeta(
        isSeries: isSeries,
        query: query,
        year: year,
        httpClient: httpClient,
      );

      double? imdbRating = cinemeta?.imdbRating;
      double? letterboxd5;
      int voteCount = 0;
      String? imdbId = cinemeta?.imdbId;

      // Fetch real Letterboxd score + community vote count directly via IMDb ID redirect!
      if (!isSeries && includeLetterboxd && imdbId != null && imdbId.startsWith('tt')) {
        final lb = await _fetchLetterboxdByImdbId(
          imdbId,
          httpClient: httpClient,
        );
        if (lb != null) {
          letterboxd5 = lb.$1;
          voteCount = lb.$2;
        }
      }

      // Fallback for Series via TVMaze if Cinemeta lacked rating or cast
      EnrichedMediaMetadata? tvMaze;
      if (isSeries &&
          (imdbRating == null ||
              cinemeta?.castNames == null ||
              cinemeta!.castNames!.isEmpty)) {
        tvMaze = await _fetchFromTvMaze(query, httpClient: httpClient);
      }

      final tmdbOrTvMaze = existingTmdbRating ?? tvMaze?.imdbRating;
      final composite = VodTaxonomy.computeCompositeRating(
        imdbRating: imdbRating,
        letterboxdRating5: letterboxd5,
        tmdbRating: tmdbOrTvMaze,
      );

      final sources = <String>[
        if (imdbRating != null) 'IMDb',
        if (letterboxd5 != null) 'Letterboxd',
        if (existingTmdbRating != null) 'TMDB',
        if (tvMaze?.imdbRating != null && existingTmdbRating == null) 'TVMaze',
      ];

      final sourceLabel = sources.length >= 2
          ? 'Media (${sources.join(" + ")})'
          : (sources.isNotEmpty ? sources.first : null);

      final rawPlot = cinemeta?.plot ?? tvMaze?.plot;
      final spanishPlot = await ensureSpanishText(
        rawPlot,
        httpClient: httpClient,
      );
      final spanishGenres = localizeGenresToSpanish(
        cinemeta?.genres ?? tvMaze?.genres,
      );

      return EnrichedMediaMetadata(
        compositeRating: composite,
        imdbRating: imdbRating,
        letterboxdRating5: letterboxd5,
        voteCount: voteCount,
        ratingSource: sourceLabel,
        posterUrl: cinemeta?.posterUrl ?? tvMaze?.posterUrl,
        backdropUrl: cinemeta?.backdropUrl,
        year: cinemeta?.year ?? tvMaze?.year,
        plot: spanishPlot,
        genres: spanishGenres,
        castNames: (cinemeta?.castNames != null &&
                cinemeta!.castNames!.isNotEmpty)
            ? cinemeta.castNames
            : tvMaze?.castNames,
        director: cinemeta?.director,
        runtime: cinemeta?.runtime,
        imdbId: imdbId,
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/media_metadata_service.dart: swallowed error', e, st);
      return null;
    } finally {
      _releaseSlot();
    }
  }

  /// Upgrades low-resolution `images.metahub.space` `/small/` poster and
  /// background URLs returned by Cinemeta to higher-resolution variants
  /// (`/poster/medium/` and `/background/large/`).
  static String? upgradeMetahubImageUrl(
    String? rawUrl, {
    bool isBackground = false,
  }) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return rawUrl;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.toLowerCase() != 'images.metahub.space') {
      return rawUrl;
    }
    final path = uri.path;
    if (path.startsWith('/background/small/')) {
      return uri
          .replace(
            path: path.replaceFirst('/background/small/', '/background/large/'),
          )
          .toString();
    }
    if (path.startsWith('/poster/small/')) {
      return uri
          .replace(
            path: path.replaceFirst(
              '/poster/small/',
              isBackground ? '/poster/large/' : '/poster/medium/',
            ),
          )
          .toString();
    }
    return rawUrl;
  }

  /// Resolves `https://letterboxd.com/imdb/ttXXXXXXX/` and extracts JSON-LD
  /// `ratingValue` (0..5) and `ratingCount` (real community votes).
  Future<(double rating5, int votes)?> _fetchLetterboxdByImdbId(
    String imdbId, {
    http.Client? httpClient,
  }) async {
    try {
      final client = httpClient ?? _sharedClient;
      final uri = Uri.parse('https://letterboxd.com/imdb/$imdbId/');
      final resp = await client
          .get(uri, headers: const {'User-Agent': _browserUa, 'Accept': 'text/html'})
          .timeout(const Duration(seconds: 7));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final html = utf8.decode(resp.bodyBytes, allowMalformed: true);
      final match = _letterboxdRatingRegex.firstMatch(html);
      if (match == null) return null;
      final val5 = double.tryParse(match.group(1) ?? '');
      final cnt = int.tryParse(match.group(2) ?? '') ?? 0;
      if (val5 == null || val5 <= 0 || val5 > 5.0) return null;
      return (double.parse(val5.toStringAsFixed(2)), cnt);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/media_metadata_service.dart: swallowed error', e, st);
      return null;
    }
  }

  /// Resolves an IMDb `tt...` identifier via IMDb's localized suggestion API,
  /// enabling Spanish/international titles to resolve their canonical IMDb ID
  /// when Cinemeta's English-first catalog search returns empty or mismatched
  /// results.
  Future<String?> resolveImdbIdViaImdbSuggestion({
    required bool isSeries,
    required String query,
    int? year,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 7),
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.length < 2) return null;

    final client = httpClient ?? _sharedClient;
    try {
      final encoded = Uri.encodeComponent(cleanQuery);
      final uri = Uri.parse(
        'https://v3.sg.media-imdb.com/suggestion/x/$encoded.json',
      );
      final resp = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': _browserUa,
            },
          )
          .timeout(timeout);
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;

      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      final entries = decoded is Map ? decoded['d'] : null;
      if (entries is! List || entries.isEmpty) return null;

      final allowedTypes = isSeries ? _imdbSeriesTypes : _imdbMovieTypes;
      String? exactYearId;
      String? nearYearId;
      String? firstValidId;

      for (final item in entries) {
        if (item is! Map) continue;
        final id = (item['id']?.toString() ?? '').trim();
        if (!_imdbIdRegex.hasMatch(id)) continue;
        final qid = (item['qid']?.toString() ?? '').trim().toLowerCase();
        final q = (item['q']?.toString() ?? '').trim().toLowerCase();
        if (!allowedTypes.contains(qid) && !allowedTypes.contains(q)) continue;

        firstValidId ??= id;
        if (year != null) {
          final rawY = item['y'];
          final itemYear = rawY is num
              ? rawY.toInt()
              : _parseYearPrefix(rawY?.toString());
          if (itemYear == year) {
            exactYearId ??= id;
            break;
          }
          if (itemYear != null && (itemYear - year).abs() <= 1) {
            nearYearId ??= id;
          }
        }
      }

      return exactYearId ?? nearYearId ?? firstValidId;
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/media_metadata_service.dart: imdb suggestion',
        e,
        st,
      );
      return null;
    }
  }

  bool _cinemetaMatchIsReasonable(
    Map<dynamic, dynamic> candidate,
    String foldedQuery,
    int? year,
  ) {
    final candName = ChannelNameNormalizer.foldForSearch(
      (candidate['name']?.toString() ?? '').trim(),
    );
    final candYear = _parseYearPrefix(
      candidate['releaseInfo']?.toString() ?? candidate['year']?.toString(),
    );
    final exactTitle = candName.isNotEmpty && candName == foldedQuery;
    final partialTitle = candName.isNotEmpty &&
        foldedQuery.isNotEmpty &&
        (candName.contains(foldedQuery) || foldedQuery.contains(candName));

    if (year != null) {
      final nearYear = candYear != null && (candYear - year).abs() <= 1;
      return nearYear || exactTitle;
    }
    return exactTitle || partialTitle;
  }

  Future<EnrichedMediaMetadata?> _fetchFromCinemeta({
    required bool isSeries,
    required String query,
    int? year,
    http.Client? httpClient,
  }) async {
    final client = httpClient ?? _sharedClient;
    final kind = isSeries ? 'series' : 'movie';
    final foldedQuery = ChannelNameNormalizer.foldForSearch(query.trim());

    Map<dynamic, dynamic>? best;
    try {
      final encoded = Uri.encodeComponent(query);
      final searchUri = Uri.parse(
        'https://v3-cinemeta.strem.io/catalog/$kind/top/search=$encoded.json',
      );
      final searchResp = await client
          .get(searchUri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 7));
      if (searchResp.statusCode == 200 && searchResp.bodyBytes.isNotEmpty) {
        final searchJson = jsonDecode(
          utf8.decode(searchResp.bodyBytes, allowMalformed: true),
        );
        final metas = searchJson is Map ? searchJson['metas'] : null;
        if (metas is List && metas.isNotEmpty) {
          Map<dynamic, dynamic>? exactYearMatch;
          Map<dynamic, dynamic>? nearYearMatch;
          Map<dynamic, dynamic>? exactTitleMatch;
          for (final m in metas.take(6)) {
            if (m is! Map) continue;
            final candYear = _parseYearPrefix(
              m['releaseInfo']?.toString() ?? m['year']?.toString(),
            );
            final candName = ChannelNameNormalizer.foldForSearch(
              (m['name']?.toString() ?? '').trim(),
            );
            if (year != null) {
              if (candYear == year && exactYearMatch == null) {
                exactYearMatch = m;
              } else if (candYear != null &&
                  (candYear - year).abs() <= 1 &&
                  nearYearMatch == null) {
                nearYearMatch = m;
              }
            }
            if (candName.isNotEmpty &&
                candName == foldedQuery &&
                exactTitleMatch == null) {
              exactTitleMatch = m;
            }
          }
          best = exactYearMatch ??
              nearYearMatch ??
              exactTitleMatch ??
              (metas.first is Map ? metas.first as Map : null);
        }
      }
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/media_metadata_service.dart: cinemeta search',
        e,
        st,
      );
    }

    String? imdbId;
    final hasReasonableMatch =
        best != null && _cinemetaMatchIsReasonable(best, foldedQuery, year);
    if (!hasReasonableMatch) {
      final suggestedId = await resolveImdbIdViaImdbSuggestion(
        isSeries: isSeries,
        query: query,
        year: year,
        httpClient: client,
      );
      if (suggestedId != null) {
        imdbId = suggestedId;
        best = null;
      }
    }

    imdbId ??=
        (best?['imdb_id']?.toString() ?? best?['id']?.toString() ?? '').trim();
    if (imdbId.isEmpty) return null;

    http.Response metaResp;
    try {
      final metaUri = Uri.parse(
        'https://v3-cinemeta.strem.io/meta/$kind/$imdbId.json',
      );
      metaResp = await client
          .get(metaUri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 7));
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/media_metadata_service.dart: cinemeta meta',
        e,
        st,
      );
      return EnrichedMediaMetadata(
        imdbId: imdbId,
        posterUrl: upgradeMetahubImageUrl(best?['poster']?.toString()),
        backdropUrl: upgradeMetahubImageUrl(
          best?['background']?.toString(),
          isBackground: true,
        ),
        year: _parseYearPrefix(best?['releaseInfo']?.toString()),
      );
    }

    if (metaResp.statusCode != 200 || metaResp.bodyBytes.isEmpty) {
      return EnrichedMediaMetadata(
        imdbId: imdbId,
        posterUrl: upgradeMetahubImageUrl(best?['poster']?.toString()),
        backdropUrl: upgradeMetahubImageUrl(
          best?['background']?.toString(),
          isBackground: true,
        ),
        year: _parseYearPrefix(best?['releaseInfo']?.toString()),
      );
    }

    final metaRoot = jsonDecode(
      utf8.decode(metaResp.bodyBytes, allowMalformed: true),
    );
    final meta = metaRoot is Map ? metaRoot['meta'] : null;
    if (meta is! Map) {
      return EnrichedMediaMetadata(imdbId: imdbId);
    }

    final ratingRaw = meta['imdbRating']?.toString();
    final rating = ratingRaw != null ? double.tryParse(ratingRaw) : null;
    final genresList = meta['genres'];
    final genresStr = genresList is List
        ? genresList.map((e) => e.toString()).take(4).join(' · ')
        : null;
    final castStr = _joinPeopleField(meta['cast'], limit: 15);
    final directorStr = _joinPeopleField(meta['director'], limit: 4);

    return EnrichedMediaMetadata(
      imdbRating: (rating != null && rating > 0 && rating <= 10)
          ? double.parse(rating.toStringAsFixed(1))
          : null,
      posterUrl: upgradeMetahubImageUrl(
        meta['poster']?.toString() ?? best?['poster']?.toString(),
      ),
      backdropUrl: upgradeMetahubImageUrl(
        meta['background']?.toString() ?? best?['background']?.toString(),
        isBackground: true,
      ),
      year: _parseYearPrefix(
        meta['releaseInfo']?.toString() ?? meta['year']?.toString(),
      ),
      plot: meta['description']?.toString(),
      genres: (genresStr != null && genresStr.isNotEmpty) ? genresStr : null,
      castNames: castStr,
      director: directorStr,
      runtime: meta['runtime']?.toString(),
      imdbId: imdbId,
    );
  }

  Future<EnrichedMediaMetadata?> _fetchFromTvMaze(
    String query, {
    http.Client? httpClient,
  }) async {
    final client = httpClient ?? _sharedClient;
    final uri = Uri.parse(
      'https://api.tvmaze.com/singlesearch/shows?q=${Uri.encodeQueryComponent(query)}&embed=cast',
    );
    final resp = await client.get(uri).timeout(const Duration(seconds: 7));
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(utf8.decode(resp.bodyBytes));
    if (data is! Map) return null;

    final ratingMap = data['rating'];
    final avg =
        ratingMap is Map ? (ratingMap['average'] as num?)?.toDouble() : null;
    final imageMap = data['image'];
    final poster = imageMap is Map
        ? (imageMap['original']?.toString() ?? imageMap['medium']?.toString())
        : null;
    final rawSummary = data['summary']?.toString();
    final cleanPlot = rawSummary?.replaceAll(_htmlTagRegex, '').trim();
    final genresList = data['genres'];
    final genresStr = genresList is List
        ? genresList.map((e) => e.toString()).take(4).join(' · ')
        : null;

    String? tvMazeCast;
    final embedded = data['_embedded'];
    if (embedded is Map && embedded['cast'] is List) {
      final names = <String>[];
      final seen = <String>{};
      for (final entry in (embedded['cast'] as List).take(12)) {
        if (entry is Map && entry['person'] is Map) {
          final n = (entry['person']['name']?.toString() ?? '').trim();
          if (n.length >= 2 && seen.add(n.toLowerCase())) {
            names.add(n);
            if (names.length >= 8) break;
          }
        }
      }
      if (names.isNotEmpty) tvMazeCast = names.join(', ');
    }

    return EnrichedMediaMetadata(
      imdbRating: avg != null ? double.parse(avg.toStringAsFixed(1)) : null,
      posterUrl: poster,
      year: _parseYearPrefix(data['premiered']?.toString()),
      plot: cleanPlot,
      genres: (genresStr != null && genresStr.isNotEmpty) ? genresStr : null,
      castNames: tvMazeCast,
    );
  }

  String? _joinPeopleField(dynamic raw, {int limit = 12}) {
    final names = <String>[];
    final seen = <String>{};
    if (raw is List) {
      for (final item in raw) {
        final cleaned = VodTaxonomy.cleanPersonDisplayName(item?.toString() ?? '');
        if (cleaned == null) continue;
        final key = VodTaxonomy.normalizePersonKey(cleaned);
        if (key.isNotEmpty && seen.add(key)) {
          names.add(cleaned);
          if (names.length >= limit) break;
        }
      }
    } else if (raw is String && raw.trim().isNotEmpty) {
      for (final entry in VodTaxonomy.parsePeopleWithKeys(raw, limit: limit)) {
        if (seen.add(entry.key)) {
          names.add(entry.display);
          if (names.length >= limit) break;
        }
      }
    }
    return names.isEmpty ? null : names.join(', ');
  }

  int? _parseYearPrefix(String? raw) {
    if (raw == null || raw.length < 4) return null;
    return int.tryParse(raw.substring(0, 4));
  }
}
