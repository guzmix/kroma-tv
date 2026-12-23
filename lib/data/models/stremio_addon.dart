import '../../core/utils/app_log.dart';
/// Movie result returned by the public Stremio Cinemeta catalog.
class CinemetaMovie {
  final String imdbId;
  final String name;
  final int? year;
  final String? posterUrl;
  final String? description;
  final double? imdbRating;

  const CinemetaMovie({
    required this.imdbId,
    required this.name,
    this.year,
    this.posterUrl,
    this.description,
    this.imdbRating,
  });
}

/// Minimal representation of an installed Stremio addon manifest.
class StremioAddon {
  final String manifestUrl;
  final String id;
  final String name;
  final String version;
  final String? description;
  final String? logo;
  final List<String> types;
  final List<Object?> resources;
  final String? streamTemplate;
  final String? subtitleTemplate;

  const StremioAddon({
    required this.manifestUrl,
    required this.id,
    required this.name,
    required this.version,
    this.description,
    this.logo,
    this.types = const [],
    this.resources = const [],
    this.streamTemplate,
    this.subtitleTemplate,
  });

  factory StremioAddon.fromManifest(
    Map<String, dynamic> manifest,
    String manifestUrl,
  ) {
    final id = (manifest['id']?.toString() ?? '').trim();
    final name = (manifest['name']?.toString() ?? '').trim();
    final rawResources = manifest['resources'];
    final resources = rawResources is List ? List<Object?>.from(rawResources) : <Object?>[];
    final rawTypes = manifest['types'];
    final types = rawTypes is List
        ? rawTypes.map((e) => e.toString().trim().toLowerCase()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    String? firstTemplate(List<Object?> candidates) {
      for (final candidate in candidates) {
        final raw = candidate?.toString().trim();
        if (raw != null && raw.isNotEmpty) return raw;
      }
      return null;
    }

    String? resourceTemplate(String resourceName) {
      for (final resource in resources) {
        if (resource is Map &&
            (resource['name']?.toString().trim().toLowerCase() ?? '') ==
                resourceName) {
          for (final key in const [
            'url',
            'template',
            'streamUrl',
            'subtitlesUrl',
            'endpoint',
          ]) {
            final raw = resource[key]?.toString().trim();
            if (raw != null && raw.isNotEmpty) return raw;
          }
        }
      }
      return null;
    }

    final streamTemplate = firstTemplate([
      manifest['streamUrlTemplate'],
      manifest['streamTemplate'],
      manifest['streamUrl'],
      resourceTemplate('stream'),
    ]);
    final subtitleTemplate = firstTemplate([
      manifest['subtitleUrlTemplate'],
      manifest['subtitlesTemplate'],
      manifest['subtitleUrl'],
      resourceTemplate('subtitles'),
    ]);

    return StremioAddon(
      manifestUrl: manifestUrl,
      id: id,
      name: name,
      version: (manifest['version']?.toString() ?? '').trim(),
      description: (manifest['description']?.toString() ?? '').trim().isEmpty
          ? null
          : manifest['description'].toString().trim(),
      logo: (manifest['logo']?.toString() ?? '').trim().isEmpty
          ? null
          : manifest['logo'].toString().trim(),
      types: types,
      resources: resources,
      streamTemplate: streamTemplate,
      subtitleTemplate: subtitleTemplate,
    );
  }

  factory StremioAddon.fromStorageMap(Map<String, dynamic> map) {
    final rawResources = map['resources'];
    final rawTypes = map['types'];
    return StremioAddon(
      manifestUrl: (map['manifestUrl']?.toString() ?? '').trim(),
      id: (map['id']?.toString() ?? '').trim(),
      name: (map['name']?.toString() ?? '').trim(),
      version: (map['version']?.toString() ?? '').trim(),
      description: map['description'] is String ? map['description'] as String : null,
      logo: map['logo'] is String ? map['logo'] as String : null,
      types: rawTypes is List
          ? rawTypes.map((e) => e.toString()).toList()
          : const [],
      resources: rawResources is List ? List<Object?>.from(rawResources) : const [],
      streamTemplate: map['streamTemplate'] is String
          ? map['streamTemplate'] as String
          : null,
      subtitleTemplate: map['subtitleTemplate'] is String
          ? map['subtitleTemplate'] as String
          : null,
    );
  }

  Map<String, dynamic> toStorageMap() => {
        'manifestUrl': manifestUrl,
        'id': id,
        'name': name,
        'version': version,
        if (description != null) 'description': description,
        if (logo != null) 'logo': logo,
        'types': types,
        'resources': resources,
        if (streamTemplate != null) 'streamTemplate': streamTemplate,
        if (subtitleTemplate != null) 'subtitleTemplate': subtitleTemplate,
      };

  bool _hasResource(String name) => resources.any((r) {
        if (r is String) return r.trim().toLowerCase() == name;
        if (r is Map) {
          return (r['name']?.toString().trim().toLowerCase() ?? '') == name;
        }
        return false;
      });

  bool get supportsStream => _hasResource('stream');

  bool get supportsSubtitles => _hasResource('subtitles');

  bool get supportsMovieType => types.isEmpty || types.contains('movie');

  bool get supportsMovies => (supportsStream || supportsSubtitles) && supportsMovieType;

  /// Hides path tokens and query parameters because manifest URLs frequently
  /// embed private debrid API keys.
  String get maskedManifestUrl => maskStremioManifestUrl(manifestUrl);

  Uri _movieResourceUri(
    String imdbId, {
    required String? template,
    required String resource,
  }) {
    final cleanId = imdbId.trim();
    if (!RegExp(r'^tt\d+$').hasMatch(cleanId)) {
      throw const StremioAddonException(
        'El identificador de la película no es válido para el addon.',
      );
    }
    final manifestUri = Uri.parse(manifestUrl);
    if (template != null && template.isNotEmpty) {
      final resolved = template
          .replaceAll('{type}', 'movie')
          .replaceAll('{id}', cleanId)
          .replaceAll('{imdbId}', cleanId)
          .replaceAll('{imdb_id}', cleanId);
      final parsed = Uri.tryParse(resolved);
      if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
        return parsed;
      }
      return manifestUri.resolve(resolved);
    }

    var basePath = manifestUri.path;
    final lowerPath = basePath.toLowerCase();
    if (lowerPath.endsWith('/manifest.json')) {
      basePath = basePath.substring(0, basePath.length - '/manifest.json'.length);
    } else if (lowerPath.endsWith('manifest.json')) {
      basePath = basePath.substring(0, basePath.length - 'manifest.json'.length);
    }
    while (basePath.endsWith('/')) {
      basePath = basePath.substring(0, basePath.length - 1);
    }
    return manifestUri
        .replace(path: '$basePath/$resource/movie/$cleanId.json')
        .removeFragment();
  }

  Uri streamUriForMovie(String imdbId) =>
      _movieResourceUri(imdbId, template: streamTemplate, resource: 'stream');

  Uri subtitleUriForMovie(String imdbId) =>
      _movieResourceUri(imdbId, template: subtitleTemplate, resource: 'subtitles');
}

String maskStremioManifestUrl(String raw) {
  try {
    final uri = Uri.parse(raw.trim());
    if (!uri.hasScheme || uri.host.isEmpty) return '•••';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port/•••';
  } catch (e, st) {
    AppLog.swallowed('lib/data/models/stremio_addon.dart: swallowed error', e, st);
    return '•••';
  }
}

class StremioStreamSource {
  final String addonId;
  final String addonName;
  final String url;
  final String name;
  final String title;
  final String description;
  final Map<String, String> headers;

  const StremioStreamSource({
    required this.addonId,
    required this.addonName,
    required this.url,
    this.name = '',
    this.title = '',
    this.description = '',
    this.headers = const {},
  });

  String get displayTitle {
    if (title.isNotEmpty) return title;
    if (name.isNotEmpty) return name;
    return url;
  }

  String get displaySubtitle {
    final parts = <String>[
      addonName,
      if (description.isNotEmpty) description,
      if (title.isNotEmpty && name.isNotEmpty && name != title) name,
    ];
    return parts.where((e) => e.trim().isNotEmpty).join(' · ');
  }
}

class StremioSubtitleSource {
  final String addonId;
  final String addonName;
  final String url;
  final String language;
  final String id;
  final Map<String, String> headers;

  const StremioSubtitleSource({
    required this.addonId,
    required this.addonName,
    required this.url,
    required this.language,
    required this.id,
    this.headers = const {},
  });

  String get languageLabel => prettyStremioLanguage(language);

  String get displayLabel {
    final parts = <String>[
      if (languageLabel.isNotEmpty) languageLabel,
      if (addonName.isNotEmpty) addonName,
    ];
    return parts.isEmpty ? 'Subtítulo' : parts.join(' · ');
  }
}

class StremioSubtitlesResult {
  final List<StremioSubtitleSource> subtitles;
  final List<String> failedAddons;

  const StremioSubtitlesResult({
    this.subtitles = const [],
    this.failedAddons = const [],
  });
}

String prettyStremioLanguage(String raw) {
  final value = raw.trim().toLowerCase();
  if (value.isEmpty) return '';
  final normalized = value.replaceAll('_', '-');
  if (normalized == 'es' ||
      normalized == 'spa' ||
      normalized == 'esp' ||
      normalized.startsWith('es-') ||
      normalized.startsWith('spa-')) {
    if (normalized.contains('419') ||
        normalized.contains('lat') ||
        normalized.contains('mx') ||
        normalized.contains('ar')) {
      return 'Español (Latino)';
    }
    if (normalized.contains('es-es') || normalized.contains('spa-es')) {
      return 'Español (España)';
    }
    return 'Español';
  }
  if (normalized == 'en' ||
      normalized == 'eng' ||
      normalized.startsWith('en-') ||
      normalized.startsWith('eng-')) {
    return 'Inglés';
  }
  if (normalized == 'fr' ||
      normalized == 'fre' ||
      normalized == 'fra' ||
      normalized.startsWith('fr-')) {
    return 'Francés';
  }
  if (normalized == 'de' ||
      normalized == 'ger' ||
      normalized == 'deu' ||
      normalized.startsWith('de-')) {
    return 'Alemán';
  }
  if (normalized == 'it' || normalized == 'ita' || normalized.startsWith('it-')) {
    return 'Italiano';
  }
  if (normalized == 'pt' || normalized == 'por' || normalized.startsWith('pt-')) {
    return 'Portugués';
  }
  if (normalized == 'ja' || normalized == 'jpn' || normalized.startsWith('ja-')) {
    return 'Japonés';
  }
  if (normalized == 'ca' || normalized == 'cat' || normalized.startsWith('ca-')) {
    return 'Catalán';
  }
  if (normalized == 'ru' || normalized == 'rus' || normalized.startsWith('ru-')) {
    return 'Ruso';
  }
  if (normalized == 'zh' || normalized == 'chi' || normalized == 'zho') {
    return 'Chino';
  }
  if (normalized == 'ar' || normalized == 'ara' || normalized.startsWith('ar-')) {
    return 'Árabe';
  }
  return raw.trim().toUpperCase();
}

class StremioStreamsResult {
  final List<StremioStreamSource> sources;
  final List<String> failedAddons;

  const StremioStreamsResult({
    this.sources = const [],
    this.failedAddons = const [],
  });
}

class StremioAddonException implements Exception {
  final String message;

  const StremioAddonException(this.message);

  @override
  String toString() => message;
}
