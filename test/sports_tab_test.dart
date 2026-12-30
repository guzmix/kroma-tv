import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/sport_news_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/sports_events_service.dart';
import 'package:kroma_tv/data/services/sports_news_service.dart';
import 'package:kroma_tv/features/player_screen/header_navigation.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/sports_tab_view.dart';
import 'package:kroma_tv/features/sports/widgets/sports_news_hero_banner.dart';
import 'package:kroma_tv/features/sports/widgets/sports_visual_widgets.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:media_kit/media_kit.dart';

class _StubSportsScheduleNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  int refreshCalls = 0;

  _StubSportsScheduleNotifier(this.initial);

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
  }) async {
    refreshCalls++;
  }
}

class _StubSportsNewsNotifier extends SportsNewsNotifier {
  final SportsNewsState initial;
  int refreshCalls = 0;

  _StubSportsNewsNotifier(this.initial);

  @override
  SportsNewsState build() => initial;

  @override
  Future<void> ensureLoaded() async {}

  @override
  Future<void> refresh({bool force = true}) async {
    refreshCalls++;
  }
}

class _SportsTestFakePlatformPlayer extends PlatformPlayer {
  _SportsTestFakePlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'SportsTest'));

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

class _SportsStaticController extends KromaController {
  final int? playlistId;
  _SportsStaticController(this.playlistId);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _SportsTestFakePlatformPlayer());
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

class _RecordingSportsRepository extends IptvRepository {
  final List<Duration> requestedWindowSpans = [];
  int getChannelsForGroupCalls = 0;
  int getChannelsMatchingEpgKeysCalls = 0;

  _RecordingSportsRepository(AppDatabase db) : super(db: db);

  @override
  Future<Map<String, List<EpgProgram>>> getSportsEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) {
    requestedWindowSpans.add(toUtc.difference(fromUtc));
    return super.getSportsEpgWindowMap(fromUtc, toUtc);
  }

  @override
  Future<List<Channel>> getChannelsForGroup(
    String groupKey, {
    int? playlistId,
  }) {
    getChannelsForGroupCalls++;
    return super.getChannelsForGroup(groupKey, playlistId: playlistId);
  }

  @override
  Future<List<Channel>> getChannelsMatchingEpgKeys({
    required Set<String> exactTvgIds,
    required Set<String> normalizedKeys,
    int? playlistId,
  }) {
    getChannelsMatchingEpgKeysCalls++;
    return super.getChannelsMatchingEpgKeys(
      exactTvgIds: exactTvgIds,
      normalizedKeys: normalizedKeys,
      playlistId: playlistId,
    );
  }
}

Channel _makeChannel({
  required int id,
  required String name,
  String groupName = 'Deportes',
  String? tvgId,
  int number = 1,
  bool isFavorite = false,
}) {
  return Channel(
    id: id,
    playlistId: 1,
    channelNumber: number,
    name: name,
    normalizedName: ChannelNameNormalizer.normalize(name),
    streamUrl: 'https://iptv.example.com/live/$id.ts',
    groupName: groupName,
    tvgId: tvgId,
    isFavorite: isFavorite,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SportsEventsService — normalization, API↔EPG matching & caching', () {
    test('normalizes team names and resolves common Spanish/European/NBA aliases', () {
      expect(SportsEventsService.canonicalTeamName('R. Madrid'), 'real madrid');
      expect(
        SportsEventsService.canonicalTeamName('Real Madrid CF'),
        'real madrid',
      );
      expect(SportsEventsService.canonicalTeamName('Barça'), 'barcelona');
      expect(
        SportsEventsService.canonicalTeamName('FC Barcelona'),
        'barcelona',
      );
      expect(
        SportsEventsService.canonicalTeamName('Atlético de Madrid'),
        'atletico madrid',
      );
      expect(
        SportsEventsService.canonicalTeamName('Atleti'),
        'atletico madrid',
      );
      expect(
        SportsEventsService.canonicalTeamName('Athletic Club'),
        'athletic bilbao',
      );
      expect(SportsEventsService.canonicalTeamName('PSG'), 'psg');
      expect(SportsEventsService.canonicalTeamName('LA Lakers'), 'lakers');

      final haystack = SportsEventsService.normalizeSearchText(
        'DIRECTO LaLiga: R. Madrid - Barça en 4K',
      );
      expect(
        SportsEventsService.teamMatchesText('Real Madrid', haystack),
        isTrue,
      );
      expect(
        SportsEventsService.teamMatchesText('FC Barcelona', haystack),
        isTrue,
      );
      expect(
        SportsEventsService.teamMatchesText('Sevilla FC', haystack),
        isFalse,
      );
    });

    test(
      'cross-references ESPN matches with local EPG by team aliases + time window, groups 5 DAZN 1 variants, and avoids duplicating matched EPG entries',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 23, 20, 30);
        final matchStart = DateTime.utc(2026, 12, 23, 20, 0);
        final futureF1Start = DateTime.utc(2026, 12, 24, 14, 0);

        var apiCalls = 0;
        final mockHttp = MockClient((req) async {
          apiCalls++;
          if (req.url.path.contains('soccer/esp.1')) {
            return http.Response(
              jsonEncode({
                'events': [
                  {
                    'id': 'laliga-1',
                    'name': 'FC Barcelona at Real Madrid',
                    'shortName': 'BAR @ RMA',
                    'date': matchStart.toIso8601String(),
                    'status': {
                      'displayClock': "64'",
                      'type': {'state': 'in', 'shortDetail': "64'"},
                    },
                    'competitions': [
                      {
                        'date': matchStart.toIso8601String(),
                        'competitors': [
                          {
                            'homeAway': 'home',
                            'score': '2',
                            'team': {
                              'displayName': 'Real Madrid',
                              'shortDisplayName': 'Real Madrid',
                              'logo': 'https://img.espn.com/rma.png',
                            },
                          },
                          {
                            'homeAway': 'away',
                            'score': '1',
                            'team': {
                              'displayName': 'FC Barcelona',
                              'shortDisplayName': 'Barcelona',
                              'logo': 'https://img.espn.com/bar.png',
                            },
                          },
                        ],
                      },
                    ],
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path.contains('racing/f1')) {
            return http.Response(
              jsonEncode({
                'events': [
                  {
                    'id': 'f1-1',
                    'name': 'Formula 1 Spanish Grand Prix',
                    'shortName': 'Spanish GP',
                    'date': futureF1Start.toIso8601String(),
                    'status': {
                      'type': {'state': 'pre', 'shortDetail': 'Scheduled'},
                    },
                    'competitions': [
                      {
                        'date': futureF1Start.toIso8601String(),
                        'type': {'text': 'Race'},
                        'status': {
                          'type': {'state': 'pre', 'shortDetail': 'Scheduled'},
                        },
                      },
                    ],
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
        );

        // 5 quality variants of DAZN 1 + 1 unrelated channel
        final channels = [
          _makeChannel(id: 1, name: 'DAZN 1 SD', tvgId: 'dazn1.es', number: 1),
          _makeChannel(id: 2, name: 'DAZN 1 HD', tvgId: 'dazn1.es', number: 2),
          _makeChannel(id: 3, name: 'DAZN 1 4K', tvgId: 'dazn1.es', number: 3),
          _makeChannel(id: 4, name: 'DAZN 1 FHD', tvgId: 'dazn1.es', number: 4),
          _makeChannel(
            id: 5,
            name: 'DAZN 1 Backup',
            tvgId: 'dazn1.es',
            number: 5,
          ),
          _makeChannel(
            id: 6,
            name: 'DAZN F1 FHD',
            tvgId: 'daznf1.es',
            number: 6,
          ),
        ];

        final sportsEpgMap = <String, List<EpgProgram>>{
          'dazn1.es': [
            EpgProgram(
              epgChannelId: 'dazn1.es',
              normalizedChannelKey: 'dazn1',
              title: 'DIRECTO LaLiga: R. Madrid - Barça',
              category: 'Sports',
              startUtcMs: matchStart
                  .subtract(const Duration(minutes: 15))
                  .millisecondsSinceEpoch,
              endUtcMs: matchStart
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
            ),
            // Out-of-window repeat should NOT match the live match
            EpgProgram(
              epgChannelId: 'dazn1.es',
              normalizedChannelKey: 'dazn1',
              title: 'Resumen LaLiga: R. Madrid - Barça',
              category: 'Sports magazines',
              startUtcMs: matchStart
                  .add(const Duration(hours: 12))
                  .millisecondsSinceEpoch,
              endUtcMs: matchStart
                  .add(const Duration(hours: 13))
                  .millisecondsSinceEpoch,
            ),
          ],
        };

        final snap = await service.loadEvents(
          channels: channels,
          sportsEpgWindowMap: sportsEpgMap,
        );

        expect(snap.apiAvailable, isTrue);
        // Primary feeds + 1 fallback call when EuroLeague /rounds lacks data
        // and falls back safely to v2 /games?limit=500.
        expect(apiCalls, SportsEventsService.totalApiFeeds + 1);

        // Must have El Clásico once (hybrid) + F1 GP once (with suggested DAZN F1)
        expect(snap.events, hasLength(2));

        final clasico = snap.events.first;
        expect(clasico.isLive, isTrue);
        expect(clasico.source, SportEventSource.hybrid);
        expect(clasico.competition, 'LaLiga');
        expect(clasico.homeScore, '2');
        expect(clasico.awayScore, '1');
        expect(clasico.statusDetail, "64'");
        expect(clasico.matchedChannels, hasLength(1));

        final daznGroup = clasico.matchedChannels.first;
        expect(daznGroup.displayName, 'DAZN 1');
        expect(daznGroup.versionCount, 5);
        expect(daznGroup.isDirectEpgMatch, isTrue);
        // Sorted highest quality first: 4K -> FHD -> HD -> Backup -> SD
        expect(daznGroup.variants.first.name, 'DAZN 1 4K');
        expect(daznGroup.variants[1].name, 'DAZN 1 FHD');
        expect(daznGroup.variants[2].name, 'DAZN 1 HD');
        expect(daznGroup.variants.last.name, 'DAZN 1 SD');

        // F1 has no direct EPG entry -> MUST NOT fall back to an arbitrary
        // suggested channel; instead exposes official broadcast outlets.
        final f1 = snap.events[1];
        expect(f1.sport, SportKind.motorsport);
        expect(f1.matchedChannels, isEmpty);
        expect(f1.hasChannels, isFalse);
        expect(f1.officialBroadcasts, contains('DAZN F1'));

        // Second call within TTL uses cache without calling HTTP again.
        final callsBeforeCacheHit = apiCalls;
        await service.loadEvents(
          channels: channels,
          sportsEpgWindowMap: sportsEpgMap,
        );
        expect(apiCalls, callsBeforeCacheHit);
      },
    );

    test(
      'strictly API-first: never fabricates standalone event cards from EPG programs when APIs are offline or empty',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 23, 18, 0);
        final failingHttp = MockClient((_) async => throw Exception('offline'));

        final service = SportsEventsService(
          httpClient: failingHttp,
          clock: () => nowUtc,
        );

        final channels = [
          _makeChannel(
            id: 10,
            name: 'M+ Deportes 4K',
            tvgId: 'mdeportes.es',
            number: 10,
          ),
          _makeChannel(
            id: 12,
            name: 'Eurosport 1 FHD',
            tvgId: 'eurosport1.es',
            number: 12,
          ),
        ];

        final sportsEpgMap = <String, List<EpgProgram>>{
          'mdeportes.es': [
            EpgProgram(
              epgChannelId: 'mdeportes.es',
              normalizedChannelKey: 'mdeportes',
              title:
                  'DIRECTO Jornada 19: Virtus - Real Madrid T26/27 · Previa Euroliga de baloncesto',
              category: 'Sports',
              startUtcMs: nowUtc
                  .subtract(const Duration(minutes: 10))
                  .millisecondsSinceEpoch,
              endUtcMs: nowUtc
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
            ),
            EpgProgram(
              epgChannelId: 'mdeportes.es',
              normalizedChannelKey: 'mdeportes',
              title: 'DIRECTO El Día Después · Tertulia de la jornada',
              category: 'Sports magazines',
              startUtcMs: nowUtc
                  .add(const Duration(hours: 1))
                  .millisecondsSinceEpoch,
              endUtcMs: nowUtc
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
            ),
          ],
          'eurosport1.es': [
            EpgProgram(
              epgChannelId: 'eurosport1.es',
              normalizedChannelKey: 'eurosport1',
              title: 'DIRECTO Snooker: UK Championship',
              category: 'Sports',
              startUtcMs: nowUtc
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
              endUtcMs: nowUtc
                  .add(const Duration(hours: 4))
                  .millisecondsSinceEpoch,
            ),
          ],
        };

        final snap = await service.loadEvents(
          channels: channels,
          sportsEpgWindowMap: sportsEpgMap,
        );

        // APIs offline -> apiAvailable is false and ZERO EPG-only standalone
        // events are fabricated from raw EPG broadcasts.
        expect(snap.apiAvailable, isFalse);
        expect(snap.events, isEmpty);
      },
    );

    test(
      'discovers upcoming matchdays via ESPN league calendar and attaches dark league logo + team metadata',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 23, 12, 0);
        final boxingDayMatch = DateTime.utc(2026, 12, 26, 15, 0);

        final mockHttp = MockClient((req) async {
          if (req.url.path.contains('soccer/eng.1')) {
            if (req.url.queryParameters['dates'] == '20261226') {
              return http.Response(
                jsonEncode({
                  'leagues': [
                    {
                      'logos': [
                        {
                          'href': 'https://a.espncdn.com/i/leaguelogos/soccer/500/23.png',
                          'rel': ['full', 'default'],
                        },
                        {
                          'href': 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/23.png',
                          'rel': ['full', 'dark'],
                        },
                      ],
                    },
                  ],
                  'events': [
                    {
                      'id': 'pl-boxing-1',
                      'date': boxingDayMatch.toIso8601String(),
                      'competitions': [
                        {
                          'date': boxingDayMatch.toIso8601String(),
                          'venue': {'fullName': 'Anfield'},
                          'status': {
                            'type': {'state': 'pre', 'shortDetail': 'Scheduled'},
                          },
                          'competitors': [
                            {
                              'homeAway': 'home',
                              'team': {
                                'displayName': 'Liverpool',
                                'shortDisplayName': 'Liverpool',
                                'abbreviation': 'LIV',
                                'color': 'd11317',
                                'logo': 'https://a.espncdn.com/i/teamlogos/soccer/500/364.png',
                              },
                            },
                            {
                              'homeAway': 'away',
                              'team': {
                                'displayName': 'Arsenal',
                                'shortDisplayName': 'Arsenal',
                                'abbreviation': 'ARS',
                                'color': 'e20520',
                                'logo': 'https://a.espncdn.com/i/teamlogos/soccer/500/359.png',
                              },
                            },
                          ],
                        },
                      ],
                    },
                  ],
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'leagues': [
                  {
                    'calendar': ['2026-12-26T07:00Z'],
                  },
                ],
                'events': const [],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'events': const []}), 200);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => nowUtc,
        );
        final snap = await service.loadEvents(
          channels: const [],
          sportsEpgWindowMap: const {},
        );

        expect(snap.events, hasLength(1));
        final ev = snap.events.first;
        expect(ev.competition, 'Premier League');
        expect(
          ev.competitionLogoUrl,
          'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/23.png',
        );
        expect(ev.venue, 'Anfield');
        expect(ev.homeAbbr, 'LIV');
        expect(ev.awayAbbr, 'ARS');
        expect(ev.homeColorHex, 'D11317');
      },
    );

    test(
      'loads upcoming NFL week via ESPN object calendar and Liga Endesa ACB via official acb.com RSC feed, linking local EPG channels',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 23, 12, 0);
        final nflKickoff = DateTime.utc(2026, 12, 25, 1, 15);
        final acbTipoff = DateTime.utc(2026, 12, 27, 20, 0);

        final acbPayload = [
          r'$',
          'div',
          null,
          {
            'data': {
              'teams': [
                {
                  'id': 4467,
                  'fullName': 'Barça',
                  'shortName': 'Barça',
                  'abbreviatedName': 'BAR',
                  'primaryColorHex': '#154284',
                  'logo':
                      'https://static.acb.com/img/www/clubes2024/2324BarcaLogoweb.png',
                  'secondaryLogo':
                      'https://static.acb.com/img/www/clubes2024/2324BarcaLogoweb.png',
                  'contrastRequired': false,
                },
                {
                  'id': 4479,
                  'fullName': 'Real Madrid',
                  'shortName': 'Real Madrid',
                  'abbreviatedName': 'RMB',
                  'primaryColorHex': '#1D428A',
                  'logo':
                      'https://static.acb.com/img/www/clubes2024/2324RealMadrid_Pos.png',
                  'secondaryLogo':
                      'https://static.acb.com/img/www/clubes2024/2324RealMadrid_Neg.png',
                  'contrastRequired': true,
                },
              ],
              'rounds': [
                {
                  'id': 6028,
                  'roundNumber': 14,
                  'matches': [
                    {
                      'id': 105500,
                      'homeTeam': r'$4d:props:data:teams:0',
                      'awayTeam': r'$4d:props:data:teams:1',
                      'homeTeamScore': 0,
                      'awayTeamScore': 0,
                      'startDateTime': acbTipoff.toIso8601String(),
                      'matchStatus': 'NOT_STARTED',
                      'isOnHalfTime': false,
                      'currentQuarter': 1,
                    },
                    {
                      'id': 105501,
                      'homeTeam': r'$4d:props:data:teams:0',
                      'awayTeam': r'$4d:props:data:teams:1',
                      'homeTeamScore': 0,
                      'awayTeamScore': 0,
                      'startDateTime': '2027-04-04T15:00:00Z',
                      'matchStatus': 'UNSCHEDULED',
                      'isOnHalfTime': false,
                      'currentQuarter': 1,
                    },
                  ],
                },
              ],
            },
          },
        ];
        final acbRscBody = '1:I["chunk"]\n4d:${jsonEncode(acbPayload)}\n';

        final mockHttp = MockClient((req) async {
          if (req.url.host.contains('acb.com')) {
            return http.Response(acbRscBody, 200);
          }
          if (req.url.path.contains('football/nfl')) {
            if (req.url.queryParameters['seasontype'] == '2' &&
                req.url.queryParameters['week'] == '16') {
              return http.Response(
                jsonEncode({
                  'leagues': [
                    {
                      'logos': [
                        {
                          'href':
                              'https://a.espncdn.com/i/teamlogos/leagues/500-dark/nfl.png',
                          'rel': ['full', 'dark'],
                        },
                      ],
                    },
                  ],
                  'events': [
                    {
                      'id': 'nfl-w16-1',
                      'name': 'Houston Texans at Philadelphia Eagles',
                      'date': nflKickoff.toIso8601String(),
                      'competitions': [
                        {
                          'date': nflKickoff.toIso8601String(),
                          'venue': {'fullName': 'Lincoln Financial Field'},
                          'status': {
                            'type': {'state': 'pre', 'shortDetail': 'Scheduled'},
                          },
                          'competitors': [
                            {
                              'homeAway': 'home',
                              'team': {
                                'displayName': 'Philadelphia Eagles',
                                'shortDisplayName': 'Eagles',
                                'abbreviation': 'PHI',
                                'color': '004C54',
                                'logo':
                                    'https://a.espncdn.com/i/teamlogos/nfl/500/scoreboard/phi.png',
                              },
                            },
                            {
                              'homeAway': 'away',
                              'team': {
                                'displayName': 'Houston Texans',
                                'shortDisplayName': 'Texans',
                                'abbreviation': 'HOU',
                                'color': '03202F',
                                'logo':
                                    'https://a.espncdn.com/i/teamlogos/nfl/500/scoreboard/hou.png',
                              },
                            },
                          ],
                        },
                      ],
                    },
                  ],
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'season': {'type': 2},
                'week': {'number': 15},
                'leagues': [
                  {
                    'calendar': [
                      {
                        'label': 'Regular Season',
                        'value': '2',
                        'entries': [
                          {
                            'value': '15',
                            'startDate': '2026-12-16T08:00Z',
                            'endDate': '2026-12-23T07:59Z',
                          },
                          {
                            'value': '16',
                            'startDate': '2026-12-23T08:00Z',
                            'endDate': '2026-12-30T07:59Z',
                          },
                        ],
                      },
                    ],
                  },
                ],
                'events': const [],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'events': const []}), 200);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => nowUtc,
        );

        final channels = [
          _makeChannel(
            id: 30,
            name: 'M+ Deportes FHD',
            tvgId: 'mdeportes.es',
            number: 30,
          ),
        ];
        final epg = <String, List<EpgProgram>>{
          'mdeportes.es': [
            EpgProgram(
              epgChannelId: 'mdeportes.es',
              normalizedChannelKey: 'mdeportes',
              title: 'DIRECTO NFL: Eagles - Texans',
              category: 'Sports',
              startUtcMs: nflKickoff
                  .subtract(const Duration(minutes: 10))
                  .millisecondsSinceEpoch,
              endUtcMs: nflKickoff
                  .add(const Duration(hours: 3))
                  .millisecondsSinceEpoch,
            ),
            EpgProgram(
              epgChannelId: 'mdeportes.es',
              normalizedChannelKey: 'mdeportes',
              title: 'DIRECTO Liga Endesa ACB: Barça - Real Madrid',
              category: 'Sports',
              startUtcMs: acbTipoff
                  .subtract(const Duration(minutes: 10))
                  .millisecondsSinceEpoch,
              endUtcMs: acbTipoff
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
            ),
          ],
        };

        final snap = await service.loadEvents(
          channels: channels,
          sportsEpgWindowMap: epg,
        );

        expect(snap.apiAvailable, isTrue);
        expect(snap.events, hasLength(2));

        final nflEv = snap.events.firstWhere((e) => e.competition == 'NFL');
        expect(nflEv.hasMatchup, isTrue);
        expect(nflEv.sport, SportKind.americanFootball);
        expect(nflEv.homeTeam, 'Philadelphia Eagles');
        expect(nflEv.awayTeam, 'Houston Texans');
        expect(nflEv.homeAbbr, 'PHI');
        expect(nflEv.awayAbbr, 'HOU');
        expect(
          nflEv.homeLogoUrl,
          'https://a.espncdn.com/i/teamlogos/nfl/500/scoreboard/phi.png',
        );
        expect(
          nflEv.competitionLogoUrl,
          'https://a.espncdn.com/i/teamlogos/leagues/500-dark/nfl.png',
        );
        expect(nflEv.hasDirectEpgChannel, isTrue);
        expect(
          nflEv.matchedChannels.first.primaryChannel.name,
          'M+ Deportes FHD',
        );

        final acbEv =
            snap.events.firstWhere((e) => e.competition == 'Liga Endesa ACB');
        expect(acbEv.hasMatchup, isTrue);
        expect(acbEv.sport, SportKind.basketball);
        expect(acbEv.homeTeam, 'Barça');
        expect(acbEv.awayTeam, 'Real Madrid');
        expect(acbEv.homeAbbr, 'BAR');
        expect(acbEv.awayAbbr, 'RMB');
        expect(
          acbEv.awayLogoUrl,
          'https://static.acb.com/img/www/clubes2024/2324RealMadrid_Neg.png',
        );
        expect(acbEv.homeScore, isNull);
        expect(acbEv.hasDirectEpgChannel, isTrue);
        expect(
          acbEv.matchedChannels.first.primaryChannel.name,
          'M+ Deportes FHD',
        );
      },
    );

    test(
      'parses official EuroLeague v2 + MotoGP PulseLive APIs, cross-references local EPG channels, and ignores unrelated EPG shows',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 23, 19, 30);
        final elStart = DateTime.utc(2026, 12, 23, 19, 0);
        final motoStart = DateTime.utc(2026, 12, 26, 13, 0);

        final mockHttp = MockClient((req) async {
          if (req.url.host.contains('euroleague.net')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'identifier': 'E2026_190',
                    'utcDate': elStart.toIso8601String(),
                    'played': false,
                    'gameStatus': 'Live',
                    'venue': {'name': 'PALAU BLAUGRANA'},
                    'local': {
                      'score': 48,
                      'club': {
                        'name': 'FC Barcelona',
                        'abbreviatedName': 'FC Barcelona',
                        'tvCode': 'BAR',
                        'images': {
                          'crest':
                              'https://media-cdn.incrowdsports.com/barca-basket.png',
                        },
                      },
                    },
                    'road': {
                      'score': 44,
                      'club': {
                        'name': 'Kosner Baskonia Vitoria-Gasteiz',
                        'abbreviatedName': 'Baskonia',
                        'tvCode': 'KBA',
                        'images': {
                          'crest':
                              'https://media-cdn.cortextech.io/baskonia.png',
                        },
                      },
                    },
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.host.contains('motogp.pulselive.com')) {
            return http.Response(
              jsonEncode([
                {
                  'id': 'mgp-test',
                  'kind': 'TEST',
                  'name': 'VALENCIA TEST',
                  'date_start': motoStart.toIso8601String(),
                },
                {
                  'id': 'mgp-gp-1',
                  'kind': 'GP',
                  'name': 'GRAN PREMIO DE ESPAÑA',
                  'date_start': motoStart.toIso8601String(),
                  'date_end': motoStart
                      .add(const Duration(hours: 2))
                      .toIso8601String(),
                  'circuit': {'name': 'CIRCUITO DE JEREZ'},
                },
              ]),
              200,
            );
          }
          return http.Response(jsonEncode({'events': const []}), 200);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => nowUtc,
        );

        final channels = [
          _makeChannel(id: 50, name: 'M+ Deportes 4K', tvgId: 'mdep.es'),
          _makeChannel(id: 51, name: 'M+ Deportes HD', tvgId: 'mdep.es'),
          _makeChannel(id: 52, name: 'DAZN MotoGP FHD', tvgId: 'motogp.es'),
        ];
        final epgMap = {
          'mdep.es': [
            // Matches the live EuroLeague API match -> links directly!
            EpgProgram(
              epgChannelId: 'mdep.es',
              normalizedChannelKey: 'mdeportes',
              title: 'DIRECTO Euroliga: Barça - Baskonia',
              category: 'Sports',
              startUtcMs: elStart
                  .subtract(const Duration(minutes: 10))
                  .millisecondsSinceEpoch,
              endUtcMs:
                  elStart.add(const Duration(hours: 2)).millisecondsSinceEpoch,
            ),
            // Unrelated EPG show -> MUST NOT create a standalone card!
            EpgProgram(
              epgChannelId: 'mdep.es',
              normalizedChannelKey: 'mdeportes',
              title: 'DIRECTO Torneo Random Regional: A - B',
              category: 'Sports',
              startUtcMs: nowUtc
                  .add(const Duration(hours: 1))
                  .millisecondsSinceEpoch,
              endUtcMs: nowUtc
                  .add(const Duration(hours: 3))
                  .millisecondsSinceEpoch,
            ),
          ],
        };

        final snap = await service.loadEvents(
          channels: channels,
          sportsEpgWindowMap: epgMap,
        );

        // Only the 2 API-verified events appear (EuroLeague + MotoGP GP; TEST & random EPG ignored)
        expect(snap.events, hasLength(2));

        final elGame = snap.events.firstWhere((e) => e.competition == 'Euroliga');
        expect(elGame.isLive, isTrue);
        expect(elGame.source, SportEventSource.hybrid);
        expect(elGame.homeScore, '48');
        expect(elGame.awayScore, '44');
        expect(elGame.venue, 'Palau Blaugrana');
        expect(elGame.homeLogoUrl,
            'https://media-cdn.incrowdsports.com/barca-basket.png');
        expect(elGame.awayLogoUrl, 'https://media-cdn.cortextech.io/baskonia.png');
        expect(elGame.matchedChannels, hasLength(1));
        expect(elGame.matchedChannels.first.isDirectEpgMatch, isTrue);
        expect(elGame.matchedChannels.first.versionCount, 2);

        final motoGp = snap.events.firstWhere((e) => e.competition == 'MotoGP');
        expect(motoGp.sport, SportKind.motorsport);
        expect(motoGp.venue, 'Circuito De Jerez');
        expect(motoGp.matchedChannels, isEmpty);
        expect(motoGp.officialBroadcasts, contains('DAZN MotoGP'));
      },
    );

    test(
      'extracts ESPN officialBroadcasts (preserving Netflix and filtering ERADM radio) and never assigns random DAZN fallback when EPG misses the fixture',
      () {
        final nowUtc = DateTime.utc(2026, 12, 25, 19, 0);
        final payload = {
          'events': [
            {
              'id': 'nfl-xmas-1',
              'name': 'Kansas City Chiefs at Pittsburgh Steelers',
              'date': nowUtc.toIso8601String(),
              'competitions': [
                {
                  'date': nowUtc.toIso8601String(),
                  'status': {
                    'displayClock': '10:24',
                    'type': {'state': 'in', 'shortDetail': 'Q2 10:24'},
                  },
                  'broadcasts': [
                    {
                      'market': 'national',
                      'names': ['ERADM', 'Netflix'],
                    },
                  ],
                  'geoBroadcasts': [
                    {
                      'type': {'shortName': 'Radio'},
                      'market': {'type': 'National'},
                      'media': {'shortName': 'ERADM'},
                    },
                    {
                      'type': {'shortName': 'Streaming'},
                      'market': {'type': 'National'},
                      'media': {'shortName': 'Netflix'},
                    },
                  ],
                  'competitors': [
                    {
                      'homeAway': 'home',
                      'score': '14',
                      'team': {
                        'displayName': 'Pittsburgh Steelers',
                        'shortDisplayName': 'Steelers',
                        'abbreviation': 'PIT',
                      },
                    },
                    {
                      'homeAway': 'away',
                      'score': '17',
                      'team': {
                        'displayName': 'Kansas City Chiefs',
                        'shortDisplayName': 'Chiefs',
                        'abbreviation': 'KC',
                      },
                    },
                  ],
                },
              ],
            },
          ],
        };

        final parsed = SportsEventsService.parseEspnScoreboardJson(
          payload,
          competitionLabel: 'NFL',
          sport: SportKind.americanFootball,
          slug: 'football/nfl',
          nowUtc: nowUtc,
        );
        expect(parsed, hasLength(1));
        expect(parsed.first.officialBroadcasts, ['Netflix']);
        expect(parsed.first.officialBroadcastSummary, 'Netflix');

        // Even with DAZN 1 and Movistar Deportes present in IPTV, missing EPG
        // match MUST leave matchedChannels empty (no wrong DAZN redirect).
        final merged = SportsEventsService.mergeApiAndEpgEvents(
          apiEvents: parsed,
          channels: [
            _makeChannel(id: 1, name: 'DAZN 1 FHD', tvgId: 'dazn1.es'),
            _makeChannel(
              id: 2,
              name: 'M+ Deportes FHD',
              tvgId: 'mdeportes.es',
            ),
          ],
          sportsEpgWindowMap: const {},
          nowUtc: nowUtc,
        );
        expect(merged, hasLength(1));
        expect(merged.first.matchedChannels, isEmpty);
        expect(merged.first.hasChannels, isFalse);
        expect(merged.first.officialBroadcasts, ['Netflix']);
      },
    );

    test(
      'rejects delayed replays, studio shows, and previous-year archive games while matching true live broadcasts and generic competition blocks',
      () {
        final kickoff = DateTime.utc(2026, 12, 25, 22, 30);
        final nowUtc = DateTime.utc(2026, 12, 25, 23, 15);

        final liveNflEvent = SportEvent(
          id: 'nfl-broncos-bills-2026',
          sport: SportKind.americanFootball,
          source: SportEventSource.espn,
          competition: 'NFL',
          title: 'Denver Broncos - Buffalo Bills',
          homeTeam: 'Denver Broncos',
          awayTeam: 'Buffalo Bills',
          homeScore: '14',
          awayScore: '10',
          statusDetail: 'Q2 07:12',
          startTimeUtc: kickoff,
          endTimeUtc: kickoff.add(const Duration(hours: 3, minutes: 15)),
          status: SportEventStatus.live,
          officialBroadcasts: const ['Netflix'],
          searchQuery: 'Broncos',
        );

        final nflNetwork = _makeChannel(
          id: 10,
          name: 'NFL NETWORK FHD',
          tvgId: 'nflnet.us',
        );
        final studioChannel = _makeChannel(
          id: 11,
          name: 'NFL STUDIO HD',
          tvgId: 'nflstudio.us',
        );
        final archiveChannel = _makeChannel(
          id: 12,
          name: 'NFL CLASSICS HD',
          tvgId: 'nflarchive.us',
        );

        // Case 1 (user bug): NFL NETWORK airs 2025 Rams@Seahawks at 23:15 and
        // delayed replays of Bills@Broncos at 01:00 and 09:00 next day; studio
        // channel airs NFL GameDay mentioning both teams in description; archive
        // channel airs "2025: Buffalo Bills at Denver Broncos" in 2026.
        final badEpgMap = <String, List<EpgProgram>>{
          'nflnet.us': [
            EpgProgram(
              epgChannelId: 'nflnet.us',
              normalizedChannelKey: 'nflnetwork',
              title: '2025: Los Angeles Rams at Seattle Seahawks',
              description: 'Next up: Buffalo Bills at Denver Broncos replay.',
              category: 'Sports',
              startUtcMs: DateTime.utc(2026, 12, 25, 22, 0)
                  .millisecondsSinceEpoch,
              endUtcMs: DateTime.utc(2026, 12, 25, 23, 30)
                  .millisecondsSinceEpoch,
            ),
            EpgProgram(
              epgChannelId: 'nflnet.us',
              normalizedChannelKey: 'nflnetwork',
              title: 'Buffalo Bills at Denver Broncos',
              category: 'Sports',
              startUtcMs: DateTime.utc(2026, 12, 26, 1, 0)
                  .millisecondsSinceEpoch,
              endUtcMs: DateTime.utc(2026, 12, 26, 4, 0)
                  .millisecondsSinceEpoch,
            ),
            EpgProgram(
              epgChannelId: 'nflnet.us',
              normalizedChannelKey: 'nflnetwork',
              title: 'Buffalo Bills at Denver Broncos',
              category: 'Sports',
              startUtcMs: DateTime.utc(2026, 12, 26, 9, 0)
                  .millisecondsSinceEpoch,
              endUtcMs: DateTime.utc(2026, 12, 26, 12, 0)
                  .millisecondsSinceEpoch,
            ),
          ],
          'nflstudio.us': [
            EpgProgram(
              epgChannelId: 'nflstudio.us',
              normalizedChannelKey: 'nflstudio',
              title: 'NFL GameDay',
              description:
                  'Live studio breakdown of Buffalo Bills vs Denver Broncos.',
              category: 'Sports',
              startUtcMs: DateTime.utc(2026, 12, 25, 22, 0)
                  .millisecondsSinceEpoch,
              endUtcMs: DateTime.utc(2026, 12, 25, 23, 30)
                  .millisecondsSinceEpoch,
            ),
          ],
          'nflarchive.us': [
            EpgProgram(
              epgChannelId: 'nflarchive.us',
              normalizedChannelKey: 'nflclassics',
              title: '2025: Buffalo Bills at Denver Broncos',
              category: 'Sports',
              startUtcMs: DateTime.utc(2026, 12, 25, 22, 25)
                  .millisecondsSinceEpoch,
              endUtcMs: DateTime.utc(2026, 12, 26, 1, 30)
                  .millisecondsSinceEpoch,
            ),
          ],
        };

        final noMatchMerged = SportsEventsService.mergeApiAndEpgEvents(
          apiEvents: [liveNflEvent],
          channels: [nflNetwork, studioChannel, archiveChannel],
          sportsEpgWindowMap: badEpgMap,
          nowUtc: nowUtc,
        );
        expect(noMatchMerged, hasLength(1));
        expect(noMatchMerged.first.matchedChannels, isEmpty);
        expect(noMatchMerged.first.hasChannels, isFalse);
        expect(noMatchMerged.first.officialBroadcasts, ['Netflix']);

        // Case 2: real live broadcast + generic competition block with teams in
        // description MUST match, and duplicate slots on the same channel pick
        // the program closest to kickoff without duplicating variants.
        final realDirectCh = _makeChannel(
          id: 20,
          name: 'M+ Deportes FHD',
          tvgId: 'mdep.es',
        );
        final genericBlockCh = _makeChannel(
          id: 21,
          name: 'ESPN FHD',
          tvgId: 'espn.es',
        );
        final closestProgram = EpgProgram(
          epgChannelId: 'mdep.es',
          normalizedChannelKey: 'mdeportes',
          title: 'DIRECTO: Denver Broncos vs Buffalo Bills',
          category: 'Sports',
          startUtcMs: DateTime.utc(2026, 12, 25, 22, 25)
              .millisecondsSinceEpoch,
          endUtcMs: DateTime.utc(2026, 12, 26, 1, 40).millisecondsSinceEpoch,
        );
        final earlierProgram = EpgProgram(
          epgChannelId: 'mdep.es',
          normalizedChannelKey: 'mdeportes',
          title: 'DIRECTO: Denver Broncos vs Buffalo Bills',
          category: 'Sports',
          startUtcMs: DateTime.utc(2026, 12, 25, 21, 45)
              .millisecondsSinceEpoch,
          endUtcMs: DateTime.utc(2026, 12, 26, 1, 30).millisecondsSinceEpoch,
        );
        final goodEpgMap = <String, List<EpgProgram>>{
          ...badEpgMap,
          'mdep.es': [earlierProgram, closestProgram],
          'espn.es': [
            EpgProgram(
              epgChannelId: 'espn.es',
              normalizedChannelKey: 'espn',
              title: 'DIRECTO NFL',
              description: 'Partido en directo: Denver Broncos vs Buffalo Bills',
              category: 'Sports',
              startUtcMs: DateTime.utc(2026, 12, 25, 22, 25)
                  .millisecondsSinceEpoch,
              endUtcMs: DateTime.utc(2026, 12, 26, 1, 30)
                  .millisecondsSinceEpoch,
            ),
          ],
        };

        final matched = SportsEventsService.mergeApiAndEpgEvents(
          apiEvents: [liveNflEvent],
          channels: [
            nflNetwork,
            studioChannel,
            archiveChannel,
            realDirectCh,
            genericBlockCh,
          ],
          sportsEpgWindowMap: goodEpgMap,
          nowUtc: nowUtc,
        );
        expect(matched, hasLength(1));
        expect(matched.first.matchedChannels, hasLength(2));
        final mdepGroup = matched.first.matchedChannels.firstWhere(
          (g) => g.primaryChannel.id == 20,
        );
        expect(mdepGroup.versionCount, 1);
        expect(
          mdepGroup.matchedProgram?.startUtcMs,
          closestProgram.startUtcMs,
        );
        expect(
          matched.first.matchedChannels.any((g) => g.primaryChannel.id == 21),
          isTrue,
        );
        expect(
          matched.first.matchedChannels.any((g) => g.primaryChannel.id == 10),
          isFalse,
        );
      },
    );

    test(
      'persists API sports batch in SharedPreferences and hydrates stale-while-revalidate snapshot merged with local EPG',
      () async {
        SharedPreferences.setMockInitialValues({});
        final nowUtc = DateTime.utc(2026, 12, 25, 19, 0);

        final mockHttp = MockClient((req) async {
          if (req.url.path.contains('football/nfl')) {
            return http.Response(
              jsonEncode({
                'events': [
                  {
                    'id': 'nfl-cache-1',
                    'name': 'Chiefs at Steelers',
                    'date': nowUtc.toIso8601String(),
                    'competitions': [
                      {
                        'date': nowUtc.toIso8601String(),
                        'status': {
                          'type': {'state': 'in', 'shortDetail': 'Q1 08:12'},
                        },
                        'geoBroadcasts': [
                          {
                            'type': {'shortName': 'Streaming'},
                            'market': {'type': 'National'},
                            'media': {'shortName': 'Netflix'},
                          },
                        ],
                        'competitors': [
                          {
                            'homeAway': 'home',
                            'score': '7',
                            'team': {
                              'displayName': 'Pittsburgh Steelers',
                              'shortDisplayName': 'Steelers',
                            },
                          },
                          {
                            'homeAway': 'away',
                            'score': '7',
                            'team': {
                              'displayName': 'Kansas City Chiefs',
                              'shortDisplayName': 'Chiefs',
                            },
                          },
                        ],
                      },
                    ],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'events': const []}), 200);
        });

        final writer = SportsEventsService(
          httpClient: mockHttp,
          clock: () => nowUtc,
        );
        final firstSnap = await writer.loadEvents(
          channels: const [],
          sportsEpgWindowMap: const {},
        );
        expect(firstSnap.events, hasLength(1));
        // Allow unawaited disk write microtask to settle.
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Fresh service instance with failing HTTP still hydrates instantly from disk.
        final offlineReader = SportsEventsService(
          httpClient: MockClient((_) async => throw Exception('offline')),
          clock: () => nowUtc.add(const Duration(minutes: 5)),
        );
        final cachedSnap = await offlineReader.loadCachedEvents(
          channels: [
            _makeChannel(id: 99, name: 'M+ Deportes FHD', tvgId: 'mdep.es'),
          ],
          sportsEpgWindowMap: {
            'mdep.es': [
              EpgProgram(
                epgChannelId: 'mdep.es',
                normalizedChannelKey: 'mdeportes',
                title: 'DIRECTO NFL: Steelers - Chiefs',
                category: 'Sports',
                startUtcMs: nowUtc
                    .subtract(const Duration(minutes: 10))
                    .millisecondsSinceEpoch,
                endUtcMs: nowUtc
                    .add(const Duration(hours: 3))
                    .millisecondsSinceEpoch,
              ),
            ],
          },
        );

        expect(cachedSnap, isNotNull);
        expect(cachedSnap!.events, hasLength(1));
        expect(cachedSnap.events.first.officialBroadcasts, ['Netflix']);
        expect(cachedSnap.events.first.hasChannels, isTrue);
        expect(
          cachedSnap.events.first.matchedChannels.first.primaryChannel.id,
          99,
        );
      },
    );

    test(
      'AppDatabase.getSportsEpgWindowMap stays read-only on schema v9 and filters sports/DIRECTO rows',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final raw = await db.database;
        final version = (await raw.rawQuery('PRAGMA user_version'))
            .first['user_version'];
        expect(version, 9);

        final nowUtc = DateTime.now().toUtc();
        await db.replaceEpgData(
          [
            EpgProgram(
              epgChannelId: 'dazn1.es',
              normalizedChannelKey: 'dazn1',
              title: 'DIRECTO Copa del Rey: Sevilla - Betis',
              category: 'Sports',
              startUtcMs: nowUtc.millisecondsSinceEpoch,
              endUtcMs: nowUtc.add(const Duration(hours: 2)).millisecondsSinceEpoch,
            ),
            EpgProgram(
              epgChannelId: 'la1.es',
              normalizedChannelKey: 'la1',
              title: 'Telediario 2',
              category: 'News',
              startUtcMs: nowUtc.millisecondsSinceEpoch,
              endUtcMs: nowUtc.add(const Duration(hours: 1)).millisecondsSinceEpoch,
            ),
          ],
          const {'dazn1': 'dazn1.es', 'la1': 'la1.es'},
        );

        final map = await db.getSportsEpgWindowMap(
          nowUtc.subtract(const Duration(hours: 1)),
          nowUtc.add(const Duration(hours: 24)),
        );
        expect(map.containsKey('dazn1.es'), isTrue);
        expect(map.containsKey('la1.es'), isFalse);
      },
    );
  });

  group('SportsTabView UI & D-pad header navigation', () {
    SportEvent buildLiveMatchEvent(List<Channel> variants) {
      return SportEvent(
        id: 'live-1',
        sport: SportKind.football,
        source: SportEventSource.hybrid,
        competition: 'LaLiga',
        title: 'Real Madrid - FC Barcelona',
        homeTeam: 'Real Madrid',
        awayTeam: 'FC Barcelona',
        homeScore: '2',
        awayScore: '1',
        statusDetail: "67'",
        startTimeUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
        status: SportEventStatus.live,
        matchedChannels: [
          SportChannelGroup(
            normalizedKey: 'dazn1',
            displayName: 'DAZN 1',
            primaryChannel: variants.first,
            variants: variants,
            isDirectEpgMatch: true,
          ),
        ],
        searchQuery: 'Real Madrid',
      );
    }

    SportEvent buildUpcomingNoChannelEvent() {
      return SportEvent(
        id: 'up-1',
        sport: SportKind.basketball,
        source: SportEventSource.espn,
        competition: 'NBA',
        title: 'Lakers - Celtics',
        homeTeam: 'Los Angeles Lakers',
        awayTeam: 'Boston Celtics',
        startTimeUtc: DateTime.now().toUtc().add(const Duration(hours: 3)),
        status: SportEventStatus.upcoming,
        matchedChannels: const [],
        officialBroadcasts: const ['Netflix'],
        searchQuery: 'Lakers',
      );
    }

    testWidgets(
      'renders Live & Upcoming sections, filters by sport, opens channel picker for multi-version channels, and opens search when no channel matched',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final daznVariants = [
          _makeChannel(
            id: 101,
            name: '(4K) DAZN 1',
            groupName: '02 · DEPORTES · FAVORITOS',
            number: 1,
          ),
          _makeChannel(
            id: 102,
            name: '(FHD) DAZN 1',
            groupName: '09 · M+ DEPORTES Y DAZN',
            number: 2,
          ),
          _makeChannel(
            id: 103,
            name: 'DAZN 1 HD',
            groupName: '09 · M+ DEPORTES Y DAZN',
            number: 3,
          ),
        ];

        final liveMatch = buildLiveMatchEvent(daznVariants);
        final upcomingNba = buildUpcomingNoChannelEvent();

        Channel? playedChannel;
        String? searchedQuery;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(
                () => _StubSportsScheduleNotifier(
                  SportsScheduleState(
                    events: [liveMatch, upcomingNba],
                    lastUpdatedUtc: DateTime.now().toUtc(),
                    apiAvailable: true,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SportsTabView(
                  isMobile: false,
                  autoLoad: false,
                  onPlayChannel: (ch) => playedChannel = ch,
                  onSearchChannel: (q) => searchedQuery = q,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Compact header removes redundant "Deportes" title and "Próximos eventos"
        // divider; competition badge lives on top-left artwork and bottom meta
        // prioritizes time + sanitized channel without version counts.
        expect(find.text('Deportes'), findsNothing);
        expect(find.text('Próximos eventos'), findsNothing);
        expect(find.text('En directo ahora'), findsOneWidget);
        expect(find.text('LaLiga'), findsOneWidget);
        expect(find.text('NBA'), findsOneWidget);
        expect(find.text('Real Madrid vs FC Barcelona'), findsOneWidget);
        expect(find.text('Real Madrid 2 - 1 FC Barcelona'), findsNothing);
        expect(find.text('2 - 1'), findsOneWidget);
        expect(find.text('DAZN 1'), findsOneWidget);
        expect(find.textContaining('DAZN 1 (3)'), findsNothing);
        expect(find.text('Ver ahora'), findsNothing);
        expect(find.text('Buscar canal'), findsNothing);

        // Compact sports card paints its rounded border via foregroundDecoration
        // on top of the clipped artwork so full-bleed corners never bleed over
        // the border.
        final cardContainer = tester
            .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
            .where((c) => c.clipBehavior == Clip.antiAlias)
            .first;
        expect(
          (cardContainer.decoration as BoxDecoration?)?.border,
          isNull,
        );
        expect(
          (cardContainer.foregroundDecoration as BoxDecoration?)?.border,
          isNotNull,
        );

        // Clean broken channel prefixes like "() M+ VAMOS"
        expect(
          SportsEventsService.cleanLogicalChannelName('(FHD) M+ VAMOS', 2),
          'M+ VAMOS',
        );
        expect(
          SportsEventsService.cleanLogicalChannelName('() M+ VAMOS', 1),
          'M+ VAMOS',
        );

        // Sanitization unit checks for channel titles & M3U groups
        expect(formatCleanChannelTitle('(FHD) DAZN 1'), 'DAZN 1');
        expect(formatCleanChannelTitle('DAZN 1 HD'), 'DAZN 1');
        expect(formatCleanChannelTitle('(SD) DAZN 1'), 'DAZN 1');
        expect(formatCleanChannelTitle('() M+ VAMOS'), 'M+ VAMOS');
        expect(
          formatCleanM3uGroupName('02 · DEPORTES · FAVORITOS'),
          'Favoritos',
        );
        expect(
          formatCleanM3uGroupName('09 · M+ DEPORTES Y DAZN'),
          'M+ Deportes y DAZN',
        );

        // Tapping the compact multi-version card directly opens the Broadcast
        // Match Center dialog: matchup teams + score, signal switcher header,
        // grouped channel header once, cleaned M3U origin rows, and quality tags.
        await tester.tap(find.text('Real Madrid vs FC Barcelona'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('Real Madrid'),
          ),
          findsWidgets,
        );
        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('FC Barcelona'),
          ),
          findsWidgets,
        );
        expect(find.text('Real Madrid 2 - 1 FC Barcelona'), findsNothing);
        expect(find.text('2 - 1'), findsNWidgets(2));
        expect(find.text('Elegir señal'), findsOneWidget);
        expect(find.text('DAZN 1'), findsWidgets);
        expect(find.text('Recomendado'), findsOneWidget);
        expect(find.text('Sugerido'), findsNothing);
        expect(find.text('Favoritos'), findsOneWidget);
        expect(find.text('M+ Deportes y DAZN'), findsNWidgets(2));
        expect(find.text('4K'), findsOneWidget);
        expect(find.text('FHD'), findsOneWidget);
        expect(find.text('(FHD) DAZN 1'), findsNothing);

        await tester.tap(find.text('FHD'));
        await tester.pumpAndSettle();
        expect(playedChannel?.id, 102);

        // Filtering by Baloncesto hides LaLiga match and shows NBA match
        await tester.tap(find.text('Baloncesto'));
        await tester.pump();
        expect(find.text('Real Madrid vs FC Barcelona'), findsNothing);
        expect(find.text('Real Madrid 2 - 1 FC Barcelona'), findsNothing);
        expect(find.text('Los Angeles Lakers vs Boston Celtics'), findsOneWidget);

        // New dedicated sport filter chips are rendered
        expect(find.text('Fútbol americano'), findsOneWidget);
        expect(find.text('Tenis'), findsOneWidget);
        expect(find.text('Pádel'), findsOneWidget);

        // Tapping a card without matched EPG opens Broadcast Match Center modal
        // with official broadcast and secondary "Buscar en tu lista IPTV" action.
        await tester.tap(find.text('Los Angeles Lakers vs Boston Celtics'));
        await tester.pumpAndSettle();
        expect(find.text('Sin canal en tu EPG'), findsWidgets);
        expect(find.text('Dónde verlo: Netflix'), findsWidgets);
        expect(find.text('Buscar en tu lista IPTV'), findsOneWidget);

        await tester.tap(find.text('Buscar en tu lista IPTV'));
        await tester.pumpAndSettle();
        expect(searchedQuery, 'Lakers');
      },
    );

    testWidgets(
      'groups upcoming events by day and filters schedule via the Day Calendar Rail',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final nowLocal = DateTime.now();
        final todayLate = DateTime(nowLocal.year, nowLocal.month, nowLocal.day, 23, 30)
            .toUtc();
        final tomorrowEvening = DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day + 1,
          20,
          0,
        ).toUtc();

        final todayEvent = SportEvent(
          id: 'day-today',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'LaLiga',
          title: 'Sevilla - Real Betis',
          homeTeam: 'Sevilla',
          awayTeam: 'Real Betis',
          startTimeUtc: todayLate,
          status: SportEventStatus.upcoming,
          searchQuery: 'Sevilla',
        );
        final tomorrowEvent = SportEvent(
          id: 'day-tomorrow',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'Premier League',
          title: 'Liverpool - Arsenal',
          homeTeam: 'Liverpool',
          awayTeam: 'Arsenal',
          startTimeUtc: tomorrowEvening,
          status: SportEventStatus.upcoming,
          searchQuery: 'Liverpool',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(
                () => _StubSportsScheduleNotifier(
                  SportsScheduleState(
                    events: [todayEvent, tomorrowEvent],
                    lastUpdatedUtc: DateTime.now().toUtc(),
                    apiAvailable: true,
                  ),
                ),
              ),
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

        // Both matches render by default and the compact 7-day popover filters by day
        expect(find.text('7 días'), findsOneWidget);
        expect(find.text('Sevilla vs Real Betis'), findsOneWidget);
        expect(find.text('Liverpool vs Arsenal'), findsOneWidget);

        // Opening the compact day popover and selecting "Mañana" filters out today's match
        await tester.tap(find.text('7 días'));
        await tester.pumpAndSettle();
        expect(find.text('Hoy'), findsWidgets);
        expect(find.text('Mañana'), findsWidgets);
        await tester.tap(find.text('Mañana').last);
        await tester.pumpAndSettle();
        expect(find.text('Sevilla vs Real Betis'), findsNothing);
        expect(find.text('Liverpool vs Arsenal'), findsOneWidget);
      },
    );

    testWidgets(
      'renders non-team events with distinct Broadcast Event Pass layout and Spanish session badge',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final f1Event = SportEvent(
          id: 'f1-live',
          sport: SportKind.motorsport,
          source: SportEventSource.espn,
          competition: 'Fórmula 1',
          title: 'Spanish GP · Race',
          venue: 'Circuit de Barcelona-Catalunya',
          startTimeUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 20)),
          status: SportEventStatus.live,
          statusDetail: 'En directo',
          searchQuery: 'F1',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(
                () => _StubSportsScheduleNotifier(
                  SportsScheduleState(
                    events: [f1Event],
                    lastUpdatedUtc: DateTime.now().toUtc(),
                    apiAvailable: true,
                  ),
                ),
              ),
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

        expect(find.text('Fórmula 1'), findsOneWidget);
        expect(find.text('Spanish GP'), findsOneWidget);
        expect(
          find.text('Carrera · Circuit de Barcelona-Catalunya'),
          findsOneWidget,
        );
        expect(find.text('VS'), findsNothing);
      },
    );

    testWidgets(
      'mobile SportsTabView plays single-version channel directly without extra dialog and lays out cleanly on narrow screens',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final singleChannel = _makeChannel(id: 201, name: 'M+ LaLiga FHD');
        final liveMatch = buildLiveMatchEvent([singleChannel]);

        Channel? playedChannel;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(
                () => _StubSportsScheduleNotifier(
                  SportsScheduleState(
                    events: [liveMatch],
                    lastUpdatedUtc: DateTime.now().toUtc(),
                    apiAvailable: true,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SportsTabView(
                  isMobile: true,
                  autoLoad: false,
                  onPlayChannel: (ch) => playedChannel = ch,
                  onSearchChannel: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('En directo ahora'), findsOneWidget);
        expect(find.text('Real Madrid vs FC Barcelona'), findsOneWidget);
        expect(find.text('Real Madrid 2 - 1 FC Barcelona'), findsNothing);
        expect(find.text('2 - 1'), findsOneWidget);
        await tester.tap(find.text('Real Madrid vs FC Barcelona'));
        await tester.pump();
        expect(playedChannel?.id, 201);
        expect(find.text('Elegir señal'), findsNothing);
      },
    );

    testWidgets(
      'filters American Football, Tennis, and Padel independently via dedicated chips',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final future = DateTime.now().toUtc().add(const Duration(hours: 2));
        final nflEvent = SportEvent(
          id: 'nfl-1',
          sport: SportKind.americanFootball,
          source: SportEventSource.espn,
          competition: 'NFL',
          title: 'Bears vs Packers',
          homeTeam: 'Bears',
          awayTeam: 'Packers',
          startTimeUtc: future,
          status: SportEventStatus.upcoming,
          searchQuery: 'NFL',
        );
        final tennisEvent = SportEvent(
          id: 'tennis-1',
          sport: SportKind.tennis,
          source: SportEventSource.espn,
          competition: 'Tenis',
          title: 'Alcaraz vs Sinner',
          homeTeam: 'Alcaraz',
          awayTeam: 'Sinner',
          startTimeUtc: future,
          status: SportEventStatus.upcoming,
          searchQuery: 'Alcaraz',
        );
        final padelEvent = SportEvent(
          id: 'padel-1',
          sport: SportKind.padel,
          source: SportEventSource.espn,
          competition: 'Premier Padel',
          title: 'Coello / Tapia vs Galán / Chingotto',
          homeTeam: 'Coello / Tapia',
          awayTeam: 'Galán / Chingotto',
          startTimeUtc: future,
          status: SportEventStatus.upcoming,
          searchQuery: 'Premier Padel',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(
                () => _StubSportsScheduleNotifier(
                  SportsScheduleState(
                    events: [nflEvent, tennisEvent, padelEvent],
                    lastUpdatedUtc: DateTime.now().toUtc(),
                    apiAvailable: true,
                  ),
                ),
              ),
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

        await tester.ensureVisible(find.text('Fútbol americano'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Fútbol americano'));
        await tester.pump();
        expect(find.text('Bears vs Packers'), findsOneWidget);
        expect(find.text('Alcaraz vs Sinner'), findsNothing);
        expect(find.text('Coello / Tapia vs Galán / Chingotto'), findsNothing);

        await tester.ensureVisible(find.text('Tenis').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tenis').first);
        await tester.pump();
        expect(find.text('Bears vs Packers'), findsNothing);
        expect(find.text('Alcaraz vs Sinner'), findsOneWidget);
        expect(find.text('Coello / Tapia vs Galán / Chingotto'), findsNothing);

        await tester.ensureVisible(find.text('Pádel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pádel'));
        await tester.pump();
        expect(find.text('Bears vs Packers'), findsNothing);
        expect(find.text('Alcaraz vs Sinner'), findsNothing);
        expect(find.text('Coello / Tapia vs Galán / Chingotto'), findsOneWidget);
      },
    );

    testWidgets(
      'handleHeaderSectionTabKeyEvent navigates cleanly between live, movies, series and sports tabs',
      (tester) async {
        final liveNode = FocusNode(debugLabel: 'live');
        final moviesNode = FocusNode(debugLabel: 'movies');
        final seriesNode = FocusNode(debugLabel: 'series');
        final sportsNode = FocusNode(debugLabel: 'sports');
        addTearDown(() {
          liveNode.dispose();
          moviesNode.dispose();
          seriesNode.dispose();
          sportsNode.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Focus(
                onKeyEvent: (_, event) => handleHeaderSectionTabKeyEvent(
                  event,
                  primaryFocus: FocusManager.instance.primaryFocus,
                  liveTabNode: liveNode,
                  moviesTabNode: moviesNode,
                  seriesTabNode: seriesNode,
                  sportsTabNode: sportsNode,
                ),
                child: Row(
                  children: [
                    Focus(focusNode: liveNode, child: const Text('TV')),
                    Focus(focusNode: moviesNode, child: const Text('Películas')),
                    Focus(focusNode: seriesNode, child: const Text('Series')),
                    Focus(focusNode: sportsNode, child: const Text('Deportes')),
                  ],
                ),
              ),
            ),
          ),
        );

        seriesNode.requestFocus();
        await tester.pump();
        expect(seriesNode.hasPrimaryFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(sportsNode.hasPrimaryFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(seriesNode.hasPrimaryFocus, isTrue);
      },
    );

    test(
      'SportsScheduleNotifier carga horizonte corto (1 día) en Inicio y amplía a 7 días al abrir Deportes sin recargar groupAll',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Lista Deportes',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/sports.m3u',
          ),
        );
        await db.replacePlaylistChannels(plId, [
          Channel(
            playlistId: plId,
            channelNumber: 1,
            name: 'DAZN LaLiga FHD',
            normalizedName: ChannelNameNormalizer.normalize('DAZN LaLiga FHD'),
            streamUrl: 'https://iptv.example.com/live/dazn.ts',
            groupName: 'Deportes',
            tvgId: 'daznlaliga.es',
          ),
          Channel(
            playlistId: plId,
            channelNumber: 2,
            name: 'Canal Cocina HD',
            normalizedName: ChannelNameNormalizer.normalize('Canal Cocina HD'),
            streamUrl: 'https://iptv.example.com/live/cocina.ts',
            groupName: 'Lifestyle',
            tvgId: 'cocina.es',
          ),
        ]);

        final nowUtc = DateTime.now().toUtc();
        final todayKickoff = nowUtc.add(const Duration(hours: 2));
        final day4Kickoff = nowUtc.add(const Duration(days: 4));

        await db.replaceEpgData(
          [
            EpgProgram(
              epgChannelId: 'daznlaliga.es',
              normalizedChannelKey: 'daznlaliga',
              title: 'DIRECTO: Real Madrid vs Sevilla',
              category: 'Fútbol',
              startUtcMs: todayKickoff.millisecondsSinceEpoch,
              endUtcMs: todayKickoff
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
            ),
            EpgProgram(
              epgChannelId: 'daznlaliga.es',
              normalizedChannelKey: 'daznlaliga',
              title: 'DIRECTO: Barcelona vs Valencia',
              category: 'Fútbol',
              startUtcMs: day4Kickoff.millisecondsSinceEpoch,
              endUtcMs: day4Kickoff
                  .add(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
            ),
          ],
          const {'daznlaliga': 'daznlaliga.es'},
        );

        var apiHttpCalls = 0;
        final mockHttp = MockClient((req) async {
          apiHttpCalls++;
          if (req.url.path.contains('soccer/esp.1/scoreboard')) {
            return http.Response(
              jsonEncode({
                'events': [
                  {
                    'id': 'ev-today',
                    'date': todayKickoff.toIso8601String(),
                    'name': 'Real Madrid vs Sevilla',
                    'competitions': [
                      {
                        'status': {
                          'type': {'state': 'pre', 'shortDetail': 'Hoy'},
                        },
                        'competitors': [
                          {
                            'homeAway': 'home',
                            'team': {'displayName': 'Real Madrid'},
                          },
                          {
                            'homeAway': 'away',
                            'team': {'displayName': 'Sevilla'},
                          },
                        ],
                      },
                    ],
                  },
                  {
                    'id': 'ev-day4',
                    'date': day4Kickoff.toIso8601String(),
                    'name': 'Barcelona vs Valencia',
                    'competitions': [
                      {
                        'status': {
                          'type': {'state': 'pre', 'shortDetail': 'Día 4'},
                        },
                        'competitors': [
                          {
                            'homeAway': 'home',
                            'team': {'displayName': 'Barcelona'},
                          },
                          {
                            'homeAway': 'away',
                            'team': {'displayName': 'Valencia'},
                          },
                        ],
                      },
                    ],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{"events":[]}', 200);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          enableDiskCache: false,
          enableDynamicLogoLookup: false,
        );
        final repo = _RecordingSportsRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            sportsEventsServiceProvider.overrideWithValue(service),
            kromaControllerProvider.overrideWith(
              () => _SportsStaticController(plId),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(sportsScheduleProvider.notifier);

        // 1. Home loads short 1-day EPG horizon (-2h .. +26h = 28h span).
        await notifier.ensureLoaded(fullWeek: false);
        expect(repo.requestedWindowSpans, hasLength(1));
        expect(repo.requestedWindowSpans.first.inHours, 28);
        expect(repo.getChannelsForGroupCalls, 0);
        expect(repo.getChannelsMatchingEpgKeysCalls, 1);

        final afterHome = container.read(sportsScheduleProvider).events;
        final todayEvHome =
            afterHome.firstWhere((e) => e.id.contains('ev-today'));
        final day4EvHome =
            afterHome.firstWhere((e) => e.id.contains('ev-day4'));
        expect(todayEvHome.hasChannels, isTrue);
        expect(day4EvHome.hasChannels, isFalse);

        // Calling ensureLoaded(fullWeek: false) again within 3m is a no-op.
        await notifier.ensureLoaded(fullWeek: false);
        expect(repo.requestedWindowSpans, hasLength(1));

        // 2. Opening Sports tab requests fullWeek: true -> upgrades EPG window
        // to 7 days (-2h .. +7d = 170h span) reusing the fresh API cache.
        final httpCallsBeforeUpgrade = apiHttpCalls;
        await notifier.ensureLoaded(fullWeek: true);
        expect(repo.requestedWindowSpans, hasLength(2));
        expect(repo.requestedWindowSpans.last.inHours, 170);
        expect(repo.getChannelsForGroupCalls, 0);
        expect(apiHttpCalls, httpCallsBeforeUpgrade);

        final afterSportsTab = container.read(sportsScheduleProvider).events;
        final day4EvFull =
            afterSportsTab.firstWhere((e) => e.id.contains('ev-day4'));
        expect(day4EvFull.hasChannels, isTrue);
      },
    );
  });

  group('SportsEventsService — UTF-8 decoding, mojibake repair & HTML entities', () {
    test(
      'sanitizeDisplayText repairs UTF-8-as-Latin-1 mojibake and HTML entities without altering valid UTF-8 text',
      () {
        String asMojibake(String validUtf8) =>
            latin1.decode(utf8.encode(validUtf8));

        // 1. Mojibake repair
        expect(
          SportsEventsService.sanitizeDisplayText(asMojibake('Atlético de Madrid')),
          'Atlético de Madrid',
        );
        expect(
          SportsEventsService.sanitizeDisplayText(asMojibake('Unicaja Málaga')),
          'Unicaja Málaga',
        );
        expect(
          SportsEventsService.sanitizeDisplayText(asMojibake('FC Barça')),
          'FC Barça',
        );
        expect(
          SportsEventsService.sanitizeDisplayText(asMojibake('España')),
          'España',
        );
        expect(
          SportsEventsService.sanitizeDisplayText(asMojibake('Deportivo Alavés')),
          'Deportivo Alavés',
        );
        expect(
          SportsEventsService.sanitizeDisplayText(asMojibake('Fórmula 1')),
          'Fórmula 1',
        );

        // 2. HTML entities (named, decimal, hex, &nbsp;)
        expect(
          SportsEventsService.sanitizeDisplayText(
            '  Atl&eacute;tico de Madrid  &amp;  Deportivo Alav&#233;s  ',
          ),
          'Atlético de Madrid & Deportivo Alavés',
        );
        expect(
          SportsEventsService.sanitizeDisplayText(
            'Bar&#xe7;a&nbsp;&middot;&nbsp;M&aacute;laga &apos;B&apos; &#39;Espa&ntilde;a&#x27;',
          ),
          "Barça · Málaga 'B' 'España'",
        );

        // 3. Valid UTF-8 strings must NEVER be altered
        const validSamples = [
          'Atlético de Madrid',
          'FC Barça',
          'Alavés',
          'Málaga',
          'Fórmula 1',
          'Cádiz',
          'Peñarol',
          'São Paulo',
          'SÃO PAULO',
          'Girona · Barça',
        ];
        for (final sample in validSamples) {
          expect(SportsEventsService.sanitizeDisplayText(sample), sample);
        }

        // 4. SportEvent.fromCacheJson cleans cached mojibake / HTML entities
        final cached = SportEvent.fromCacheJson({
          'id': 'cached-1',
          'sport': 'football',
          'source': 'espn',
          'competition': asMojibake('Fórmula 1'),
          'title': '${asMojibake('Atlético de Madrid')} - Alav&#233;s',
          'homeTeam': asMojibake('Atlético de Madrid'),
          'awayTeam': 'Deportivo Alav&eacute;s',
          'venue': asMojibake('Málaga'),
          'startUtcMs': DateTime.utc(2026, 12, 26, 20, 0).millisecondsSinceEpoch,
          'status': 'upcoming',
          'searchQuery': asMojibake('Atlético'),
        });
        expect(cached, isNotNull);
        expect(cached!.competition, 'Fórmula 1');
        expect(cached.homeTeam, 'Atlético de Madrid');
        expect(cached.awayTeam, 'Deportivo Alavés');
        expect(cached.title, 'Atlético de Madrid - Alavés');
        expect(cached.venue, 'Málaga');
        expect(cached.searchQuery, 'Atlético');

        // 5. Disk cache bumped to v2 and accent-safe visual helpers
        expect(SportsEventsService.diskCacheKey, 'kroma_sports_api_batch_v2');
        expect(formatCleanM3uGroupName('01 · FÚTBOL BARÇA'), 'Fútbol Barça');
        expect(formatCleanChannelTitle('M+ LaLiga Barça FHD'), 'M+ LaLiga Barça');
      },
    );

    test(
      'decodes raw UTF-8 HTTP responses without charset=utf-8 header intact across ESPN, ACB, EuroLeague and MotoGP',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 26, 16, 0);
        final matchStart = nowUtc.add(const Duration(hours: 2));
        final f1Start = nowUtc.add(const Duration(hours: 3));
        final acbStart = nowUtc.add(const Duration(hours: 4));
        final elStart = nowUtc.add(const Duration(hours: 5));
        final motoStart = nowUtc.add(const Duration(hours: 6));

        // Intentionally omit `charset=utf-8` so package:http's `resp.body`
        // would corrupt multibyte UTF-8 as Latin-1 if not decoded via bodyBytes.
        http.Response utf8NoCharsetJson(Object payload) => http.Response.bytes(
              utf8.encode(jsonEncode(payload)),
              200,
              headers: const {'content-type': 'application/json'},
            );

        final acbPayload = [
          r'$',
          'div',
          null,
          {
            'data': {
              'teams': [
                {
                  'id': 1,
                  'fullName': 'Unicaja Málaga',
                  'shortName': 'Unicaja Málaga',
                  'abbreviatedName': 'UNI',
                  'primaryColorHex': '#289E50',
                },
                {
                  'id': 2,
                  'fullName': 'Barça',
                  'shortName': 'Barça',
                  'abbreviatedName': 'BAR',
                  'primaryColorHex': '#A50044',
                },
              ],
              'rounds': [
                {
                  'id': 10,
                  'roundNumber': 15,
                  'matches': [
                    {
                      'id': 9901,
                      'homeTeam': r'$4d:props:data:teams:0',
                      'awayTeam': r'$4d:props:data:teams:1',
                      'homeTeamScore': 0,
                      'awayTeamScore': 0,
                      'startDateTime': acbStart.toIso8601String(),
                      'matchStatus': 'NOT_STARTED',
                    },
                  ],
                },
              ],
            },
          },
        ];
        final acbRscBytes = utf8.encode('1:I["c"]\n4d:${jsonEncode(acbPayload)}\n');

        final mockHttp = MockClient((req) async {
          if (req.url.path.contains('soccer/esp.1')) {
            return utf8NoCharsetJson({
              'events': [
                {
                  'id': 'esp-utf8-1',
                  'date': matchStart.toIso8601String(),
                  'competitions': [
                    {
                      'date': matchStart.toIso8601String(),
                      'venue': {'fullName': 'Estadio Cívitas Metropolitano'},
                      'status': {
                        'type': {'state': 'pre', 'shortDetail': 'Scheduled'},
                      },
                      'competitors': [
                        {
                          'homeAway': 'home',
                          'team': {
                            'displayName': 'Atlético de Madrid',
                            'shortDisplayName': 'Atlético de Madrid',
                            'abbreviation': 'ATM',
                          },
                        },
                        {
                          'homeAway': 'away',
                          'team': {
                            'displayName': 'Deportivo Alavés',
                            'shortDisplayName': 'Deportivo Alavés',
                            'abbreviation': 'ALA',
                          },
                        },
                      ],
                    },
                  ],
                },
              ],
            });
          }
          if (req.url.path.contains('racing/f1')) {
            return utf8NoCharsetJson({
              'events': [
                {
                  'id': 'f1-utf8-1',
                  'name': 'Gran Premio de España',
                  'shortName': 'Gran Premio de España',
                  'date': f1Start.toIso8601String(),
                  'competitions': [
                    {
                      'date': f1Start.toIso8601String(),
                      'type': {'text': 'Clasificación'},
                      'status': {
                        'type': {'state': 'pre', 'shortDetail': 'Scheduled'},
                      },
                    },
                  ],
                },
              ],
            });
          }
          if (req.url.host.contains('acb.com')) {
            return http.Response.bytes(
              acbRscBytes,
              200,
              headers: const {'content-type': 'text/x-component'},
            );
          }
          if (req.url.host.contains('euroleague.net')) {
            return utf8NoCharsetJson({
              'data': [
                {
                  'identifier': 'E2026_utf8',
                  'utcDate': elStart.toIso8601String(),
                  'played': false,
                  'gameStatus': 'Scheduled',
                  'venue': {'name': 'Pabellón Martín Carpena'},
                  'local': {
                    'score': 0,
                    'club': {
                      'name': 'FC Barça',
                      'abbreviatedName': 'FC Barça',
                      'tvCode': 'BAR',
                    },
                  },
                  'road': {
                    'score': 0,
                    'club': {
                      'name': 'Unicaja Málaga',
                      'abbreviatedName': 'Unicaja Málaga',
                      'tvCode': 'UNI',
                    },
                  },
                },
              ],
            });
          }
          if (req.url.host.contains('motogp.pulselive.com')) {
            return utf8NoCharsetJson([
              {
                'id': 'mgp-utf8-1',
                'kind': 'GP',
                'name': 'GRAN PREMIO DE ESPAÑA',
                'date_start': motoStart.toIso8601String(),
                'date_end': motoStart
                    .add(const Duration(hours: 2))
                    .toIso8601String(),
                'circuit': {'name': 'CIRCUITO DE JEREZ - ÁNGEL NIETO'},
              },
            ]);
          }
          return utf8NoCharsetJson({'events': const []});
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

        expect(snap.apiAvailable, isTrue);

        final laliga = snap.events.firstWhere((e) => e.competition == 'LaLiga');
        expect(laliga.homeTeam, 'Atlético de Madrid');
        expect(laliga.awayTeam, 'Deportivo Alavés');
        expect(laliga.title, 'Atlético de Madrid - Deportivo Alavés');
        expect(laliga.venue, 'Estadio Cívitas Metropolitano');
        expect(formatSportCardHeadline(laliga), 'Atlético de Madrid vs Deportivo Alavés');

        final f1 = snap.events.firstWhere((e) => e.competition == 'Fórmula 1');
        expect(f1.title, 'Gran Premio de España · Clasificación');

        final acb =
            snap.events.firstWhere((e) => e.competition == 'Liga Endesa ACB');
        expect(acb.homeTeam, 'Unicaja Málaga');
        expect(acb.awayTeam, 'Barça');
        expect(acb.title, 'Unicaja Málaga - Barça');

        final el = snap.events.firstWhere((e) => e.competition == 'Euroliga');
        expect(el.homeTeam, 'FC Barça');
        expect(el.awayTeam, 'Unicaja Málaga');
        expect(el.venue, 'Pabellón Martín Carpena');

        final motogp = snap.events.firstWhere((e) => e.competition == 'MotoGP');
        expect(motogp.title, 'Gran Premio De España');
        expect(motogp.venue, 'Circuito De Jerez - Ángel Nieto');
      },
    );
  });

  group('Broadcast Match Center — standings, form & modal UI', () {
    test(
      'parses ESPN standings trees (soccer + NFL) and caches fetchMatchContext',
      () async {
        var standingsCalls = 0;
        final mockHttp = MockClient((req) async {
          if (req.url.path.contains('football/nfl/standings')) {
            standingsCalls++;
            return http.Response(
              jsonEncode({
                'children': [
                  {
                    'shortName': 'AFC',
                    'children': [
                      {
                        'shortName': 'AFC South',
                        'standings': {
                          'entries': [
                            {
                              'team': {
                                'id': '11',
                                'displayName': 'Indianapolis Colts',
                                'shortDisplayName': 'Colts',
                              },
                              'stats': [
                                {'name': 'playoffSeed', 'value': 6},
                                {'name': 'wins', 'value': 8},
                                {'name': 'losses', 'value': 7},
                                {'name': 'overall', 'displayValue': '8-7'},
                              ],
                            },
                          ],
                        },
                      },
                      {
                        'shortName': 'AFC North',
                        'standings': {
                          'entries': [
                            {
                              'team': {
                                'id': '4',
                                'displayName': 'Cincinnati Bengals',
                                'shortDisplayName': 'Bengals',
                              },
                              'stats': [
                                {'name': 'playoffSeed', 'value': 9},
                                {'name': 'wins', 'value': 7},
                                {'name': 'losses', 'value': 8},
                                {'name': 'overall', 'displayValue': '7-8'},
                              ],
                            },
                          ],
                        },
                      },
                    ],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({}), 404);
        });

        final service = SportsEventsService(
          httpClient: mockHttp,
          clock: () => DateTime.utc(2026, 12, 26, 20, 0),
          enableDiskCache: false,
          enableDynamicLogoLookup: false,
        );

        final event = SportEvent(
          id: 'football/nfl_401',
          sport: SportKind.americanFootball,
          source: SportEventSource.espn,
          competition: 'NFL',
          espnSlug: 'football/nfl',
          title: 'Indianapolis Colts - Cincinnati Bengals',
          homeTeam: 'Indianapolis Colts',
          awayTeam: 'Cincinnati Bengals',
          homeTeamId: '11',
          awayTeamId: '4',
          homeForm: 'WWLWW',
          awayForm: 'LWWLL',
          venue: 'Lucas Oil Stadium',
          startTimeUtc: DateTime.utc(2026, 12, 26, 22, 0),
          status: SportEventStatus.upcoming,
          searchQuery: 'Colts',
        );

        final ctx = await service.fetchMatchContext(event);
        expect(ctx, isNotNull);
        expect(ctx!.home?.rank, 6);
        expect(ctx.home?.groupName, 'AFC South');
        expect(ctx.home?.record, '8-7');
        expect(ctx.home?.formTokens, ['W', 'W', 'L', 'W', 'W']);
        expect(ctx.away?.rank, 9);
        expect(ctx.away?.groupName, 'AFC North');
        expect(ctx.away?.record, '7-8');
        expect(standingsCalls, 1);

        // Second lookup within TTL hits in-memory standings cache.
        await service.fetchMatchContext(event);
        expect(standingsCalls, 1);
      },
    );

    test('parses EuroLeague v2 standings JSON cleanly', () {
      final parsed = SportsEventsService.parseEuroLeagueStandingsJson({
        'teams': [
          {
            'position': 2,
            'gamesWon': 14,
            'gamesLost': 4,
            'last5Form': ['W', 'W', 'L', 'W', 'W'],
            'club': {
              'name': 'Real Madrid Baloncesto',
              'abbreviatedName': 'Real Madrid',
            },
          },
        ],
      });
      final rm = parsed.byCanonicalName['real madrid'];
      expect(rm, isNotNull);
      expect(rm!.rank, 2);
      expect(rm.record, '14-4');
      expect(rm.formTokens, ['W', 'W', 'L', 'W', 'W']);
    });

    testWidgets(
      'Broadcast Match Center dialog renders standings, form, venue, and flat signals on Desktop/TV',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Channel? selected;
        final ch1 = _makeChannel(
          id: 501,
          name: 'NFL NETWORK FHD',
          groupName: '02 · DEPORTES · FAVORITOS',
          isFavorite: true,
        );
        final ch2 = _makeChannel(
          id: 502,
          name: 'ESPN DEPORTES HD',
          groupName: '09 · M+ DEPORTES Y DAZN',
        );

        final event = SportEvent(
          id: 'football/nfl_999',
          sport: SportKind.americanFootball,
          source: SportEventSource.hybrid,
          competition: 'NFL',
          espnSlug: 'football/nfl',
          title: 'Indianapolis Colts - Cincinnati Bengals',
          homeTeam: 'Indianapolis Colts',
          awayTeam: 'Cincinnati Bengals',
          homeColorHex: '002C5F',
          awayColorHex: 'FB4F14',
          venue: 'Lucas Oil Stadium',
          startTimeUtc: DateTime.now().toUtc().add(const Duration(hours: 2)),
          status: SportEventStatus.upcoming,
          matchedChannels: [
            SportChannelGroup(
              normalizedKey: 'nflnetwork',
              displayName: 'NFL NETWORK',
              primaryChannel: ch1,
              variants: [ch1],
            ),
            SportChannelGroup(
              normalizedKey: 'espndeportes',
              displayName: 'ESPN DEPORTES',
              primaryChannel: ch2,
              variants: [ch2],
            ),
          ],
          searchQuery: 'Colts',
        );

        const matchCtx = SportEventMatchContext(
          home: TeamStandingInfo(
            rank: 6,
            groupName: 'AFC South',
            record: '8-7',
            form: 'WWLWW',
          ),
          away: TeamStandingInfo(
            rank: 9,
            groupName: 'AFC North',
            record: '7-8',
            form: 'LWWLL',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => showSportEventChannelPicker(
                      ctx,
                      event: event,
                      isMobile: false,
                      initialContextOverride: matchCtx,
                      onPlayChannel: (c) => selected = c,
                      onSearchChannel: (_) {},
                    ),
                    child: const Text('Abrir'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir'));
        await tester.pumpAndSettle();

        expect(find.text('Clasificación y racha'), findsOneWidget);
        expect(find.text('6.º'), findsOneWidget);
        expect(find.text('9.º'), findsOneWidget);
        expect(find.text('8-7'), findsOneWidget);
        expect(find.text('7-8'), findsOneWidget);
        expect(find.text('Lucas Oil Stadium'), findsOneWidget);
        expect(find.text('Elegir señal'), findsOneWidget);
        expect(find.text('2 señales disponibles'), findsOneWidget);
        expect(find.text('NFL NETWORK'), findsOneWidget);
        expect(find.text('ESPN DEPORTES'), findsOneWidget);

        await tester.tap(find.text('Favoritos'));
        await tester.pumpAndSettle();
        expect(selected?.id, 501);
      },
    );
  });

  group('DAZN-inspired Sports Redesign — Vivid colors, News Hero & Left Date Rail', () {
    test(
      'SportsNewsService parses Spanish ESPN feeds, selects highest-res landscape cover, and diversifies across sports',
      () {
        final footballNews = SportsNewsService.parseEspnNewsJson(
          {
            'articles': [
              {
                'id': 'a1',
                'headline': 'Una rivalidad de altura en El Cl&aacute;sico',
                'description': 'Bar&ccedil;a y Real Madrid se miden este domingo.',
                'published': '2026-12-27T10:00:00Z',
                'images': [
                  {
                    'url': 'https://a.espncdn.com/photo/small.jpg',
                    'width': 576,
                    'height': 324,
                    'type': 'Media',
                  },
                  {
                    'url': 'https://a.espncdn.com/photo/hero_hd.jpg',
                    'width': 1296,
                    'height': 518,
                    'type': 'header',
                  },
                ],
              },
              {
                'id': 'a2',
                'headline': 'Sin foto valida',
                'published': '2026-12-27T11:00:00Z',
                'images': [
                  {
                    'url': 'https://a.espncdn.com/photo/portrait.jpg',
                    'width': 300,
                    'height': 600,
                  },
                ],
              },
            ],
          },
          sport: SportKind.football,
          categoryLabel: 'LaLiga',
        );

        expect(footballNews, hasLength(1));
        expect(
          footballNews.first.headline,
          'Una rivalidad de altura en El Clásico',
        );
        expect(
          footballNews.first.description,
          'Barça y Real Madrid se miden este domingo.',
        );
        expect(
          footballNews.first.imageUrl,
          'https://a.espncdn.com/photo/hero_hd.jpg',
        );
        expect(footballNews.first.isHighResCover, isTrue);

        final f1Item = SportNewsItem(
          id: 'f1-1',
          headline: 'Aston Martin prepara mejoras para 2027',
          imageUrl: 'https://a.espncdn.com/photo/f1_hd.jpg',
          imageWidth: 1296,
          imageHeight: 729,
          sport: SportKind.motorsport,
          categoryLabel: 'Fórmula 1',
          publishedAtUtc: DateTime.utc(2026, 12, 27, 9, 0),
        );
        final footballSecond = SportNewsItem(
          id: 'a3',
          headline: 'Otro titular de futbol',
          imageUrl: 'https://a.espncdn.com/photo/fb2_hd.jpg',
          imageWidth: 1296,
          imageHeight: 729,
          sport: SportKind.football,
          categoryLabel: 'LaLiga',
          publishedAtUtc: DateTime.utc(2026, 12, 27, 11, 30),
        );

        final curated = SportsNewsService.curateHeroNews(
          [footballNews.first, footballSecond, f1Item],
          maxItems: 5,
        );
        expect(curated, hasLength(3));
        // Round-robin interleaving places one football then F1 before the 2nd football item.
        expect(curated[0].sport, SportKind.football);
        expect(curated[1].sport, SportKind.motorsport);
        expect(curated[2].sport, SportKind.football);
      },
    );

    test(
      'resolveDiagonalTeamColors outputs vivid DAZN-style saturation and separates similar club hues',
      () {
        final pair = resolveDiagonalTeamColors(
          homeColorHex: '0B2265', // deep navy
          awayColorHex: '0076B6', // vivid cyan-blue
          isMobile: false,
        );
        final leftHsl = HSLColor.fromColor(pair.left);
        final rightHsl = HSLColor.fromColor(pair.right);
        expect(leftHsl.saturation, greaterThanOrEqualTo(0.60));
        expect(rightHsl.saturation, greaterThanOrEqualTo(0.60));

        // Identical crimson clubs still get clean visual separation.
        final sameHue = resolveDiagonalTeamColors(
          homeColorHex: 'CC0033',
          awayColorHex: 'CC0033',
          isMobile: false,
        );
        final diffL = (HSLColor.fromColor(sameHue.left).lightness -
                HSLColor.fromColor(sameHue.right).lightness)
            .abs();
        expect(diffL, greaterThanOrEqualTo(0.09));
      },
    );

    testWidgets(
      'renders top visual SportsNewsHeroBanner, left-side date column with full wrapping grid, white time box, and artwork channel badge',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final nowLocal = DateTime.now();
        final todayKickoff = DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day,
          21,
          0,
        ).toUtc();
        final tomorrowKickoff = DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day + 1,
          20,
          30,
        ).toUtc();

        final ch1 = _makeChannel(id: 701, name: 'DAZN LaLiga FHD');
        final ch2 = _makeChannel(id: 702, name: 'M+ LaLiga HD');

        final match1 = SportEvent(
          id: 'ev-1',
          sport: SportKind.football,
          source: SportEventSource.hybrid,
          competition: 'LaLiga',
          title: 'FC Barcelona - Real Madrid',
          homeTeam: 'FC Barcelona',
          awayTeam: 'Real Madrid',
          homeColorHex: 'A50044',
          awayColorHex: '00529F',
          startTimeUtc: todayKickoff,
          status: SportEventStatus.upcoming,
          matchedChannels: [
            SportChannelGroup(
              normalizedKey: 'daznlaliga',
              displayName: 'DAZN LaLiga',
              primaryChannel: ch1,
              variants: [ch1],
            ),
            SportChannelGroup(
              normalizedKey: 'mlaliga',
              displayName: 'M+ LaLiga',
              primaryChannel: ch2,
              variants: [ch2],
            ),
          ],
          searchQuery: 'Barcelona',
        );

        final match2 = SportEvent(
          id: 'ev-2',
          sport: SportKind.americanFootball,
          source: SportEventSource.espn,
          competition: 'NFL',
          title: 'Giants - Lions',
          homeTeam: 'New York Giants',
          awayTeam: 'Detroit Lions',
          homeColorHex: '0B2265',
          awayColorHex: '0076B6',
          startTimeUtc: tomorrowKickoff,
          status: SportEventStatus.upcoming,
          searchQuery: 'Giants',
        );

        final newsItems = [
          SportNewsItem(
            id: 'news-1',
            headline: 'Una rivalidad de altura en LaLiga',
            description: 'Barça y Real Madrid deciden el liderato este domingo.',
            imageUrl: 'https://a.espncdn.com/photo/hero1.jpg',
            imageWidth: 1296,
            imageHeight: 518,
            sport: SportKind.football,
            categoryLabel: 'LaLiga',
            publishedAtUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
          ),
          SportNewsItem(
            id: 'news-2',
            headline: 'F1 presenta los cambios técnicos clave',
            description: 'Las escuderías preparan su nueva aerodinámica.',
            imageUrl: 'https://a.espncdn.com/photo/hero2.jpg',
            imageWidth: 1296,
            imageHeight: 729,
            sport: SportKind.motorsport,
            categoryLabel: 'Fórmula 1',
            publishedAtUtc: DateTime.now().toUtc().subtract(const Duration(hours: 2)),
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sportsScheduleProvider.overrideWith(
                () => _StubSportsScheduleNotifier(
                  SportsScheduleState(
                    events: [match1, match2],
                    lastUpdatedUtc: DateTime.now().toUtc(),
                    apiAvailable: true,
                  ),
                ),
              ),
              sportsNewsProvider.overrideWith(
                () => _StubSportsNewsNotifier(
                  SportsNewsState(
                    items: newsItems,
                    lastUpdatedUtc: DateTime.now().toUtc(),
                  ),
                ),
              ),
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

        // 1. Visual sports news hero banner renders above the schedule.
        expect(find.byType(SportsNewsHeroBanner), findsOneWidget);
        expect(find.text('Una rivalidad de altura en LaLiga'), findsOneWidget);

        // Next arrow switches to the second news cover story.
        await tester.tap(find.byIcon(Icons.chevron_right_rounded));
        await tester.pump();
        expect(find.text('F1 presenta los cambios técnicos clave'), findsOneWidget);

        // 2. Left-side date column renders HOY & MAÑANA blocks with tabular day numbers.
        expect(find.text('HOY'), findsOneWidget);
        expect(find.text('MAÑANA'), findsOneWidget);
        final hoyRect = tester.getRect(find.text('HOY'));
        final cardRect = tester.getRect(find.text('FC Barcelona vs Real Madrid'));
        expect(hoyRect.left, lessThan(cardRect.left));

        // 3. White time pill box renders upcoming kickoff time.
        expect(find.text('21:00'), findsOneWidget);
        expect(find.text('20:30'), findsOneWidget);

        // 4. Broadcast channel badge renders inside artwork with extra channel count.
        expect(find.text('DAZN LaLiga'), findsOneWidget);
        expect(find.text('+1'), findsOneWidget);
      },
    );
  });
}
