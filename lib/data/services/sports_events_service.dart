import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/utils/channel_name_normalizer.dart';
import '../db/app_database.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/sport_event.dart';

class EspnCompetitionConfig {
  final String slug;
  final String label;
  final SportKind sport;

  const EspnCompetitionConfig({
    required this.slug,
    required this.label,
    required this.sport,
  });
}

class _CachedApiBatch {
  final List<SportEvent> events;
  final DateTime fetchedAtUtc;
  final bool anySucceeded;

  const _CachedApiBatch({
    required this.events,
    required this.fetchedAtUtc,
    required this.anySucceeded,
  });
}

class _ChannelProgramEntry {
  final Channel channel;
  final EpgProgram program;
  final String normalizedChannelKey;
  final String normalizedTitle;
  final String normalizedCombined;

  const _ChannelProgramEntry({
    required this.channel,
    required this.program,
    required this.normalizedChannelKey,
    required this.normalizedTitle,
    required this.normalizedCombined,
  });
}

/// Hybrid sports schedule engine:
/// 1. Queries public ESPN scoreboard endpoints (no API key) with short timeout
///    and in-memory caching, silently degrading when offline.
/// 2. Cross-references live/upcoming matches against the user's local XMLTV EPG
///    and IPTV channels using normalized team names, aliases, and time windows.
/// 3. Appends local EPG `DIRECTO` sports events (excluding `Sports magazines`
///    and studio/highlight shows) for competitions not covered by the API.
/// 4. Deduplicates multi-variant IPTV channels (e.g. DAZN 1 4K/FHD/HD/SD) into
///    a single logical channel entry per event.
class SportsEventsService {
  static const List<EspnCompetitionConfig> competitions = [
    EspnCompetitionConfig(
      slug: 'soccer/esp.1',
      label: 'LaLiga',
      sport: SportKind.football,
    ),
    EspnCompetitionConfig(
      slug: 'soccer/uefa.champions',
      label: 'Champions League',
      sport: SportKind.football,
    ),
    EspnCompetitionConfig(
      slug: 'soccer/eng.1',
      label: 'Premier League',
      sport: SportKind.football,
    ),
    EspnCompetitionConfig(
      slug: 'soccer/ita.1',
      label: 'Serie A',
      sport: SportKind.football,
    ),
    EspnCompetitionConfig(
      slug: 'soccer/ger.1',
      label: 'Bundesliga',
      sport: SportKind.football,
    ),
    EspnCompetitionConfig(
      slug: 'basketball/nba',
      label: 'NBA',
      sport: SportKind.basketball,
    ),
    EspnCompetitionConfig(
      slug: 'racing/f1',
      label: 'Fórmula 1',
      sport: SportKind.motorsport,
    ),
  ];

  static const Duration defaultCacheTtl = Duration(minutes: 6);
  static const Duration defaultTimeout = Duration(seconds: 6);

  final http.Client? httpClient;
  final Duration cacheTtl;
  final Duration timeout;
  final DateTime Function() _clock;

  _CachedApiBatch? _apiCache;

  SportsEventsService({
    this.httpClient,
    this.cacheTtl = defaultCacheTtl,
    this.timeout = defaultTimeout,
    DateTime Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  void clearCache() {
    _apiCache = null;
  }

  /// Loads the hybrid sports schedule for the user's active IPTV channels and
  /// local EPG window.
  Future<SportsScheduleSnapshot> loadEvents({
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    bool forceRefreshApi = false,
  }) async {
    final nowUtc = _clock().toUtc();
    final apiBatch = await _fetchEspnBatch(
      nowUtc,
      forceRefresh: forceRefreshApi,
    );

    final events = mergeApiAndEpgEvents(
      apiEvents: apiBatch.events,
      channels: channels,
      sportsEpgWindowMap: sportsEpgWindowMap,
      nowUtc: nowUtc,
    );

    return SportsScheduleSnapshot(
      events: events,
      fetchedAtUtc: nowUtc,
      apiAvailable: apiBatch.anySucceeded,
    );
  }

  Future<_CachedApiBatch> _fetchEspnBatch(
    DateTime nowUtc, {
    required bool forceRefresh,
  }) async {
    final cached = _apiCache;
    if (!forceRefresh &&
        cached != null &&
        nowUtc.difference(cached.fetchedAtUtc) < cacheTtl) {
      return cached;
    }

    final ownsClient = httpClient == null;
    final client = httpClient ?? http.Client();
    try {
      final results = await Future.wait<({List<SportEvent> events, bool ok})>(
        competitions.map((cfg) => _fetchSingleCompetition(client, cfg, nowUtc)),
      );

      final all = <SportEvent>[];
      var anyOk = false;
      for (final res in results) {
        if (res.ok) anyOk = true;
        all.addAll(res.events);
      }

      final batch = _CachedApiBatch(
        events: all,
        fetchedAtUtc: nowUtc,
        anySucceeded: anyOk,
      );
      if (anyOk) {
        _apiCache = batch;
      }
      return batch;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Future<({List<SportEvent> events, bool ok})> _fetchSingleCompetition(
    http.Client client,
    EspnCompetitionConfig cfg,
    DateTime nowUtc,
  ) async {
    final uri = Uri.parse(
      'https://site.api.espn.com/apis/site/v2/sports/${cfg.slug}/scoreboard',
    );
    try {
      final resp = await client.get(
        uri,
        headers: const {'User-Agent': 'KromaTV/1.5'},
      ).timeout(timeout);
      if (resp.statusCode != 200) {
        return (events: const <SportEvent>[], ok: false);
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) {
        return (events: const <SportEvent>[], ok: false);
      }
      final parsed = parseEspnScoreboardJson(
        decoded,
        competitionLabel: cfg.label,
        sport: cfg.sport,
        slug: cfg.slug,
        nowUtc: nowUtc,
      );
      return (events: parsed, ok: true);
    } catch (_) {
      return (events: const <SportEvent>[], ok: false);
    }
  }

  /// Parses an ESPN scoreboard JSON payload into normalized [SportEvent] items,
  /// filtering out stale finished matches older than 6 hours and far-future
  /// events beyond the active window.
  static List<SportEvent> parseEspnScoreboardJson(
    Map<String, dynamic> payload, {
    required String competitionLabel,
    required SportKind sport,
    required String slug,
    required DateTime nowUtc,
  }) {
    final rawEvents = payload['events'];
    if (rawEvents is! List) return const [];

    final out = <SportEvent>[];
    final maxFuture = sport == SportKind.motorsport
        ? const Duration(days: 7)
        : const Duration(hours: 72);
    const maxFinishedAge = Duration(hours: 6);

    for (final raw in rawEvents) {
      if (raw is! Map<String, dynamic>) continue;
      final id = '${slug}_${raw['id'] ?? raw['uid'] ?? out.length}';

      final rawCompetitions = raw['competitions'];
      final comps = rawCompetitions is List
          ? rawCompetitions.whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];

      Map<String, dynamic>? selectedComp;
      if (sport == SportKind.motorsport && comps.isNotEmpty) {
        selectedComp = _pickMotorsportSession(comps) ?? comps.last;
      } else if (comps.isNotEmpty) {
        selectedComp = comps.first;
      }

      final rawDate = (selectedComp?['date'] as String?) ??
          (raw['date'] as String?) ??
          '';
      final startUtc = DateTime.tryParse(rawDate)?.toUtc();
      if (startUtc == null) continue;

      final statusMap = (selectedComp?['status'] as Map<String, dynamic>?) ??
          (raw['status'] as Map<String, dynamic>?);
      final statusType = statusMap?['type'] as Map<String, dynamic>?;
      final stateStr = (statusType?['state'] as String? ?? '').toLowerCase();
      final status = switch (stateStr) {
        'in' => SportEventStatus.live,
        'post' => SportEventStatus.finished,
        _ => SportEventStatus.upcoming,
      };

      if (status == SportEventStatus.finished) {
        if (nowUtc.difference(startUtc) > maxFinishedAge) continue;
      } else if (status == SportEventStatus.upcoming) {
        if (startUtc.difference(nowUtc) > maxFuture) continue;
      }

      final displayClock = (statusMap?['displayClock'] as String?)?.trim();
      final shortDetail = (statusType?['shortDetail'] as String?)?.trim();
      final statusDetail = _formatEspnStatusDetail(
        status: status,
        sport: sport,
        displayClock: displayClock,
        shortDetail: shortDetail,
      );

      if (sport == SportKind.motorsport) {
        final rawName =
            ((raw['shortName'] as String?) ?? (raw['name'] as String?) ?? '')
                .trim();
        final sessionType =
            ((selectedComp?['type'] as Map<String, dynamic>?)?['text']
                    as String?)
                ?.trim();
        final title = (sessionType != null &&
                sessionType.isNotEmpty &&
                !rawName.toLowerCase().contains(sessionType.toLowerCase()))
            ? '$rawName · $sessionType'
            : (rawName.isNotEmpty ? rawName : competitionLabel);
        out.add(
          SportEvent(
            id: id,
            sport: sport,
            source: SportEventSource.espn,
            competition: competitionLabel,
            title: title,
            statusDetail: statusDetail,
            startTimeUtc: startUtc,
            endTimeUtc: startUtc.add(const Duration(hours: 2)),
            status: status,
            searchQuery: 'F1',
          ),
        );
        continue;
      }

      final rawCompetitors = selectedComp?['competitors'];
      final competitors = rawCompetitors is List
          ? rawCompetitors.whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];

      Map<String, dynamic>? home;
      Map<String, dynamic>? away;
      for (final c in competitors) {
        final side = (c['homeAway'] as String? ?? '').toLowerCase();
        if (side == 'home') {
          home = c;
        } else if (side == 'away') {
          away = c;
        }
      }
      if (home == null && competitors.isNotEmpty) home = competitors.first;
      if (away == null && competitors.length > 1) away = competitors[1];

      final homeTeamMap = home?['team'] as Map<String, dynamic>?;
      final awayTeamMap = away?['team'] as Map<String, dynamic>?;

      final homeName = ((homeTeamMap?['shortDisplayName'] as String?) ??
              (homeTeamMap?['displayName'] as String?) ??
              '')
          .trim();
      final awayName = ((awayTeamMap?['shortDisplayName'] as String?) ??
              (awayTeamMap?['displayName'] as String?) ??
              '')
          .trim();
      final homeFullName =
          ((homeTeamMap?['displayName'] as String?) ?? homeName).trim();
      final awayFullName =
          ((awayTeamMap?['displayName'] as String?) ?? awayName).trim();

      final title = (homeName.isNotEmpty && awayName.isNotEmpty)
          ? '$homeName - $awayName'
          : (((raw['name'] as String?) ??
                  (raw['shortName'] as String?) ??
                  competitionLabel)
              .trim());

      final homeLogo = (homeTeamMap?['logo'] as String?)?.trim();
      final awayLogo = (awayTeamMap?['logo'] as String?)?.trim();
      final homeScore = _cleanScore(home?['score']);
      final awayScore = _cleanScore(away?['score']);

      final duration = sport == SportKind.basketball
          ? const Duration(hours: 2, minutes: 30)
          : const Duration(hours: 2);

      out.add(
        SportEvent(
          id: id,
          sport: sport,
          source: SportEventSource.espn,
          competition: competitionLabel,
          title: title,
          homeTeam: homeFullName.isNotEmpty ? homeFullName : null,
          awayTeam: awayFullName.isNotEmpty ? awayFullName : null,
          homeLogoUrl:
              (homeLogo != null && homeLogo.isNotEmpty) ? homeLogo : null,
          awayLogoUrl:
              (awayLogo != null && awayLogo.isNotEmpty) ? awayLogo : null,
          homeScore: homeScore,
          awayScore: awayScore,
          statusDetail: statusDetail,
          startTimeUtc: startUtc,
          endTimeUtc: startUtc.add(duration),
          status: status,
          searchQuery: homeName.isNotEmpty ? homeName : competitionLabel,
        ),
      );
    }
    return out;
  }

  static Map<String, dynamic>? _pickMotorsportSession(
    List<Map<String, dynamic>> comps,
  ) {
    for (final c in comps) {
      final st = ((c['status'] as Map<String, dynamic>?)?['type']
              as Map<String, dynamic>?)?['state']
          ?.toString()
          .toLowerCase();
      if (st == 'in') return c;
    }
    for (final c in comps) {
      final st = ((c['status'] as Map<String, dynamic>?)?['type']
              as Map<String, dynamic>?)?['state']
          ?.toString()
          .toLowerCase();
      if (st == 'pre') return c;
    }
    return comps.last;
  }

  static String? _cleanScore(Object? raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    return s.isEmpty ? null : s;
  }

  static String? _formatEspnStatusDetail({
    required SportEventStatus status,
    required SportKind sport,
    String? displayClock,
    String? shortDetail,
  }) {
    if (status == SportEventStatus.live) {
      if (shortDetail != null && shortDetail.isNotEmpty) {
        if (shortDetail.toUpperCase() == 'HT') return 'Descanso';
        return shortDetail;
      }
      if (displayClock != null && displayClock.isNotEmpty) {
        return displayClock;
      }
      return 'En directo';
    }
    if (status == SportEventStatus.finished) {
      return 'Final';
    }
    return null;
  }

  // =========================================================================
  // HYBRID API <-> LOCAL EPG MATCHING & CHANNEL DEDUPLICATION
  // =========================================================================

  /// Merges ESPN API events with local IPTV EPG programs and channels:
  /// - Links API matches to local EPG channels (and falls back to competition
  ///   channel suggestions when applicable).
  /// - Appends unmatched local EPG `DIRECTO` sports events within 48h.
  /// - Groups multi-version IPTV channels (e.g. DAZN 1 x5) into single entries.
  static List<SportEvent> mergeApiAndEpgEvents({
    required List<SportEvent> apiEvents,
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    required DateTime nowUtc,
  }) {
    final nowMs = nowUtc.millisecondsSinceEpoch;
    final maxEpgMs = nowUtc.add(const Duration(hours: 48)).millisecondsSinceEpoch;
    final minEpgMs = nowUtc.subtract(const Duration(hours: 2)).millisecondsSinceEpoch;

    // 1. Pre-index every channel -> candidate sports EPG programs
    final entries = <_ChannelProgramEntry>[];
    final groupedSportsChannels = <String, List<Channel>>{};

    for (final ch in channels) {
      final normKey = _channelGroupKey(ch);
      if (_isSportsChannel(ch)) {
        groupedSportsChannels.putIfAbsent(normKey, () => <Channel>[]).add(ch);
      }

      final progs = AppDatabase.lookupChannelPrograms(ch, sportsEpgWindowMap);
      if (progs.isEmpty) continue;
      for (final p in progs) {
        if (p.endUtcMs <= minEpgMs || p.startUtcMs > maxEpgMs) continue;
        if (isExcludedSportsProgram(p)) continue;

        final normTitle = normalizeSearchText(p.title);
        final normDesc =
            p.description != null ? normalizeSearchText(p.description!) : '';
        entries.add(
          _ChannelProgramEntry(
            channel: ch,
            program: p,
            normalizedChannelKey: normKey,
            normalizedTitle: normTitle,
            normalizedCombined:
                normDesc.isEmpty ? normTitle : '$normTitle $normDesc',
          ),
        );
      }
    }

    // Track EPG programs already linked to an ESPN match so we never show
    // duplicate cards for the same game.
    final consumedProgramKeys = <String>{};
    final result = <SportEvent>[];

    // 2. Cross-reference each API event with local EPG entries
    for (final apiEvent in apiEvents) {
      final matchedByGroup = <String, List<_ChannelProgramEntry>>{};

      for (final entry in entries) {
        if (_doesEpgEntryMatchApiEvent(apiEvent, entry)) {
          matchedByGroup
              .putIfAbsent(
                entry.normalizedChannelKey,
                () => <_ChannelProgramEntry>[],
              )
              .add(entry);
          consumedProgramKeys.add(_programIdentity(entry.program));
        }
      }

      var channelGroups = _buildChannelGroupsFromEntries(
        matchedByGroup,
        isDirectEpgMatch: true,
      );

      if (channelGroups.isEmpty) {
        channelGroups = _suggestSportsChannelsForEvent(
          apiEvent,
          groupedSportsChannels,
        );
      }

      final hasDirect = channelGroups.any((g) => g.isDirectEpgMatch);
      result.add(
        apiEvent.copyWith(
          source: hasDirect ? SportEventSource.hybrid : SportEventSource.espn,
          matchedChannels: channelGroups,
        ),
      );
    }

    // 3. Extract extra EPG-only DIRECTO Sports events not covered by the API
    final epgBuckets = <String, List<_ChannelProgramEntry>>{};
    for (final entry in entries) {
      final p = entry.program;
      if (p.endUtcMs <= nowMs) continue; // skip already finished EPG entries
      if (consumedProgramKeys.contains(_programIdentity(p))) continue;
      if (!isEpgDirectoSportsEvent(p)) continue;

      final parsed = parseEpgSportsProgram(p);
      if (parsed == null) continue;

      // Also avoid duplicating an API event whose teams match in the same window
      if (_matchesAnyApiEvent(parsed, p, apiEvents)) continue;

      // Deduplicate the same event across multiple channels/variants by
      // canonical title + 30-minute start bucket.
      final timeBucket = (p.startUtcMs / (30 * 60 * 1000)).round();
      final dedupeKey = '${parsed.dedupeKey}|$timeBucket';
      epgBuckets
          .putIfAbsent(dedupeKey, () => <_ChannelProgramEntry>[])
          .add(entry);
    }

    for (final bucket in epgBuckets.entries) {
      final bucketEntries = bucket.value;
      // Pick the most descriptive program title in the bucket
      bucketEntries.sort(
        (a, b) => b.program.title.length.compareTo(a.program.title.length),
      );
      final rep = bucketEntries.first;
      final parsed = parseEpgSportsProgram(rep.program)!;

      final byChannelGroup = <String, List<_ChannelProgramEntry>>{};
      for (final e in bucketEntries) {
        byChannelGroup
            .putIfAbsent(
              e.normalizedChannelKey,
              () => <_ChannelProgramEntry>[],
            )
            .add(e);
      }
      final groups = _buildChannelGroupsFromEntries(
        byChannelGroup,
        isDirectEpgMatch: true,
      );

      final startUtc = DateTime.fromMillisecondsSinceEpoch(
        rep.program.startUtcMs,
        isUtc: true,
      );
      final endUtc = DateTime.fromMillisecondsSinceEpoch(
        rep.program.endUtcMs,
        isUtc: true,
      );
      final isLive =
          rep.program.startUtcMs <= nowMs && rep.program.endUtcMs > nowMs;

      result.add(
        SportEvent(
          id: 'epg_${bucket.key.hashCode}',
          sport: parsed.sport,
          source: SportEventSource.epg,
          competition: parsed.competition,
          title: parsed.displayTitle,
          homeTeam: parsed.homeTeam,
          awayTeam: parsed.awayTeam,
          statusDetail: isLive ? 'En directo' : null,
          startTimeUtc: startUtc,
          endTimeUtc: endUtc,
          status: isLive ? SportEventStatus.live : SportEventStatus.upcoming,
          matchedChannels: groups,
          searchQuery: parsed.homeTeam ?? parsed.displayTitle,
        ),
      );
    }

    // 4. Deterministic ordering:
    // Live first (direct EPG match first, then hybrid/API, then earliest start),
    // then upcoming chronologically, then recently finished.
    result.sort((a, b) {
      final statusCmp = _statusOrder(a.status).compareTo(_statusOrder(b.status));
      if (statusCmp != 0) return statusCmp;

      if (a.isLive && b.isLive) {
        final directCmp = (b.hasDirectEpgChannel ? 1 : 0)
            .compareTo(a.hasDirectEpgChannel ? 1 : 0);
        if (directCmp != 0) return directCmp;
        final chCmp = (b.hasChannels ? 1 : 0).compareTo(a.hasChannels ? 1 : 0);
        if (chCmp != 0) return chCmp;
      }

      final timeCmp = a.startTimeUtc.compareTo(b.startTimeUtc);
      if (timeCmp != 0) return timeCmp;
      return a.title.compareTo(b.title);
    });

    return result;
  }

  static int _statusOrder(SportEventStatus s) => switch (s) {
        SportEventStatus.live => 0,
        SportEventStatus.upcoming => 1,
        SportEventStatus.finished => 2,
      };

  static String _programIdentity(EpgProgram p) =>
      '${p.epgChannelId}|${p.startUtcMs}|${p.title}';

  static String _channelGroupKey(Channel c) {
    final key = c.normalizedName.isNotEmpty
        ? c.normalizedName
        : ChannelNameNormalizer.normalize(c.name);
    return key.isNotEmpty ? key : c.name.toLowerCase().trim();
  }

  static List<SportChannelGroup> _buildChannelGroupsFromEntries(
    Map<String, List<_ChannelProgramEntry>> byGroup, {
    required bool isDirectEpgMatch,
  }) {
    final groups = <SportChannelGroup>[];
    for (final kv in byGroup.entries) {
      final rawChannels = kv.value.map((e) => e.channel).toList();
      final sorted = AppDatabase.sortChannelVariants(rawChannels);
      if (sorted.isEmpty) continue;
      final primary = sorted.first;
      groups.add(
        SportChannelGroup(
          normalizedKey: kv.key,
          displayName: cleanLogicalChannelName(primary.name, sorted.length),
          primaryChannel: primary,
          variants: sorted,
          matchedProgram: kv.value.first.program,
          isDirectEpgMatch: isDirectEpgMatch,
        ),
      );
    }

    groups.sort((a, b) {
      final favCmp = (b.primaryChannel.isFavorite ? 1 : 0)
          .compareTo(a.primaryChannel.isFavorite ? 1 : 0);
      if (favCmp != 0) return favCmp;
      final varCmp = b.versionCount.compareTo(a.versionCount);
      if (varCmp != 0) return varCmp;
      return a.displayName.compareTo(b.displayName);
    });
    return groups;
  }

  static List<SportChannelGroup> _suggestSportsChannelsForEvent(
    SportEvent event,
    Map<String, List<Channel>> groupedSportsChannels,
  ) {
    if (groupedSportsChannels.isEmpty) return const [];

    final keywords = _competitionChannelKeywords(event);
    if (keywords.isEmpty) return const [];

    final matched = <SportChannelGroup>[];
    for (final kv in groupedSportsChannels.entries) {
      final key = kv.key;
      final sampleNorm = normalizeSearchText(kv.value.first.name);
      final hits = keywords.any(
        (kw) => key.contains(kw) || sampleNorm.contains(kw),
      );
      if (!hits) continue;

      final sorted = AppDatabase.sortChannelVariants(kv.value);
      if (sorted.isEmpty) continue;
      final primary = sorted.first;
      matched.add(
        SportChannelGroup(
          normalizedKey: kv.key,
          displayName: cleanLogicalChannelName(primary.name, sorted.length),
          primaryChannel: primary,
          variants: sorted,
          isDirectEpgMatch: false,
        ),
      );
    }

    matched.sort((a, b) {
      final favCmp = (b.primaryChannel.isFavorite ? 1 : 0)
          .compareTo(a.primaryChannel.isFavorite ? 1 : 0);
      if (favCmp != 0) return favCmp;
      return a.displayName.compareTo(b.displayName);
    });
    return matched.take(3).toList();
  }

  static List<String> _competitionChannelKeywords(SportEvent event) {
    final comp = normalizeSearchText(event.competition);
    if (comp.contains('laliga')) {
      return const ['laliga', 'daznlaliga', 'movistarlaliga', 'mlaliga'];
    }
    if (comp.contains('champions')) {
      return const ['campeones', 'champions', 'mligadecampeones'];
    }
    if (comp.contains('premier')) {
      return const ['dazn1', 'dazn2', 'daznpremier', 'premier'];
    }
    if (comp.contains('formula 1') || event.sport == SportKind.motorsport) {
      return const ['daznf1', 'formula1', 'f1'];
    }
    if (comp.contains('nba')) {
      return const ['nba', 'movistardeportes', 'mdeportes', 'vamos'];
    }
    if (comp.contains('serie a') || comp.contains('bundesliga')) {
      return const ['dazn1', 'dazn2', 'movistardeportes', 'campeones'];
    }
    return const [];
  }

  static bool _isSportsChannel(Channel ch) {
    final combined = normalizeSearchText('${ch.groupName} ${ch.name}');
    return combined.contains('deport') ||
        combined.contains('sport') ||
        combined.contains('dazn') ||
        combined.contains('laliga') ||
        combined.contains('campeones') ||
        combined.contains('eurosport') ||
        combined.contains('vamos') ||
        combined.contains('gol ') ||
        combined.contains('teledeporte') ||
        combined.contains('espn') ||
        combined.contains('bein') ||
        combined.contains('f1') ||
        combined.contains('nba');
  }

  /// Cleans quality suffixes (`FHD`, `4K`, `HD`, `1080p`, etc.) when multiple
  /// variants of the same logical channel are grouped under one title.
  static String cleanLogicalChannelName(String rawName, int variantCount) {
    final cleaned = ChannelNameNormalizer.cleanDisplayName(rawName);
    if (variantCount <= 1) return cleaned;
    final stripped = cleaned
        .replaceAll(
          RegExp(
            r'\b(4k|uhd|fhd|full\s*hd|hd|sd|hevc|h\.?265|h\.?264|1080p|1080i|720p|50fps|60fps|raw|vip|backup)\b',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .replaceAll(RegExp(r'[\|\-:\s]+$'), '')
        .trim();
    return stripped.isNotEmpty ? stripped : cleaned;
  }

  // =========================================================================
  // EPG FILTERING, TEAM NORMALIZATION & ALIAS MATCHING
  // =========================================================================

  static final RegExp _nonSportShowRegex = RegExp(
    r'\b(resumen|resumenes|highlights|tertulia|magazine|magazines|noticias|informativo|chiringuito|estudio estadio|dia despues|fiebre maldini|generacion nba|documental|reportaje|top goles|lo mejor de|teletienda|programacion|inside|post\s*partido|postpartido)\b',
    caseSensitive: false,
  );

  static final RegExp _directoPrefixRegex = RegExp(
    r'^\s*(en\s+)?directo\b[\s:.\-–—]*',
    caseSensitive: false,
  );

  static final RegExp _directoAnywhereRegex = RegExp(
    r'\b(en\s+)?directo\b',
    caseSensitive: false,
  );

  static final RegExp _matchupSeparatorRegex = RegExp(
    r'\s+(?:-|–|—|vs\.?|v\.?|@)\s+',
    caseSensitive: false,
  );

  /// Returns true if an EPG program should be excluded (e.g. `Sports magazines`,
  /// studio talk shows, or highlight/clip programs without a real event).
  static bool isExcludedSportsProgram(EpgProgram program) {
    final cat = normalizeSearchText(program.category ?? '');
    if (cat.contains('magazine') ||
        cat.contains('news') ||
        cat.contains('noticias') ||
        cat.contains('documentary') ||
        cat.contains('documental')) {
      return true;
    }

    final normTitle = normalizeSearchText(program.title);
    if (normTitle.isEmpty) return true;

    final hasMatchup = _matchupSeparatorRegex.hasMatch(program.title);
    if (_nonSportShowRegex.hasMatch(normTitle) && !hasMatchup) {
      return true;
    }
    return false;
  }

  /// Returns true when an EPG program is a genuine `DIRECTO` live/upcoming
  /// sports event eligible to appear as its own card (even when not in ESPN).
  static bool isEpgDirectoSportsEvent(EpgProgram program) {
    if (isExcludedSportsProgram(program)) return false;

    final cat = normalizeSearchText(program.category ?? '');
    final isSportsCat = cat.contains('sport') ||
        cat.contains('deport') ||
        cat.contains('futbol') ||
        cat.contains('baloncesto') ||
        cat.contains('motor');
    final hasDirecto = _directoAnywhereRegex.hasMatch(program.title);

    if (!hasDirecto) return false;
    if (!isSportsCat && !_looksSportsTitle(normalizeSearchText(program.title))) {
      return false;
    }

    // Reject bare generic titles like "DIRECTO Deportes" or "DIRECTO"
    final stripped = stripDirectoNoise(program.title);
    if (stripped.length < 4) return false;
    final normStripped = normalizeSearchText(stripped);
    if (const {'deportes', 'sports', 'directo', 'futbol', 'baloncesto', 'motor'}
        .contains(normStripped)) {
      return false;
    }
    return true;
  }

  static bool _looksSportsTitle(String norm) {
    return norm.contains('euroliga') ||
        norm.contains('liga') ||
        norm.contains('copa') ||
        norm.contains('champions') ||
        norm.contains('nba') ||
        norm.contains('acb') ||
        norm.contains('tenis') ||
        norm.contains('atp') ||
        norm.contains('wta') ||
        norm.contains('padel') ||
        norm.contains('f1') ||
        norm.contains('formula 1') ||
        norm.contains('motogp') ||
        norm.contains('ufc') ||
        norm.contains('baloncesto') ||
        norm.contains('futbol');
  }

  static bool _doesEpgEntryMatchApiEvent(
    SportEvent apiEvent,
    _ChannelProgramEntry entry,
  ) {
    // 1. Time window check: program must overlap [start - 90m, start + 180m]
    final winStartMs = apiEvent.startTimeUtc
        .subtract(const Duration(minutes: 90))
        .millisecondsSinceEpoch;
    final winEndMs = apiEvent.startTimeUtc
        .add(const Duration(minutes: 180))
        .millisecondsSinceEpoch;
    if (entry.program.endUtcMs <= winStartMs ||
        entry.program.startUtcMs >= winEndMs) {
      return false;
    }

    // 2. Motorsport (F1) matching
    if (apiEvent.sport == SportKind.motorsport) {
      final text = entry.normalizedCombined;
      final isF1 = text.contains('f1') ||
          text.contains('formula 1') ||
          text.contains('gran premio') ||
          text.contains('grand prix');
      if (!isF1) return false;

      final gpTokens = _significantTokens(apiEvent.title)
          .where((t) => t != 'grand' && t != 'prix' && t != 'formula')
          .toList();
      if (gpTokens.isEmpty) return true;
      return gpTokens.any(text.contains) ||
          entry.normalizedChannelKey.contains('f1');
    }

    // 3. Team-vs-team matching using canonical aliases + normalized tokens
    if (!apiEvent.hasMatchup) return false;

    final homeMatched = teamMatchesText(
      apiEvent.homeTeam!,
      entry.normalizedCombined,
    );
    final awayMatched = teamMatchesText(
      apiEvent.awayTeam!,
      entry.normalizedCombined,
    );
    return homeMatched && awayMatched;
  }

  static bool _matchesAnyApiEvent(
    ParsedEpgEvent parsed,
    EpgProgram program,
    List<SportEvent> apiEvents,
  ) {
    final normCombined = normalizeSearchText(
      '${program.title} ${program.description ?? ''}',
    );
    for (final api in apiEvents) {
      final winStartMs = api.startTimeUtc
          .subtract(const Duration(minutes: 90))
          .millisecondsSinceEpoch;
      final winEndMs = api.startTimeUtc
          .add(const Duration(minutes: 180))
          .millisecondsSinceEpoch;
      if (program.endUtcMs <= winStartMs || program.startUtcMs >= winEndMs) {
        continue;
      }
      if (api.hasMatchup &&
          teamMatchesText(api.homeTeam!, normCombined) &&
          teamMatchesText(api.awayTeam!, normCombined)) {
        return true;
      }
    }
    return false;
  }

  /// Normalizes free text: lowercases, removes accents/diacritics, and collapses
  /// punctuation to single spaces.
  static String normalizeSearchText(String raw) {
    if (raw.isEmpty) return '';
    const accents = {
      'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
      'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
      'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
      'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
      'ñ': 'n', 'ç': 'c', 'ß': 'ss',
    };
    final lower = raw.toLowerCase();
    final sb = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      sb.write(accents[ch] ?? ch);
    }
    return sb
        .toString()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static const Map<String, List<String>> _canonicalTeamAliases = {
    // LaLiga
    'real madrid': ['real madrid', 'r madrid', 'rmadrid'],
    'barcelona': ['barcelona', 'fc barcelona', 'barca', 'fcb'],
    'atletico madrid': [
      'atletico madrid',
      'atletico de madrid',
      'at madrid',
      'atl madrid',
      'atleti',
    ],
    'athletic bilbao': [
      'athletic club',
      'athletic bilbao',
      'athletic de bilbao',
      'ath bilbao',
      'athletic',
    ],
    'real sociedad': ['real sociedad', 'r sociedad'],
    'real betis': ['real betis', 'betis'],
    'sevilla': ['sevilla'],
    'valencia': ['valencia'],
    'villarreal': ['villarreal'],
    'celta': ['celta', 'celta vigo', 'celta de vigo'],
    'alaves': ['alaves', 'deportivo alaves'],
    'rayo vallecano': ['rayo vallecano', 'rayo'],
    'espanyol': ['espanyol', 'espanol', 'rcd espanyol'],
    'mallorca': ['mallorca', 'rcd mallorca'],
    'osasuna': ['osasuna', 'ca osasuna'],
    'getafe': ['getafe'],
    'girona': ['girona'],
    'las palmas': ['las palmas', 'ud las palmas'],
    'leganes': ['leganes'],
    'valladolid': ['valladolid', 'real valladolid'],
    // Europe
    'manchester city': ['manchester city', 'man city', 'm city'],
    'manchester united': [
      'manchester united',
      'man united',
      'man utd',
      'm united',
    ],
    'liverpool': ['liverpool'],
    'arsenal': ['arsenal'],
    'chelsea': ['chelsea'],
    'tottenham': ['tottenham', 'tottenham hotspur', 'spurs'],
    'aston villa': ['aston villa'],
    'newcastle': ['newcastle', 'newcastle united'],
    'nottingham forest': ['nottingham forest', 'nottm forest', 'n forest'],
    'psg': ['psg', 'paris saint germain', 'paris sg', 'paris st germain'],
    'bayern munich': ['bayern munich', 'bayern munchen', 'fc bayern', 'bayern'],
    'borussia dortmund': ['borussia dortmund', 'b dortmund', 'dortmund', 'bvb'],
    'bayer leverkusen': ['bayer leverkusen', 'leverkusen'],
    'rb leipzig': ['rb leipzig', 'leipzig'],
    'inter': ['inter milan', 'internazionale', 'inter de milan', 'inter'],
    'milan': ['ac milan', 'milan'],
    'juventus': ['juventus', 'juve'],
    'napoli': ['napoli', 'napoles'],
    'roma': ['as roma', 'roma'],
    'atalanta': ['atalanta'],
    'benfica': ['benfica', 'sl benfica'],
    'porto': ['porto', 'fc porto', 'oporto'],
    'sporting cp': ['sporting cp', 'sporting lisboa', 'sporting portugal'],
    // NBA
    'lakers': ['los angeles lakers', 'la lakers', 'lakers'],
    'clippers': ['los angeles clippers', 'la clippers', 'clippers'],
    'warriors': ['golden state warriors', 'gs warriors', 'warriors'],
    'celtics': ['boston celtics', 'celtics'],
    'knicks': ['new york knicks', 'ny knicks', 'knicks'],
    'nets': ['brooklyn nets', 'nets'],
    'heat': ['miami heat', 'heat'],
    'bulls': ['chicago bulls', 'bulls'],
    'bucks': ['milwaukee bucks', 'bucks'],
    'nuggets': ['denver nuggets', 'nuggets'],
    'mavericks': ['dallas mavericks', 'mavericks', 'mavs'],
    'thunder': ['oklahoma city thunder', 'okc thunder', 'thunder'],
    'suns': ['phoenix suns', 'suns'],
    '76ers': ['philadelphia 76ers', '76ers', 'sixers'],
    'timberwolves': ['minnesota timberwolves', 'timberwolves'],
    'raptors': ['toronto raptors', 'raptors'],
    'wizards': ['washington wizards', 'wizards'],
    'pistons': ['detroit pistons', 'pistons'],
    'cavaliers': ['cleveland cavaliers', 'cavaliers', 'cavs'],
    'pacers': ['indiana pacers', 'pacers'],
    'rockets': ['houston rockets', 'rockets'],
    'spurs': ['san antonio spurs', 'spurs'],
    'grizzlies': ['memphis grizzlies', 'grizzlies'],
    'magic': ['orlando magic', 'magic'],
    'hawks': ['atlanta hawks', 'hawks'],
    'kings': ['sacramento kings', 'kings'],
  };

  static const Set<String> _genericTeamWords = {
    'fc', 'cf', 'cd', 'ud', 'sd', 'rcd', 'rc', 'ca', 'ac', 'as', 'sc', 'afc',
    'ssc', 'us', 'sv', 'vfb', 'vfl', 'tsg', 'fsv', 'rb', 'bk', 'bc',
    'club', 'deportivo', 'real', 'atletico', 'sporting', 'united', 'city',
    'de', 'del', 'la', 'el', 'los', 'las', 'san', 'saint', 'st',
    'basket', 'baloncesto', 'football', 'futbol',
  };

  /// Canonicalizes a team name by stripping accents, club prefixes/suffixes,
  /// and resolving well-known aliases (e.g. `R. Madrid` -> `real madrid`,
  /// `Barça` -> `barcelona`).
  static String canonicalTeamName(String raw) {
    final norm = normalizeSearchText(raw);
    if (norm.isEmpty) return '';

    for (final entry in _canonicalTeamAliases.entries) {
      for (final alias in entry.value) {
        if (norm == alias) return entry.key;
      }
    }

    final stripped = _stripClubAffixes(norm);
    for (final entry in _canonicalTeamAliases.entries) {
      for (final alias in entry.value) {
        if (stripped == alias) return entry.key;
      }
    }
    return stripped.isNotEmpty ? stripped : norm;
  }

  static String _stripClubAffixes(String norm) {
    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.length <= 1) return norm;
    final filtered = tokens
        .where(
          (t) => !const {
            'fc', 'cf', 'cd', 'ud', 'sd', 'rcd', 'rc', 'ca', 'ac', 'as', 'sc',
            'afc', 'ssc', 'bk', 'bc', 'club', 'baloncesto', 'basket',
          }.contains(t),
        )
        .toList();
    return filtered.isEmpty ? norm : filtered.join(' ');
  }

  /// Checks whether [teamName] appears in [normalizedHaystack] using exact
  /// word-boundary matching over canonical aliases or distinctive team tokens.
  static bool teamMatchesText(String teamName, String normalizedHaystack) {
    if (teamName.isEmpty || normalizedHaystack.isEmpty) return false;
    final padded = ' $normalizedHaystack ';
    final canonical = canonicalTeamName(teamName);
    if (canonical.isEmpty) return false;

    final candidates = <String>{
      canonical,
      normalizeSearchText(teamName),
      ...?_canonicalTeamAliases[canonical],
    };

    for (final cand in candidates) {
      if (cand.length < 3) continue;
      if (padded.contains(' $cand ')) return true;
    }

    // Fallback: match distinctive tokens (>= 4 chars, not generic club words)
    final sigTokens = _significantTokens(canonical);
    if (sigTokens.isEmpty) return false;
    return sigTokens.every((tok) => padded.contains(' $tok '));
  }

  static List<String> _significantTokens(String raw) {
    return normalizeSearchText(raw)
        .split(' ')
        .where((t) => t.length >= 4 && !_genericTeamWords.contains(t))
        .toList();
  }

  /// Removes `DIRECTO`, `Jornada X:`, season tags (`T26/27`), and trailing
  /// `· Previa ...` suffixes from EPG titles.
  static String stripDirectoNoise(String rawTitle) {
    var s = rawTitle.trim();
    s = s.replaceFirst(_directoPrefixRegex, '');
    s = s.replaceAll(RegExp(r'\bT\d{2}/\d{2}\b', caseSensitive: false), '');
    // Cut trailing metadata after middle dot (e.g. "· Previa Euroliga de baloncesto")
    final dotIdx = s.indexOf('·');
    if (dotIdx > 0) {
      s = s.substring(0, dotIdx);
    }
    // Strip leading round/stage prefix before colon (e.g. "Jornada 19: Virtus - Real Madrid")
    final colonMatch = RegExp(
      r'^(?:jornada\s+\d+|j\.?\s*\d+|ronda\s+\d+|octavos|cuartos|semifinal(?:es)?|final|fase\s+de\s+grupos|liga\s+regular|previa)\s*:\s*',
      caseSensitive: false,
    ).firstMatch(s);
    if (colonMatch != null) {
      s = s.substring(colonMatch.end);
    }
    return s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  static ParsedEpgEvent? parseEpgSportsProgram(EpgProgram program) {
    final fullText = normalizeSearchText(
      '${program.title} ${program.description ?? ''}',
    );
    final sport = _detectSportKind(fullText);
    final competition = _detectCompetitionName(fullText, sport);

    var cleaned = stripDirectoNoise(program.title);
    // If there is still a "Competition: Matchup" prefix (e.g. "Copa del Rey: Sevilla - Betis"),
    // split off the prefix when the right-hand side contains a matchup.
    final colonIdx = cleaned.indexOf(':');
    if (colonIdx > 0 && colonIdx < cleaned.length - 3) {
      final rhs = cleaned.substring(colonIdx + 1).trim();
      if (_matchupSeparatorRegex.hasMatch(rhs)) {
        cleaned = rhs;
      }
    }

    if (cleaned.isEmpty) return null;

    String? homeTeam;
    String? awayTeam;
    final sepMatch = _matchupSeparatorRegex.firstMatch(cleaned);
    if (sepMatch != null) {
      final left = cleaned.substring(0, sepMatch.start).trim();
      final right = cleaned.substring(sepMatch.end).trim();
      if (left.length >= 2 && right.length >= 2) {
        homeTeam = left;
        awayTeam = right;
      }
    }

    final displayTitle = (homeTeam != null && awayTeam != null)
        ? '$homeTeam - $awayTeam'
        : cleaned;
    final dedupeKey = (homeTeam != null && awayTeam != null)
        ? '${canonicalTeamName(homeTeam)}|${canonicalTeamName(awayTeam)}'
        : normalizeSearchText(displayTitle);

    return ParsedEpgEvent(
      sport: sport,
      competition: competition,
      displayTitle: displayTitle,
      homeTeam: homeTeam,
      awayTeam: awayTeam,
      dedupeKey: dedupeKey,
    );
  }

  static SportKind _detectSportKind(String norm) {
    if (norm.contains('euroliga') ||
        norm.contains('euroleague') ||
        norm.contains('baloncesto') ||
        norm.contains('basket') ||
        norm.contains('acb') ||
        norm.contains('liga endesa') ||
        norm.contains('nba') ||
        norm.contains('wnba') ||
        norm.contains('fiba')) {
      return SportKind.basketball;
    }
    if (norm.contains('formula 1') ||
        norm.contains('f1') ||
        norm.contains('motogp') ||
        norm.contains('moto2') ||
        norm.contains('moto3') ||
        norm.contains('rally') ||
        norm.contains('wrc') ||
        norm.contains('nascar') ||
        norm.contains('indycar') ||
        norm.contains('gran premio') ||
        norm.contains('grand prix')) {
      return SportKind.motorsport;
    }
    if (norm.contains('tenis') ||
        norm.contains('atp') ||
        norm.contains('wta') ||
        norm.contains('wimbledon') ||
        norm.contains('roland garros') ||
        norm.contains('padel') ||
        norm.contains('ufc') ||
        norm.contains('boxeo') ||
        norm.contains('ciclismo') ||
        norm.contains('tour de') ||
        norm.contains('vuelta a') ||
        norm.contains('golf') ||
        norm.contains('rugby') ||
        norm.contains('nfl') ||
        norm.contains('nhl') ||
        norm.contains('balonmano') ||
        norm.contains('asobal')) {
      return SportKind.other;
    }
    if (norm.contains('futbol') ||
        norm.contains('laliga') ||
        norm.contains('champions') ||
        norm.contains('europa league') ||
        norm.contains('conference') ||
        norm.contains('copa del rey') ||
        norm.contains('premier') ||
        norm.contains('serie a') ||
        norm.contains('bundesliga') ||
        norm.contains('ligue 1') ||
        norm.contains('hypermotion') ||
        norm.contains('supercopa')) {
      return SportKind.football;
    }
    return SportKind.other;
  }

  static String _detectCompetitionName(String norm, SportKind sport) {
    if (norm.contains('euroliga') || norm.contains('euroleague')) {
      return 'Euroliga';
    }
    if (norm.contains('liga endesa') || norm.contains('acb')) {
      return 'Liga Endesa ACB';
    }
    if (norm.contains('nba')) return 'NBA';
    if (norm.contains('champions')) return 'Champions League';
    if (norm.contains('europa league')) return 'Europa League';
    if (norm.contains('conference')) return 'Conference League';
    if (norm.contains('copa del rey')) return 'Copa del Rey';
    if (norm.contains('laliga') || norm.contains('hypermotion')) {
      return norm.contains('hypermotion') ? 'LaLiga Hypermotion' : 'LaLiga';
    }
    if (norm.contains('premier league')) return 'Premier League';
    if (norm.contains('formula 1') || norm.contains('f1')) return 'Fórmula 1';
    if (norm.contains('motogp')) return 'MotoGP';
    if (norm.contains('premier padel') || norm.contains('padel')) {
      return 'Pádel';
    }
    if (norm.contains('atp') || norm.contains('wta') || norm.contains('tenis')) {
      return 'Tenis';
    }
    if (norm.contains('ufc')) return 'UFC';
    if (norm.contains('nfl')) return 'NFL';
    return switch (sport) {
      SportKind.football => 'Fútbol',
      SportKind.basketball => 'Baloncesto',
      SportKind.motorsport => 'Motor',
      SportKind.other => 'Deportes',
    };
  }
}

class ParsedEpgEvent {
  final SportKind sport;
  final String competition;
  final String displayTitle;
  final String? homeTeam;
  final String? awayTeam;
  final String dedupeKey;

  const ParsedEpgEvent({
    required this.sport,
    required this.competition,
    required this.displayTitle,
    required this.homeTeam,
    required this.awayTeam,
    required this.dedupeKey,
  });
}
