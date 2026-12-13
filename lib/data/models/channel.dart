class Channel {
  final int? id;
  final int playlistId;
  final int channelNumber;
  final String name;
  final String normalizedName;
  final String streamUrl;
  final String? logoUrl;
  final String groupName;
  final String? tvgId;
  final String? tvgName;
  final String? userAgent;
  final String? referrer;
  final bool isFavorite;
  final bool isHidden;
  final int? lastWatchedMs;
  final String? qualityPresetOverride;

  const Channel({
    this.id,
    required this.playlistId,
    required this.channelNumber,
    required this.name,
    required this.normalizedName,
    required this.streamUrl,
    this.logoUrl,
    required this.groupName,
    this.tvgId,
    this.tvgName,
    this.userAgent,
    this.referrer,
    this.isFavorite = false,
    this.isHidden = false,
    this.lastWatchedMs,
    this.qualityPresetOverride,
  });

  Channel copyWith({
    int? id,
    int? playlistId,
    int? channelNumber,
    String? name,
    String? normalizedName,
    String? streamUrl,
    String? logoUrl,
    String? groupName,
    String? tvgId,
    String? tvgName,
    String? userAgent,
    String? referrer,
    bool? isFavorite,
    bool? isHidden,
    int? lastWatchedMs,
    String? qualityPresetOverride,
    bool clearPresetOverride = false,
  }) {
    return Channel(
      id: id ?? this.id,
      playlistId: playlistId ?? this.playlistId,
      channelNumber: channelNumber ?? this.channelNumber,
      name: name ?? this.name,
      normalizedName: normalizedName ?? this.normalizedName,
      streamUrl: streamUrl ?? this.streamUrl,
      logoUrl: logoUrl ?? this.logoUrl,
      groupName: groupName ?? this.groupName,
      tvgId: tvgId ?? this.tvgId,
      tvgName: tvgName ?? this.tvgName,
      userAgent: userAgent ?? this.userAgent,
      referrer: referrer ?? this.referrer,
      isFavorite: isFavorite ?? this.isFavorite,
      isHidden: isHidden ?? this.isHidden,
      lastWatchedMs: lastWatchedMs ?? this.lastWatchedMs,
      qualityPresetOverride: clearPresetOverride
          ? null
          : (qualityPresetOverride ?? this.qualityPresetOverride),
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'playlist_id': playlistId,
        'channel_number': channelNumber,
        'name': name,
        'normalized_name': normalizedName,
        'stream_url': streamUrl,
        'logo_url': logoUrl,
        'group_name': groupName,
        'tvg_id': tvgId,
        'tvg_name': tvgName,
        'user_agent': userAgent,
        'referrer': referrer,
        'is_favorite': isFavorite ? 1 : 0,
        'is_hidden': isHidden ? 1 : 0,
        'last_watched_ms': lastWatchedMs,
        'quality_preset_override': qualityPresetOverride,
      };

  factory Channel.fromMap(Map<String, Object?> map) {
    return Channel(
      id: map['id'] as int?,
      playlistId: (map['playlist_id'] as int?) ?? 0,
      channelNumber: (map['channel_number'] as int?) ?? 0,
      name: (map['name'] as String?) ?? '',
      normalizedName: (map['normalized_name'] as String?) ?? '',
      streamUrl: (map['stream_url'] as String?) ?? '',
      logoUrl: map['logo_url'] as String?,
      groupName: (map['group_name'] as String?) ?? 'General',
      tvgId: map['tvg_id'] as String?,
      tvgName: map['tvg_name'] as String?,
      userAgent: map['user_agent'] as String?,
      referrer: map['referrer'] as String?,
      isFavorite: ((map['is_favorite'] as int?) ?? 0) == 1,
      isHidden: ((map['is_hidden'] as int?) ?? 0) == 1,
      lastWatchedMs: map['last_watched_ms'] as int?,
      qualityPresetOverride: map['quality_preset_override'] as String?,
    );
  }
}

class ChannelGroupSummary {
  final String key;
  final String title;
  final int channelCount;
  final bool isVirtual;
  final bool isHidden;

  const ChannelGroupSummary({
    required this.key,
    required this.title,
    required this.channelCount,
    this.isVirtual = false,
    this.isHidden = false,
  });
}
