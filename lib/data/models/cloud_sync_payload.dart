import '../models/playlist_source.dart';

/// Cloud-portable representation of a user's IPTV playlist source.
/// Local file playlists (`m3uFile`) are intentionally skipped because file paths
/// cannot be resolved on another device.
class CloudPlaylistEntry {
  final String name;
  final PlaylistType type;
  final String urlOrPath;
  final String? epgUrl;
  final String? xtreamServerUrl;
  final String? xtreamUsername;
  final String? xtreamPassword;
  final String userAgent;
  final int epgOffsetMinutes;

  const CloudPlaylistEntry({
    required this.name,
    required this.type,
    required this.urlOrPath,
    this.epgUrl,
    this.xtreamServerUrl,
    this.xtreamUsername,
    this.xtreamPassword,
    required this.userAgent,
    this.epgOffsetMinutes = 0,
  });

  /// Stable natural key used to deduplicate playlists across devices.
  String get naturalKey {
    if (type == PlaylistType.xtream) {
      final host = (xtreamServerUrl ?? urlOrPath).trim().toLowerCase();
      final user = (xtreamUsername ?? '').trim().toLowerCase();
      return 'xtream|$host|$user';
    }
    return '${type.name}|${urlOrPath.trim().toLowerCase()}';
  }

  factory CloudPlaylistEntry.fromSource(PlaylistSource src) {
    return CloudPlaylistEntry(
      name: src.name,
      type: src.type,
      urlOrPath: src.urlOrPath,
      epgUrl: src.epgUrl,
      xtreamServerUrl: src.xtreamServerUrl,
      xtreamUsername: src.xtreamUsername,
      xtreamPassword: src.xtreamPassword,
      userAgent: src.userAgent,
      epgOffsetMinutes: src.epgOffsetMinutes,
    );
  }

  PlaylistSource toPlaylistSource() {
    return PlaylistSource(
      name: name,
      type: type,
      urlOrPath: urlOrPath,
      epgUrl: epgUrl,
      xtreamServerUrl: xtreamServerUrl,
      xtreamUsername: xtreamUsername,
      xtreamPassword: xtreamPassword,
      userAgent: userAgent,
      epgOffsetMinutes: epgOffsetMinutes,
    );
  }

  Map<String, Object?> toJson() => {
        'name': name,
        'type': type.name,
        'url_or_path': urlOrPath,
        if (epgUrl != null && epgUrl!.isNotEmpty) 'epg_url': epgUrl,
        if (xtreamServerUrl != null && xtreamServerUrl!.isNotEmpty)
          'xtream_server_url': xtreamServerUrl,
        if (xtreamUsername != null && xtreamUsername!.isNotEmpty)
          'xtream_username': xtreamUsername,
        if (xtreamPassword != null && xtreamPassword!.isNotEmpty)
          'xtream_password': xtreamPassword,
        'user_agent': userAgent,
        'epg_offset_minutes': epgOffsetMinutes,
      };

  factory CloudPlaylistEntry.fromJson(Map<String, dynamic> json) {
    final typeName = (json['type'] as String?) ?? PlaylistType.m3uUrl.name;
    final parsedType = PlaylistType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => PlaylistType.m3uUrl,
    );
    return CloudPlaylistEntry(
      name: (json['name'] as String?) ?? 'Lista IPTV',
      type: parsedType,
      urlOrPath: (json['url_or_path'] as String?) ?? '',
      epgUrl: json['epg_url'] as String?,
      xtreamServerUrl: json['xtream_server_url'] as String?,
      xtreamUsername: json['xtream_username'] as String?,
      xtreamPassword: json['xtream_password'] as String?,
      userAgent: (json['user_agent'] as String?) ?? 'VLC/3.0.20 LibVLC/3.0.20',
      epgOffsetMinutes: (json['epg_offset_minutes'] as num?)?.toInt() ?? 0,
    );
  }
}

class CloudChannelRef {
  final String streamUrl;
  final String normalizedName;
  final String name;
  final int? lastWatchedMs;

  const CloudChannelRef({
    required this.streamUrl,
    required this.normalizedName,
    required this.name,
    this.lastWatchedMs,
  });

  String get naturalKey =>
      streamUrl.trim().isNotEmpty ? streamUrl.trim() : 'norm:$normalizedName';

  Map<String, Object?> toJson() => {
        'stream_url': streamUrl,
        'normalized_name': normalizedName,
        'name': name,
        if (lastWatchedMs != null) 'last_watched_ms': lastWatchedMs,
      };

  factory CloudChannelRef.fromJson(Map<String, dynamic> json) {
    return CloudChannelRef(
      streamUrl: (json['stream_url'] as String?) ?? '',
      normalizedName: (json['normalized_name'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      lastWatchedMs: (json['last_watched_ms'] as num?)?.toInt(),
    );
  }
}

class CloudVodRef {
  final String contentType;
  final String streamUrl;
  final String normalizedTitle;
  final String? seriesName;
  final int? seasonNumber;
  final int? episodeNumber;

  const CloudVodRef({
    required this.contentType,
    required this.streamUrl,
    required this.normalizedTitle,
    this.seriesName,
    this.seasonNumber,
    this.episodeNumber,
  });

  String get naturalKey => streamUrl.trim().isNotEmpty
      ? '$contentType|${streamUrl.trim()}'
      : '$contentType|$normalizedTitle|${seasonNumber ?? -1}|${episodeNumber ?? -1}';

  Map<String, Object?> toJson() => {
        'content_type': contentType,
        'stream_url': streamUrl,
        'normalized_title': normalizedTitle,
        if (seriesName != null) 'series_name': seriesName,
        if (seasonNumber != null) 'season_number': seasonNumber,
        if (episodeNumber != null) 'episode_number': episodeNumber,
      };

  factory CloudVodRef.fromJson(Map<String, dynamic> json) {
    return CloudVodRef(
      contentType: (json['content_type'] as String?) ?? 'movie',
      streamUrl: (json['stream_url'] as String?) ?? '',
      normalizedTitle: (json['normalized_title'] as String?) ?? '',
      seriesName: json['series_name'] as String?,
      seasonNumber: (json['season_number'] as num?)?.toInt(),
      episodeNumber: (json['episode_number'] as num?)?.toInt(),
    );
  }
}

class CloudVodProgress {
  final String contentType;
  final String streamUrl;
  final String normalizedTitle;
  final String? seriesName;
  final int? seasonNumber;
  final int? episodeNumber;
  final int resumePositionSec;
  final int durationSec;
  final int lastWatchedMs;

  const CloudVodProgress({
    required this.contentType,
    required this.streamUrl,
    required this.normalizedTitle,
    this.seriesName,
    this.seasonNumber,
    this.episodeNumber,
    required this.resumePositionSec,
    required this.durationSec,
    required this.lastWatchedMs,
  });

  String get naturalKey => streamUrl.trim().isNotEmpty
      ? '$contentType|${streamUrl.trim()}'
      : '$contentType|$normalizedTitle|${seasonNumber ?? -1}|${episodeNumber ?? -1}';

  Map<String, Object?> toJson() => {
        'content_type': contentType,
        'stream_url': streamUrl,
        'normalized_title': normalizedTitle,
        if (seriesName != null) 'series_name': seriesName,
        if (seasonNumber != null) 'season_number': seasonNumber,
        if (episodeNumber != null) 'episode_number': episodeNumber,
        'resume_position_sec': resumePositionSec,
        'duration_sec': durationSec,
        'last_watched_ms': lastWatchedMs,
      };

  factory CloudVodProgress.fromJson(Map<String, dynamic> json) {
    return CloudVodProgress(
      contentType: (json['content_type'] as String?) ?? 'movie',
      streamUrl: (json['stream_url'] as String?) ?? '',
      normalizedTitle: (json['normalized_title'] as String?) ?? '',
      seriesName: json['series_name'] as String?,
      seasonNumber: (json['season_number'] as num?)?.toInt(),
      episodeNumber: (json['episode_number'] as num?)?.toInt(),
      resumePositionSec: (json['resume_position_sec'] as num?)?.toInt() ?? 0,
      durationSec: (json['duration_sec'] as num?)?.toInt() ?? 0,
      lastWatchedMs: (json['last_watched_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

class CloudSyncPayload {
  final List<CloudPlaylistEntry> playlists;
  final List<CloudChannelRef> favoriteChannels;
  final List<String> hiddenGroups;
  final List<CloudChannelRef> recentChannels;
  final List<CloudVodRef> favoriteVods;
  final List<CloudVodProgress> vodProgress;
  final DateTime? updatedAtUtc;

  const CloudSyncPayload({
    this.playlists = const [],
    this.favoriteChannels = const [],
    this.hiddenGroups = const [],
    this.recentChannels = const [],
    this.favoriteVods = const [],
    this.vodProgress = const [],
    this.updatedAtUtc,
  });

  bool get isEmpty =>
      playlists.isEmpty &&
      favoriteChannels.isEmpty &&
      hiddenGroups.isEmpty &&
      recentChannels.isEmpty &&
      favoriteVods.isEmpty &&
      vodProgress.isEmpty;

  /// Merges [this] (local) with [remote], preserving all unique playlists,
  /// favorites, hidden groups, and keeping the newest watch timestamps.
  CloudSyncPayload mergeWith(CloudSyncPayload remote) {
    final plMap = <String, CloudPlaylistEntry>{};
    for (final p in remote.playlists) {
      if (p.urlOrPath.trim().isNotEmpty) {
        plMap[p.naturalKey] = p;
      }
    }
    for (final p in playlists) {
      if (p.urlOrPath.trim().isNotEmpty) {
        plMap[p.naturalKey] = p;
      }
    }

    final favChMap = <String, CloudChannelRef>{};
    for (final c in remote.favoriteChannels) {
      favChMap[c.naturalKey] = c;
    }
    for (final c in favoriteChannels) {
      favChMap[c.naturalKey] = c;
    }

    final hiddenSet = <String>{
      ...remote.hiddenGroups,
      ...hiddenGroups,
    };

    final recentMap = <String, CloudChannelRef>{};
    void addRecent(CloudChannelRef c) {
      final existing = recentMap[c.naturalKey];
      if (existing == null ||
          (c.lastWatchedMs ?? 0) > (existing.lastWatchedMs ?? 0)) {
        recentMap[c.naturalKey] = c;
      }
    }

    for (final c in remote.recentChannels) {
      addRecent(c);
    }
    for (final c in recentChannels) {
      addRecent(c);
    }
    final mergedRecents = recentMap.values.toList()
      ..sort(
        (a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0),
      );

    final favVodMap = <String, CloudVodRef>{};
    for (final v in remote.favoriteVods) {
      favVodMap[v.naturalKey] = v;
    }
    for (final v in favoriteVods) {
      favVodMap[v.naturalKey] = v;
    }

    final progressMap = <String, CloudVodProgress>{};
    void addProgress(CloudVodProgress p) {
      final existing = progressMap[p.naturalKey];
      if (existing == null || p.lastWatchedMs > existing.lastWatchedMs) {
        progressMap[p.naturalKey] = p;
      }
    }

    for (final p in remote.vodProgress) {
      addProgress(p);
    }
    for (final p in vodProgress) {
      addProgress(p);
    }
    final mergedProgress = progressMap.values.toList()
      ..sort((a, b) => b.lastWatchedMs.compareTo(a.lastWatchedMs));

    return CloudSyncPayload(
      playlists: plMap.values.toList(),
      favoriteChannels: favChMap.values.toList(),
      hiddenGroups: hiddenSet.toList()..sort(),
      recentChannels: mergedRecents.take(40).toList(),
      favoriteVods: favVodMap.values.toList(),
      vodProgress: mergedProgress.take(100).toList(),
      updatedAtUtc: DateTime.now().toUtc(),
    );
  }

  Map<String, Object?> toSupabaseRow(String userId) => {
        'user_id': userId,
        'playlists': playlists.map((e) => e.toJson()).toList(),
        'favorite_channels': favoriteChannels.map((e) => e.toJson()).toList(),
        'hidden_groups': hiddenGroups,
        'recent_channels': recentChannels.map((e) => e.toJson()).toList(),
        'favorite_vods': favoriteVods.map((e) => e.toJson()).toList(),
        'vod_progress': vodProgress.map((e) => e.toJson()).toList(),
        'updated_at': (updatedAtUtc ?? DateTime.now().toUtc()).toIso8601String(),
      };

  factory CloudSyncPayload.fromSupabaseRow(Map<String, dynamic> row) {
    List<T> parseList<T>(
      Object? raw,
      T Function(Map<String, dynamic>) mapper,
    ) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((m) => mapper(Map<String, dynamic>.from(m)))
          .toList();
    }

    final rawHidden = row['hidden_groups'];
    final hidden = rawHidden is List
        ? rawHidden.whereType<String>().toList()
        : const <String>[];

    final updatedRaw = row['updated_at'] as String?;
    return CloudSyncPayload(
      playlists: parseList(row['playlists'], CloudPlaylistEntry.fromJson),
      favoriteChannels:
          parseList(row['favorite_channels'], CloudChannelRef.fromJson),
      hiddenGroups: hidden,
      recentChannels:
          parseList(row['recent_channels'], CloudChannelRef.fromJson),
      favoriteVods: parseList(row['favorite_vods'], CloudVodRef.fromJson),
      vodProgress: parseList(row['vod_progress'], CloudVodProgress.fromJson),
      updatedAtUtc: updatedRaw != null ? DateTime.tryParse(updatedRaw) : null,
    );
  }
}
