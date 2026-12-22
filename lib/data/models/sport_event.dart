import 'channel.dart';
import 'epg_program.dart';

/// Broad sport discipline used to categorize and filter events.
enum SportKind {
  football,
  basketball,
  motorsport,
  other,
}

/// Filter chips displayed in the Sports tab.
enum SportsFilter {
  all,
  live,
  football,
  basketball,
  motorsport,
  other,
}

/// Lifecycle state of a sports event.
enum SportEventStatus {
  live,
  upcoming,
  finished,
}

/// Provenance of a sports event card.
enum SportEventSource {
  espn,
  epg,
  hybrid,
}

/// Deduplicated logical IPTV channel (e.g., "DAZN 1") bundling all quality
/// variants (4K, FHD, HD, SD, Backup) sorted best-first.
class SportChannelGroup {
  final String normalizedKey;
  final String displayName;
  final Channel primaryChannel;
  final List<Channel> variants;
  final EpgProgram? matchedProgram;
  final bool isDirectEpgMatch;

  const SportChannelGroup({
    required this.normalizedKey,
    required this.displayName,
    required this.primaryChannel,
    required this.variants,
    this.matchedProgram,
    this.isDirectEpgMatch = true,
  });

  int get versionCount => variants.length;
  bool get hasMultipleVersions => variants.length > 1;
}

/// Unified sports event combining public API data (ESPN) and local IPTV EPG.
class SportEvent {
  final String id;
  final SportKind sport;
  final SportEventSource source;
  final String competition;
  final String title;
  final String? homeTeam;
  final String? awayTeam;
  final String? homeLogoUrl;
  final String? awayLogoUrl;
  final String? homeScore;
  final String? awayScore;
  final String? statusDetail;
  final DateTime startTimeUtc;
  final DateTime? endTimeUtc;
  final SportEventStatus status;
  final List<SportChannelGroup> matchedChannels;
  final String searchQuery;

  const SportEvent({
    required this.id,
    required this.sport,
    required this.source,
    required this.competition,
    required this.title,
    this.homeTeam,
    this.awayTeam,
    this.homeLogoUrl,
    this.awayLogoUrl,
    this.homeScore,
    this.awayScore,
    this.statusDetail,
    required this.startTimeUtc,
    this.endTimeUtc,
    required this.status,
    this.matchedChannels = const [],
    required this.searchQuery,
  });

  bool get isLive => status == SportEventStatus.live;
  bool get isUpcoming => status == SportEventStatus.upcoming;
  bool get isFinished => status == SportEventStatus.finished;

  bool get hasMatchup =>
      homeTeam != null &&
      homeTeam!.isNotEmpty &&
      awayTeam != null &&
      awayTeam!.isNotEmpty;

  bool get hasScore =>
      homeScore != null &&
      awayScore != null &&
      homeScore!.isNotEmpty &&
      awayScore!.isNotEmpty &&
      (isLive || isFinished);

  bool get hasChannels => matchedChannels.isNotEmpty;

  bool get hasDirectEpgChannel =>
      matchedChannels.any((g) => g.isDirectEpgMatch);

  int get totalChannelVariants =>
      matchedChannels.fold<int>(0, (sum, g) => sum + g.versionCount);

  List<Channel> get allChannelVariants => [
        for (final g in matchedChannels) ...g.variants,
      ];

  DateTime get startTimeLocal => startTimeUtc.toLocal();

  bool matchesFilter(SportsFilter filter) {
    return switch (filter) {
      SportsFilter.all => true,
      SportsFilter.live => isLive,
      SportsFilter.football => sport == SportKind.football,
      SportsFilter.basketball => sport == SportKind.basketball,
      SportsFilter.motorsport => sport == SportKind.motorsport,
      SportsFilter.other => sport == SportKind.other,
    };
  }

  SportEvent copyWith({
    SportEventSource? source,
    List<SportChannelGroup>? matchedChannels,
    String? searchQuery,
  }) {
    return SportEvent(
      id: id,
      sport: sport,
      source: source ?? this.source,
      competition: competition,
      title: title,
      homeTeam: homeTeam,
      awayTeam: awayTeam,
      homeLogoUrl: homeLogoUrl,
      awayLogoUrl: awayLogoUrl,
      homeScore: homeScore,
      awayScore: awayScore,
      statusDetail: statusDetail,
      startTimeUtc: startTimeUtc,
      endTimeUtc: endTimeUtc,
      status: status,
      matchedChannels: matchedChannels ?? this.matchedChannels,
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }
}

/// Snapshot returned by [SportsEventsService.loadEvents].
class SportsScheduleSnapshot {
  final List<SportEvent> events;
  final DateTime fetchedAtUtc;
  final bool apiAvailable;

  const SportsScheduleSnapshot({
    this.events = const [],
    required this.fetchedAtUtc,
    this.apiAvailable = true,
  });

  List<SportEvent> liveEventsFor(SportsFilter filter) => events
      .where((e) => e.isLive && e.matchesFilter(filter))
      .toList(growable: false);

  List<SportEvent> upcomingEventsFor(SportsFilter filter) => events
      .where((e) => e.isUpcoming && e.matchesFilter(filter))
      .toList(growable: false);

  List<SportEvent> recentFinishedEventsFor(SportsFilter filter) => events
      .where((e) => e.isFinished && e.matchesFilter(filter))
      .toList(growable: false);

  int get liveCount => events.where((e) => e.isLive).length;
  int get upcomingCount => events.where((e) => e.isUpcoming).length;
}
