import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';
import 'package:kroma_tv/data/services/live_movies_epg_service.dart';
import 'package:kroma_tv/data/services/media_metadata_service.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/unified_home_view.dart';
import 'package:kroma_tv/features/mobile/mobile_home_tab.dart';
import 'package:kroma_tv/features/player_screen/header_navigation.dart';
import 'package:kroma_tv/features/player_screen/widgets/top_header_bar.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _StubPlatformPlayer extends PlatformPlayer {
  _StubPlatformPlayer()
      : super(
          configuration: const PlayerConfiguration(title: 'UnifiedHomeTest'),
        );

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

class _TestKromaController extends KromaController {
  final KromaAppState initial;

  _TestKromaController(this.initial);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _StubPlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initial;
  }

  @override
  Future<void> ensureMoviesLoaded({
    bool forceRefresh = false,
    bool includeExplorerList = false,
    bool silent = false,
  }) async {}

  @override
  Future<void> ensureSeriesLoaded({
    bool forceRefresh = false,
    bool includeExplorerList = false,
    bool silent = false,
  }) async {}

  @override
  Future<void> ensureEpgWindowLoaded() async {}
}

class _StaticSportsNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  _StaticSportsNotifier(this.initial);

  @override
  SportsScheduleState build() => initial;

  @override
  Future<void> ensureLoaded() async {}

  @override
  Future<void> refresh({bool forceApi = true}) async {}
}

class _StaticLiveMoviesNotifier extends HomeLiveMoviesNotifier {
  final HomeLiveMoviesState initial;
  _StaticLiveMoviesNotifier(this.initial);

  @override
  HomeLiveMoviesState build() => initial;

  @override
  Future<void> ensureLoaded() async {}

  @override
  Future<void> refresh() async {}
}

class _TestWarpController extends WarpVpnController {
  @override
  WarpVpnSnapshot build() => const WarpVpnSnapshot();
}

class _TestAccountController extends AccountSyncNotifier {
  @override
  AccountSyncSnapshot build() => const AccountSyncSnapshot();
}

const _samplePlaylist = PlaylistSource(
  id: 1,
  name: 'Lista Principal',
  type: PlaylistType.m3uUrl,
  urlOrPath: 'https://iptv.example.com/list.m3u',
);

const _cinemaChannelFhd = Channel(
  id: 201,
  playlistId: 1,
  channelNumber: 10,
  name: 'M+ Estrenos FHD',
  normalizedName: 'mestrenosfhd',
  streamUrl: 'https://iptv.example.com/live/201.ts',
  groupName: 'Cine',
  tvgId: 'es.estrenos',
  isFavorite: true,
);

const _cinemaChannelSd = Channel(
  id: 202,
  playlistId: 1,
  channelNumber: 11,
  name: 'M+ Estrenos SD',
  normalizedName: 'mestrenossd',
  streamUrl: 'https://iptv.example.com/live/202.ts',
  groupName: 'Cine',
  tvgId: 'es.estrenos',
);

const _sportsChannel = Channel(
  id: 301,
  playlistId: 1,
  channelNumber: 20,
  name: 'DAZN LaLiga FHD',
  normalizedName: 'daznlaligafhd',
  streamUrl: 'https://iptv.example.com/live/301.ts',
  groupName: 'Deportes',
  tvgId: 'es.dazn.laliga',
);

const _xtreamInterstellar = VodItem(
  id: 901,
  playlistId: 1,
  contentType: MediaContentType.movie,
  title: 'Interstellar (2014)',
  cleanTitle: 'Interstellar',
  normalizedTitle: 'interstellar',
  groupName: 'Ciencia Ficción',
  streamUrl: 'https://iptv.example.com/vod/901.mp4',
  posterUrl: 'https://images.example.com/interstellar-poster.jpg',
  backdropUrl: 'https://images.example.com/interstellar-backdrop.jpg',
  year: 2014,
  durationSec: 10140,
);

const _continueMovie = VodItem(
  id: 902,
  playlistId: 1,
  contentType: MediaContentType.movie,
  title: 'Dune: Part Two (2024)',
  cleanTitle: 'Dune: Part Two',
  normalizedTitle: 'duneparttwo',
  groupName: 'Cine',
  streamUrl: 'https://iptv.example.com/vod/902.mp4',
  posterUrl: 'https://images.example.com/dune-poster.jpg',
  backdropUrl: 'https://images.example.com/dune-backdrop.jpg',
  year: 2024,
  resumePositionSec: 2400,
  durationSec: 9900,
  lastWatchedMs: 1700000000000,
);

const _sampleSeries = SeriesSummary(
  playlistId: 1,
  seriesName: 'Severance',
  normalizedTitle: 'severance',
  groupName: 'Series',
  seasonCount: 2,
  episodeCount: 19,
  posterUrl: 'https://images.example.com/severance.jpg',
  year: 2022,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiveMoviesEpgService — extracción, filtrado, cruce Xtream y caché', () {
    test(
      'filtra películas válidas, descarta series/magazines/noticias/cortos y deduplica canales priorizando favorita/FHD',
      () {
        final now = DateTime.utc(2026, 12, 25, 20, 0);
        final start = now.subtract(const Duration(minutes: 30));
        final end = now.add(const Duration(minutes: 90));

        final movieProg = EpgProgram(
          epgChannelId: 'es.estrenos',
          normalizedChannelKey: 'mestrenosfhd',
          title: 'Cine: Interstellar (2014) (+12)',
          category: 'Movie / Drama',
          startUtcMs: start.millisecondsSinceEpoch,
          endUtcMs: end.millisecondsSinceEpoch,
        );
        final seriesProg = EpgProgram(
          epgChannelId: 'es.series',
          normalizedChannelKey: 'mseries',
          title: 'The Last of Us T2 E3',
          category: 'Drama',
          startUtcMs: start.millisecondsSinceEpoch,
          endUtcMs: end.millisecondsSinceEpoch,
        );
        final magazineProg = EpgProgram(
          epgChannelId: 'es.deportes',
          normalizedChannelKey: 'dazn',
          title: 'El Día Después',
          category: 'Sports magazines',
          startUtcMs: start.millisecondsSinceEpoch,
          endUtcMs: end.millisecondsSinceEpoch,
        );
        final newsProg = EpgProgram(
          epgChannelId: 'es.la1',
          normalizedChannelKey: 'la1',
          title: 'Telediario 2',
          category: 'News',
          startUtcMs: start.millisecondsSinceEpoch,
          endUtcMs: now.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
        );
        final shortPromo = EpgProgram(
          epgChannelId: 'es.promo',
          normalizedChannelKey: 'promo',
          title: 'Cine: Avance corto',
          category: 'Movie',
          startUtcMs: start.millisecondsSinceEpoch,
          endUtcMs: start.add(const Duration(minutes: 20)).millisecondsSinceEpoch,
        );

        expect(LiveMoviesEpgService.isLikelyMovieProgram(movieProg), isTrue);
        expect(LiveMoviesEpgService.isLikelyMovieProgram(seriesProg), isFalse);
        expect(LiveMoviesEpgService.isLikelyMovieProgram(magazineProg), isFalse);
        expect(LiveMoviesEpgService.isLikelyMovieProgram(newsProg), isFalse);
        expect(LiveMoviesEpgService.isLikelyMovieProgram(shortPromo), isFalse);

        final parsed = LiveMoviesEpgService.extractCleanMovieTitle(
          'Cine 5 estrellas: El peliculón: Blade Runner 2049 (2017) (+16)',
        );
        expect(parsed.cleanTitle, 'Blade Runner 2049');
        expect(parsed.year, 2017);

        final extracted = LiveMoviesEpgService.extractLiveMovies(
          channels: const [_cinemaChannelSd, _cinemaChannelFhd],
          nowPlayingEpg: {
            'es.estrenos': movieProg,
            'es.series': seriesProg,
            'es.deportes': magazineProg,
          },
          localVodMovies: const [_xtreamInterstellar],
          nowUtc: now,
        );

        expect(extracted.length, 1);
        final hit = extracted.first;
        expect(hit.cleanTitle, 'Interstellar');
        expect(hit.year, 2014);
        // Deduplicado eligiendo el canal favorito FHD sobre el SD.
        expect(hit.channel.id, _cinemaChannelFhd.id);
        // Emparejado instantáneamente con el catálogo Xtream local.
        expect(hit.matchedVodMovie?.id, _xtreamInterstellar.id);
        expect(hit.backdropUrl, _xtreamInterstellar.backdropUrl);
        expect(hit.posterUrl, _xtreamInterstellar.posterUrl);
      },
    );

    test(
      'enriquece póster/backdrop bajo demanda cuando no está en Xtream y cachea en memoria sin llamadas duplicadas',
      () async {
        var fetchCalls = 0;
        final service = LiveMoviesEpgService(
          metadataFetcher: ({
            required MediaContentType type,
            required String title,
            int? year,
          }) async {
            fetchCalls++;
            return const EnrichedMediaMetadata(
              posterUrl: 'https://cinemeta.example.com/arrival-poster.jpg',
              backdropUrl: 'https://cinemeta.example.com/arrival-bg.jpg',
            );
          },
        );

        final now = DateTime.utc(2026, 12, 25, 20, 0);
        final arrivalItem = LiveMovieOnTv(
          channel: _cinemaChannelFhd,
          program: EpgProgram(
            epgChannelId: 'es.estrenos',
            normalizedChannelKey: 'mestrenosfhd',
            title: 'Arrival (2016)',
            category: 'Movie',
            startUtcMs:
                now.subtract(const Duration(minutes: 20)).millisecondsSinceEpoch,
            endUtcMs: now.add(const Duration(minutes: 95)).millisecondsSinceEpoch,
          ),
          cleanTitle: 'Arrival',
          year: 2016,
          isLive: true,
        );
        final alreadyMatchedItem = LiveMovieOnTv(
          channel: _cinemaChannelSd,
          program: arrivalItem.program,
          cleanTitle: 'Interstellar',
          year: 2014,
          matchedVodMovie: _xtreamInterstellar,
          posterUrl: _xtreamInterstellar.posterUrl,
          backdropUrl: _xtreamInterstellar.backdropUrl,
          isLive: true,
        );

        final firstPass = await service.enrichMissingArtwork([
          alreadyMatchedItem,
          arrivalItem,
        ]);
        expect(fetchCalls, 1);
        expect(
          firstPass[1].posterUrl,
          'https://cinemeta.example.com/arrival-poster.jpg',
        );
        expect(
          firstPass[1].backdropUrl,
          'https://cinemeta.example.com/arrival-bg.jpg',
        );

        // Segunda llamada con el mismo ítem sin arte -> debe servirse desde caché en memoria (0 llamadas extra).
        final secondPass = await service.enrichMissingArtwork([arrivalItem]);
        expect(fetchCalls, 1);
        expect(
          secondPass.first.backdropUrl,
          'https://cinemeta.example.com/arrival-bg.jpg',
        );
      },
    );
  });

  group('selectHomeHero — prioridad automática Live-First', () {
    final now = DateTime.utc(2026, 12, 25, 20, 0);
    final liveSportWithChannel = SportEvent(
      id: 'live-1',
      sport: SportKind.football,
      source: SportEventSource.espn,
      competition: 'LaLiga',
      title: 'Real Madrid vs Barcelona',
      homeTeam: 'Real Madrid',
      awayTeam: 'Barcelona',
      homeScore: '2',
      awayScore: '1',
      startTimeUtc: now.subtract(const Duration(minutes: 40)),
      status: SportEventStatus.live,
      statusDetail: "62'",
      searchQuery: 'real madrid barcelona',
      matchedChannels: const [
        SportChannelGroup(
          normalizedKey: 'daznlaliga',
          displayName: 'DAZN LaLiga',
          primaryChannel: _sportsChannel,
          variants: [_sportsChannel],
          isDirectEpgMatch: true,
        ),
      ],
    );

    final liveMovieWithArt = LiveMovieOnTv(
      channel: _cinemaChannelFhd,
      program: EpgProgram(
        epgChannelId: 'es.estrenos',
        normalizedChannelKey: 'mestrenosfhd',
        title: 'Interstellar',
        category: 'Movie',
        startUtcMs:
            now.subtract(const Duration(minutes: 30)).millisecondsSinceEpoch,
        endUtcMs: now.add(const Duration(minutes: 90)).millisecondsSinceEpoch,
      ),
      cleanTitle: 'Interstellar',
      year: 2014,
      matchedVodMovie: _xtreamInterstellar,
      posterUrl: _xtreamInterstellar.posterUrl,
      backdropUrl: _xtreamInterstellar.backdropUrl,
      isLive: true,
    );

    final liveMovieWithoutArt = LiveMovieOnTv(
      channel: _cinemaChannelSd,
      program: liveMovieWithArt.program,
      cleanTitle: 'Sin Imagen',
      isLive: true,
    );

    test('Prioridad 1: deporte en directo con canal IPTV gana a todo', () {
      final hero = selectHomeHero(
        sportsEvents: [liveSportWithChannel],
        liveMovies: [liveMovieWithArt],
        continueWatching: const [_continueMovie],
        topMovies: const [_xtreamInterstellar],
      );
      expect(hero, isA<LiveSportHeroItem>());
      expect((hero! as LiveSportHeroItem).event.id, 'live-1');
    });

    test(
      'Prioridad 2: película en directo en TV con arte real gana sobre Seguir viendo y Xtream',
      () {
        final hero = selectHomeHero(
          sportsEvents: const [],
          liveMovies: [liveMovieWithArt],
          continueWatching: const [_continueMovie],
          topMovies: const [_xtreamInterstellar],
        );
        expect(hero, isA<LiveTvMovieHeroItem>());
        expect((hero! as LiveTvMovieHeroItem).movie.cleanTitle, 'Interstellar');
      },
    );

    test(
      'Prioridad 3: si la película en TV no tiene arte real, elige Seguir viendo y luego película destacada de Xtream',
      () {
        final heroContinue = selectHomeHero(
          sportsEvents: const [],
          liveMovies: [liveMovieWithoutArt],
          continueWatching: const [_continueMovie],
          topMovies: const [_xtreamInterstellar],
        );
        expect(heroContinue, isA<ContinueWatchingHeroItem>());
        expect(
          (heroContinue! as ContinueWatchingHeroItem).item.id,
          _continueMovie.id,
        );

        final heroFeatured = selectHomeHero(
          sportsEvents: const [],
          liveMovies: [liveMovieWithoutArt],
          continueWatching: const [],
          topMovies: const [_xtreamInterstellar],
        );
        expect(heroFeatured, isA<FeaturedVodHeroItem>());
        expect(
          (heroFeatured! as FeaturedVodHeroItem).movie.id,
          _xtreamInterstellar.id,
        );
      },
    );
  });

  group('Render en Android Móvil (MobileHomeTab + UnifiedHomeView)', () {
    testWidgets(
      'muestra Hero de película en TV con botones Sintonizar ahora y Ver en Xtream y todos los carriles Live-First sin overflow',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.now().toUtc();
        final liveMovie = LiveMovieOnTv(
          channel: _cinemaChannelFhd,
          program: EpgProgram(
            epgChannelId: 'es.estrenos',
            normalizedChannelKey: 'mestrenosfhd',
            title: 'Interstellar',
            category: 'Movie',
            startUtcMs:
                now.subtract(const Duration(minutes: 25)).millisecondsSinceEpoch,
            endUtcMs:
                now.add(const Duration(minutes: 95)).millisecondsSinceEpoch,
          ),
          cleanTitle: 'Interstellar',
          year: 2014,
          matchedVodMovie: _xtreamInterstellar,
          posterUrl: _xtreamInterstellar.posterUrl,
          backdropUrl: _xtreamInterstellar.backdropUrl,
          isLive: true,
        );

        final upcomingSportToday = SportEvent(
          id: 'today-1',
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'NBA',
          title: 'Lakers vs Celtics',
          homeTeam: 'Lakers',
          awayTeam: 'Celtics',
          startTimeUtc: now.add(const Duration(minutes: 30)),
          status: SportEventStatus.upcoming,
          searchQuery: 'lakers celtics',
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'mdeportes',
              displayName: 'M+ Deportes',
              primaryChannel: _sportsChannel,
              variants: [_sportsChannel],
            ),
          ],
        );

        Channel? tunedChannel;
        VodItem? openedMovie;

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            recentChannels: const [_cinemaChannelFhd],
            nowPlayingEpg: {'es.estrenos': liveMovie.program},
            movieHomeData: const VodHomeData(
              continueWatching: [_continueMovie],
              topMovies: [_xtreamInterstellar],
            ),
            seriesHomeData: const VodHomeData(
              topSeries: [_sampleSeries],
            ),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              accountSyncProvider.overrideWith(_TestAccountController.new),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(events: [upcomingSportToday]),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(movies: [liveMovie]),
                ),
              ),
            ],
            child: MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(390, 844),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: MobileHomeTab(
                    autoLoad: false,
                    onOpenSearch: () {},
                    onOpenAccount: () {},
                    onOpenSettings: () {},
                    onSelectMovie: (m) => openedMovie = m,
                    onSelectSeries: (_) {},
                    onSelectRecentChannel: (ch) => tunedChannel = ch,
                    onResumeVod: (_) {},
                    onSeeAllSports: () {},
                    onSeeAllMovies: () {},
                    onSeeAllSeries: () {},
                    onSeeAllTv: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('unified_home_hero')), findsOneWidget);
        expect(find.text('Sintonizar ahora'), findsOneWidget);
        expect(find.text('Ver en Xtream'), findsOneWidget);
        expect(find.text('Seguir viendo'), findsOneWidget);

        await tester.tap(find.byKey(const Key('unified_home_hero_primary_cta')));
        await tester.pump();
        expect(tunedChannel?.id, _cinemaChannelFhd.id);

        await tester.tap(find.byKey(const Key('unified_home_hero_xtream_cta')));
        await tester.pump();
        expect(openedMovie?.id, _xtreamInterstellar.id);

        // Desplazar para confirmar carriles de Películas en TV y Tus canales en directo.
        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -420),
        );
        await tester.pump();
        expect(
          find.text('Películas ahora en tus canales TV'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Desktop y Android TV — TopHeaderBar + AppSection.home + foco D-pad', () {
    testWidgets(
      'TopHeaderBar renderiza Inicio · TV · Deportes · Películas · Series a 1024px y navega con D-pad',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final headerNode = FocusNode(debugLabel: 'header');
        final homeNode = FocusNode(debugLabel: 'home');
        final liveNode = FocusNode(debugLabel: 'live');
        final sportsNode = FocusNode(debugLabel: 'sports');
        final moviesNode = FocusNode(debugLabel: 'movies');
        final seriesNode = FocusNode(debugLabel: 'series');
        addTearDown(() {
          headerNode.dispose();
          homeNode.dispose();
          liveNode.dispose();
          sportsNode.dispose();
          moviesNode.dispose();
          seriesNode.dispose();
        });

        final now = DateTime.now().toUtc();
        final liveSport = SportEvent(
          id: 'tv-live-1',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'Champions League',
          title: 'Real Madrid vs Arsenal',
          homeTeam: 'Real Madrid',
          awayTeam: 'Arsenal',
          homeScore: '1',
          awayScore: '0',
          startTimeUtc: now.subtract(const Duration(minutes: 25)),
          status: SportEventStatus.live,
          statusDetail: "28'",
          searchQuery: 'real madrid arsenal',
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'mligadecampeones',
              displayName: 'M+ Liga de Campeones',
              primaryChannel: _sportsChannel,
              variants: [_sportsChannel],
              isDirectEpgMatch: true,
            ),
          ],
        );

        var headerFocusedFromHero = 0;
        Channel? playedChannel;

        final ctrl = _TestKromaController(
          KromaAppState(
            activeSection: AppSection.home,
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            recentChannels: const [_sportsChannel],
            movieHomeData: const VodHomeData(topMovies: [_xtreamInterstellar]),
            seriesHomeData: const VodHomeData(topSeries: [_sampleSeries]),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(events: [liveSport]),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(const HomeLiveMoviesState()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: Column(
                  children: [
                    TopHeaderBar(
                      headerFocusNode: headerNode,
                      onHeaderKeyEvent: (node, event) {
                        final tabRes = handleHeaderSectionTabKeyEvent(
                          event,
                          primaryFocus: FocusManager.instance.primaryFocus,
                          homeTabNode: homeNode,
                          liveTabNode: liveNode,
                          moviesTabNode: moviesNode,
                          seriesTabNode: seriesNode,
                          sportsTabNode: sportsNode,
                          orderedTabs: [
                            homeNode,
                            liveNode,
                            sportsNode,
                            moviesNode,
                            seriesNode,
                          ],
                        );
                        if (tabRes == KeyEventResult.handled) return tabRes;
                        return handleHeaderHorizontalKeyEvent(
                          event,
                          headerNode: node,
                          primaryFocus: FocusManager.instance.primaryFocus,
                        );
                      },
                      homeTabFocusNode: homeNode,
                      liveTabFocusNode: liveNode,
                      sportsTabFocusNode: sportsNode,
                      moviesTabFocusNode: moviesNode,
                      seriesTabFocusNode: seriesNode,
                      onOpenPlaylists: () {},
                      onOpenSearch: () {},
                      onOpenShortcuts: () {},
                      onOpenVpnSettings: () {},
                      onOpenAccount: () {},
                      isOsFullscreen: false,
                      onToggleOsFullscreen: () {},
                    ),
                    Expanded(
                      child: UnifiedHomeView(
                        isMobile: false,
                        autoLoad: false,
                        onFocusHeader: () {
                          headerFocusedFromHero++;
                          homeNode.requestFocus();
                        },
                        onPlayChannel: (ch) => playedChannel = ch,
                        onSearchChannel: (_) {},
                        onSelectMovie: (_) {},
                        onSelectSeries: (_) {},
                        onResumeVod: (_) {},
                        onSeeAllSports: () {},
                        onSeeAllTv: () {},
                        onSeeAllMovies: () {},
                        onSeeAllSeries: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Todas las 5 pestañas visibles en orden y sin desbordar a 1024px.
        expect(find.text('Inicio'), findsOneWidget);
        expect(find.text('TV'), findsOneWidget);
        expect(find.text('Deportes'), findsOneWidget);
        expect(find.text('Películas'), findsOneWidget);
        expect(find.text('Series'), findsOneWidget);

        // Navegación D-pad izquierda/derecha entre pestañas de cabecera.
        homeNode.requestFocus();
        await tester.pump();
        expect(homeNode.hasPrimaryFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(liveNode.hasPrimaryFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(sportsNode.hasPrimaryFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(moviesNode.hasPrimaryFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(seriesNode.hasPrimaryFocus, isTrue);

        // En el Hero deportivo en directo, pulsar Enter reproduce el canal y ArrowUp sube a cabecera.
        final heroCta = find.byKey(const Key('unified_home_hero_primary_cta'));
        expect(heroCta, findsOneWidget);
        expect(find.text('Real Madrid vs Arsenal'), findsWidgets);

        final ctaFocus = Focus.of(tester.element(find.text('Ver ahora')));
        ctaFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        expect(playedChannel?.id, _sportsChannel.id);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(headerFocusedFromHero, 1);
        expect(homeNode.hasPrimaryFocus, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
