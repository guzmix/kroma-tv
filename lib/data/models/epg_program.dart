class EpgProgram {
  final int? id;
  final String epgChannelId;
  final String normalizedChannelKey;
  final String title;
  final String? description;
  final String? category;
  final int startUtcMs;
  final int endUtcMs;

  const EpgProgram({
    this.id,
    required this.epgChannelId,
    required this.normalizedChannelKey,
    required this.title,
    this.description,
    this.category,
    required this.startUtcMs,
    required this.endUtcMs,
  });

  DateTime get startLocal =>
      DateTime.fromMillisecondsSinceEpoch(startUtcMs, isUtc: true).toLocal();
  DateTime get endLocal =>
      DateTime.fromMillisecondsSinceEpoch(endUtcMs, isUtc: true).toLocal();

  bool isLiveAtMs(int nowUtcMs) =>
      nowUtcMs >= startUtcMs && nowUtcMs < endUtcMs;

  bool isLiveAt(DateTime now) => isLiveAtMs(now.millisecondsSinceEpoch);

  bool isPastAtMs(int nowUtcMs) => nowUtcMs >= endUtcMs;

  bool isPastAt(DateTime now) => now.millisecondsSinceEpoch >= endUtcMs;

  double progressAtMs(int nowUtcMs) {
    final total = endUtcMs - startUtcMs;
    if (total <= 0) return 0;
    final elapsed = nowUtcMs - startUtcMs;
    return (elapsed / total).clamp(0.0, 1.0);
  }

  double progressAt(DateTime now) => progressAtMs(now.millisecondsSinceEpoch);

  int get durationMinutes =>
      ((endUtcMs - startUtcMs) / 60000).round().clamp(1, 1440);

  String get timeRangeLabel {
    String fmt(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return '${fmt(startLocal)} - ${fmt(endLocal)}';
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'epg_channel_id': epgChannelId,
        'normalized_channel_key': normalizedChannelKey,
        'title': title,
        'description': description,
        'category': category,
        'start_utc_ms': startUtcMs,
        'end_utc_ms': endUtcMs,
      };

  factory EpgProgram.fromMap(Map<String, Object?> map) {
    return EpgProgram(
      id: map['id'] as int?,
      epgChannelId: (map['epg_channel_id'] as String?) ?? '',
      normalizedChannelKey: (map['normalized_channel_key'] as String?) ?? '',
      title: (map['title'] as String?) ?? '',
      description: map['description'] as String?,
      category: map['category'] as String?,
      startUtcMs: (map['start_utc_ms'] as int?) ?? 0,
      endUtcMs: (map['end_utc_ms'] as int?) ?? 0,
    );
  }
}
