import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';
import 'package:kroma_tv/data/services/live_movies_epg_service.dart';
import 'package:kroma_tv/data/services/media_metadata_service.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/unified_home_view.dart';
import 'package:kroma_tv/features/mobile/mobile_home_tab.dart';
import 'package:kroma_tv/features/mobile/mobile_theme.dart';
import 'package:kroma_tv/features/player_screen/header_navigation.dart';
import 'package:kroma_tv/features/player_screen/player_screen.dart';
import 'package:kroma_tv/features/player_screen/widgets/top_header_bar.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/widgets/sports_visual_widgets.dart';
import 'package:kroma_tv/features/vod/widgets/vod_nuvio_shelves.dart';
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

  void setTestState(KromaAppState next) => state = next;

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

class _StaticLiveMoviesNotifier extends HomeLiveMoviesNotifier {
  final HomeLiveMoviesState initial;
  _StaticLiveMoviesNotifier(this.initial);

  @override
  HomeLiveMoviesState build() => initial;

  @override
  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {}

  @override
  Future<void> refresh({bool awaitEnrichment = false}) async {}
}

class _TestWarpController extends WarpVpnController {
  @override
  WarpVpnSnapshot build() => const WarpVpnSnapshot();
}

class _SlowVodLookupRepository extends IptvRepository {
  final List<Channel> channels;
  final Map<String, EpgProgram> nowMap;
  final Completer<List<VodItem>> vodSearchCompleter;
  int getChannelsForGroupCalls = 0;
  int getChannelsMatchingEpgKeysCalls = 0;
  int findMoviesByNormalizedTitlesCalls = 0;

  _SlowVodLookupRepository({
    required this.channels,
    required this.nowMap,
    required this.vodSearchCompleter,
  });

  @override
  Future<List<Channel>> getChannelsForGroup(
    String groupKey, {
    int? playlistId,
  }) async {
    getChannelsForGroupCalls++;
    return channels;
  }

  @override
  Future<List<Channel>> getChannelsMatchingEpgKeys({
    required Set<String> exactTvgIds,
    required Set<String> normalizedKeys,
    int? playlistId,
  }) async {
    getChannelsMatchingEpgKeysCalls++;
    return channels.where((c) {
      if (c.isHidden) return false;
      if (playlistId != null && c.playlistId != playlistId) return false;
      final tvg = c.tvgId?.trim();
      if (tvg != null && tvg.isNotEmpty && exactTvgIds.contains(tvg)) {
        return true;
      }
      return normalizedKeys.contains(c.normalizedName);
    }).toList(growable: false);
  }

  @override
  Future<Map<String, EpgProgram>> getNowPlayingMap() async => nowMap;

  @override
  Future<List<VodItem>> findMoviesByNormalizedTitles(
    List<String> normalizedTitles, {
    int? playlistId,
  }) {
    findMoviesByNormalizedTitlesCalls++;
    return vodSearchCompleter.future;
  }

  @override
  Future<List<VodItem>> searchVodItems(
    String query, {
    MediaContentType? contentType,
  }) =>
      vodSearchCompleter.future;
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
      'Prioridad 3: si la película en TV no tiene arte real, omite Seguir viendo en el Hero y elige película destacada de Xtream',
      () {
        final heroWithContinue = selectHomeHero(
          sportsEvents: const [],
          liveMovies: [liveMovieWithoutArt],
          continueWatching: const [_continueMovie],
          topMovies: const [_xtreamInterstellar],
        );
        expect(heroWithContinue, isA<FeaturedVodHeroItem>());
        expect(
          (heroWithContinue! as FeaturedVodHeroItem).movie.id,
          _xtreamInterstellar.id,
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

  group('Rendimiento, Hero rotatorio, emisión oficial y deduplicación de canales', () {
    test(
      'HomeLiveMoviesNotifier emite de inmediato con semilla en memoria sin bloquear en searchVodItems y actualiza luego en segundo plano',
      () async {
        final now = DateTime.now().toUtc();
        final movieProg = EpgProgram(
          epgChannelId: 'es.estrenos',
          normalizedChannelKey: 'mestrenosfhd',
          title: 'Cine: Interstellar (2014)',
          category: 'Movie',
          startUtcMs:
              now.subtract(const Duration(minutes: 20)).millisecondsSinceEpoch,
          endUtcMs: now.add(const Duration(minutes: 100)).millisecondsSinceEpoch,
        );
        final vodCompleter = Completer<List<VodItem>>();
        final fakeRepo = _SlowVodLookupRepository(
          channels: const [_cinemaChannelFhd],
          nowMap: {'es.estrenos': movieProg},
          vodSearchCompleter: vodCompleter,
        );

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(fakeRepo),
            kromaControllerProvider.overrideWith(
              () => _TestKromaController(
                KromaAppState(
                  isLoadingData: false,
                  playlists: const [_samplePlaylist],
                  activePlaylistId: 1,
                  nowPlayingEpg: {'es.estrenos': movieProg},
                ),
              ),
            ),
            liveMoviesEpgServiceProvider.overrideWithValue(
              LiveMoviesEpgService(
                metadataFetcher: ({
                  required MediaContentType type,
                  required String title,
                  int? year,
                }) async =>
                    null,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        // refresh() MUST resolve immediately even while searchVodItems is still pending.
        await container.read(homeLiveMoviesProvider.notifier).refresh();
        final immediate = container.read(homeLiveMoviesProvider);
        expect(immediate.isLoading, isFalse);
        expect(immediate.movies, hasLength(1));
        expect(immediate.movies.first.cleanTitle, 'Interstellar');
        expect(immediate.movies.first.matchedVodMovie, isNull);

        // Complete the background SQLite search -> notifier updates with VodItem & art.
        vodCompleter.complete(const [_xtreamInterstellar]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        final enriched = container.read(homeLiveMoviesProvider);
        expect(enriched.movies.first.matchedVodMovie?.id, _xtreamInterstellar.id);
        expect(enriched.movies.first.backdropUrl, _xtreamInterstellar.backdropUrl);
        expect(fakeRepo.getChannelsForGroupCalls, 0);
        expect(fakeRepo.getChannelsMatchingEpgKeysCalls, 1);
        expect(fakeRepo.findMoviesByNormalizedTitlesCalls, 1);
      },
    );

    test(
      'selectHomeHeroSlides devuelve lista diversa y deduplicada con deporte, cine TV, película y serie (sin Continuar viendo)',
      () {
        final now = DateTime.utc(2026, 12, 25, 20, 0);
        final liveSportEpg = SportEvent(
          id: 'sp-epg',
          sport: SportKind.football,
          source: SportEventSource.hybrid,
          competition: 'LaLiga',
          title: 'Real Madrid vs Barcelona',
          homeTeam: 'Real Madrid',
          awayTeam: 'Barcelona',
          startTimeUtc: now.subtract(const Duration(minutes: 30)),
          status: SportEventStatus.live,
          searchQuery: 'Real Madrid',
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'daznlaliga',
              displayName: 'DAZN LaLiga',
              primaryChannel: _sportsChannel,
              variants: [_sportsChannel],
            ),
          ],
        );
        final liveSportOfficial = SportEvent(
          id: 'sp-netflix',
          sport: SportKind.americanFootball,
          source: SportEventSource.espn,
          competition: 'NFL',
          title: 'Chiefs vs Steelers',
          homeTeam: 'Steelers',
          awayTeam: 'Chiefs',
          startTimeUtc: now.subtract(const Duration(minutes: 20)),
          status: SportEventStatus.live,
          officialBroadcasts: const ['Netflix'],
          searchQuery: 'NFL',
        );
        final liveMovie = LiveMovieOnTv(
          channel: _cinemaChannelFhd,
          program: EpgProgram(
            epgChannelId: 'es.estrenos',
            normalizedChannelKey: 'mestrenosfhd',
            title: 'Interstellar',
            category: 'Movie',
            startUtcMs: now
                .subtract(const Duration(minutes: 25))
                .millisecondsSinceEpoch,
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
        const secondXtreamMovie = VodItem(
          id: 903,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Blade Runner 2049 (2017)',
          cleanTitle: 'Blade Runner 2049',
          normalizedTitle: 'bladerunner2049',
          groupName: 'Cine',
          streamUrl: 'https://iptv.example.com/vod/903.mp4',
          posterUrl: 'https://images.example.com/br-poster.jpg',
          backdropUrl: 'https://images.example.com/br-bg.jpg',
          year: 2017,
        );

        final slides = selectHomeHeroSlides(
          sportsEvents: [liveSportEpg, liveSportOfficial],
          liveMovies: [liveMovie],
          continueWatching: const [_continueMovie],
          topMovies: const [_xtreamInterstellar, secondXtreamMovie],
          topSeries: const [_sampleSeries],
          maxSlides: 6,
        );

        expect(slides.length, 5);
        expect(slides.whereType<ContinueWatchingHeroItem>(), isEmpty);
        expect(slides[0], isA<LiveSportHeroItem>());
        expect(slides[1], isA<LiveTvMovieHeroItem>());
        // Interstellar ya entró por Cine en TV -> Xtream deduplica y toma Blade Runner 2049.
        expect(slides[2], isA<FeaturedVodHeroItem>());
        expect(
          (slides[2] as FeaturedVodHeroItem).movie.id,
          secondXtreamMovie.id,
        );
        expect(slides[3], isA<FeaturedSeriesHeroItem>());
        expect(
          (slides[3] as FeaturedSeriesHeroItem).series.seriesName,
          'Severance',
        );
        // 5º slide rellena con el partido NFL en directo emitido oficialmente en Netflix.
        expect(slides[4], isA<LiveSportHeroItem>());
        expect((slides[4] as LiveSportHeroItem).event.id, 'sp-netflix');
      },
    );

    test(
      'deduplicateHomeChannels colapsa versiones DAZN 1 priorizando los primeros grupos de la IPTV y conservando el orden de recencia',
      () {
        const groups = [
          ChannelGroupSummary(
            key: AppConstants.groupFavorites,
            title: 'Favoritos',
            channelCount: 2,
            isVirtual: true,
          ),
          ChannelGroupSummary(
            key: AppConstants.groupAll,
            title: 'Todos',
            channelCount: 6,
            isVirtual: true,
          ),
          ChannelGroupSummary(
            key: '2 DEPORTES FAVORITOS',
            title: '2 DEPORTES FAVORITOS',
            channelCount: 2,
          ),
          ChannelGroupSummary(
            key: '10 DEPORTES GENERAL',
            title: '10 DEPORTES GENERAL',
            channelCount: 3,
          ),
          ChannelGroupSummary(
            key: '20 CINE',
            title: '20 CINE',
            channelCount: 2,
          ),
        ];

        const daznGeneral4k = Channel(
          id: 10,
          playlistId: 1,
          channelNumber: 100,
          name: 'DAZN 1 4K',
          normalizedName: 'dazn1',
          streamUrl: 'https://iptv.example.com/10.ts',
          groupName: '10 DEPORTES GENERAL',
        );
        const daznGeneralHd = Channel(
          id: 11,
          playlistId: 1,
          channelNumber: 101,
          name: 'DAZN 1 HD',
          normalizedName: 'dazn1',
          streamUrl: 'https://iptv.example.com/11.ts',
          groupName: '10 DEPORTES GENERAL',
        );
        const daznGeneralBackup = Channel(
          id: 12,
          playlistId: 1,
          channelNumber: 102,
          name: 'DAZN 1 Backup',
          normalizedName: 'dazn1',
          streamUrl: 'https://iptv.example.com/12.ts',
          groupName: '10 DEPORTES GENERAL',
        );
        const daznFirstGroupFhd = Channel(
          id: 13,
          playlistId: 1,
          channelNumber: 12,
          name: 'DAZN 1 FHD',
          normalizedName: 'dazn1',
          streamUrl: 'https://iptv.example.com/13.ts',
          groupName: '2 DEPORTES FAVORITOS',
        );
        const cineChannel = Channel(
          id: 14,
          playlistId: 1,
          channelNumber: 50,
          name: 'M+ Estrenos FHD',
          normalizedName: 'mestrenos',
          streamUrl: 'https://iptv.example.com/14.ts',
          groupName: '20 CINE',
        );

        // Usuario vio primero DAZN 1 HD (grupo 10), luego M+ Estrenos, luego DAZN 1 4K y Backup.
        final deduped = deduplicateHomeChannels(
          primaryChannels: const [
            daznGeneralHd,
            cineChannel,
            daznGeneral4k,
            daznGeneralBackup,
          ],
          catalogChannels: const [
            daznFirstGroupFhd,
            daznGeneral4k,
            daznGeneralHd,
            daznGeneralBackup,
            cineChannel,
          ],
          groups: groups,
        );

        // Solo 2 canales lógicos; DAZN 1 conserva su posición #0 de recencia
        // pero elige la versión del primer grupo ("2 DEPORTES FAVORITOS").
        expect(deduped, hasLength(2));
        expect(deduped[0].id, daznFirstGroupFhd.id);
        expect(deduped[0].groupName, '2 DEPORTES FAVORITOS');
        expect(deduped[1].id, cineChannel.id);

        // También LiveMoviesEpgService prioriza el primer grupo de la IPTV.
        final now = DateTime.utc(2026, 12, 25, 20, 0);
        final movieProg = EpgProgram(
          epgChannelId: 'es.cine',
          normalizedChannelKey: 'dazn1',
          title: 'Cine: Arrival (2016)',
          category: 'Movie',
          startUtcMs:
              now.subtract(const Duration(minutes: 15)).millisecondsSinceEpoch,
          endUtcMs: now.add(const Duration(minutes: 95)).millisecondsSinceEpoch,
        );
        final liveMovies = LiveMoviesEpgService.extractLiveMovies(
          channels: const [daznGeneral4k, daznFirstGroupFhd],
          nowPlayingEpg: {'norm:dazn1': movieProg},
          groupPriorityMap: buildIptvGroupPriorityMap(groups),
          nowUtc: now,
        );
        expect(liveMovies, hasLength(1));
        expect(liveMovies.first.channel.id, daznFirstGroupFhd.id);
      },
    );

    testWidgets(
      'Hero carrusel navega con botones ◀/▶ y ArrowLeft/ArrowRight, muestra Serie con Ver serie y deporte sin EPG con Dónde verlo',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.now().toUtc();
        final liveSportNoEpg = SportEvent(
          id: 'nfl-live-netflix',
          sport: SportKind.americanFootball,
          source: SportEventSource.espn,
          competition: 'NFL',
          title: 'Steelers vs Chiefs',
          homeTeam: 'Steelers',
          awayTeam: 'Chiefs',
          homeScore: '14',
          awayScore: '17',
          statusDetail: 'Q2 05:10',
          startTimeUtc: now.subtract(const Duration(minutes: 40)),
          status: SportEventStatus.live,
          officialBroadcasts: const ['Netflix'],
          searchQuery: 'NFL',
        );

        SeriesSummary? selectedSeries;
        String? searchedQuery;

        final ctrl = _TestKromaController(
          KromaAppState(
            activeSection: AppSection.home,
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            movieHomeData: const VodHomeData(topMovies: [_xtreamInterstellar]),
            seriesHomeData: const VodHomeData(topSeries: [_sampleSeries]),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(events: [liveSportNoEpg]),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(const HomeLiveMoviesState()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(1280, 800),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: UnifiedHomeView(
                    isMobile: false,
                    autoLoad: false,
                    onPlayChannel: (_) {},
                    onSearchChannel: (q) => searchedQuery = q,
                    onSelectMovie: (_) {},
                    onSelectSeries: (s) => selectedSeries = s,
                    onResumeVod: (_) {},
                    onSeeAllSports: () {},
                    onSeeAllTv: () {},
                    onSeeAllMovies: () {},
                    onSeeAllSeries: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Slides esperados: [0] Deporte NFL (Netflix), [1] Película (Interstellar), [2] Serie (Severance).
        // Hero carousel uses edge ArrowLeft/ArrowRight + dots (no ◀/▶ buttons).
        expect(find.byKey(const Key('unified_home_hero_prev')), findsNothing);
        expect(find.byKey(const Key('unified_home_hero_next')), findsNothing);
        expect(find.byKey(const Key('unified_home_hero_dot_0')), findsOneWidget);
        expect(find.byKey(const Key('unified_home_hero_dot_1')), findsOneWidget);
        expect(find.textContaining('DEPORTE EN DIRECTO'), findsOneWidget);
        expect(
          find.textContaining('Sin canal en tu EPG · Dónde verlo: Netflix'),
          findsOneWidget,
        );

        // Pulsar CTA "Dónde verlo" abre modal informativo con búsqueda manual.
        await tester.tap(find.byKey(const Key('unified_home_hero_primary_cta')));
        await tester.pumpAndSettle();
        expect(find.text('Dónde verlo: Netflix'), findsWidgets);
        await tester.tap(find.text('Buscar en tu lista IPTV'));
        await tester.pumpAndSettle();
        expect(searchedQuery, 'NFL');

        // Pulsar dot 1 avanza a Película ("Interstellar").
        await tester.tap(find.byKey(const Key('unified_home_hero_dot_1')));
        await tester.pump();
        expect(find.text('PELÍCULA'), findsOneWidget);
        expect(find.text('Interstellar'), findsWidgets);

        // ArrowRight desde el CTA del Hero avanza a Serie ("Severance").
        final movieCtaFocus = Focus.of(tester.element(find.text('Ver ficha')));
        movieCtaFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();

        expect(find.text('SERIE'), findsOneWidget);
        expect(find.text('Ver serie'), findsOneWidget);

        // Pulsar "Ver serie" dispara onSelectSeries.
        await tester.tap(find.byKey(const Key('unified_home_hero_primary_cta')));
        await tester.pump();
        expect(selectedSeries?.seriesName, 'Severance');

        // ArrowLeft desde el CTA del Hero vuelve a Película ("Interstellar").
        final seriesCtaFocus = Focus.of(tester.element(find.text('Ver serie')));
        seriesCtaFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(find.text('PELÍCULA'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Hero móvil con doble CTA (Sintonizar ahora + Ver en Xtream) y múltiples slides nunca solapa botones con los controles del carrusel en 360x800 y 390x844',
      (tester) async {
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
        const secondMovie = VodItem(
          id: 950,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Dune (2021)',
          cleanTitle: 'Dune',
          normalizedTitle: 'dune',
          groupName: 'Cine',
          streamUrl: 'https://iptv.example.com/vod/950.mp4',
          posterUrl: 'https://images.example.com/dune-p.jpg',
          backdropUrl: 'https://images.example.com/dune-b.jpg',
          year: 2021,
        );

        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final viewport in const [Size(360, 800), Size(390, 844)]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;

          final ctrl = _TestKromaController(
            KromaAppState(
              isLoadingData: false,
              playlists: const [_samplePlaylist],
              recentChannels: const [_cinemaChannelFhd],
              nowPlayingEpg: {'es.estrenos': liveMovie.program},
              movieHomeData: const VodHomeData(
                continueWatching: [_continueMovie],
                topMovies: [_xtreamInterstellar, secondMovie],
              ),
              seriesHomeData: const VodHomeData(topSeries: [_sampleSeries]),
            ),
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                kromaControllerProvider.overrideWith(() => ctrl),
                accountSyncProvider.overrideWith(_TestAccountController.new),
                sportsScheduleProvider.overrideWith(
                  () => _StaticSportsNotifier(SportsScheduleState()),
                ),
                homeLiveMoviesProvider.overrideWith(
                  () => _StaticLiveMoviesNotifier(
                    HomeLiveMoviesState(movies: [liveMovie]),
                  ),
                ),
              ],
              child: MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(
                    size: viewport,
                    disableAnimations: true,
                  ),
                  child: Scaffold(
                    body: MobileHomeTab(
                      autoLoad: false,
                      onOpenSearch: () {},
                      onOpenAccount: () {},
                      onOpenSettings: () {},
                      onSelectMovie: (_) {},
                      onSelectSeries: (_) {},
                      onSelectRecentChannel: (_) {},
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

          final primaryRect = tester.getRect(
            find.byKey(const Key('unified_home_hero_primary_cta')),
          );
          final xtreamRect = tester.getRect(
            find.byKey(const Key('unified_home_hero_xtream_cta')),
          );
          final dot0Rect = tester.getRect(
            find.byKey(const Key('unified_home_hero_dot_0')),
          );

          expect(primaryRect.overlaps(dot0Rect), isFalse);
          expect(xtreamRect.overlaps(dot0Rect), isFalse);
          // Controls sit cleanly below the Hero CTAs on mobile
          expect(dot0Rect.top, greaterThanOrEqualTo(primaryRect.bottom));
          expect(dot0Rect.top, greaterThanOrEqualTo(xtreamRect.bottom));
          expect(tester.takeException(), isNull);
        }
      },
    );

    test(
      'deduplicateHomeChannels ignora miles de canales ajenos a primaryChannels y HomeLiveMoviesNotifier solo retiene claves activas en preferredChannelsByKey',
      () async {
        const groups = [
          ChannelGroupSummary(
            key: '01 FAVORITOS DEPORTES',
            title: '01 FAVORITOS DEPORTES',
            channelCount: 2,
          ),
          ChannelGroupSummary(
            key: '50 RESTO',
            title: '50 RESTO',
            channelCount: 5000,
          ),
        ];

        const primaryDaznSlow = Channel(
          id: 9001,
          playlistId: 1,
          channelNumber: 500,
          name: 'DAZN 1 HD',
          normalizedName: 'dazn1',
          streamUrl: 'https://iptv.example.com/9001.ts',
          groupName: '50 RESTO',
        );
        const preferredDaznFirstGroup = Channel(
          id: 1,
          playlistId: 1,
          channelNumber: 1,
          name: 'DAZN 1 FHD',
          normalizedName: 'dazn1',
          streamUrl: 'https://iptv.example.com/1.ts',
          groupName: '01 FAVORITOS DEPORTES',
        );

        final hugeCatalog = <Channel>[
          preferredDaznFirstGroup,
          for (var i = 0; i < 5000; i++)
            Channel(
              id: 10000 + i,
              playlistId: 1,
              channelNumber: 1000 + i,
              name: 'Unrelated Channel $i HD',
              normalizedName: 'unrelatedchannel$i',
              streamUrl: 'https://iptv.example.com/u/$i.ts',
              groupName: '50 RESTO',
            ),
        ];

        final deduped = deduplicateHomeChannels(
          primaryChannels: const [primaryDaznSlow],
          catalogChannels: hugeCatalog,
          groups: groups,
          limit: 12,
        );
        expect(deduped, hasLength(1));
        expect(deduped.first.id, preferredDaznFirstGroup.id);

        // HomeLiveMoviesNotifier resolves only active keys (1 entry, NOT 5001)
        final vodCompleter = Completer<List<VodItem>>()..complete(const []);
        final fakeRepo = _SlowVodLookupRepository(
          channels: hugeCatalog,
          nowMap: const {},
          vodSearchCompleter: vodCompleter,
        );
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(fakeRepo),
            kromaControllerProvider.overrideWith(
              () => _TestKromaController(
                KromaAppState(
                  isLoadingData: false,
                  playlists: const [_samplePlaylist],
                  activePlaylistId: 1,
                  groups: groups,
                  recentChannels: const [primaryDaznSlow],
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(homeLiveMoviesProvider.notifier).refresh();
        final state = container.read(homeLiveMoviesProvider);
        expect(state.preferredChannelsByKey.length, 1);
        expect(
          state.preferredChannelsByKey['dazn1']?.id,
          preferredDaznFirstGroup.id,
        );
      },
    );

    testWidgets(
      'tarjetas con artwork superior en Inicio pintan su borde redondeado en foregroundDecoration sin solapar esquinas',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now().toUtc();
        final liveSport = SportEvent(
          id: 'fg-sport-1',
          sport: SportKind.football,
          source: SportEventSource.hybrid,
          competition: 'LaLiga',
          title: 'Real Madrid vs Barcelona',
          homeTeam: 'Real Madrid',
          awayTeam: 'Barcelona',
          startTimeUtc: now.subtract(const Duration(minutes: 20)),
          status: SportEventStatus.live,
          searchQuery: 'Real Madrid',
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'mdeportes',
              displayName: 'M+ Deportes',
              primaryChannel: _sportsChannel,
              variants: [_sportsChannel],
              isDirectEpgMatch: true,
            ),
          ],
        );
        final liveMovie = LiveMovieOnTv(
          channel: _cinemaChannelFhd,
          program: EpgProgram(
            epgChannelId: 'es.estrenos',
            normalizedChannelKey: 'mestrenosfhd',
            title: 'Interstellar',
            category: 'Movie',
            startUtcMs:
                now.subtract(const Duration(minutes: 20)).millisecondsSinceEpoch,
            endUtcMs:
                now.add(const Duration(minutes: 90)).millisecondsSinceEpoch,
          ),
          cleanTitle: 'Interstellar',
          year: 2014,
          posterUrl: _xtreamInterstellar.posterUrl,
          backdropUrl: _xtreamInterstellar.backdropUrl,
          isLive: true,
        );

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            recentChannels: const [_sportsChannel],
            movieHomeData: const VodHomeData(
              continueWatching: [_continueMovie],
              topMovies: [_xtreamInterstellar],
            ),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(events: [liveSport]),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(movies: [liveMovie]),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: UnifiedHomeView(
                  isMobile: false,
                  autoLoad: false,
                  onPlayChannel: (_) {},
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
            ),
          ),
        );
        await tester.pump();

        // Scroll down so Sports and Live Movies rails are mounted
        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -450),
        );
        await tester.pump();

        final clippedCardContainers = tester
            .widgetList<Container>(find.byType(Container))
            .where(
              (c) =>
                  c.clipBehavior == Clip.antiAlias &&
                  c.foregroundDecoration is BoxDecoration &&
                  (c.foregroundDecoration! as BoxDecoration).border != null,
            )
            .toList();

        expect(clippedCardContainers, isNotEmpty);
        for (final card in clippedCardContainers) {
          expect((card.decoration as BoxDecoration?)?.border, isNull);
        }
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ChannelNameNormalizer.stripQualityForDisplay & _HomeLiveChannelCard (Opción D)', () {
    test(
      'stripQualityForDisplay limpia prefijos/etiquetas de calidad y país con fallback seguro',
      () {
        expect(
          ChannelNameNormalizer.stripQualityForDisplay('(FHD) M+ LALIGA'),
          'M+ LALIGA',
        );
        expect(
          ChannelNameNormalizer.stripQualityForDisplay('[4K] DAZN 1'),
          'DAZN 1',
        );
        expect(
          ChannelNameNormalizer.stripQualityForDisplay('ES | NFL NETWORK FHD'),
          'NFL NETWORK',
        );
        expect(
          ChannelNameNormalizer.stripQualityForDisplay('ES: M+ Estrenos (HD) HEVC'),
          'M+ Estrenos',
        );
        expect(
          ChannelNameNormalizer.stripQualityForDisplay('La 1 1080p [Geo-blocked]'),
          'La 1',
        );
        // Solo tags -> fallback seguro a cleanDisplayName(raw)
        expect(
          ChannelNameNormalizer.stripQualityForDisplay('(FHD) [4K] 1080p'),
          '(FHD) [4K] 1080p',
        );
        expect(
          ChannelNameNormalizer.stripQualityForDisplay('   '),
          '',
        );
      },
    );

    testWidgets(
      'en móvil renderiza píldora DIRECTO sin ChannelLogoTile, badge de calidad, nombre limpio, tiempo restante y fallback sin logo/EPG sin overflow',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now().toUtc();
        const laligaChannel = Channel(
          id: 501,
          playlistId: 1,
          channelNumber: 1,
          name: '(FHD) M+ LALIGA',
          normalizedName: 'mlaliga',
          streamUrl: 'https://iptv.example.com/live/501.ts',
          groupName: 'Deportes',
          tvgId: 'es.mlaliga',
        );
        const dazn4kChannel = Channel(
          id: 502,
          playlistId: 1,
          channelNumber: 2,
          name: '[4K] DAZN 1',
          normalizedName: 'dazn1',
          streamUrl: 'https://iptv.example.com/live/502.ts',
          groupName: 'Deportes',
          tvgId: 'es.dazn1',
        );

        final liveProgram = EpgProgram(
          epgChannelId: 'es.mlaliga',
          normalizedChannelKey: 'mlaliga',
          title: 'LaLiga Hypermotion · T25/26',
          category: 'Sports',
          startUtcMs:
              now.subtract(const Duration(minutes: 25)).millisecondsSinceEpoch,
          endUtcMs:
              now.add(const Duration(minutes: 34)).millisecondsSinceEpoch,
        );

        Channel? tappedChannel;
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            recentChannels: const [laligaChannel, dazn4kChannel],
            nowPlayingEpg: {'es.mlaliga': liveProgram},
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(SportsScheduleState()),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(const HomeLiveMoviesState()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(390, 844),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: UnifiedHomeView(
                    isMobile: true,
                    autoLoad: false,
                    onPlayChannel: (ch) => tappedChannel = ch,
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
              ),
            ),
          ),
        );
        await tester.pump();

        final card1 = find.byKey(const Key('home_live_channel_card_501'));
        final card2 = find.byKey(const Key('home_live_channel_card_502'));
        expect(card1, findsOneWidget);
        expect(card2, findsOneWidget);

        // Píldora DIRECTO presente y SIN ChannelLogoTile dentro de las tarjetas.
        expect(
          find.descendant(of: card1, matching: find.text('DIRECTO')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card1, matching: find.byType(ChannelLogoTile)),
          findsNothing,
        );
        expect(
          find.descendant(of: card2, matching: find.byType(ChannelLogoTile)),
          findsNothing,
        );

        // Badge de calidad y nombre limpio sin (FHD) ni [4K].
        expect(
          find.descendant(of: card1, matching: find.text('FHD')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card1, matching: find.text('M+ LALIGA')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card1, matching: find.text('(FHD) M+ LALIGA')),
          findsNothing,
        );
        expect(
          find.descendant(of: card2, matching: find.text('4K')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card2, matching: find.text('DAZN 1')),
          findsOneWidget,
        );

        // Tiempo restante con EPG vivo y "En emisión" sin duplicar cuando falta EPG.
        expect(
          find.descendant(of: card1, matching: find.textContaining('Quedan')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card2, matching: find.text('En emisión')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card2, matching: find.textContaining('Quedan')),
          findsNothing,
        );

        // Tap operativo.
        await tester.tap(card1);
        await tester.pump();
        expect(tappedChannel?.id, 501);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'en Desktop/Android TV (1024px y 1280px) mantiene foco D-pad con borde focusRing y activación con Enter sin overflow',
      (tester) async {
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now().toUtc();
        const nflChannel = Channel(
          id: 601,
          playlistId: 1,
          channelNumber: 1,
          name: 'ES | NFL NETWORK FHD',
          normalizedName: 'nflnetwork',
          streamUrl: 'https://iptv.example.com/live/601.ts',
          groupName: 'Deportes US',
          tvgId: 'us.nfl',
        );
        final nflProgram = EpgProgram(
          epgChannelId: 'us.nfl',
          normalizedChannelKey: 'nflnetwork',
          title: 'Buffalo Bills at Denver Broncos',
          category: 'Sports',
          startUtcMs:
              now.subtract(const Duration(minutes: 40)).millisecondsSinceEpoch,
          endUtcMs:
              now.add(const Duration(minutes: 48)).millisecondsSinceEpoch,
        );

        for (final viewport in const [Size(1024, 640), Size(1280, 720)]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;

          Channel? activated;
          final ctrl = _TestKromaController(
            KromaAppState(
              activeSection: AppSection.home,
              isLoadingData: false,
              playlists: const [_samplePlaylist],
              recentChannels: const [nflChannel],
              nowPlayingEpg: {'us.nfl': nflProgram},
            ),
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                kromaControllerProvider.overrideWith(() => ctrl),
                sportsScheduleProvider.overrideWith(
                  () => _StaticSportsNotifier(SportsScheduleState()),
                ),
                homeLiveMoviesProvider.overrideWith(
                  () => _StaticLiveMoviesNotifier(const HomeLiveMoviesState()),
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.dark(),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: viewport,
                    disableAnimations: true,
                  ),
                  child: Scaffold(
                    body: UnifiedHomeView(
                      isMobile: false,
                      autoLoad: false,
                      onPlayChannel: (ch) => activated = ch,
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
                ),
              ),
            ),
          );
          await tester.pump();

          final cardFinder = find.byKey(const Key('home_live_channel_card_601'));
          expect(cardFinder, findsOneWidget);
          expect(
            find.descendant(of: cardFinder, matching: find.text('NFL NETWORK')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: cardFinder, matching: find.text('FHD')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: cardFinder, matching: find.text('DIRECTO')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: cardFinder,
              matching: find.byType(ChannelLogoTile),
            ),
            findsNothing,
          );

          // Foco D-pad en la tarjeta (TvFocusable) y Enter para activar.
          final cardFocusNode = Focus.of(
            tester.element(
              find.descendant(
                of: cardFinder,
                matching: find.text('NFL NETWORK'),
              ),
            ),
          );
          cardFocusNode.requestFocus();
          await tester.pumpAndSettle();

          // Borde de foco pintado con AppColors.focusRing en foregroundDecoration.
          final cardContainer = tester
              .widgetList<Container>(
                find.descendant(
                  of: cardFinder,
                  matching: find.byType(Container),
                ),
              )
              .firstWhere((c) => c.clipBehavior == Clip.antiAlias);
          final border =
              (cardContainer.foregroundDecoration! as BoxDecoration).border!
                  as Border;
          expect(border.top.color, AppColors.focusRing);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(activated?.id, 601);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('Calidad mínima en Cine en TV y Hero de Inicio (Bloque 2)', () {
    LiveMovieOnTv makeLiveMovie({
      required String title,
      double? imdbRating,
      VodItem? matchedVod,
      String? posterUrl,
      String? backdropUrl,
      bool isLive = true,
      Channel channel = _cinemaChannelFhd,
      int remMinutes = 60,
    }) {
      final now = DateTime.utc(2026, 12, 25, 20, 0);
      return LiveMovieOnTv(
        channel: channel,
        program: EpgProgram(
          epgChannelId: channel.tvgId ?? 'es.cine',
          normalizedChannelKey: channel.normalizedName,
          title: title,
          category: 'Movie',
          startUtcMs:
              now.subtract(const Duration(minutes: 20)).millisecondsSinceEpoch,
          endUtcMs:
              now.add(Duration(minutes: remMinutes)).millisecondsSinceEpoch,
        ),
        cleanTitle: title,
        matchedVodMovie: matchedVod,
        posterUrl: posterUrl,
        backdropUrl: backdropUrl,
        imdbRating: imdbRating,
        isLive: isLive,
      );
    }

    test(
      'curateLiveMovies descarta < 6.0, ordena valoradas >= 6.0 por nota desc y completa solo con sin nota con carátula/Xtream',
      () {
        final badTelefilm = makeLiveMovie(
          title: 'Telefilm Flojo',
          imdbRating: 4.8,
          backdropUrl: 'https://img.test/bad.jpg',
        );
        final borderlineLow = makeLiveMovie(
          title: 'Justo Debajo',
          matchedVod: _xtreamInterstellar.copyWith(rating: 5.9, imdbRating: 5.9),
          backdropUrl: 'https://img.test/low.jpg',
        );
        final decent = makeLiveMovie(
          title: 'Buena Peli',
          imdbRating: 6.4,
          posterUrl: 'https://img.test/decent.jpg',
        );
        final masterpiece = makeLiveMovie(
          title: 'Obra Maestra',
          imdbRating: 8.7,
          backdropUrl: 'https://img.test/master.jpg',
        );
        final unratedWithArt = makeLiveMovie(
          title: 'Sin Nota Con Arte',
          posterUrl: 'https://img.test/unrated.jpg',
        );
        final unratedBare = makeLiveMovie(
          title: 'Sin Nota Sin Arte',
        );

        final curated = LiveMoviesEpgService.curateLiveMovies(
          [
            badTelefilm,
            borderlineLow,
            decent,
            unratedBare,
            unratedWithArt,
            masterpiece,
          ],
          limit: 5,
        );

        expect(
          curated.map((m) => m.cleanTitle).toList(),
          ['Obra Maestra', 'Buena Peli', 'Sin Nota Con Arte'],
        );
      },
    );

    test(
      'enrichMissingArtwork preserva imdbRating devuelto por Cinemeta y lo sirve desde caché sin peticiones extra',
      () async {
        var calls = 0;
        final service = LiveMoviesEpgService(
          metadataFetcher: ({
            required MediaContentType type,
            required String title,
            int? year,
          }) async {
            calls++;
            return const EnrichedMediaMetadata(
              posterUrl: 'https://cinemeta.test/p.jpg',
              backdropUrl: 'https://cinemeta.test/b.jpg',
              imdbRating: 7.9,
            );
          },
        );

        final raw = makeLiveMovie(title: 'Arrival');
        final first = await service.enrichMissingArtwork([raw]);
        expect(calls, 1);
        expect(first.single.imdbRating, 7.9);
        expect(first.single.effectiveRating, 7.9);
        expect(first.single.backdropUrl, 'https://cinemeta.test/b.jpg');

        final second = await service.enrichMissingArtwork([raw]);
        expect(calls, 1);
        expect(second.single.imdbRating, 7.9);
        expect(second.single.effectiveRating, 7.9);
      },
    );

    test(
      'selectHomeHeroSlides filtra < 6.5 del Hero, prioriza nota desc y aplica fallback seguro',
      () {
        final lowLive = makeLiveMovie(
          title: 'Telefilm 5.2',
          imdbRating: 5.2,
          backdropUrl: 'https://img.test/52.jpg',
        );
        final midLive = makeLiveMovie(
          title: 'Aceptable 6.2',
          imdbRating: 6.2,
          backdropUrl: 'https://img.test/62.jpg',
        );
        final greatLive = makeLiveMovie(
          title: 'Clásico 8.4',
          imdbRating: 8.4,
          backdropUrl: 'https://img.test/84.jpg',
        );
        final goodLive = makeLiveMovie(
          title: 'Notable 7.1',
          imdbRating: 7.1,
          backdropUrl: 'https://img.test/71.jpg',
        );
        final unratedNoVod = makeLiveMovie(
          title: 'Sin Nota Sin Xtream',
          backdropUrl: 'https://img.test/unrated.jpg',
        );

        final lowTopMovie = _xtreamInterstellar.copyWith(
          id: 970,
          cleanTitle: 'Mala Top',
          rating: 5.1,
          imdbRating: 5.1,
        );
        final highTopMovie = _xtreamInterstellar.copyWith(
          id: 971,
          cleanTitle: 'Gran Top',
          rating: 8.6,
          imdbRating: 8.6,
        );

        // Con buenas opciones, descarta < 6.5 (tanto 5.2 como 6.2) y ordena 8.4 > 7.1.
        final slides = selectHomeHeroSlides(
          sportsEvents: const [],
          liveMovies: [lowLive, midLive, goodLive, greatLive],
          continueWatching: const [],
          topMovies: [lowTopMovie, highTopMovie],
          maxSlides: 4,
        );
        final liveTitles = slides
            .whereType<LiveTvMovieHeroItem>()
            .map((s) => s.movie.cleanTitle)
            .toList();
        expect(liveTitles, ['Clásico 8.4', 'Notable 7.1']);

        final vodTitles = slides
            .whereType<FeaturedVodHeroItem>()
            .map((s) => s.movie.cleanTitle)
            .toList();
        expect(vodTitles, ['Gran Top']);

        // Si solo hay live < 6.5 y una live sin nota sin Xtream, cede el Hero a Gran Top.
        final cedeSlides = selectHomeHeroSlides(
          sportsEvents: const [],
          liveMovies: [lowLive, unratedNoVod],
          continueWatching: const [],
          topMovies: [highTopMovie],
          maxSlides: 3,
        );
        expect(cedeSlides, hasLength(1));
        expect(cedeSlides.single, isA<FeaturedVodHeroItem>());

        // Si el Hero quedaría completamente vacío, acepta unrated con carátula pero nunca < 6.5.
        final emptyFallback = selectHomeHeroSlides(
          sportsEvents: const [],
          liveMovies: [lowLive, unratedNoVod],
          continueWatching: const [],
          topMovies: const [],
          maxSlides: 2,
        );
        expect(emptyFallback, hasLength(1));
        expect(
          (emptyFallback.single as LiveTvMovieHeroItem).movie.cleanTitle,
          'Sin Nota Sin Xtream',
        );

        final onlyLowLive = selectHomeHeroSlides(
          sportsEvents: const [],
          liveMovies: [lowLive],
          continueWatching: const [],
          topMovies: const [],
          maxSlides: 2,
        );
        expect(onlyLowLive, isEmpty);
      },
    );
  });

  group('Bloque 1 — Arranque en Inicio y foco inicial en pestaña Inicio', () {
    test('KromaAppState inicia por defecto en AppSection.home', () {
      final state = KromaAppState();
      expect(state.activeSection, AppSection.home);
    });

    testWidgets(
      'PlayerScreen sitúa el foco inicial en Inicio (HomeTab), navega con →/← en la barra superior y baja/sube con ↓/↑ al Hero',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            recentChannels: const [_sportsChannel],
            movieHomeData: const VodHomeData(topMovies: [_xtreamInterstellar]),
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
                  SportsScheduleState(
                    lastUpdatedUtc: DateTime.now().toUtc(),
                  ),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(
                    lastUpdatedUtc: DateTime.now().toUtc(),
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(1280, 720),
                  disableAnimations: true,
                ),
                child: PlayerScreen(),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(ctrl.state.activeSection, AppSection.home);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        // → mueve a la siguiente pestaña de la barra superior (TV / LiveTab).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'LiveTab');

        // ← vuelve a la pestaña Inicio (HomeTab).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        // ↓ baja al primer elemento interactivo del contenido de Inicio (Hero).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final focusInHome = FocusManager.instance.primaryFocus;
        expect(focusInHome, isNotNull);
        expect(focusInHome?.debugLabel, isNot('HomeTab'));
        expect(
          find.ancestor(
            of: find.byWidget(focusInHome!.context!.widget),
            matching: find.byType(UnifiedHomeView),
          ),
          findsWidgets,
        );

        // ↑ desde la parte superior de UnifiedHomeView devuelve el foco a HomeTab.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'PlayerScreen aplica foco en HomeTab cuando hasPlaylists pasa de false a true en AppSection.home',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: true,
            playlists: const [],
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
                  SportsScheduleState(
                    lastUpdatedUtc: DateTime.now().toUtc(),
                  ),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(
                    lastUpdatedUtc: DateTime.now().toUtc(),
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(1280, 720),
                  disableAnimations: true,
                ),
                child: PlayerScreen(),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('HomeTab'));

        ctrl.setTestState(
          ctrl.state.copyWith(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            movieHomeData: const VodHomeData(topMovies: [_xtreamInterstellar]),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('Bloque 4 — Calidad HD en Cine en TV, Hero y Metahub', () {
    test('MediaMetadataService.upgradeMetahubImageUrl sube /small/ a /medium/ y /large/ sin alterar otras URLs', () {
      expect(
        MediaMetadataService.upgradeMetahubImageUrl(
          'https://images.metahub.space/poster/small/tt0816692/img',
        ),
        'https://images.metahub.space/poster/medium/tt0816692/img',
      );
      expect(
        MediaMetadataService.upgradeMetahubImageUrl(
          'https://images.metahub.space/background/small/tt0816692/img',
          isBackground: true,
        ),
        'https://images.metahub.space/background/large/tt0816692/img',
      );
      expect(
        MediaMetadataService.upgradeMetahubImageUrl(
          'https://images.metahub.space/poster/medium/tt0816692/img',
        ),
        'https://images.metahub.space/poster/medium/tt0816692/img',
      );
      expect(
        MediaMetadataService.upgradeMetahubImageUrl(
          'https://cdn.example.com/poster/small/1.jpg',
        ),
        'https://cdn.example.com/poster/small/1.jpg',
      );
      expect(MediaMetadataService.upgradeMetahubImageUrl(null), isNull);
    });

    testWidgets(
      'Hero y Cine en TV usan FilterQuality.medium, memCacheWidth HD sin maxWidthDiskCache restrictivo y alignment seguro para póster vertical',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.now().toUtc();
        final liveMoviePosterOnly = LiveMovieOnTv(
          channel: _cinemaChannelFhd,
          program: EpgProgram(
            epgChannelId: _cinemaChannelFhd.tvgId!,
            normalizedChannelKey: _cinemaChannelFhd.normalizedName,
            title: 'Interstellar',
            category: 'Movie',
            startUtcMs:
                now.subtract(const Duration(minutes: 25)).millisecondsSinceEpoch,
            endUtcMs:
                now.add(const Duration(minutes: 95)).millisecondsSinceEpoch,
          ),
          cleanTitle: 'Interstellar',
          posterUrl: 'https://images.metahub.space/poster/medium/tt0816692/img',
          imdbRating: 8.7,
          isLive: true,
        );

        final ctrl = _TestKromaController(
          KromaAppState(
            activeSection: AppSection.home,
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            movieHomeData: const VodHomeData(topMovies: [_xtreamInterstellar]),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(lastUpdatedUtc: now),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(
                    movies: [liveMoviePosterOnly],
                    lastUpdatedUtc: now,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(1280, 720),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: UnifiedHomeView(
                    isMobile: false,
                    autoLoad: false,
                    onPlayChannel: _noopChannel,
                    onSearchChannel: _noopString,
                    onSelectMovie: _noopMovie,
                    onSelectSeries: _noopSeries,
                    onResumeVod: _noopMovie,
                    onSeeAllSports: _noopVoid,
                    onSeeAllTv: _noopVoid,
                    onSeeAllMovies: _noopVoid,
                    onSeeAllSeries: _noopVoid,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Hero backdrop image
        final heroImgs = tester
            .widgetList<CachedNetworkImage>(
              find.descendant(
                of: find.byKey(const Key('unified_home_hero')),
                matching: find.byType(CachedNetworkImage),
              ),
            )
            .toList();
        expect(heroImgs, isNotEmpty);
        final heroBackdrop = heroImgs.first;
        expect(heroBackdrop.memCacheWidth, inInclusiveRange(960, 1920));
        expect(heroBackdrop.maxWidthDiskCache, isNull);
        expect(heroBackdrop.filterQuality, FilterQuality.medium);

        // Scroll to Cine en TV card and verify its CachedNetworkImage
        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -320),
        );
        await tester.pump();

        final liveMovieImg = tester
            .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
            .where((w) => w.imageUrl == liveMoviePosterOnly.posterUrl)
            .last;
        expect(liveMovieImg.memCacheWidth, inInclusiveRange(400, 640));
        expect(liveMovieImg.maxWidthDiskCache, isNull);
        expect(liveMovieImg.filterQuality, FilterQuality.medium);
        expect(liveMovieImg.alignment, const Alignment(0, -0.2));
      },
    );
  });

  group('Deportes en Inicio — marcador único sin duplicar en el título', () {
    testWidgets(
      '_HomeSportRailCard y _buildSportHero muestran el marcador exactamente una vez y nunca repetido en el título',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now().toUtc();
        // Primer partido (Champions, inicio anterior) ocupa el Hero; el segundo
        // (LaLiga 2 - 1) queda solo en el carril _HomeSportRailCard.
        final heroSport = SportEvent(
          id: 'hero-sport-ucl',
          sport: SportKind.football,
          source: SportEventSource.hybrid,
          competition: 'Champions League',
          title: 'Bayern Munich - PSG',
          homeTeam: 'Bayern Munich',
          awayTeam: 'PSG',
          homeScore: '3',
          awayScore: '0',
          statusDetail: "55'",
          startTimeUtc: now.subtract(const Duration(minutes: 75)),
          status: SportEventStatus.live,
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'dazn1',
              displayName: 'DAZN 1',
              primaryChannel: _sportsChannel,
              variants: [_sportsChannel],
              isDirectEpgMatch: true,
            ),
          ],
          searchQuery: 'Bayern Munich',
        );
        final railMatch = SportEvent(
          id: 'rail-clasico',
          sport: SportKind.football,
          source: SportEventSource.hybrid,
          competition: 'LaLiga',
          title: 'Real Madrid - FC Barcelona',
          homeTeam: 'Real Madrid',
          awayTeam: 'FC Barcelona',
          homeScore: '2',
          awayScore: '1',
          statusDetail: "67'",
          startTimeUtc: now.subtract(const Duration(minutes: 40)),
          status: SportEventStatus.live,
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'daznlaliga',
              displayName: 'DAZN LaLiga',
              primaryChannel: _sportsChannel,
              variants: [_sportsChannel],
              isDirectEpgMatch: true,
            ),
          ],
          searchQuery: 'Real Madrid',
        );

        final ctrl = _TestKromaController(
          KromaAppState(
            activeSection: AppSection.home,
            isLoadingData: false,
            playlists: const [_samplePlaylist],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(events: [heroSport, railMatch]),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(const HomeLiveMoviesState()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(1280, 900),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: UnifiedHomeView(
                    isMobile: false,
                    autoLoad: false,
                    onPlayChannel: _noopChannel,
                    onSearchChannel: _noopString,
                    onSelectMovie: _noopMovie,
                    onSelectSeries: _noopSeries,
                    onResumeVod: _noopMovie,
                    onSeeAllSports: _noopVoid,
                    onSeeAllTv: _noopVoid,
                    onSeeAllMovies: _noopVoid,
                    onSeeAllSeries: _noopVoid,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Hero: marcador 3 - 0 una sola vez y título sin marcador.
        final heroFinder = find.byKey(const Key('unified_home_hero'));
        expect(
          find.descendant(
            of: heroFinder,
            matching: find.text('Bayern Munich vs PSG'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: heroFinder, matching: find.text('3 - 0')),
          findsOneWidget,
        );
        expect(find.text('Bayern Munich 3 - 0 PSG'), findsNothing);

        // Desplazamos al carril de Deportes y verificamos _HomeSportRailCard.
        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -320),
        );
        await tester.pump();

        expect(find.text('Real Madrid vs FC Barcelona'), findsOneWidget);
        expect(find.text('Real Madrid 2 - 1 FC Barcelona'), findsNothing);
        expect(find.text('2 - 1'), findsOneWidget);
      },
    );
  });

  group('Inicio rediseñado — Últimas novedades, carteles cine y deportes DAZN', () {
    testWidgets(
      'renderiza Hero enriquecido (contador, nota unificada, sinopsis), Deportes con badge de canal, Últimas novedades y Top Películas/Series con VodPosterCard + RankedPosterCard',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now().toUtc();
        final upcomingMatch = SportEvent(
          id: 'home-redesign-sport-1',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'LaLiga',
          title: 'Atlético de Madrid vs Sevilla',
          homeTeam: 'Atlético de Madrid',
          awayTeam: 'Sevilla',
          homeColorHex: 'CB3524',
          awayColorHex: 'D4AF37',
          startTimeUtc: now.add(const Duration(hours: 2)),
          status: SportEventStatus.upcoming,
          searchQuery: 'atletico sevilla',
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

        final ratedMovie = _xtreamInterstellar.copyWith(
          rating: 8.7,
          imdbRating: 8.7,
          plot: 'Un equipo de exploradores viaja a través de un agujero de gusano.',
        );
        final latestMovie = _xtreamInterstellar.copyWith(
          id: 980,
          title: 'Dune: Parte Dos (2024) 4K',
          cleanTitle: 'Dune: Parte Dos',
          normalizedTitle: 'dunepartedos',
          year: 2024,
          rating: 8.5,
          imdbRating: 8.5,
        );
        const latestSeries = SeriesSummary(
          playlistId: 1,
          seriesName: 'The Bear',
          normalizedTitle: 'thebear',
          groupName: 'Series',
          platform: 'Disney+',
          canonicalGenre: 'Drama',
          year: 2024,
          rating: 8.6,
          imdbRating: 8.6,
          seasonCount: 3,
          episodeCount: 28,
          posterUrl: 'https://images.example.com/thebear.jpg',
        );

        VodItem? openedMovie;
        SeriesSummary? openedSeries;

        final ctrl = _TestKromaController(
          KromaAppState(
            activeSection: AppSection.home,
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            movieHomeData: VodHomeData(
              continueWatching: [
                _continueMovie.copyWith(
                  rating: 8.4,
                  plot: 'Sinopsis de prueba para continuar viendo.',
                ),
              ],
              latestQualityMovies: [latestMovie],
              topMovies: [ratedMovie],
            ),
            seriesHomeData: const VodHomeData(
              latestQualitySeries: [latestSeries],
              topSeries: [_sampleSeries],
            ),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(events: [upcomingMatch]),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(const HomeLiveMoviesState()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(1280, 900),
                  disableAnimations: true,
                ),
                child: Scaffold(
                  body: UnifiedHomeView(
                    isMobile: false,
                    autoLoad: false,
                    onPlayChannel: _noopChannel,
                    onSearchChannel: _noopString,
                    onSelectMovie: (m) => openedMovie = m,
                    onSelectSeries: (s) => openedSeries = s,
                    onResumeVod: _noopMovie,
                    onSeeAllSports: _noopVoid,
                    onSeeAllTv: _noopVoid,
                    onSeeAllMovies: _noopVoid,
                    onSeeAllSeries: _noopVoid,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Hero omite Continuar viendo y muestra contador 1/2, nota unificada y sinopsis de la película destacada.
        final heroFinder = find.byKey(const Key('unified_home_hero'));
        expect(
          find.descendant(of: heroFinder, matching: find.text('1/2')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: heroFinder, matching: find.text('8.7')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: heroFinder,
            matching: find.text(
              'Un equipo de exploradores viaja a través de un agujero de gusano.',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: heroFinder,
            matching: find.text('Sinopsis de prueba para continuar viendo.'),
          ),
          findsNothing,
        );

        // Deportes usa DiagonalMatchupArtwork con badge de canal y caption limpio.
        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -450),
        );
        await tester.pump();
        final matchupArt = tester.widget<DiagonalMatchupArtwork>(
          find.byType(DiagonalMatchupArtwork),
        );
        expect(matchupArt.showChannelBadge, isTrue);
        expect(find.text('Atlético de Madrid vs Sevilla'), findsOneWidget);

        // Inicio omite "Últimas novedades" y renderiza Películas/Series en Xtream con RankedPosterCard.
        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -650),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('home_latest_quality_section')),
          findsNothing,
        );
        expect(find.text('Últimas novedades'), findsNothing);

        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -650),
        );
        await tester.pump();
        expect(find.byType(RankedPosterCard), findsWidgets);

        // Pulsar en un poster del Top de Inicio abre la ficha correspondiente.
        await tester.ensureVisible(find.byType(RankedPosterCard).first);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byType(RankedPosterCard).first,
          warnIfMissed: false,
        );
        await tester.pump();
        expect(openedMovie != null || openedSeries != null, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

void _noopChannel(Channel _) {}
void _noopString(String _) {}
void _noopMovie(VodItem _) {}
void _noopSeries(SeriesSummary _) {}
void _noopVoid() {}
