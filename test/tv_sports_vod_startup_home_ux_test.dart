import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/sport_news_item.dart';
import 'package:kroma_tv/data/models/subtitle_settings.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';
import 'package:kroma_tv/data/services/episode_segments_service.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/startup_splash_gate.dart';
import 'package:kroma_tv/features/mobile/mobile_fullscreen_player.dart';
import 'package:kroma_tv/features/player_screen/player_screen.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/sports_tab_view.dart';
import 'package:kroma_tv/features/sports/widgets/sport_match_center_modal.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _ControllablePlatformPlayer extends PlatformPlayer {
  final List<Media> openedMedia = [];
  int stopCalls = 0;
  Completer<void>? stopGate;

  _ControllablePlatformPlayer()
      : super(
          configuration: const PlayerConfiguration(
            title: 'TvSportsVodStartupHomeUxTest',
          ),
        );

  void emitVideoFrame({int w = 1920, int h = 1080}) {
    final params = VideoParams(w: w, h: h);
    state = state.copyWith(videoParams: params, buffering: false, playing: true);
    videoParamsController.add(params);
    bufferingController.add(false);
    playingController.add(true);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    if (playable is Media) {
      openedMedia.add(playable);
    }
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    final gate = stopGate;
    if (gate != null) {
      await gate.future;
    }
  }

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
  final _ControllablePlatformPlayer fakePlatform;
  int moviesCalls = 0;
  int seriesCalls = 0;
  int epgWindowCalls = 0;
  int engineReadyCalls = 0;

  _TestKromaController(this.initial, this.fakePlatform);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: fakePlatform);
    debugSkipBoot = true;
    super.build();
    return initial;
  }

  void setTestState(KromaAppState next) {
    state = next;
  }

  @override
  Future<void> ensurePlayerEngineReady() async {
    engineReadyCalls++;
  }

  @override
  Future<void> ensureMoviesLoaded({
    bool forceRefresh = false,
    bool includeExplorerList = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    moviesCalls++;
  }

  @override
  Future<void> ensureSeriesLoaded({
    bool forceRefresh = false,
    bool includeExplorerList = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    seriesCalls++;
  }

  @override
  Future<void> ensureEpgWindowLoaded() async {
    epgWindowCalls++;
  }
}

class _TestWarpController extends WarpVpnController {
  @override
  WarpVpnSnapshot build() => const WarpVpnSnapshot();
}

class _TestAccountController extends AccountSyncNotifier {
  @override
  AccountSyncSnapshot build() => const AccountSyncSnapshot();
}

class _TrackingSportsScheduleNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  int ensureCalls = 0;
  bool? lastFullWeek;
  bool? lastAwaitFresh;
  bool _freshFullWeek = false;

  _TrackingSportsScheduleNotifier(this.initial);

  @override
  SportsScheduleState build() => initial;

  @override
  bool hasFreshData({bool fullWeek = true}) => _freshFullWeek;

  @override
  Future<void> ensureLoaded({
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {
    ensureCalls++;
    lastFullWeek = fullWeek;
    lastAwaitFresh = awaitFresh;
    if (fullWeek) _freshFullWeek = true;
  }

  @override
  Future<void> refresh({
    bool forceApi = true,
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {}
}

class _TrackingSportsNewsNotifier extends SportsNewsNotifier {
  final SportsNewsState initial;
  int ensureCalls = 0;
  bool _fresh = false;

  _TrackingSportsNewsNotifier(this.initial);

  @override
  SportsNewsState build() => initial;

  @override
  bool get hasFreshData => _fresh;

  @override
  Future<void> ensureLoaded() async {
    ensureCalls++;
    _fresh = true;
  }

  @override
  Future<void> refresh({bool force = true}) async {}
}

class _TrackingLiveMoviesNotifier extends HomeLiveMoviesNotifier {
  final HomeLiveMoviesState initial;
  int ensureCalls = 0;
  bool? lastAwaitEnrichment;

  _TrackingLiveMoviesNotifier(this.initial);

  @override
  HomeLiveMoviesState build() => initial;

  @override
  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {
    ensureCalls++;
    lastAwaitEnrichment = awaitEnrichment;
  }

  @override
  Future<void> refresh({bool awaitEnrichment = false}) async {}
}

Channel _sportChannel(int id, String name) => Channel(
      id: id,
      playlistId: 1,
      channelNumber: id,
      name: name,
      normalizedName: name.toLowerCase(),
      groupName: 'ES| DEPORTES',
      streamUrl: 'https://stream.example.com/ch_$id.ts',
    );

SportEvent _sampleLiveSportEvent({required List<Channel> variants}) {
  final now = DateTime.now().toUtc();
  return SportEvent(
    id: 'evt_laliga_1',
    sport: SportKind.football,
    source: SportEventSource.espn,
    competition: 'LaLiga EA Sports',
    title: 'Real Madrid vs Barcelona',
    homeTeam: 'Real Madrid',
    awayTeam: 'Barcelona',
    startTimeUtc: now.subtract(const Duration(minutes: 25)),
    endTimeUtc: now.add(const Duration(minutes: 85)),
    status: SportEventStatus.live,
    searchQuery: 'Real Madrid Barcelona',
    matchedChannels: variants.isEmpty
        ? const []
        : [
            SportChannelGroup(
              normalizedKey: 'movistarlaliga',
              displayName: 'Movistar LaLiga',
              primaryChannel: variants.first,
              variants: variants,
            ),
          ],
  );
}

VodItem _sampleMovie(int id, String title, {int resumeSec = 0}) => VodItem(
      id: id,
      playlistId: 1,
      title: title,
      cleanTitle: title,
      normalizedTitle: title.toLowerCase(),
      groupName: 'Películas',
      streamUrl: 'https://vod.example.com/movie_$id.mkv',
      contentType: MediaContentType.movie,
      year: 2025,
      rating: 8.4,
      resumePositionSec: resumeSec,
      durationSec: 7200,
      lastWatchedMs: resumeSec > 0 ? 1700000000000 + id : null,
    );

VodItem _sampleEpisode() => const VodItem(
      id: 901,
      playlistId: 1,
      title: 'Breaking Bad S01E01',
      cleanTitle: 'Pilot',
      normalizedTitle: 'pilot',
      groupName: 'Series',
      seriesName: 'Breaking Bad',
      seasonNumber: 1,
      episodeNumber: 1,
      streamUrl: 'https://vod.example.com/bb_s01e01.mkv',
      contentType: MediaContentType.series,
      durationSec: 3000,
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('1. Deportes: picker tipado sin doble disparo + playChannel inmediato y watchdog', () {
    testWidgets(
      'showSportEventChannelPicker cierra el diálogo antes de llamar onPlayChannel y evita doble disparo',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ch1 = _sportChannel(10, 'M+ LaLiga FHD');
        final ch2 = _sportChannel(11, 'M+ LaLiga HD');
        final event = _sampleLiveSportEvent(variants: [ch1, ch2]);

        late BuildContext hostContext;
        final playedChannels = <Channel>[];
        bool? wasHostCurrentOnPlay;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Builder(
                builder: (ctx) {
                  hostContext = ctx;
                  return Scaffold(
                    body: Center(
                      child: ElevatedButton(
                        onPressed: () {
                          unawaited(
                            showSportEventChannelPicker(
                              ctx,
                              event: event,
                              isMobile: false,
                              initialContextOverride:
                                  const SportEventMatchContext(),
                              onPlayChannel: (ch) {
                                wasHostCurrentOnPlay =
                                    ModalRoute.of(hostContext)?.isCurrent;
                                playedChannels.add(ch);
                              },
                              onSearchChannel: (_) {},
                            ),
                          );
                        },
                        child: const Text('Abrir partido'),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir partido'));
        await tester.pumpAndSettle();

        expect(find.byType(SportMatchCenterDialog), findsOneWidget);

        // Activar señal con Enter dos veces seguidas -> solo debe disparar una vez
        // y tras haberse cerrado el diálogo (host route ya es current).
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.byType(SportMatchCenterDialog), findsNothing);
        expect(playedChannels, hasLength(1));
        expect(playedChannels.first.id, ch1.id);
        expect(wasHostCurrentOnPlay, isTrue);
      },
    );

    test(
      'playChannel emite estado visible inmediatamente antes de stop/baseline y watchdog reintenta y notifica error si no llegan frames',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        final repo = IptvRepository(db: db);
        final fakePlayer = _ControllablePlatformPlayer();
        final stopGate = Completer<void>();
        fakePlayer.stopGate = stopGate;

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestKromaController(
                KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.sports,
                  isGuideOpen: true,
                ),
                fakePlayer,
              ),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await db.closeForTesting();
        });

        final ctrl = container.read(kromaControllerProvider.notifier);
        ctrl.liveStartupWatchdogTimeout = const Duration(milliseconds: 60);
        ctrl.debugPropertySetter = (_, _) {};

        final ch = _sportChannel(42, 'DAZN LaLiga FHD');

        // Lanzamos playChannel mientras stop() está bloqueado -> el estado
        // visible ya debe reflejar Live fullscreen + buffering al instante.
        final playFuture = ctrl.playChannel(ch, keepGuideOpen: false);
        await Future<void>.delayed(Duration.zero);

        final immediate = container.read(kromaControllerProvider);
        expect(immediate.activeSection, AppSection.live);
        expect(immediate.playingChannel?.id, ch.id);
        expect(immediate.isGuideOpen, isFalse);
        expect(immediate.isBuffering, isTrue);
        expect(immediate.errorMessage, isNull);
        expect(fakePlayer.openedMedia, isEmpty);

        // Soltamos stop() -> abre el stream una vez.
        stopGate.complete();
        fakePlayer.stopGate = null;
        await playFuture;
        expect(fakePlayer.openedMedia, hasLength(1));

        // Watchdog #1 (sin frames): reintenta automáticamente una vez.
        await Future<void>.delayed(const Duration(milliseconds: 110));
        expect(fakePlayer.openedMedia.length, greaterThanOrEqualTo(2));

        // Watchdog #2 (sigue sin frames tras el reintento): sale de buffering
        // y muestra errorMessage claro con opción Reintentar.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        final afterStall = container.read(kromaControllerProvider);
        expect(afterStall.isBuffering, isFalse);
        expect(afterStall.errorMessage, isNotNull);
        expect(afterStall.errorMessage, contains('Reintentar'));
      },
    );

    test(
      'playChannel cancela el watchdog en cuanto llegan frames de vídeo',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        final repo = IptvRepository(db: db);
        final fakePlayer = _ControllablePlatformPlayer();

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestKromaController(
                KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.sports,
                  isGuideOpen: true,
                ),
                fakePlayer,
              ),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await db.closeForTesting();
        });

        final ctrl = container.read(kromaControllerProvider.notifier);
        ctrl.liveStartupWatchdogTimeout = const Duration(milliseconds: 70);
        ctrl.debugPropertySetter = (_, _) {};

        await ctrl.playChannel(_sportChannel(77, 'Movistar Liga de Campeones'));
        expect(fakePlayer.openedMedia, hasLength(1));

        // Llegan frames antes del timeout del watchdog.
        fakePlayer.emitVideoFrame(w: 1920, h: 1080);
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(fakePlayer.openedMedia, hasLength(1));
        expect(container.read(kromaControllerProvider).errorMessage, isNull);
      },
    );
  });

  group('2. Subtítulos en películas y series siempre por encima de la barra OSD', () {
    test('SubtitleSettings.effectivePadding eleva bottom solo cuando isVod && osdVisible', () {
      const standard = SubtitleSettings(position: SubtitlePosition.standard);
      expect(
        standard.effectivePadding(isVod: true, osdVisible: false).bottom,
        SubtitlePosition.standard.bottomPadding,
      );
      expect(
        standard.effectivePadding(isVod: false, osdVisible: true).bottom,
        SubtitlePosition.standard.bottomPadding,
      );
      expect(
        standard.effectivePadding(isVod: true, osdVisible: true).bottom,
        SubtitleSettings.desktopOsdBottomClearance,
      );
      expect(
        standard
            .effectivePadding(
              isVod: true,
              osdVisible: true,
              osdBottomClearance: SubtitleSettings.mobileOsdBottomClearance,
            )
            .bottom,
        SubtitleSettings.mobileOsdBottomClearance,
      );

      // Si el usuario tiene un clearance personalizado aún mayor, se respeta.
      expect(
        standard
            .effectivePadding(
              isVod: true,
              osdVisible: true,
              osdBottomClearance: 20.0,
            )
            .bottom,
        SubtitlePosition.standard.bottomPadding,
      );

      final cfg = standard.toSubtitleViewConfiguration(
        isVod: true,
        osdVisible: true,
      );
      expect(cfg.padding.bottom, SubtitleSettings.desktopOsdBottomClearance);
    });

    testWidgets(
      'PlayerScreen eleva subtítulos sobre OsdChannelBanner al abrir VOD y los restaura al ocultar el OSD',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakePlayer = _ControllablePlatformPlayer();
        final appliedPaddings = <EdgeInsets>[];
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            isGuideOpen: false,
            activeSection: AppSection.movies,
            playlists: const [
              PlaylistSource(
                id: 1,
                name: 'Mi Lista',
                type: PlaylistType.m3uUrl,
                urlOrPath: 'https://iptv.example.com/list.m3u',
              ),
            ],
            playingVod: _sampleMovie(5, 'Dune: Parte Dos'),
            subtitleSettings:
                const SubtitleSettings(position: SubtitlePosition.standard),
          ),
          fakePlayer,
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
              home: PlayerScreen(
                debugOnSubtitlePaddingApplied: appliedPaddings.add,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Con OSD visible en VOD -> padding elevado sobre OsdChannelBanner (172px).
        expect(appliedPaddings, isNotEmpty);
        expect(
          appliedPaddings.last.bottom,
          SubtitleSettings.desktopOsdBottomClearance,
        );

        // Esperar auto-hide del OSD (> 4s) -> vuelve al padding del usuario (48px).
        await tester.pump(const Duration(seconds: 7));
        expect(
          appliedPaddings.last.bottom,
          SubtitlePosition.standard.bottomPadding,
        );
      },
    );

    testWidgets(
      'MobileFullscreenPlayerScreen eleva subtítulos con OSD visible y restaura al ocultar o bloquear',
      (tester) async {
        tester.view.physicalSize = const Size(844, 390);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakePlayer = _ControllablePlatformPlayer();
        final appliedPaddings = <EdgeInsets>[];
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            isGuideOpen: false,
            playingVod: _sampleMovie(6, 'Interstellar'),
            subtitleSettings:
                const SubtitleSettings(position: SubtitlePosition.low),
          ),
          fakePlayer,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: MobileFullscreenPlayerScreen(
                stopVodOnExit: false,
                debugOnSubtitlePaddingApplied: appliedPaddings.add,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(appliedPaddings, isNotEmpty);
        expect(
          appliedPaddings.last.bottom,
          SubtitleSettings.mobileOsdBottomClearance,
        );

        // Tocar una zona libre de la pantalla oculta el OSD -> vuelve a SubtitlePosition.low (24px).
        await tester.tapAt(const Offset(80, 180));
        await tester.pump();
        expect(
          appliedPaddings.last.bottom,
          SubtitlePosition.low.bottomPadding,
        );

        // Tocar de nuevo vuelve a mostrar el OSD -> vuelve a 132px.
        await tester.tapAt(const Offset(80, 180));
        await tester.pump();
        expect(
          appliedPaddings.last.bottom,
          SubtitleSettings.mobileOsdBottomClearance,
        );

        // Bloquear pantalla oculta los controles inferiores -> vuelve a 24px.
        await tester.tap(find.byTooltip('Bloquear pantalla'));
        await tester.pump();
        expect(
          appliedPaddings.last.bottom,
          SubtitlePosition.low.bottomPadding,
        );

        // Desbloquear vuelve a mostrar la barra inferior -> vuelve a 132px.
        await tester.tap(find.text('Desbloquear'));
        await tester.pump();
        expect(
          appliedPaddings.last.bottom,
          SubtitleSettings.mobileOsdBottomClearance,
        );
      },
    );
  });

  group('3. Saltar introducción: solo 5 s iniciales y retorno limpio de foco', () {
    test('EpisodeSegments.shouldShowSkipIntro respeta ventana de 5s e intros cortas', () {
      expect(EpisodeSegments.skipIntroDisplayDuration, const Duration(seconds: 5));

      const standardIntro = EpisodeSegments(
        intro: SegmentInterval(
          start: Duration(seconds: 20),
          end: Duration(seconds: 95),
        ),
        source: 'introdb',
      );
      expect(standardIntro.shouldShowSkipIntro(const Duration(seconds: 19)), isFalse);
      expect(standardIntro.shouldShowSkipIntro(const Duration(seconds: 20)), isTrue);
      expect(
        standardIntro.shouldShowSkipIntro(const Duration(seconds: 24, milliseconds: 900)),
        isTrue,
      );
      expect(standardIntro.shouldShowSkipIntro(const Duration(seconds: 25)), isFalse);
      expect(standardIntro.shouldShowSkipIntro(const Duration(seconds: 60)), isFalse);

      const ultraShortIntro = EpisodeSegments(
        intro: SegmentInterval(
          start: Duration(seconds: 10),
          end: Duration(seconds: 11),
        ),
        source: 'introdb',
      );
      expect(ultraShortIntro.shouldShowSkipIntro(const Duration(seconds: 10)), isTrue);
      expect(ultraShortIntro.shouldShowSkipIntro(const Duration(seconds: 11)), isFalse);
    });

    testWidgets(
      'PlayerScreen muestra Saltar introducción al inicio de la intro y al ocultarse a los 5s devuelve foco a VideoSurface',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakePlayer = _ControllablePlatformPlayer();
        final ep = _sampleEpisode();
        const segments = EpisodeSegments(
          intro: SegmentInterval(
            start: Duration(seconds: 10),
            end: Duration(seconds: 80),
          ),
          source: 'introdb',
        );
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            isGuideOpen: false,
            activeSection: AppSection.series,
            playlists: const [
              PlaylistSource(
                id: 1,
                name: 'Mi Lista',
                type: PlaylistType.m3uUrl,
                urlOrPath: 'https://iptv.example.com/list.m3u',
              ),
            ],
            playingVod: ep,
            playbackDuration: const Duration(minutes: 45),
            playbackPosition: const Duration(seconds: 11),
            activeEpisodeSegments: segments,
          ),
          fakePlayer,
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
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Saltar introducción'), findsOneWidget);

        // Avanzar posición a start + 5s (15s) -> desaparece y devuelve foco limpio.
        ctrl.setTestState(
          ctrl.state.copyWith(playbackPosition: const Duration(seconds: 15)),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Saltar introducción'), findsNothing);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'VideoSurface');

        // Dejar drenar timers del OSD antes del teardown.
        await tester.pump(const Duration(seconds: 7));
      },
    );
  });

  group('4. Precarga de arranque y cero recargas redundantes al entrar a Deportes', () {
    test('KromaStartupGate usa presupuesto de 20s en Android TV y 12s en escritorio/móvil', () {
      expect(
        KromaStartupGate.defaultMaxWaitForPlatform(isAndroidTvOverride: true),
        const Duration(seconds: 20),
      );
      expect(
        KromaStartupGate.defaultMaxWaitForPlatform(isAndroidTvOverride: false),
        const Duration(seconds: 12),
      );
    });

    testWidgets(
      'KromaStartupGate precarga deportes fullWeek + noticias + motor y abrir SportsTabView no re-dispara cargas redundantes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakePlayer = _ControllablePlatformPlayer();
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [
              PlaylistSource(
                id: 1,
                name: 'Mi Lista',
                type: PlaylistType.m3uUrl,
                urlOrPath: 'https://iptv.example.com/list.m3u',
              ),
            ],
          ),
          fakePlayer,
        );
        final sports = _TrackingSportsScheduleNotifier(
          SportsScheduleState(
            events: [_sampleLiveSportEvent(variants: [_sportChannel(1, 'M+ LaLiga')])],
            lastUpdatedUtc: DateTime.now().toUtc(),
          ),
        );
        final news = _TrackingSportsNewsNotifier(
          SportsNewsState(
            items: [
              SportNewsItem(
                id: 'n1',
                headline: 'Clásico decisivo esta noche',
                description: 'Previa del partido',
                imageUrl: 'https://cdn.example.com/news_1.jpg',
                sport: SportKind.football,
                categoryLabel: 'LaLiga',
                publishedAtUtc: DateTime.now().toUtc(),
                sourceName: 'ESPN',
              ),
            ],
            lastUpdatedUtc: DateTime.now().toUtc(),
          ),
        );
        final liveMovies = _TrackingLiveMoviesNotifier(
          HomeLiveMoviesState(lastUpdatedUtc: DateTime.now().toUtc()),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(() => sports),
              sportsNewsProvider.overrideWith(() => news),
              homeLiveMoviesProvider.overrideWith(() => liveMovies),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: KromaStartupGate(
                maxWait: const Duration(seconds: 5),
                debugSkipImagePrecache: true,
                child: Scaffold(
                  body: SportsTabView(
                    autoLoad: true,
                    onPlayChannel: (_) {},
                    onSearchChannel: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        // KromaStartupGate ejecutó cada precarga una sola vez.
        expect(ctrl.moviesCalls, 1);
        expect(ctrl.seriesCalls, 1);
        expect(ctrl.epgWindowCalls, 1);
        expect(ctrl.engineReadyCalls, 1);
        expect(liveMovies.ensureCalls, 1);
        expect(liveMovies.lastAwaitEnrichment, isTrue);

        // SportsTabView se montó justo después con autoLoad: true y NO repitió
        // ensureLoaded porque el caché fullWeek y las noticias ya venían frescas.
        expect(sports.ensureCalls, 1);
        expect(sports.lastFullWeek, isTrue);
        expect(sports.lastAwaitFresh, isTrue);
        expect(news.ensureCalls, 1);
      },
    );
  });

  group('5. Inicio (TV/teclado): primera flecha Abajo entra al Hero y volver Arriba restaura scroll a 0', () {
    testWidgets(
      'TopHeaderBar -> Abajo enfoca Hero CTA (nunca salta a canales), Abajo desde Hero va a primera fila debajo y Arriba restaura scroll a 0.0',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakePlayer = _ControllablePlatformPlayer();
        final continueMovie = _sampleMovie(101, 'Oppenheimer', resumeSec: 900);
        final topMovies = [
          _sampleMovie(201, 'Dune: Parte Dos'),
          _sampleMovie(202, 'Blade Runner 2049'),
        ];
        final ch1 = _sportChannel(301, 'La 1 HD');
        final ctrl = _TestKromaController(
          KromaAppState(
            isLoadingData: false,
            isGuideOpen: true,
            activeSection: AppSection.home,
            playlists: const [
              PlaylistSource(
                id: 1,
                name: 'Mi Lista',
                type: PlaylistType.m3uUrl,
                urlOrPath: 'https://iptv.example.com/list.m3u',
              ),
            ],
            visibleChannels: [ch1],
            recentChannels: [ch1],
            movieHomeData: VodHomeData(
              continueWatching: [continueMovie],
              topMovies: topMovies,
            ),
          ),
          fakePlayer,
        );
        final sports = _TrackingSportsScheduleNotifier(
          SportsScheduleState(
            events: [_sampleLiveSportEvent(variants: [_sportChannel(1, 'M+ LaLiga')])],
            lastUpdatedUtc: DateTime.now().toUtc(),
          ),
        );
        final liveMovies = _TrackingLiveMoviesNotifier(
          HomeLiveMoviesState(lastUpdatedUtc: DateTime.now().toUtc()),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(() => sports),
              homeLiveMoviesProvider.overrideWith(() => liveMovies),
              warpVpnProvider.overrideWith(_TestWarpController.new),
              accountSyncProvider.overrideWith(_TestAccountController.new),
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
        await tester.pumpAndSettle();

        // Foco inicial en pestaña Inicio del TopHeaderBar.
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'HomeTab');

        // Primera flecha Abajo -> debe entrar al Hero CTA (nunca saltar a canales).
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();

        final heroCtaFinder = find.byKey(const Key('unified_home_hero_primary_cta'));
        expect(heroCtaFinder, findsOneWidget);
        final focusAfterFirstDown = FocusManager.instance.primaryFocus;
        expect(focusAfterFirstDown, isNotNull);
        expect(
          focusAfterFirstDown!.debugLabel,
          startsWith('HomeHeroPrimaryCta_'),
        );

        // Flecha Abajo desde el Hero -> debe ir a la primera fila visible debajo
        // del Hero ("Seguir viendo"), NO saltar hasta "Tus canales en directo".
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();

        final focusInFirstRow = FocusManager.instance.primaryFocus;
        expect(focusInFirstRow, isNotNull);
        expect(
          focusInFirstRow!.ancestors.any(
            (a) => a.debugLabel == 'HomeContinueWatchingSection',
          ),
          isTrue,
        );
        expect(
          focusInFirstRow.ancestors.any(
            (a) => a.debugLabel == 'HomeLiveChannelsSection',
          ),
          isFalse,
        );

        // Simular que el usuario había scrolleado hacia abajo.
        final scrollView = tester.widget<CustomScrollView>(
          find.byKey(const Key('unified_home_scroll')),
        );
        final scrollCtrl = scrollView.controller!;
        scrollCtrl.jumpTo(240.0);
        await tester.pump();
        expect(scrollCtrl.offset, greaterThan(200.0));

        // Pulsar Arriba desde la primera fila debajo del Hero -> vuelve al Hero
        // y restaura el scroll a 0.0 mostrando el Hero Banner completo.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();

        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          startsWith('HomeHeroPrimaryCta_'),
        );
        expect(scrollCtrl.offset, 0.0);

        // Drenar timer de actualización de startup en PlayerScreen (6s).
        await tester.pump(const Duration(seconds: 7));
      },
    );
  });
}
