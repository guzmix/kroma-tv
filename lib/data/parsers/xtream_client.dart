import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../models/channel.dart';
import '../models/vod_item.dart';
import '../services/vod_taxonomy.dart';
import 'm3u_parser.dart';
import '../../core/utils/app_log.dart';

class XtreamSeriesEpisodesException implements Exception {
  final String message;
  final int? statusCode;

  const XtreamSeriesEpisodesException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

Map<String, dynamic>? _decodeXtreamSeriesInfoBytes(List<int> bytes) {
  final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
  if (decoded is Map) return Map<String, dynamic>.from(decoded);
  return null;
}

class XtreamCredentials {
  final String serverUrl;
  final String username;
  final String password;

  const XtreamCredentials({
    required this.serverUrl,
    required this.username,
    required this.password,
  });
}

class XtreamFetchResult {
  final List<Channel> channels;
  final List<VodItem> vodItems;
  final String epgUrl;

  const XtreamFetchResult({
    required this.channels,
    required this.vodItems,
    required this.epgUrl,
  });
}

class XtreamVodDetail {
  final String? plot;
  final String? genres;
  final String? castNames;
  final String? director;
  final String? runtime;
  final String? backdropUrl;
  final String? posterUrl;
  final int? year;
  final double? rating;

  const XtreamVodDetail({
    this.plot,
    this.genres,
    this.castNames,
    this.director,
    this.runtime,
    this.backdropUrl,
    this.posterUrl,
    this.year,
    this.rating,
  });
}

class XtreamClient {
  static final http.Client _sharedClient = http.Client();
  static final RegExp _numericStreamIdRegex = RegExp(
    r'^\d+(?:\.(?:ts|m3u8|mkv|mp4|avi))?$',
    caseSensitive: false,
  );
  static final RegExp _digitsOnlyRegex = RegExp(r'^\d+$');
  static final RegExp _invisibleCharsRegex = RegExp(
    r'[\u200B-\u200F\u202A-\u202E\uFEFF]',
  );

  /// Auto-detects Xtream Codes server credentials either from:
  /// 1) An M3U playlist URL like `http://host:8080/get.php?username=U&password=P&type=m3u_plus`, OR
  /// 2) Embedded channel stream URLs inside any custom/Dropbox/local M3U like:
  ///    `http://host:8080/live/<user>/<pass>/<id>.ts` or `http://host:8080/<user>/<pass>/<id>`.
  static XtreamCredentials? detectCredentials({
    String? playlistUrl,
    Iterable<String> sampleStreamUrls = const [],
  }) {
    // 1. Check playlist URL itself (e.g. get.php?username=...&password=...)
    if (playlistUrl != null && playlistUrl.startsWith('http')) {
      final uri = Uri.tryParse(playlistUrl.trim());
      if (uri != null && uri.host.isNotEmpty) {
        final u = uri.queryParameters['username']?.trim();
        final p = uri.queryParameters['password']?.trim();
        if (u != null && u.isNotEmpty && p != null && p.isNotEmpty) {
          return XtreamCredentials(
            serverUrl: _originOf(uri),
            username: u,
            password: p,
          );
        }
      }
    }

    // 2. Scan embedded stream URLs inside the M3U (like custom organized Dropbox M3Us!)
    final counts = <String, int>{};
    final credsByKey = <String, XtreamCredentials>{};
    var scanned = 0;

    for (final raw in sampleStreamUrls) {
      if (scanned >= 80) break;
      scanned++;
      final uri = Uri.tryParse(raw.trim());
      if (uri == null || uri.host.isEmpty) continue;
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();

      String? user;
      String? pass;
      String? idPart;

      if (segs.length == 4 &&
          (segs[0] == 'live' || segs[0] == 'movie' || segs[0] == 'series')) {
        user = segs[1];
        pass = segs[2];
        idPart = segs[3];
      } else if (segs.length == 3) {
        user = segs[0];
        pass = segs[1];
        idPart = segs[2];
      }

      if (user == null || pass == null || idPart == null) continue;
      // Last segment must be a numeric stream ID (optionally followed by .ts/.m3u8/.mkv/.mp4)
      if (!_numericStreamIdRegex.hasMatch(idPart)) {
        continue;
      }
      // Exclude obvious static/CDN paths
      if (user.toLowerCase() == 'hls' ||
          user.toLowerCase() == 'live' ||
          pass.toLowerCase() == 'hls') {
        continue;
      }

      final origin = _originOf(uri);
      final key = '$origin|$user|$pass';
      counts[key] = (counts[key] ?? 0) + 1;
      credsByKey.putIfAbsent(
        key,
        () => XtreamCredentials(
          serverUrl: origin,
          username: user!,
          password: pass!,
        ),
      );
    }

    if (counts.isEmpty) return null;
    // Pick the dominant Xtream provider seen across stream URLs (require >=2 matches if >2 streams)
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = sorted.first;
    if (scanned >= 3 && best.value < 2) return null;
    return credsByKey[best.key];
  }

  static String _originOf(Uri uri) {
    final portPart = uri.hasPort &&
            !((uri.scheme == 'http' && uri.port == 80) ||
                (uri.scheme == 'https' && uri.port == 443))
        ? ':${uri.port}'
        : '';
    return '${uri.scheme}://${uri.host}$portPart';
  }

  static Future<XtreamFetchResult> fetchLiveChannels({
    required String serverUrl,
    required String username,
    required String password,
    required int playlistId,
    String userAgent = AppConstants.defaultUserAgent,
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final headers = {'User-Agent': userAgent};
    final u = Uri.encodeQueryComponent(username);
    final p = Uri.encodeQueryComponent(password);

    Uri api(String action) =>
        Uri.parse('$base/player_api.php?username=$u&password=$p&action=$action');

    final catResp = await _sharedClient
        .get(api('get_live_categories'), headers: headers)
        .timeout(AppConstants.playlistFetchTimeout);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final streamsResp = await _sharedClient
        .get(api('get_live_streams'), headers: headers)
        .timeout(AppConstants.playlistFetchTimeout);

    if (streamsResp.statusCode != 200) {
      throw Exception(
        'Error Xtream Codes (HTTP ${streamsResp.statusCode}). Revisa servidor, usuario y contraseña.',
      );
    }

    final catBytes = catResp.statusCode == 200 ? catResp.bodyBytes : null;
    final streamBytes = streamsResp.bodyBytes;
    final channels = await Isolate.run(
      () => _parseLiveChannelsPayload(
        catBytes: catBytes,
        streamBytes: streamBytes,
        base: base,
        username: username,
        password: password,
        playlistId: playlistId,
        userAgent: userAgent,
      ),
    );

    final vodItems = await fetchVodAndSeriesCatalog(
      serverUrl: base,
      username: username,
      password: password,
      playlistId: playlistId,
      userAgent: userAgent,
    );

    final epgUrl = '$base/xmltv.php?username=$u&password=$p';
    return XtreamFetchResult(
      channels: channels,
      vodItems: vodItems,
      epgUrl: epgUrl,
    );
  }

  static Map<String, String> _parseCategoryMapFromJson(String? rawJson) {
    final map = <String, String>{};
    if (rawJson == null || rawJson.isEmpty) return map;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            final id = item['category_id']?.toString();
            final name = item['category_name']?.toString();
            if (id != null && name != null && name.isNotEmpty) {
              map[id] = name;
            }
          }
        }
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/parsers/xtream_client.dart: swallowed error', e, st);
    }
    return map;
  }

  static List<Channel> _parseLiveChannelsPayload({
    required List<int>? catBytes,
    required List<int> streamBytes,
    required String base,
    required String username,
    required String password,
    required int playlistId,
    required String userAgent,
  }) {
    final categoryNames = _parseCategoryMapFromJson(
      catBytes != null ? utf8.decode(catBytes, allowMalformed: true) : null,
    );
    final decodedStreams = jsonDecode(
      utf8.decode(streamBytes, allowMalformed: true),
    );
    if (decodedStreams is! List) {
      throw Exception(
        'Respuesta Xtream inesperada (no es una lista de canales).',
      );
    }

    final channels = <Channel>[];
    var numCounter = 1;

    for (final raw in decodedStreams) {
      if (raw is! Map) continue;
      final streamId = raw['stream_id']?.toString();
      if (streamId == null || streamId.isEmpty) continue;

      final rawName = (raw['name']?.toString() ?? 'Canal $numCounter').trim();
      final cleanName = ChannelNameNormalizer.cleanDisplayName(rawName);
      final catId = raw['category_id']?.toString() ?? '';
      final group = categoryNames[catId] ?? 'General';
      final icon = raw['stream_icon']?.toString();
      final epgId = raw['epg_channel_id']?.toString();
      final chNo = int.tryParse(raw['num']?.toString() ?? '') ?? numCounter;

      final streamUrl = '$base/live/$username/$password/$streamId.ts';

      channels.add(
        Channel(
          playlistId: playlistId,
          channelNumber: chNo,
          name: cleanName,
          normalizedName: ChannelNameNormalizer.normalize(cleanName),
          streamUrl: streamUrl,
          logoUrl: (icon != null && icon.startsWith('http')) ? icon : null,
          groupName: group,
          tvgId: (epgId != null && epgId.isNotEmpty) ? epgId : null,
          tvgName: cleanName,
          userAgent: userAgent,
        ),
      );
      numCounter++;
    }
    return channels;
  }

  /// Fetches BOTH Movies (`get_vod_streams`) AND Series (`get_series`) from an Xtream server,
  /// decoding UTF-8 & parsing large JSON catalogs in a background isolate so UI never stutters.
  static Future<List<VodItem>> fetchVodAndSeriesCatalog({
    required String serverUrl,
    required String username,
    required String password,
    required int playlistId,
    String userAgent = AppConstants.defaultUserAgent,
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final headers = {'User-Agent': userAgent};
    final u = Uri.encodeQueryComponent(username);
    final p = Uri.encodeQueryComponent(password);

    Uri api(String action) =>
        Uri.parse('$base/player_api.php?username=$u&password=$p&action=$action');

    Future<List<int>?> safeGetBytes(String action) async {
      try {
        final r = await _sharedClient
            .get(api(action), headers: headers)
            .timeout(const Duration(seconds: 45));
        if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
          return r.bodyBytes;
        }
      } catch (e, st) {
        AppLog.swallowed('lib/data/parsers/xtream_client.dart: swallowed error', e, st);
      }
      return null;
    }

    // Fetch sequentially with a polite pause so Xtream/Cloudflare anti-flood
    // WAFs never rate-limit the account on player_api.php.
    final vodCatBytes = await safeGetBytes('get_vod_categories');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final vodStreamsBytes = await safeGetBytes('get_vod_streams');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final seriesCatBytes = await safeGetBytes('get_series_categories');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final seriesBytes = await safeGetBytes('get_series');

    return Isolate.run(
      () => _parseVodAndSeriesPayloads(
        base: base,
        username: username,
        password: password,
        playlistId: playlistId,
        userAgent: userAgent,
        vodCatJson: vodCatBytes != null
            ? utf8.decode(vodCatBytes, allowMalformed: true)
            : null,
        vodStreamsJson: vodStreamsBytes != null
            ? utf8.decode(vodStreamsBytes, allowMalformed: true)
            : null,
        seriesCatJson: seriesCatBytes != null
            ? utf8.decode(seriesCatBytes, allowMalformed: true)
            : null,
        seriesJson: seriesBytes != null
            ? utf8.decode(seriesBytes, allowMalformed: true)
            : null,
      ),
    );
  }

  static List<VodItem> _parseVodAndSeriesPayloads({
    required String base,
    required String username,
    required String password,
    required int playlistId,
    required String userAgent,
    String? vodCatJson,
    String? vodStreamsJson,
    String? seriesCatJson,
    String? seriesJson,
  }) {
    final result = <VodItem>[];

    Map<String, String> decodeCatMap(String? rawJson) {
      final map = <String, String>{};
      if (rawJson == null || rawJson.isEmpty) return map;
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final id = item['category_id']?.toString();
              final name = item['category_name']?.toString();
              if (id != null && name != null && name.isNotEmpty) {
                map[id] = name;
              }
            }
          }
        }
      } catch (e, st) {
        AppLog.swallowed('lib/data/parsers/xtream_client.dart: swallowed error', e, st);
      }
      return map;
    }

    // 1. Movies (`get_vod_streams`)
    if (vodStreamsJson != null && vodStreamsJson.isNotEmpty) {
      try {
        final vodCats = decodeCatMap(vodCatJson);
        final list = jsonDecode(vodStreamsJson);
        if (list is List) {
          for (final raw in list) {
            if (raw is! Map) continue;
            final streamId = raw['stream_id']?.toString();
            if (streamId == null || streamId.isEmpty) continue;
            final rawName = (raw['name']?.toString() ?? '').trim();
            if (rawName.isEmpty) continue;
            final ext = (raw['container_extension']?.toString() ?? 'mkv').trim();
            final safeExt = ext.isEmpty ? 'mkv' : ext;
            final catId = raw['category_id']?.toString() ?? '';
            final group = VodTaxonomy.repairMojibake(vodCats[catId] ?? 'Películas');
            final icon = raw['stream_icon']?.toString();
            final score = _parseXtreamRating(raw['rating'], raw['rating_5based']);
            final streamUrl = '$base/movie/$username/$password/$streamId.$safeExt';
            final cls = M3uParser.classifyEntry(
              name: rawName,
              group: group,
              streamUrl: streamUrl,
              attrRating: score,
            );
            final platform = VodTaxonomy.extractPlatform(group);
            final rawCast = raw['cast']?.toString() ?? raw['actors']?.toString();
            final rawDirector = raw['director']?.toString();
            final rawPlot = raw['plot']?.toString() ?? raw['description']?.toString();
            final rawGenre = raw['genre']?.toString();
            final canonicalGenre = VodTaxonomy.extractCanonicalGenre(
              group,
              apiGenres: rawGenre,
            );
            final poster = (icon != null && icon.startsWith('http')) ? icon : null;
            final normalizedTitle = ChannelNameNormalizer.normalize(cls.cleanTitle);
            final rankScore = VodTaxonomy.computeRankScore(
              cleanTitle: cls.cleanTitle,
              normalizedTitle: normalizedTitle,
              rawGroup: group,
              tmdbRating: score,
              year: cls.year,
              hasPoster: poster != null,
            );

            result.add(
              VodItem(
                playlistId: playlistId,
                contentType: MediaContentType.movie,
                title: rawName,
                cleanTitle: cls.cleanTitle,
                normalizedTitle: normalizedTitle,
                groupName: group,
                platform: platform,
                canonicalGenre: canonicalGenre,
                streamUrl: streamUrl,
                posterUrl: poster,
                year: cls.year,
                rating: score,
                ratingSource: score != null ? 'TMDB' : null,
                tmdbRating: score,
                rankScore: rankScore,
                plot: (rawPlot != null && rawPlot.trim().isNotEmpty)
                    ? VodTaxonomy.repairMojibake(rawPlot.trim())
                    : null,
                genres: (rawGenre != null && rawGenre.trim().isNotEmpty)
                    ? VodTaxonomy.repairMojibake(rawGenre.trim())
                    : null,
                castNames: (rawCast != null && rawCast.trim().isNotEmpty)
                    ? VodTaxonomy.repairMojibake(rawCast.trim())
                    : null,
                director: (rawDirector != null && rawDirector.trim().isNotEmpty)
                    ? VodTaxonomy.repairMojibake(rawDirector.trim())
                    : null,
                xtreamVodId: streamId,
                userAgent: userAgent,
                metadataFetched: false,
              ),
            );
          }
        }
      } catch (e, st) {
        AppLog.swallowed('lib/data/parsers/xtream_client.dart: swallowed error', e, st);
      }
    }

    // 2. Series (`get_series`) — stored as rich catalog entries; episodes load on-demand via get_series_info
    if (seriesJson != null && seriesJson.isNotEmpty) {
      try {
        final seriesCats = decodeCatMap(seriesCatJson);
        final list = jsonDecode(seriesJson);
        if (list is List) {
          for (final raw in list) {
            if (raw is! Map) continue;
            final seriesId = raw['series_id']?.toString();
            if (seriesId == null || seriesId.isEmpty) continue;
            final rawName = (raw['name']?.toString() ?? '').trim();
            if (rawName.isEmpty) continue;
            final catId = raw['category_id']?.toString() ?? '';
            final group = VodTaxonomy.repairMojibake(seriesCats[catId] ?? 'Series');
            final cover = raw['cover']?.toString();
            final plot = raw['plot']?.toString();
            final genre = raw['genre']?.toString();
            final rawCast = raw['cast']?.toString();
            final rawDirector = raw['director']?.toString();
            final releaseDate = raw['releaseDate']?.toString();
            final year = (releaseDate != null && releaseDate.length >= 4)
                ? int.tryParse(releaseDate.substring(0, 4))
                : null;
            final score = _parseXtreamRating(raw['rating'], raw['rating_5based']);

            String? backdrop;
            final bp = raw['backdrop_path'];
            if (bp is List && bp.isNotEmpty && bp.first is String) {
              backdrop = bp.first as String;
            } else if (bp is String && bp.startsWith('http')) {
              backdrop = bp;
            }

            final clean = M3uParser.classifyEntry(
              name: rawName,
              group: group,
              streamUrl: 'xtream-series://$seriesId',
              attrRating: score,
            ).cleanTitle;
            final platform = VodTaxonomy.extractPlatform(group);
            final canonicalGenre = VodTaxonomy.extractCanonicalGenre(
              group,
              apiGenres: genre,
            );
            final poster = (cover != null && cover.startsWith('http')) ? cover : null;
            final normalizedTitle = ChannelNameNormalizer.normalize(clean);
            final rankScore = VodTaxonomy.computeRankScore(
              cleanTitle: clean,
              normalizedTitle: normalizedTitle,
              rawGroup: group,
              tmdbRating: score,
              year: year,
              hasPoster: poster != null,
            );

            result.add(
              VodItem(
                playlistId: playlistId,
                contentType: MediaContentType.series,
                title: rawName,
                cleanTitle: clean,
                normalizedTitle: normalizedTitle,
                groupName: group,
                platform: platform,
                canonicalGenre: canonicalGenre,
                streamUrl: 'xtream-series://$seriesId',
                posterUrl: poster,
                backdropUrl: backdrop,
                year: year,
                rating: score,
                ratingSource: score != null ? 'TMDB' : null,
                tmdbRating: score,
                rankScore: rankScore,
                plot: (plot != null && plot.trim().isNotEmpty) ? plot.trim() : null,
                genres: (genre != null && genre.trim().isNotEmpty) ? genre.trim() : null,
                castNames: (rawCast != null && rawCast.trim().isNotEmpty)
                    ? VodTaxonomy.repairMojibake(rawCast.trim())
                    : null,
                director: (rawDirector != null && rawDirector.trim().isNotEmpty)
                    ? VodTaxonomy.repairMojibake(rawDirector.trim())
                    : null,
                seriesName: clean,
                xtreamSeriesId: seriesId,
                seasonNumber: 1,
                episodeNumber: 0,
                userAgent: userAgent,
                // Keep false until IMDb rating merges with TMDB on visible cards!
                metadataFetched: false,
              ),
            );
          }
        }
      } catch (e, st) {
        AppLog.swallowed('lib/data/parsers/xtream_client.dart: swallowed error', e, st);
      }
    }

    return result;
  }

  /// Fetches all seasons and playable episodes for one Xtream Series (`get_series_info`).
  ///
  /// Retries transient timeouts/network errors and 5xx/429 responses with
  /// exponential backoff, decodes the JSON payload off the UI isolate, and
  /// throws [XtreamSeriesEpisodesException] with a user-friendly message
  /// instead of silently returning an empty list.
  static Future<List<VodItem>> fetchSeriesEpisodes({
    required String serverUrl,
    required String username,
    required String password,
    required int playlistId,
    required SeriesSummary series,
    String userAgent = AppConstants.defaultUserAgent,
    http.Client? httpClient,
    int maxAttempts = 3,
    Duration timeout = const Duration(seconds: 20),
    Duration retryBackoff = const Duration(milliseconds: 500),
  }) async {
    final seriesId = _stripInvisible(series.xtreamSeriesId ?? '');
    if (seriesId.isEmpty) {
      throw const XtreamSeriesEpisodesException(
        'No se pudo identificar esta serie en el proveedor Xtream.',
      );
    }

    final base = _normalizeBaseUrl(serverUrl);
    final cleanUser = _stripInvisible(username);
    final cleanPass = _stripInvisible(password);
    final u = Uri.encodeQueryComponent(cleanUser);
    final p = Uri.encodeQueryComponent(cleanPass);
    final sid = Uri.encodeQueryComponent(seriesId);
    final uri = Uri.parse(
      '$base/player_api.php?username=$u&password=$p&action=get_series_info&series_id=$sid',
    );
    final hostLabel = _hostLabelOf(uri);

    final client = httpClient ?? _sharedClient;
    final attempts = maxAttempts < 1 ? 1 : maxAttempts;
    http.Response? resp;
    XtreamSeriesEpisodesException? lastError;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        final candidate = await client
            .get(uri, headers: {'User-Agent': userAgent})
            .timeout(timeout);
        if (candidate.statusCode == 200) {
          resp = candidate;
          break;
        }
        // Do NOT retry 400/403/404 with extra requests so we never trigger or
        // extend provider anti-flood / rate-limit bans on player_api.php.
        final transient = candidate.statusCode == 408 ||
            candidate.statusCode == 429 ||
            candidate.statusCode >= 500;
        final statusError = XtreamSeriesEpisodesException(
          transient
              ? 'El proveedor no está disponible para cargar los episodios (HTTP ${candidate.statusCode} · $hostLabel). Inténtalo de nuevo.'
              : 'El proveedor rechazó la carga de episodios (HTTP ${candidate.statusCode} · $hostLabel · id=$seriesId).',
          statusCode: candidate.statusCode,
        );
        if (!transient) throw statusError;
        lastError = statusError;
      } on XtreamSeriesEpisodesException {
        rethrow;
      } on TimeoutException {
        lastError = const XtreamSeriesEpisodesException(
          'Tiempo de espera agotado al cargar los episodios. Comprueba tu conexión e inténtalo de nuevo.',
        );
      } on SocketException {
        lastError = const XtreamSeriesEpisodesException(
          'No se pudo conectar con el proveedor para cargar los episodios. Comprueba tu conexión.',
        );
      } on http.ClientException {
        lastError = const XtreamSeriesEpisodesException(
          'Se perdió la conexión al cargar los episodios. Inténtalo de nuevo.',
        );
      } on Exception {
        lastError = const XtreamSeriesEpisodesException(
          'No se pudieron cargar los episodios de esta serie. Inténtalo de nuevo.',
        );
      }
      if (attempt < attempts) {
        await Future<void>.delayed(retryBackoff * (1 << (attempt - 1)));
      }
    }

    if (resp == null) {
      throw lastError ??
          const XtreamSeriesEpisodesException(
            'No se pudieron cargar los episodios de esta serie. Inténtalo de nuevo.',
          );
    }

    Map<String, dynamic>? decoded;
    final bodyBytes = resp.bodyBytes;
    try {
      decoded = await Isolate.run(
        () => _decodeXtreamSeriesInfoBytes(bodyBytes),
      );
    } on FormatException {
      throw const XtreamSeriesEpisodesException(
        'El proveedor devolvió una respuesta inválida al cargar los episodios.',
      );
    }
    if (decoded == null) {
      throw const XtreamSeriesEpisodesException(
        'El proveedor devolvió una respuesta inválida al cargar los episodios.',
      );
    }

    final seriesInfo = decoded['info'] is Map ? decoded['info'] as Map : null;
    final infoCastRaw =
        seriesInfo?['cast']?.toString() ?? seriesInfo?['actors']?.toString();
    final infoDirRaw = seriesInfo?['director']?.toString();
    final resolvedCast = (infoCastRaw != null && infoCastRaw.trim().isNotEmpty)
        ? VodTaxonomy.repairMojibake(infoCastRaw.trim())
        : series.castNames;
    final resolvedDirector = (infoDirRaw != null && infoDirRaw.trim().isNotEmpty)
        ? VodTaxonomy.repairMojibake(infoDirRaw.trim())
        : series.director;

    final episodesNode = decoded['episodes'];
    final episodes = <VodItem>[];

    void addEpisodeMap(Map<dynamic, dynamic> ep, int fallbackSeason) {
      final epId = ep['id']?.toString();
      if (epId == null || epId.isEmpty) return;
      final ext = (ep['container_extension']?.toString() ?? 'mkv').trim();
      final safeExt = ext.isEmpty ? 'mkv' : ext;
      final rawSeason = int.tryParse(ep['season']?.toString() ?? '') ?? fallbackSeason;
      final rawEpNum = int.tryParse(ep['episode_num']?.toString() ?? '') ?? 1;
      final title = (ep['title']?.toString() ?? '${series.seriesName} S${rawSeason}E$rawEpNum').trim();
      final titleParsed = VodSeriesProgressHelper.parseSeasonEpisodeFromTitle(title);
      final season = titleParsed?.season ?? rawSeason;
      final epNum = titleParsed?.episode ?? rawEpNum;
      final info = ep['info'] is Map ? ep['info'] as Map : null;
      final plot = info?['plot']?.toString();
      final durationSec = int.tryParse(info?['duration_secs']?.toString() ?? '') ?? 0;
      final runtime = info?['duration']?.toString();
      final img = info?['movie_image']?.toString();
      final epRating = _parseXtreamRating(info?['rating'], null) ?? series.rating;

      episodes.add(
        VodItem(
          playlistId: playlistId,
          contentType: MediaContentType.series,
          title: title,
          cleanTitle: title,
          normalizedTitle: series.normalizedTitle,
          groupName: series.groupName,
          platform: series.platform,
          canonicalGenre: series.canonicalGenre,
          streamUrl: '$base/series/$username/$password/$epId.$safeExt',
          posterUrl: (img != null && img.startsWith('http')) ? img : series.posterUrl,
          backdropUrl: series.backdropUrl,
          year: series.year,
          rating: epRating,
          ratingSource: series.ratingSource,
          imdbRating: series.imdbRating,
          letterboxdRating: series.letterboxdRating,
          tmdbRating: series.tmdbRating,
          voteCount: series.voteCount,
          rankScore: series.rankScore,
          plot: (plot != null && plot.trim().isNotEmpty) ? plot.trim() : series.plot,
          genres: series.genres,
          castNames: resolvedCast,
          director: resolvedDirector,
          runtime: runtime,
          imdbId: series.imdbId,
          seriesName: series.seriesName,
          xtreamSeriesId: seriesId,
          seasonNumber: season,
          episodeNumber: epNum,
          durationSec: durationSec,
          userAgent: userAgent,
          isFavorite: series.isFavorite,
          metadataFetched: series.metadataFetched,
        ),
      );
    }

    if (episodesNode is Map) {
      for (final entry in episodesNode.entries) {
        final sNum = int.tryParse(entry.key.toString()) ?? 1;
        final list = entry.value;
        if (list is List) {
          for (final item in list) {
            if (item is Map) addEpisodeMap(item, sNum);
          }
        }
      }
    } else if (episodesNode is List) {
      for (final item in episodesNode) {
        if (item is Map) addEpisodeMap(item, 1);
      }
    }

    if (episodes.isEmpty) {
      throw const XtreamSeriesEpisodesException(
        'El proveedor no devolvió episodios para esta serie.',
      );
    }

    episodes.sort((a, b) {
      final sCmp = (a.seasonNumber ?? 1).compareTo(b.seasonNumber ?? 1);
      if (sCmp != 0) return sCmp;
      return (a.episodeNumber ?? 1).compareTo(b.episodeNumber ?? 1);
    });
    return episodes;
  }

  /// Fetches full Spanish movie details (`plot`, `genre`, `runtime`, `backdrop`) via `get_vod_info`.
  static Future<XtreamVodDetail?> fetchVodDetails({
    required String serverUrl,
    required String username,
    required String password,
    required String vodId,
    String userAgent = AppConstants.defaultUserAgent,
  }) async {
    try {
      final base = _normalizeBaseUrl(serverUrl);
      final u = Uri.encodeQueryComponent(username);
      final p = Uri.encodeQueryComponent(password);
      final uri = Uri.parse(
        '$base/player_api.php?username=$u&password=$p&action=get_vod_info&vod_id=$vodId',
      );
      final resp = await _sharedClient
          .get(uri, headers: {'User-Agent': userAgent})
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      final info = decoded is Map && decoded['info'] is Map
          ? decoded['info'] as Map
          : null;
      if (info == null) return null;

      String? backdrop;
      final bp = info['backdrop_path'];
      if (bp is List && bp.isNotEmpty && bp.first is String) {
        backdrop = bp.first as String;
      } else if (bp is String && bp.startsWith('http')) {
        backdrop = bp;
      }

      final rel = info['releasedate']?.toString() ?? info['releaseDate']?.toString();
      final year =
          (rel != null && rel.length >= 4) ? int.tryParse(rel.substring(0, 4)) : null;
      final runRaw = info['duration']?.toString() ?? info['episode_run_time']?.toString();
      final runtime = (runRaw != null && runRaw.trim().isNotEmpty)
          ? (_digitsOnlyRegex.hasMatch(runRaw.trim()) ? '${runRaw.trim()} min' : runRaw.trim())
          : null;

      final rawCast =
          info['cast']?.toString() ?? info['actors']?.toString();
      final rawDirector = info['director']?.toString();

      return XtreamVodDetail(
        plot: info['plot']?.toString() ?? info['description']?.toString(),
        genres: info['genre']?.toString(),
        castNames: (rawCast != null && rawCast.trim().isNotEmpty)
            ? VodTaxonomy.repairMojibake(rawCast.trim())
            : null,
        director: (rawDirector != null && rawDirector.trim().isNotEmpty)
            ? VodTaxonomy.repairMojibake(rawDirector.trim())
            : null,
        runtime: runtime,
        backdropUrl: backdrop,
        posterUrl: info['cover_big']?.toString() ?? info['movie_image']?.toString(),
        year: year,
        rating: _parseXtreamRating(info['rating'], info['rating_5based']),
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/parsers/xtream_client.dart: swallowed error', e, st);
      return null;
    }
  }

  static double? _parseXtreamRating(dynamic rating10, dynamic rating5) {
    final r10 = double.tryParse(rating10?.toString().replaceAll(',', '.') ?? '');
    if (r10 != null && r10 > 0 && r10 <= 10) {
      return double.parse(r10.toStringAsFixed(1));
    }
    final r5 = double.tryParse(rating5?.toString().replaceAll(',', '.') ?? '');
    if (r5 != null && r5 > 0 && r5 <= 5) {
      return double.parse((r5 * 2.0).toStringAsFixed(1));
    }
    return null;
  }

  static String _stripInvisible(String raw) =>
      raw.replaceAll(_invisibleCharsRegex, '').trim();

  static String _hostLabelOf(Uri uri) {
    final portPart = uri.hasPort &&
            !((uri.scheme == 'http' && uri.port == 80) ||
                (uri.scheme == 'https' && uri.port == 443))
        ? ':${uri.port}'
        : '';
    return '${uri.host}$portPart';
  }

  static String _normalizeBaseUrl(String raw) {
    var s = _stripInvisible(raw);
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'http://$s';
    }
    final parsed = Uri.tryParse(s);
    if (parsed != null && parsed.host.isNotEmpty) {
      final lowerPath = parsed.path.toLowerCase();
      if (lowerPath.endsWith('/get.php') ||
          lowerPath.endsWith('/player_api.php') ||
          lowerPath.endsWith('/xmltv.php') ||
          lowerPath.endsWith('/panel_api.php')) {
        return _originOf(parsed);
      }
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}
