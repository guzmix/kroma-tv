import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/utils/platform_capabilities.dart';
import '../models/stremio_addon.dart';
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
  static final RegExp _letterboxdRatingRegex = RegExp(
    r'"ratingValue"\s*:\s*([0-9]+(?:\.[0-9]+)?).*?"ratingCount"\s*:\s*(\d+)',
    dotAll: true,
  );
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');

  static const int _maxCacheEntries = 250;
  static int get _maxConcurrent => PlatformCapabilities.isAndroid ? 1 : 3;
  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  int _activeRequests = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  final LinkedHashMap<String, EnrichedMediaMetadata?> _resultCache =
      LinkedHashMap<String, EnrichedMediaMetadata?>();
  final Map<String, Future<EnrichedMediaMetadata?>> _inFlight = {};

  Future<EnrichedMediaMetadata?> fetchMetadata({
    required MediaContentType type,
    required String title,
    int? year,
    double? existingTmdbRating,
    bool includeLetterboxd = true,
  }) async {
    final cleanQuery = title.trim();
    if (cleanQuery.length < 2) return null;

    final tmdbKey = existingTmdbRating?.toStringAsFixed(1) ?? '';
    final cacheKey =
        '${type.name}|${cleanQuery.toLowerCase()}|${year ?? ""}|$includeLetterboxd|$tmdbKey';
    if (_resultCache.containsKey(cacheKey)) {
      final hit = _resultCache.remove(cacheKey);
      _resultCache[cacheKey] = hit;
      return hit;
    }
    final existing = _inFlight[cacheKey];
    if (existing != null) return existing;

    final future = _queuedFetch(
      type: type,
      query: cleanQuery,
      year: year,
      existingTmdbRating: existingTmdbRating,
      includeLetterboxd: includeLetterboxd,
    );
    _inFlight[cacheKey] = future;
    try {
      final result = await future;
      if (result != null) {
        _resultCache.remove(cacheKey);
        _resultCache[cacheKey] = result;
        while (_resultCache.length > _maxCacheEntries) {
          _resultCache.remove(_resultCache.keys.first);
        }
      }
      return result;
    } finally {
      _inFlight.remove(cacheKey);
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
  }) async {
    await _acquireSlot();
    try {
      final isSeries = type == MediaContentType.series;
      final cinemeta = await _fetchFromCinemeta(
        isSeries: isSeries,
        query: query,
        year: year,
      );

      double? imdbRating = cinemeta?.imdbRating;
      double? letterboxd5;
      int voteCount = 0;
      String? imdbId = cinemeta?.imdbId;

      // Fetch real Letterboxd score + community vote count directly via IMDb ID redirect!
      if (!isSeries && includeLetterboxd && imdbId != null && imdbId.startsWith('tt')) {
        final lb = await _fetchLetterboxdByImdbId(imdbId);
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
        tvMaze = await _fetchFromTvMaze(query);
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

      return EnrichedMediaMetadata(
        compositeRating: composite,
        imdbRating: imdbRating,
        letterboxdRating5: letterboxd5,
        voteCount: voteCount,
        ratingSource: sourceLabel,
        posterUrl: cinemeta?.posterUrl ?? tvMaze?.posterUrl,
        backdropUrl: cinemeta?.backdropUrl,
        year: cinemeta?.year ?? tvMaze?.year,
        plot: cinemeta?.plot ?? tvMaze?.plot,
        genres: cinemeta?.genres ?? tvMaze?.genres,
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

  /// Searches Cinemeta for movies only, used by external Stremio addons.
  Future<List<CinemetaMovie>> searchCinemetaMovies(
    String query, {
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 7),
    int limit = 8,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.length < 2) return const [];

    final client = httpClient ?? _sharedClient;
    http.Response resp;
    try {
      final encoded = Uri.encodeComponent(cleanQuery);
      final uri = Uri.parse(
        'https://v3-cinemeta.strem.io/catalog/movie/top/search=$encoded.json',
      );
      resp = await client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(timeout);
    } on TimeoutException {
      throw const MediaMetadataException(
        'Tiempo de espera agotado al buscar en Cinemeta.',
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/media_metadata_service.dart: swallowed error', e, st);
      throw const MediaMetadataException(
        'No se pudo conectar con Cinemeta. Comprueba tu conexión.',
      );
    }

    if (resp.statusCode != 200) {
      throw MediaMetadataException(
        'Cinemeta respondió con error (HTTP ${resp.statusCode}).',
      );
    }

    List<dynamic> metas;
    try {
      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      final rawMetas = decoded is Map ? decoded['metas'] : null;
      if (rawMetas is! List) {
        throw const FormatException();
      }
      metas = rawMetas;
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/media_metadata_service.dart: swallowed error', e, st);
      throw const MediaMetadataException(
        'Cinemeta devolvió una respuesta inválida.',
      );
    }

    final out = <CinemetaMovie>[];
    final seen = <String>{};
    for (final raw in metas) {
      if (raw is! Map) continue;
      final type = (raw['type']?.toString() ?? 'movie').trim().toLowerCase();
      if (type.isNotEmpty && type != 'movie') continue;
      final imdbId =
          (raw['imdb_id']?.toString() ?? raw['id']?.toString() ?? '').trim();
      if (!_imdbIdRegex.hasMatch(imdbId) || !seen.add(imdbId)) continue;
      final name = (raw['name']?.toString() ?? '').trim();
      if (name.isEmpty) continue;
      final ratingRaw = raw['imdbRating']?.toString().replaceAll(',', '.');
      final rating = ratingRaw != null ? double.tryParse(ratingRaw) : null;
      out.add(
        CinemetaMovie(
          imdbId: imdbId,
          name: name,
          year: _parseYearPrefix(
            raw['releaseInfo']?.toString() ?? raw['year']?.toString(),
          ),
          posterUrl: upgradeMetahubImageUrl(raw['poster']?.toString()),
          description: raw['description']?.toString(),
          imdbRating: rating != null && rating > 0 && rating <= 10
              ? double.parse(rating.toStringAsFixed(1))
              : null,
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Resolves `https://letterboxd.com/imdb/ttXXXXXXX/` and extracts JSON-LD
  /// `ratingValue` (0..5) and `ratingCount` (real community votes).
  Future<(double rating5, int votes)?> _fetchLetterboxdByImdbId(
    String imdbId,
  ) async {
    try {
      final uri = Uri.parse('https://letterboxd.com/imdb/$imdbId/');
      final resp = await _sharedClient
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

  Future<EnrichedMediaMetadata?> _fetchFromCinemeta({
    required bool isSeries,
    required String query,
    int? year,
  }) async {
    final kind = isSeries ? 'series' : 'movie';
    final encoded = Uri.encodeComponent(query);
    final searchUri = Uri.parse(
      'https://v3-cinemeta.strem.io/catalog/$kind/top/search=$encoded.json',
    );
    final searchResp = await _sharedClient
        .get(searchUri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 7));
    if (searchResp.statusCode != 200) return null;

    final searchJson = jsonDecode(utf8.decode(searchResp.bodyBytes));
    final metas = searchJson is Map ? searchJson['metas'] : null;
    if (metas is! List || metas.isEmpty) return null;

    Map<dynamic, dynamic>? best;
    if (year != null) {
      for (final m in metas.take(6)) {
        if (m is Map) {
          final rel = m['releaseInfo']?.toString() ?? '';
          if (rel.startsWith('$year')) {
            best = m;
            break;
          }
        }
      }
    }
    best ??= metas.first is Map ? metas.first as Map : null;
    if (best == null) return null;

    final imdbId = best['imdb_id']?.toString() ?? best['id']?.toString();
    if (imdbId == null || imdbId.isEmpty) return null;

    final metaUri = Uri.parse(
      'https://v3-cinemeta.strem.io/meta/$kind/$imdbId.json',
    );
    final metaResp = await _sharedClient
        .get(metaUri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 7));
    if (metaResp.statusCode != 200) {
      return EnrichedMediaMetadata(
        imdbId: imdbId,
        posterUrl: upgradeMetahubImageUrl(best['poster']?.toString()),
        backdropUrl: upgradeMetahubImageUrl(
          best['background']?.toString(),
          isBackground: true,
        ),
        year: _parseYearPrefix(best['releaseInfo']?.toString()),
      );
    }

    final metaRoot = jsonDecode(utf8.decode(metaResp.bodyBytes));
    final meta = metaRoot is Map ? metaRoot['meta'] : null;
    if (meta is! Map) return null;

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
        meta['poster']?.toString() ?? best['poster']?.toString(),
      ),
      backdropUrl: upgradeMetahubImageUrl(
        meta['background']?.toString() ?? best['background']?.toString(),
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

  Future<EnrichedMediaMetadata?> _fetchFromTvMaze(String query) async {
    final uri = Uri.parse(
      'https://api.tvmaze.com/singlesearch/shows?q=${Uri.encodeQueryComponent(query)}&embed=cast',
    );
    final resp = await _sharedClient.get(uri).timeout(const Duration(seconds: 7));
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
