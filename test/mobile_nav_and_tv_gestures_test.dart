import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/core/utils/platform_capabilities.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/features/mobile/mobile_fullscreen_player.dart';
import 'package:kroma_tv/features/mobile/mobile_live_tv_tab.dart';
import 'package:kroma_tv/features/mobile/mobile_shell.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _StubPlatformPlayer extends PlatformPlayer {
  _StubPlatformPlayer()
      : super(
          configuration: const PlayerConfiguration(title: 'MobileGesturesTest'),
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

class _FakeIptvRepository extends IptvRepository {
  final List<EpgProgram> verticalEpg;

  _FakeIptvRepository({this.verticalEpg = const []});

  @override
  Future<List<EpgProgram>> getVerticalEpgForChannel(Channel channel) async =>
      verticalEpg;
}

class _TestKromaController extends KromaController {
  final KromaAppState initial;
  int exitVodCalls = 0;
  int stopLiveCalls = 0;

  _TestKromaController(this.initial);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _StubPlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initial;
  }

  void setTestState(KromaAppState next) {
    state = next;
  }

  @override
  Future<void> selectGroup(
    String groupKey, {
    bool triggeredByKeyboard = false,
  }) async {
    state = state.copyWith(selectedGroupKey: groupKey);
  }

  @override
  Future<void> playChannel(
    Channel channel, {
    bool keepGuideOpen = false,
    EpgProgram? selectedProgram,
    bool isReconnect = false,
    bool isSoftwareFallback = false,
    bool preserveEpgOrigin = false,
  }) async {
    state = state.copyWith(
      playingChannel: channel,
      isPlaying: true,
    );
  }

  @override
  Future<void> stopLivePlayback({bool showFeedback = true}) async {
    stopLiveCalls++;
    state = state.copyWith(clearPlayingChannel: true, isPlaying: false);
  }

  @override
  Future<void> exitVodToCatalog() async {
    exitVodCalls++;
    state = state.copyWith(clearPlayingVod: true, isPlaying: false);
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

class _NoopSportsNotifier extends SportsScheduleNotifier {
  @override
  SportsScheduleState build() => SportsScheduleState();

  @override
  Future<void> ensureLoaded({
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {}
}

const _samplePlaylist = PlaylistSource(
  id: 1,
  name: 'Lista Principal',
  type: PlaylistType.m3uUrl,
  urlOrPath: 'https://iptv.example.com/list.m3u',
);

const _sampleChannel = Channel(
  id: 101,
  playlistId: 1,
  channelNumber: 1,
  name: 'La 1 HD',
  normalizedName: 'la1hd',
  streamUrl: 'https://iptv.example.com/live/101.ts',
  groupName: 'España TDT',
);

const _sampleChannel2 = Channel(
  id: 102,
  playlistId: 1,
  channelNumber: 2,
  name: 'DAZN 1',
  normalizedName: 'dazn1',
  streamUrl: 'https://iptv.example.com/live/102.ts',
  groupName: 'España TDT',
);

const _sampleGroups = [
  ChannelGroupSummary(
    key: AppConstants.groupFavorites,
    title: 'Favoritos',
    channelCount: 1,
    isVirtual: true,
  ),
  ChannelGroupSummary(
    key: AppConstants.groupRecents,
    title: 'Recientes',
    channelCount: 1,
    isVirtual: true,
  ),
  ChannelGroupSummary(
    key: AppConstants.groupAll,
    title: 'Todos los canales',
    channelCount: 2,
    isVirtual: true,
  ),
  ChannelGroupSummary(
    key: 'España TDT',
    title: 'España TDT',
    channelCount: 2,
  ),
];

const _sampleMovie = VodItem(
  id: 501,
  playlistId: 1,
  contentType: MediaContentType.movie,
  title: 'Dune: Part Two (2024)',
  cleanTitle: 'Dune: Part Two',
  normalizedTitle: 'duneparttwo',
  groupName: 'Cine',
  streamUrl: 'https://iptv.example.com/vod/501.mp4',
  durationSec: 6000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Barra inferior móvil — Liquid Glass', () {
    testWidgets(
      'muestra las 6 etiquetas a la vez, desliza la píldora activa por tap y arrastre horizontal, y exhibe indicador Live aislado',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            groups: _sampleGroups,
            visibleChannels: const [_sampleChannel, _sampleChannel2],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(() => _NoopSportsNotifier()),
            ],
            child: const MaterialApp(home: KromaMobileShell()),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        final navBar = find.byKey(const Key('mobile_bottom_nav_bar'));
        final activePill = find.byKey(const Key('mobile_nav_active_pill'));
        expect(navBar, findsOneWidget);
        expect(activePill, findsOneWidget);

        // Las 6 etiquetas y tooltips están visibles a la vez dentro del dock.
        for (final label in const [
          'Inicio',
          'Deportes',
          'TV',
          'Películas',
          'Series',
          'Favoritos',
        ]) {
          expect(
            find.descendant(of: navBar, matching: find.text(label)),
            findsOneWidget,
          );
          expect(find.byTooltip(label), findsOneWidget);
        }

        // Sin canal activo, no aparece el micro-indicador Live en TV.
        expect(find.byKey(const Key('mobile_nav_tv_live_dot')), findsNothing);

        final homePillX = tester.getTopLeft(activePill).dx;
        final homeItemX = tester.getTopLeft(
          find.byKey(const Key('mobile_nav_home')),
        ).dx;
        expect(homePillX, closeTo(homeItemX, 1.0));

        // Al pulsar Películas, la píldora activa se desplaza hasta su columna.
        await tester.tap(find.byKey(const Key('mobile_nav_movies')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final moviesPillX = tester.getTopLeft(activePill).dx;
        final moviesItemX = tester.getTopLeft(
          find.byKey(const Key('mobile_nav_movies')),
        ).dx;
        expect(moviesPillX, greaterThan(homePillX + 120));
        expect(moviesPillX, closeTo(moviesItemX, 1.0));

        // Al activar reproducción en directo, aparece el micro-indicador rojo sobre TV.
        ctrl.setTestState(ctrl.state.copyWith(playingChannel: _sampleChannel));
        await tester.pump();
        expect(find.byKey(const Key('mobile_nav_tv_live_dot')), findsOneWidget);

        // Arrastre horizontal sobre mobile_bottom_nav_bar hacia Favoritos mueve la píldora y cambia de pestaña.
        final moviesCenter = tester.getCenter(
          find.byKey(const Key('mobile_nav_movies')),
        );
        final favoritesCenter = tester.getCenter(
          find.byKey(const Key('mobile_nav_favorites')),
        );
        final drag = await tester.startGesture(moviesCenter);
        final totalDx = favoritesCenter.dx - moviesCenter.dx;
        await drag.moveBy(Offset(totalDx * 0.5, 0));
        await tester.pump();
        final midDragPillX = tester.getTopLeft(activePill).dx;
        expect(midDragPillX, greaterThan(moviesPillX));
        await drag.moveBy(Offset(totalDx * 0.5, 0));
        await tester.pump();
        await drag.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final favoritesPillX = tester.getTopLeft(activePill).dx;
        final favoritesItemX = tester.getTopLeft(
          find.byKey(const Key('mobile_nav_favorites')),
        ).dx;
        expect(favoritesPillX, greaterThan(moviesPillX + 80));
        expect(favoritesPillX, closeTo(favoritesItemX, 1.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'respeta disableAnimations y no desborda en ancho compacto (340px)',
      (tester) async {
        tester.view.physicalSize = const Size(340, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(() => _NoopSportsNotifier()),
            ],
            child: const MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(340, 640),
                  disableAnimations: true,
                ),
                child: KromaMobileShell(),
              ),
            ),
          ),
        );
        await tester.pump();

        final navBar = find.byKey(const Key('mobile_bottom_nav_bar'));
        final activePill = find.byKey(const Key('mobile_nav_active_pill'));

        // En ancho compacto (< 360px) muestra "Pelis" pero conserva "Películas" en Tooltip/Semantics.
        for (final label in const [
          'Inicio',
          'Deportes',
          'TV',
          'Pelis',
          'Series',
          'Favoritos',
        ]) {
          expect(
            find.descendant(of: navBar, matching: find.text(label)),
            findsOneWidget,
          );
        }
        expect(find.byTooltip('Películas'), findsOneWidget);

        final initialPillX = tester.getTopLeft(activePill).dx;

        // Con disableAnimations=true la píldora salta en 1 frame sin error.
        await tester.tap(find.byTooltip('Películas'));
        await tester.pump();
        final nextPillX = tester.getTopLeft(activePill).dx;
        final moviesItemX = tester.getTopLeft(
          find.byKey(const Key('mobile_nav_movies')),
        ).dx;
        expect(nextPillX, greaterThan(initialPillX + 100));
        expect(nextPillX, closeTo(moviesItemX, 1.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mantiene altura compacta del dock y altura completa del body en 390x844, 340x640 y con inset inferior al cambiar de pestaña',
      (tester) async {
        Future<void> verifyGeometry({
          required Size screenSize,
          required EdgeInsets padding,
          required double minNavHeight,
          required double maxNavHeight,
          required double minBodyHeight,
        }) async {
          tester.view.physicalSize = screenSize;
          tester.view.devicePixelRatio = 1.0;

          final ctrl = _TestKromaController(
            KromaAppState(
              isLoadingData: false,
              playlists: const [_samplePlaylist],
              groups: _sampleGroups,
              visibleChannels: const [_sampleChannel, _sampleChannel2],
            ),
          );

          await tester.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              overrides: [
                kromaControllerProvider.overrideWith(() => ctrl),
                iptvRepositoryProvider.overrideWithValue(_FakeIptvRepository()),
                sportsScheduleProvider.overrideWith(
                  () => _NoopSportsNotifier(),
                ),
              ],
              child: MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(
                    size: screenSize,
                    padding: padding,
                    viewPadding: padding,
                  ),
                  child: const KromaMobileShell(),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));

          void assertCurrentSizes(Key activeItemKey) {
            final navSize = tester.getSize(
              find.byKey(const Key('mobile_bottom_nav_bar')),
            );
            final activeSize = tester.getSize(find.byKey(activeItemKey));
            final pillSize = tester.getSize(
              find.byKey(const Key('mobile_nav_active_pill')),
            );
            final bodySize = tester.getSize(find.byType(IndexedStack));

            expect(
              navSize.height,
              inInclusiveRange(minNavHeight, maxNavHeight),
            );
            expect(activeSize.height, lessThanOrEqualTo(54.0));
            expect(pillSize.height, closeTo(activeSize.height, 1.0));
            expect(bodySize.height, greaterThan(minBodyHeight));
            expect(tester.takeException(), isNull);
          }

          assertCurrentSizes(const Key('mobile_nav_home'));

          for (final entry in const [
            ('TV', Key('mobile_nav_liveTv')),
            ('Películas', Key('mobile_nav_movies')),
            ('Favoritos', Key('mobile_nav_favorites')),
          ]) {
            await tester.tap(find.byTooltip(entry.$1));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            assertCurrentSizes(entry.$2);
          }
        }

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Móvil estándar 390x844 sin inset inferior.
        await verifyGeometry(
          screenSize: const Size(390, 844),
          padding: EdgeInsets.zero,
          minNavHeight: 60,
          maxNavHeight: 80,
          minBodyHeight: 700,
        );

        // Pantalla compacta 340x640 sin inset inferior.
        await verifyGeometry(
          screenSize: const Size(340, 640),
          padding: EdgeInsets.zero,
          minNavHeight: 56,
          maxNavHeight: 76,
          minBodyHeight: 520,
        );

        // Móvil 390x844 con inset inferior de gestos (34px).
        await verifyGeometry(
          screenSize: const Size(390, 844),
          padding: const EdgeInsets.only(bottom: 34),
          minNavHeight: 94,
          maxNavHeight: 118,
          minBodyHeight: 700,
        );
      },
    );

    testWidgets(
      'usa cápsula Liquid Glass con BackdropFilter, extendBody=true y eleva el toast sobre el dock',
      (tester) async {
        final prevTv = PlatformCapabilities.isAndroidTv;
        PlatformCapabilities.isAndroidTv = false;
        addTearDown(() => PlatformCapabilities.isAndroidTv = prevTv);

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            groups: _sampleGroups,
            visibleChannels: const [_sampleChannel, _sampleChannel2],
            statusToast: 'Lista sincronizada',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              iptvRepositoryProvider.overrideWithValue(_FakeIptvRepository()),
              sportsScheduleProvider.overrideWith(() => _NoopSportsNotifier()),
            ],
            child: const MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(390, 844),
                  padding: EdgeInsets.only(bottom: 24),
                  viewPadding: EdgeInsets.only(bottom: 24),
                ),
                child: KromaMobileShell(),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(scaffold.extendBody, isTrue);

        final navBar = find.byKey(const Key('mobile_bottom_nav_bar'));
        expect(
          find.descendant(of: navBar, matching: find.byType(BackdropFilter)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: navBar,
            matching: find.byKey(const Key('mobile_nav_active_pill')),
          ),
          findsOneWidget,
        );

        final toastFinder = find.byKey(const Key('mobile_status_toast'));
        expect(toastFinder, findsOneWidget);
        final toastRect = tester.getRect(toastFinder);
        final navRect = tester.getRect(navBar);
        expect(toastRect.bottom, lessThanOrEqualTo(navRect.top));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Gestos en MobileLiveTvTab', () {
    testWidgets(
      'permite navegar Canales -> Grupos deslizando hacia la derecha sin botón atrás y mantiene handleBack sincronizado',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final liveController = MobileLiveTvController();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            groups: _sampleGroups,
            selectedGroupKey: 'España TDT',
            visibleChannels: const [_sampleChannel, _sampleChannel2],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              iptvRepositoryProvider.overrideWithValue(_FakeIptvRepository()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: MobileLiveTvTab(
                  controller: liveController,
                  onOpenSearch: () {},
                  onOpenFullscreen: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empieza en directorio de Grupos.
        expect(find.text('Mis grupos'), findsOneWidget);

        // Pulsar un grupo navega a la lista de canales.
        await tester.tap(find.text('España TDT'));
        await tester.pumpAndSettle();
        expect(find.text('La 1 HD'), findsOneWidget);
        expect(find.text('Mis grupos'), findsNothing);

        // Deslizar hacia la derecha vuelve de Canales -> Grupos sin usar botón atrás.
        await tester.fling(
          find.byKey(const Key('mobile_live_tv_pager')),
          const Offset(260, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(find.text('Mis grupos'), findsOneWidget);

        // Entrar de nuevo a canales y comprobar que handleBack() sigue sincronizado.
        await tester.tap(find.text('España TDT'));
        await tester.pumpAndSettle();
        expect(find.text('La 1 HD'), findsOneWidget);
        expect(liveController.handleBack(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Mis grupos'), findsOneWidget);
        expect(liveController.handleBack(), isFalse);
      },
    );

    testWidgets(
      'en split player usa selector burbuja de 3 niveles sin barra de texto, salta directo entre paneles y mantiene swipe y handleBack',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.now().toUtc();
        final epgProgram = EpgProgram(
          epgChannelId: 'es.la1',
          normalizedChannelKey: 'la1hd',
          title: 'Telediario Especial',
          startUtcMs:
              now.subtract(const Duration(minutes: 15)).millisecondsSinceEpoch,
          endUtcMs: now.add(const Duration(minutes: 45)).millisecondsSinceEpoch,
        );

        final liveController = MobileLiveTvController();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            groups: _sampleGroups,
            selectedGroupKey: 'España TDT',
            visibleChannels: const [_sampleChannel, _sampleChannel2],
            playingChannel: _sampleChannel,
            isPlaying: true,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              iptvRepositoryProvider.overrideWithValue(
                _FakeIptvRepository(verticalEpg: [epgProgram]),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: MobileLiveTvTab(
                  controller: liveController,
                  onOpenSearch: () {},
                  onOpenFullscreen: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bubbleSwitch = find.byKey(
          const Key('mobile_live_pane_bubble_switch'),
        );
        final bubbleThumb = find.byKey(
          const Key('mobile_live_pane_bubble_thumb'),
        );
        final tab0 = find.byKey(const Key('mobile_live_pane_tab_0'));
        final tab1 = find.byKey(const Key('mobile_live_pane_tab_1'));
        final tab2 = find.byKey(const Key('mobile_live_pane_tab_2'));

        // Sin barra de texto inferior (_LivePaneIndicatorBar): no aparecen pestañas de texto.
        expect(find.text('Canales'), findsNothing);
        expect(find.text('Guía EPG'), findsNothing);
        expect(
          find.descendant(of: bubbleSwitch, matching: find.byType(Text)),
          findsNothing,
        );

        // Selector burbuja con las 3 zonas táctiles y tooltips.
        expect(bubbleSwitch, findsOneWidget);
        expect(bubbleThumb, findsOneWidget);
        expect(tab0, findsOneWidget);
        expect(tab1, findsOneWidget);
        expect(tab2, findsOneWidget);
        expect(find.byTooltip('Grupos'), findsOneWidget);
        expect(find.byTooltip('Canales'), findsOneWidget);
        expect(find.byTooltip('Guía EPG'), findsOneWidget);

        // Con canal reproduciéndose inicia en Canales (centro = índice 1).
        expect(find.text('DAZN 1'), findsOneWidget);
        expect(
          tester.getCenter(bubbleThumb).dx,
          closeTo(tester.getCenter(tab1).dx, 0.5),
        );

        // Tap directo a Grupos (0).
        await tester.tap(tab0);
        await tester.pumpAndSettle();
        expect(find.text('Mis grupos'), findsOneWidget);
        expect(
          tester.getCenter(bubbleThumb).dx,
          closeTo(tester.getCenter(tab0).dx, 0.5),
        );

        // Tap directo a Guía EPG (2).
        await tester.tap(tab2);
        await tester.pumpAndSettle();
        expect(find.text('Telediario Especial'), findsOneWidget);
        expect(
          tester.getCenter(bubbleThumb).dx,
          closeTo(tester.getCenter(tab2).dx, 0.5),
        );

        // Tap directo a Canales (1).
        await tester.tap(tab1);
        await tester.pumpAndSettle();
        expect(find.text('DAZN 1'), findsOneWidget);
        expect(
          tester.getCenter(bubbleThumb).dx,
          closeTo(tester.getCenter(tab1).dx, 0.5),
        );

        // Swipe izquierda -> Guía EPG.
        await tester.fling(
          find.byKey(const Key('mobile_live_tv_pager')),
          const Offset(-260, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(find.text('Telediario Especial'), findsOneWidget);
        expect(
          tester.getCenter(bubbleThumb).dx,
          closeTo(tester.getCenter(tab2).dx, 0.5),
        );

        // Swipe derecha -> vuelve a Canales.
        await tester.fling(
          find.byKey(const Key('mobile_live_tv_pager')),
          const Offset(260, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(find.text('DAZN 1'), findsOneWidget);

        // Swipe derecha otra vez -> Grupos.
        await tester.fling(
          find.byKey(const Key('mobile_live_tv_pager')),
          const Offset(260, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(find.text('Mis grupos'), findsOneWidget);

        // Volver a Guía EPG mediante el selector burbuja y comprobar handleBack().
        await tester.tap(tab2);
        await tester.pumpAndSettle();
        expect(find.text('Telediario Especial'), findsOneWidget);
        expect(liveController.handleBack(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('DAZN 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cabecera con selector burbuja de 3 pasos no provoca overflow en ancho móvil estrecho (360px)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const longChannel = Channel(
          id: 199,
          playlistId: 1,
          channelNumber: 99,
          name: 'Canal Ultra Deportes Internacional FHD 50FPS HEVC',
          normalizedName: 'canalultradeportes',
          streamUrl: 'https://iptv.example.com/live/199.ts',
          groupName: 'España TDT',
        );

        final liveController = MobileLiveTvController();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            groups: _sampleGroups,
            selectedGroupKey: 'España TDT',
            visibleChannels: const [longChannel],
            playingChannel: longChannel,
            isPlaying: true,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              iptvRepositoryProvider.overrideWithValue(_FakeIptvRepository()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: MobileLiveTvTab(
                  controller: liveController,
                  onOpenSearch: () {},
                  onOpenFullscreen: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mobile_live_pane_bubble_switch')),
          findsOneWidget,
        );
        expect(find.text('Canales'), findsNothing);
        expect(find.text('Guía EPG'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'swipe hacia arriba en el mini-reproductor 16:9 muestra feedback en vivo y abre pantalla completa',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var fullscreenOpens = 0;
        final liveController = MobileLiveTvController();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            groups: _sampleGroups,
            selectedGroupKey: 'España TDT',
            visibleChannels: const [_sampleChannel],
            playingChannel: _sampleChannel,
            isPlaying: true,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              iptvRepositoryProvider.overrideWithValue(_FakeIptvRepository()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: MobileLiveTvTab(
                  controller: liveController,
                  onOpenSearch: () {},
                  onOpenFullscreen: () => fullscreenOpens++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final miniPlayer = find.byKey(
          const Key('mobile_live_mini_player_surface'),
        );
        expect(miniPlayer, findsOneWidget);

        // Arrastre corto por debajo del umbral: muestra feedback en vivo y cancela sin abrir fullscreen.
        final center = tester.getCenter(miniPlayer);
        final shortGesture = await tester.startGesture(center);
        await shortGesture.moveBy(const Offset(0, -20));
        await tester.pump();
        await shortGesture.moveBy(const Offset(0, -20));
        await tester.pump();
        expect(
          find.byKey(const Key('mobile_live_swipe_up_hint')),
          findsOneWidget,
        );
        await shortGesture.up();
        await tester.pump();
        expect(fullscreenOpens, 0);
        expect(
          find.byKey(const Key('mobile_live_swipe_up_hint')),
          findsNothing,
        );

        // Arrastre hacia arriba superando umbral -> dispara onOpenFullscreen.
        final openGesture = await tester.startGesture(center);
        for (var i = 0; i < 4; i++) {
          await openGesture.moveBy(const Offset(0, -24));
          await tester.pump();
        }
        expect(
          find.byKey(const Key('mobile_live_swipe_up_hint')),
          findsOneWidget,
        );
        await openGesture.up();
        await tester.pump();
        expect(fullscreenOpens, 1);

        // Tap sobre el mini-reproductor vuelve a mostrar el overlay y el botón de pantalla completa sigue funcionando.
        await tester.tap(miniPlayer);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        await tester.tap(find.byTooltip('Pantalla completa horizontal'));
        await tester.pump();
        expect(fullscreenOpens, 2);
      },
    );
  });

  group('Swipe hacia abajo en MobileFullscreenPlayerScreen', () {
    testWidgets(
      'sale de pantalla completa con swipe abajo en Live TV y respeta candado cuando _isLocked == true',
      (tester) async {
        tester.view.physicalSize = const Size(844, 390);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            playingChannel: _sampleChannel,
            isPlaying: true,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => MobileFullscreenPlayerScreen.open(
                        context,
                        stopVodOnExit: false,
                      ),
                      child: const Text('Abrir Fullscreen'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir Fullscreen'));
        await tester.pumpAndSettle();
        expect(find.byType(MobileFullscreenPlayerScreen), findsOneWidget);

        // Activar candado de pantalla.
        await tester.tap(find.byTooltip('Bloquear pantalla'));
        await tester.pumpAndSettle();
        expect(find.text('Desbloquear'), findsOneWidget);

        // Ocultar OSD con tap y hacer swipe hacia abajo estando bloqueado: NO debe salir.
        final surface = find.byKey(
          const Key('mobile_fullscreen_gesture_surface'),
        );
        await tester.tapAt(const Offset(420, 195));
        await tester.pumpAndSettle();

        await tester.fling(surface, const Offset(0, 140), 900);
        await tester.pumpAndSettle();
        expect(find.byType(MobileFullscreenPlayerScreen), findsOneWidget);
        // Debe mostrar de nuevo el OSD / botón Desbloquear.
        expect(find.text('Desbloquear'), findsOneWidget);

        // Desbloquear y verificar feedback en vivo + salida por swipe hacia abajo.
        await tester.tap(find.text('Desbloquear'));
        await tester.pumpAndSettle();

        final center = tester.getCenter(surface);
        final drag = await tester.startGesture(center);
        for (var i = 0; i < 5; i++) {
          await drag.moveBy(const Offset(0, 24));
          await tester.pump();
        }
        expect(
          find.byKey(const Key('mobile_fullscreen_swipe_down_hint')),
          findsOneWidget,
        );
        expect(find.text('Soltar para salir'), findsOneWidget);
        await drag.up();
        await tester.pumpAndSettle();

        expect(find.byType(MobileFullscreenPlayerScreen), findsNothing);
        expect(find.text('Abrir Fullscreen'), findsOneWidget);
      },
    );

    testWidgets(
      'en modo VOD llama a exitVodToCatalog al salir por swipe abajo y respeta disableAnimations',
      (tester) async {
        tester.view.physicalSize = const Size(844, 390);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [_samplePlaylist],
            playingVod: _sampleMovie,
            isPlaying: true,
            playbackDuration: const Duration(minutes: 100),
            playbackPosition: const Duration(minutes: 10),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(844, 390),
                  disableAnimations: true,
                ),
                child: Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: FilledButton(
                        onPressed: () => MobileFullscreenPlayerScreen.open(
                          context,
                          stopVodOnExit: true,
                        ),
                        child: const Text('Abrir VOD'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir VOD'));
        await tester.pumpAndSettle();
        expect(find.byType(MobileFullscreenPlayerScreen), findsOneWidget);

        await tester.fling(
          find.byKey(const Key('mobile_fullscreen_gesture_surface')),
          const Offset(0, 140),
          900,
        );
        await tester.pumpAndSettle();

        expect(find.byType(MobileFullscreenPlayerScreen), findsNothing);
        expect(ctrl.exitVodCalls, 1);
      },
    );
  });
}
