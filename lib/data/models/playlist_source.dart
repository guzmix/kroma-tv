import '../../core/constants/app_constants.dart';

enum PlaylistType { m3uUrl, m3uFile, xtream }

class PlaylistSource {
  final int? id;
  final String name;
  final PlaylistType type;
  final String urlOrPath;
  final String? epgUrl;
  final String? xtreamServerUrl;
  final String? xtreamUsername;
  final String? xtreamPassword;
  final String userAgent;
  final int epgOffsetMinutes;
  final int? lastUpdatedMs;

  const PlaylistSource({
    this.id,
    required this.name,
    required this.type,
    required this.urlOrPath,
    this.epgUrl,
    this.xtreamServerUrl,
    this.xtreamUsername,
    this.xtreamPassword,
    this.userAgent = AppConstants.defaultUserAgent,
    this.epgOffsetMinutes = 0,
    this.lastUpdatedMs,
  });

  bool get hasXtreamCredentials =>
      (xtreamServerUrl != null && xtreamServerUrl!.isNotEmpty) &&
      (xtreamUsername != null && xtreamUsername!.isNotEmpty) &&
      (xtreamPassword != null && xtreamPassword!.isNotEmpty);

  PlaylistSource copyWith({
    int? id,
    String? name,
    PlaylistType? type,
    String? urlOrPath,
    String? epgUrl,
    String? xtreamServerUrl,
    String? xtreamUsername,
    String? xtreamPassword,
    String? userAgent,
    int? epgOffsetMinutes,
    int? lastUpdatedMs,
  }) {
    return PlaylistSource(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      urlOrPath: urlOrPath ?? this.urlOrPath,
      epgUrl: epgUrl ?? this.epgUrl,
      xtreamServerUrl: xtreamServerUrl ?? this.xtreamServerUrl,
      xtreamUsername: xtreamUsername ?? this.xtreamUsername,
      xtreamPassword: xtreamPassword ?? this.xtreamPassword,
      userAgent: userAgent ?? this.userAgent,
      epgOffsetMinutes: epgOffsetMinutes ?? this.epgOffsetMinutes,
      lastUpdatedMs: lastUpdatedMs ?? this.lastUpdatedMs,
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'type': type.name,
        'url_or_path': urlOrPath,
        'epg_url': epgUrl,
        'xtream_server_url': xtreamServerUrl,
        'xtream_username': xtreamUsername,
        'xtream_password': xtreamPassword,
        'user_agent': userAgent,
        'epg_offset_minutes': epgOffsetMinutes,
        'last_updated_ms': lastUpdatedMs,
      };

  factory PlaylistSource.fromMap(Map<String, Object?> map) {
    final typeName = (map['type'] as String?) ?? PlaylistType.m3uUrl.name;
    final parsedType = PlaylistType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => PlaylistType.m3uUrl,
    );
    final urlOrPath = (map['url_or_path'] as String?) ?? '';
    final storedServer = map['xtream_server_url'] as String?;
    return PlaylistSource(
      id: map['id'] as int?,
      name: (map['name'] as String?) ?? 'Lista IPTV',
      type: parsedType,
      urlOrPath: urlOrPath,
      epgUrl: map['epg_url'] as String?,
      xtreamServerUrl: (storedServer != null && storedServer.isNotEmpty)
          ? storedServer
          : (parsedType == PlaylistType.xtream ? urlOrPath : null),
      xtreamUsername: map['xtream_username'] as String?,
      xtreamPassword: map['xtream_password'] as String?,
      userAgent: (map['user_agent'] as String?) ?? AppConstants.defaultUserAgent,
      epgOffsetMinutes: (map['epg_offset_minutes'] as int?) ?? 0,
      lastUpdatedMs: map['last_updated_ms'] as int?,
    );
  }
}
