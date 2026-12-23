import '../../core/utils/secret_box.dart';
import '../../core/utils/xtream_credential_codec.dart';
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
    // xtream_password is intentionally omitted from plaintext JSON. Cloud
    // uploads add an encrypted value in [CloudSyncPayload.toSupabaseRow].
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
  final bool isWatched;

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
    this.isWatched = false,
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
    'is_watched': isWatched,
  };

  factory CloudVodProgress.fromJson(Map<String, dynamic> json) {
    final rawWatched = json['is_watched'];
    final watched = rawWatched is bool
        ? rawWatched
        : (rawWatched is num ? rawWatched.toInt() == 1 : false);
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
      isWatched: watched,
    );
  }
}

class CloudSeriesAudioPref {
  static const String embeddedContentType = 'series_audio_pref';

  final String seriesKey;
  final String seriesName;
  final String? preset;
  final String? audioLang;
  final String? audioLabel;
  final String? subtitleLang;
  final String? subtitleLabel;
  final bool subtitleDisabled;
  final int updatedAtMs;

  const CloudSeriesAudioPref({
    required this.seriesKey,
    required this.seriesName,
    this.preset,
    this.audioLang,
    this.audioLabel,
    this.subtitleLang,
    this.subtitleLabel,
    this.subtitleDisabled = false,
    required this.updatedAtMs,
  });

  String get naturalKey => seriesKey.trim().toLowerCase();

  Map<String, Object?> toJson() => {
    'content_type': embeddedContentType,
    'stream_url': '',
    'normalized_title': seriesKey,
    'last_watched_ms': 0,
    'series_key': seriesKey,
    'series_name': seriesName,
    if (preset != null) 'preset': preset,
    if (audioLang != null) 'audio_lang': audioLang,
    if (audioLabel != null) 'audio_label': audioLabel,
    if (subtitleLang != null) 'subtitle_lang': subtitleLang,
    if (subtitleLabel != null) 'subtitle_label': subtitleLabel,
    'subtitle_disabled': subtitleDisabled,
    'updated_at_ms': updatedAtMs,
  };

  factory CloudSeriesAudioPref.fromJson(Map<String, dynamic> json) {
    final rawDisabled = json['subtitle_disabled'];
    final disabled = rawDisabled is bool
        ? rawDisabled
        : (rawDisabled is num ? rawDisabled.toInt() == 1 : false);
    return CloudSeriesAudioPref(
      seriesKey:
          (json['series_key'] as String?) ??
          (json['normalized_title'] as String?) ??
          '',
      seriesName: (json['series_name'] as String?) ?? '',
      preset: json['preset'] as String?,
      audioLang: json['audio_lang'] as String?,
      audioLabel: json['audio_label'] as String?,
      subtitleLang: json['subtitle_lang'] as String?,
      subtitleLabel: json['subtitle_label'] as String?,
      subtitleDisabled: disabled,
      updatedAtMs: (json['updated_at_ms'] as num?)?.toInt() ?? 0,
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
  final List<CloudSeriesAudioPref> seriesAudioPrefs;
  final String syncEpoch;
  final DateTime? updatedAtUtc;

  const CloudSyncPayload({
    this.playlists = const [],
    this.favoriteChannels = const [],
    this.hiddenGroups = const [],
    this.recentChannels = const [],
    this.favoriteVods = const [],
    this.vodProgress = const [],
    this.seriesAudioPrefs = const [],
    this.syncEpoch = '',
    this.updatedAtUtc,
  });

  CloudSyncPayload copyWith({
    List<CloudPlaylistEntry>? playlists,
    List<CloudChannelRef>? favoriteChannels,
    List<String>? hiddenGroups,
    List<CloudChannelRef>? recentChannels,
    List<CloudVodRef>? favoriteVods,
    List<CloudVodProgress>? vodProgress,
    List<CloudSeriesAudioPref>? seriesAudioPrefs,
    String? syncEpoch,
    DateTime? updatedAtUtc,
  }) {
    return CloudSyncPayload(
      playlists: playlists ?? this.playlists,
      favoriteChannels: favoriteChannels ?? this.favoriteChannels,
      hiddenGroups: hiddenGroups ?? this.hiddenGroups,
      recentChannels: recentChannels ?? this.recentChannels,
      favoriteVods: favoriteVods ?? this.favoriteVods,
      vodProgress: vodProgress ?? this.vodProgress,
      seriesAudioPrefs: seriesAudioPrefs ?? this.seriesAudioPrefs,
      syncEpoch: syncEpoch ?? this.syncEpoch,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }

  bool get isEmpty =>
      playlists.isEmpty &&
      favoriteChannels.isEmpty &&
      hiddenGroups.isEmpty &&
      recentChannels.isEmpty &&
      favoriteVods.isEmpty &&
      vodProgress.isEmpty &&
      seriesAudioPrefs.isEmpty;

  static List<CloudVodProgress> _mergeVodProgressLists(
    Iterable<CloudVodProgress> remoteProgress,
    Iterable<CloudVodProgress> localProgress,
  ) {
    final progressMap = <String, CloudVodProgress>{};
    void addProgress(CloudVodProgress p) {
      final existing = progressMap[p.naturalKey];
      if (existing == null ||
          p.lastWatchedMs > existing.lastWatchedMs ||
          (p.lastWatchedMs == existing.lastWatchedMs &&
              p.isWatched &&
              !existing.isWatched)) {
        progressMap[p.naturalKey] = p;
      }
    }

    for (final p in remoteProgress) {
      addProgress(p);
    }
    for (final p in localProgress) {
      addProgress(p);
    }
    return progressMap.values.toList()
      ..sort((a, b) => b.lastWatchedMs.compareTo(a.lastWatchedMs));
  }

  /// Keeps this payload (remote, cloud-authoritative) for playlists,
  /// favorites, hidden groups and audio preferences, while merging VOD
  /// progress with [local] so newer local watch/unwatch timestamps survive
  /// an epoch adoption.
  CloudSyncPayload mergeAuthoritativeWithLocalProgress(CloudSyncPayload local) {
    return copyWith(
      vodProgress: _mergeVodProgressLists(
        vodProgress,
        local.vodProgress,
      ).take(2000).toList(),
      updatedAtUtc: DateTime.now().toUtc(),
    );
  }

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

    final hiddenSet = <String>{...remote.hiddenGroups, ...hiddenGroups};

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
      ..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));

    final favVodMap = <String, CloudVodRef>{};
    for (final v in remote.favoriteVods) {
      favVodMap[v.naturalKey] = v;
    }
    for (final v in favoriteVods) {
      favVodMap[v.naturalKey] = v;
    }

    final mergedProgress = _mergeVodProgressLists(
      remote.vodProgress,
      vodProgress,
    );

    final audioPrefMap = <String, CloudSeriesAudioPref>{};
    void addAudioPref(CloudSeriesAudioPref pref) {
      if (pref.naturalKey.isEmpty) return;
      final existing = audioPrefMap[pref.naturalKey];
      if (existing == null || pref.updatedAtMs >= existing.updatedAtMs) {
        audioPrefMap[pref.naturalKey] = pref;
      }
    }

    for (final pref in remote.seriesAudioPrefs) {
      addAudioPref(pref);
    }
    for (final pref in seriesAudioPrefs) {
      addAudioPref(pref);
    }
    final mergedAudioPrefs = audioPrefMap.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));

    return CloudSyncPayload(
      playlists: plMap.values.toList(),
      favoriteChannels: favChMap.values.toList(),
      hiddenGroups: hiddenSet.toList()..sort(),
      recentChannels: mergedRecents.take(40).toList(),
      favoriteVods: favVodMap.values.toList(),
      vodProgress: mergedProgress.take(2000).toList(),
      seriesAudioPrefs: mergedAudioPrefs.take(500).toList(),
      syncEpoch: remote.syncEpoch.isNotEmpty ? remote.syncEpoch : syncEpoch,
      updatedAtUtc: DateTime.now().toUtc(),
    );
  }

  Map<String, Object?> toSupabaseRow(String userId) => {
    'user_id': userId,
        'playlists': playlists
            .map((e) => _protectPlaylistJson(e, userId))
            .toList(),
    'favorite_channels': favoriteChannels
        .map((e) => _protectStreamJson(e.toJson(), userId))
        .toList(),
    'hidden_groups': hiddenGroups,
    'recent_channels': recentChannels
        .map((e) => _protectStreamJson(e.toJson(), userId))
        .toList(),
    'favorite_vods': favoriteVods
        .map((e) => _protectStreamJson(e.toJson(), userId))
        .toList(),
    // Series audio/subtitle preferences are embedded alongside vod_progress
    // with `content_type: 'series_audio_pref'` and `last_watched_ms: 0` so
    // existing Supabase tables sync seamlessly without requiring manual SQL migrations
    // and older app versions safely ignore them.
    'vod_progress': [
      ...vodProgress.map((e) => _protectStreamJson(e.toJson(), userId)),
      ...seriesAudioPrefs.map((e) => e.toJson()),
    ],
    'sync_epoch': syncEpoch,
    'updated_at': (updatedAtUtc ?? DateTime.now().toUtc()).toIso8601String(),
  };

  static Map<String, Object?> _protectPlaylistJson(
    CloudPlaylistEntry entry,
    String userId,
  ) {
    final out = Map<String, Object?>.from(entry.toJson());
    final password = entry.xtreamPassword;
    if (password != null && password.isNotEmpty) {
      out['xtream_password'] = SecretBox.encryptForCloud(password, userId);
    }
    out['url_or_path'] =
        XtreamCredentialCodec.protectCloud(
          out['url_or_path'] as String?,
          userId,
        ) ??
        '';
    if (out['epg_url'] != null) {
      out['epg_url'] = XtreamCredentialCodec.protectCloud(
        out['epg_url'] as String?,
        userId,
      );
    }
    return out;
  }

  static Map<String, Object?> _protectStreamJson(
    Map<String, Object?> json,
    String userId,
  ) {
    final out = Map<String, Object?>.from(json);
    if (out['stream_url'] != null) {
      out['stream_url'] =
          XtreamCredentialCodec.protectCloud(
            out['stream_url'] as String?,
            userId,
          ) ??
          '';
    }
    return out;
  }

  static Map<String, dynamic> _revealPlaylistJson(
    Map<String, dynamic> json,
    String userId,
  ) {
    final out = Map<String, dynamic>.from(json);
    final password = out['xtream_password'] as String?;
    if (password != null && password.isNotEmpty) {
      out['xtream_password'] = XtreamCredentialCodec.revealCloud(
        password,
        userId,
      );
    }
    out['url_or_path'] =
        XtreamCredentialCodec.revealCloud(
          out['url_or_path'] as String?,
          userId,
        ) ??
        '';
    if (out['epg_url'] != null) {
      out['epg_url'] = XtreamCredentialCodec.revealCloud(
        out['epg_url'] as String?,
        userId,
      );
    }
    return out;
  }

  static Map<String, dynamic> _revealStreamJson(
    Map<String, dynamic> json,
    String userId,
  ) {
    final out = Map<String, dynamic>.from(json);
    if (out['stream_url'] != null) {
      out['stream_url'] =
          XtreamCredentialCodec.revealCloud(
            out['stream_url'] as String?,
            userId,
          ) ??
          '';
    }
    return out;
  }

  factory CloudSyncPayload.fromSupabaseRow(Map<String, dynamic> row) {
    final userId = (row['user_id'] as String?) ?? '';

    List<T> parseList<T>(
      Object? raw,
      T Function(Map<String, dynamic>) mapper, {
      Map<String, dynamic> Function(Map<String, dynamic>)? transform,
    }) {
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((m) {
        var map = Map<String, dynamic>.from(m);
        if (transform != null) map = transform(map);
        return mapper(map);
      }).toList();
    }

    final rawHidden = row['hidden_groups'];
    final hidden = rawHidden is List
        ? rawHidden.whereType<String>().toList()
        : const <String>[];

    final parsedProgress = <CloudVodProgress>[];
    final audioPrefByKey = <String, CloudSeriesAudioPref>{};

    void recordPref(CloudSeriesAudioPref pref) {
      if (pref.naturalKey.isEmpty) return;
      final prev = audioPrefByKey[pref.naturalKey];
      if (prev == null || pref.updatedAtMs > prev.updatedAtMs) {
        audioPrefByKey[pref.naturalKey] = pref;
      }
    }

    final rawVodProg = row['vod_progress'];
    if (rawVodProg is List) {
      for (final entry in rawVodProg) {
        if (entry is! Map) continue;
        final map = Map<String, dynamic>.from(entry);
        if (map['content_type'] == CloudSeriesAudioPref.embeddedContentType) {
          recordPref(CloudSeriesAudioPref.fromJson(map));
        } else {
          parsedProgress.add(
            CloudVodProgress.fromJson(_revealStreamJson(map, userId)),
          );
        }
      }
    }

    // Also support dedicated `series_audio_prefs` column if present.
    for (final pref in parseList(
      row['series_audio_prefs'],
      CloudSeriesAudioPref.fromJson,
    )) {
      recordPref(pref);
    }

    final updatedRaw = row['updated_at'] as String?;
    return CloudSyncPayload(
      playlists: parseList(
        row['playlists'],
        CloudPlaylistEntry.fromJson,
        transform: (m) => _revealPlaylistJson(m, userId),
      ),
      favoriteChannels: parseList(
        row['favorite_channels'],
        CloudChannelRef.fromJson,
        transform: (m) => _revealStreamJson(m, userId),
      ),
      hiddenGroups: hidden,
      recentChannels: parseList(
        row['recent_channels'],
        CloudChannelRef.fromJson,
        transform: (m) => _revealStreamJson(m, userId),
      ),
      favoriteVods: parseList(
        row['favorite_vods'],
        CloudVodRef.fromJson,
        transform: (m) => _revealStreamJson(m, userId),
      ),
      vodProgress: parsedProgress,
      seriesAudioPrefs: audioPrefByKey.values.toList(),
      syncEpoch: (row['sync_epoch'] as String?) ?? '',
      updatedAtUtc: updatedRaw != null ? DateTime.tryParse(updatedRaw) : null,
    );
  }
}
