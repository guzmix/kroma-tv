import '../services/sports_events_service.dart';
import 'sport_event.dart';

/// Editorial sports news headline + high-resolution cover photograph displayed
/// in the top visual hero banner of the Sports tab.
class SportNewsItem {
  final String id;
  final String headline;
  final String? description;
  final String imageUrl;
  final int imageWidth;
  final int imageHeight;
  final SportKind sport;
  final String categoryLabel;
  final String sourceName;
  final DateTime? publishedAtUtc;

  const SportNewsItem({
    required this.id,
    required this.headline,
    this.description,
    required this.imageUrl,
    this.imageWidth = 0,
    this.imageHeight = 0,
    required this.sport,
    required this.categoryLabel,
    this.sourceName = 'ESPN',
    this.publishedAtUtc,
  });

  bool get isHighResCover => imageWidth >= 900;

  bool matchesFilter(SportsFilter filter) {
    return switch (filter) {
      SportsFilter.all || SportsFilter.live => true,
      SportsFilter.football => sport == SportKind.football,
      SportsFilter.basketball => sport == SportKind.basketball,
      SportsFilter.americanFootball => sport == SportKind.americanFootball,
      SportsFilter.tennis => sport == SportKind.tennis,
      SportsFilter.padel => sport == SportKind.padel,
      SportsFilter.motorsport => sport == SportKind.motorsport,
      SportsFilter.other => sport == SportKind.other,
    };
  }

  Map<String, dynamic> toCacheJson() => {
        'id': id,
        'headline': headline,
        if (description != null) 'description': description,
        'imageUrl': imageUrl,
        'imageWidth': imageWidth,
        'imageHeight': imageHeight,
        'sport': sport.name,
        'categoryLabel': categoryLabel,
        'sourceName': sourceName,
        if (publishedAtUtc != null)
          'publishedUtcMs': publishedAtUtc!.millisecondsSinceEpoch,
      };

  static SportNewsItem? fromCacheJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final rawHeadline = json['headline'] as String?;
    final imageUrl = json['imageUrl'] as String?;
    final rawCategory = json['categoryLabel'] as String?;
    if (id == null ||
        rawHeadline == null ||
        imageUrl == null ||
        imageUrl.trim().isEmpty ||
        rawCategory == null) {
      return null;
    }

    final headline = SportsEventsService.sanitizeDisplayText(rawHeadline);
    if (headline.isEmpty) return null;

    final rawDesc = json['description'] as String?;
    final desc = rawDesc == null
        ? null
        : SportsEventsService.sanitizeDisplayText(rawDesc);

    final sportName = json['sport'] as String?;
    final sport = SportKind.values
            .where((v) => v.name == sportName)
            .firstOrNull ??
        SportKind.other;

    final pubMs = json['publishedUtcMs'] as int?;
    return SportNewsItem(
      id: id,
      headline: headline,
      description: (desc != null && desc.isNotEmpty) ? desc : null,
      imageUrl: imageUrl.trim(),
      imageWidth: (json['imageWidth'] as num?)?.toInt() ?? 0,
      imageHeight: (json['imageHeight'] as num?)?.toInt() ?? 0,
      sport: sport,
      categoryLabel: SportsEventsService.sanitizeDisplayText(rawCategory),
      sourceName: SportsEventsService.sanitizeDisplayText(
        (json['sourceName'] as String?) ?? 'ESPN',
      ),
      publishedAtUtc: pubMs != null
          ? DateTime.fromMillisecondsSinceEpoch(pubMs, isUtc: true)
          : null,
    );
  }
}
