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

    String? template;
    for (final key in const ['streamUrlTemplate', 'streamTemplate', 'streamUrl']) {
      final raw = manifest[key]?.toString().trim();
      if (raw != null && raw.isNotEmpty) {
        template = raw;
        break;
      }
    }
    if (template == null) {
      for (final resource in resources) {
        if (resource is Map &&
            (resource['name']?.toString().trim().toLowerCase() ?? '') == 'stream') {
          for (final key in const ['url', 'template', 'streamUrl', 'endpoint']) {
            final raw = resource[key]?.toString().trim();
            if (raw != null && raw.isNotEmpty) {
              template = raw;
              break;
            }
          }
        }
        if (template != null) break;
      }
    }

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
      streamTemplate: template,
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
      };

  bool get supportsStream => resources.any((r) {
        if (r is String) return r.trim().toLowerCase() == 'stream';
        if (r is Map) {
          return (r['name']?.toString().trim().toLowerCase() ?? '') == 'stream';
        }
        return false;
      });

  bool get supportsMovies =>
      supportsStream && (types.isEmpty || types.contains('movie'));

  /// Hides path tokens and query parameters because manifest URLs frequently
  /// embed private debrid API keys.
  String get maskedManifestUrl => maskStremioManifestUrl(manifestUrl);

  Uri streamUriForMovie(String imdbId) {
    final cleanId = imdbId.trim();
    if (!RegExp(r'^tt\d+$').hasMatch(cleanId)) {
      throw const StremioAddonException(
        'El identificador de la película no es válido para el addon.',
      );
    }
    final manifestUri = Uri.parse(manifestUrl);
    final template = streamTemplate;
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
        .replace(path: '$basePath/stream/movie/$cleanId.json')
        .removeFragment();
  }
}

String maskStremioManifestUrl(String raw) {
  try {
    final uri = Uri.parse(raw.trim());
    if (!uri.hasScheme || uri.host.isEmpty) return '•••';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port/•••';
  } catch (_) {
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
