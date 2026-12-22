import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/services/sports_events_service.dart';
import 'package:kroma_tv/features/player_screen/header_navigation.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/sports_tab_view.dart';

class _StubSportsScheduleNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  int refreshCalls = 0;

  _StubSportsScheduleNotifier(this.initial);

  @override
  SportsScheduleState build() => initial;

  @override
  Future<void> ensureLoaded() async {}

  @override
  Future<void> refresh({bool forceApi = true}) async {
    refreshCalls++;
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
        expect(apiCalls, SportsEventsService.competitions.length);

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

        // F1 gets DAZN F1 as suggested channel
        final f1 = snap.events[1];
        expect(f1.sport, SportKind.motorsport);
        expect(f1.matchedChannels, hasLength(1));
        expect(f1.matchedChannels.first.isDirectEpgMatch, isFalse);
        expect(f1.matchedChannels.first.primaryChannel.name, 'DAZN F1 FHD');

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
      'filters out Sports magazines & studio talk shows, extracts EPG DIRECTO events (EuroLeague/ACB/Tennis), and degrades silently when API is offline',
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
            id: 11,
            name: 'M+ Deportes HD',
            tvgId: 'mdeportes.es',
            number: 11,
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
            // Valid real EPG DIRECTO EuroLeague event (exact format from user EPG)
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
            // Sports magazines MUST be discarded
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
            // Generic studio/highlights show MUST be discarded
            EpgProgram(
              epgChannelId: 'mdeportes.es',
              normalizedChannelKey: 'mdeportes',
              title: 'DIRECTO Resumen de la jornada de Euroliga',
              category: 'Sports',
              startUtcMs: nowUtc
                  .add(const Duration(hours: 3))
                  .millisecondsSinceEpoch,
              endUtcMs: nowUtc
                  .add(const Duration(hours: 4))
                  .millisecondsSinceEpoch,
            ),
          ],
          'eurosport1.es': [
            EpgProgram(
              epgChannelId: 'eurosport1.es',
              normalizedChannelKey: 'eurosport1',
              title: 'DIRECTO ATP Masters 1000: Alcaraz - Sinner',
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

        // Silent offline degradation: apiAvailable is false, local EPG still works
        expect(snap.apiAvailable, isFalse);
        expect(snap.events, hasLength(2));

        // 1) Live EuroLeague match extracted cleanly & grouped once for 2 versions of M+ Deportes
        final euroleague = snap.events.first;
        expect(euroleague.isLive, isTrue);
        expect(euroleague.sport, SportKind.basketball);
        expect(euroleague.competition, 'Euroliga');
        expect(euroleague.homeTeam, 'Virtus');
        expect(euroleague.awayTeam, 'Real Madrid');
        expect(euroleague.matchedChannels, hasLength(1));
        expect(euroleague.matchedChannels.first.versionCount, 2);
        expect(
          euroleague.matchedChannels.first.variants.first.name,
          'M+ Deportes 4K',
        );

        // 2) Upcoming ATP Tennis match
        final tennis = snap.events[1];
        expect(tennis.isUpcoming, isTrue);
        expect(tennis.sport, SportKind.other);
        expect(tennis.competition, 'Tenis');
        expect(tennis.homeTeam, 'Alcaraz');
        expect(tennis.awayTeam, 'Sinner');
        expect(tennis.matchedChannels.first.primaryChannel.name, 'Eurosport 1 FHD');
      },
    );

    test(
      'AppDatabase.getSportsEpgWindowMap stays read-only on schema v8 and filters sports/DIRECTO rows',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final raw = await db.database;
        final version = (await raw.rawQuery('PRAGMA user_version'))
            .first['user_version'];
        expect(version, 8);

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
          _makeChannel(id: 101, name: 'DAZN 1 4K', number: 1),
          _makeChannel(id: 102, name: 'DAZN 1 FHD', number: 2),
          _makeChannel(id: 103, name: 'DAZN 1 HD', number: 3),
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

        // Sections, scores, channel versions badge, and filter chips are rendered
        expect(find.text('Deportes'), findsOneWidget);
        expect(find.text('En directo ahora'), findsOneWidget);
        expect(find.text('Próximos eventos'), findsOneWidget);
        expect(find.text('Real Madrid'), findsOneWidget);
        expect(find.text('FC Barcelona'), findsOneWidget);
        expect(find.text('DAZN 1'), findsOneWidget);
        expect(find.text('3 versiones'), findsOneWidget);
        expect(find.text('Ver ahora'), findsOneWidget);
        expect(find.text('Buscar canal'), findsOneWidget);

        // Tapping multi-version event opens the channel version picker dialog
        await tester.tap(find.text('Ver ahora'));
        await tester.pumpAndSettle();
        expect(find.text('Elegir canal'), findsOneWidget);
        expect(find.text('DAZN 1 4K'), findsOneWidget);
        expect(find.text('DAZN 1 FHD'), findsOneWidget);

        await tester.tap(find.text('DAZN 1 FHD'));
        await tester.pumpAndSettle();
        expect(playedChannel?.id, 102);

        // Filtering by Baloncesto hides LaLiga match and shows NBA match
        await tester.tap(find.text('Baloncesto'));
        await tester.pump();
        expect(find.text('Real Madrid'), findsNothing);
        expect(find.text('Los Angeles Lakers'), findsOneWidget);

        // Tapping "Buscar canal" triggers search callback with event query
        await tester.tap(find.text('Buscar canal'));
        await tester.pump();
        expect(searchedQuery, 'Lakers');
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
        await tester.tap(find.text('Ver ahora'));
        await tester.pump();
        expect(playedChannel?.id, 201);
        expect(find.text('Elegir canal'), findsNothing);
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
  });
}
