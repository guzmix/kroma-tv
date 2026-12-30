import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/sport_news_item.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/unified_home_view.dart';
import 'package:kroma_tv/features/mobile/mobile_home_tab.dart';
import 'package:kroma_tv/features/mobile/mobile_theme.dart';
import 'package:kroma_tv/features/player_screen/player_screen.dart';
import 'package:kroma_tv/features/player_screen/widgets/top_header_bar.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/widgets/sports_news_hero_banner.dart';
import 'package:kroma_tv/features/vod/widgets/vod_catalog_view.dart';
import 'package:kroma_tv/features/vod/widgets/vod_nuvio_shelves.dart';
import 'package:kroma_tv/features/vod/widgets/vod_poster_card.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _StubPlatformPlayer extends PlatformPlayer {
  _StubPlatformPlayer()
      : super(
          configuration: const PlayerConfiguration(
            title: 'IntegratedHeroTopBarTest',
          ),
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
  int refreshEpgCalls = 0;

  _TestKromaController(this.initial);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _StubPlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initial;
  }

  @override
  Future<void> refreshAllEpg({bool silent = false}) async {
    refreshEpgCalls++;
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
  final SportsNewsState initial;
  _StaticSportsNewsNotifier(this.initial);

  @override
  SportsNewsState build() => initial;

  @override
  Future<void> ensureLoaded() async {}

  @override
  Future<void> refresh({bool force = true}) async {}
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

const _samplePlaylist = PlaylistSource(
  id: 1,
  name: 'Lista Principal',
  type: PlaylistType.m3uUrl,
  urlOrPath: 'https://iptv.example.com/list.m3u',
);

const _sampleMovie = VodItem(
  id: 901,
  playlistId: 1,
  contentType: MediaContentType.movie,
  title: 'Dune: Part Two (2024)',
  cleanTitle: 'Dune: Part Two',
  normalizedTitle: 'duneparttwo',
  groupName: 'Cine',
  streamUrl: 'https://iptv.example.com/vod/901.mp4',
  year: 2024,
  rating: 8.6,
  metadataFetched: true,
);

const _sampleMovieTwo = VodItem(
  id: 902,
  playlistId: 1,
  contentType: MediaContentType.movie,
  title: 'Interstellar (2014)',
  cleanTitle: 'Interstellar',
  normalizedTitle: 'interstellar',
  groupName: 'Cine',
  streamUrl: 'https://iptv.example.com/vod/902.mp4',
  year: 2014,
  rating: 8.7,
  metadataFetched: true,
);

const _sampleSeries = SeriesSummary(
  playlistId: 1,
  seriesName: 'Severance',
  normalizedTitle: 'severance',
  groupName: 'Drama',
  canonicalGenre: 'Drama',
  platform: 'Apple TV+',
  year: 2022,
  rating: 8.8,
  seasonCount: 2,
  episodeCount: 19,
  metadataFetched: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TopHeaderBar integrado sobre Hero (escritorio y Android TV)', () {
    testWidgets(
      'en overlayOnHero=true muestra scrim degradado sin borde rígido, transiciona con scrollProgress, usa cápsula activa y mantiene foco D-pad',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final scrollProgress = ValueNotifier<double>(0.0);
        final homeTabFocus = FocusNode(debugLabel: 'TestHomeTab');
        final liveTabFocus = FocusNode(debugLabel: 'TestLiveTab');
        addTearDown(scrollProgress.dispose);
        addTearDown(homeTabFocus.dispose);
        addTearDown(liveTabFocus.dispose);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activeSection: AppSection.home,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              warpVpnProvider.overrideWith(() => _TestWarpController()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: AppColors.surfaceElevated),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: TopHeaderBar(
                        homeTabFocusNode: homeTabFocus,
                        liveTabFocusNode: liveTabFocus,
                        overlayOnHero: true,
                        scrollProgress: scrollProgress,
                        onOpenPlaylists: () {},
                        onOpenSearch: () {},
                        onOpenShortcuts: () {},
                        isOsFullscreen: false,
                        onToggleOsFullscreen: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // En reposo (scrollProgress == 0): superficie overlay 56px + scrim degradado 74px sin barra sólida.
        final overlaySurface = find.byKey(
          const Key('top_header_overlay_surface'),
        );
        final scrimFinder = find.byKey(const Key('top_header_overlay_scrim'));
        expect(overlaySurface, findsOneWidget);
        expect(tester.getSize(overlaySurface).height, 56.0);
        expect(scrimFinder, findsOneWidget);
        expect(tester.getSize(scrimFinder).height, 74.0);
        expect(
          find.byKey(const Key('top_header_solid_surface')),
          findsNothing,
        );
        expect(find.byKey(const Key('top_header_scrolled_bar')), findsNothing);

        final scrimBox = tester.widget<DecoratedBox>(scrimFinder);
        final scrimDec = scrimBox.decoration as BoxDecoration;
        expect(scrimDec.gradient, isA<LinearGradient>());
        expect(scrimDec.border, isNull);

        // Pestaña activa ("Inicio") usa cápsula translúcida estilo Prime Video.
        final activeTabContainer = tester.widget<AnimatedContainer>(
          find
              .ancestor(
                of: find.text('Inicio'),
                matching: find.byType(AnimatedContainer),
              )
              .first,
        );
        final activeTabDec = activeTabContainer.decoration! as BoxDecoration;
        expect(activeTabDec.borderRadius, BorderRadius.circular(10));
        expect(activeTabDec.color, AppColors.ink.withValues(alpha: 0.16));

        // Al enfocar con D-pad / teclado conserva alto contraste focusRing.
        homeTabFocus.requestFocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(homeTabFocus.hasFocus, isTrue);
        final focusedTabContainer = tester.widget<AnimatedContainer>(
          find
              .ancestor(
                of: find.text('Inicio'),
                matching: find.byType(AnimatedContainer),
              )
              .first,
        );
        final focusedDec = focusedTabContainer.decoration! as BoxDecoration;
        expect(focusedDec.color, AppColors.surfaceLift);
        expect(
          focusedDec.border,
          Border.all(color: AppColors.focusRing, width: 1.5),
        );

        // Flecha derecha desde Inicio mueve el foco a TV sin romperse.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(liveTabFocus.hasFocus, isTrue);

        // Al hacer scroll (scrollProgress -> 1.0), aparece el fondo oscuro 0.94 con hairline inferior.
        scrollProgress.value = 1.0;
        await tester.pump();
        final scrolledBar = find.byKey(const Key('top_header_scrolled_bar'));
        expect(scrolledBar, findsOneWidget);
        expect(scrimFinder, findsNothing);
        final scrolledDec =
            tester.widget<DecoratedBox>(scrolledBar).decoration
                as BoxDecoration;
        expect(scrolledDec.color, AppColors.canvas.withValues(alpha: 0.94));
        expect(scrolledDec.border, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'en overlayOnHero=false conserva el aspecto sólido clásico con borde inferior hairline',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activeSection: AppSection.live,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              warpVpnProvider.overrideWith(() => _TestWarpController()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: TopHeaderBar(
                  overlayOnHero: false,
                  onOpenPlaylists: () {},
                  onOpenSearch: () {},
                  onOpenShortcuts: () {},
                  isOsFullscreen: false,
                  onToggleOsFullscreen: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final solidFinder = find.byKey(const Key('top_header_solid_surface'));
        expect(solidFinder, findsOneWidget);
        expect(
          find.byKey(const Key('top_header_overlay_surface')),
          findsNothing,
        );
        expect(find.byKey(const Key('top_header_overlay_scrim')), findsNothing);

        final solidContainer = tester.widget<Container>(solidFinder);
        final dec = solidContainer.decoration! as BoxDecoration;
        expect(dec.color, AppColors.canvas);
        expect(
          dec.border,
          const Border(bottom: BorderSide(color: AppColors.hairline)),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('VodHeroBanner y MobileHomeTab integrados', () {
    testWidgets(
      'VodHeroBanner desplaza acciones superiores según topOverlayInset y reserva espacio si no hay héroes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctaFocus = FocusNode(debugLabel: 'VodHeroCtaTest');
        addTearDown(ctaFocus.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VodHeroBanner(
                isSeries: false,
                topOverlayInset: 56.0,
                primaryCtaFocusNode: ctaFocus,
                heroMovies: const [_sampleMovie],
                heroSeries: const [],
                onOpenMovieDetail: (_) {},
                onOpenSeriesDetail: (_) {},
                onPlayMovie: (_) {},
                onToggleMovieFav: (_) {},
                onToggleSeriesFav: (_) {},
                onEnrichMovie: (_) {},
                onEnrichSeries: (_) {},
                onOpenExplorerAll: () {},
                onOpenFavorites: () {},
              ),
            ),
          ),
        );
        await tester.pump();

        // Favoritos / Explorar catálogo quedan claramente por debajo de los 56px de TopHeaderBar.
        final favRect = tester.getRect(find.text('Favoritos'));
        final explorerRect = tester.getRect(find.text('Explorar catálogo'));
        expect(favRect.top, greaterThanOrEqualTo(56.0));
        expect(explorerRect.top, greaterThanOrEqualTo(56.0));

        // Sin héroes disponibles, reserva la altura topOverlayInset para no tapar la primera fila.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VodHeroBanner(
                isSeries: false,
                topOverlayInset: 56.0,
                primaryCtaFocusNode: ctaFocus,
                heroMovies: const [],
                heroSeries: const [],
                onOpenMovieDetail: (_) {},
                onOpenSeriesDetail: (_) {},
                onPlayMovie: (_) {},
                onToggleMovieFav: (_) {},
                onToggleSeriesFav: (_) {},
                onEnrichMovie: (_) {},
                onEnrichSeries: (_) {},
                onOpenExplorerAll: () {},
                onOpenFavorites: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.getSize(find.byType(VodHeroBanner)).height, 56.0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MobileHomeTab integra _HomeTopBar sobre UnifiedHomeView en Stack (y==0), respeta statusBar y transiciona al hacer scroll',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        const liveChannel = Channel(
          id: 77,
          playlistId: 1,
          channelNumber: 7,
          name: 'DAZN LaLiga HD',
          normalizedName: 'daznlaligahd',
          streamUrl: 'https://iptv.example.com/live/77.ts',
          groupName: 'Deportes',
        );
        final liveEvent = SportEvent(
          id: 'evt-live-1',
          sport: SportKind.football,
          competition: 'LaLiga',
          title: 'Real Madrid vs Barcelona',
          homeTeam: 'Real Madrid',
          awayTeam: 'Barcelona',
          homeScore: '2',
          awayScore: '1',
          startTimeUtc: nowUtc.subtract(const Duration(minutes: 40)),
          status: SportEventStatus.live,
          statusDetail: "62'",
          source: SportEventSource.espn,
          searchQuery: 'real madrid barcelona',
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'daznlaligahd',
              displayName: 'DAZN LaLiga HD',
              primaryChannel: liveChannel,
              variants: [liveChannel],
            ),
          ],
        );

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            movieHomeData: const VodHomeData(topMovies: [_sampleMovie]),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(
                () => _StaticSportsNotifier(
                  SportsScheduleState(
                    events: [liveEvent],
                    lastUpdatedUtc: nowUtc,
                  ),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
                ),
              ),
            ],
            child: MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(390, 844),
                  padding: EdgeInsets.only(top: 28),
                  viewPadding: EdgeInsets.only(top: 28),
                ),
                child: Scaffold(
                  backgroundColor: MobileColors.canvas,
                  body: MobileHomeTab(
                    autoLoad: false,
                    onOpenSearch: () {},
                    onOpenAccount: () {},
                    onOpenSettings: () {},
                    onSelectMovie: (_) {},
                    onSelectSeries: (_) {},
                    onSelectRecentChannel: (_) {},
                    onResumeVod: (_) {},
                    onSeeAllMovies: () {},
                    onSeeAllSeries: () {},
                    onSeeAllTv: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final homeViewRect = tester.getRect(find.byType(UnifiedHomeView));
        final topBarRect = tester.getRect(
          find.byKey(const Key('mobile_home_top_bar')),
        );
        final heroRect = tester.getRect(
          find.byKey(const Key('unified_home_hero')),
        );
        final liveBadgeRect = tester.getRect(
          find.textContaining('DEPORTE EN DIRECTO'),
        );

        // UnifiedHomeView y el Hero suben hasta y == 0 detrás de _HomeTopBar.
        expect(homeViewRect.top, 0.0);
        expect(heroRect.top, 0.0);
        expect(topBarRect.top, 0.0);
        // Altura de _HomeTopBar = 28 (statusBar) + 52 = 80px.
        expect(topBarRect.height, 80.0);
        // El badge superior del Hero queda limpio debajo de _HomeTopBar.
        expect(liveBadgeRect.top, greaterThanOrEqualTo(topBarRect.bottom));
        expect(
          find.byKey(const Key('mobile_home_top_bar_scrim')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile_home_top_bar_scrolled')),
          findsNothing,
        );

        // Al hacer scroll vertical, el scrim transiciona al fondo sólido translúcido.
        await tester.drag(
          find.byKey(const Key('unified_home_scroll')),
          const Offset(0, -140),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('mobile_home_top_bar_scrolled')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Navegación teclado/D-Pad: Inicio, TopHeaderBar, Películas, Deportes y VOD', () {
    testWidgets(
      '1) Inicio: bajar desde TopHeaderBar muestra anillo exterior en Hero CTA y la rotación del carrusel no destruye el foco',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        const liveChannel = Channel(
          id: 88,
          playlistId: 1,
          channelNumber: 1,
          name: 'DAZN LaLiga HD',
          normalizedName: 'daznlaligahd',
          streamUrl: 'https://iptv.example.com/live/88.ts',
          groupName: 'Deportes',
        );
        final liveEvent = SportEvent(
          id: 'evt-home-hero-1',
          sport: SportKind.football,
          competition: 'LaLiga',
          title: 'Real Madrid vs Barcelona',
          homeTeam: 'Real Madrid',
          awayTeam: 'Barcelona',
          startTimeUtc: nowUtc.subtract(const Duration(minutes: 25)),
          status: SportEventStatus.live,
          statusDetail: "25'",
          source: SportEventSource.espn,
          searchQuery: 'real madrid barcelona',
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'daznlaligahd',
              displayName: 'DAZN LaLiga HD',
              primaryChannel: liveChannel,
              variants: [liveChannel],
            ),
          ],
        );

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activeSection: AppSection.home,
            movieHomeData: const VodHomeData(
              heroMovies: [_sampleMovie],
              topMovies: [_sampleMovie],
            ),
            seriesHomeData: const VodHomeData(
              heroSeries: [_sampleSeries],
              topSeries: [_sampleSeries],
            ),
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
                    events: [liveEvent],
                    lastUpdatedUtc: nowUtc,
                  ),
                ),
              ),
              sportsNewsProvider.overrideWith(
                () => _StaticSportsNewsNotifier(
                  SportsNewsState(lastUpdatedUtc: nowUtc),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        // Bajar desde TopHeaderBar enfoca el CTA principal del primer slide del Hero.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'HomeHeroPrimaryCta_0',
        );
        expect(find.text('1/3'), findsOneWidget);

        // El CTA principal enfocado muestra anillo exterior contrastado focusRing.
        final heroCtaFinder = find.byKey(
          const Key('unified_home_hero_primary_cta'),
        );
        expect(heroCtaFinder, findsOneWidget);
        final outerRing = tester
            .widgetList<AnimatedContainer>(
              find.descendant(
                of: heroCtaFinder,
                matching: find.byType(AnimatedContainer),
              ),
            )
            .first;
        final outerDec = outerRing.decoration! as BoxDecoration;
        expect(
          outerDec.border,
          Border.all(color: AppColors.focusRing, width: 2.2),
        );

        // Tras pasar los 7.5s del auto-rotado, el carrusel permanece pausado mientras tiene foco.
        await tester.pump(const Duration(seconds: 9));
        expect(find.text('1/3'), findsOneWidget);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'HomeHeroPrimaryCta_0',
        );

        // Rotación manual (ArrowRight) cambia al slide 2 y transfiere el foco al CTA del nuevo slide.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();

        expect(find.text('2/3'), findsOneWidget);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'HomeHeroPrimaryCta_1',
        );

        // ArrowUp desde el nuevo slide devuelve el foco a HomeTab (Inicio).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '2) TopHeaderBar recorre derecha-a-izquierda desde Mi Lista IPTV y Ajustes hasta Inicio sin perder foco ni atajo 3',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activeSection: AppSection.movies,
            moviesTotalCount: 2,
            visibleMovies: const [_sampleMovie, _sampleMovieTwo],
            movieHomeData: const VodHomeData(
              heroMovies: [_sampleMovie],
              topMovies: [_sampleMovie, _sampleMovieTwo],
            ),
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
                  SportsScheduleState(lastUpdatedUtc: nowUtc),
                ),
              ),
              sportsNewsProvider.overrideWith(
                () => _StaticSportsNewsNotifier(
                  SportsNewsState(lastUpdatedUtc: nowUtc),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Enfocar directamente "Lista Principal" (selector Mi Lista IPTV).
        final playlistText = find.text('Lista Principal');
        expect(playlistText, findsOneWidget);
        final playlistFocusNode = Focus.of(tester.element(playlistText));
        playlistFocusNode.requestFocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(playlistFocusNode.hasFocus, isTrue);

        // Recorrer hacia la izquierda desde Mi Lista IPTV hasta Inicio sin perder foco en ningún paso.
        final visitedLeftLabels = <String?>[];
        for (var step = 0; step < 8; step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pump();
          final primary = FocusManager.instance.primaryFocus;
          expect(primary, isNotNull);
          expect(
            find.ancestor(
              of: find.byWidget(primary!.context!.widget),
              matching: find.byType(TopHeaderBar),
            ),
            findsOneWidget,
          );
          visitedLeftLabels.add(primary.debugLabel);
          if (primary.debugLabel == 'HomeTab') break;
        }
        expect(visitedLeftLabels, containsAllInOrder([
          'SeriesTab',
          'MoviesTab',
          'SportsTab',
          'LiveTab',
          'HomeTab',
        ]));
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        // Recorrer de extremo a extremo hacia la derecha hasta Ajustes y volver hasta Inicio.
        final settingsNode = Focus.of(
          tester.element(find.byIcon(Icons.settings_outlined)),
        );
        var reachedSettings = false;
        for (var step = 0; step < 16; step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          final primary = FocusManager.instance.primaryFocus;
          expect(primary, isNotNull);
          if (primary == settingsNode) {
            reachedSettings = true;
            break;
          }
        }
        expect(reachedSettings, isTrue);

        for (var step = 0; step < 16; step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pump();
          if (FocusManager.instance.primaryFocus?.debugLabel == 'HomeTab') {
            break;
          }
        }
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        // Atajo '3' sigue respondiendo y abre Deportes.
        await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
        await tester.pump();
        await tester.pump();
        expect(ctrl.state.activeSection, AppSection.sports);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '3) Subir desde Películas y Series (Hero, Favoritos y Explorar catálogo) aterriza en la pestaña activa',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();

        for (final entry in const [
          (AppSection.movies, 'MoviesTab'),
          (AppSection.series, 'SeriesTab'),
        ]) {
          final ctrl = _TestKromaController(
            KromaAppState(
              isLoadingData: false,
              playlists: const [_samplePlaylist],
              activeSection: entry.$1,
              moviesTotalCount: 1,
              seriesTotalCount: 1,
              visibleMovies: const [_sampleMovie],
              visibleSeries: const [_sampleSeries],
              movieHomeData: const VodHomeData(
                heroMovies: [_sampleMovie],
                topMovies: [_sampleMovie],
              ),
              seriesHomeData: const VodHomeData(
                heroSeries: [_sampleSeries],
                topSeries: [_sampleSeries],
              ),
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
                    SportsScheduleState(lastUpdatedUtc: nowUtc),
                  ),
                ),
                sportsNewsProvider.overrideWith(
                  () => _StaticSportsNewsNotifier(
                    SportsNewsState(lastUpdatedUtc: nowUtc),
                  ),
                ),
                homeLiveMoviesProvider.overrideWith(
                  () => _StaticLiveMoviesNotifier(
                    HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
                  ),
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.dark(),
                home: const PlayerScreen(),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          // Enfocar Hero CTA -> Arriba va a Favoritos -> Arriba va a la pestaña activa (NO a Mi Lista IPTV).
          final heroCtaNode = Focus.of(
            tester.element(
              find.text(
                entry.$1 == AppSection.movies ? 'Reproducir' : 'Ver episodios',
              ),
            ),
          );
          heroCtaNode.requestFocus();
          await tester.pump();
          expect(heroCtaNode.hasFocus, isTrue);

          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'VodHeroTopFav',
          );

          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, entry.$2);

          // Desde Explorar catálogo, Arriba también aterriza en la pestaña activa.
          final explorerNode = Focus.of(
            tester.element(find.text('Explorar catálogo')),
          );
          explorerNode.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, entry.$2);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '4) Deportes: entrar desde TopHeaderBar o atajo 3 navega con Abajo/Derecha/Arriba entre TopHeaderBar, banner, filtros y tarjetas',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        const liveChannel = Channel(
          id: 91,
          playlistId: 1,
          channelNumber: 5,
          name: 'Movistar Liga de Campeones',
          normalizedName: 'movistarligadecampeones',
          streamUrl: 'https://iptv.example.com/live/91.ts',
          groupName: 'Deportes',
        );
        final match1 = SportEvent(
          id: 'evt-sports-1',
          sport: SportKind.football,
          competition: 'Champions League',
          title: 'Arsenal vs Bayern',
          homeTeam: 'Arsenal',
          awayTeam: 'Bayern',
          startTimeUtc: nowUtc.subtract(const Duration(minutes: 15)),
          status: SportEventStatus.live,
          statusDetail: "15'",
          source: SportEventSource.espn,
          searchQuery: 'arsenal bayern',
          matchedChannels: const [
            SportChannelGroup(
              normalizedKey: 'movistarligadecampeones',
              displayName: 'Movistar Liga de Campeones',
              primaryChannel: liveChannel,
              variants: [liveChannel],
            ),
          ],
        );
        final match2 = SportEvent(
          id: 'evt-sports-2',
          sport: SportKind.basketball,
          competition: 'NBA',
          title: 'Lakers vs Celtics',
          homeTeam: 'Lakers',
          awayTeam: 'Celtics',
          startTimeUtc: nowUtc.add(const Duration(hours: 2)),
          status: SportEventStatus.upcoming,
          source: SportEventSource.espn,
          searchQuery: 'lakers celtics',
        );
        final newsItems = [
          SportNewsItem(
            id: 'news-1',
            headline: 'Noche europea en la Champions',
            imageUrl: 'https://img.example.com/news1.jpg',
            sport: SportKind.football,
            categoryLabel: 'Fútbol',
            publishedAtUtc: nowUtc,
          ),
          SportNewsItem(
            id: 'news-2',
            headline: 'Clásico NBA en el Garden',
            imageUrl: 'https://img.example.com/news2.jpg',
            sport: SportKind.basketball,
            categoryLabel: 'Baloncesto',
            publishedAtUtc: nowUtc,
          ),
        ];

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activeSection: AppSection.movies,
            moviesTotalCount: 1,
            movieHomeData: const VodHomeData(
              heroMovies: [_sampleMovie],
              topMovies: [_sampleMovie],
            ),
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
                    events: [match1, match2],
                    lastUpdatedUtc: nowUtc,
                  ),
                ),
              ),
              sportsNewsProvider.overrideWith(
                () => _StaticSportsNewsNotifier(
                  SportsNewsState(items: newsItems, lastUpdatedUtc: nowUtc),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Desde Películas (overlayTopBar=true), cambiar a Deportes (overlayTopBar=false) vía pestaña Deportes + Enter.
        final sportsTab = Focus.of(tester.element(find.text('Deportes')));
        sportsTab.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();

        expect(ctrl.state.activeSection, AppSection.sports);
        // TopHeaderBar NO se desmonta al cambiar overlayTopBar: SportsTab mantiene el foco.
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'SportsTab');

        // Abajo aterriza en SportsNewsHeroBanner con borde focusRing visible.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'SportsNewsHero',
        );
        expect(find.byType(SportsNewsHeroBanner), findsOneWidget);
        final bannerFrame = tester.widget<AnimatedContainer>(
          find.byKey(const Key('sports_news_hero_banner_frame')),
        );
        final bannerFg = bannerFrame.foregroundDecoration! as BoxDecoration;
        expect(
          bannerFg.border,
          Border.all(color: AppColors.focusRing, width: 2.5),
        );

        // Derecha en el banner avanza a la segunda noticia conservando el foco.
        expect(find.text('Noche europea en la Champions'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Clásico NBA en el Garden'), findsOneWidget);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'SportsNewsHero',
        );

        // Abajo entra en el primer filtro ("Todos") con anillo exterior visible.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'SportsFirstFilter',
        );

        // Derecha mueve al siguiente filtro ("En directo").
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(
          Focus.of(tester.element(find.text('En directo'))).hasFocus,
          isTrue,
        );

        // Abajo desde la barra de filtros aterriza en la primera tarjeta de evento.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'SportsFirstEvent',
        );

        // Arriba vuelve a filtros -> Arriba al banner -> Arriba a SportsTab en TopHeaderBar.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'SportsFirstFilter',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'SportsNewsHero',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'SportsTab');

        // Atajo '3' desde otro tab entra en Deportes y enfoca directamente el contenido.
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.pump();
        await tester.pump();
        expect(ctrl.state.activeSection, AppSection.home);

        await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
        await tester.pump();
        await tester.pump();
        expect(ctrl.state.activeSection, AppSection.sports);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'SportsNewsHero',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '5) VOD: VodPosterCard expandida colapsa inmediatamente al perder foco hacia Top 25 y Top 25 reserva margen inferior',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final latestHandle = NuvioShelfFocusHandle();
        final top25Handle = NuvioShelfFocusHandle();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: NuvioHorizontalShelf(
                      title: 'Últimas novedades',
                      height: 294,
                      focusHandle: latestHandle,
                      onMoveDown: top25Handle.focusLeftmost,
                      itemCount: 2,
                      itemBuilder: (_, idx) => VodPosterCard(
                        key: Key('latest_poster_$idx'),
                        title: idx == 0 ? 'Dune: Part Two' : 'Interstellar',
                        posterUrl: null,
                        backdropUrl: null,
                        plot: 'Sinopsis de prueba para expansión.',
                        year: 2024,
                        rating: 8.6,
                        metadataFetched: true,
                        isFavorite: false,
                        collapsedWidth: 196,
                        expandedWidth: 360,
                        onTap: () {},
                        onToggleFavorite: () {},
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: NuvioHorizontalShelf(
                      key: const Key('top25_shelf_test'),
                      title: 'Top 25 películas de hoy',
                      height: 294,
                      bottomPadding: 22,
                      ensureVisibleAlignment: 0.22,
                      focusHandle: top25Handle,
                      onMoveUp: latestHandle.focusLeftmost,
                      itemCount: 2,
                      itemBuilder: (_, idx) => RankedPosterCard(
                        rank: idx + 1,
                        posterCard: VodPosterCard(
                          key: Key('top25_poster_$idx'),
                          title: 'Top ${idx + 1}',
                          posterUrl: null,
                          backdropUrl: null,
                          year: 2024,
                          rating: 8.5,
                          metadataFetched: true,
                          isFavorite: false,
                          collapsedWidth: 196,
                          expandedWidth: 360,
                          onTap: () {},
                          onToggleFavorite: () {},
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        // Enfocar primera tarjeta de Últimas novedades y esperar dwell (3s + animación).
        latestHandle.focusLeftmost();
        await tester.pump();
        final card0Finder = find.byKey(const Key('latest_poster_0'));
        expect(Focus.of(tester.element(card0Finder)).hasFocus, isTrue);
        expect(tester.getSize(card0Finder).width, closeTo(196.0, 1.0));

        await tester.pump(const Duration(milliseconds: 3050));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.getSize(card0Finder).width, greaterThan(320.0));

        // Al bajar a Top 25, la tarjeta expandida colapsa de inmediato al perder el foco.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump();
        expect(Focus.of(tester.element(card0Finder)).hasFocus, isFalse);
        expect(tester.getSize(card0Finder).width, closeTo(196.0, 1.0));

        // Top 25 reserva padding inferior amplio (22px) para que los números grandes no se recorten.
        final top25List = tester.widget<ListView>(
          find.descendant(
            of: find.byKey(const Key('top25_shelf_test')),
            matching: find.byType(ListView),
          ),
        );
        final listPadding = top25List.padding! as EdgeInsets;
        expect(listPadding.bottom, 22.0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '6) Menú Opciones abre con Enter sin overflow (disparador 34x34), navega con flechas y Escape devuelve foco a Opciones',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var playlistsOpened = 0;
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activePlaylistId: 1,
            activeSection: AppSection.home,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: TopHeaderBar(
                  overlayOnHero: false,
                  onOpenPlaylists: () => playlistsOpened++,
                  onOpenSearch: () {},
                  onOpenShortcuts: () {},
                  onOpenAccount: () {},
                  isOsFullscreen: false,
                  onToggleOsFullscreen: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final optionsIcon = find.byIcon(Icons.settings_outlined);
        final optionsButton = find
            .ancestor(of: optionsIcon, matching: find.byType(IconButton))
            .first;
        expect(tester.getSize(optionsButton), const Size(34.0, 34.0));

        final optionsFocus = Focus.of(tester.element(optionsIcon));
        optionsFocus.requestFocus();
        await tester.pump();
        expect(optionsFocus.hasFocus, isTrue);

        // Abrir Opciones con Enter sin RenderFlex overflow.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final firstOption = find.text('Gestionar listas M3U / Xtream / EPG');
        expect(firstOption, findsOneWidget);
        expect(tester.getSize(firstOption).width, greaterThan(150.0));

        // Navegar dentro del menú con ↓ / ↑ y cerrar con Escape devolviendo foco a Opciones.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final firstItemFocus = FocusManager.instance.primaryFocus;
        expect(firstItemFocus, isNotNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, isNot(firstItemFocus));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, firstItemFocus);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(firstOption, findsNothing);
        expect(optionsFocus.hasFocus, isTrue);

        // Reabrir con Espacio y activar la primera opción con Enter.
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(firstOption, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(playlistsOpened, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '7) Menú Mi Lista IPTV: navegar a Gestionar listas y activar con Enter y con Espacio invoca onOpenPlaylists',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var playlistsOpened = 0;
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activePlaylistId: 1,
            activeSection: AppSection.home,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: TopHeaderBar(
                  overlayOnHero: false,
                  onOpenPlaylists: () => playlistsOpened++,
                  onOpenSearch: () {},
                  onOpenShortcuts: () {},
                  onOpenAccount: () {},
                  isOsFullscreen: false,
                  onToggleOsFullscreen: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final playlistFocus = Focus.of(
          tester.element(find.text('Lista Principal')),
        );
        playlistFocus.requestFocus();
        await tester.pump();
        expect(playlistFocus.hasFocus, isTrue);

        // 1.º ciclo: abrir con Enter -> moverse a Gestionar listas -> activar con Enter.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Gestionar listas'), findsOneWidget);

        // Bajar por la lista hasta que Gestionar listas tenga foco primario.
        final manageFocus = Focus.of(
          tester.element(find.text('Gestionar listas')),
        );
        for (var i = 0; i < 4 && !manageFocus.hasFocus; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
        }
        expect(manageFocus.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Gestionar listas'), findsNothing);
        expect(playlistsOpened, 1);
        expect(playlistFocus.hasFocus, isTrue);

        // 2.º ciclo: abrir con Espacio -> moverse a Gestionar listas -> activar con Espacio.
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.text('Gestionar listas'), findsOneWidget);

        final manageFocus2 = Focus.of(
          tester.element(find.text('Gestionar listas')),
        );
        for (var i = 0; i < 4 && !manageFocus2.hasFocus; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
        }
        expect(manageFocus2.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.text('Gestionar listas'), findsNothing);
        expect(playlistsOpened, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '8) TopHeaderBar: navegar a Atajos abre el diálogo al primer Enter (y Espacio) con las 5 pestañas actuales 1–5',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activePlaylistId: 1,
            activeSection: AppSection.home,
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
                  SportsScheduleState(lastUpdatedUtc: nowUtc),
                ),
              ),
              sportsNewsProvider.overrideWith(
                () => _StaticSportsNewsNotifier(
                  SportsNewsState(lastUpdatedUtc: nowUtc),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        // Navegar con → hasta el botón Atajos de teclado.
        final shortcutsFocus = Focus.of(
          tester.element(find.byIcon(Icons.keyboard_outlined)),
        );
        for (var i = 0; i < 12 && !shortcutsFocus.hasFocus; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
        }
        expect(shortcutsFocus.hasFocus, isTrue);

        // El PRIMER Enter abre el diálogo de Atajos con las 5 pestañas actuales (1–5).
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Atajos de teclado'), findsOneWidget);
        expect(find.text('1–5'), findsOneWidget);
        expect(
          find.text('Inicio, TV, Deportes, Películas y Series'),
          findsOneWidget,
        );
        expect(find.text('Subir a la barra superior'), findsOneWidget);
        expect(find.text('1 / 2 / 3'), findsNothing);
        expect(find.text('TV, Películas y Series'), findsNothing);

        // Cerrar con Escape y verificar que Espacio también abre el diálogo.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Atajos de teclado'), findsNothing);
        expect(shortcutsFocus.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.text('Atajos de teclado'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '9) TopHeaderBar: todos los botones de acción (Buscar, EPG, Atajos, Pantalla completa, Cuenta) responden al primer Enter y Espacio',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var searchCalls = 0;
        var shortcutsCalls = 0;
        var fullscreenCalls = 0;
        var accountCalls = 0;
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activePlaylistId: 1,
            activeSection: AppSection.home,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: TopHeaderBar(
                  overlayOnHero: false,
                  onOpenPlaylists: () {},
                  onOpenSearch: () => searchCalls++,
                  onOpenShortcuts: () => shortcutsCalls++,
                  onOpenAccount: () => accountCalls++,
                  isOsFullscreen: false,
                  onToggleOsFullscreen: () => fullscreenCalls++,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        Future<void> verifyButton(
          Finder iconFinder,
          int Function() readCount,
        ) async {
          final node = Focus.of(tester.element(iconFinder));
          node.requestFocus();
          await tester.pump();
          expect(node.hasFocus, isTrue);

          final before = readCount();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(readCount(), before + 1);

          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(readCount(), before + 2);
        }

        await verifyButton(find.byIcon(Icons.search_rounded), () => searchCalls);
        await verifyButton(
          find.byIcon(Icons.sync_rounded),
          () => ctrl.refreshEpgCalls,
        );
        await verifyButton(
          find.byIcon(Icons.keyboard_outlined),
          () => shortcutsCalls,
        );
        await verifyButton(
          find.byIcon(Icons.fullscreen_rounded),
          () => fullscreenCalls,
        );
        await verifyButton(
          find.byIcon(Icons.account_circle_outlined),
          () => accountCalls,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '10) Deportes: píldora seleccionada Todos enfocada usa alto contraste ámbar + anillo exterior blanco focusRing',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            activeSection: AppSection.sports,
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
                  SportsScheduleState(lastUpdatedUtc: nowUtc),
                ),
              ),
              sportsNewsProvider.overrideWith(
                () => _StaticSportsNewsNotifier(
                  SportsNewsState(lastUpdatedUtc: nowUtc),
                ),
              ),
              homeLiveMoviesProvider.overrideWith(
                () => _StaticLiveMoviesNotifier(
                  HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Enfocar el filtro seleccionado "Todos".
        final todosFocus = Focus.of(tester.element(find.text('Todos')));
        todosFocus.requestFocus();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(todosFocus.hasFocus, isTrue);

        final innerFocused = tester.widget<AnimatedContainer>(
          find.byKey(const ValueKey('sports_filter_pill_inner_Todos')),
        );
        final innerFocusedDec = innerFocused.decoration! as BoxDecoration;
        expect(innerFocusedDec.color, AppColors.signalAmber);
        expect(innerFocusedDec.gradient, isNull);

        final ringFocused = tester.widget<AnimatedContainer>(
          find.byKey(const ValueKey('sports_filter_pill_ring_Todos')),
        );
        final ringFocusedDec = ringFocused.decoration! as BoxDecoration;
        expect(
          ringFocusedDec.border,
          Border.all(color: AppColors.focusRing, width: 2.2),
        );
        expect(
          ringFocusedDec.color,
          AppColors.canvas.withValues(alpha: 0.90),
        );

        // Al mover el foco fuera de "Todos", vuelve a su gradiente blanco seleccionado sin borde exterior.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(todosFocus.hasFocus, isFalse);

        final innerBlurred = tester.widget<AnimatedContainer>(
          find.byKey(const ValueKey('sports_filter_pill_inner_Todos')),
        );
        final innerBlurredDec = innerBlurred.decoration! as BoxDecoration;
        expect(innerBlurredDec.gradient, isA<LinearGradient>());

        final ringBlurred = tester.widget<AnimatedContainer>(
          find.byKey(const ValueKey('sports_filter_pill_ring_Todos')),
        );
        final ringBlurredDec = ringBlurred.decoration! as BoxDecoration;
        expect(ringBlurredDec.border, isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
