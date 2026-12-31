import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/stream_metrics.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';
import 'package:kroma_tv/data/services/episode_segments_service.dart';
import 'package:kroma_tv/data/services/sports_events_service.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/player_screen/player_screen.dart';
import 'package:kroma_tv/features/player_screen/widgets/epg_timeline_grid.dart';
import 'package:kroma_tv/features/player_screen/widgets/groups_sidebar.dart';
import 'package:kroma_tv/features/player_screen/widgets/osd_channel_banner.dart';
import 'package:kroma_tv/features/player_screen/widgets/stream_quality_diagnostics.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/sports_tab_view.dart';
import 'package:kroma_tv/features/vod/widgets/vod_catalog_view.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

const _demoPlaylist = PlaylistSource(
  id: 1,
  name: 'Demo IPTV',
  type: PlaylistType.m3uUrl,
  urlOrPath: 'https://iptv.example.com/demo.m3u',
);

class _RecordingPlatformPlayer extends PlatformPlayer {
  int openCalls = 0;
  int stopCalls = 0;
  int pauseCalls = 0;
  int playOrPauseCalls = 0;
  int seekCalls = 0;

  _RecordingPlatformPlayer()
      : super(
          configuration: const PlayerConfiguration(
            title: 'PerfBgAudioCleanOsdEpgBackTest',
          ),
        );

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    openCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Future<void> play() async {}

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
  }

  @override
  Future<void> seek(Duration duration) async {
    seekCalls++;
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setAudioTrack(AudioTrack track) async {}

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}
}

class _TrackingIptvRepository extends IptvRepository {
  final List<String> callLog = <String>[];
  bool seriesFullCompleted = false;

  _TrackingIptvRepository(AppDatabase db) : super(db: db);

  @override
  Future<Map<String, List<EpgProgram>>> getEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) async {
    callLog.add('epgWindow');
    return super.getEpgWindowMap(fromUtc, toUtc);
  }

  @override
  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) async {
    callLog.add(
      type == MediaContentType.movie ? 'moviesFull' : 'seriesFull',
    );
    final result = await super.getVodHomeData(type, playlistId: playlistId);
    if (type == MediaContentType.series) {
      seriesFullCompleted = true;
    }
    return result;
  }

  @override
  Future<VodHomeData> getVodHomeDataLite(
    MediaContentType type, {
    int? playlistId,
  }) async {
    callLog.add(
      type == MediaContentType.movie ? 'moviesLite' : 'seriesLite',
    );
    return super.getVodHomeDataLite(type, playlistId: playlistId);
  }
}

class _StaticKromaController extends KromaController {
  final KromaAppState initial;
  final _RecordingPlatformPlayer fakePlatform;

  _StaticKromaController(this.initial, this.fakePlatform);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: fakePlatform);
    debugSkipBoot = true;
    debugWaitVideoPlatformOverride = () async {};
    debugConfigureBaselineOverride = (_) async {};
    debugEnableLiveStartupWatchdog = false;
    super.build();
    return initial;
  }

  @override
  Future<void> ensureMoviesLoaded({
    bool forceRefresh = false,
    bool includeExplorerList = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {}

  @override
  Future<void> ensureSeriesLoaded({
    bool forceRefresh = false,
    bool includeExplorerList = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {}

  @override
  Future<void> ensureEpgWindowLoaded() async {}
}

class _TestWarpController extends WarpVpnController {
  @override
  WarpVpnSnapshot build() => const WarpVpnSnapshot();
}

class _TestAccountController extends AccountSyncNotifier {
  @override
  AccountSyncSnapshot build() => const AccountSyncSnapshot();
}

class _StaticSportsNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  _StaticSportsNotifier(this.initial);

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
}

class _StaticSportsNewsNotifier extends SportsNewsNotifier {
  @override
  SportsNewsState build() => const SportsNewsState();

  @override
  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {}

  @override
  Future<void> refresh({bool force = true}) async {}
}

class _StaticHomeLiveMoviesNotifier extends HomeLiveMoviesNotifier {
  @override
  HomeLiveMoviesState build() => const HomeLiveMoviesState();

  @override
  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {}
}

class _FakeSportsEventsService extends SportsEventsService {
  int loadEventsCalls = 0;
  final List<SportEvent> freshEvents;

  _FakeSportsEventsService({required this.freshEvents});

  @override
  bool get dynamicLogoLookupEnabled => false;

  @override
  Future<SportsScheduleSnapshot?> loadCachedEvents({
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    Duration maxAge = SportsEventsService.defaultDiskCacheMaxAge,
  }) async =>
      null;

  @override
  Future<SportsScheduleSnapshot> loadEvents({
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    bool forceRefreshApi = false,
  }) async {
    loadEventsCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return SportsScheduleSnapshot(
      events: freshEvents,
      fetchedAtUtc: DateTime.now().toUtc(),
      apiAvailable: true,
    );
  }
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 4),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(predicate(), isTrue, reason: 'Condition not met within $timeout');
}

Future<int> _seedMinimalLibrary(AppDatabase db) async {
  final plId = await db.insertPlaylist(
    const PlaylistSource(
      name: 'Demo IPTV',
      type: PlaylistType.m3uUrl,
      urlOrPath: 'https://iptv.example.com/list.m3u',
    ),
  );
  await db.replacePlaylistChannels(plId, [
    Channel(
      playlistId: plId,
      channelNumber: 1,
      name: 'La 1 HD',
      normalizedName: ChannelNameNormalizer.normalize('La 1 HD'),
      groupName: 'General',
      streamUrl: 'https://iptv.example.com/la1.m3u8',
      tvgId: 'la1.es',
    ),
    Channel(
      playlistId: plId,
      channelNumber: 2,
      name: 'M+ LaLiga',
      normalizedName: ChannelNameNormalizer.normalize('M+ LaLiga'),
      groupName: 'Deportes',
      streamUrl: 'https://iptv.example.com/laliga.m3u8',
      tvgId: 'laliga.es',
    ),
  ]);

  final nowUtc = DateTime.now().toUtc();
  await db.replaceEpgData(
    [
      EpgProgram(
        epgChannelId: 'la1.es',
        normalizedChannelKey: ChannelNameNormalizer.normalize('La 1 HD'),
        title: 'Telediario',
        startUtcMs:
            nowUtc.subtract(const Duration(minutes: 15)).millisecondsSinceEpoch,
        endUtcMs: nowUtc.add(const Duration(minutes: 45)).millisecondsSinceEpoch,
      ),
      EpgProgram(
        epgChannelId: 'laliga.es',
        normalizedChannelKey: ChannelNameNormalizer.normalize('M+ LaLiga'),
        title: 'El Clásico en Directo',
        startUtcMs:
            nowUtc.subtract(const Duration(minutes: 20)).millisecondsSinceEpoch,
        endUtcMs: nowUtc.add(const Duration(minutes: 70)).millisecondsSinceEpoch,
      ),
    ],
    const {},
  );

  await db.replacePlaylistVodItems(plId, [
    VodItem(
      playlistId: plId,
      contentType: MediaContentType.movie,
      title: 'Inception (2010)',
      cleanTitle: 'Inception',
      normalizedTitle: 'inception',
      groupName: 'Cine',
      streamUrl: 'https://iptv.example.com/movie/inception.mp4',
      year: 2010,
      rating: 8.8,
      rankScore: 9.0,
      director: 'Christopher Nolan',
      castNames: 'Leonardo DiCaprio, Joseph Gordon-Levitt',
    ),
    VodItem(
      playlistId: plId,
      contentType: MediaContentType.series,
      title: 'Dark S01E01',
      cleanTitle: 'Secrets',
      normalizedTitle: 'dark',
      groupName: 'Series',
      streamUrl: 'https://iptv.example.com/series/dark_s01e01.mp4',
      seriesName: 'Dark',
      seasonNumber: 1,
      episodeNumber: 1,
      year: 2017,
      rating: 8.7,
      rankScore: 8.9,
      director: 'Baran bo Odar',
      castNames: 'Louis Hofmann',
    ),
  ]);

  return plId;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Bloque 1 — Precarga escalonada, isolates e IndexedStack', () {
    test(
      'staggered background prewarm sequentially loads 30h EPG, full Movies, and full Series after boot',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        await _seedMinimalLibrary(db);

        final repo = _TrackingIptvRepository(db);
        final fakePlayer = _RecordingPlatformPlayer();
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(() {
              final ctrl = KromaController();
              ctrl.debugPlayerOverride = Player(platformPlayer: fakePlayer);
              ctrl.debugUseMobileUiOverride = false;
              ctrl.debugIsDesktopOverride = true;
              ctrl.debugWaitVideoPlatformOverride = () async {};
              ctrl.debugConfigureBaselineOverride = (_) async {};
              ctrl.debugDeferredLoadDelay = const Duration(milliseconds: 5);
              ctrl.debugPrewarmInitialDelayOverride =
                  const Duration(milliseconds: 25);
              ctrl.debugPrewarmStepDelayOverride =
                  const Duration(milliseconds: 15);
              return ctrl;
            }),
          ],
        );
        addTearDown(container.dispose);

        container.read(kromaControllerProvider);

        await _waitUntil(() {
          final s = container.read(kromaControllerProvider);
          return s.epgWindowMap.isNotEmpty &&
              repo.callLog.contains('moviesFull') &&
              repo.seriesFullCompleted &&
              s.seriesHomeData.topSeries.isNotEmpty;
        });

        final epgIdx = repo.callLog.indexOf('epgWindow');
        final moviesFullIdx = repo.callLog.indexOf('moviesFull');
        final seriesFullIdx = repo.callLog.indexOf('seriesFull');
        expect(epgIdx, greaterThanOrEqualTo(0));
        expect(moviesFullIdx, greaterThan(epgIdx));
        expect(seriesFullIdx, greaterThan(moviesFullIdx));

        final state = container.read(kromaControllerProvider);
        expect(state.epgWindowMap, isNotEmpty);
        expect(state.movieHomeData.topMovies, isNotEmpty);
        expect(state.seriesHomeData.topSeries, isNotEmpty);
      },
    );

    test(
      'AppDatabase.getEpgWindowMap (>=200 rows) and queryPeopleShelves (>=100 rows) execute cleanly via Isolate.run',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Isolate Test',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/iso.m3u',
          ),
        );

        final nowUtc = DateTime.now().toUtc();
        final epgRows = List<EpgProgram>.generate(220, (i) {
          final chId = 'ch.${i % 20}.es';
          final start = nowUtc.add(Duration(minutes: (i ~/ 20) * 30));
          return EpgProgram(
            epgChannelId: chId,
            normalizedChannelKey: 'canal${i % 20}',
            title: 'Programa $i',
            startUtcMs: start.millisecondsSinceEpoch,
            endUtcMs:
                start.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
          );
        });
        await db.replaceEpgData(
          epgRows,
          const {'canal0alias': 'ch.0.es'},
        );

        final window = await db.getEpgWindowMap(
          nowUtc.subtract(const Duration(hours: 1)),
          nowUtc.add(const Duration(hours: 12)),
        );
        expect(window['ch.0.es'], isNotEmpty);
        expect(window['norm:canal0'], isNotEmpty);
        expect(window['norm:canal0alias'], equals(window['ch.0.es']));

        final movies = List<VodItem>.generate(120, (i) {
          final accented = i.isEven ? 'Penélope Cruz' : 'Penelope Cruz';
          return VodItem(
            playlistId: plId,
            contentType: MediaContentType.movie,
            title: 'Film $i (2024)',
            cleanTitle: 'Film $i',
            normalizedTitle: 'film $i',
            groupName: 'Cine',
            streamUrl: 'https://iptv.example.com/film_$i.mp4',
            rankScore: 10.0 - (i * 0.01),
            director: i < 40 ? 'Pedro Almodóvar' : 'Director ${i % 15}',
            castNames: '$accented, Actor ${i % 10}',
            posterUrl: 'https://img.example.com/p$i.jpg',
          );
        });
        await db.replacePlaylistVodItems(plId, movies);

        final shelves = await db.queryPeopleShelves(
          MediaContentType.movie,
          playlistId: plId,
        );
        expect(shelves.directors.first.name, 'Pedro Almodóvar');
        expect(shelves.directors.first.count, 40);
        expect(shelves.actors.first.name, 'Penélope Cruz');
        expect(shelves.actors.first.count, 120);
      },
    );

    testWidgets(
      'PlayerScreen lazy IndexedStack keeps visited tabs mounted with isolated FocusNodes',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final fakePlayer = _RecordingPlatformPlayer();
        const ch1 = Channel(
          id: 1,
          playlistId: 1,
          channelNumber: 1,
          name: 'La 1 HD',
          normalizedName: 'la1',
          groupName: 'General',
          streamUrl: 'https://iptv.example.com/la1.m3u8',
        );
        final initial = KromaAppState(
          isLoadingData: false,
          playlists: const [_demoPlaylist],
          activePlaylistId: 1,
          activeSection: AppSection.home,
          isGuideOpen: true,
          groups: const [
            ChannelGroupSummary(
              key: AppConstants.groupAll,
              title: 'Todos',
              channelCount: 1,
              isVirtual: true,
            ),
            ChannelGroupSummary(
              key: 'General',
              title: 'General',
              channelCount: 1,
            ),
          ],
          selectedGroupKey: AppConstants.groupAll,
          visibleChannels: const [ch1],
          highlightedChannel: ch1,
          moviesTotalCount: 1,
          seriesTotalCount: 1,
        );

        late _StaticKromaController controller;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() {
                controller = _StaticKromaController(initial, fakePlayer);
                return controller;
              }),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(SportsScheduleState()),
              ),
              sportsNewsProvider.overrideWith(_StaticSportsNewsNotifier.new),
              homeLiveMoviesProvider.overrideWith(
                _StaticHomeLiveMoviesNotifier.new,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(IndexedStack), findsOneWidget);
        expect(find.byType(EpgTimelineGrid, skipOffstage: false), findsNothing);
        expect(find.byType(SportsTabView, skipOffstage: false), findsNothing);
        expect(find.byType(VodCatalogView, skipOffstage: false), findsNothing);

        for (final section in [
          AppSection.live,
          AppSection.sports,
          AppSection.movies,
          AppSection.series,
          AppSection.home,
        ]) {
          await controller.setActiveSection(section);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 30));
        }

        expect(
          find.byType(EpgTimelineGrid, skipOffstage: false),
          findsOneWidget,
        );
        expect(
          find.byType(SportsTabView, skipOffstage: false),
          findsOneWidget,
        );
        expect(
          find.byType(VodCatalogView, skipOffstage: false),
          findsNWidgets(2),
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'SportsScheduleNotifier.refresh keeps isLoading false when forceApi is false and events are non-empty',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final repo = IptvRepository(db: db);
        final nowUtc = DateTime.now().toUtc();
        final existingEvent = SportEvent(
          id: 'ev-1',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'LaLiga',
          title: 'Real Madrid vs Barcelona',
          homeTeam: 'Real Madrid',
          awayTeam: 'Barcelona',
          startTimeUtc: nowUtc.subtract(const Duration(minutes: 10)),
          endTimeUtc: nowUtc.add(const Duration(minutes: 80)),
          status: SportEventStatus.live,
          searchQuery: 'LaLiga',
        );
        final fakeService = _FakeSportsEventsService(
          freshEvents: [existingEvent],
        );

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            sportsEventsServiceProvider.overrideWithValue(fakeService),
            kromaControllerProvider.overrideWith(
              () => _StaticKromaController(
                KromaAppState(isLoadingData: false),
                _RecordingPlatformPlayer(),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(sportsScheduleProvider.notifier);
        await notifier.refresh(forceApi: true, awaitFresh: true);
        expect(container.read(sportsScheduleProvider).events, hasLength(1));
        expect(container.read(sportsScheduleProvider).isLoading, isFalse);

        final observedLoading = <bool>[];
        final sub = container.listen<bool>(
          sportsScheduleProvider.select((s) => s.isLoading),
          (_, next) => observedLoading.add(next),
        );
        addTearDown(sub.close);

        await notifier.refresh(forceApi: false, awaitFresh: true);
        expect(observedLoading, isNot(contains(true)));
        expect(container.read(sportsScheduleProvider).isLoading, isFalse);
      },
    );
  });

  group('Bloque 2 — Ciclo de vida Android vs Desktop', () {
    test(
      'Android paused/hidden stops live playback without toast and persists+pauses VOD; Desktop keeps playing on paused/hidden and stops on detached',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedMinimalLibrary(db);
        final repo = IptvRepository(db: db);
        final fakePlayer = _RecordingPlatformPlayer();

        final ch = Channel(
          id: 1,
          playlistId: plId,
          channelNumber: 2,
          name: 'M+ LaLiga',
          normalizedName: 'mlaliga',
          groupName: 'Deportes',
          streamUrl: 'https://iptv.example.com/laliga.m3u8',
        );
        final movies = await repo.queryUnifiedMovies(playlistId: plId);
        final vod = movies.first;

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            accountSyncProvider.overrideWith(_TestAccountController.new),
            kromaControllerProvider.overrideWith(
              () => _StaticKromaController(
                KromaAppState(
                  isLoadingData: false,
                  playlists: const [_demoPlaylist],
                  activePlaylistId: plId,
                  playingChannel: ch,
                  isPlaying: true,
                  isGuideOpen: false,
                ),
                fakePlayer,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        // Desktop paused/hidden must NOT stop live channel
        await ctrl.handleAppLifecycleState(
          AppLifecycleState.paused,
          isAndroidOverride: false,
        );
        await ctrl.handleAppLifecycleState(
          AppLifecycleState.hidden,
          isAndroidOverride: false,
        );
        expect(
          container.read(kromaControllerProvider).playingChannel,
          isNotNull,
        );
        expect(fakePlayer.stopCalls, 0);

        // Android paused MUST stop live channel silently
        await ctrl.handleAppLifecycleState(
          AppLifecycleState.paused,
          isAndroidOverride: true,
        );
        expect(container.read(kromaControllerProvider).playingChannel, isNull);
        expect(container.read(kromaControllerProvider).statusToast, isNull);
        expect(fakePlayer.stopCalls, 1);

        // VOD playback on Desktop paused stays playing; on Android hidden saves resume & pauses
        ctrl.state = ctrl.state.copyWith(
          playingVod: vod,
          isPlaying: true,
          playbackPosition: const Duration(seconds: 245),
          playbackDuration: const Duration(seconds: 3600),
        );

        await ctrl.handleAppLifecycleState(
          AppLifecycleState.paused,
          isAndroidOverride: false,
        );
        expect(fakePlayer.pauseCalls, 0);
        expect(container.read(kromaControllerProvider).isPlaying, isTrue);

        await ctrl.handleAppLifecycleState(
          AppLifecycleState.hidden,
          isAndroidOverride: true,
        );
        expect(fakePlayer.pauseCalls, 1);
        expect(container.read(kromaControllerProvider).isPlaying, isFalse);

        // Detached on Desktop also stops active live channel
        ctrl.state = ctrl.state.copyWith(
          clearPlayingVod: true,
          playingChannel: ch,
          isPlaying: true,
        );
        await ctrl.handleAppLifecycleState(
          AppLifecycleState.detached,
          isAndroidOverride: false,
        );
        expect(container.read(kromaControllerProvider).playingChannel, isNull);
        expect(fakePlayer.stopCalls, 2);
      },
    );
  });

  group('Bloque 3 — Sin Cargando/toasts molestos y OSD solo resolución+FPS', () {
    testWidgets(
      'PlayerScreen omits buffering "Cargando ..." overlay while keeping real error banner',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final fakePlayer = _RecordingPlatformPlayer();
        const ch = Channel(
          id: 1,
          playlistId: 1,
          channelNumber: 1,
          name: 'La 1 HD',
          normalizedName: 'la1',
          groupName: 'General',
          streamUrl: 'https://iptv.example.com/la1.m3u8',
        );

        late _StaticKromaController ctrl;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() {
                ctrl = _StaticKromaController(
                  KromaAppState(
                    isLoadingData: false,
                    playlists: const [_demoPlaylist],
                    activePlaylistId: 1,
                    isGuideOpen: false,
                    playingChannel: ch,
                    isBuffering: true,
                  ),
                  fakePlayer,
                );
                return ctrl;
              }),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.textContaining('Cargando'), findsNothing);

        ctrl.state = ctrl.state.copyWith(
          isBuffering: false,
          errorMessage: 'Error de red real',
        );
        await tester.pump();
        expect(find.text('Error de red real'), findsOneWidget);
      },
    );

    test(
      'togglePlayPause, stopLivePlayback, skipIntro, and playVod resume emit no noisy toasts',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedMinimalLibrary(db);
        final repo = IptvRepository(db: db);
        final fakePlayer = _RecordingPlatformPlayer();

        final ch = Channel(
          id: 1,
          playlistId: plId,
          channelNumber: 1,
          name: 'La 1 HD',
          normalizedName: 'la1',
          groupName: 'General',
          streamUrl: 'https://iptv.example.com/la1.m3u8',
        );
        final vod = VodItem(
          id: 10,
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Inception (2010)',
          cleanTitle: 'Inception',
          normalizedTitle: 'inception',
          groupName: 'Cine',
          streamUrl: 'https://iptv.example.com/movie/inception.mp4',
          resumePositionSec: 120,
          durationSec: 3600,
        );

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            accountSyncProvider.overrideWith(_TestAccountController.new),
            kromaControllerProvider.overrideWith(
              () => _StaticKromaController(
                KromaAppState(
                  isLoadingData: false,
                  playlists: const [_demoPlaylist],
                  activePlaylistId: plId,
                  playingChannel: ch,
                  isPlaying: true,
                  isGuideOpen: false,
                ),
                fakePlayer,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        await ctrl.togglePlayPause();
        expect(container.read(kromaControllerProvider).statusToast, isNull);

        await ctrl.stopLivePlayback(showFeedback: true);
        expect(container.read(kromaControllerProvider).statusToast, isNull);

        await ctrl.playVod(vod, startFromBeginning: false);
        expect(container.read(kromaControllerProvider).statusToast, isNull);

        ctrl.state = ctrl.state.copyWith(
          activeEpisodeSegments: const EpisodeSegments(
            intro: SegmentInterval(
              start: Duration(seconds: 10),
              end: Duration(seconds: 75),
            ),
          ),
        );
        await ctrl.skipIntro();
        expect(container.read(kromaControllerProvider).statusToast, isNull);
      },
    );

    testWidgets(
      'OsdChannelBanner displays only resolution and FPS (no HDR, no diagnostics line)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final fakePlayer = _RecordingPlatformPlayer();
        const ch = Channel(
          id: 1,
          playlistId: 1,
          channelNumber: 1,
          name: 'M+ LaLiga UHD',
          normalizedName: 'mlaliga',
          groupName: 'Deportes',
          streamUrl: 'https://iptv.example.com/laliga.m3u8',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(
                () => _StaticKromaController(
                  KromaAppState(
                    isLoadingData: false,
                    playlists: const [_demoPlaylist],
                    playingChannel: ch,
                    isPlaying: true,
                    isGuideOpen: false,
                    streamMetrics: const StreamMetrics(
                      width: 1920,
                      height: 1080,
                      fps: 50,
                      isHdr: true,
                      videoCodec: 'hevc',
                      videoBitrateKbps: 8500,
                      hwdecCurrent: 'mediacodec',
                      activeEnhancementMode: 'Nitidez TV',
                    ),
                  ),
                  fakePlayer,
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: OsdChannelBanner(
                    visible: true,
                    isOsFullscreen: false,
                    onToggleOsFullscreen: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('1080p  50fps'), findsOneWidget);
        expect(find.textContaining('HDR'), findsNothing);
        expect(find.textContaining('HEVC'), findsNothing);
        expect(find.textContaining('Mbps'), findsNothing);
        expect(find.textContaining('Nitidez TV'), findsNothing);
        expect(find.byType(StreamQualityDiagnostics), findsNothing);
      },
    );
  });

  group('Bloque 4 — Volver atrás desde directo aterriza en su canal en la EPG', () {
    test(
      'toggleGuide(true) while playing live channel switches to Live EPG, loads its group, highlights channel & live program, and falls back to groupAll if group missing',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedMinimalLibrary(db);
        final repo = IptvRepository(db: db);
        final fakePlayer = _RecordingPlatformPlayer();

        final groups = await repo.getGroupSummaries(playlistId: plId);
        final generalChannels =
            await repo.getChannelsForGroup('General', playlistId: plId);
        final deportesChannels =
            await repo.getChannelsForGroup('Deportes', playlistId: plId);
        final nowMap = await repo.getNowPlayingMap();
        final laligaChannel = deportesChannels.single;

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _StaticKromaController(
                KromaAppState(
                  isLoadingData: false,
                  playlists: const [_demoPlaylist],
                  activePlaylistId: plId,
                  activeSection: AppSection.home,
                  isGuideOpen: false,
                  groups: groups,
                  selectedGroupKey: 'General',
                  visibleChannels: generalChannels,
                  highlightedChannel: generalChannels.first,
                  playingChannel: laligaChannel,
                  nowPlayingEpg: nowMap,
                ),
                fakePlayer,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        final nonceBefore =
            container.read(kromaControllerProvider).keyboardScrollNonce;

        await ctrl.toggleGuide(true);

        final after = container.read(kromaControllerProvider);
        expect(after.isGuideOpen, isTrue);
        expect(after.activeSection, AppSection.live);
        expect(after.selectedGroupKey, 'Deportes');
        expect(after.highlightedChannel?.id, laligaChannel.id);
        expect(after.selectedProgram?.title, 'El Clásico en Directo');
        expect(after.focusZone, GuideFocusZone.channels);
        expect(after.keyboardScrollNonce, greaterThan(nonceBefore));

        // Fallback to groupAll when playing channel's group is not in state.groups
        ctrl.state = after.copyWith(
          isGuideOpen: false,
          activeSection: AppSection.sports,
          groups: groups.where((g) => g.key != 'Deportes').toList(),
          selectedGroupKey: 'General',
          visibleChannels: generalChannels,
          highlightedChannel: generalChannels.first,
        );
        await ctrl.toggleGuide(true);

        final fallback = container.read(kromaControllerProvider);
        expect(fallback.activeSection, AppSection.live);
        expect(fallback.selectedGroupKey, AppConstants.groupAll);
        expect(fallback.highlightedChannel?.id, laligaChannel.id);
      },
    );

    testWidgets(
      'EpgTimelineGrid and GroupsSidebar jump scroll to active channel and category immediately on mount',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final fakePlayer = _RecordingPlatformPlayer();
        final realGroups = List<ChannelGroupSummary>.generate(
          30,
          (i) => ChannelGroupSummary(
            key: 'Cat $i',
            title: 'Cat $i',
            channelCount: 40,
          ),
        );
        final allGroups = [
          const ChannelGroupSummary(
            key: AppConstants.groupAll,
            title: 'Todos',
            channelCount: 40,
            isVirtual: true,
          ),
          ...realGroups,
        ];
        const targetGroup = 'Cat 24';
        final channels = List<Channel>.generate(
          40,
          (i) => Channel(
            id: 100 + i,
            playlistId: 1,
            channelNumber: i + 1,
            name: 'Canal $i',
            normalizedName: 'canal$i',
            groupName: targetGroup,
            streamUrl: 'https://iptv.example.com/ch_$i.m3u8',
          ),
        );
        final targetChannel = channels[32];

        late _StaticKromaController controller;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() {
                controller = _StaticKromaController(
                  KromaAppState(
                    isLoadingData: false,
                    playlists: const [_demoPlaylist],
                    activePlaylistId: 1,
                    activeSection: AppSection.home,
                    isGuideOpen: false,
                    groups: allGroups,
                    selectedGroupKey: targetGroup,
                    visibleChannels: channels,
                    highlightedChannel: channels.first,
                    playingChannel: targetChannel,
                    isPlaying: true,
                  ),
                  fakePlayer,
                );
                return controller;
              }),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(SportsScheduleState()),
              ),
              sportsNewsProvider.overrideWith(_StaticSportsNewsNotifier.new),
              homeLiveMoviesProvider.overrideWith(
                _StaticHomeLiveMoviesNotifier.new,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();

        // Press Escape to exit fullscreen live playback back to EPG
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(controller.state.isGuideOpen, isTrue);
        expect(controller.state.activeSection, AppSection.live);
        expect(controller.state.highlightedChannel?.id, targetChannel.id);
        expect(find.byType(EpgTimelineGrid), findsOneWidget);
        expect(find.byType(GroupsSidebar), findsOneWidget);

        final epgList = tester.widget<ListView>(
          find.descendant(
            of: find.byType(EpgTimelineGrid),
            matching: find.byType(ListView),
          ),
        );
        final sidebarList = tester.widget<ListView>(
          find.descendant(
            of: find.byType(GroupsSidebar),
            matching: find.byType(ListView),
          ),
        );
        expect(epgList.controller!.offset, greaterThan(500));
        expect(sidebarList.controller!.offset, greaterThan(200));
        expect(
          find.descendant(
            of: find.byType(EpgTimelineGrid),
            matching: find.text('Canal 32'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(GroupsSidebar),
            matching: find.text('Cat 24'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
