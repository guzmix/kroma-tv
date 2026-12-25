import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../models/stremio_addon.dart';
import '../../core/utils/app_log.dart';

class StremioAddonService {
  StremioAddonService._();
  static final StremioAddonService instance = StremioAddonService._();
  static final http.Client _sharedClient = http.Client();

  static const String prefsKey = 'kroma_stremio_addons_v1';

  String? _cachedRawJson;
  List<StremioAddon>? _cachedAddons;

  Future<List<StremioAddon>> loadAddons() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.trim().isEmpty) {
        _cachedRawJson = raw;
        _cachedAddons = const <StremioAddon>[];
        return <StremioAddon>[];
      }
      if (raw == _cachedRawJson && _cachedAddons != null) {
        return List<StremioAddon>.of(_cachedAddons!);
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <StremioAddon>[];
      final addons = <StremioAddon>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final addon = StremioAddon.fromStorageMap(
          Map<String, dynamic>.from(item),
        );
        if (addon.manifestUrl.isNotEmpty &&
            addon.id.isNotEmpty &&
            addon.name.isNotEmpty &&
            addon.supportsMovies) {
          addons.add(addon);
        }
      }
      _cachedRawJson = raw;
      _cachedAddons = List<StremioAddon>.unmodifiable(addons);
      return addons;
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      return <StremioAddon>[];
    }
  }

  Future<void> _saveAddons(List<StremioAddon> addons) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(addons.map((a) => a.toStorageMap()).toList());
    await prefs.setString(prefsKey, encoded);
    _cachedRawJson = encoded;
    _cachedAddons = List<StremioAddon>.unmodifiable(addons);
  }

  Future<StremioAddon> addAddon(
    String rawManifestUrl, {
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final manifestUrl = rawManifestUrl.trim();
    final uri = Uri.tryParse(manifestUrl);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw const StremioAddonException(
        'Introduce una URL de manifest http o https válida.',
      );
    }
    if (uri.path.toLowerCase().endsWith('.torrent')) {
      throw const StremioAddonException(
        'La URL debe apuntar al manifest JSON del addon, no a un torrent.',
      );
    }

    final client = httpClient ?? _sharedClient;
    http.Response resp;
    try {
      resp = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': AppConstants.defaultUserAgent,
            },
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const StremioAddonException(
        'Tiempo de espera agotado al validar el addon. Inténtalo de nuevo.',
      );
    } on SocketException {
      throw const StremioAddonException(
        'No se pudo conectar con el servidor del addon.',
      );
    } on http.ClientException {
      throw const StremioAddonException(
        'Se perdió la conexión al validar el addon.',
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      throw const StremioAddonException(
        'No se pudo validar el manifest del addon.',
      );
    }

    if (resp.statusCode != 200) {
      throw StremioAddonException(
        'El addon respondió con error (HTTP ${resp.statusCode}).',
      );
    }

    Map<String, dynamic> manifest;
    try {
      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) {
        throw const FormatException();
      }
      manifest = Map<String, dynamic>.from(decoded);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      throw const StremioAddonException(
        'El addon no devolvió un manifest JSON válido.',
      );
    }

    final addon = StremioAddon.fromManifest(manifest, manifestUrl);
    if (addon.id.isEmpty || addon.name.isEmpty) {
      throw const StremioAddonException(
        'El manifest del addon no incluye id o nombre.',
      );
    }
    if (!addon.supportsStream && !addon.supportsSubtitles) {
      throw const StremioAddonException(
        'El manifest no declara un recurso de streams ni de subtítulos compatible.',
      );
    }
    if (!addon.supportsMovies) {
      throw const StremioAddonException(
        'Este addon no ofrece streams ni subtítulos para películas.',
      );
    }

    final current = [...await loadAddons()];
    current.removeWhere(
      (existing) =>
          existing.id == addon.id || existing.manifestUrl == addon.manifestUrl,
    );
    current.add(addon);
    await _saveAddons(current);
    return addon;
  }

  Future<void> removeAddon(String manifestUrl) async {
    final current = [...await loadAddons()];
    current.removeWhere((addon) => addon.manifestUrl == manifestUrl);
    await _saveAddons(current);
  }

  Future<List<StremioStreamSource>> fetchStreamsFromAddon(
    StremioAddon addon, {
    required String imdbId,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (!addon.supportsStream || !addon.supportsMovieType) return const [];
    final uri = addon.streamUriForMovie(imdbId);
    final client = httpClient ?? _sharedClient;
    http.Response resp;
    try {
      resp = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': AppConstants.defaultUserAgent,
            },
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const StremioAddonException(
        'Tiempo de espera agotado al consultar el addon.',
      );
    } on SocketException {
      throw const StremioAddonException(
        'No se pudo conectar con el servidor del addon.',
      );
    } on http.ClientException {
      throw const StremioAddonException(
        'Se perdió la conexión al consultar el addon.',
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      throw const StremioAddonException(
        'No se pudieron cargar los enlaces del addon.',
      );
    }

    if (resp.statusCode != 200) {
      throw StremioAddonException(
        'El addon respondió con error (HTTP ${resp.statusCode}).',
      );
    }

    Map<String, dynamic> root;
    try {
      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) throw const FormatException();
      root = Map<String, dynamic>.from(decoded);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      throw const StremioAddonException(
        'El addon devolvió una respuesta de streams inválida.',
      );
    }

    final streams = root['streams'];
    if (streams is! List) return const [];
    final out = <StremioStreamSource>[];
    for (final raw in streams) {
      final source = parseDirectStream(raw, addon: addon);
      if (source != null) out.add(source);
    }
    return out;
  }

  Future<StremioStreamsResult> fetchStreamsForAddons({
    required List<StremioAddon> addons,
    required String imdbId,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final movieAddons = addons
        .where((a) => a.supportsStream && a.supportsMovieType)
        .toList();
    final results = await Future.wait(
      movieAddons.map((addon) async {
        try {
          final sources = await fetchStreamsFromAddon(
            addon,
            imdbId: imdbId,
            httpClient: httpClient,
            timeout: timeout,
          );
          return (addonName: addon.name, sources: sources, failed: false);
        } catch (e, st) {
          AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
          return (
            addonName: addon.name,
            sources: const <StremioStreamSource>[],
            failed: true,
          );
        }
      }),
    );
    final sources = <StremioStreamSource>[];
    final failed = <String>[];
    for (final result in results) {
      sources.addAll(result.sources);
      if (result.failed) failed.add(result.addonName);
    }
    return StremioStreamsResult(sources: sources, failedAddons: failed);
  }

  Future<List<StremioSubtitleSource>> fetchSubtitlesFromAddon(
    StremioAddon addon, {
    required String imdbId,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (!addon.supportsSubtitles || !addon.supportsMovieType) return const [];
    final uri = addon.subtitleUriForMovie(imdbId);
    final client = httpClient ?? _sharedClient;
    http.Response resp;
    try {
      resp = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': AppConstants.defaultUserAgent,
            },
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const StremioAddonException(
        'Tiempo de espera agotado al consultar subtítulos del addon.',
      );
    } on SocketException {
      throw const StremioAddonException(
        'No se pudo conectar con el servidor del addon.',
      );
    } on http.ClientException {
      throw const StremioAddonException(
        'Se perdió la conexión al consultar subtítulos del addon.',
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      throw const StremioAddonException(
        'No se pudieron cargar los subtítulos del addon.',
      );
    }

    if (resp.statusCode != 200) {
      throw StremioAddonException(
        'El addon respondió con error (HTTP ${resp.statusCode}).',
      );
    }

    Map<String, dynamic> root;
    try {
      final decoded = jsonDecode(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) throw const FormatException();
      root = Map<String, dynamic>.from(decoded);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      throw const StremioAddonException(
        'El addon devolvió una respuesta de subtítulos inválida.',
      );
    }

    final subtitles = root['subtitles'];
    if (subtitles is! List) return const [];
    final out = <StremioSubtitleSource>[];
    for (final raw in subtitles) {
      final source = parseSubtitleSource(raw, addon: addon);
      if (source != null) out.add(source);
    }
    return out;
  }

  Future<StremioSubtitlesResult> fetchSubtitlesForAddons({
    required List<StremioAddon> addons,
    required String imdbId,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final subtitleAddons = addons
        .where((a) => a.supportsSubtitles && a.supportsMovieType)
        .toList();
    final results = await Future.wait(
      subtitleAddons.map((addon) async {
        try {
          final sources = await fetchSubtitlesFromAddon(
            addon,
            imdbId: imdbId,
            httpClient: httpClient,
            timeout: timeout,
          );
          return (addonName: addon.name, sources: sources, failed: false);
        } catch (e, st) {
          AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
          return (
            addonName: addon.name,
            sources: const <StremioSubtitleSource>[],
            failed: true,
          );
        }
      }),
    );
    final subtitles = <StremioSubtitleSource>[];
    final failed = <String>[];
    for (final result in results) {
      subtitles.addAll(result.sources);
      if (result.failed) failed.add(result.addonName);
    }
    return StremioSubtitlesResult(
      subtitles: subtitles,
      failedAddons: failed,
    );
  }

  /// Downloads subtitle text with any addon-provided headers so media_kit can
  /// load it as `SubtitleTrack.data` without exposing private tokens.
  Future<String> fetchSubtitleData(
    StremioSubtitleSource source, {
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final uri = Uri.tryParse(source.url.trim());
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw const StremioAddonException(
        'El enlace del subtítulo no es http o https válido.',
      );
    }
    final headers = <String, String>{...source.headers};
    final hasUa = headers.keys.any((k) => k.toLowerCase() == 'user-agent');
    if (!hasUa) headers['User-Agent'] = AppConstants.defaultUserAgent;
    headers.putIfAbsent('Accept', () => '*/*');
    final client = httpClient ?? _sharedClient;
    http.Response resp;
    try {
      resp = await client.get(uri, headers: headers).timeout(timeout);
    } on TimeoutException {
      throw const StremioAddonException(
        'Tiempo de espera agotado al descargar el subtítulo.',
      );
    } on SocketException {
      throw const StremioAddonException(
        'No se pudo conectar con el servidor del subtítulo.',
      );
    } on http.ClientException {
      throw const StremioAddonException(
        'Se perdió la conexión al descargar el subtítulo.',
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/stremio_addon_service.dart: swallowed error', e, st);
      throw const StremioAddonException(
        'No se pudo descargar el subtítulo.',
      );
    }
    if (resp.statusCode != 200) {
      throw StremioAddonException(
        'El subtítulo respondió con error (HTTP ${resp.statusCode}).',
      );
    }
    if (resp.bodyBytes.isEmpty) {
      throw const StremioAddonException(
        'El subtítulo descargado está vacío.',
      );
    }
    return utf8.decode(resp.bodyBytes, allowMalformed: true);
  }

  static Map<String, String> _headersFromRaw(dynamic raw) {
    final headers = <String, String>{};
    void addHeaderMap(dynamic candidate) {
      if (candidate is! Map) return;
      candidate.forEach((key, value) {
        final k = key.toString().trim();
        final v = value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) headers[k] = v;
      });
    }

    if (raw is Map) {
      addHeaderMap(raw['headers']);
      final hints = raw['behaviorHints'];
      if (hints is Map) {
        addHeaderMap(hints['headers']);
        final proxy = hints['proxyHeaders'];
        if (proxy is Map) {
          addHeaderMap(proxy['request']);
        }
      }
    }
    return headers;
  }

  static StremioSubtitleSource? parseSubtitleSource(
    dynamic raw, {
    required StremioAddon addon,
  }) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    final lowerUrl = url.toLowerCase();
    if (lowerUrl.startsWith('magnet:') || lowerUrl.contains('.torrent')) {
      return null;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    final language = (raw['lang'] ?? raw['language'] ?? '').toString().trim();
    final id = (raw['id']?.toString().trim().isNotEmpty ?? false)
        ? raw['id'].toString().trim()
        : url;
    return StremioSubtitleSource(
      addonId: addon.id,
      addonName: addon.name,
      url: url,
      language: language,
      id: id,
      headers: _headersFromRaw(raw),
    );
  }

  /// Returns only playable direct http/https URLs. Magnet links, torrents and
  /// entries exposing an infoHash are intentionally discarded.
  static StremioStreamSource? parseDirectStream(
    dynamic raw, {
    required StremioAddon addon,
  }) {
    if (raw is! Map) return null;
    final infoHash = raw['infoHash']?.toString().trim() ?? '';
    if (infoHash.isNotEmpty) return null;

    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    final lowerUrl = url.toLowerCase();
    if (lowerUrl.startsWith('magnet:') || lowerUrl.contains('.torrent')) {
      return null;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    if (uri.path.toLowerCase().endsWith('.torrent')) return null;

    final headers = _headersFromRaw(raw);

    return StremioStreamSource(
      addonId: addon.id,
      addonName: addon.name,
      url: url,
      name: raw['name']?.toString().trim() ?? '',
      title: raw['title']?.toString().trim() ?? '',
      description: raw['description']?.toString().trim() ?? '',
      headers: headers,
    );
  }
}
