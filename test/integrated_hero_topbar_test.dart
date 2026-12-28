import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/unified_home_view.dart';
import 'package:kroma_tv/features/mobile/mobile_home_tab.dart';
import 'package:kroma_tv/features/mobile/mobile_theme.dart';
import 'package:kroma_tv/features/player_screen/widgets/top_header_bar.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/vod/widgets/vod_catalog_view.dart';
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

class _StaticSportsNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  _StaticSportsNotifier(this.initial);

  @override
  SportsScheduleState build() => initial;

  @override
  Future<void> ensureLoaded({bool fullWeek = true}) async {}

  @override
  Future<void> refresh({bool forceApi = true, bool fullWeek = true}) async {}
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
}
