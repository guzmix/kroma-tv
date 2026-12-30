import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/sports_events_service.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/sports_tab_view.dart';
import 'package:kroma_tv/features/sports/widgets/sport_match_center_modal.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:media_kit/media_kit.dart';

class _TestFakePlatformPlayer extends PlatformPlayer {
  _TestFakePlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'LiveSports'));

  @override
  Future<void> open(Playable playable, {bool play = true}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration duration) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setAudioTrack(AudioTrack track) async {}
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}
}

class _StaticPlaylistController extends KromaController {
  final int? playlistId;
  _StaticPlaylistController(this.playlistId);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _TestFakePlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return KromaAppState(
      isLoadingData: false,
      activePlaylistId: playlistId,
      playlists: playlistId == null
          ? const []
          : [
              PlaylistSource(
                id: playlistId,
                name: 'Lista Test',
                type: PlaylistType.m3uUrl,
                urlOrPath: 'https://iptv.example.com/list.m3u',
              ),
            ],
    );
  }
}

class _CountingSportsScheduleNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  int silentRefreshCalls = 0;

  _CountingSportsScheduleNotifier(this.initial);

  @override
  SportsScheduleState build() => initial;

  @override
  Future<void> ensureLoaded({
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {}

  @override
  Future<void> refresh({
    bool forceApi = true,
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {}

  @override
  Future<void> refreshLiveScoresSilently() async {
    silentRefreshCalls++;
  }

  void pushEvents(List<SportEvent> events, {DateTime? lastUpdatedUtc}) {
    state = state.copyWith(
      events: events,
      lastUpdatedUtc: lastUpdatedUtc ?? DateTime.now().toUtc(),
    );
  }
}

class _IdleSportsNewsNotifier extends SportsNewsNotifier {
  @override
  SportsNewsState build() => const SportsNewsState();

  @override
  Future<void> ensureLoaded() async {}

  @override
  Future<void> refresh({bool force = true}) async {}
}

class _CountingEpgRepository extends IptvRepository {
  int epgQueries = 0;
  int channelQueries = 0;
  final Map<String, List<EpgProgram>> epgMap;
  final List<Channel> channels;

  _CountingEpgRepository({
    required super.db,
    required this.epgMap,
    required this.channels,
  });

  @override
  Future<Map<String, List<EpgProgram>>> getSportsEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) async {
    epgQueries++;
    return epgMap;
  }

  @override
  Future<List<Channel>> getChannelsMatchingEpgKeys({
    required Set<String> exactTvgIds,
    required Set<String> normalizedKeys,
    int? playlistId,
  }) async {
    channelQueries++;
    return channels;
  }
}

Channel _makeChannel({
  required int id,
  required String name,
  String tvgId = '',
}) {
  return Channel(
    id: id,
    playlistId: 1,
    channelNumber: id,
    name: name,
    normalizedName: name.toLowerCase().replaceAll(' ', ''),
    tvgId: tvgId,
    groupName: 'DEPORTES',
    streamUrl: 'https://stream.example.com/$id.ts',
  );
}

void main() {
  group('Euroliga — feed en vivo InCrowd Sports, fallback Header y clasificaciones v3/v2', () {
    test(
      'parseEuroLeagueInCrowdGamesJson extrae marcador real 58-33, Descanso, Q3 · 04:12, PR, 0-0 en directo y teamIds',
      () {
        final nowUtc = DateTime.utc(2026, 12, 30, 18, 30);
        final payload = {
          'data': [
            {
              'identifier': 'E2026_197',
              'code': 197,
              'date': '2026-12-30T17:30:00.000Z',
              'status': 'live',
              'minute': '20:00',
              'remainingTime': '00:00',
              'quarter': null,
              'venue': {'name': 'BASKETBALL DEVELOPMENT CENTER'},
              'home': {
                'code': 'IST',
                'name': 'Anadolu Efes Istanbul',
                'abbreviatedName': 'Anadolu Efes',
                'tla': 'EFS',
                'score': 58,
                'quarters': {'q1': 28, 'q2': 30, 'q3': 0, 'q4': 0},
                'imageUrls': {
                  'crest': 'https://media-cdn.incrowdsports.com/ist.png',
                },
              },
              'away': {
                'code': 'BAR',
                'name': 'FC Barcelona',
                'abbreviatedName': 'Barça',
                'tla': 'BAR',
                'score': 33,
                'quarters': {'q1': 16, 'q2': 17, 'q3': 0, 'q4': 0},
                'imageUrls': {
                  'crest': 'https://media-cdn.incrowdsports.com/bar.png',
                },
              },
            },
            {
              'identifier': 'E2026_198',
              'code': 198,
              'date': '2026-12-30T18:00:00.000Z',
              'status': 'live',
              'minute': '25:48',
              'remainingTime': '04:12',
              'quarter': 3,
              'home': {
                'code': 'MAD',
                'name': 'Real Madrid',
                'abbreviatedName': 'Real Madrid',
                'tla': 'RMB',
                'score': 64,
                'quarters': {'q1': 22, 'q2': 24, 'q3': 18, 'q4': 0},
              },
              'away': {
                'code': 'OLY',
                'name': 'Olympiacos Piraeus',
                'abbreviatedName': 'Olympiacos',
                'tla': 'OLY',
                'score': 61,
                'quarters': {'q1': 20, 'q2': 22, 'q3': 19, 'q4': 0},
              },
            },
            {
              'identifier': 'E2026_199',
              'code': 199,
              'date': '2026-12-30T17:00:00.000Z',
              'status': 'live',
              'minute': '42:45',
              'remainingTime': '02:15',
              'quarter': null,
              'home': {
                'code': 'PAN',
                'name': 'Panathinaikos AKTOR Athens',
                'abbreviatedName': 'Panathinaikos',
                'tla': 'PAO',
                'score': 88,
                'quarters': {'q1': 20, 'q2': 20, 'q3': 20, 'q4': 20, 'ot1': 8},
              },
              'away': {
                'code': 'ULK',
                'name': 'Fenerbahce Beko Istanbul',
                'abbreviatedName': 'Fenerbahçe',
                'tla': 'FNB',
                'score': 86,
                'quarters': {'q1': 20, 'q2': 20, 'q3': 20, 'q4': 20, 'ot1': 6},
              },
            },
            {
              'identifier': 'E2026_200',
              'code': 200,
              'date': '2026-12-30T18:29:00.000Z',
              'status': 'live',
              'minute': '00:15',
              'remainingTime': '09:45',
              'quarter': 1,
              'home': {
                'code': 'BAS',
                'name': 'Baskonia Vitoria-Gasteiz',
                'abbreviatedName': 'Baskonia',
                'tla': 'BKN',
                'score': 0,
                'quarters': {'q1': 0, 'q2': 0, 'q3': 0, 'q4': 0},
              },
              'away': {
                'code': 'MIL',
                'name': 'EA7 Emporio Armani Milan',
                'abbreviatedName': 'Olimpia Milano',
                'tla': 'EA7',
                'score': 0,
                'quarters': {'q1': 0, 'q2': 0, 'q3': 0, 'q4': 0},
              },
            },
          ],
        };

        final events = SportsEventsService.parseEuroLeagueInCrowdGamesJson(
          payload,
          nowUtc: nowUtc,
        );
        expect(events, hasLength(4));

        final halftime = events[0];
        expect(halftime.id, 'euroleague_E2026_197');
        expect(halftime.isLive, isTrue);
        expect(halftime.homeScore, '58');
        expect(halftime.awayScore, '33');
        expect(halftime.statusDetail, 'Descanso');
        expect(halftime.homeTeamId, 'IST');
        expect(halftime.awayTeamId, 'BAR');
        expect(halftime.homeAbbr, 'EFS');
        expect(halftime.awayAbbr, 'BAR');
        expect(halftime.homeLogoUrl, 'https://media-cdn.incrowdsports.com/ist.png');

        final q3 = events[1];
        expect(q3.statusDetail, 'Q3 · 04:12');
        expect(q3.homeScore, '64');
        expect(q3.awayScore, '61');

        final ot = events[2];
        expect(ot.statusDetail, 'PR1 · 02:15');

        final tipoff = events[3];
        expect(tipoff.isLive, isTrue);
        expect(tipoff.homeScore, '0');
        expect(tipoff.awayScore, '0');
        expect(tipoff.statusDetail, 'Q1 · 09:45');
      },
    );

    test(
      'loadEvents descubre jornadas activas de Euroliga, consulta InCrowd Sports y usa fallback v2 + Header cuando InCrowd falla',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 30, 18, 30);
        final headerCalls = <Uri>[];
        var v2GamesLimit = '';

        final mockHttp = MockClient((req) async {
          if (req.url.host == 'api-live.euroleague.net' &&
              req.url.path.endsWith('/rounds')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'round': 18,
                    'phaseTypeCode': 'RS',
                    'minGameStartDate': '2026-12-20T18:00:00Z',
                    'maxGameStartDate': '2026-12-21T20:00:00Z',
                  },
                  {
                    'round': 19,
                    'phaseTypeCode': 'RS',
                    'minGameStartDate': '2026-12-30T17:30:00Z',
                    'maxGameStartDate': '2026-12-31T20:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.host == 'feeds.incrowdsports.com') {
            return http.Response('Service Unavailable', 503);
          }
          if (req.url.host == 'api-live.euroleague.net' &&
              req.url.path.endsWith('/games')) {
            v2GamesLimit = req.url.queryParameters['limit'] ?? '';
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'identifier': 'E2026_197',
                    'utcDate': '2026-12-30T17:30:00Z',
                    'played': false,
                    'gameStatus': 'Confirmed',
                    'local': {
                      'score': 0,
                      'club': {
                        'code': 'IST',
                        'name': 'Anadolu Efes Istanbul',
                        'abbreviatedName': 'Anadolu Efes',
                        'tvCode': 'EFS',
                      },
                    },
                    'road': {
                      'score': 0,
                      'club': {
                        'code': 'BAR',
                        'name': 'FC Barcelona',
                        'abbreviatedName': 'Barça',
                        'tvCode': 'BAR',
                      },
                    },
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.host == 'live.euroleague.net' &&
              req.url.path.contains('/api/Header')) {
            headerCalls.add(req.url);
            return http.Response(
              jsonEncode({
                'Live': true,
                'ScoreA': '58',
                'ScoreB': '33',
                'GameTime': '26:10',
                'RemainingPartialTime': '03:50',
                'Quarter': 3,
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'events': const []}), 200);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => nowUtc,
          enableDiskCache: false,
          enableDynamicLogoLookup: false,
        );

        final snap = await service.loadEvents(
          channels: const [],
          sportsEpgWindowMap: const {},
        );

        final el = snap.events.firstWhere((e) => e.id == 'euroleague_E2026_197');
        expect(v2GamesLimit, '500');
        expect(headerCalls, hasLength(1));
        expect(headerCalls.first.queryParameters['gamecode'], '197');
        expect(headerCalls.first.queryParameters['seasoncode'], 'E2026');
        expect(el.isLive, isTrue);
        expect(el.homeScore, '58');
        expect(el.awayScore, '33');
        expect(el.statusDetail, 'Q3 · 03:50');
        expect(el.homeTeamId, 'IST');
        expect(el.awayTeamId, 'BAR');
      },
    );

    test(
      'parseEuroLeagueStandingsJson soporta v3 basicstandings y v2 standings, y fetchMatchContext resuelve round RS + caché',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 30, 18, 30);

        // 1. Unit test v2 list-of-groups fallback format
        final v2Parsed = SportsEventsService.parseEuroLeagueStandingsJson([
          {
            'name': 'Regular Season',
            'standings': [
              {
                'club': {
                  'code': 'MAD',
                  'tvCode': 'RMB',
                  'name': 'Real Madrid',
                  'abbreviatedName': 'Real Madrid',
                  'editorialName': 'Real Madrid Baloncesto',
                },
                'data': {
                  'position': 1,
                  'gamesWon': 15,
                  'gamesLost': 4,
                  'pointsDifference': 164,
                  'last5Form': ['W', 'W', 'W', 'L', 'W'],
                },
              },
            ],
          },
        ]);
        expect(v2Parsed.byTeamId['MAD']?.rank, 1);
        expect(v2Parsed.byTeamId['RMB']?.record, '15-4');
        expect(v2Parsed.byTeamId['MAD']?.statSummary, '+164');
        expect(v2Parsed.byCanonicalName['real madrid']?.formTokens, [
          'W',
          'W',
          'W',
          'L',
          'W',
        ]);

        // 2. End-to-end fetchMatchContext via rounds -> v3 basicstandings
        var v3Calls = 0;
        final mockHttp = MockClient((req) async {
          if (req.url.path.endsWith('/rounds')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'round': 19,
                    'phaseTypeCode': 'RS',
                    'minGameStartDate': '2026-12-30T17:30:00Z',
                  },
                  {
                    'round': 20,
                    'phaseTypeCode': 'RS',
                    'minGameStartDate': '2027-01-06T18:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path.contains('/v3/competitions/E/seasons/E2026/rounds/19/basicstandings')) {
            v3Calls++;
            return http.Response(
              jsonEncode({
                'teams': [
                  {
                    'position': 3,
                    'gamesWon': 13,
                    'gamesLost': 6,
                    'pointsDifference': 112,
                    'last5Form': 'WWLWW',
                    'club': {
                      'code': 'BAR',
                      'tvCode': 'BAR',
                      'name': 'FC Barcelona',
                      'abbreviatedName': 'Barça',
                      'editorialName': 'FC Barcelona',
                    },
                  },
                  {
                    'position': 11,
                    'gamesWon': 9,
                    'gamesLost': 10,
                    'pointsDifference': -18,
                    'last5Form': ['L', 'W', 'L', 'L', 'W'],
                    'club': {
                      'code': 'IST',
                      'tvCode': 'EFS',
                      'name': 'Anadolu Efes Istanbul',
                      'abbreviatedName': 'Anadolu Efes',
                      'editorialName': 'Anadolu Efes',
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('Not Found', 404);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => nowUtc,
          enableDiskCache: false,
          enableDynamicLogoLookup: false,
        );

        final event = SportEvent(
          id: 'euroleague_E2026_197',
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'Euroliga',
          title: 'Anadolu Efes - Barça',
          homeTeam: 'Anadolu Efes',
          awayTeam: 'Barça',
          homeTeamId: 'IST',
          awayTeamId: 'BAR',
          startTimeUtc: DateTime.utc(2026, 12, 30, 17, 30),
          status: SportEventStatus.live,
          searchQuery: 'Anadolu Efes',
        );

        final ctx = await service.fetchMatchContext(event);
        expect(ctx, isNotNull);
        expect(ctx!.home?.rank, 11);
        expect(ctx.home?.record, '9-10');
        expect(ctx.home?.statSummary, '-18');
        expect(ctx.home?.formTokens, ['L', 'W', 'L', 'L', 'W']);
        expect(ctx.away?.rank, 3);
        expect(ctx.away?.record, '13-6');
        expect(ctx.away?.statSummary, '+112');
        expect(ctx.away?.formTokens, ['W', 'W', 'L', 'W', 'W']);
        expect(v3Calls, 1);

        // Cached within 30 min
        await service.fetchMatchContext(event);
        expect(v3Calls, 1);
      },
    );
  });

  group('Liga Endesa ACB — RSC standings con punteros anidados, racha de 5 y enriquecimiento', () {
    test(
      'parseAcbCalendarRsc guarda teamIds, prioriza 2 canales primarios y formatea PR / Descanso',
      () {
        final nowUtc = DateTime.utc(2026, 12, 30, 19, 0);
        final payload = [
          r'$',
          r'$L10',
          null,
          {
            'data': {
              'teams': [
                {
                  'id': 1,
                  'fullName': 'Real Madrid',
                  'shortName': 'Real Madrid',
                  'abbreviatedName': 'RMB',
                },
                {
                  'id': 2,
                  'fullName': 'Valencia Basket',
                  'shortName': 'Valencia',
                  'abbreviatedName': 'VBC',
                },
              ],
              'rounds': [
                {
                  'matches': [
                    {
                      'id': 105001,
                      'matchStatus': 'LIVE',
                      'startDateTime': '2026-12-30T18:30:00Z',
                      'homeTeam': r'$4d:props:data:teams:0',
                      'awayTeam': r'$4d:props:data:teams:1',
                      'homeTeamScore': 91,
                      'awayTeamScore': 89,
                      'isOnHalfTime': false,
                      'currentQuarter': 5,
                      'broadcastChannels': {
                        'primary': [
                          {'name': 'DAZN en abierto'},
                          {'name': 'Movistar Plus +'},
                          {'name': 'Canal Extra Ignorado'},
                        ],
                      },
                    },
                    {
                      'id': 105002,
                      'matchStatus': 'HALFTIME',
                      'startDateTime': '2026-12-30T18:00:00Z',
                      'homeTeam': r'$4d:props:data:teams:1',
                      'awayTeam': r'$4d:props:data:teams:0',
                      'homeTeamScore': 45,
                      'awayTeamScore': 42,
                      'isOnHalfTime': true,
                      'currentQuarter': 2,
                    },
                  ],
                },
              ],
            },
          },
        ];

        final rsc = '1:I["c"]\n4d:${jsonEncode(payload)}\n';
        final events = SportsEventsService.parseAcbCalendarRsc(
          rsc,
          nowUtc: nowUtc,
        );

        expect(events, hasLength(2));
        final otGame = events[0];
        expect(otGame.homeTeamId, '1');
        expect(otGame.awayTeamId, '2');
        expect(otGame.statusDetail, 'PR1');
        expect(otGame.officialBroadcasts, ['DAZN en abierto', 'Movistar Plus +']);

        final htGame = events[1];
        expect(htGame.statusDetail, 'Descanso');
        expect(htGame.officialBroadcasts, ['Movistar+ Deportes']);
      },
    );

    test(
      'parseAcbStandingsRsc resuelve punteros \$45:props:..., calcula racha de 5 partidos ordenados y statSummary, y fetchMatchContext integra ACB',
      () async {
        final standingsRow = [
          r'$',
          r'$L46',
          null,
          {
            'data': {
              'standings': [
                {
                  'position': 1,
                  'matchesPlayed': 14,
                  'wins': 14,
                  'losses': 0,
                  'plusMinus': 269,
                  'team': {
                    'id': 1,
                    'fullName': 'Real Madrid',
                    'shortName': 'Real Madrid',
                    'abbreviatedName': 'RMB',
                  },
                  'rounds': [
                    // Out of order + 6 finalized + 1 upcoming -> take last 5 finalized by roundNumber
                    {
                      'roundData': {'roundNumber': 14},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:0:team',
                        'awayTeam': r'$45:props:data:standings:1:team',
                        'homeScore': 95,
                        'awayScore': 80,
                      },
                    },
                    {
                      'roundData': {'roundNumber': 10},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:1:team',
                        'awayTeam': r'$45:props:data:standings:0:team',
                        'homeScore': 70,
                        'awayScore': 82,
                      },
                    },
                    {
                      'roundData': {'roundNumber': 9},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:0:team',
                        'awayTeam': r'$45:props:data:standings:1:team',
                        'homeScore': 60,
                        'awayScore': 75, // Old loss in R9 dropped from last 5
                      },
                    },
                    {
                      'roundData': {'roundNumber': 11},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:0:team',
                        'awayTeam': r'$45:props:data:standings:1:team',
                        'homeScore': 90,
                        'awayScore': 77,
                      },
                    },
                    {
                      'roundData': {'roundNumber': 12},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:1:team',
                        'awayTeam': r'$45:props:data:standings:0:team',
                        'homeScore': 78,
                        'awayScore': 84,
                      },
                    },
                    {
                      'roundData': {'roundNumber': 13},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:0:team',
                        'awayTeam': r'$45:props:data:standings:1:team',
                        'homeScore': 88,
                        'awayScore': 72,
                      },
                    },
                    {
                      'roundData': {'roundNumber': 15},
                      'matchData': {
                        'matchStatus': 'SCHEDULED',
                        'homeTeam': r'$45:props:data:standings:0:team',
                        'awayTeam': r'$45:props:data:standings:1:team',
                        'homeScore': 0,
                        'awayScore': 0,
                      },
                    },
                  ],
                },
                {
                  'position': 8,
                  'matchesPlayed': 14,
                  'wins': 7,
                  'losses': 7,
                  'plusMinus': -2,
                  'team': {
                    'id': 2,
                    'fullName': 'Unicaja Málaga',
                    'shortName': 'Unicaja',
                    'abbreviatedName': 'UNI',
                  },
                  'rounds': [
                    {
                      'roundData': {'roundNumber': 12},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:1:team',
                        'awayTeam': r'$45:props:data:standings:0:team',
                        'homeScore': 81,
                        'awayScore': 79,
                      },
                    },
                    {
                      'roundData': {'roundNumber': 13},
                      'matchData': {
                        'matchStatus': 'FINALIZED',
                        'homeTeam': r'$45:props:data:standings:0:team',
                        'awayTeam': r'$45:props:data:standings:1:team',
                        'homeScore': 88,
                        'awayScore': 72,
                      },
                    },
                    {
                      // Self-referencing cycle must never hang
                      'roundData': {'roundNumber': 14},
                      'matchData': r'$45:props:data:standings:1:rounds:2:matchData',
                    },
                  ],
                },
              ],
            },
          },
        ];

        final rscBody = '0:I["chunk"]\n45:${jsonEncode(standingsRow)}\n';

        var acbStandingsCalls = 0;
        String? receivedRscHeader;
        final mockHttp = MockClient((req) async {
          if (req.url.host == 'acb.com' &&
              req.url.path == '/es/liga/clasificacion') {
            acbStandingsCalls++;
            receivedRscHeader = req.headers['RSC'];
            return http.Response(rscBody, 200);
          }
          return http.Response('Not Found', 404);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => DateTime.utc(2026, 12, 30, 19, 0),
          enableDiskCache: false,
          enableDynamicLogoLookup: false,
        );

        final event = SportEvent(
          id: 'acb_105001',
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'Liga Endesa ACB',
          title: 'Real Madrid - Unicaja Málaga',
          homeTeam: 'Real Madrid',
          awayTeam: 'Unicaja Málaga',
          homeTeamId: '1',
          awayTeamId: '2',
          startTimeUtc: DateTime.utc(2026, 12, 30, 20, 0),
          status: SportEventStatus.upcoming,
          searchQuery: 'Real Madrid',
        );

        final ctx = await service.fetchMatchContext(event);
        expect(receivedRscHeader, '1');
        expect(acbStandingsCalls, 1);
        expect(ctx, isNotNull);
        expect(ctx!.home?.rank, 1);
        expect(ctx.home?.groupName, 'Liga Endesa ACB');
        expect(ctx.home?.record, '14-0');
        expect(ctx.home?.statSummary, '+269');
        expect(ctx.home?.form, 'WWWWW');
        expect(ctx.away?.rank, 8);
        expect(ctx.away?.record, '7-7');
        expect(ctx.away?.statSummary, '-2');
        expect(ctx.away?.form, 'WL');

        // Cached for 30 min
        await service.fetchMatchContext(event);
        expect(acbStandingsCalls, 1);
      },
    );
  });

  group('Actualización en directo — Modal, SportsScheduleNotifier y SportsTabView', () {
    test(
      'SportsScheduleNotifier.refreshLiveScoresSilently actualiza marcador sin isLoading=true y reutiliza EPG/canales frescos',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final nowUtc = DateTime.now().toUtc();
        final startUtc = nowUtc.subtract(const Duration(minutes: 40));
        final ch = _makeChannel(id: 901, name: 'M+ Deportes FHD', tvgId: 'mdep');
        final repo = _CountingEpgRepository(
          db: db,
          epgMap: {
            'mdep': [
              EpgProgram(
                epgChannelId: 'mdep',
                normalizedChannelKey: 'mdeportes',
                title: 'DIRECTO Euroliga: Anadolu Efes - Barça',
                category: 'Sports',
                startUtcMs: startUtc.millisecondsSinceEpoch,
                endUtcMs: startUtc
                    .add(const Duration(hours: 2))
                    .millisecondsSinceEpoch,
              ),
            ],
          },
          channels: [ch],
        );

        var scoreStep = 0;
        final mockHttp = MockClient((req) async {
          if (req.url.host == 'api-live.euroleague.net' &&
              req.url.path.endsWith('/rounds')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'round': 19,
                    'phaseTypeCode': 'RS',
                    'minGameStartDate': startUtc.toIso8601String(),
                    'maxGameStartDate': startUtc
                        .add(const Duration(days: 1))
                        .toIso8601String(),
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.host == 'feeds.incrowdsports.com') {
            scoreStep++;
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'identifier': 'E2026_197',
                    'code': 197,
                    'date': startUtc.toIso8601String(),
                    'status': 'live',
                    'minute': scoreStep == 1 ? '20:00' : '24:30',
                    'remainingTime': scoreStep == 1 ? '00:00' : '05:30',
                    'quarter': scoreStep == 1 ? null : 3,
                    'home': {
                      'code': 'IST',
                      'name': 'Anadolu Efes Istanbul',
                      'abbreviatedName': 'Anadolu Efes',
                      'tla': 'EFS',
                      'score': scoreStep == 1 ? 58 : 66,
                      'quarters': {
                        'q1': 28,
                        'q2': 30,
                        'q3': scoreStep == 1 ? 0 : 8,
                        'q4': 0,
                      },
                    },
                    'away': {
                      'code': 'BAR',
                      'name': 'FC Barcelona',
                      'abbreviatedName': 'Barça',
                      'tla': 'BAR',
                      'score': scoreStep == 1 ? 33 : 41,
                      'quarters': {
                        'q1': 16,
                        'q2': 17,
                        'q3': scoreStep == 1 ? 0 : 8,
                        'q4': 0,
                      },
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'events': const []}), 200);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => nowUtc,
          enableDiskCache: false,
          enableDynamicLogoLookup: false,
        );

        final container = ProviderContainer(
          overrides: [
            kromaControllerProvider.overrideWith(() => _StaticPlaylistController(1)),
            iptvRepositoryProvider.overrideWithValue(repo),
            sportsEventsServiceProvider.overrideWithValue(service),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(sportsScheduleProvider.notifier);
        await notifier.refresh(forceApi: true, awaitFresh: true);
        expect(repo.epgQueries, 1);
        expect(repo.channelQueries, 1);

        final initialEv = container
            .read(sportsScheduleProvider)
            .events
            .firstWhere((e) => e.id == 'euroleague_E2026_197');
        expect(initialEv.homeScore, '58');
        expect(initialEv.awayScore, '33');
        expect(initialEv.statusDetail, 'Descanso');

        var sawLoadingTrue = false;
        final sub = container.listen(
          sportsScheduleProvider,
          (_, next) {
            if (next.isLoading) sawLoadingTrue = true;
          },
        );
        addTearDown(sub.close);

        await notifier.refreshLiveScoresSilently();

        expect(sawLoadingTrue, isFalse);
        // Reused cached EPG & channels without touching SQLite again
        expect(repo.epgQueries, 1);
        expect(repo.channelQueries, 1);

        final updatedEv = container
            .read(sportsScheduleProvider)
            .events
            .firstWhere((e) => e.id == 'euroleague_E2026_197');
        expect(updatedEv.homeScore, '66');
        expect(updatedEv.awayScore, '41');
        expect(updatedEv.statusDetail, 'Q3 · 05:30');
        expect(updatedEv.hasDirectEpgChannel, isTrue);
      },
    );

    testWidgets(
      'SportMatchCenterDialog muestra statSummary, dispara refresco silencioso si datos >30s y actualiza marcador en vivo sin cerrarse',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final initialLive = SportEvent(
          id: 'euroleague_E2026_197',
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'Euroliga',
          title: 'Anadolu Efes - Barça',
          homeTeam: 'Anadolu Efes',
          awayTeam: 'Barça',
          homeScore: '58',
          awayScore: '33',
          statusDetail: 'Descanso',
          startTimeUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 45)),
          status: SportEventStatus.live,
          searchQuery: 'Anadolu Efes',
        );

        final notifier = _CountingSportsScheduleNotifier(
          SportsScheduleState(
            events: [initialLive],
            lastUpdatedUtc: DateTime.now().toUtc().subtract(const Duration(seconds: 60)),
            apiAvailable: true,
          ),
        );

        const ctx = SportEventMatchContext(
          home: TeamStandingInfo(
            rank: 11,
            groupName: 'Euroliga',
            record: '9-10',
            statSummary: '-18',
            form: 'LWLLW',
          ),
          away: TeamStandingInfo(
            rank: 3,
            groupName: 'Euroliga',
            record: '13-6',
            statSummary: '+112',
            form: 'WWLWW',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(() => notifier),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (buildCtx) => ElevatedButton(
                    onPressed: () => showSportEventChannelPicker(
                      buildCtx,
                      event: initialLive,
                      isMobile: false,
                      initialContextOverride: ctx,
                      onPlayChannel: (_) {},
                      onSearchChannel: (_) {},
                    ),
                    child: const Text('Abrir directo'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir directo'));
        await tester.pumpAndSettle();

        expect(find.byType(SportMatchCenterDialog), findsOneWidget);
        expect(find.text('58 - 33'), findsOneWidget);
        expect(find.text('Descanso'), findsOneWidget);
        expect(find.text('9-10 · -18'), findsOneWidget);
        expect(find.text('13-6 · +112'), findsOneWidget);
        expect(notifier.silentRefreshCalls, 1);

        // Push live score update while dialog remains open
        notifier.pushEvents([
          initialLive.copyWith(
            homeScore: '64',
            awayScore: '38',
            statusDetail: 'Q3 · 07:45',
          ),
        ]);
        await tester.pump();

        expect(find.byType(SportMatchCenterDialog), findsOneWidget);
        expect(find.text('64 - 38'), findsOneWidget);
        expect(find.text('Q3 · 07:45'), findsOneWidget);
      },
    );

    testWidgets(
      'SportsTabView refresca silenciosamente cada 45s en directo, se pausa en background y limpia el timer al desmontar',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final liveEvent = SportEvent(
          id: 'euroleague_E2026_197',
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'Euroliga',
          title: 'Anadolu Efes - Barça',
          homeTeam: 'Anadolu Efes',
          awayTeam: 'Barça',
          homeScore: '58',
          awayScore: '33',
          statusDetail: 'Descanso',
          startTimeUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 40)),
          status: SportEventStatus.live,
          searchQuery: 'Anadolu Efes',
        );

        final notifier = _CountingSportsScheduleNotifier(
          SportsScheduleState(
            events: [liveEvent],
            lastUpdatedUtc: DateTime.now().toUtc(),
            apiAvailable: true,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(() => notifier),
              sportsNewsProvider.overrideWith(_IdleSportsNewsNotifier.new),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SportsTabView(
                  isMobile: false,
                  autoLoad: false,
                  onPlayChannel: (_) {},
                  onSearchChannel: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(notifier.silentRefreshCalls, 0);

        // Advance 45s -> 1 silent refresh
        await tester.pump(const Duration(seconds: 45));
        expect(notifier.silentRefreshCalls, 1);

        // Pause app lifecycle -> timer stops and does not fire in background
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump(const Duration(seconds: 90));
        expect(notifier.silentRefreshCalls, 1);

        // Resume app lifecycle -> timer resumes and fires again after 45s
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(seconds: 45));
        expect(notifier.silentRefreshCalls, 2);

        // Unmount view -> timer & observer disposed cleanly (no leaks or calls)
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pump(const Duration(seconds: 90));
        expect(notifier.silentRefreshCalls, 2);
      },
    );
  });
}
