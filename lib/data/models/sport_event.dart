import '../services/sports_events_service.dart';
import 'channel.dart';
import 'epg_program.dart';

/// Broad sport discipline used to categorize and filter events.
enum SportKind {
  football,
  basketball,
  americanFootball,
  tennis,
  padel,
  motorsport,
  other,
}

/// Filter chips displayed in the Sports tab.
enum SportsFilter {
  all,
  live,
  football,
  basketball,
  americanFootball,
  tennis,
  padel,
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

/// Compact standings snapshot for a single team displayed inside the
/// Broadcast Match Center modal.
class TeamStandingInfo {
  final int? rank;
  final String? groupName;
  final String? record;
  final int? points;
  final String? form;
  final String? statSummary;

  const TeamStandingInfo({
    this.rank,
    this.groupName,
    this.record,
    this.points,
    this.form,
    this.statSummary,
  });

  bool get hasAnyData =>
      rank != null ||
      (record != null && record!.isNotEmpty) ||
      points != null ||
      (form != null && form!.isNotEmpty) ||
      (statSummary != null && statSummary!.isNotEmpty);

  /// Parsed recent form characters normalized to `'W'`, `'D'`, `'L'` (up to 5).
  List<String> get formTokens {
    final raw = form?.trim().toUpperCase() ?? '';
    if (raw.isEmpty) return const [];
    final tokens = <String>[];
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (ch == 'W' || ch == 'G' || ch == 'V') {
        tokens.add('W');
      } else if (ch == 'D' || ch == 'E' || ch == 'T') {
        tokens.add('D');
      } else if (ch == 'L' || ch == 'P') {
        tokens.add('L');
      }
    }
    if (tokens.length <= 5) return tokens;
    return tokens.sublist(tokens.length - 5);
  }
}

/// On-demand matchup context (standings, records, recent form) for a
/// [SportEvent], loaded lazily when the user opens the match modal.
class SportEventMatchContext {
  final TeamStandingInfo? home;
  final TeamStandingInfo? away;

  const SportEventMatchContext({
    this.home,
    this.away,
  });

  bool get hasAnyData =>
      (home?.hasAnyData ?? false) || (away?.hasAnyData ?? false);
}

/// Unified sports event combining public API data (ESPN) and local IPTV EPG.
class SportEvent {
  final String id;
  final SportKind sport;
  final SportEventSource source;
  final String competition;
  final String? competitionLogoUrl;
  final String? espnSlug;
  final String title;
  final String? homeTeam;
  final String? awayTeam;
  final String? homeTeamId;
  final String? awayTeamId;
  final String? homeAbbr;
  final String? awayAbbr;
  final String? homeLogoUrl;
  final String? awayLogoUrl;
  final String? homeColorHex;
  final String? awayColorHex;
  final String? homeScore;
  final String? awayScore;
  final String? homeRecord;
  final String? awayRecord;
  final String? homeForm;
  final String? awayForm;
  final String? statusDetail;
  final String? venue;
  final DateTime startTimeUtc;
  final DateTime? endTimeUtc;
  final SportEventStatus status;
  final List<SportChannelGroup> matchedChannels;
  final List<String> officialBroadcasts;
  final String searchQuery;

  const SportEvent({
    required this.id,
    required this.sport,
    required this.source,
    required this.competition,
    this.competitionLogoUrl,
    this.espnSlug,
    required this.title,
    this.homeTeam,
    this.awayTeam,
    this.homeTeamId,
    this.awayTeamId,
    this.homeAbbr,
    this.awayAbbr,
    this.homeLogoUrl,
    this.awayLogoUrl,
    this.homeColorHex,
    this.awayColorHex,
    this.homeScore,
    this.awayScore,
    this.homeRecord,
    this.awayRecord,
    this.homeForm,
    this.awayForm,
    this.statusDetail,
    this.venue,
    required this.startTimeUtc,
    this.endTimeUtc,
    required this.status,
    this.matchedChannels = const [],
    this.officialBroadcasts = const [],
    required this.searchQuery,
  });

  /// Builds an immediate baseline [SportEventMatchContext] from any inline
  /// record/form fields already captured from the scoreboard feed.
  SportEventMatchContext? get inlineMatchContext {
    final h = (homeRecord != null || homeForm != null)
        ? TeamStandingInfo(record: homeRecord, form: homeForm)
        : null;
    final a = (awayRecord != null || awayForm != null)
        ? TeamStandingInfo(record: awayRecord, form: awayForm)
        : null;
    final ctx = SportEventMatchContext(home: h, away: a);
    return ctx.hasAnyData ? ctx : null;
  }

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

  bool get hasOfficialBroadcasts => officialBroadcasts.isNotEmpty;

  String get officialBroadcastSummary => officialBroadcasts.join(' · ');

  int get totalChannelVariants =>
      matchedChannels.fold<int>(0, (sum, g) => sum + g.versionCount);

  List<Channel> get allChannelVariants => [
        for (final g in matchedChannels) ...g.variants,
      ];

  DateTime get startTimeLocal => startTimeUtc.toLocal();

  /// Local calendar day (midnight) for day-by-day grouping and day-rail filters.
  DateTime get localDate {
    final l = startTimeLocal;
    return DateTime(l.year, l.month, l.day);
  }

  bool matchesFilter(SportsFilter filter) {
    return switch (filter) {
      SportsFilter.all => true,
      SportsFilter.live => isLive,
      SportsFilter.football => sport == SportKind.football,
      SportsFilter.basketball => sport == SportKind.basketball,
      SportsFilter.americanFootball => sport == SportKind.americanFootball,
      SportsFilter.tennis => sport == SportKind.tennis,
      SportsFilter.padel => sport == SportKind.padel,
      SportsFilter.motorsport => sport == SportKind.motorsport,
      SportsFilter.other => sport == SportKind.other,
    };
  }

  SportEvent copyWith({
    SportEventSource? source,
    String? competitionLogoUrl,
    String? espnSlug,
    String? homeTeamId,
    String? awayTeamId,
    String? homeAbbr,
    String? awayAbbr,
    String? homeLogoUrl,
    String? awayLogoUrl,
    String? homeColorHex,
    String? awayColorHex,
    String? homeScore,
    String? awayScore,
    String? homeRecord,
    String? awayRecord,
    String? homeForm,
    String? awayForm,
    String? statusDetail,
    String? venue,
    SportEventStatus? status,
    List<SportChannelGroup>? matchedChannels,
    List<String>? officialBroadcasts,
    String? searchQuery,
  }) {
    return SportEvent(
      id: id,
      sport: sport,
      source: source ?? this.source,
      competition: competition,
      competitionLogoUrl: competitionLogoUrl ?? this.competitionLogoUrl,
      espnSlug: espnSlug ?? this.espnSlug,
      title: title,
      homeTeam: homeTeam,
      awayTeam: awayTeam,
      homeTeamId: homeTeamId ?? this.homeTeamId,
      awayTeamId: awayTeamId ?? this.awayTeamId,
      homeAbbr: homeAbbr ?? this.homeAbbr,
      awayAbbr: awayAbbr ?? this.awayAbbr,
      homeLogoUrl: homeLogoUrl ?? this.homeLogoUrl,
      awayLogoUrl: awayLogoUrl ?? this.awayLogoUrl,
      homeColorHex: homeColorHex ?? this.homeColorHex,
      awayColorHex: awayColorHex ?? this.awayColorHex,
      homeScore: homeScore ?? this.homeScore,
      awayScore: awayScore ?? this.awayScore,
      homeRecord: homeRecord ?? this.homeRecord,
      awayRecord: awayRecord ?? this.awayRecord,
      homeForm: homeForm ?? this.homeForm,
      awayForm: awayForm ?? this.awayForm,
      statusDetail: statusDetail ?? this.statusDetail,
      venue: venue ?? this.venue,
      startTimeUtc: startTimeUtc,
      endTimeUtc: endTimeUtc,
      status: status ?? this.status,
      matchedChannels: matchedChannels ?? this.matchedChannels,
      officialBroadcasts: officialBroadcasts ?? this.officialBroadcasts,
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }

  /// Serializes API-sourced fields for local stale-while-revalidate caching.
  /// Local IPTV channel matches are always recomputed fresh against the EPG.
  Map<String, dynamic> toCacheJson() => {
        'id': id,
        'sport': sport.name,
        'source': source.name,
        'competition': competition,
        if (competitionLogoUrl != null)
          'competitionLogoUrl': competitionLogoUrl,
        if (espnSlug != null) 'espnSlug': espnSlug,
        'title': title,
        if (homeTeam != null) 'homeTeam': homeTeam,
        if (awayTeam != null) 'awayTeam': awayTeam,
        if (homeTeamId != null) 'homeTeamId': homeTeamId,
        if (awayTeamId != null) 'awayTeamId': awayTeamId,
        if (homeAbbr != null) 'homeAbbr': homeAbbr,
        if (awayAbbr != null) 'awayAbbr': awayAbbr,
        if (homeLogoUrl != null) 'homeLogoUrl': homeLogoUrl,
        if (awayLogoUrl != null) 'awayLogoUrl': awayLogoUrl,
        if (homeColorHex != null) 'homeColorHex': homeColorHex,
        if (awayColorHex != null) 'awayColorHex': awayColorHex,
        if (homeScore != null) 'homeScore': homeScore,
        if (awayScore != null) 'awayScore': awayScore,
        if (homeRecord != null) 'homeRecord': homeRecord,
        if (awayRecord != null) 'awayRecord': awayRecord,
        if (homeForm != null) 'homeForm': homeForm,
        if (awayForm != null) 'awayForm': awayForm,
        if (statusDetail != null) 'statusDetail': statusDetail,
        if (venue != null) 'venue': venue,
        'startUtcMs': startTimeUtc.millisecondsSinceEpoch,
        if (endTimeUtc != null) 'endUtcMs': endTimeUtc!.millisecondsSinceEpoch,
        'status': status.name,
        if (officialBroadcasts.isNotEmpty)
          'officialBroadcasts': officialBroadcasts,
        'searchQuery': searchQuery,
      };

  static SportEvent? fromCacheJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final competition = json['competition'] as String?;
    final title = json['title'] as String?;
    final startUtcMs = json['startUtcMs'] as int?;
    final searchQuery = json['searchQuery'] as String?;
    if (id == null ||
        competition == null ||
        title == null ||
        startUtcMs == null ||
        searchQuery == null) {
      return null;
    }

    final sportName = json['sport'] as String?;
    final sourceName = json['source'] as String?;
    final statusName = json['status'] as String?;

    final sport = SportKind.values
            .where((v) => v.name == sportName)
            .firstOrNull ??
        SportKind.other;
    final source = SportEventSource.values
            .where((v) => v.name == sourceName)
            .firstOrNull ??
        SportEventSource.espn;
    final status = SportEventStatus.values
            .where((v) => v.name == statusName)
            .firstOrNull ??
        SportEventStatus.upcoming;

    final endUtcMs = json['endUtcMs'] as int?;
    final rawBroadcasts = json['officialBroadcasts'];
    final broadcasts = rawBroadcasts is List
        ? rawBroadcasts
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    String? sanitizeOptional(Object? raw) {
      if (raw is! String) return null;
      final clean = SportsEventsService.sanitizeDisplayText(raw);
      return clean.isEmpty ? null : clean;
    }

    final cleanCompetition =
        SportsEventsService.sanitizeDisplayText(competition);
    final cleanTitle = SportsEventsService.sanitizeDisplayText(title);
    final cleanSearchQuery =
        SportsEventsService.sanitizeDisplayText(searchQuery);

    return SportEvent(
      id: id,
      sport: sport,
      source: source,
      competition: cleanCompetition,
      competitionLogoUrl: json['competitionLogoUrl'] as String?,
      espnSlug: json['espnSlug'] as String?,
      title: cleanTitle,
      homeTeam: sanitizeOptional(json['homeTeam']),
      awayTeam: sanitizeOptional(json['awayTeam']),
      homeTeamId: json['homeTeamId'] as String?,
      awayTeamId: json['awayTeamId'] as String?,
      homeAbbr: json['homeAbbr'] as String?,
      awayAbbr: json['awayAbbr'] as String?,
      homeLogoUrl: json['homeLogoUrl'] as String?,
      awayLogoUrl: json['awayLogoUrl'] as String?,
      homeColorHex: json['homeColorHex'] as String?,
      awayColorHex: json['awayColorHex'] as String?,
      homeScore: json['homeScore'] as String?,
      awayScore: json['awayScore'] as String?,
      homeRecord: sanitizeOptional(json['homeRecord']),
      awayRecord: sanitizeOptional(json['awayRecord']),
      homeForm: sanitizeOptional(json['homeForm']),
      awayForm: sanitizeOptional(json['awayForm']),
      statusDetail: sanitizeOptional(json['statusDetail']),
      venue: sanitizeOptional(json['venue']),
      startTimeUtc: DateTime.fromMillisecondsSinceEpoch(
        startUtcMs,
        isUtc: true,
      ),
      endTimeUtc: endUtcMs != null
          ? DateTime.fromMillisecondsSinceEpoch(endUtcMs, isUtc: true)
          : null,
      status: status,
      officialBroadcasts: broadcasts,
      searchQuery: cleanSearchQuery,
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
