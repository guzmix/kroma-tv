import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../db/app_database.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/sport_event.dart';
import 'sports_team_branding.dart';
import '../../core/utils/app_log.dart';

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

class _CachedStandingsTable {
  final Map<String, TeamStandingInfo> byTeamId;
  final Map<String, TeamStandingInfo> byCanonicalName;
  final DateTime fetchedAtUtc;

  const _CachedStandingsTable({
    required this.byTeamId,
    required this.byCanonicalName,
    required this.fetchedAtUtc,
  });

  TeamStandingInfo? lookup({String? teamId, String? teamName}) {
    if (teamId != null && teamId.isNotEmpty) {
      final exact = byTeamId[teamId] ?? byTeamId[teamId.toUpperCase()];
      if (exact != null) return exact;
    }
    if (teamName != null && teamName.isNotEmpty) {
      final canon = SportsEventsService.canonicalTeamName(teamName);
      if (canon.isNotEmpty) {
        final byName = byCanonicalName[canon];
        if (byName != null) return byName;
      }
    }
    return null;
  }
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
  final String paddedTitle;
  final String normalizedCombined;
  final String paddedCombined;

  const _ChannelProgramEntry({
    required this.channel,
    required this.program,
    required this.normalizedChannelKey,
    required this.normalizedTitle,
    required this.paddedTitle,
    required this.normalizedCombined,
    required this.paddedCombined,
  });
}

class _PreparedTeamMatcher {
  final List<String> paddedCandidates;
  final List<String> paddedSigTokens;

  const _PreparedTeamMatcher({
    required this.paddedCandidates,
    required this.paddedSigTokens,
  });

  bool matchesPadded(String paddedHaystack) {
    if (paddedHaystack.isEmpty) return false;
    for (final cand in paddedCandidates) {
      if (paddedHaystack.contains(cand)) return true;
    }
    if (paddedSigTokens.isEmpty) return false;
    for (final tok in paddedSigTokens) {
      if (!paddedHaystack.contains(tok)) return false;
    }
    return true;
  }
}

/// API-first sports schedule engine:
/// 1. Queries authoritative public sports APIs (ESPN scoreboards + calendars
///    including NFL, EuroLeague v2 official basketball API, official Liga Endesa
///    ACB calendar, and MotoGP PulseLive API) for the active 7-day rolling
///    schedule of major competitions.
/// 2. Cross-references every API-verified match/event against the user's local
///    XMLTV EPG and IPTV channels using normalized team/event aliases and time
///    windows (falling back to competition-matched sports channels when EPG
///    hasn't listed the event yet).
/// 3. NEVER fabricates standalone event cards from random EPG entries.
/// 4. Deduplicates multi-variant IPTV channels (e.g. DAZN 1 4K/FHD/HD/SD) into
///    a single logical channel entry per event.
class SportsEventsService {
  static final http.Client _sharedClient = http.Client();
  static const int _maxDynamicLogoCacheEntries = 300;
  static const int _isolateJsonThresholdBytes = 16 * 1024;

  static Future<dynamic> _decodeJsonOffMainThread(String raw) {
    if (raw.length <= _isolateJsonThresholdBytes) {
      return Future.value(jsonDecode(raw));
    }
    return Isolate.run(() => jsonDecode(raw));
  }

  static Future<List<SportEvent>> _mergeApiAndEpgEventsOffMainThread({
    required List<SportEvent> apiEvents,
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    required DateTime nowUtc,
  }) {
    if (apiEvents.isEmpty || (channels.isEmpty && sportsEpgWindowMap.isEmpty)) {
      return Future.value(
        mergeApiAndEpgEvents(
          apiEvents: apiEvents,
          channels: channels,
          sportsEpgWindowMap: sportsEpgWindowMap,
          nowUtc: nowUtc,
        ),
      );
    }
    return Isolate.run(
      () => mergeApiAndEpgEvents(
        apiEvents: apiEvents,
        channels: channels,
        sportsEpgWindowMap: sportsEpgWindowMap,
        nowUtc: nowUtc,
      ),
    );
  }
  static String _decodeUtf8Body(http.Response resp) {
    try {
      return utf8.decode(resp.bodyBytes, allowMalformed: false);
    } on FormatException {
      return latin1.decode(resp.bodyBytes);
    }
  }

  static final RegExp _mojibakePatternRegex = RegExp(
    r'(?:[ÃÂ][\u0080-\u00BF]|â[\u0080-\u00BF]{2})',
  );
  static final RegExp _htmlEntityRegex = RegExp(
    r'&(?:#[xX]([0-9a-fA-F]+)|#(\d+)|([a-zA-Z]+));',
  );
  static const Map<String, String> _htmlNamedEntities = {
    'amp': '&',
    'apos': "'",
    'quot': '"',
    'nbsp': ' ',
    'lt': '<',
    'gt': '>',
    'ndash': '–',
    'mdash': '—',
    'middot': '·',
    'iquest': '¿',
    'iexcl': '¡',
    'aacute': 'á',
    'Aacute': 'Á',
    'agrave': 'à',
    'Agrave': 'À',
    'acirc': 'â',
    'Acirc': 'Â',
    'atilde': 'ã',
    'Atilde': 'Ã',
    'auml': 'ä',
    'Auml': 'Ä',
    'eacute': 'é',
    'Eacute': 'É',
    'egrave': 'è',
    'Egrave': 'È',
    'ecirc': 'ê',
    'Ecirc': 'Ê',
    'euml': 'ë',
    'Euml': 'Ë',
    'iacute': 'í',
    'Iacute': 'Í',
    'igrave': 'ì',
    'Igrave': 'Ì',
    'icirc': 'î',
    'Icirc': 'Î',
    'iuml': 'ï',
    'Iuml': 'Ï',
    'oacute': 'ó',
    'Oacute': 'Ó',
    'ograve': 'ò',
    'Ograve': 'Ò',
    'ocirc': 'ô',
    'Ocirc': 'Ô',
    'otilde': 'õ',
    'Otilde': 'Õ',
    'ouml': 'ö',
    'Ouml': 'Ö',
    'uacute': 'ú',
    'Uacute': 'Ú',
    'ugrave': 'ù',
    'Ugrave': 'Ù',
    'ucirc': 'û',
    'Ucirc': 'Û',
    'uuml': 'ü',
    'Uuml': 'Ü',
    'ntilde': 'ñ',
    'Ntilde': 'Ñ',
    'ccedil': 'ç',
    'Ccedil': 'Ç',
  };

  /// Safely repairs UTF-8-decoded-as-Latin-1 mojibake, decodes common HTML
  /// entities (named and numeric), and collapses stray whitespace without ever
  /// altering already-valid UTF-8 text.
  static String sanitizeDisplayText(String raw) {
    if (raw.isEmpty) return '';
    var text = raw;

    if (_mojibakePatternRegex.hasMatch(text)) {
      var allLatin1 = true;
      for (var i = 0; i < text.length; i++) {
        if (text.codeUnitAt(i) > 0xFF) {
          allLatin1 = false;
          break;
        }
      }
      if (allLatin1) {
        try {
          final repaired = utf8.decode(
            latin1.encode(text),
            allowMalformed: false,
          );
          if (repaired.isNotEmpty) {
            text = repaired;
          }
        } on FormatException {
          // Keep original text when bytes are not valid UTF-8.
        }
      }
    }

    if (text.contains('&')) {
      text = text.replaceAllMapped(_htmlEntityRegex, (match) {
        final hexStr = match.group(1);
        final decStr = match.group(2);
        if (hexStr != null || decStr != null) {
          final codePoint = hexStr != null
              ? int.tryParse(hexStr, radix: 16)
              : int.tryParse(decStr!);
          if (codePoint != null &&
              codePoint >= 0x09 &&
              codePoint <= 0x10FFFF &&
              !(codePoint >= 0xD800 && codePoint <= 0xDFFF)) {
            return codePoint == 0xA0 ? ' ' : String.fromCharCode(codePoint);
          }
          return match.group(0)!;
        }
        final name = match.group(3)!;
        final mapped = _htmlNamedEntities[name] ??
            _htmlNamedEntities[name.toLowerCase()];
        return mapped ?? match.group(0)!;
      });
    }

    return text
        .replaceAll('\u00A0', ' ')
        .replaceAll(_whitespaceRegex, ' ')
        .trim();
  }

  static final RegExp _acbTeamRefRegex = RegExp(r':teams:(\d+)$');
  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static final RegExp _hex6Regex = RegExp(r'^[0-9A-F]{6}$');
  static final RegExp _channelQualitySuffixRegex = RegExp(
    r'(?<![A-Za-zÀ-ÿ0-9])(4k|uhd|fhd|full\s*hd|hd|sd|hevc|h\.?265|h\.?264|1080p|1080i|720p|50fps|60fps|raw|vip|backup)(?![A-Za-zÀ-ÿ0-9])',
    caseSensitive: false,
  );
  static final RegExp _emptyBracketsRegex =
      RegExp(r'[\(\[\{][\s\|\-:/]*[\)\]\}]');
  static final RegExp _leadingSepRegex = RegExp(r'^[\|\-:\s]+');
  static final RegExp _trailingSepRegex = RegExp(r'[\|\-:\s]+$');
  static final RegExp _multiSpaceRegex = RegExp(r'\s{2,}');
  static final RegExp _previaWordRegex = RegExp(r'\bprevia\b');
  static final RegExp _padelWordRegex = RegExp(r'\bpadel\b');
  static final RegExp _nonAlphaNumSearchRegex = RegExp(r'[^a-z0-9]+');
  static final RegExp _seasonTagRegex =
      RegExp(r'\bT\d{2}/\d{2}\b', caseSensitive: false);
  static final RegExp _roundPrefixRegex = RegExp(
    r'^(?:jornada\s+\d+|j\.?\s*\d+|ronda\s+\d+|octavos|cuartos|semifinal(?:es)?|final|fase\s+de\s+grupos|liga\s+regular|previa)\s*:\s*',
    caseSensitive: false,
  );
  static final RegExp _slashSpaceRegex = RegExp(r'\s*/\s*');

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
      slug: 'soccer/uefa.europa',
      label: 'Europa League',
      sport: SportKind.football,
    ),
    EspnCompetitionConfig(
      slug: 'soccer/esp.copa_del_rey',
      label: 'Copa del Rey',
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
      slug: 'football/nfl',
      label: 'NFL',
      sport: SportKind.americanFootball,
    ),
    EspnCompetitionConfig(
      slug: 'racing/f1',
      label: 'Fórmula 1',
      sport: SportKind.motorsport,
    ),
    EspnCompetitionConfig(
      slug: 'tennis/atp',
      label: 'Tenis',
      sport: SportKind.tennis,
    ),
    EspnCompetitionConfig(
      slug: 'tennis/wta',
      label: 'WTA',
      sport: SportKind.tennis,
    ),
    EspnCompetitionConfig(
      slug: 'mma/ufc',
      label: 'UFC',
      sport: SportKind.other,
    ),
  ];

  static const Duration defaultCacheTtl = Duration(minutes: 6);
  static const Duration defaultDiskCacheMaxAge = Duration(minutes: 30);
  static const String diskCacheKey = 'kroma_sports_api_batch_v2';
  static const Duration defaultTimeout = Duration(seconds: 6);
  static const int httpConcurrency = 5;
  static String get sportsUserAgent =>
      '${AppConstants.appName}/${AppConstants.appVersion}';
  static Map<String, String> get sportsHeaders => {
        'User-Agent': sportsUserAgent,
      };

  final http.Client? httpClient;
  final Duration cacheTtl;
  final Duration timeout;
  final DateTime Function() _clock;
  final bool _enableDynamicLogoLookup;
  final bool enableDiskCache;

  _CachedApiBatch? _apiCache;
  Future<_CachedApiBatch>? _inFlightBatch;
  final Map<String, _CachedStandingsTable> _standingsCache = {};
  final Map<String, Future<_CachedStandingsTable?>> _inFlightStandings = {};
  final Map<String, ({int round, DateTime fetchedAtUtc})>
      _euroLeagueRsRoundCache = {};
  final LinkedHashMap<String, SportTeamBranding?> _dynamicLogoCache =
      LinkedHashMap<String, SportTeamBranding?>();
  final _HttpGate _httpGate = _HttpGate(httpConcurrency);

  static const Duration standingsCacheTtl = Duration(minutes: 30);

  /// Total primary schedule feeds queried in a single batch (ESPN leagues +
  /// official EuroLeague v2 + official Liga Endesa ACB + MotoGP PulseLive).
  static int get totalApiFeeds => competitions.length + 3;

  SportsEventsService({
    this.httpClient,
    this.cacheTtl = defaultCacheTtl,
    this.timeout = defaultTimeout,
    DateTime Function()? clock,
    bool? enableDynamicLogoLookup,
    this.enableDiskCache = true,
  })  : _clock = clock ?? (() => DateTime.now().toUtc()),
        _enableDynamicLogoLookup =
            enableDynamicLogoLookup ?? (httpClient == null);

  void clearCache() {
    _apiCache = null;
    _standingsCache.clear();
    _euroLeagueRsRoundCache.clear();
  }

  /// Lazily fetches standings/record/form context for a matchup [event],
  /// caching each competition's table in memory for 30 minutes so opening
  /// multiple matches in the same league only performs one lightweight request.
  /// Always merges with any inline record/form already present on [event].
  Future<SportEventMatchContext?> fetchMatchContext(SportEvent event) async {
    final baseline = event.inlineMatchContext;
    if (!event.hasMatchup) return baseline;

    final nowUtc = _clock().toUtc();
    _CachedStandingsTable? table;

    final slug = _resolveEspnSlugForEvent(event);
    final compNorm = normalizeSearchText(event.competition);
    if (slug != null && _supportsStandingsSlug(slug)) {
      table = await _getOrFetchStandings(
        cacheKey: 'espn:$slug',
        nowUtc: nowUtc,
        loader: () => _fetchEspnStandingsTable(slug, event.competition, nowUtc),
      );
    } else if (event.id.startsWith('euroleague_') ||
        compNorm.contains('euroliga')) {
      final seasonYear = nowUtc.month >= 7 ? nowUtc.year : nowUtc.year - 1;
      final seasonCode = 'E$seasonYear';
      table = await _getOrFetchStandings(
        cacheKey: 'euroleague:$seasonCode',
        nowUtc: nowUtc,
        loader: () => _fetchEuroLeagueStandingsTable(seasonCode, nowUtc),
      );
    } else if (event.id.startsWith('acb_') ||
        compNorm.contains('acb') ||
        compNorm.contains('liga endesa')) {
      table = await _getOrFetchStandings(
        cacheKey: 'acb:clasificacion',
        nowUtc: nowUtc,
        loader: () => _fetchAcbStandingsTable(nowUtc),
      );
    }

    if (table == null) return baseline;

    final homeStanding = _mergeStanding(
      fetched: table.lookup(teamId: event.homeTeamId, teamName: event.homeTeam),
      inlineRecord: event.homeRecord,
      inlineForm: event.homeForm,
    );
    final awayStanding = _mergeStanding(
      fetched: table.lookup(teamId: event.awayTeamId, teamName: event.awayTeam),
      inlineRecord: event.awayRecord,
      inlineForm: event.awayForm,
    );

    final merged = SportEventMatchContext(
      home: homeStanding,
      away: awayStanding,
    );
    return merged.hasAnyData ? merged : baseline;
  }

  static TeamStandingInfo? _mergeStanding({
    required TeamStandingInfo? fetched,
    required String? inlineRecord,
    required String? inlineForm,
  }) {
    if (fetched == null && inlineRecord == null && inlineForm == null) {
      return null;
    }
    final merged = TeamStandingInfo(
      rank: fetched?.rank,
      groupName: fetched?.groupName,
      record: (fetched?.record != null && fetched!.record!.isNotEmpty)
          ? fetched.record
          : inlineRecord,
      points: fetched?.points,
      form: (fetched?.form != null && fetched!.form!.isNotEmpty)
          ? fetched.form
          : inlineForm,
      statSummary: fetched?.statSummary,
    );
    return merged.hasAnyData ? merged : null;
  }

  static String? _resolveEspnSlugForEvent(SportEvent event) {
    final direct = event.espnSlug?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    for (final cfg in competitions) {
      if (event.id.startsWith('${cfg.slug}_')) return cfg.slug;
    }
    final normComp = normalizeSearchText(event.competition);
    for (final cfg in competitions) {
      if (normalizeSearchText(cfg.label) == normComp) return cfg.slug;
    }
    return null;
  }

  static bool _supportsStandingsSlug(String slug) {
    return slug.startsWith('soccer/') ||
        slug == 'basketball/nba' ||
        slug == 'football/nfl';
  }

  Future<_CachedStandingsTable?> _getOrFetchStandings({
    required String cacheKey,
    required DateTime nowUtc,
    required Future<_CachedStandingsTable?> Function() loader,
  }) {
    final cached = _standingsCache[cacheKey];
    if (cached != null &&
        nowUtc.difference(cached.fetchedAtUtc) < standingsCacheTtl) {
      return Future.value(cached);
    }
    final existing = _inFlightStandings[cacheKey];
    if (existing != null) return existing;

    final future = () async {
      try {
        final result = await loader();
        if (result != null) {
          _standingsCache[cacheKey] = result;
        }
        return result;
      } finally {
        _inFlightStandings.remove(cacheKey);
      }
    }();
    _inFlightStandings[cacheKey] = future;
    return future;
  }

  Future<_CachedStandingsTable?> _fetchEspnStandingsTable(
    String slug,
    String competitionLabel,
    DateTime nowUtc,
  ) async {
    final client = httpClient ?? _sharedClient;
    final uri = Uri.parse(
      'https://site.api.espn.com/apis/v2/sports/$slug/standings',
    );
    try {
      final resp = await _gatedGet(
        client,
        uri,
        headers: sportsHeaders,
        requestTimeout: const Duration(seconds: 5),
      );
      if (resp.statusCode != 200) return null;
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic>) return null;
      final parsed = parseEspnStandingsJson(
        decoded,
        fallbackGroupName: competitionLabel,
      );
      if (parsed.byTeamId.isEmpty && parsed.byCanonicalName.isEmpty) {
        return null;
      }
      return _CachedStandingsTable(
        byTeamId: parsed.byTeamId,
        byCanonicalName: parsed.byCanonicalName,
        fetchedAtUtc: nowUtc,
      );
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_events_service.dart: standings fetch failed',
        e,
        st,
      );
      return null;
    }
  }

  /// Parses an ESPN `v2/sports/{slug}/standings` JSON tree (flat league tables
  /// like LaLiga/Premier/Champions as well as conference/division trees like
  /// NFL and NBA) into lookup maps keyed by ESPN team ID and canonical name.
  static ({
    Map<String, TeamStandingInfo> byTeamId,
    Map<String, TeamStandingInfo> byCanonicalName,
  }) parseEspnStandingsJson(
    Map<String, dynamic> payload, {
    required String fallbackGroupName,
  }) {
    final byId = <String, TeamStandingInfo>{};
    final byName = <String, TeamStandingInfo>{};

    void visitGroup(Map<String, dynamic> node, String? inheritedGroup) {
      final rawName = sanitizeDisplayText(
        (node['shortName'] as String?) ??
            (node['abbreviation'] as String?) ??
            (node['name'] as String?) ??
            '',
      );
      final groupLabel =
          rawName.isNotEmpty ? rawName : (inheritedGroup ?? fallbackGroupName);

      final standings = node['standings'];
      if (standings is Map<String, dynamic>) {
        final entries = standings['entries'];
        if (entries is List && entries.isNotEmpty) {
          for (var idx = 0; idx < entries.length; idx++) {
            final entry = entries[idx];
            if (entry is! Map<String, dynamic>) continue;
            final team = entry['team'] as Map<String, dynamic>?;
            if (team == null) continue;

            final teamId = team['id']?.toString().trim();
            final displayName = sanitizeDisplayText(
              (team['displayName'] as String?) ??
                  (team['shortDisplayName'] as String?) ??
                  (team['name'] as String?) ??
                  '',
            );
            final shortName = sanitizeDisplayText(
              (team['shortDisplayName'] as String?) ?? '',
            );

            final statsList = entry['stats'];
            final statsByName = <String, Map<String, dynamic>>{};
            if (statsList is List) {
              for (final s in statsList) {
                if (s is! Map<String, dynamic>) continue;
                final sName = (s['name'] as String? ?? '').toLowerCase();
                final sType = (s['type'] as String? ?? '').toLowerCase();
                if (sName.isNotEmpty) statsByName[sName] = s;
                if (sType.isNotEmpty) statsByName.putIfAbsent(sType, () => s);
              }
            }

            int? readIntStat(List<String> keys) {
              for (final k in keys) {
                final m = statsByName[k];
                if (m == null) continue;
                final v = m['value'];
                if (v is num) return v.round();
                final dv = (m['displayValue'] as String?)?.trim();
                if (dv != null) {
                  final parsed = int.tryParse(dv);
                  if (parsed != null) return parsed;
                }
              }
              return null;
            }

            String? readDisplayStat(List<String> keys) {
              for (final k in keys) {
                final m = statsByName[k];
                if (m == null) continue;
                final dv = (m['displayValue'] as String?)?.trim();
                if (dv != null && dv.isNotEmpty) return dv;
              }
              return null;
            }

            final rank = readIntStat(const [
                  'rank',
                  'playoffseed',
                  'seed',
                  'leaguerank',
                ]) ??
                (idx + 1);
            final points = readIntStat(const ['points']);
            final wins = readIntStat(const ['wins']);
            final losses = readIntStat(const ['losses']);
            final ties = readIntStat(const ['ties']);
            final overallRecord = readDisplayStat(const ['overall', 'total']);

            String? record;
            if (overallRecord != null && overallRecord.isNotEmpty) {
              record = overallRecord;
            } else if (wins != null && losses != null) {
              record = (ties != null && ties > 0)
                  ? '$wins-$losses-$ties'
                  : '$wins-$losses';
            }

            final goalDiff = readDisplayStat(
              const ['pointdifferential', 'differential', 'pointsforagainst'],
            );
            final info = TeamStandingInfo(
              rank: rank,
              groupName: _compactStandingGroupLabel(
                groupLabel,
                fallbackGroupName,
              ),
              record: record,
              points: points,
              statSummary: goalDiff,
            );

            if (teamId != null && teamId.isNotEmpty) {
              byId.putIfAbsent(teamId, () => info);
            }
            if (displayName.isNotEmpty) {
              final canon = canonicalTeamName(displayName);
              if (canon.isNotEmpty) byName.putIfAbsent(canon, () => info);
            }
            if (shortName.isNotEmpty) {
              final canonShort = canonicalTeamName(shortName);
              if (canonShort.isNotEmpty) {
                byName.putIfAbsent(canonShort, () => info);
              }
            }
          }
        }
      }

      final children = node['children'];
      if (children is List) {
        for (final child in children) {
          if (child is Map<String, dynamic>) {
            visitGroup(child, groupLabel);
          }
        }
      }
    }

    visitGroup(payload, fallbackGroupName);
    return (byTeamId: byId, byCanonicalName: byName);
  }

  static String _compactStandingGroupLabel(
    String rawGroup,
    String fallback,
  ) {
    final clean = rawGroup.trim();
    if (clean.isEmpty) return fallback;
    final norm = normalizeSearchText(clean);
    if (norm.contains('american football conference')) return 'AFC';
    if (norm.contains('national football conference')) return 'NFC';
    if (norm == 'eastern conference') return 'Este';
    if (norm == 'western conference') return 'Oeste';
    if (norm.contains('spanish laliga') || norm == 'primera division') {
      return 'LaLiga';
    }
    if (norm.contains('english premier league')) return 'Premier';
    if (norm.contains('italian serie a')) return 'Serie A';
    if (norm.contains('german bundesliga')) return 'Bundesliga';
    if (norm.contains('uefa champions')) return 'Champions';
    if (norm.contains('uefa europa')) return 'Europa League';
    return clean;
  }

  static String? _formatSignedDiff(Object? raw) {
    if (raw == null) return null;
    if (raw is num) {
      final n = raw.round();
      return n > 0 ? '+$n' : '$n';
    }
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final parsed = num.tryParse(s);
    if (parsed != null) {
      final n = parsed.round();
      return n > 0 ? '+$n' : '$n';
    }
    return s;
  }

  Future<({List<int> activeRounds, int? latestRsRound})?>
      _fetchEuroLeagueRounds(
    http.Client client,
    String seasonCode,
    DateTime nowUtc,
  ) async {
    final uri = Uri.parse(
      'https://api-live.euroleague.net/v2/competitions/E/seasons/$seasonCode/rounds?limit=60',
    );
    try {
      final resp = await _gatedGet(
        client,
        uri,
        headers: sportsHeaders,
        requestTimeout: const Duration(seconds: 5),
      );
      if (resp.statusCode != 200) return null;
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic> || decoded['data'] is! List) {
        return null;
      }
      final parsed = parseEuroLeagueRoundsJson(decoded, nowUtc: nowUtc);
      if (parsed.latestRsRound != null) {
        _euroLeagueRsRoundCache[seasonCode] = (
          round: parsed.latestRsRound!,
          fetchedAtUtc: nowUtc,
        );
      }
      return parsed;
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_events_service.dart: euroleague rounds fetch failed',
        e,
        st,
      );
      return null;
    }
  }

  /// Parses EuroLeague v2 `rounds` response to discover active rounds covering
  /// `[nowUtc - 2d, nowUtc + 8d]` and the latest started Regular Season (`RS`)
  /// round for standings queries.
  static ({List<int> activeRounds, int? latestRsRound})
      parseEuroLeagueRoundsJson(
    Map<String, dynamic> payload, {
    required DateTime nowUtc,
  }) {
    final rawData = payload['data'];
    if (rawData is! List) {
      return (activeRounds: const <int>[], latestRsRound: null);
    }

    final windowStart = nowUtc.subtract(const Duration(days: 2));
    final windowEnd = nowUtc.add(const Duration(days: 8));
    final rsCutoff = nowUtc.add(const Duration(days: 1));

    final activeSet = <int>{};
    int? maxStartedRs;
    int? minRs;

    for (final raw in rawData) {
      if (raw is! Map<String, dynamic>) continue;
      final rawRound = raw['round'] ?? raw['roundNumber'];
      final roundNum = rawRound is num
          ? rawRound.toInt()
          : (rawRound is String ? int.tryParse(rawRound.trim()) : null);
      if (roundNum == null || roundNum <= 0) continue;

      final minDate = DateTime.tryParse(
        (raw['minGameStartDate'] as String?)?.trim() ?? '',
      )?.toUtc();
      final maxDate = DateTime.tryParse(
        (raw['maxGameStartDate'] as String?)?.trim() ?? '',
      )?.toUtc();

      if (minDate != null) {
        final effectiveMax = maxDate ?? minDate.add(const Duration(days: 4));
        if (!effectiveMax.isBefore(windowStart) && !minDate.isAfter(windowEnd)) {
          activeSet.add(roundNum);
        }
      }

      final phase = (raw['phaseTypeCode'] as String? ?? '').trim().toUpperCase();
      if (phase == 'RS') {
        if (minRs == null || roundNum < minRs) {
          minRs = roundNum;
        }
        if (minDate != null && !minDate.isAfter(rsCutoff)) {
          if (maxStartedRs == null || roundNum > maxStartedRs) {
            maxStartedRs = roundNum;
          }
        }
      }
    }

    final activeRounds = activeSet.toList()..sort();
    return (
      activeRounds: activeRounds,
      latestRsRound: maxStartedRs ?? minRs,
    );
  }

  Future<int?> _resolveEuroLeagueStandingsRound(
    http.Client client,
    String seasonCode,
    DateTime nowUtc,
  ) async {
    final cached = _euroLeagueRsRoundCache[seasonCode];
    if (cached != null &&
        nowUtc.difference(cached.fetchedAtUtc) < standingsCacheTtl) {
      return cached.round;
    }
    final rounds = await _fetchEuroLeagueRounds(client, seasonCode, nowUtc);
    return rounds?.latestRsRound;
  }

  Future<_CachedStandingsTable?> _fetchEuroLeagueStandingsTable(
    String seasonCode,
    DateTime nowUtc,
  ) async {
    final client = httpClient ?? _sharedClient;
    final roundNumber = await _resolveEuroLeagueStandingsRound(
      client,
      seasonCode,
      nowUtc,
    );
    if (roundNumber == null) return null;

    final uris = [
      Uri.parse(
        'https://api-live.euroleague.net/v3/competitions/E/seasons/$seasonCode/rounds/$roundNumber/basicstandings',
      ),
      Uri.parse(
        'https://api-live.euroleague.net/v2/competitions/E/seasons/$seasonCode/rounds/$roundNumber/standings',
      ),
    ];

    for (final uri in uris) {
      try {
        final resp = await _gatedGet(
          client,
          uri,
          headers: sportsHeaders,
          requestTimeout: const Duration(seconds: 5),
        );
        if (resp.statusCode != 200) continue;
        final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
        if (decoded == null) continue;
        final parsed = parseEuroLeagueStandingsJson(decoded);
        if (parsed.byTeamId.isEmpty && parsed.byCanonicalName.isEmpty) {
          continue;
        }
        return _CachedStandingsTable(
          byTeamId: parsed.byTeamId,
          byCanonicalName: parsed.byCanonicalName,
          fetchedAtUtc: nowUtc,
        );
      } catch (e, st) {
        AppLog.swallowed(
          'lib/data/services/sports_events_service.dart: euroleague standings fetch failed',
          e,
          st,
        );
      }
    }
    return null;
  }

  /// Parses EuroLeague v3 `basicstandings` and v2 `standings` JSON into
  /// team-ID and canonical-name keyed standings maps.
  static ({
    Map<String, TeamStandingInfo> byTeamId,
    Map<String, TeamStandingInfo> byCanonicalName,
  }) parseEuroLeagueStandingsJson(Object payload) {
    final byId = <String, TeamStandingInfo>{};
    final byName = <String, TeamStandingInfo>{};

    void recordEntry(Map<String, dynamic> item, int fallbackIndex) {
      final club = (item['club'] as Map<String, dynamic>?) ?? item;
      final stats = (item['data'] is Map<String, dynamic>)
          ? (item['data'] as Map<String, dynamic>)
          : item;

      final posRaw =
          stats['position'] ?? stats['rank'] ?? item['position'] ?? item['rank'];
      final rank = posRaw is num ? posRaw.toInt() : (fallbackIndex + 1);

      final winsRaw =
          stats['gamesWon'] ?? stats['wins'] ?? item['gamesWon'] ?? item['wins'];
      final lossesRaw = stats['gamesLost'] ??
          stats['losses'] ??
          item['gamesLost'] ??
          item['losses'];
      final record = (winsRaw is num && lossesRaw is num)
          ? '${winsRaw.toInt()}-${lossesRaw.toInt()}'
          : null;

      final last5Raw = stats['last5Form'] ?? item['last5Form'];
      String? form;
      if (last5Raw is List) {
        final joined = last5Raw.map((e) => e.toString().trim()).join();
        if (joined.isNotEmpty) form = joined;
      } else if (last5Raw is String && last5Raw.trim().isNotEmpty) {
        form = last5Raw.trim();
      }

      final diffRaw = stats['pointsDifference'] ?? item['pointsDifference'];
      final diffLabel = _formatSignedDiff(diffRaw);

      final info = TeamStandingInfo(
        rank: rank,
        groupName: 'Euroliga',
        record: record,
        form: form,
        statSummary: diffLabel,
      );

      final code = (club['code'] as String?)?.trim().toUpperCase();
      final tvCode = (club['tvCode'] as String?)?.trim().toUpperCase();
      if (code != null && code.isNotEmpty) {
        byId.putIfAbsent(code, () => info);
      }
      if (tvCode != null && tvCode.isNotEmpty) {
        byId.putIfAbsent(tvCode, () => info);
      }

      final candidateNames = [
        club['name'],
        club['abbreviatedName'],
        club['editorialName'],
      ];
      for (final rawName in candidateNames) {
        if (rawName is! String) continue;
        final clean = sanitizeDisplayText(rawName);
        if (clean.isEmpty) continue;
        final canon = canonicalTeamName(clean);
        if (canon.isNotEmpty) {
          byName.putIfAbsent(canon, () => info);
        }
      }
    }

    void visitGroupsOrEntries(Object? rawList) {
      if (rawList is! List) return;
      for (var i = 0; i < rawList.length; i++) {
        final item = rawList[i];
        if (item is! Map<String, dynamic>) continue;
        final nestedStandings = item['standings'];
        if (nestedStandings is List) {
          for (var j = 0; j < nestedStandings.length; j++) {
            final row = nestedStandings[j];
            if (row is Map<String, dynamic>) {
              recordEntry(row, j);
            }
          }
        } else {
          recordEntry(item, i);
        }
      }
    }

    if (payload is List) {
      visitGroupsOrEntries(payload);
    } else if (payload is Map<String, dynamic>) {
      final rawList = payload['teams'] ??
          payload['standings'] ??
          payload['groups'] ??
          payload['data'];
      visitGroupsOrEntries(rawList);
    }

    return (byTeamId: byId, byCanonicalName: byName);
  }

  Future<_CachedStandingsTable?> _fetchAcbStandingsTable(
    DateTime nowUtc,
  ) async {
    final client = httpClient ?? _sharedClient;
    final uri = Uri.parse('https://acb.com/es/liga/clasificacion');
    try {
      final resp = await _gatedGet(
        client,
        uri,
        headers: {
          ...sportsHeaders,
          'RSC': '1',
        },
        requestTimeout: const Duration(seconds: 5),
      );
      if (resp.statusCode != 200) return null;
      final body = _decodeUtf8Body(resp);
      final parsed = body.length > _isolateJsonThresholdBytes
          ? await Isolate.run(() => parseAcbStandingsRsc(body))
          : parseAcbStandingsRsc(body);
      if (parsed.byTeamId.isEmpty && parsed.byCanonicalName.isEmpty) {
        return null;
      }
      return _CachedStandingsTable(
        byTeamId: parsed.byTeamId,
        byCanonicalName: parsed.byCanonicalName,
        fetchedAtUtc: nowUtc,
      );
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_events_service.dart: acb standings fetch failed',
        e,
        st,
      );
      return null;
    }
  }

  /// Safely resolves Next.js RSC path pointers like `"$45:props:data:..."`
  /// against a decoded RSC row tree with cycle/depth protection.
  static Object? _resolveRscValue(
    Object? value, {
    required String rowId,
    required Object? root,
    int depth = 0,
  }) {
    if (depth > 12 || value is! String) return value;
    final prefix = '\$$rowId:';
    if (!value.startsWith(prefix)) return value;
    final path = value.substring(prefix.length);
    if (path.isEmpty) return root;

    final segments = path.split(':');
    Object? current = root;
    for (final seg in segments) {
      if (current is String && current.startsWith(prefix)) {
        current = _resolveRscValue(
          current,
          rowId: rowId,
          root: root,
          depth: depth + 1,
        );
      }
      if (current is List) {
        if (seg == 'props' && current.length >= 4 && current[0] == r'$') {
          current = current[3];
        } else if (seg == 'children' &&
            current.length >= 4 &&
            current[0] == r'$' &&
            current[3] is Map<String, dynamic>) {
          current = (current[3] as Map<String, dynamic>)['children'];
        } else {
          final idx = int.tryParse(seg);
          if (idx == null || idx < 0 || idx >= current.length) return null;
          current = current[idx];
        }
      } else if (current is Map) {
        if (!current.containsKey(seg)) return null;
        current = current[seg];
      } else {
        return null;
      }
    }

    if (current is String && current.startsWith(prefix)) {
      return _resolveRscValue(
        current,
        rowId: rowId,
        root: root,
        depth: depth + 1,
      );
    }
    return current;
  }

  static List<dynamic>? _findAcbStandingsList(
    Object? node, {
    required Object? Function(Object? v) resolve,
    int depth = 0,
  }) {
    if (depth > 12 || node == null) return null;
    final resolved = resolve(node);
    if (resolved is Map<String, dynamic>) {
      final candidate = resolve(resolved['standings']);
      if (candidate is List && candidate.isNotEmpty) {
        final first = resolve(candidate.first);
        if (first is Map<String, dynamic> &&
            (first.containsKey('wins') || first.containsKey('matchesPlayed'))) {
          return candidate;
        }
      }
      for (final value in resolved.values) {
        final found = _findAcbStandingsList(
          value,
          resolve: resolve,
          depth: depth + 1,
        );
        if (found != null) return found;
      }
    } else if (resolved is List) {
      if (resolved.isNotEmpty) {
        final first = resolve(resolved.first);
        if (first is Map<String, dynamic> &&
            first.containsKey('wins') &&
            first.containsKey('matchesPlayed')) {
          return resolved;
        }
      }
      for (final item in resolved) {
        final found = _findAcbStandingsList(
          item,
          resolve: resolve,
          depth: depth + 1,
        );
        if (found != null) return found;
      }
    }
    return null;
  }

  /// Parses the official `acb.com/es/liga/clasificacion` Next.js RSC stream
  /// into team-ID and canonical-name keyed standings maps, computing each
  /// team's point differential (`plusMinus`) and last-5 form from finalized
  /// round results.
  static ({
    Map<String, TeamStandingInfo> byTeamId,
    Map<String, TeamStandingInfo> byCanonicalName,
  }) parseAcbStandingsRsc(String rscBody) {
    final byId = <String, TeamStandingInfo>{};
    final byName = <String, TeamStandingInfo>{};
    if (rscBody.isEmpty) {
      return (byTeamId: byId, byCanonicalName: byName);
    }

    String? rowId;
    Object? decodedRoot;
    List<dynamic>? standingsList;

    for (final line in rscBody.split('\n')) {
      if (!line.contains('"matchesPlayed"') || !line.contains('"wins"')) {
        continue;
      }
      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0 || colonIdx >= line.length - 1) continue;
      final candidateRowId = line.substring(0, colonIdx).trim();
      if (candidateRowId.isEmpty) continue;
      try {
        final decoded = jsonDecode(line.substring(colonIdx + 1));
        final found = _findAcbStandingsList(
          decoded,
          resolve: (v) => _resolveRscValue(
            v,
            rowId: candidateRowId,
            root: decoded,
          ),
        );
        if (found != null) {
          rowId = candidateRowId;
          decodedRoot = decoded;
          standingsList = found;
          break;
        }
      } catch (e, st) {
        AppLog.swallowed(
          'lib/data/services/sports_events_service.dart: acb standings line decode failed',
          e,
          st,
        );
      }
    }

    if (rowId == null || standingsList == null) {
      return (byTeamId: byId, byCanonicalName: byName);
    }

    Object? resolve(Object? v) =>
        _resolveRscValue(v, rowId: rowId!, root: decodedRoot);

    num? parseNum(Object? raw) {
      if (raw is num) return raw;
      if (raw is String) return num.tryParse(raw.trim());
      return null;
    }

    for (var i = 0; i < standingsList.length; i++) {
      final entry = resolve(standingsList[i]);
      if (entry is! Map<String, dynamic>) continue;
      final team = resolve(entry['team']);
      if (team is! Map<String, dynamic>) continue;

      final teamId = team['id']?.toString().trim();
      final fullName = sanitizeDisplayText((team['fullName'] as String?) ?? '');
      final shortName =
          sanitizeDisplayText((team['shortName'] as String?) ?? '');

      final posRaw = parseNum(entry['position']);
      final rank = posRaw != null ? posRaw.toInt() : (i + 1);
      final winsRaw = parseNum(entry['wins']);
      final lossesRaw = parseNum(entry['losses']);
      final record = (winsRaw != null && lossesRaw != null)
          ? '${winsRaw.toInt()}-${lossesRaw.toInt()}'
          : null;
      final diffLabel = _formatSignedDiff(entry['plusMinus']);

      // Compute last 5 matches form from finalized rounds ordered by roundNumber.
      String? form;
      final rawRounds = resolve(entry['rounds']);
      if (rawRounds is List && teamId != null && teamId.isNotEmpty) {
        final finalized = <({int roundNumber, String result})>[];
        for (var rIdx = 0; rIdx < rawRounds.length; rIdx++) {
          final roundItem = resolve(rawRounds[rIdx]);
          if (roundItem is! Map<String, dynamic>) continue;
          final matchData = resolve(roundItem['matchData']);
          if (matchData is! Map<String, dynamic>) continue;
          final matchStatus =
              (matchData['matchStatus'] as String? ?? '').trim().toUpperCase();
          if (matchStatus != 'FINALIZED') continue;

          final homeTeam = resolve(matchData['homeTeam']);
          final awayTeam = resolve(matchData['awayTeam']);
          final homeId = homeTeam is Map<String, dynamic>
              ? homeTeam['id']?.toString().trim()
              : null;
          final awayId = awayTeam is Map<String, dynamic>
              ? awayTeam['id']?.toString().trim()
              : null;
          final homeScore = parseNum(
            matchData['homeScore'] ?? matchData['homeTeamScore'],
          );
          final awayScore = parseNum(
            matchData['awayScore'] ?? matchData['awayTeamScore'],
          );
          if (homeScore == null || awayScore == null) continue;

          String? token;
          if (homeId == teamId) {
            token = homeScore > awayScore
                ? 'W'
                : (homeScore < awayScore ? 'L' : 'D');
          } else if (awayId == teamId) {
            token = awayScore > homeScore
                ? 'W'
                : (awayScore < homeScore ? 'L' : 'D');
          }
          if (token == null) continue;

          final roundData = resolve(roundItem['roundData']);
          final roundNum = roundData is Map<String, dynamic>
              ? (parseNum(roundData['roundNumber'])?.toInt() ?? rIdx)
              : rIdx;
          finalized.add((roundNumber: roundNum, result: token));
        }

        if (finalized.isNotEmpty) {
          finalized.sort((a, b) => a.roundNumber.compareTo(b.roundNumber));
          final recent = finalized.length > 5
              ? finalized.sublist(finalized.length - 5)
              : finalized;
          form = recent.map((e) => e.result).join();
        }
      }

      final info = TeamStandingInfo(
        rank: rank,
        groupName: 'Liga Endesa ACB',
        record: record,
        form: form,
        statSummary: diffLabel,
      );

      if (teamId != null && teamId.isNotEmpty) {
        byId.putIfAbsent(teamId, () => info);
      }
      if (fullName.isNotEmpty) {
        final canonFull = canonicalTeamName(fullName);
        if (canonFull.isNotEmpty) {
          byName.putIfAbsent(canonFull, () => info);
        }
      }
      if (shortName.isNotEmpty) {
        final canonShort = canonicalTeamName(shortName);
        if (canonShort.isNotEmpty) {
          byName.putIfAbsent(canonShort, () => info);
        }
      }
    }

    return (byTeamId: byId, byCanonicalName: byName);
  }

  /// Reads the latest persisted API batch (stale-while-revalidate) and merges
  /// it immediately against the user's local EPG so Home & Sports render in
  /// <100 ms while a fresh network refresh runs in the background.
  Future<SportsScheduleSnapshot?> loadCachedEvents({
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    Duration maxAge = defaultDiskCacheMaxAge,
  }) async {
    final nowUtc = _clock().toUtc();
    var batch = _apiCache;
    if (batch == null && enableDiskCache) {
      batch = await _readApiBatchFromDisk(nowUtc, maxAge: maxAge);
      if (batch != null) {
        _apiCache = batch;
      }
    }
    if (batch == null ||
        !batch.anySucceeded ||
        batch.events.isEmpty ||
        nowUtc.difference(batch.fetchedAtUtc) > maxAge) {
      return null;
    }

    final refreshedStatusEvents = _refreshCachedEventStatuses(
      batch.events,
      nowUtc: nowUtc,
    );
    if (refreshedStatusEvents.isEmpty) return null;

    var events = await _mergeApiAndEpgEventsOffMainThread(
      apiEvents: refreshedStatusEvents,
      channels: channels,
      sportsEpgWindowMap: sportsEpgWindowMap,
      nowUtc: nowUtc,
    );
    events = applyCachedLogos(events);

    return SportsScheduleSnapshot(
      events: events,
      fetchedAtUtc: batch.fetchedAtUtc,
      apiAvailable: true,
    );
  }

  static List<SportEvent> _refreshCachedEventStatuses(
    List<SportEvent> events, {
    required DateTime nowUtc,
  }) {
    const maxFinishedAge = Duration(hours: 6);
    final out = <SportEvent>[];
    for (final ev in events) {
      final effectiveEnd =
          ev.endTimeUtc ?? ev.startTimeUtc.add(const Duration(hours: 2, minutes: 30));
      var status = ev.status;
      var statusDetail = ev.statusDetail;
      if (status == SportEventStatus.upcoming &&
          !nowUtc.isBefore(ev.startTimeUtc)) {
        if (nowUtc.isAfter(effectiveEnd)) {
          status = SportEventStatus.finished;
          statusDetail = 'Final';
        } else {
          status = SportEventStatus.live;
          statusDetail = statusDetail ?? 'En directo';
        }
      } else if (status == SportEventStatus.live &&
          nowUtc.isAfter(effectiveEnd.add(const Duration(minutes: 45)))) {
        status = SportEventStatus.finished;
        statusDetail = 'Final';
      }
      if (status == SportEventStatus.finished &&
          nowUtc.difference(ev.startTimeUtc) > maxFinishedAge) {
        continue;
      }
      out.add(
        status == ev.status && statusDetail == ev.statusDetail
            ? ev
            : ev.copyWith(status: status, statusDetail: statusDetail),
      );
    }
    return out;
  }

  Future<_CachedApiBatch?> _readApiBatchFromDisk(
    DateTime nowUtc, {
    required Duration maxAge,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(diskCacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = await _decodeJsonOffMainThread(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final fetchedMs = decoded['fetchedAtUtcMs'] as int?;
      final rawEvents = decoded['events'];
      if (fetchedMs == null || rawEvents is! List) return null;
      final fetchedAt =
          DateTime.fromMillisecondsSinceEpoch(fetchedMs, isUtc: true);
      if (nowUtc.difference(fetchedAt) > maxAge) return null;

      final events = <SportEvent>[];
      for (final item in rawEvents) {
        if (item is Map<String, dynamic>) {
          final parsed = SportEvent.fromCacheJson(item);
          if (parsed != null) events.add(parsed);
        }
      }
      if (events.isEmpty) return null;
      return _CachedApiBatch(
        events: events,
        fetchedAtUtc: fetchedAt,
        anySucceeded: true,
      );
    } on MissingPluginException {
      return null;
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_events_service.dart: disk cache read skipped',
        e,
        st,
      );
      return null;
    }
  }

  Future<void> _saveApiBatchToDisk(_CachedApiBatch batch) async {
    if (!enableDiskCache || !batch.anySucceeded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode({
        'fetchedAtUtcMs': batch.fetchedAtUtc.millisecondsSinceEpoch,
        'events': [for (final e in batch.events) e.toCacheJson()],
      });
      await prefs.setString(diskCacheKey, payload);
    } on MissingPluginException {
      // SharedPreferences plugin unavailable in pure unit-test environments.
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_events_service.dart: disk cache write skipped',
        e,
        st,
      );
    }
  }

  void _storeDynamicLogo(String key, SportTeamBranding? branding) {
    _dynamicLogoCache.remove(key);
    _dynamicLogoCache[key] = branding;
    while (_dynamicLogoCache.length > _maxDynamicLogoCacheEntries) {
      _dynamicLogoCache.remove(_dynamicLogoCache.keys.first);
    }
  }

  Future<http.Response> _gatedGet(
    http.Client client,
    Uri uri, {
    required Map<String, String> headers,
    Duration? requestTimeout,
  }) {
    return _httpGate.run(
      () => client.get(uri, headers: headers).timeout(requestTimeout ?? timeout),
    );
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

    var events = await _mergeApiAndEpgEventsOffMainThread(
      apiEvents: apiBatch.events,
      channels: channels,
      sportsEpgWindowMap: sportsEpgWindowMap,
      nowUtc: nowUtc,
    );

    // Apply any logos already resolved in this process, but never block the
    // Sports tab on TheSportsDB lookups (those can take many seconds).
    events = applyCachedLogos(events);

    return SportsScheduleSnapshot(
      events: events,
      fetchedAtUtc: nowUtc,
      apiAvailable: apiBatch.anySucceeded,
    );
  }

  /// Lightweight live-score refresh: re-fetches only the feeds that currently
  /// have live or imminent (starting within 15 min) events when a cached API
  /// batch exists, falling back to a full batch refresh otherwise. Returns
  /// `null` if no feed succeeds so callers keep existing UI state intact.
  Future<SportsScheduleSnapshot?> refreshLiveEvents({
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    List<SportEvent>? currentEvents,
  }) async {
    final nowUtc = _clock().toUtc();
    final cached = _apiCache;
    final sourceEvents = cached?.events ?? currentEvents ?? const <SportEvent>[];

    if (cached == null || sourceEvents.isEmpty) {
      final batch = await _fetchEspnBatch(nowUtc, forceRefresh: true);
      if (!batch.anySucceeded) return null;
      var events = await _mergeApiAndEpgEventsOffMainThread(
        apiEvents: batch.events,
        channels: channels,
        sportsEpgWindowMap: sportsEpgWindowMap,
        nowUtc: nowUtc,
      );
      events = applyCachedLogos(events);
      return SportsScheduleSnapshot(
        events: events,
        fetchedAtUtc: nowUtc,
        apiAvailable: true,
      );
    }

    final imminentCutoff = nowUtc.add(const Duration(minutes: 15));
    var refreshEuroLeague = false;
    var refreshAcb = false;
    var refreshMotoGp = false;
    final activeEspnSlugs = <String>{};

    for (final ev in sourceEvents) {
      final isActiveOrImminent = ev.isLive ||
          (ev.isUpcoming && !ev.startTimeUtc.isAfter(imminentCutoff));
      if (!isActiveOrImminent) continue;
      final compNorm = normalizeSearchText(ev.competition);
      if (ev.id.startsWith('euroleague_') || compNorm.contains('euroliga')) {
        refreshEuroLeague = true;
      } else if (ev.id.startsWith('acb_') ||
          compNorm.contains('acb') ||
          compNorm.contains('liga endesa')) {
        refreshAcb = true;
      } else if (ev.id.startsWith('motogp_') || compNorm.contains('motogp')) {
        refreshMotoGp = true;
      } else {
        final slug = _resolveEspnSlugForEvent(ev);
        if (slug != null) activeEspnSlugs.add(slug);
      }
    }

    final client = httpClient ?? _sharedClient;
    final tasks = <Future<({List<SportEvent> events, bool ok})> Function()>[
      if (refreshEuroLeague) () => _fetchEuroLeagueGames(client, nowUtc),
      if (refreshAcb) () => _fetchAcbGames(client, nowUtc),
      if (refreshMotoGp) () => _fetchMotoGpEvents(client, nowUtc),
      for (final cfg in competitions)
        if (activeEspnSlugs.contains(cfg.slug))
          () => _fetchSingleCompetition(client, cfg, nowUtc),
    ];

    if (tasks.isEmpty) return null;

    final results = await _mapPool(tasks, httpConcurrency);
    var anyOk = false;
    final mergedById = <String, SportEvent>{
      for (final e in cached.events) e.id: e,
    };
    for (final res in results) {
      if (!res.ok) continue;
      anyOk = true;
      for (final ev in res.events) {
        mergedById[ev.id] = ev;
      }
    }
    if (!anyOk) return null;

    final updatedApiEvents = _refreshCachedEventStatuses(
      mergedById.values.toList(growable: false),
      nowUtc: nowUtc,
    );
    final nextBatch = _CachedApiBatch(
      events: updatedApiEvents,
      fetchedAtUtc: nowUtc,
      anySucceeded: true,
    );
    _apiCache = nextBatch;
    unawaited(_saveApiBatchToDisk(nextBatch));

    var events = await _mergeApiAndEpgEventsOffMainThread(
      apiEvents: updatedApiEvents,
      channels: channels,
      sportsEpgWindowMap: sportsEpgWindowMap,
      nowUtc: nowUtc,
    );
    events = applyCachedLogos(events);

    return SportsScheduleSnapshot(
      events: events,
      fetchedAtUtc: nowUtc,
      apiAvailable: true,
    );
  }

  bool get dynamicLogoLookupEnabled => _enableDynamicLogoLookup;

  List<SportEvent> applyCachedLogos(List<SportEvent> events) {
    return events.map((ev) {
      if (!ev.hasMatchup) return ev;
      SportTeamBranding? homeFound;
      SportTeamBranding? awayFound;
      if (ev.homeLogoUrl == null && ev.homeTeam != null) {
        homeFound =
            _dynamicLogoCache['${ev.sport.name}|${canonicalTeamName(ev.homeTeam!)}'];
      }
      if (ev.awayLogoUrl == null && ev.awayTeam != null) {
        awayFound =
            _dynamicLogoCache['${ev.sport.name}|${canonicalTeamName(ev.awayTeam!)}'];
      }
      if (homeFound == null && awayFound == null) return ev;
      return ev.copyWith(
        homeLogoUrl: homeFound?.logoUrl,
        homeColorHex: ev.homeColorHex ?? homeFound?.colorHex,
        awayLogoUrl: awayFound?.logoUrl,
        awayColorHex: ev.awayColorHex ?? awayFound?.colorHex,
      );
    }).toList(growable: false);
  }

  /// Background logo enrichment. Safe to call after the snapshot is on screen.
  Future<List<SportEvent>> enrichMissingLogosDynamically(
    List<SportEvent> events,
  ) {
    return _enrichMissingLogosDynamically(events);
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

    if (!forceRefresh && _inFlightBatch != null) {
      return _inFlightBatch!;
    }

    final future = _fetchEspnBatchUncached(nowUtc);
    _inFlightBatch = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightBatch, future)) {
        _inFlightBatch = null;
      }
    }
  }

  Future<_CachedApiBatch> _fetchEspnBatchUncached(DateTime nowUtc) async {
    final client = httpClient ?? _sharedClient;
    final tasks = <Future<({List<SportEvent> events, bool ok})> Function()>[
      ...competitions.map(
        (cfg) => () => _fetchSingleCompetition(client, cfg, nowUtc),
      ),
      () => _fetchEuroLeagueGames(client, nowUtc),
      () => _fetchAcbGames(client, nowUtc),
      () => _fetchMotoGpEvents(client, nowUtc),
    ];
    final results = await _mapPool(tasks, httpConcurrency);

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
      unawaited(_saveApiBatchToDisk(batch));
    }
    return batch;
  }

  static final RegExp _euroLeagueGameCodeRegex = RegExp(r'_(\d+)$');

  Future<({List<SportEvent> events, bool ok})> _fetchEuroLeagueGames(
    http.Client client,
    DateTime nowUtc,
  ) async {
    final seasonYear = nowUtc.month >= 7 ? nowUtc.year : nowUtc.year - 1;
    final seasonCode = 'E$seasonYear';

    // 1. Primary path: discover active rounds and query the live InCrowd Sports
    // feed per round so live scores, quarter, and remaining clock are real-time.
    final roundsInfo = await _fetchEuroLeagueRounds(client, seasonCode, nowUtc);
    if (roundsInfo != null && roundsInfo.activeRounds.isNotEmpty) {
      final roundTasks = <Future<({List<SportEvent> events, bool ok})> Function()>[
        for (final round in roundsInfo.activeRounds)
          () => _fetchEuroLeagueInCrowdRound(
                client,
                seasonCode: seasonCode,
                roundNumber: round,
                nowUtc: nowUtc,
              ),
      ];
      final roundResults = await _mapPool(roundTasks, 2);
      final byId = <String, SportEvent>{};
      var anyOk = false;
      for (final res in roundResults) {
        if (res.ok) anyOk = true;
        for (final ev in res.events) {
          byId[ev.id] = ev;
        }
      }
      if (anyOk && byId.isNotEmpty) {
        return (events: byId.values.toList(growable: false), ok: true);
      }
    }

    // 2. Safe fallback: v2 games list (limit=500) + targeted Header live score
    // enrichment for any live game showing 0-0 / missing score.
    final uri = Uri.parse(
      'https://api-live.euroleague.net/v2/competitions/E/seasons/$seasonCode/games?limit=500',
    );
    try {
      final resp = await _gatedGet(client, uri, headers: sportsHeaders);
      if (resp.statusCode != 200) {
        return (events: const <SportEvent>[], ok: false);
      }
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic> || decoded['data'] is! List) {
        return (events: const <SportEvent>[], ok: false);
      }
      final parsed = parseEuroLeagueGamesJson(decoded, nowUtc: nowUtc);
      final enriched = await _enrichEuroLeagueLiveGamesWithHeader(
        client,
        parsed,
        seasonCode: seasonCode,
      );
      return (events: enriched, ok: true);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      return (events: const <SportEvent>[], ok: false);
    }
  }

  Future<({List<SportEvent> events, bool ok})> _fetchEuroLeagueInCrowdRound(
    http.Client client, {
    required String seasonCode,
    required int roundNumber,
    required DateTime nowUtc,
  }) async {
    final uri = Uri.parse(
      'https://feeds.incrowdsports.com/provider/euroleague-feeds/v2/competitions/E/seasons/$seasonCode/games?seasonCode=$seasonCode&roundNumber=$roundNumber',
    );
    try {
      final resp = await _gatedGet(client, uri, headers: sportsHeaders);
      if (resp.statusCode != 200) {
        return (events: const <SportEvent>[], ok: false);
      }
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic> || decoded['data'] is! List) {
        return (events: const <SportEvent>[], ok: false);
      }
      final parsed = parseEuroLeagueInCrowdGamesJson(decoded, nowUtc: nowUtc);
      return (events: parsed, ok: true);
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_events_service.dart: incrowd euroleague round fetch failed',
        e,
        st,
      );
      return (events: const <SportEvent>[], ok: false);
    }
  }

  Future<List<SportEvent>> _enrichEuroLeagueLiveGamesWithHeader(
    http.Client client,
    List<SportEvent> events, {
    required String seasonCode,
  }) async {
    final needsHeaderIndices = <int>[];
    for (var i = 0; i < events.length; i++) {
      final e = events[i];
      if (!e.isLive) continue;
      final missingOrZero = e.homeScore == null ||
          e.awayScore == null ||
          (e.homeScore == '0' && e.awayScore == '0');
      if (missingOrZero && _euroLeagueGameCodeRegex.hasMatch(e.id)) {
        needsHeaderIndices.add(i);
      }
    }
    if (needsHeaderIndices.isEmpty) return events;

    final updated = List<SportEvent>.of(events);
    final tasks = <Future<void> Function()>[
      for (final idx in needsHeaderIndices)
        () async {
          final ev = updated[idx];
          final code = _euroLeagueGameCodeRegex.firstMatch(ev.id)?.group(1);
          if (code == null) return;
          final uri = Uri.parse(
            'https://live.euroleague.net/api/Header?gamecode=$code&seasoncode=$seasonCode',
          );
          try {
            final resp = await _gatedGet(
              client,
              uri,
              headers: sportsHeaders,
              requestTimeout: const Duration(seconds: 4),
            );
            if (resp.statusCode != 200) return;
            final decoded =
                await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
            if (decoded is Map<String, dynamic>) {
              updated[idx] = applyEuroLeagueHeaderJson(ev, decoded);
            }
          } catch (e, st) {
            AppLog.swallowed(
              'lib/data/services/sports_events_service.dart: euroleague header fallback failed',
              e,
              st,
            );
          }
        },
    ];
    await _mapPool(tasks, 2);
    return updated;
  }

  /// Applies a live `live.euroleague.net/api/Header` payload onto a fallback
  /// EuroLeague [SportEvent], updating score, quarter/clock, and live status.
  static SportEvent applyEuroLeagueHeaderJson(
    SportEvent event,
    Map<String, dynamic> header,
  ) {
    final scoreA = _cleanScore(header['ScoreA']);
    final scoreB = _cleanScore(header['ScoreB']);
    if (scoreA == null || scoreB == null) return event;

    final isLiveFlag = header['Live'] == true;
    final remTime = (header['RemainingPartialTime'] as String?)?.trim() ?? '';
    final gameTime = (header['GameTime'] as String?)?.trim() ?? '';
    final quarterRaw = header['Quarter'];
    final quarterInt = quarterRaw is num
        ? quarterRaw.toInt()
        : (quarterRaw is String ? int.tryParse(quarterRaw.trim()) : null);
    final totalPts = (int.tryParse(scoreA) ?? 0) + (int.tryParse(scoreB) ?? 0);

    SportEventStatus status = event.status;
    if (isLiveFlag) {
      status = SportEventStatus.live;
    } else if (header['Live'] == false &&
        totalPts > 0 &&
        (remTime == '00:00' || remTime == '0:00' || remTime.isEmpty) &&
        ((quarterInt != null && quarterInt >= 4) || gameTime == '40:00')) {
      status = SportEventStatus.finished;
    }

    final statusDetail = status == SportEventStatus.finished
        ? 'Final'
        : _formatEuroLeagueLiveStatusDetail(
            minuteRaw: gameTime,
            remainingTimeRaw: remTime,
            quarterRaw: quarterRaw,
          );

    return event.copyWith(
      homeScore: scoreA,
      awayScore: scoreB,
      status: status,
      statusDetail: statusDetail,
    );
  }

  static String _formatEuroLeagueLiveStatusDetail({
    String rawStatus = '',
    Object? minuteRaw,
    Object? remainingTimeRaw,
    Object? quarterRaw,
    Map<String, dynamic>? homeQuarters,
    Map<String, dynamic>? awayQuarters,
  }) {
    final minuteStr = minuteRaw?.toString().trim() ?? '';
    final remStr = remainingTimeRaw?.toString().trim() ?? '';

    int qScore(Map<String, dynamic>? qMap, String key) {
      final v = qMap?[key];
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v.trim()) ?? 0;
      return 0;
    }

    final isRemZero = remStr == '00:00' || remStr == '0:00';
    final q3Zero =
        qScore(homeQuarters, 'q3') == 0 && qScore(awayQuarters, 'q3') == 0;
    final q4Zero =
        qScore(homeQuarters, 'q4') == 0 && qScore(awayQuarters, 'q4') == 0;

    if (rawStatus == 'halftime' ||
        ((minuteStr == '20:00' || minuteStr == '20') &&
            (isRemZero || remStr.isEmpty) &&
            q3Zero &&
            q4Zero)) {
      return 'Descanso';
    }

    int? quarter;
    if (quarterRaw is num && quarterRaw.toInt() > 0) {
      quarter = quarterRaw.toInt();
    } else if (quarterRaw is String) {
      final parsed = int.tryParse(quarterRaw.trim());
      if (parsed != null && parsed > 0) quarter = parsed;
    }

    if (quarter == null) {
      int? fromQuarters;
      for (var ot = 5; ot >= 1; ot--) {
        final key = 'ot$ot';
        if (qScore(homeQuarters, key) > 0 || qScore(awayQuarters, key) > 0) {
          fromQuarters = 4 + ot;
          break;
        }
      }
      if (fromQuarters == null) {
        if (qScore(homeQuarters, 'q4') > 0 || qScore(awayQuarters, 'q4') > 0) {
          fromQuarters = 4;
        } else if (qScore(homeQuarters, 'q3') > 0 ||
            qScore(awayQuarters, 'q3') > 0) {
          fromQuarters = 3;
        } else if (qScore(homeQuarters, 'q2') > 0 ||
            qScore(awayQuarters, 'q2') > 0) {
          fromQuarters = 2;
        } else if (qScore(homeQuarters, 'q1') > 0 ||
            qScore(awayQuarters, 'q1') > 0) {
          fromQuarters = 1;
        }
      }

      int? fromMinute;
      if (minuteStr.isNotEmpty) {
        final parts = minuteStr.split(':');
        final mins = int.tryParse(parts[0].trim());
        final secs =
            parts.length > 1 ? (int.tryParse(parts[1].trim()) ?? 0) : 0;
        if (mins != null && mins >= 0) {
          final totalSecs = mins * 60 + secs;
          if (totalSecs > 2400) {
            fromMinute = 4 + ((totalSecs - 2401) ~/ 300) + 1;
          } else if (totalSecs > 1800) {
            fromMinute = 4;
          } else if (totalSecs > 1200) {
            fromMinute = 3;
          } else if (totalSecs > 600) {
            fromMinute = 2;
          } else if (totalSecs > 0 || (remStr.isNotEmpty && !isRemZero)) {
            fromMinute = 1;
          }
        }
      }

      if (fromQuarters != null && fromMinute != null) {
        quarter = fromQuarters > fromMinute ? fromQuarters : fromMinute;
      } else {
        quarter = fromQuarters ?? fromMinute;
      }
    }

    if (quarter != null && quarter > 0) {
      final period = quarter > 4 ? 'PR${quarter - 4}' : 'Q$quarter';
      if (remStr.isNotEmpty && !isRemZero) {
        return '$period · $remStr';
      }
      return period;
    }
    return 'En directo';
  }

  /// Parses EuroLeague live InCrowd Sports per-round `games` payload into
  /// [SportEvent] items with real-time live scores, quarter/clock, club IDs,
  /// and crests.
  static List<SportEvent> parseEuroLeagueInCrowdGamesJson(
    Map<String, dynamic> payload, {
    required DateTime nowUtc,
  }) {
    final rawData = payload['data'];
    if (rawData is! List) return const [];

    const maxFuture = Duration(days: 7);
    const maxFinishedAge = Duration(hours: 6);
    const gameDuration = Duration(hours: 2, minutes: 15);
    final compLogo = SportsBrandingCatalog.lookupCompetitionLogo('euroliga');

    final out = <SportEvent>[];
    for (final raw in rawData) {
      if (raw is! Map<String, dynamic>) continue;
      final rawDate = (raw['date'] as String?)?.trim() ??
          (raw['utcDate'] as String?)?.trim() ??
          '';
      final startUtc = DateTime.tryParse(rawDate)?.toUtc();
      if (startUtc == null) continue;

      final statusStr = (raw['status'] as String? ?? '').trim().toLowerCase();
      SportEventStatus status;
      if (statusStr == 'live' ||
          statusStr == 'in_progress' ||
          statusStr == 'playing' ||
          statusStr == 'halftime') {
        status = SportEventStatus.live;
      } else if (statusStr == 'result' ||
          statusStr == 'finished' ||
          statusStr == 'final') {
        status = SportEventStatus.finished;
      } else if (!nowUtc.isBefore(startUtc) &&
          nowUtc.isBefore(startUtc.add(gameDuration))) {
        status = SportEventStatus.live;
      } else if (nowUtc.isAfter(startUtc.add(gameDuration))) {
        status = SportEventStatus.finished;
      } else {
        status = SportEventStatus.upcoming;
      }

      if (status == SportEventStatus.finished) {
        if (nowUtc.difference(startUtc) > maxFinishedAge) continue;
      } else if (status == SportEventStatus.upcoming) {
        if (startUtc.difference(nowUtc) > maxFuture) continue;
      }

      final homeMap = raw['home'] as Map<String, dynamic>?;
      final awayMap = raw['away'] as Map<String, dynamic>?;
      if (homeMap == null || awayMap == null) continue;

      final homeName = sanitizeDisplayText(
        (homeMap['abbreviatedName'] as String?) ??
            (homeMap['name'] as String?) ??
            '',
      );
      final awayName = sanitizeDisplayText(
        (awayMap['abbreviatedName'] as String?) ??
            (awayMap['name'] as String?) ??
            '',
      );
      if (homeName.isEmpty || awayName.isEmpty) continue;

      final sanitizedHomeFull =
          sanitizeDisplayText((homeMap['name'] as String?) ?? '');
      final sanitizedAwayFull =
          sanitizeDisplayText((awayMap['name'] as String?) ?? '');
      final homeFullName =
          sanitizedHomeFull.isNotEmpty ? sanitizedHomeFull : homeName;
      final awayFullName =
          sanitizedAwayFull.isNotEmpty ? sanitizedAwayFull : awayName;

      final homeCode = (homeMap['code'] as String?)?.trim().toUpperCase();
      final awayCode = (awayMap['code'] as String?)?.trim().toUpperCase();

      final homeBrand = SportsBrandingCatalog.lookupTeam(
        canonicalTeamName(homeFullName),
        SportKind.basketball,
      );
      final awayBrand = SportsBrandingCatalog.lookupTeam(
        canonicalTeamName(awayFullName),
        SportKind.basketball,
      );

      final homeImages = (homeMap['imageUrls'] as Map<String, dynamic>?) ??
          (homeMap['images'] as Map<String, dynamic>?);
      final awayImages = (awayMap['imageUrls'] as Map<String, dynamic>?) ??
          (awayMap['images'] as Map<String, dynamic>?);
      final homeLogo = _normalizeHttpsUrl(homeImages?['crest'] as String?) ??
          homeBrand?.logoUrl;
      final awayLogo = _normalizeHttpsUrl(awayImages?['crest'] as String?) ??
          awayBrand?.logoUrl;

      final rawHomeAbbr = (homeMap['tla'] as String?)?.trim();
      final rawAwayAbbr = (awayMap['tla'] as String?)?.trim();
      final homeAbbr = (rawHomeAbbr != null && rawHomeAbbr.isNotEmpty)
          ? rawHomeAbbr.toUpperCase()
          : ((homeCode != null && homeCode.isNotEmpty)
              ? homeCode
              : (homeBrand?.abbr ??
                  SportsBrandingCatalog.buildMonogram(homeName)));
      final awayAbbr = (rawAwayAbbr != null && rawAwayAbbr.isNotEmpty)
          ? rawAwayAbbr.toUpperCase()
          : ((awayCode != null && awayCode.isNotEmpty)
              ? awayCode
              : (awayBrand?.abbr ??
                  SportsBrandingCatalog.buildMonogram(awayName)));

      final showScores =
          status == SportEventStatus.live || status == SportEventStatus.finished;
      final homeScore = showScores ? _cleanScore(homeMap['score']) : null;
      final awayScore = showScores ? _cleanScore(awayMap['score']) : null;

      final statusDetail = status == SportEventStatus.live
          ? _formatEuroLeagueLiveStatusDetail(
              rawStatus: statusStr,
              minuteRaw: raw['minute'],
              remainingTimeRaw: raw['remainingTime'],
              quarterRaw: raw['quarter'],
              homeQuarters: homeMap['quarters'] as Map<String, dynamic>?,
              awayQuarters: awayMap['quarters'] as Map<String, dynamic>?,
            )
          : (status == SportEventStatus.finished ? 'Final' : null);

      final venueMap = raw['venue'] as Map<String, dynamic>?;
      final venue = _formatVenueTitle((venueMap?['name'] as String?)?.trim());

      final id =
          'euroleague_${raw['identifier'] ?? raw['code'] ?? out.length}';
      out.add(
        SportEvent(
          id: id,
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'Euroliga',
          competitionLogoUrl: compLogo,
          title: '$homeName - $awayName',
          homeTeam: homeName,
          awayTeam: awayName,
          homeTeamId:
              (homeCode != null && homeCode.isNotEmpty) ? homeCode : null,
          awayTeamId:
              (awayCode != null && awayCode.isNotEmpty) ? awayCode : null,
          homeAbbr: homeAbbr,
          awayAbbr: awayAbbr,
          homeLogoUrl: homeLogo,
          awayLogoUrl: awayLogo,
          homeColorHex: homeBrand?.colorHex,
          awayColorHex: awayBrand?.colorHex,
          homeScore: homeScore,
          awayScore: awayScore,
          statusDetail: statusDetail,
          venue: venue,
          startTimeUtc: startUtc,
          endTimeUtc: startUtc.add(gameDuration),
          status: status,
          officialBroadcasts: resolveOfficialBroadcasts(
            rawEspnBroadcasts: const [],
            competitionLabel: 'Euroliga',
            sport: SportKind.basketball,
          ),
          searchQuery: homeName,
        ),
      );
    }
    return out;
  }

  /// Parses EuroLeague v2 official `games` payload into [SportEvent] items with
  /// genuine basketball crests, venues, and live/final scores.
  static List<SportEvent> parseEuroLeagueGamesJson(
    Map<String, dynamic> payload, {
    required DateTime nowUtc,
  }) {
    final rawData = payload['data'];
    if (rawData is! List) return const [];

    const maxFuture = Duration(days: 7);
    const maxFinishedAge = Duration(hours: 6);
    const gameDuration = Duration(hours: 2, minutes: 15);
    final compLogo = SportsBrandingCatalog.lookupCompetitionLogo('euroliga');

    final out = <SportEvent>[];
    for (final raw in rawData) {
      if (raw is! Map<String, dynamic>) continue;
      final rawUtc = (raw['utcDate'] as String?)?.trim() ?? '';
      final startUtc = DateTime.tryParse(rawUtc)?.toUtc();
      if (startUtc == null) continue;

      final played = raw['played'] == true;
      final gameStatus = (raw['gameStatus'] as String? ?? '').toLowerCase();

      SportEventStatus status;
      if (played || gameStatus == 'result') {
        status = SportEventStatus.finished;
      } else if (gameStatus == 'live' ||
          (!nowUtc.isBefore(startUtc) &&
              nowUtc.isBefore(startUtc.add(gameDuration)))) {
        status = SportEventStatus.live;
      } else if (nowUtc.isAfter(startUtc.add(gameDuration))) {
        status = SportEventStatus.finished;
      } else {
        status = SportEventStatus.upcoming;
      }

      if (status == SportEventStatus.finished) {
        if (nowUtc.difference(startUtc) > maxFinishedAge) continue;
      } else if (status == SportEventStatus.upcoming) {
        if (startUtc.difference(nowUtc) > maxFuture) continue;
      }

      final localMap = raw['local'] as Map<String, dynamic>?;
      final roadMap = raw['road'] as Map<String, dynamic>?;
      final localClub = localMap?['club'] as Map<String, dynamic>?;
      final roadClub = roadMap?['club'] as Map<String, dynamic>?;
      if (localClub == null || roadClub == null) continue;

      final homeName = sanitizeDisplayText(
        (localClub['abbreviatedName'] as String?) ??
            (localClub['name'] as String?) ??
            '',
      );
      final awayName = sanitizeDisplayText(
        (roadClub['abbreviatedName'] as String?) ??
            (roadClub['name'] as String?) ??
            '',
      );
      if (homeName.isEmpty || awayName.isEmpty) continue;

      final rawHomeFull = (localClub['name'] as String?) ?? '';
      final rawAwayFull = (roadClub['name'] as String?) ?? '';
      final sanitizedHomeFull = sanitizeDisplayText(rawHomeFull);
      final sanitizedAwayFull = sanitizeDisplayText(rawAwayFull);
      final homeFullName =
          sanitizedHomeFull.isNotEmpty ? sanitizedHomeFull : homeName;
      final awayFullName =
          sanitizedAwayFull.isNotEmpty ? sanitizedAwayFull : awayName;

      final homeBrand = SportsBrandingCatalog.lookupTeam(
        canonicalTeamName(homeFullName),
        SportKind.basketball,
      );
      final awayBrand = SportsBrandingCatalog.lookupTeam(
        canonicalTeamName(awayFullName),
        SportKind.basketball,
      );

      final localImages = localClub['images'] as Map<String, dynamic>?;
      final roadImages = roadClub['images'] as Map<String, dynamic>?;
      final homeLogo = _normalizeHttpsUrl(localImages?['crest'] as String?) ??
          homeBrand?.logoUrl;
      final awayLogo = _normalizeHttpsUrl(roadImages?['crest'] as String?) ??
          awayBrand?.logoUrl;

      final rawHomeAbbr = (localClub['tvCode'] as String?)?.trim();
      final rawAwayAbbr = (roadClub['tvCode'] as String?)?.trim();
      final homeAbbr = (rawHomeAbbr != null && rawHomeAbbr.isNotEmpty)
          ? rawHomeAbbr.toUpperCase()
          : (homeBrand?.abbr ?? SportsBrandingCatalog.buildMonogram(homeName));
      final awayAbbr = (rawAwayAbbr != null && rawAwayAbbr.isNotEmpty)
          ? rawAwayAbbr.toUpperCase()
          : (awayBrand?.abbr ?? SportsBrandingCatalog.buildMonogram(awayName));

      final rawHomeScore = localMap?['score'];
      final rawAwayScore = roadMap?['score'];
      final hasRealScore = (status == SportEventStatus.live ||
              status == SportEventStatus.finished) &&
          ((rawHomeScore is num && rawHomeScore > 0) ||
              (rawAwayScore is num && rawAwayScore > 0) ||
              played);

      final venueMap = raw['venue'] as Map<String, dynamic>?;
      final venue = _formatVenueTitle((venueMap?['name'] as String?)?.trim());

      final localCode = (localClub['code'] as String?)?.trim().toUpperCase();
      final roadCode = (roadClub['code'] as String?)?.trim().toUpperCase();
      final id = 'euroleague_${raw['identifier'] ?? raw['id'] ?? out.length}';
      out.add(
        SportEvent(
          id: id,
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'Euroliga',
          competitionLogoUrl: compLogo,
          title: '$homeName - $awayName',
          homeTeam: homeName,
          awayTeam: awayName,
          homeTeamId:
              (localCode != null && localCode.isNotEmpty) ? localCode : null,
          awayTeamId:
              (roadCode != null && roadCode.isNotEmpty) ? roadCode : null,
          homeAbbr: homeAbbr,
          awayAbbr: awayAbbr,
          homeLogoUrl: homeLogo,
          awayLogoUrl: awayLogo,
          homeColorHex: homeBrand?.colorHex,
          awayColorHex: awayBrand?.colorHex,
          homeScore: hasRealScore ? _cleanScore(rawHomeScore) : null,
          awayScore: hasRealScore ? _cleanScore(rawAwayScore) : null,
          statusDetail: status == SportEventStatus.live
              ? 'En directo'
              : (status == SportEventStatus.finished ? 'Final' : null),
          venue: venue,
          startTimeUtc: startUtc,
          endTimeUtc: startUtc.add(gameDuration),
          status: status,
          officialBroadcasts: resolveOfficialBroadcasts(
            rawEspnBroadcasts: const [],
            competitionLabel: 'Euroliga',
            sport: SportKind.basketball,
          ),
          searchQuery: homeName,
        ),
      );
    }
    return out;
  }

  Future<({List<SportEvent> events, bool ok})> _fetchAcbGames(
    http.Client client,
    DateTime nowUtc,
  ) async {
    final uri = Uri.parse('https://acb.com/es/liga/calendario');
    try {
      final resp = await _gatedGet(
        client,
        uri,
        headers: {
          ...sportsHeaders,
          'RSC': '1',
        },
      );
      if (resp.statusCode != 200) {
        return (events: const <SportEvent>[], ok: false);
      }
      final body = _decodeUtf8Body(resp);
      final parsed = body.length > _isolateJsonThresholdBytes
          ? await Isolate.run(() => parseAcbCalendarRsc(body, nowUtc: nowUtc))
          : parseAcbCalendarRsc(body, nowUtc: nowUtc);
      return (events: parsed, ok: parsed.isNotEmpty || body.contains('"rounds":['));
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      return (events: const <SportEvent>[], ok: false);
    }
  }

  /// Parses the official `acb.com/es/liga/calendario` Next.js RSC stream into
  /// Liga Endesa ACB [SportEvent] items with official basketball crests, club
  /// colors, abbreviations, and live/final scores for the 7-day rolling window.
  static List<SportEvent> parseAcbCalendarRsc(
    String rscBody, {
    required DateTime nowUtc,
  }) {
    if (rscBody.isEmpty) return const [];

    String? rowId;
    Object? decodedRoot;
    Map<String, dynamic>? calendarData;
    for (final line in rscBody.split('\n')) {
      if (!line.contains('"teams":[') || !line.contains('"rounds":[')) continue;
      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0 || colonIdx >= line.length - 1) continue;
      final candidateRowId = line.substring(0, colonIdx).trim();
      try {
        final decoded = jsonDecode(line.substring(colonIdx + 1));
        calendarData = _findAcbCalendarNode(decoded);
        if (calendarData != null) {
          rowId = candidateRowId;
          decodedRoot = decoded;
          break;
        }
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      }
    }
    if (calendarData == null) return const [];

    Object? resolveRef(Object? raw) {
      if (rowId == null || decodedRoot == null) return raw;
      return _resolveRscValue(raw, rowId: rowId, root: decodedRoot);
    }

    final rawTeams = calendarData['teams'];
    final rawRounds = calendarData['rounds'];
    if (rawTeams is! List || rawRounds is! List) return const [];

    final teams = rawTeams.whereType<Map<String, dynamic>>().toList();
    Map<String, dynamic>? resolveTeam(Object? raw) {
      final resolved = resolveRef(raw);
      if (resolved is Map<String, dynamic>) return resolved;
      if (raw is String) {
        final match = _acbTeamRefRegex.firstMatch(raw);
        if (match != null) {
          final idx = int.tryParse(match.group(1)!);
          if (idx != null && idx >= 0 && idx < teams.length) {
            return teams[idx];
          }
        }
      }
      return null;
    }

    List<String> extractAcbBroadcasts(Object? rawBroadcastChannels) {
      final map = resolveRef(rawBroadcastChannels);
      if (map is! Map<String, dynamic>) return const [];
      final primary = resolveRef(map['primary']);
      if (primary is! List) return const [];
      final names = <String>[];
      final seen = <String>{};
      for (final rawItem in primary) {
        final item = resolveRef(rawItem);
        String? rawName;
        if (item is String) {
          rawName = item;
        } else if (item is Map<String, dynamic>) {
          rawName = (item['name'] as String?) ??
              (item['channelName'] as String?) ??
              (item['shortName'] as String?) ??
              (item['title'] as String?);
        }
        if (rawName == null) continue;
        final clean = sanitizeDisplayText(rawName);
        if (clean.isEmpty || clean.startsWith(r'$')) continue;
        if (seen.add(clean.toLowerCase())) {
          names.add(clean);
          if (names.length >= 2) break;
        }
      }
      return names;
    }

    const maxFuture = Duration(days: 7);
    const maxFinishedAge = Duration(hours: 6);
    const gameDuration = Duration(hours: 2, minutes: 15);
    final compLogo = SportsBrandingCatalog.lookupCompetitionLogo('liga endesa acb');

    final out = <SportEvent>[];
    for (final rawRound in rawRounds) {
      if (rawRound is! Map<String, dynamic>) continue;
      final matches = rawRound['matches'];
      if (matches is! List) continue;

      for (final rawMatch in matches) {
        if (rawMatch is! Map<String, dynamic>) continue;
        final matchStatus =
            (rawMatch['matchStatus'] as String? ?? '').toUpperCase();
        if (matchStatus == 'UNSCHEDULED' || matchStatus == 'POSTPONED') {
          continue;
        }
        final rawDate = (rawMatch['startDateTime'] as String?)?.trim() ?? '';
        final startUtc = DateTime.tryParse(rawDate)?.toUtc();
        if (startUtc == null) continue;

        SportEventStatus status;
        if (matchStatus == 'FINALIZED' ||
            matchStatus == 'FINISHED' ||
            matchStatus == 'ENDED') {
          status = SportEventStatus.finished;
        } else if (matchStatus == 'LIVE' ||
            matchStatus == 'IN_PROGRESS' ||
            matchStatus == 'PLAYING' ||
            matchStatus == 'STARTED' ||
            matchStatus == 'HALFTIME') {
          status = SportEventStatus.live;
        } else if (!nowUtc.isBefore(startUtc) &&
            nowUtc.isBefore(startUtc.add(gameDuration))) {
          status = SportEventStatus.live;
        } else if (nowUtc.isAfter(startUtc.add(gameDuration))) {
          status = SportEventStatus.finished;
        } else {
          status = SportEventStatus.upcoming;
        }

        if (status == SportEventStatus.finished) {
          if (nowUtc.difference(startUtc) > maxFinishedAge) continue;
        } else if (status == SportEventStatus.upcoming) {
          if (startUtc.difference(nowUtc) > maxFuture) continue;
        }

        final homeMap = resolveTeam(rawMatch['homeTeam']);
        final awayMap = resolveTeam(rawMatch['awayTeam']);
        if (homeMap == null || awayMap == null) continue;

        final homeName = sanitizeDisplayText(
          (homeMap['fullName'] as String?) ??
              (homeMap['shortName'] as String?) ??
              '',
        );
        final awayName = sanitizeDisplayText(
          (awayMap['fullName'] as String?) ??
              (awayMap['shortName'] as String?) ??
              '',
        );
        if (homeName.isEmpty || awayName.isEmpty) continue;

        final homeBrand = SportsBrandingCatalog.lookupTeam(
          canonicalTeamName(homeName),
          SportKind.basketball,
        );
        final awayBrand = SportsBrandingCatalog.lookupTeam(
          canonicalTeamName(awayName),
          SportKind.basketball,
        );

        String? pickAcbLogo(
          Map<String, dynamic> team,
          SportTeamBranding? brand,
        ) {
          final needsDark = team['contrastRequired'] == true;
          final secondary = _normalizeHttpsUrl(team['secondaryLogo'] as String?);
          final primary = _normalizeHttpsUrl(team['logo'] as String?);
          if (needsDark && secondary != null) return secondary;
          return primary ?? secondary ?? brand?.logoUrl;
        }

        final homeAbbrRaw = (homeMap['abbreviatedName'] as String?)?.trim();
        final awayAbbrRaw = (awayMap['abbreviatedName'] as String?)?.trim();
        final homeAbbr = (homeAbbrRaw != null && homeAbbrRaw.isNotEmpty)
            ? homeAbbrRaw.toUpperCase()
            : (homeBrand?.abbr ?? SportsBrandingCatalog.buildMonogram(homeName));
        final awayAbbr = (awayAbbrRaw != null && awayAbbrRaw.isNotEmpty)
            ? awayAbbrRaw.toUpperCase()
            : (awayBrand?.abbr ?? SportsBrandingCatalog.buildMonogram(awayName));

        final homeColor = _normalizeClubColorHex(
          homeMap['primaryColorHex'],
          homeMap['displayColor'],
          homeBrand?.colorHex,
        );
        final awayColor = _normalizeClubColorHex(
          awayMap['primaryColorHex'],
          awayMap['displayColor'],
          awayBrand?.colorHex,
        );

        final showScores = status != SportEventStatus.upcoming;
        final homeScore = showScores ? _cleanScore(rawMatch['homeTeamScore']) : null;
        final awayScore = showScores ? _cleanScore(rawMatch['awayTeamScore']) : null;

        String? statusDetail;
        if (status == SportEventStatus.finished) {
          statusDetail = 'Final';
        } else if (status == SportEventStatus.live) {
          if (rawMatch['isOnHalfTime'] == true) {
            statusDetail = 'Descanso';
          } else {
            final q = rawMatch['currentQuarter'];
            if (q is num && q > 4) {
              statusDetail = 'PR${q.toInt() - 4}';
            } else if (q is num && q > 0) {
              statusDetail = 'Q${q.toInt()}';
            } else {
              statusDetail = 'En directo';
            }
          }
        }

        final homeTeamId = homeMap['id']?.toString().trim();
        final awayTeamId = awayMap['id']?.toString().trim();
        final acbBroadcasts = extractAcbBroadcasts(rawMatch['broadcastChannels']);
        final officialBroadcasts = acbBroadcasts.isNotEmpty
            ? List<String>.unmodifiable(acbBroadcasts)
            : resolveOfficialBroadcasts(
                rawEspnBroadcasts: const [],
                competitionLabel: 'Liga Endesa ACB',
                sport: SportKind.basketball,
              );

        out.add(
          SportEvent(
            id: 'acb_${rawMatch['id'] ?? out.length}',
            sport: SportKind.basketball,
            source: SportEventSource.espn,
            competition: 'Liga Endesa ACB',
            competitionLogoUrl: compLogo,
            title: '$homeName - $awayName',
            homeTeam: homeName,
            awayTeam: awayName,
            homeTeamId:
                (homeTeamId != null && homeTeamId.isNotEmpty) ? homeTeamId : null,
            awayTeamId:
                (awayTeamId != null && awayTeamId.isNotEmpty) ? awayTeamId : null,
            homeAbbr: homeAbbr,
            awayAbbr: awayAbbr,
            homeLogoUrl: pickAcbLogo(homeMap, homeBrand),
            awayLogoUrl: pickAcbLogo(awayMap, awayBrand),
            homeColorHex: homeColor,
            awayColorHex: awayColor,
            homeScore: homeScore,
            awayScore: awayScore,
            statusDetail: statusDetail,
            startTimeUtc: startUtc,
            endTimeUtc: startUtc.add(gameDuration),
            status: status,
            officialBroadcasts: officialBroadcasts,
            searchQuery: homeName,
          ),
        );
      }
    }

    return out;
  }

  static Map<String, dynamic>? _findAcbCalendarNode(Object? node) {
    if (node is Map<String, dynamic>) {
      if (node['teams'] is List && node['rounds'] is List) {
        return node;
      }
      for (final value in node.values) {
        final found = _findAcbCalendarNode(value);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _findAcbCalendarNode(item);
        if (found != null) return found;
      }
    }
    return null;
  }

  Future<({List<SportEvent> events, bool ok})> _fetchMotoGpEvents(
    http.Client client,
    DateTime nowUtc,
  ) async {
    final uri = Uri.parse(
      'https://api.motogp.pulselive.com/motogp/v1/events?seasonYear=${nowUtc.year}',
    );
    try {
      final resp = await _gatedGet(client, uri, headers: sportsHeaders);
      if (resp.statusCode != 200) {
        return (events: const <SportEvent>[], ok: false);
      }
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! List) {
        return (events: const <SportEvent>[], ok: false);
      }
      final parsed = parseMotoGpEventsJson(decoded, nowUtc: nowUtc);
      return (events: parsed, ok: true);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      return (events: const <SportEvent>[], ok: false);
    }
  }

  /// Parses MotoGP PulseLive `events` payload keeping only official Grands Prix
  /// (`kind == 'GP'`) within the active 7-day rolling schedule window.
  static List<SportEvent> parseMotoGpEventsJson(
    List<dynamic> rawEvents, {
    required DateTime nowUtc,
  }) {
    const maxFuture = Duration(days: 7);
    const maxFinishedAge = Duration(hours: 6);
    final compLogo = SportsBrandingCatalog.lookupCompetitionLogo('motogp');

    final out = <SportEvent>[];
    for (final raw in rawEvents) {
      if (raw is! Map<String, dynamic>) continue;
      final kind = (raw['kind'] as String? ?? '').toUpperCase();
      if (kind != 'GP') continue;

      final startUtc =
          DateTime.tryParse((raw['date_start'] as String?) ?? '')?.toUtc();
      final endUtc =
          DateTime.tryParse((raw['date_end'] as String?) ?? '')?.toUtc();
      if (startUtc == null) continue;
      final effectiveEnd = endUtc ?? startUtc.add(const Duration(hours: 3));

      SportEventStatus status;
      if (nowUtc.isAfter(effectiveEnd)) {
        status = SportEventStatus.finished;
      } else if (!nowUtc.isBefore(startUtc) && !nowUtc.isAfter(effectiveEnd)) {
        status = SportEventStatus.live;
      } else {
        status = SportEventStatus.upcoming;
      }

      if (status == SportEventStatus.finished &&
          nowUtc.difference(effectiveEnd) > maxFinishedAge) {
        continue;
      }
      if (status == SportEventStatus.upcoming &&
          startUtc.difference(nowUtc) > maxFuture) {
        continue;
      }

      final name = sanitizeDisplayText(
        (raw['name'] as String?) ??
            (raw['additional_name'] as String?) ??
            'MotoGP',
      );
      final circuitMap = raw['circuit'] as Map<String, dynamic>?;
      final venue = _formatVenueTitle(circuitMap?['name'] as String?);

      out.add(
        SportEvent(
          id: 'motogp_${raw['id'] ?? out.length}',
          sport: SportKind.motorsport,
          source: SportEventSource.espn,
          competition: 'MotoGP',
          competitionLogoUrl: compLogo,
          title: _formatVenueTitle(name) ?? (name.isNotEmpty ? name : 'MotoGP'),
          statusDetail: status == SportEventStatus.live
              ? 'En directo'
              : (status == SportEventStatus.finished ? 'Final' : null),
          venue: venue,
          startTimeUtc: startUtc,
          endTimeUtc: effectiveEnd,
          status: status,
          officialBroadcasts: resolveOfficialBroadcasts(
            rawEspnBroadcasts: const [],
            competitionLabel: 'MotoGP',
            sport: SportKind.motorsport,
          ),
          searchQuery: 'MotoGP',
        ),
      );
    }
    return out;
  }

  static String? _formatVenueTitle(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final clean = sanitizeDisplayText(raw);
    if (clean.isEmpty) return null;
    if (clean == clean.toUpperCase() && clean.length > 3) {
      return clean
          .toLowerCase()
          .split(_whitespaceRegex)
          .where((w) => w.isNotEmpty)
          .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
          .join(' ');
    }
    return clean;
  }

  /// Resolves missing team crests dynamically (sport-filtered) via TheSportsDB
  /// public search endpoint, gently throttled and permanently cached in memory.
  Future<List<SportEvent>> _enrichMissingLogosDynamically(
    List<SportEvent> events,
  ) async {
    final pendingQueries = <({String cacheKey, String teamName, SportKind sport})>[];
    final queuedKeys = <String>{};

    void maybeQueue(String? team, String? logo, SportKind sport) {
      if (team == null || team.trim().isEmpty) return;
      if (logo != null && logo.trim().isNotEmpty) return;
      if (sport == SportKind.motorsport) return;
      final canon = canonicalTeamName(team);
      if (canon.isEmpty) return;
      final cacheKey = '${sport.name}|$canon';
      if (_dynamicLogoCache.containsKey(cacheKey) ||
          queuedKeys.contains(cacheKey)) {
        return;
      }
      queuedKeys.add(cacheKey);
      pendingQueries.add((cacheKey: cacheKey, teamName: team.trim(), sport: sport));
    }

    for (final ev in events) {
      if (!ev.hasMatchup) continue;
      maybeQueue(ev.homeTeam, ev.homeLogoUrl, ev.sport);
      maybeQueue(ev.awayTeam, ev.awayLogoUrl, ev.sport);
    }

    if (pendingQueries.isNotEmpty) {
      final client = httpClient ?? _sharedClient;
      // Gentle cap per refresh to stay well inside free-tier rate limits.
      final batch = pendingQueries.take(4).toList();
      for (var i = 0; i < batch.length; i++) {
        if (i > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
        final item = batch[i];
        final lookup = await _lookupTeamLogoOnTheSportsDb(
          client,
          item.teamName,
          item.sport,
        );
        // Cache genuine hits and genuine misses, but never persist a network
        // failure as a permanent negative result.
        if (lookup.cacheable) {
          _storeDynamicLogo(item.cacheKey, lookup.branding);
        }
      }
    }

    return applyCachedLogos(events);
  }

  Future<({SportTeamBranding? branding, bool cacheable})>
      _lookupTeamLogoOnTheSportsDb(
    http.Client client,
    String teamName,
    SportKind sport,
  ) async {
    final encoded = Uri.encodeQueryComponent(teamName);
    final uri = Uri.parse(
      'https://www.thesportsdb.com/api/v1/json/123/searchteams.php?t=$encoded',
    );
    try {
      final resp = await _gatedGet(
        client,
        uri,
        headers: sportsHeaders,
        requestTimeout: const Duration(seconds: 4),
      );
      if (resp.statusCode != 200) {
        return (branding: null, cacheable: false);
      }
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic>) {
        return (branding: null, cacheable: false);
      }
      final teams = decoded['teams'];
      if (teams is! List || teams.isEmpty) {
        return (branding: null, cacheable: true);
      }

      for (final raw in teams) {
        if (raw is! Map<String, dynamic>) continue;
        final strSport = (raw['strSport'] as String? ?? '').toLowerCase();
        if (!_doesTsdbSportMatch(strSport, sport)) continue;
        final badge = _normalizeHttpsUrl(raw['strBadge'] as String?);
        if (badge == null) continue;
        final color = _normalizeClubColorHex(
          raw['strColour1'],
          raw['strColour2'],
          null,
        );
        return (
          branding: SportTeamBranding(
            logoUrl: badge,
            abbr: SportsBrandingCatalog.buildMonogram(teamName),
            colorHex: color ?? 'E2A83E',
          ),
          cacheable: true,
        );
      }
      return (branding: null, cacheable: true);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      return (branding: null, cacheable: false);
    }
  }

  static bool _doesTsdbSportMatch(String tsdbSport, SportKind kind) {
    return switch (kind) {
      SportKind.basketball => tsdbSport == 'basketball',
      SportKind.football => tsdbSport == 'soccer' || tsdbSport == 'football',
      SportKind.americanFootball =>
        tsdbSport == 'american football' || tsdbSport == 'american_football',
      SportKind.tennis => tsdbSport == 'tennis',
      SportKind.padel => tsdbSport == 'padel',
      SportKind.motorsport => tsdbSport == 'motorsport',
      SportKind.other =>
        tsdbSport != 'soccer' &&
            tsdbSport != 'basketball' &&
            tsdbSport != 'american football' &&
            tsdbSport != 'tennis' &&
            tsdbSport != 'padel',
    };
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
      final resp = await _gatedGet(client, uri, headers: sportsHeaders);
      if (resp.statusCode != 200) {
        return (events: const <SportEvent>[], ok: false);
      }
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic>) {
        return (events: const <SportEvent>[], ok: false);
      }
      final initialParsed = parseEspnScoreboardJson(
        decoded,
        competitionLabel: cfg.label,
        sport: cfg.sport,
        slug: cfg.slug,
        nowUtc: nowUtc,
      );

      // Discover upcoming matchdays (flat ISO dates) OR upcoming season weeks
      // (object-style calendars like NFL) for the full 7-day rolling window.
      final extraDateTokens = _extractUpcomingCalendarDates(
        decoded,
        nowUtc: nowUtc,
        existingEvents: initialParsed,
        maxExtraDays: 5,
      );
      final extraWeekQueries = extraDateTokens.isEmpty
          ? _extractUpcomingCalendarWeeks(
              decoded,
              nowUtc: nowUtc,
              maxExtraWeeks: 2,
            )
          : const <({String seasonType, String week})>[];
      if (extraDateTokens.isEmpty && extraWeekQueries.isEmpty) {
        return (events: initialParsed, ok: true);
      }

      final extraTasks = <Future<List<SportEvent>> Function()>[
        ...extraDateTokens.map(
          (dateToken) => () => _fetchCompetitionDate(
            client,
            cfg,
            dateToken: dateToken,
            nowUtc: nowUtc,
          ),
        ),
        ...extraWeekQueries.map(
          (wq) => () => _fetchCompetitionWeek(
            client,
            cfg,
            seasonType: wq.seasonType,
            week: wq.week,
            nowUtc: nowUtc,
          ),
        ),
      ];
      final extraBatches = await _mapPool(extraTasks, httpConcurrency);

      final byId = <String, SportEvent>{
        for (final e in initialParsed) e.id: e,
      };
      for (final batch in extraBatches) {
        for (final e in batch) {
          byId.putIfAbsent(e.id, () => e);
        }
      }
      return (events: byId.values.toList(), ok: true);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      return (events: const <SportEvent>[], ok: false);
    }
  }

  Future<List<SportEvent>> _fetchCompetitionWeek(
    http.Client client,
    EspnCompetitionConfig cfg, {
    required String seasonType,
    required String week,
    required DateTime nowUtc,
  }) async {
    final uri = Uri.parse(
      'https://site.api.espn.com/apis/site/v2/sports/${cfg.slug}/scoreboard?seasontype=$seasonType&week=$week',
    );
    try {
      final resp = await _gatedGet(client, uri, headers: sportsHeaders);
      if (resp.statusCode != 200) return const [];
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic>) return const [];
      return parseEspnScoreboardJson(
        decoded,
        competitionLabel: cfg.label,
        sport: cfg.sport,
        slug: cfg.slug,
        nowUtc: nowUtc,
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      return const [];
    }
  }

  static List<({String seasonType, String week})> _extractUpcomingCalendarWeeks(
    Map<String, dynamic> payload, {
    required DateTime nowUtc,
    int maxExtraWeeks = 2,
  }) {
    final leagues = payload['leagues'];
    if (leagues is! List || leagues.isEmpty) return const [];
    final league = leagues.first;
    if (league is! Map<String, dynamic>) return const [];
    final calendar = league['calendar'];
    if (calendar is! List || calendar.isEmpty) return const [];

    final currentSeasonType =
        (payload['season'] as Map<String, dynamic>?)?['type']?.toString();
    final currentWeek =
        (payload['week'] as Map<String, dynamic>?)?['number']?.toString();
    final windowEndUtc = nowUtc.add(const Duration(days: 7));

    final out = <({String seasonType, String week})>[];
    for (final rawSection in calendar) {
      if (rawSection is! Map<String, dynamic>) continue;
      final stVal = rawSection['value']?.toString().trim() ?? '';
      final entries = rawSection['entries'];
      if (stVal.isEmpty || entries is! List) continue;

      for (final rawEntry in entries) {
        if (rawEntry is! Map<String, dynamic>) continue;
        final weekVal = rawEntry['value']?.toString().trim() ?? '';
        if (weekVal.isEmpty) continue;
        if (stVal == currentSeasonType && weekVal == currentWeek) continue;

        final startUtc =
            DateTime.tryParse((rawEntry['startDate'] as String?) ?? '')
                ?.toUtc();
        final endUtc =
            DateTime.tryParse((rawEntry['endDate'] as String?) ?? '')?.toUtc();
        if (startUtc == null || endUtc == null) continue;

        // Include weeks that overlap [nowUtc, nowUtc + 7d].
        if (endUtc.isBefore(nowUtc) || startUtc.isAfter(windowEndUtc)) {
          continue;
        }
        final pair = (seasonType: stVal, week: weekVal);
        if (!out.contains(pair)) {
          out.add(pair);
          if (out.length >= maxExtraWeeks) return out;
        }
      }
    }
    return out;
  }

  Future<List<SportEvent>> _fetchCompetitionDate(
    http.Client client,
    EspnCompetitionConfig cfg, {
    required String dateToken,
    required DateTime nowUtc,
  }) async {
    final uri = Uri.parse(
      'https://site.api.espn.com/apis/site/v2/sports/${cfg.slug}/scoreboard?dates=$dateToken',
    );
    try {
      final resp = await _gatedGet(client, uri, headers: sportsHeaders);
      if (resp.statusCode != 200) return const [];
      final decoded = await _decodeJsonOffMainThread(_decodeUtf8Body(resp));
      if (decoded is! Map<String, dynamic>) return const [];
      return parseEspnScoreboardJson(
        decoded,
        competitionLabel: cfg.label,
        sport: cfg.sport,
        slug: cfg.slug,
        nowUtc: nowUtc,
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/sports_events_service.dart: swallowed error', e, st);
      return const [];
    }
  }

  static List<String> _extractUpcomingCalendarDates(
    Map<String, dynamic> payload, {
    required DateTime nowUtc,
    required List<SportEvent> existingEvents,
    int maxExtraDays = 3,
  }) {
    final leagues = payload['leagues'];
    if (leagues is! List || leagues.isEmpty) return const [];
    final league = leagues.first;
    if (league is! Map<String, dynamic>) return const [];
    final calendar = league['calendar'];
    if (calendar is! List || calendar.isEmpty) return const [];

    final coveredDays = <String>{
      for (final e in existingEvents) _yyyyMmDd(e.startTimeUtc),
    };
    final todayUtc = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day);
    final windowEndUtc = todayUtc.add(const Duration(days: 7));

    final tokens = <String>[];
    for (final rawEntry in calendar) {
      if (rawEntry is! String) continue;
      final parsed = DateTime.tryParse(rawEntry)?.toUtc();
      if (parsed == null) continue;
      final dayOnly = DateTime.utc(parsed.year, parsed.month, parsed.day);
      if (dayOnly.isBefore(todayUtc) || dayOnly.isAfter(windowEndUtc)) {
        continue;
      }
      final token = _yyyyMmDd(dayOnly);
      if (coveredDays.contains(token) || tokens.contains(token)) continue;
      tokens.add(token);
      if (tokens.length >= maxExtraDays) break;
    }
    return tokens;
  }

  static String _yyyyMmDd(DateTime utc) {
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }

  static String? _normalizeHttpsUrl(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://')) {
      return 'https://${trimmed.substring(7)}';
    }
    return trimmed;
  }

  static String? _extractLeagueDarkLogo(
    Map<String, dynamic> payload,
    String competitionLabel,
  ) {
    final leagues = payload['leagues'];
    if (leagues is List && leagues.isNotEmpty) {
      final first = leagues.first;
      if (first is Map<String, dynamic>) {
        final logos = first['logos'];
        if (logos is List && logos.isNotEmpty) {
          String? darkHref;
          String? fallbackHref;
          for (final item in logos) {
            if (item is! Map<String, dynamic>) continue;
            final href = _normalizeHttpsUrl(item['href'] as String?);
            if (href == null) continue;
            fallbackHref ??= href;
            final rel = item['rel'];
            if (rel is List &&
                rel.any((r) => r.toString().toLowerCase() == 'dark')) {
              darkHref = href;
              break;
            }
          }
          if (darkHref != null) return darkHref;
          if (fallbackHref != null) return fallbackHref;
        }
      }
    }
    return SportsBrandingCatalog.lookupCompetitionLogo(
      normalizeSearchText(competitionLabel),
    );
  }

  static String? _extractTeamLogo(
    Map<String, dynamic>? teamMap,
    String teamName,
    SportKind sport,
  ) {
    final direct = _normalizeHttpsUrl(teamMap?['logo'] as String?);
    if (direct != null) return direct;
    final logos = teamMap?['logos'];
    if (logos is List) {
      for (final item in logos) {
        if (item is Map<String, dynamic>) {
          final href = _normalizeHttpsUrl(item['href'] as String?);
          if (href != null) return href;
        }
      }
    }
    final canonical = canonicalTeamName(teamName);
    return SportsBrandingCatalog.lookupTeam(canonical, sport)?.logoUrl;
  }

  static String? _normalizeClubColorHex(
    Object? primaryRaw,
    Object? altRaw,
    String? fallbackHex,
  ) {
    String? clean(Object? raw) {
      if (raw == null) return null;
      final s = raw.toString().trim().replaceAll('#', '').toUpperCase();
      if (!_hex6Regex.hasMatch(s)) return null;
      return s;
    }

    bool isExtremeNeutral(String hex) =>
        hex == '000000' || hex == 'FFFFFF' || hex == '111111' || hex == '0A0A0A';

    final p = clean(primaryRaw);
    if (p != null && !isExtremeNeutral(p)) return p;
    final a = clean(altRaw);
    if (a != null && !isExtremeNeutral(a)) return a;
    if (fallbackHex != null) return fallbackHex;
    return p;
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

    final cleanCompetition = sanitizeDisplayText(competitionLabel);
    final leagueLogoUrl = _extractLeagueDarkLogo(payload, cleanCompetition);
    final out = <SportEvent>[];
    const maxFuture = Duration(days: 7);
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

      final venueMap = (selectedComp?['venue'] as Map<String, dynamic>?) ??
          (raw['circuit'] as Map<String, dynamic>?);
      final rawVenue = sanitizeDisplayText((venueMap?['fullName'] as String?) ?? '');
      final venue = rawVenue.isNotEmpty ? rawVenue : null;

      final rawEspnBroadcasts = _extractEspnBroadcastNames(selectedComp);
      final officialBroadcasts = resolveOfficialBroadcasts(
        rawEspnBroadcasts: rawEspnBroadcasts,
        competitionLabel: cleanCompetition,
        sport: sport,
        slug: slug,
      );

      final isTournamentEvent = sport == SportKind.motorsport ||
          slug.startsWith('tennis/') ||
          slug.startsWith('mma/');
      if (isTournamentEvent) {
        final rawName = sanitizeDisplayText(
          (raw['shortName'] as String?) ?? (raw['name'] as String?) ?? '',
        );
        final fullName = sanitizeDisplayText(
          (raw['name'] as String?) ?? rawName,
        );
        final rawSessionType = sport == SportKind.motorsport
            ? ((selectedComp?['type'] as Map<String, dynamic>?)?['text']
                as String?)
            : null;
        final sessionType = rawSessionType != null
            ? sanitizeDisplayText(rawSessionType)
            : null;
        final baseName = sport == SportKind.motorsport ? rawName : fullName;
        final title = (sessionType != null &&
                sessionType.isNotEmpty &&
                !baseName.toLowerCase().contains(sessionType.toLowerCase()))
            ? '$baseName · $sessionType'
            : (baseName.isNotEmpty ? baseName : cleanCompetition);
        final queryHint = switch (slug) {
          'racing/f1' => 'F1',
          'mma/ufc' => 'UFC',
          'tennis/atp' || 'tennis/wta' => 'Tenis',
          _ => cleanCompetition,
        };
        out.add(
          SportEvent(
            id: id,
            sport: sport,
            source: SportEventSource.espn,
            competition: cleanCompetition,
            competitionLogoUrl: leagueLogoUrl,
            title: title,
            statusDetail: statusDetail,
            venue: venue,
            startTimeUtc: startUtc,
            endTimeUtc: startUtc.add(const Duration(hours: 3)),
            status: status,
            officialBroadcasts: officialBroadcasts,
            searchQuery: queryHint,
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

      final homeName = sanitizeDisplayText(
        (homeTeamMap?['shortDisplayName'] as String?) ??
            (homeTeamMap?['displayName'] as String?) ??
            '',
      );
      final awayName = sanitizeDisplayText(
        (awayTeamMap?['shortDisplayName'] as String?) ??
            (awayTeamMap?['displayName'] as String?) ??
            '',
      );
      final rawHomeFull =
          sanitizeDisplayText((homeTeamMap?['displayName'] as String?) ?? '');
      final rawAwayFull =
          sanitizeDisplayText((awayTeamMap?['displayName'] as String?) ?? '');
      final homeFullName = rawHomeFull.isNotEmpty ? rawHomeFull : homeName;
      final awayFullName = rawAwayFull.isNotEmpty ? rawAwayFull : awayName;

      final fallbackTitle = sanitizeDisplayText(
        (raw['name'] as String?) ?? (raw['shortName'] as String?) ?? '',
      );
      final title = (homeName.isNotEmpty && awayName.isNotEmpty)
          ? '$homeName - $awayName'
          : (fallbackTitle.isNotEmpty ? fallbackTitle : cleanCompetition);

      final homeBrand = SportsBrandingCatalog.lookupTeam(
        canonicalTeamName(homeFullName),
        sport,
      );
      final awayBrand = SportsBrandingCatalog.lookupTeam(
        canonicalTeamName(awayFullName),
        sport,
      );

      final homeLogo = _extractTeamLogo(homeTeamMap, homeFullName, sport);
      final awayLogo = _extractTeamLogo(awayTeamMap, awayFullName, sport);
      final rawHomeAbbr = (homeTeamMap?['abbreviation'] as String?)?.trim();
      final rawAwayAbbr = (awayTeamMap?['abbreviation'] as String?)?.trim();
      final homeAbbr = (rawHomeAbbr != null && rawHomeAbbr.isNotEmpty)
          ? rawHomeAbbr.toUpperCase()
          : (homeBrand?.abbr ??
              (homeFullName.isNotEmpty
                  ? SportsBrandingCatalog.buildMonogram(homeFullName)
                  : null));
      final awayAbbr = (rawAwayAbbr != null && rawAwayAbbr.isNotEmpty)
          ? rawAwayAbbr.toUpperCase()
          : (awayBrand?.abbr ??
              (awayFullName.isNotEmpty
                  ? SportsBrandingCatalog.buildMonogram(awayFullName)
                  : null));
      final homeColor = _normalizeClubColorHex(
        homeTeamMap?['color'],
        homeTeamMap?['alternateColor'],
        homeBrand?.colorHex,
      );
      final awayColor = _normalizeClubColorHex(
        awayTeamMap?['color'],
        awayTeamMap?['alternateColor'],
        awayBrand?.colorHex,
      );

      final homeScore = _cleanScore(home?['score']);
      final awayScore = _cleanScore(away?['score']);
      final homeTeamId = homeTeamMap?['id']?.toString().trim();
      final awayTeamId = awayTeamMap?['id']?.toString().trim();
      final homeRecord = _extractEspnCompetitorRecord(home);
      final awayRecord = _extractEspnCompetitorRecord(away);
      final homeForm = _extractEspnCompetitorForm(home);
      final awayForm = _extractEspnCompetitorForm(away);

      final duration = slug == 'football/nfl'
          ? const Duration(hours: 3, minutes: 15)
          : (sport == SportKind.basketball
              ? const Duration(hours: 2, minutes: 30)
              : const Duration(hours: 2));

      out.add(
        SportEvent(
          id: id,
          sport: sport,
          source: SportEventSource.espn,
          competition: cleanCompetition,
          competitionLogoUrl: leagueLogoUrl,
          espnSlug: slug,
          title: title,
          homeTeam: homeFullName.isNotEmpty ? homeFullName : null,
          awayTeam: awayFullName.isNotEmpty ? awayFullName : null,
          homeTeamId:
              (homeTeamId != null && homeTeamId.isNotEmpty) ? homeTeamId : null,
          awayTeamId:
              (awayTeamId != null && awayTeamId.isNotEmpty) ? awayTeamId : null,
          homeAbbr: homeAbbr,
          awayAbbr: awayAbbr,
          homeLogoUrl: homeLogo,
          awayLogoUrl: awayLogo,
          homeColorHex: homeColor,
          awayColorHex: awayColor,
          homeScore: homeScore,
          awayScore: awayScore,
          homeRecord: homeRecord,
          awayRecord: awayRecord,
          homeForm: homeForm,
          awayForm: awayForm,
          statusDetail: statusDetail,
          venue: venue,
          startTimeUtc: startUtc,
          endTimeUtc: startUtc.add(duration),
          status: status,
          officialBroadcasts: officialBroadcasts,
          searchQuery: homeName.isNotEmpty ? homeName : cleanCompetition,
        ),
      );
    }
    return out;
  }

  static String? _extractEspnCompetitorRecord(
    Map<String, dynamic>? competitor,
  ) {
    final rawRecords = competitor?['records'];
    if (rawRecords is! List || rawRecords.isEmpty) return null;
    String? fallback;
    for (final item in rawRecords) {
      if (item is! Map<String, dynamic>) continue;
      final summary = (item['summary'] as String?)?.trim();
      if (summary == null || summary.isEmpty) continue;
      fallback ??= summary;
      final type = (item['type'] as String? ?? '').toLowerCase();
      final name = (item['name'] as String? ?? '').toLowerCase();
      if (type == 'total' || name == 'overall') {
        return summary;
      }
    }
    return fallback;
  }

  static String? _extractEspnCompetitorForm(
    Map<String, dynamic>? competitor,
  ) {
    final raw = (competitor?['form'] as String?)?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.toUpperCase();
  }

  static final RegExp _internalRadioBroadcastRegex = RegExp(
    r'^(?:eradm|espnr|sxm|sirius|siriusxm|wwr|westwood|radio|am\s*\d+|fm\s*\d+)$',
    caseSensitive: false,
  );

  static List<String> _extractEspnBroadcastNames(
    Map<String, dynamic>? selectedComp,
  ) {
    if (selectedComp == null) return const [];

    final streaming = <String>[];
    final tv = <String>[];
    final other = <String>[];
    final seen = <String>{};

    void addCandidate(String? rawName, {required int bucket}) {
      final clean = rawName?.trim() ?? '';
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (_internalRadioBroadcastRegex.hasMatch(lower) ||
          lower.contains('radio') ||
          lower.contains('sirius')) {
        return;
      }
      if (!seen.add(lower)) return;
      if (bucket == 0) {
        streaming.add(clean);
      } else if (bucket == 1) {
        tv.add(clean);
      } else {
        other.add(clean);
      }
    }

    // 1. geoBroadcasts (typed: Streaming / TV, national preferred)
    final rawGeo = selectedComp['geoBroadcasts'];
    if (rawGeo is List) {
      for (final raw in rawGeo) {
        if (raw is! Map<String, dynamic>) continue;
        final typeMap = raw['type'] as Map<String, dynamic>?;
        final typeShort =
            (typeMap?['shortName'] as String? ?? '').toLowerCase().trim();
        if (typeShort.contains('radio')) continue;
        final marketMap = raw['market'] as Map<String, dynamic>?;
        final marketType =
            (marketMap?['type'] as String? ?? '').toLowerCase().trim();
        final mediaMap = raw['media'] as Map<String, dynamic>?;
        final name = (mediaMap?['shortName'] as String?) ??
            (mediaMap?['name'] as String?);
        if (typeShort.contains('stream') || typeShort.contains('subscription')) {
          addCandidate(name, bucket: 0);
        } else if (typeShort.contains('tv')) {
          addCandidate(name, bucket: marketType == 'national' ? 1 : 2);
        } else {
          addCandidate(name, bucket: 2);
        }
      }
    }

    // 2. broadcasts (names[] list)
    final rawBroadcasts = selectedComp['broadcasts'];
    if (rawBroadcasts is List) {
      for (final raw in rawBroadcasts) {
        if (raw is! Map<String, dynamic>) continue;
        final market = (raw['market'] as String? ?? '').toLowerCase().trim();
        if (market == 'radio') continue;
        final names = raw['names'];
        if (names is List) {
          for (final n in names) {
            if (n is String) {
              addCandidate(n, bucket: market == 'national' ? 1 : 2);
            }
          }
        }
      }
    }

    return [...streaming, ...tv, ...other];
  }

  static String? _normalizeGlobalStreamingPlatform(String raw) {
    final norm = normalizeSearchText(raw);
    if (norm.isEmpty) return null;
    if (norm == 'netflix' || norm.startsWith('netflix ')) return 'Netflix';
    if (norm.contains('prime video') ||
        norm.contains('amazon prime') ||
        norm == 'amazon') {
      return 'Prime Video';
    }
    if (norm.contains('apple tv')) return 'Apple TV+';
    if (norm == 'dazn' || norm.startsWith('dazn ')) return raw.trim();
    if (norm == 'youtube' || norm == 'youtube tv') return 'YouTube';
    if (norm.contains('red bull tv') || norm.contains('redbull tv')) {
      return 'Red Bull TV';
    }
    if (norm == 'disney' || norm == 'disney plus' || raw.trim() == 'Disney+') {
      return 'Disney+';
    }
    if (norm == 'max' || norm == 'hbo max') return 'Max';
    if (norm.contains('nba league pass')) return 'NBA League Pass';
    if (norm.contains('f1 tv')) return 'F1 TV';
    if (norm.contains('uefa tv')) return 'UEFA.tv';
    if (norm == 'twitch') return 'Twitch';
    return null;
  }

  /// Resolves clean, actionable official broadcast outlets for a sports event:
  /// 1. Preserves global streaming platforms returned by ESPN (e.g. `Netflix`,
  ///    `Prime Video`, `Apple TV+`, `DAZN`, `YouTube`, `Red Bull TV`).
  /// 2. Falls back to Spain's official competition rights holders when ESPN
  ///    returns only US-local networks or an empty list.
  /// 3. Falls back to cleaned ESPN outlets when no competition mapping exists.
  static List<String> resolveOfficialBroadcasts({
    required List<String> rawEspnBroadcasts,
    required String competitionLabel,
    required SportKind sport,
    String slug = '',
  }) {
    final globalOutlets = <String>[];
    final seenGlobal = <String>{};
    for (final raw in rawEspnBroadcasts) {
      final global = _normalizeGlobalStreamingPlatform(raw);
      if (global != null && seenGlobal.add(global.toLowerCase())) {
        globalOutlets.add(global);
      }
    }
    if (globalOutlets.isNotEmpty) {
      return List<String>.unmodifiable(globalOutlets.take(2));
    }

    final comp = normalizeSearchText(competitionLabel);
    final s = slug.toLowerCase();
    final List<String> spainRights;
    if (s == 'soccer/esp.1' || comp.contains('laliga')) {
      spainRights = const ['Movistar+ LaLiga', 'DAZN LaLiga'];
    } else if (s == 'soccer/uefa.champions' ||
        s == 'soccer/uefa.europa' ||
        comp.contains('champions') ||
        comp.contains('europa') ||
        comp.contains('conference')) {
      spainRights = const ['Movistar+ Liga de Campeones'];
    } else if (s == 'soccer/esp.copa_del_rey' || comp.contains('copa del rey')) {
      spainRights = const ['La 1 / RTVE Play', 'Movistar+'];
    } else if (s == 'soccer/eng.1' || comp.contains('premier')) {
      spainRights = const ['DAZN'];
    } else if (s == 'soccer/ita.1' ||
        s == 'soccer/ger.1' ||
        comp.contains('serie a') ||
        comp.contains('bundesliga')) {
      spainRights = const ['DAZN'];
    } else if (s == 'racing/f1' || comp.contains('formula 1')) {
      spainRights = const ['DAZN F1'];
    } else if (comp.contains('motogp')) {
      spainRights = const ['DAZN MotoGP'];
    } else if (comp.contains('acb') || comp.contains('liga endesa')) {
      spainRights = const ['Movistar+ Deportes'];
    } else if (comp.contains('euroliga')) {
      spainRights = const ['Movistar+ Deportes'];
    } else if (s == 'basketball/nba' || comp == 'nba') {
      spainRights = const ['Movistar+ Deportes', 'NBA League Pass'];
    } else if (s == 'football/nfl' ||
        comp == 'nfl' ||
        sport == SportKind.americanFootball) {
      spainRights = const ['Movistar+ Deportes', 'DAZN NFL Game Pass'];
    } else if (s.startsWith('tennis/') ||
        comp.contains('tenis') ||
        comp == 'wta' ||
        comp == 'atp' ||
        sport == SportKind.tennis) {
      spainRights = const ['Movistar+ Deportes', 'Eurosport / Max'];
    } else if (s == 'mma/ufc' || comp.contains('ufc')) {
      spainRights = const ['Eurosport / Max'];
    } else if (comp.contains('padel') || sport == SportKind.padel) {
      spainRights = const ['Red Bull TV', 'Movistar+ Deportes'];
    } else {
      spainRights = const [];
    }

    if (spainRights.isNotEmpty) {
      return spainRights;
    }

    return List<String>.unmodifiable(rawEspnBroadcasts.take(2));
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

  /// Cross-references authoritative API events with local IPTV EPG programs
  /// and channels:
  /// - Links each API-verified event to exact local EPG channel matches (or
  ///   falls back to competition-specific sports channels when EPG hasn't listed
  ///   the fixture yet).
  /// - Deduplicates multi-version IPTV channels (e.g. DAZN 1 4K/FHD/HD/SD) into
  ///   a single logical channel entry per event.
  /// - Strictly API-first: never fabricates standalone event cards from random
  ///   EPG programs.
  static List<SportEvent> mergeApiAndEpgEvents({
    required List<SportEvent> apiEvents,
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    required DateTime nowUtc,
  }) {
    final maxEpgMs = nowUtc.add(const Duration(days: 7)).millisecondsSinceEpoch;
    final minEpgMs = nowUtc.subtract(const Duration(hours: 2)).millisecondsSinceEpoch;

    // 1. Pre-index every channel -> candidate sports EPG programs
    final entries = <_ChannelProgramEntry>[];

    for (final ch in channels) {
      final normKey = _channelGroupKey(ch);
      final progs = AppDatabase.lookupChannelPrograms(ch, sportsEpgWindowMap);
      if (progs.isEmpty) continue;
      for (final p in progs) {
        if (p.endUtcMs <= minEpgMs || p.startUtcMs > maxEpgMs) continue;
        if (isExcludedSportsProgram(p)) continue;

        final normTitle = normalizeSearchText(p.title);
        final normDesc =
            p.description != null ? normalizeSearchText(p.description!) : '';
        final combined = normDesc.isEmpty ? normTitle : '$normTitle $normDesc';
        entries.add(
          _ChannelProgramEntry(
            channel: ch,
            program: p,
            normalizedChannelKey: normKey,
            normalizedTitle: normTitle,
            paddedTitle: normTitle.isEmpty ? '' : ' $normTitle ',
            normalizedCombined: combined,
            paddedCombined: combined.isEmpty ? '' : ' $combined ',
          ),
        );
      }
    }

    final result = <SportEvent>[];
    final nowMs = nowUtc.millisecondsSinceEpoch;
    final maxLiveStartMs = nowMs + const Duration(minutes: 10).inMilliseconds;

    // 2. Cross-reference each authoritative API event against local EPG entries
    for (final apiEvent in apiEvents) {
      final matchedByGroup = <String, List<_ChannelProgramEntry>>{};
      final kickoffMs = apiEvent.startTimeUtc.millisecondsSinceEpoch;
      final minStartNormalMs =
          kickoffMs - const Duration(minutes: 60).inMilliseconds;
      final minStartExtendedMs =
          kickoffMs - const Duration(minutes: 90).inMilliseconds;
      final maxStartMs = kickoffMs + const Duration(minutes: 30).inMilliseconds;
      final minEndMs = kickoffMs + const Duration(minutes: 30).inMilliseconds;
      final minEndExtendedMs =
          kickoffMs + const Duration(minutes: 45).inMilliseconds;
      final compNorm = normalizeSearchText(apiEvent.competition);
      final isMotorsport = apiEvent.sport == SportKind.motorsport;
      final isMotoGp = isMotorsport && compNorm.contains('motogp');
      final gpTokens = isMotorsport
          ? _significantTokens(apiEvent.title)
              .where((t) =>
                  t != 'grand' &&
                  t != 'prix' &&
                  t != 'formula' &&
                  t != 'motogp')
              .toList(growable: false)
          : const <String>[];
      final singleTokens = (!isMotorsport && !apiEvent.hasMatchup)
          ? _significantTokens(apiEvent.title)
          : const <String>[];
      final homeMatcher = (!isMotorsport && apiEvent.hasMatchup)
          ? _prepareTeamMatcher(apiEvent.homeTeam!)
          : null;
      final awayMatcher = (!isMotorsport && apiEvent.hasMatchup)
          ? _prepareTeamMatcher(apiEvent.awayTeam!)
          : null;

      for (final entry in entries) {
        final prog = entry.program;
        // Strict kickoff alignment: reject delayed replays starting >30m after
        // kickoff, pre-game slots ending <30m after kickoff, and programs
        // starting >60m early unless they cover at least 45m of the event.
        if (prog.startUtcMs > maxStartMs ||
            prog.endUtcMs < minEndMs ||
            prog.startUtcMs < minStartExtendedMs) {
          continue;
        }
        if (prog.startUtcMs < minStartNormalMs &&
            prog.endUtcMs < minEndExtendedMs) {
          continue;
        }
        // When the fixture is LIVE right now, the EPG program MUST actually be
        // airing at nowUtc so a channel showing another show/replay is never
        // marked as a live feed for this event.
        if (apiEvent.isLive &&
            (prog.startUtcMs > maxLiveStartMs || prog.endUtcMs <= nowMs)) {
          continue;
        }
        final matched = _doesEpgEntryMatchPreparedEvent(
          apiEvent: apiEvent,
          entry: entry,
          compNorm: compNorm,
          isMotorsport: isMotorsport,
          isMotoGp: isMotoGp,
          gpTokens: gpTokens,
          singleTokens: singleTokens,
          homeMatcher: homeMatcher,
          awayMatcher: awayMatcher,
        );
        if (matched) {
          matchedByGroup
              .putIfAbsent(
                entry.normalizedChannelKey,
                () => <_ChannelProgramEntry>[],
              )
              .add(entry);
        }
      }

      final channelGroups = _buildChannelGroupsFromEntries(
        matchedByGroup,
        kickoffMs: kickoffMs,
        isDirectEpgMatch: true,
      );

      // Never fall back to arbitrary competition channels (e.g. random DAZN 1)
      // when the local EPG does not list this fixture: keep matchedChannels
      // empty so the UI clearly states "Sin canal en tu EPG" and displays
      // officialBroadcasts instead.
      final hasDirect = channelGroups.isNotEmpty;
      result.add(
        apiEvent.copyWith(
          source: hasDirect ? SportEventSource.hybrid : SportEventSource.espn,
          matchedChannels: channelGroups,
        ),
      );
    }

    // 3. Deterministic ordering:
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

  static String _channelGroupKey(Channel c) {
    final key = c.normalizedName.isNotEmpty
        ? c.normalizedName
        : ChannelNameNormalizer.normalize(c.name);
    return key.isNotEmpty ? key : c.name.toLowerCase().trim();
  }

  static List<SportChannelGroup> _buildChannelGroupsFromEntries(
    Map<String, List<_ChannelProgramEntry>> byGroup, {
    required int kickoffMs,
    required bool isDirectEpgMatch,
  }) {
    int compareAligned(_ChannelProgramEntry a, _ChannelProgramEntry b) {
      final distA = (a.program.startUtcMs - kickoffMs).abs();
      final distB = (b.program.startUtcMs - kickoffMs).abs();
      final distCmp = distA.compareTo(distB);
      if (distCmp != 0) return distCmp;
      // Tie-break: prefer broadcasts starting at/before kickoff, then longer slot
      final beforeA = a.program.startUtcMs <= kickoffMs ? 0 : 1;
      final beforeB = b.program.startUtcMs <= kickoffMs ? 0 : 1;
      final beforeCmp = beforeA.compareTo(beforeB);
      if (beforeCmp != 0) return beforeCmp;
      final durA = a.program.endUtcMs - a.program.startUtcMs;
      final durB = b.program.endUtcMs - b.program.startUtcMs;
      return durB.compareTo(durA);
    }

    final groups = <SportChannelGroup>[];
    for (final kv in byGroup.entries) {
      // Deduplicate channels when a single channel contributed >1 matched EPG slot
      final uniqueChannels = <String, Channel>{};
      for (final entry in kv.value) {
        final ch = entry.channel;
        final chKey = ch.id != null ? 'id:${ch.id}' : 'url:${ch.streamUrl}';
        uniqueChannels.putIfAbsent(chKey, () => ch);
      }
      final sorted = AppDatabase.sortChannelVariants(
        uniqueChannels.values.toList(),
      );
      if (sorted.isEmpty) continue;
      final primary = sorted.first;

      // Pick the EPG program closest to kickoff (preferring the primary channel)
      final primaryEntries = kv.value.where(
        (e) =>
            (primary.id != null && e.channel.id == primary.id) ||
            e.channel.streamUrl == primary.streamUrl,
      );
      final candidateEntries =
          primaryEntries.isNotEmpty ? primaryEntries : kv.value;
      var bestEntry = candidateEntries.first;
      for (final candidate in candidateEntries.skip(1)) {
        if (compareAligned(candidate, bestEntry) < 0) {
          bestEntry = candidate;
        }
      }

      groups.add(
        SportChannelGroup(
          normalizedKey: kv.key,
          displayName: cleanLogicalChannelName(primary.name, sorted.length),
          primaryChannel: primary,
          variants: sorted,
          matchedProgram: bestEntry.program,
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

  /// Cleans quality suffixes (`FHD`, `4K`, `HD`, `1080p`, etc.) and empty
  /// brackets (`()`, `[]`, `{}`) when displaying a logical channel title.
  static String cleanLogicalChannelName(String rawName, int variantCount) {
    final cleaned = ChannelNameNormalizer.cleanDisplayName(rawName);
    var result = cleaned;
    if (variantCount > 1) {
      result = result.replaceAll(_channelQualitySuffixRegex, '');
    }
    final sanitized = result
        .replaceAll(_emptyBracketsRegex, ' ')
        .replaceAll(_leadingSepRegex, '')
        .replaceAll(_trailingSepRegex, '')
        .replaceAll(_multiSpaceRegex, ' ')
        .trim();
    return sanitized.isNotEmpty ? sanitized : cleaned;
  }

  // =========================================================================
  // EPG FILTERING, TEAM NORMALIZATION & ALIAS MATCHING
  // =========================================================================

  static final RegExp _nonSportShowRegex = RegExp(
    r'\b(resumen|resumenes|highlights|tertulia|magazine|magazines|noticias|informativo|chiringuito|estudio estadio|dia despues|fiebre maldini|generacion nba|documental|reportaje|top goles|lo mejor de|teletienda|programacion|inside|post\s*partido|postpartido|diferido|redifusion|repeticion|reemision|sorteo|gala|rueda de prensa|entrevista|analisis|debate|game\s*day|total\s*access|good\s*morning\s*football|pre\s*game|post\s*game|countdown|replay|re\s*air|encore|classics?|rewind|recap|red\s*zone|nfl\s*live|nba\s*today|nba\s*countdown|first\s*take|sports\s*center|match\s*of\s*the\s*day)\b',
    caseSensitive: false,
  );

  static final RegExp _leadingYearPrefixRegex = RegExp(
    r'^\s*(19\d{2}|20\d{2})\s*([:\-–—])\s*(?:(20)?(\d{2})\b)?',
  );

  static final RegExp _atMatchupSeparatorRegex = RegExp(
    r'\s+at\s+',
    caseSensitive: false,
  );

  static final RegExp _pureDigitsRegex = RegExp(r'^\d+$');
  static final RegExp _shortSeasonTokenRegex = RegExp(r'^t\d{2}$');

  static const Set<String> _genericBlockNoiseTokens = {
    'en', 'directo', 'live', 'deporte', 'deportes', 'sports', 'sport',
    'partido', 'game', 'match', 'especial', 'cobertura', 'emision',
    'jornada', 'semana', 'week', 'ronda', 'round', 'playoff', 'playoffs',
    'regular', 'season', 'temporada', 'fase', 'grupos', 'octavos', 'cuartos',
    'semifinal', 'semifinales', 'final', 'finales', 'finals', 'sunday',
    'monday', 'thursday', 'friday', 'saturday', 'night', 'afternoon',
    'christmas', 'ea', 'santander', 'uefa', 'fifa', 'fiba', 'movistar',
    'dazn', 'espn', 'eurosport', 'tv', 'canal', 'm', 'plus', 'uhd', '4k',
    'fhd', 'hd', 'sd', 'de', 'del', 'la', 'el', 'los', 'las', 'y', 'the',
    'of', 'league', 'liga', 'copa', 'cup', 'torneo', 'pro',
  };

  static const Map<SportKind, Set<String>> _genericBlockSportTokens = {
    SportKind.football: {
      'futbol', 'football', 'soccer', 'laliga', 'champions', 'europa',
      'premier', 'serie', 'a', 'bundesliga', 'supercopa', 'eurocopa',
      'mundial', 'conference', 'nations', 'rey',
    },
    SportKind.basketball: {
      'baloncesto', 'basket', 'basketball', 'nba', 'acb', 'endesa',
      'euroliga', 'euroleague', 'eurobasket',
    },
    SportKind.americanFootball: {
      'nfl', 'football', 'americano', 'american', 'super', 'bowl', 'futbol',
    },
    SportKind.tennis: {
      'tenis', 'tennis', 'atp', 'wta', 'open', 'wimbledon', 'roland', 'garros',
      'davis', 'masters',
    },
    SportKind.padel: {
      'padel', 'premier', 'hexagon', 'fip',
    },
    SportKind.motorsport: {
      'f1', 'formula', 'motogp', 'moto', 'gp', 'motor', 'gran', 'premio',
      'grand', 'prix',
    },
    SportKind.other: {
      'ufc', 'mma', 'boxeo', 'ciclismo',
    },
  };

  static bool _hasOlderArchiveYear(String rawTitle, int eventYear) {
    final match = _leadingYearPrefixRegex.firstMatch(rawTitle);
    if (match == null) return false;
    final year = int.tryParse(match.group(1)!);
    if (year == null || year >= eventYear) return false;
    final sep = match.group(2);
    final trailingTwoDigits = match.group(4);
    // Permit cross-year season tags like "2025-26 NBA: ..." during 2026,
    // while rejecting archive games like "2025: Rams at Seahawks".
    if (sep != ':' &&
        trailingTwoDigits != null &&
        year == eventYear - 1 &&
        int.tryParse(trailingTwoDigits) == (eventYear % 100)) {
      return false;
    }
    return true;
  }

  static bool _isGenericCompetitionBlockTitle(
    String rawTitle,
    String normalizedTitle,
    SportEvent apiEvent,
    String compNorm,
  ) {
    if (normalizedTitle.isEmpty) return false;
    if (_nonSportShowRegex.hasMatch(normalizedTitle) ||
        _previaWordRegex.hasMatch(normalizedTitle)) {
      return false;
    }
    if (_matchupSeparatorRegex.hasMatch(rawTitle) ||
        _atMatchupSeparatorRegex.hasMatch(rawTitle)) {
      return false;
    }

    final tokens = normalizedTitle
        .split(' ')
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return false;

    final sportTokens = _genericBlockSportTokens[apiEvent.sport] ?? const {};
    final compTokens = compNorm
        .split(' ')
        .where((t) => t.isNotEmpty && !_genericBlockNoiseTokens.contains(t))
        .toSet();

    // Prevent bare Spanish "Fútbol" from acting as a generic NFL block.
    if (apiEvent.sport == SportKind.americanFootball &&
        tokens.contains('futbol') &&
        !tokens.contains('americano') &&
        !tokens.contains('nfl')) {
      return false;
    }

    var hasSportOrCompAnchor = false;
    for (final tok in tokens) {
      if (_pureDigitsRegex.hasMatch(tok) ||
          _shortSeasonTokenRegex.hasMatch(tok)) {
        continue;
      }
      final isAnchor = sportTokens.contains(tok) || compTokens.contains(tok);
      if (isAnchor) {
        hasSportOrCompAnchor = true;
        continue;
      }
      if (!_genericBlockNoiseTokens.contains(tok)) {
        return false;
      }
    }
    return hasSportOrCompAnchor;
  }

  static final RegExp _minorNoiseSportRegex = RegExp(
    r'\b(snooker|dardos|darts|hipica|caballos|poker|esqui|biatlon|curling|petanca|pesca|caza|tenis de mesa|ping pong|futbol sala|futsal|primera rfef|segunda rfef|tercera rfef|hypermotion|sub\s*21|sub\s*19|sub\s*17|juvenil|amistoso|challenger|itf)\b',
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
    final normFull = normalizeSearchText(
      '${program.title} ${program.description ?? ''}',
    );

    if (_minorNoiseSportRegex.hasMatch(normFull)) {
      return true;
    }

    final hasMatchup = _matchupSeparatorRegex.hasMatch(program.title);
    if (_nonSportShowRegex.hasMatch(normTitle)) {
      return true;
    }
    // Exclude standalone "Previa" studio programs when there is no actual match
    if (_previaWordRegex.hasMatch(normTitle) && !hasMatchup) {
      return true;
    }
    return false;
  }

  /// Returns true when an EPG program is a genuine major live/upcoming sports
  /// event eligible to appear as its own card (even when not in ESPN).
  ///
  /// Premier Padel / Pádel events are accepted even when EPG providers omit the
  /// literal `DIRECTO` prefix (while still rejecting replays/magazines).
  static bool isEpgDirectoSportsEvent(EpgProgram program) {
    if (isExcludedSportsProgram(program)) return false;

    final cat = normalizeSearchText(program.category ?? '');
    final normFull = normalizeSearchText(
      '${program.title} ${program.description ?? ''}',
    );
    final isPadel = _isPadelText(normFull);
    final isSportsCat = cat.contains('sport') ||
        cat.contains('deport') ||
        cat.contains('futbol') ||
        cat.contains('baloncesto') ||
        cat.contains('padel') ||
        cat.contains('motor');
    final hasDirecto = _directoAnywhereRegex.hasMatch(program.title);

    if (!hasDirecto && !isPadel) return false;
    if (!isSportsCat &&
        !isPadel &&
        !_looksSportsTitle(normalizeSearchText(program.title))) {
      return false;
    }

    // Reject bare generic titles like "DIRECTO Deportes" or "DIRECTO"
    final stripped = stripDirectoNoise(program.title);
    if (stripped.length < 4) return false;
    final normStripped = normalizeSearchText(stripped);
    if (const {
      'deportes', 'sports', 'directo', 'futbol', 'baloncesto', 'motor', 'padel',
    }.contains(normStripped)) {
      return false;
    }
    return true;
  }

  static bool _isPadelText(String norm) {
    return norm.contains('premier padel') ||
        norm.contains('hexagon cup') ||
        norm.contains('world padel') ||
        norm.contains('fip platinum') ||
        norm.contains('fip gold') ||
        norm.contains('fip finals') ||
        _padelWordRegex.hasMatch(norm);
  }

  static bool _looksSportsTitle(String norm) {
    return _isPadelText(norm) ||
        norm.contains('euroliga') ||
        norm.contains('liga') ||
        norm.contains('copa') ||
        norm.contains('champions') ||
        norm.contains('nba') ||
        norm.contains('acb') ||
        norm.contains('tenis') ||
        norm.contains('atp') ||
        norm.contains('wta') ||
        norm.contains('f1') ||
        norm.contains('formula 1') ||
        norm.contains('motogp') ||
        norm.contains('ufc') ||
        norm.contains('boxeo') ||
        norm.contains('tour de') ||
        norm.contains('vuelta a') ||
        norm.contains('giro de') ||
        norm.contains('baloncesto') ||
        norm.contains('futbol');
  }

  static bool _doesEpgEntryMatchPreparedEvent({
    required SportEvent apiEvent,
    required _ChannelProgramEntry entry,
    required String compNorm,
    required bool isMotorsport,
    required bool isMotoGp,
    required List<String> gpTokens,
    required List<String> singleTokens,
    required _PreparedTeamMatcher? homeMatcher,
    required _PreparedTeamMatcher? awayMatcher,
  }) {
    // 0. Reject explicit archive broadcasts from a previous year (e.g. "2025: ..." in 2026)
    if (_hasOlderArchiveYear(entry.program.title, apiEvent.startTimeUtc.year)) {
      return false;
    }

    // 1. Motorsport (F1 / MotoGP) matching
    if (isMotorsport) {
      final text = entry.normalizedCombined;
      if (isMotoGp) {
        final matchesMoto = text.contains('motogp') ||
            text.contains('moto gp') ||
            entry.normalizedChannelKey.contains('motogp');
        if (!matchesMoto) return false;
      } else {
        final isF1 = text.contains('f1') ||
            text.contains('formula 1') ||
            text.contains('gran premio') ||
            text.contains('grand prix');
        if (!isF1) return false;
      }

      if (gpTokens.isEmpty) return true;
      return gpTokens.any(text.contains) ||
          entry.normalizedChannelKey.contains(isMotoGp ? 'motogp' : 'f1');
    }

    // 2. Single-entity events (UFC, ATP/WTA Tennis) matching
    if (!apiEvent.hasMatchup) {
      final text = entry.normalizedCombined;
      if (compNorm.contains('ufc')) {
        return text.contains('ufc');
      }
      if (compNorm.contains('tenis') || compNorm.contains('wta')) {
        final isTennis = text.contains('tenis') ||
            text.contains('atp') ||
            text.contains('wta') ||
            text.contains('open') ||
            text.contains('wimbledon') ||
            text.contains('roland garros');
        if (!isTennis) return false;
        return singleTokens.isEmpty || singleTokens.any(text.contains);
      }
      return false;
    }

    // 3. Team-vs-team matching: require both teams in the EPG title first;
    // only fall back to description when the title is a generic competition
    // broadcast block (e.g. "NFL Football", "DIRECTO NFL", "Fútbol LaLiga").
    if (homeMatcher == null || awayMatcher == null) return false;
    if (homeMatcher.matchesPadded(entry.paddedTitle) &&
        awayMatcher.matchesPadded(entry.paddedTitle)) {
      return true;
    }
    if (!_isGenericCompetitionBlockTitle(
      entry.program.title,
      entry.normalizedTitle,
      apiEvent,
      compNorm,
    )) {
      return false;
    }
    return homeMatcher.matchesPadded(entry.paddedCombined) &&
        awayMatcher.matchesPadded(entry.paddedCombined);
  }

  static const Map<int, String> _accentReplacements = {
    0x00E1: 'a', 0x00E0: 'a', 0x00E4: 'a', 0x00E2: 'a', 0x00E3: 'a',
    0x00E9: 'e', 0x00E8: 'e', 0x00EB: 'e', 0x00EA: 'e',
    0x00ED: 'i', 0x00EC: 'i', 0x00EF: 'i', 0x00EE: 'i',
    0x00F3: 'o', 0x00F2: 'o', 0x00F6: 'o', 0x00F4: 'o', 0x00F5: 'o',
    0x00FA: 'u', 0x00F9: 'u', 0x00FC: 'u', 0x00FB: 'u',
    0x00F1: 'n', 0x00E7: 'c', 0x00DF: 'ss',
  };

  /// Normalizes free text: lowercases, removes accents/diacritics, and collapses
  /// punctuation to single spaces.
  static String normalizeSearchText(String raw) {
    if (raw.isEmpty) return '';
    final lower = raw.toLowerCase();
    var hasNonAscii = false;
    for (var i = 0; i < lower.length; i++) {
      if (lower.codeUnitAt(i) > 0x7F) {
        hasNonAscii = true;
        break;
      }
    }
    String folded;
    if (!hasNonAscii) {
      folded = lower;
    } else {
      final sb = StringBuffer();
      for (var i = 0; i < lower.length; i++) {
        final code = lower.codeUnitAt(i);
        final repl = code > 0x7F ? _accentReplacements[code] : null;
        if (repl != null) {
          sb.write(repl);
        } else {
          sb.writeCharCode(code);
        }
      }
      folded = sb.toString();
    }
    return folded
        .replaceAll(_nonAlphaNumSearchRegex, ' ')
        .replaceAll(_whitespaceRegex, ' ')
        .trim();
  }

  static const Map<String, List<String>> _canonicalTeamAliases = {
    // LaLiga & Dual-Sport Spanish clubs
    'real madrid': [
      'real madrid',
      'real madrid baloncesto',
      'r madrid',
      'rmadrid',
    ],
    'barcelona': [
      'barcelona',
      'fc barcelona',
      'fc barcelona basquet',
      'barca',
      'barca basket',
      'fcb',
    ],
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
    'valencia': ['valencia', 'valencia basket', 'valencia bc'],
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
    'elche': ['elche', 'elche cf'],
    'levante': ['levante', 'levante ud'],
    'deportivo': ['deportivo', 'deportivo la coruna', 'depor'],
    'malaga': ['malaga', 'malaga cf'],
    'racing santander': ['racing santander', 'racing de santander', 'racing'],
    'cadiz': ['cadiz', 'cadiz cf'],
    'granada': ['granada', 'granada cf'],
    'almeria': ['almeria', 'ud almeria'],
    'real oviedo': ['real oviedo', 'oviedo'],
    'sporting gijon': ['sporting gijon', 'sporting de gijon'],
    'tenerife': [
      'tenerife',
      'cd tenerife',
      'la laguna tenerife',
      'la laguna tfe',
      'lenovo tenerife',
      'll tenerife',
      'cb canarias',
    ],
    'eibar': ['eibar', 'sd eibar'],
    'cordoba': ['cordoba', 'cordoba cf'],
    'albacete': ['albacete', 'albacete balompie'],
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
    'brighton': ['brighton', 'brighton hove albion', 'brighton and hove albion'],
    'bournemouth': ['bournemouth', 'afc bournemouth'],
    'brentford': ['brentford'],
    'crystal palace': ['crystal palace'],
    'everton': ['everton'],
    'fulham': ['fulham'],
    'leeds united': ['leeds', 'leeds united'],
    'sunderland': ['sunderland'],
    'psg': ['psg', 'paris saint germain', 'paris sg', 'paris st germain'],
    'marseille': ['marseille', 'olympique marseille', 'marsella'],
    'lyon': ['lyon', 'olympique lyonnais'],
    'monaco': ['monaco', 'as monaco', 'as monaco basket'],
    'lille': ['lille', 'losc lille'],
    'lens': ['lens', 'rc lens'],
    'bayern munich': ['bayern munich', 'bayern munchen', 'fc bayern', 'bayern'],
    'borussia dortmund': ['borussia dortmund', 'b dortmund', 'dortmund', 'bvb'],
    'bayer leverkusen': ['bayer leverkusen', 'leverkusen'],
    'rb leipzig': ['rb leipzig', 'leipzig'],
    'eintracht frankfurt': ['eintracht frankfurt', 'frankfurt', 'eintracht'],
    'stuttgart': ['stuttgart', 'vfb stuttgart'],
    'freiburg': ['freiburg', 'sc freiburg', 'friburgo'],
    'inter': ['inter milan', 'internazionale', 'inter de milan', 'inter'],
    'milan': ['ac milan', 'milan'],
    'juventus': ['juventus', 'juve'],
    'napoli': ['napoli', 'napoles'],
    'roma': ['as roma', 'roma'],
    'atalanta': ['atalanta'],
    'lazio': ['lazio', 'ss lazio'],
    'fiorentina': ['fiorentina'],
    'bologna': ['bologna', 'bolonia'],
    'como': ['como', 'como 1907'],
    'benfica': ['benfica', 'sl benfica'],
    'porto': ['porto', 'fc porto', 'oporto'],
    'sporting cp': ['sporting cp', 'sporting lisboa', 'sporting portugal'],
    'ajax': ['ajax', 'ajax amsterdam'],
    'psv': ['psv', 'psv eindhoven'],
    'feyenoord': ['feyenoord', 'feyenoord rotterdam'],
    'galatasaray': ['galatasaray'],
    'fenerbahce': [
      'fenerbahce',
      'fenerbahce beko',
      'fenerbahce beko istanbul',
      'fenerbahce tarfin istanbul',
    ],
    'besiktas': [
      'besiktas',
      'besiktas fuzul istanbul',
      'besiktas basket',
    ],
    'olympiacos': [
      'olympiacos',
      'olympiakos',
      'olympiacos piraeus',
      'olympiacos bc',
    ],
    'panathinaikos': [
      'panathinaikos',
      'panathinaikos aktor',
      'panathinaikos aktor athens',
      'panathinaikos bc',
    ],
    // EuroLeague, EuroCup & Liga Endesa ACB Basketball clubs
    'virtus bologna': [
      'virtus',
      'virtus bologna',
      'virtus bolonia',
      'virtus segafredo',
      'virtus segafredo bologna',
    ],
    'baskonia': [
      'baskonia',
      'kosner baskonia',
      'kosner baskonia vitoria gasteiz',
      'cazoo baskonia',
      'saski baskonia',
      'baskonia vitoria',
    ],
    'olimpia milano': [
      'olimpia milano',
      'olimpia milan',
      'armani milan',
      'armani milano',
      'armani olimpia milan',
      'ea7 milan',
      'ea7 emporio armani milan',
      'ea7 emporio armani milano',
    ],
    'anadolu efes': [
      'anadolu efes',
      'anadolu efes istanbul',
      'efes',
      'efes istanbul',
    ],
    'crvena zvezda': [
      'crvena zvezda',
      'crvena zvezda meridianbet',
      'crvena zvezda meridianbet belgrade',
      'estrella roja',
      'red star',
      'red star belgrade',
    ],
    'partizan': [
      'partizan',
      'partizan belgrade',
      'partizan belgrado',
      'partizan mozzart bet',
      'partizan mozzart bet belgrade',
    ],
    'maccabi tel aviv': [
      'maccabi',
      'maccabi tel aviv',
      'maccabi playtika',
      'maccabi playtika tel aviv',
      'maccabi rapyd tel aviv',
    ],
    'hapoel tel aviv': [
      'hapoel tel aviv',
      'hapoel ibi tel aviv',
      'hapoel tlv',
    ],
    'zalgiris': ['zalgiris', 'zalgiris kaunas'],
    'asvel': [
      'asvel',
      'ldlc asvel',
      'ldlc asvel villeurbanne',
      'asvel villeurbanne',
    ],
    'paris basketball': ['paris basketball', 'paris basket', 'paris'],
    'dubai basketball': ['dubai', 'dubai basketball', 'dubai bc'],
    'unicaja': ['unicaja', 'unicaja malaga', 'baloncesto malaga'],
    'joventut': [
      'joventut',
      'asisa joventut',
      'joventut badalona',
      'club joventut badalona',
      'penya',
    ],
    'gran canaria': [
      'gran canaria',
      'dreamland gran canaria',
      'cb gran canaria',
    ],
    'manresa': ['manresa', 'baxi manresa', 'basquet manresa', 'kids us manresa'],
    'zaragoza': [
      'zaragoza',
      'casademont zaragoza',
      'casademont zgz',
      'basket zaragoza',
    ],
    'coruna': ['coruna', 'leyma coruna', 'basquet coruna'],
    'san pablo burgos': [
      'san pablo burgos',
      'recoletas salud',
      'recoletas salud san pablo burgos',
      'cb san pablo burgos',
    ],
    'bilbao': ['bilbao', 'surne bilbao', 'bilbao basket', 'surne bilbao basket'],
    'breogan': ['breogan', 'rio breogan', 'cb breogan'],
    'murcia': ['murcia', 'ucam murcia', 'cb murcia'],
    'andorra': ['andorra', 'morabanc andorra', 'morabanc and', 'bc andorra'],
    'obradoiro': ['obradoiro', 'monbus obradoiro', 'monbus obra'],
    'lleida': ['lleida', 'ilerna lleida', 'hiopos lleida', 'forca lleida'],
    'girona basket': ['fiatc girona', 'basquet girona'],
    'hapoel jerusalem': [
      'hapoel jerusalem',
      'hapoel midtown jerusalem',
      'hapoel jlm',
    ],
    'turk telekom': ['turk telekom', 'turk telekom ankara'],
    'reyer venice': ['reyer venice', 'umana reyer venice', 'reyer venezia'],
    'buducnost': ['buducnost', 'buducnost voli', 'buducnost voli podgorica'],
    'cedevita olimpija': [
      'cedevita',
      'cedevita olimpija',
      'cedevita olimpija ljubljana',
    ],
    'ulm': ['ulm', 'ratiopharm ulm'],
    // NBA
    'lakers': ['los angeles lakers', 'la lakers', 'lakers'],
    'clippers': ['los angeles clippers', 'la clippers', 'clippers'],
    'warriors': ['golden state warriors', 'gs warriors', 'warriors'],
    'celtics': ['boston celtics', 'celtics'],
    'knicks': ['new york knicks', 'ny knicks', 'knicks'],
    'nets': ['brooklyn nets', 'nets'],
    'hornets': ['charlotte hornets', 'hornets'],
    'heat': ['miami heat', 'heat'],
    'bulls': ['chicago bulls', 'bulls'],
    'bucks': ['milwaukee bucks', 'bucks'],
    'nuggets': ['denver nuggets', 'nuggets'],
    'mavericks': ['dallas mavericks', 'mavericks', 'mavs'],
    'thunder': ['oklahoma city thunder', 'okc thunder', 'thunder'],
    'suns': ['phoenix suns', 'suns'],
    '76ers': ['philadelphia 76ers', '76ers', 'sixers'],
    'timberwolves': ['minnesota timberwolves', 'timberwolves'],
    'pelicans': ['new orleans pelicans', 'pelicans'],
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
    'trail blazers': ['portland trail blazers', 'trail blazers', 'blazers'],
    'jazz': ['utah jazz', 'jazz'],
    // NFL
    'cardinals': ['arizona cardinals', 'cardinals'],
    'falcons': ['atlanta falcons', 'falcons'],
    'ravens': ['baltimore ravens', 'ravens'],
    'bills': ['buffalo bills', 'bills'],
    'panthers': ['carolina panthers', 'panthers'],
    'bears': ['chicago bears', 'bears'],
    'bengals': ['cincinnati bengals', 'bengals'],
    'browns': ['cleveland browns', 'browns'],
    'cowboys': ['dallas cowboys', 'cowboys'],
    'broncos': ['denver broncos', 'broncos'],
    'lions': ['detroit lions', 'lions'],
    'packers': ['green bay packers', 'packers'],
    'texans': ['houston texans', 'texans'],
    'colts': ['indianapolis colts', 'colts'],
    'jaguars': ['jacksonville jaguars', 'jaguars'],
    'chiefs': ['kansas city chiefs', 'kc chiefs', 'chiefs'],
    'raiders': ['las vegas raiders', 'raiders'],
    'chargers': ['los angeles chargers', 'la chargers', 'chargers'],
    'rams': ['los angeles rams', 'la rams', 'rams'],
    'dolphins': ['miami dolphins', 'dolphins'],
    'vikings': ['minnesota vikings', 'vikings'],
    'patriots': ['new england patriots', 'patriots', 'pats'],
    'saints': ['new orleans saints', 'saints'],
    'giants': ['new york giants', 'ny giants', 'giants'],
    'jets': ['new york jets', 'ny jets', 'jets'],
    'eagles': ['philadelphia eagles', 'eagles'],
    'steelers': ['pittsburgh steelers', 'steelers'],
    '49ers': ['san francisco 49ers', 'sf 49ers', '49ers', 'niners'],
    'seahawks': ['seattle seahawks', 'seahawks'],
    'buccaneers': ['tampa bay buccaneers', 'buccaneers', 'bucs'],
    'titans': ['tennessee titans', 'titans'],
    'commanders': ['washington commanders', 'commanders'],
  };

  static const Set<String> _genericTeamWords = {
    'fc', 'cf', 'cd', 'ud', 'sd', 'rcd', 'rc', 'ca', 'ac', 'as', 'sc', 'afc',
    'ssc', 'us', 'sv', 'vfb', 'vfl', 'tsg', 'fsv', 'rb', 'bk', 'bc',
    'club', 'deportivo', 'real', 'atletico', 'sporting', 'united', 'city',
    'de', 'del', 'la', 'el', 'los', 'las', 'san', 'saint', 'st',
    'basket', 'baloncesto', 'football', 'futbol',
  };

  static final Map<String, String> _aliasToCanonical = () {
    final map = <String, String>{};
    for (final entry in _canonicalTeamAliases.entries) {
      map.putIfAbsent(entry.key, () => entry.key);
      for (final alias in entry.value) {
        map.putIfAbsent(alias, () => entry.key);
      }
    }
    return map;
  }();

  static const Set<String> _clubAffixWords = {
    'fc', 'cf', 'cd', 'ud', 'sd', 'rcd', 'rc', 'ca', 'ac', 'as', 'sc',
    'afc', 'ssc', 'bk', 'bc', 'club', 'baloncesto', 'basket',
  };

  /// Canonicalizes a team name by stripping accents, club prefixes/suffixes,
  /// and resolving well-known aliases (e.g. `R. Madrid` -> `real madrid`,
  /// `Barça` -> `barcelona`).
  static String canonicalTeamName(String raw) {
    final norm = normalizeSearchText(raw);
    if (norm.isEmpty) return '';

    final direct = _aliasToCanonical[norm];
    if (direct != null) return direct;

    final stripped = _stripClubAffixes(norm);
    final strippedMatch = _aliasToCanonical[stripped];
    if (strippedMatch != null) return strippedMatch;
    return stripped.isNotEmpty ? stripped : norm;
  }

  static String _stripClubAffixes(String norm) {
    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.length <= 1) return norm;
    final filtered = tokens
        .where((t) => !_clubAffixWords.contains(t))
        .toList();
    return filtered.isEmpty ? norm : filtered.join(' ');
  }

  static _PreparedTeamMatcher? _prepareTeamMatcher(String teamName) {
    if (teamName.isEmpty) return null;
    final norm = normalizeSearchText(teamName);
    if (norm.isEmpty) return null;
    final canonical = _aliasToCanonical[norm] ??
        (() {
          final stripped = _stripClubAffixes(norm);
          return _aliasToCanonical[stripped] ??
              (stripped.isNotEmpty ? stripped : norm);
        })();
    if (canonical.isEmpty) return null;

    final candidateSet = <String>{
      canonical,
      norm,
      ...?_canonicalTeamAliases[canonical],
    };
    final paddedCandidates = <String>[
      for (final cand in candidateSet)
        if (cand.length >= 3) ' $cand ',
    ];
    final paddedSigTokens = <String>[
      for (final tok in _significantTokens(canonical)) ' $tok ',
    ];
    return _PreparedTeamMatcher(
      paddedCandidates: paddedCandidates,
      paddedSigTokens: paddedSigTokens,
    );
  }

  /// Checks whether [teamName] appears in [normalizedHaystack] using exact
  /// word-boundary matching over canonical aliases or distinctive team tokens.
  static bool teamMatchesText(String teamName, String normalizedHaystack) {
    if (teamName.isEmpty || normalizedHaystack.isEmpty) return false;
    final matcher = _prepareTeamMatcher(teamName);
    if (matcher == null) return false;
    return matcher.matchesPadded(' $normalizedHaystack ');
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
    s = s.replaceAll(_seasonTagRegex, '');
    // Cut trailing metadata after middle dot (e.g. "· Previa Euroliga de baloncesto")
    final dotIdx = s.indexOf('·');
    if (dotIdx > 0) {
      s = s.substring(0, dotIdx);
    }
    // Strip leading round/stage prefix before colon (e.g. "Jornada 19: Virtus - Real Madrid")
    final colonMatch = _roundPrefixRegex.firstMatch(s);
    if (colonMatch != null) {
      s = s.substring(colonMatch.end);
    }
    return s.replaceAll(_multiSpaceRegex, ' ').trim();
  }

  static ParsedEpgEvent? parseEpgSportsProgram(EpgProgram program) {
    final fullText = normalizeSearchText(
      '${program.title} ${program.description ?? ''}',
    );
    final sport = _detectSportKind(fullText);
    // Filter out minor/unrecognized competitions: only surface EPG events that
    // match a recognized major tournament or league.
    final competition = _detectMajorCompetitionName(fullText, sport);
    if (competition == null) return null;

    var cleaned = stripDirectoNoise(program.title);
    // If there is still a "Competition: Matchup" prefix (e.g. "Copa del Rey: Sevilla - Betis",
    // "Premier Padel Finals: Coello/Tapia - Galán/Chingotto"), split off the prefix when
    // the right-hand side contains a matchup.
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
      final left = _normalizePairDisplay(cleaned.substring(0, sepMatch.start));
      final right = _normalizePairDisplay(cleaned.substring(sepMatch.end));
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

  static String _normalizePairDisplay(String raw) {
    return raw
        .trim()
        .replaceAll(_slashSpaceRegex, ' / ')
        .replaceAll(_multiSpaceRegex, ' ');
  }

  static SportKind _detectSportKind(String norm) {
    if (_isPadelText(norm)) {
      return SportKind.padel;
    }
    if (norm.contains('nfl') ||
        norm.contains('super bowl') ||
        norm.contains('futbol americano') ||
        norm.contains('american football')) {
      return SportKind.americanFootball;
    }
    if (norm.contains('euroliga') ||
        norm.contains('euroleague') ||
        norm.contains('baloncesto') ||
        norm.contains('basket') ||
        norm.contains('acb') ||
        norm.contains('liga endesa') ||
        norm.contains('nba') ||
        norm.contains('eurobasket') ||
        norm.contains('fiba')) {
      return SportKind.basketball;
    }
    if (norm.contains('formula 1') ||
        norm.contains('f1') ||
        norm.contains('motogp') ||
        norm.contains('gran premio') ||
        norm.contains('grand prix')) {
      return SportKind.motorsport;
    }
    if (norm.contains('tenis') ||
        norm.contains('atp') ||
        norm.contains('wta') ||
        norm.contains('wimbledon') ||
        norm.contains('roland garros') ||
        norm.contains('us open') ||
        norm.contains('australian open') ||
        norm.contains('open de australia') ||
        norm.contains('copa davis') ||
        norm.contains('masters 1000')) {
      return SportKind.tennis;
    }
    if (norm.contains('ufc') ||
        norm.contains('boxeo') ||
        norm.contains('tour de francia') ||
        norm.contains('vuelta a espana') ||
        norm.contains('giro de italia')) {
      return SportKind.other;
    }
    if (norm.contains('futbol') ||
        norm.contains('laliga') ||
        norm.contains('champions') ||
        norm.contains('europa league') ||
        norm.contains('conference') ||
        norm.contains('copa del rey') ||
        norm.contains('premier league') ||
        norm.contains('serie a') ||
        norm.contains('bundesliga') ||
        norm.contains('supercopa') ||
        norm.contains('eurocopa') ||
        norm.contains('nations league') ||
        norm.contains('mundial')) {
      return SportKind.football;
    }
    return SportKind.other;
  }

  /// Returns a recognized major competition/tournament name, or `null` when
  /// the EPG entry belongs to an obscure/unidentified competition that should
  /// be filtered out of the Sports hub.
  static String? _detectMajorCompetitionName(String norm, SportKind sport) {
    // Padel (always high priority)
    if (norm.contains('premier padel')) return 'Premier Padel';
    if (norm.contains('hexagon cup')) return 'Hexagon Cup';
    if (norm.contains('fip platinum') ||
        norm.contains('fip gold') ||
        norm.contains('fip finals')) {
      return 'FIP Tour';
    }
    if (_isPadelText(norm)) return 'Pádel';

    // Basketball
    if (norm.contains('euroliga') || norm.contains('euroleague')) {
      return 'Euroliga';
    }
    if (norm.contains('liga endesa') || norm.contains('acb')) {
      return 'Liga Endesa ACB';
    }
    if (norm.contains('nba')) return 'NBA';
    if (norm.contains('eurobasket')) return 'Eurobasket';

    // Football (top-flight & major tournaments only)
    if (norm.contains('champions')) return 'Champions League';
    if (norm.contains('europa league')) return 'Europa League';
    if (norm.contains('conference league') || norm.contains('conference')) {
      return 'Conference League';
    }
    if (norm.contains('supercopa')) return 'Supercopa de España';
    if (norm.contains('copa del rey')) return 'Copa del Rey';
    if (norm.contains('laliga') || norm.contains('la liga')) return 'LaLiga';
    if (norm.contains('premier league')) return 'Premier League';
    if (norm.contains('serie a')) return 'Serie A';
    if (norm.contains('bundesliga')) return 'Bundesliga';
    if (norm.contains('eurocopa') || norm.contains('uefa euro')) {
      return 'Eurocopa';
    }
    if (norm.contains('nations league') || norm.contains('liga de naciones')) {
      return 'Nations League';
    }
    if (norm.contains('mundial')) return 'Mundial';

    // Motorsport (top classes)
    if (norm.contains('formula 1') || norm.contains('f1')) return 'Fórmula 1';
    if (norm.contains('motogp')) return 'MotoGP';

    // Major marquee individual/combat/cycling events
    if (norm.contains('wta')) return 'WTA';
    if (norm.contains('atp') ||
        norm.contains('wimbledon') ||
        norm.contains('roland garros') ||
        norm.contains('us open') ||
        norm.contains('australian open') ||
        norm.contains('open de australia') ||
        norm.contains('copa davis') ||
        norm.contains('masters 1000')) {
      return 'Tenis';
    }
    if (norm.contains('ufc')) return 'UFC';
    if (norm.contains('boxeo')) return 'Boxeo';
    if (norm.contains('tour de francia') ||
        norm.contains('vuelta a espana') ||
        norm.contains('giro de italia')) {
      return 'Ciclismo';
    }
    if (norm.contains('nfl') || norm.contains('super bowl')) return 'NFL';

    // Unknown or low-relevance league -> drop cleanly!
    return null;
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

Future<List<T>> _mapPool<T>(
  List<Future<T> Function()> tasks,
  int concurrency,
) async {
  if (tasks.isEmpty) return <T>[];
  final results = List<T?>.filled(tasks.length, null);
  var next = 0;

  Future<void> worker() async {
    while (true) {
      final i = next;
      next += 1;
      if (i >= tasks.length) return;
      results[i] = await tasks[i]();
    }
  }

  final workerCount = concurrency < tasks.length ? concurrency : tasks.length;
  await Future.wait(List.generate(workerCount, (_) => worker()));
  return [for (final item in results) item as T];
}

class _HttpGate {
  _HttpGate(this.maxConcurrent);

  final int maxConcurrent;
  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() action) async {
    if (_active >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    _active += 1;
    try {
      return await action();
    } finally {
      _active -= 1;
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      }
    }
  }
}
