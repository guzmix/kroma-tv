import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/epg_update_status.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/sport_news_item.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/live_movies_epg_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/startup_splash_gate.dart';
import 'package:kroma_tv/features/player_screen/widgets/groups_sidebar.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer()
      : super(
          configuration: const PlayerConfiguration(
            title: 'HomeStartupAndTvGroupSwitchTest',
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

class _InstrumentedRepo extends IptvRepository {
  final List<String> groupQueries = [];
  final List<String> prewarmEvents = [];
  final List<List<String>> syncedEpgBatches = [];
  EpgUpdateStatus epgStatus = const EpgUpdateStatus.never();
  int pendingDbCalls = 0;
  Future<void> Function(String groupKey)? onGroupQueryGate;

  _InstrumentedRepo(AppDatabase db) : super(db: db);

  @override
  Future<List<Channel>> getChannelsForGroup(
    String groupKey, {
    int? playlistId,
  }) async {
    groupQueries.add(groupKey);
    pendingDbCalls++;
    try {
      final gate = onGroupQueryGate;
      if (gate != null) {
        await gate(groupKey);
      }
      return await super.getChannelsForGroup(groupKey, playlistId: playlistId);
    } finally {
      pendingDbCalls--;
    }
  }

  @override
  Future<Map<String, EpgProgram>> getNowPlayingMap() async {
    pendingDbCalls++;
    try {
      return await super.getNowPlayingMap();
    } finally {
      pendingDbCalls--;
    }
  }

  @override
  Future<Map<String, List<EpgProgram>>> getEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) async {
    pendingDbCalls++;
    try {
      final result = await super.getEpgWindowMap(fromUtc, toUtc);
      prewarmEvents.add('epgWindow');
      return result;
    } finally {
      pendingDbCalls--;
    }
  }

  @override
  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) async {
    pendingDbCalls++;
    try {
      final result = await super.getVodHomeData(type, playlistId: playlistId);
      prewarmEvents.add(
        type == MediaContentType.movie ? 'moviesFull' : 'seriesFull',
      );
      return result;
    } finally {
      pendingDbCalls--;
    }
  }

  @override
  Future<EpgUpdateStatus> getEpgUpdateStatus() async => epgStatus;

  @override
  Future<int> syncEpgUrls(
    List<String> epgUrls, {
    String userAgent = AppConstants.defaultUserAgent,
    int offsetMinutes = 0,
    int? playlistId,
    void Function(ImportProgress progress)? onProgress,
  }) async {
    syncedEpgBatches.add(List<String>.from(epgUrls));
    epgStatus = EpgUpdateStatus(
      lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
      success: true,
      summary: '10 programas',
      programCount: 10,
      urlCount: epgUrls.length,
    );
    return 10;
  }
}

class _ConfigurableTestController extends KromaController {
  final bool skipBoot;
  final Duration? deferredDelayOverride;
  final Duration? prewarmInitialDelay;
  final Duration? prewarmStepDelay;
  final Duration? tvNavQuietWindow;
  final Duration? groupDebounce;

  _ConfigurableTestController({
    this.skipBoot = true,
    this.deferredDelayOverride,
    this.prewarmInitialDelay,
    this.prewarmStepDelay,
    this.tvNavQuietWindow,
    this.groupDebounce,
  });

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = skipBoot;
    debugUseMobileUiOverride = false;
    debugIsDesktopOverride = true;
    debugWaitVideoPlatformOverride = () async {};
    debugConfigureBaselineOverride = (_) async {};
    if (deferredDelayOverride != null) {
      debugDeferredLoadDelay = deferredDelayOverride!;
    }
    if (prewarmInitialDelay != null) {
      debugPrewarmInitialDelayOverride = prewarmInitialDelay;
    }
    if (prewarmStepDelay != null) {
      debugPrewarmStepDelayOverride = prewarmStepDelay;
    }
    if (tvNavQuietWindow != null) {
      debugTvNavQuietWindowOverride = tvNavQuietWindow;
    }
    if (groupDebounce != null) {
      debugGroupKeyboardDebounce = groupDebounce!;
    }
    return super.build();
  }
}

class _MutableStateController extends KromaController {
  final KromaAppState initial;

  _MutableStateController(this.initial);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initial;
  }

  void setTestState(KromaAppState next) {
    state = next;
  }

  @override
  Future<void> ensureMoviesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {}

  @override
  Future<void> ensureSeriesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {}

  @override
  Future<void> ensureEpgWindowLoaded() async {}

  @override
  Future<void> ensurePlayerEngineReady() async {}
}

class _StubSportsScheduleNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  final Future<void> Function() onEnsure;
  int ensureCalls = 0;
  bool? lastFullWeek;
  bool? lastAwaitFresh;

  _StubSportsScheduleNotifier(this.initial, {required this.onEnsure});

  @override
  SportsScheduleState build() => initial;

  @override
  Future<void> ensureLoaded({
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {
    ensureCalls++;
    lastFullWeek = fullWeek;
    lastAwaitFresh = awaitFresh;
    await onEnsure();
  }
}

class _StubSportsNewsNotifier extends SportsNewsNotifier {
  final SportsNewsState initial;
  final Future<void> Function() onEnsure;
  int ensureCalls = 0;

  _StubSportsNewsNotifier(this.initial, {required this.onEnsure});

  @override
  SportsNewsState build() => initial;

  @override
  Future<void> ensureLoaded() async {
    ensureCalls++;
    await onEnsure();
  }
}

class _StubLiveMoviesNotifier extends HomeLiveMoviesNotifier {
  final HomeLiveMoviesState initial;
  final Future<void> Function(bool awaitEnrichment) onEnsure;
  int ensureCalls = 0;

  _StubLiveMoviesNotifier(this.initial, {required this.onEnsure});

  @override
  HomeLiveMoviesState build() => initial;

  @override
  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {
    ensureCalls++;
    await onEnsure(awaitEnrichment);
  }
}

Future<int> _seedMultiGroupTvLibrary(
  AppDatabase db, {
  String? epgUrl,
}) async {
  final plId = await db.insertPlaylist(
    PlaylistSource(
      name: 'Lista TV',
      type: PlaylistType.m3uUrl,
      urlOrPath: 'https://iptv.example.com/tv.m3u',
      epgUrl: epgUrl,
    ),
  );

  final channels = <Channel>[];
  var chNum = 1;
  for (var g = 1; g <= 6; g++) {
    for (var c = 1; c <= 2; c++) {
      channels.add(
        Channel(
          playlistId: plId,
          channelNumber: chNum,
          name: 'Canal G${g}_$c',
          normalizedName: 'canal g$g $c',
          streamUrl: 'https://iptv.example.com/live/$chNum.ts',
          groupName: 'Grupo $g',
          tvgId: 'g${g}_$c.es',
        ),
      );
      chNum++;
    }
  }
  await db.replacePlaylistChannels(plId, channels);

  final nowUtc = DateTime.now().toUtc();
  await db.replaceEpgData(
    [
      EpgProgram(
        epgChannelId: 'g1_1.es',
        normalizedChannelKey: 'canal g1 1',
        title: 'Programa En Directo',
        startUtcMs:
            nowUtc.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
        endUtcMs:
            nowUtc.add(const Duration(minutes: 50)).millisecondsSinceEpoch,
      ),
    ],
    const {'canal g1 1': 'g1_1.es'},
  );

  await db.replacePlaylistVodItems(plId, [
    VodItem(
      playlistId: plId,
      contentType: MediaContentType.movie,
      title: 'Dune (2021)',
      cleanTitle: 'Dune',
      normalizedTitle: 'dune',
      groupName: 'Ciencia Ficción',
      platform: 'HBO Max',
      canonicalGenre: 'Ciencia Ficción',
      streamUrl: 'https://iptv.example.com/movie/dune.mp4',
      posterUrl: 'https://img.example.com/dune.jpg',
      year: 2021,
      rating: 8.5,
      rankScore: 8.9,
    ),
    VodItem(
      playlistId: plId,
      contentType: MediaContentType.series,
      title: 'Dark S01E01',
      cleanTitle: 'Dark',
      normalizedTitle: 'dark',
      groupName: 'Thriller',
      platform: 'Netflix',
      canonicalGenre: 'Thriller',
      streamUrl: 'https://iptv.example.com/series/dark_s1e1.mp4',
      posterUrl: 'https://img.example.com/dark.jpg',
      seriesName: 'Dark',
      seasonNumber: 1,
      episodeNumber: 1,
      year: 2017,
      rating: 8.8,
      rankScore: 9.1,
    ),
  ]);

  return plId;
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 4),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('1. TV group switch: debounce en teclado, flush con →/OK y scroll sin conflicto', () {
    test(
      'navegación rápida ↑/↓ por 5 grupos no cacheados actualiza selectedGroupKey al instante y lanza solo 1 consulta SQLite para el grupo final',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedMultiGroupTvLibrary(db);

        final repo = _InstrumentedRepo(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _ConfigurableTestController(
                skipBoot: true,
                deferredDelayOverride: const Duration(seconds: 30),
                groupDebounce: const Duration(milliseconds: 80),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.setActiveSection(AppSection.live);
        await ctrl.reloadLibrary(
          preferredPlaylistId: plId,
          forceExplicitPlaylistId: true,
        );
        ctrl.setFocusZone(GuideFocusZone.categories);

        // Empezamos en el primer grupo real o en groupAll; limpiamos contadores.
        final groups = container.read(kromaControllerProvider).groups;
        final startIdx = groups.indexWhere((g) => g.key == 'Grupo 1');
        expect(startIdx, greaterThanOrEqualTo(0));
        await ctrl.selectGroup('Grupo 1');
        ctrl.setFocusZone(GuideFocusZone.categories);
        repo.groupQueries.clear();

        // Pulsamos ↓ 5 veces seguidas por Grupo 2 -> Grupo 6 (todos sin caché).
        final expectedKeys = [
          'Grupo 2',
          'Grupo 3',
          'Grupo 4',
          'Grupo 5',
          'Grupo 6',
        ];
        for (final expectedKey in expectedKeys) {
          final moved = await ctrl.navigateGuideVertical(1);
          expect(moved, isTrue);
          expect(
            container.read(kromaControllerProvider).selectedGroupKey,
            expectedKey,
          );
          expect(
            container.read(kromaControllerProvider).focusZone,
            GuideFocusZone.categories,
          );
        }

        // Justo tras las 5 pulsaciones: 0 consultas SQLite disparadas todavía.
        expect(repo.groupQueries, isEmpty);

        // Tras expirar el debounce: exactamente 1 consulta para el grupo final.
        await _waitUntil(
          () =>
              container
                  .read(kromaControllerProvider)
                  .visibleChannels
                  .firstOrNull
                  ?.groupName ==
              'Grupo 6',
        );
        expect(repo.groupQueries, ['Grupo 6']);
        expect(
          container.read(kromaControllerProvider).focusZone,
          GuideFocusZone.categories,
        );

        // Revisitar Grupo 1 (ya en caché) responde en 0 ms con 0 consultas SQLite.
        repo.groupQueries.clear();
        await ctrl.selectGroup('Grupo 1', triggeredByKeyboard: true);
        expect(repo.groupQueries, isEmpty);
        expect(
          container.read(kromaControllerProvider).visibleChannels.first.groupName,
          'Grupo 1',
        );
      },
    );

    test(
      'pulsar → (navigateGuideHorizontal) o OK (confirmGuideSelection) sobre un grupo con carga debounced pendiente fuerza carga inmediata y pasa foco a channels',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedMultiGroupTvLibrary(db);

        final repo = _InstrumentedRepo(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _ConfigurableTestController(
                skipBoot: true,
                deferredDelayOverride: const Duration(seconds: 30),
                // Debounce deliberadamente largo (5s) para demostrar flush inmediato.
                groupDebounce: const Duration(seconds: 5),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.setActiveSection(AppSection.live);
        await ctrl.reloadLibrary(
          preferredPlaylistId: plId,
          forceExplicitPlaylistId: true,
        );
        await ctrl.selectGroup('Grupo 1');
        ctrl.setFocusZone(GuideFocusZone.categories);
        repo.groupQueries.clear();

        // Mover con ↓ a Grupo 2 (sin caché -> debounce 5s pendiente).
        expect(await ctrl.navigateGuideVertical(1), isTrue);
        expect(
          container.read(kromaControllerProvider).selectedGroupKey,
          'Grupo 2',
        );
        expect(repo.groupQueries, isEmpty);

        // Pulsar → inmediatamente: debe cancelar el debounce de 5s, cargar Grupo 2
        // al instante y mover el foco a GuideFocusZone.channels con los canales de Grupo 2.
        final swRight = Stopwatch()..start();
        ctrl.navigateGuideHorizontal(1);
        await _waitUntil(
          () =>
              container.read(kromaControllerProvider).focusZone ==
              GuideFocusZone.channels,
          timeout: const Duration(seconds: 2),
        );
        swRight.stop();
        expect(swRight.elapsed, lessThan(const Duration(seconds: 2)));
        expect(repo.groupQueries, ['Grupo 2']);
        expect(
          container.read(kromaControllerProvider).visibleChannels.first.groupName,
          'Grupo 2',
        );

        // Volver a categories, mover a Grupo 3 (sin caché -> debounce 5s) y pulsar OK/Enter.
        ctrl.navigateGuideHorizontal(-1);
        expect(
          container.read(kromaControllerProvider).focusZone,
          GuideFocusZone.categories,
        );
        repo.groupQueries.clear();
        expect(await ctrl.navigateGuideVertical(1), isTrue);
        expect(
          container.read(kromaControllerProvider).selectedGroupKey,
          'Grupo 3',
        );
        expect(repo.groupQueries, isEmpty);

        final swOk = Stopwatch()..start();
        await ctrl.confirmGuideSelection();
        swOk.stop();

        expect(swOk.elapsed, lessThan(const Duration(seconds: 2)));
        expect(repo.groupQueries, ['Grupo 3']);
        final afterOk = container.read(kromaControllerProvider);
        expect(afterOk.focusZone, GuideFocusZone.channels);
        expect(afterOk.visibleChannels.first.groupName, 'Grupo 3');
      },
    );

    test(
      'con consulta lenta en vuelo de grupo A no cacheado, saltar al grupo B cacheado y pulsar → / OK / Tab entra en channels de inmediato sin esperar ni dejarse sobreescribir por A',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedMultiGroupTvLibrary(db);

        final repo = _InstrumentedRepo(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _ConfigurableTestController(
                skipBoot: true,
                deferredDelayOverride: const Duration(seconds: 30),
                groupDebounce: const Duration(milliseconds: 10),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.setActiveSection(AppSection.live);
        await ctrl.reloadLibrary(
          preferredPlaylistId: plId,
          forceExplicitPlaylistId: true,
        );

        // Pre-cacheamos Grupo 1 (será nuestro grupo B cacheado en ruta 0ms).
        await ctrl.selectGroup('Grupo 1');
        ctrl.setFocusZone(GuideFocusZone.categories);
        repo.groupQueries.clear();

        // Bloqueamos la consulta de Grupo 2 (grupo A no cacheado) con un Completer.
        final slowGroupAGate = Completer<void>();
        final groupAStarted = Completer<void>();
        repo.onGroupQueryGate = (groupKey) async {
          if (groupKey == 'Grupo 2') {
            if (!groupAStarted.isCompleted) groupAStarted.complete();
            await slowGroupAGate.future;
          }
        };

        // 1. Disparamos carga de Grupo 2 (T1) y esperamos a que la consulta SQLite
        // esté efectivamente en vuelo.
        await ctrl.navigateGuideVertical(1);
        expect(
          container.read(kromaControllerProvider).selectedGroupKey,
          'Grupo 2',
        );
        await groupAStarted.future;
        expect(repo.pendingDbCalls, 1);

        // 2. Saltamos hacia arriba a Grupo 1 (T2, ya cacheado -> ruta 0 ms) mientras
        // T1 (Grupo 2) sigue bloqueado en vuelo.
        await ctrl.navigateGuideVertical(-1);
        final onCachedB = container.read(kromaControllerProvider);
        expect(onCachedB.selectedGroupKey, 'Grupo 1');
        expect(onCachedB.visibleChannels.first.groupName, 'Grupo 1');
        expect(onCachedB.focusZone, GuideFocusZone.categories);

        // 3a. Pulsar → entra inmediatamente en channels (sin esperar a slowGroupAGate).
        ctrl.navigateGuideHorizontal(1);
        expect(
          container.read(kromaControllerProvider).focusZone,
          GuideFocusZone.channels,
        );
        expect(
          container.read(kromaControllerProvider).visibleChannels.first.groupName,
          'Grupo 1',
        );

        // 3b. Volver a categories y pulsar OK también entra inmediatamente en channels.
        ctrl.setFocusZone(GuideFocusZone.categories);
        await ctrl.confirmGuideSelection();
        expect(
          container.read(kromaControllerProvider).focusZone,
          GuideFocusZone.channels,
        );
        expect(
          container.read(kromaControllerProvider).visibleChannels.first.groupName,
          'Grupo 1',
        );

        // 3c. Volver a categories y pulsar Tab (cycleLiveFocusColumn) también entra inmediatamente.
        ctrl.setFocusZone(GuideFocusZone.categories);
        ctrl.cycleLiveFocusColumn();
        expect(
          container.read(kromaControllerProvider).focusZone,
          GuideFocusZone.channels,
        );
        expect(
          container.read(kromaControllerProvider).visibleChannels.first.groupName,
          'Grupo 1',
        );

        // 4. Cuando la consulta lenta T1 (Grupo 2) termina más tarde, NO debe
        // sobreescribir visibleChannels, selectedGroupKey ni focusZone.
        slowGroupAGate.complete();
        await _waitUntil(() => repo.pendingDbCalls == 0);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final finalState = container.read(kromaControllerProvider);
        expect(finalState.selectedGroupKey, 'Grupo 1');
        expect(finalState.focusZone, GuideFocusZone.channels);
        expect(finalState.visibleChannels.first.groupName, 'Grupo 1');
      },
    );

    testWidgets(
      'GroupsSidebar no dispara jumpTo(centered) en conflicto mientras se navega con teclado en categories, pero sí salta al abrir desde channels',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final groups = [
          const ChannelGroupSummary(
            key: AppConstants.groupAll,
            title: 'Todos los canales',
            channelCount: 60,
            isVirtual: true,
          ),
          for (var i = 1; i <= 25; i++)
            ChannelGroupSummary(
              key: 'Cat $i',
              title: 'Categoría $i',
              channelCount: 3,
            ),
        ];

        final ctrl = _MutableStateController(
          KromaAppState(
            isLoadingData: false,
            groups: groups,
            selectedGroupKey: 'Cat 1',
            focusZone: GuideFocusZone.categories,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(
                body: SizedBox(
                  height: 460,
                  child: Row(children: [GroupsSidebar()]),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final listView = tester.widget<ListView>(find.byType(ListView));
        final scrollCtrl = listView.controller!;
        expect(scrollCtrl.offset, 0.0);

        // Navegar con teclado dentro de categories a Cat 4 (visible dentro del
        // viewport): NO debe hacer jumpTo(centered) desplazando el offset.
        ctrl.setTestState(
          ctrl.state.copyWith(
            selectedGroupKey: 'Cat 4',
            focusZone: GuideFocusZone.categories,
            keyboardScrollNonce: ctrl.state.keyboardScrollNonce + 1,
          ),
        );
        await tester.pump();
        expect(scrollCtrl.offset, 0.0);

        // Cambio programático desde channels (p. ej. al abrir la guía desde un
        // canal de Cat 20): SÍ debe saltar con jumpTo para centrarlo.
        ctrl.setTestState(
          ctrl.state.copyWith(
            selectedGroupKey: 'Cat 20',
            focusZone: GuideFocusZone.channels,
          ),
        );
        await tester.pump();
        expect(scrollCtrl.offset, greaterThan(200.0));
      },
    );
  });

  group('2. KromaStartupGate: sin bloqueo en red externa + precarga de portadas de Inicio', () {
    testWidgets(
      'usa awaitFresh: true en Deportes, acota feeds externos lentos sin agotar maxWait y precarga Hero + portadas de raíles visibles con claves exactas en Android TV',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final hangingSports = Completer<void>();
        final hangingNews = Completer<void>();
        final hangingLiveMovies = Completer<void>();

        final continueMovies = [
          for (var i = 1; i <= 3; i++)
            VodItem(
              id: 100 + i,
              playlistId: 1,
              contentType: MediaContentType.movie,
              title: 'Continue $i',
              cleanTitle: 'Continue $i',
              normalizedTitle: 'continue $i',
              groupName: 'Películas',
              streamUrl: 'https://vod.example.com/c$i.mp4',
              posterUrl: 'https://img.example.com/continue_p$i.jpg',
              backdropUrl: 'https://img.example.com/continue_bg$i.jpg',
              resumePositionSec: 300,
              durationSec: 3600,
              lastWatchedMs: 1700000000000 + i,
            ),
        ];
        final topMovies = [
          for (var i = 1; i <= 8; i++)
            VodItem(
              id: 200 + i,
              playlistId: 1,
              contentType: MediaContentType.movie,
              title: 'Movie $i',
              cleanTitle: 'Movie $i',
              normalizedTitle: 'movie $i',
              groupName: 'Acción',
              canonicalGenre: 'Acción',
              streamUrl: 'https://vod.example.com/m$i.mp4',
              posterUrl: 'https://img.example.com/movie_p$i.jpg',
              backdropUrl: 'https://img.example.com/movie_bg$i.jpg',
              rating: 8.5,
              rankScore: 9.0 - i * 0.1,
            ),
        ];
        final topSeries = [
          for (var i = 1; i <= 8; i++)
            SeriesSummary(
              playlistId: 1,
              seriesName: 'Series $i',
              normalizedTitle: 'series $i',
              groupName: 'Drama',
              canonicalGenre: 'Drama',
              posterUrl: 'https://img.example.com/series_p$i.jpg',
              backdropUrl: 'https://img.example.com/series_bg$i.jpg',
              rating: 8.8,
              rankScore: 9.2 - i * 0.1,
              seasonCount: 2,
              episodeCount: 16,
            ),
        ];

        final liveMovieChannel = Channel(
          id: 50,
          playlistId: 1,
          channelNumber: 50,
          name: 'M+ Estrenos HD',
          normalizedName: 'm estrenos',
          groupName: 'Cine',
          logoUrl: 'https://img.example.com/ch_logo_50.png',
          streamUrl: 'https://iptv.example.com/live/50.ts',
        );
        final nowUtc = DateTime.now().toUtc();
        final liveMoviesList = [
          for (var i = 1; i <= 4; i++)
            LiveMovieOnTv(
              channel: liveMovieChannel,
              program: EpgProgram(
                epgChannelId: 'estrenos.es',
                normalizedChannelKey: 'm estrenos',
                title: 'Live Movie $i',
                startUtcMs: nowUtc
                    .subtract(const Duration(minutes: 20))
                    .millisecondsSinceEpoch,
                endUtcMs: nowUtc
                    .add(const Duration(minutes: 70))
                    .millisecondsSinceEpoch,
              ),
              cleanTitle: 'Live Movie $i',
              isLive: true,
              posterUrl: 'https://img.example.com/live_p$i.jpg',
              backdropUrl: 'https://img.example.com/live_bg$i.jpg',
              imdbRating: 8.1,
            ),
        ];

        final ctrl = _MutableStateController(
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
            visibleChannels: [liveMovieChannel],
            recentChannels: [liveMovieChannel],
            movieHomeData: VodHomeData(
              continueWatching: continueMovies,
              topMovies: topMovies,
            ),
            seriesHomeData: VodHomeData(
              topSeries: topSeries,
            ),
          ),
        );
        final sports = _StubSportsScheduleNotifier(
          SportsScheduleState(),
          onEnsure: () => hangingSports.future,
        );
        final news = _StubSportsNewsNotifier(
          SportsNewsState(
            items: [
              SportNewsItem(
                id: 'news_1',
                headline: 'Titular Deportes',
                description: 'Resumen',
                imageUrl: 'https://img.example.com/news_lead.jpg',
                sport: SportKind.football,
                categoryLabel: 'LaLiga',
                publishedAtUtc: nowUtc,
                sourceName: 'ESPN',
              ),
            ],
          ),
          onEnsure: () => hangingNews.future,
        );
        final liveMovies = _StubLiveMoviesNotifier(
          HomeLiveMoviesState(movies: liveMoviesList),
          onEnsure: (_) => hangingLiveMovies.future,
        );

        final precached = <StartupPrecacheTarget>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(() => sports),
              sportsNewsProvider.overrideWith(() => news),
              homeLiveMoviesProvider.overrideWith(() => liveMovies),
            ],
            child: MaterialApp(
              home: KromaStartupGate(
                maxWait: const Duration(seconds: 12),
                debugExternalFeedTimeout: const Duration(milliseconds: 200),
                debugIsAndroidTvOverride: true,
                debugPrecacheTargetOverride: (provider, target) async {
                  precached.add(target);
                },
                child: const Scaffold(body: Center(child: Text('HOME_READY'))),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(sports.ensureCalls, 1);
        expect(sports.lastFullWeek, isTrue);
        expect(sports.lastAwaitFresh, isTrue);

        // Antes de los 200ms de timeout externo sigue en splash.
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('HOME_READY'), findsNothing);

        // Al cumplirse el timeout corto de 200ms, Phase 2 termina sin esperar
        // 12s, ejecuta Phase 3 precargando Hero + portadas de raíles y desbloquea.
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pumpAndSettle();

        expect(find.text('HOME_READY'), findsOneWidget);

        // Precargó dentro del límite ampliado de RAM en Android TV (<= 18 URLs).
        expect(precached.length, greaterThanOrEqualTo(10));
        expect(precached.length, lessThanOrEqualTo(18));

        final urls = precached.map((p) => p.url).toList();
        // Incluye fondo del Hero, preferredLandscapeArt para Live Movies,
        // logos de canales y portadas VOD.
        expect(urls.any((u) => u.contains('live_bg')), isTrue);
        expect(urls.any((u) => u.contains('live_p')), isFalse);
        expect(urls.any((u) => u.contains('continue_bg')), isTrue);
        expect(urls.any((u) => u.contains('ch_logo_50')), isTrue);
        expect(urls.any((u) => u.contains('movie_p')), isTrue);
        expect(urls.any((u) => u.contains('series_p')), isTrue);

        // En Android TV todas las imágenes llevan memCacheWidth acotado y
        // las portadas VOD coinciden con VodPosterCard (220 RAM + 220 disco).
        for (final entry in precached) {
          expect(entry.memCacheWidth, isNotNull);
          expect(entry.memCacheWidth!, lessThanOrEqualTo(1280));
          if (entry.url.contains('movie_p') || entry.url.contains('series_p')) {
            expect(entry.memCacheWidth, 220);
            expect(entry.maxWidthDiskCache, 220);
          }
          if (entry.url.contains('ch_logo_50')) {
            expect(entry.memCacheWidth, 160);
            expect(entry.memCacheHeight, 120);
            expect(entry.maxWidthDiskCache, 160);
          }
        }
      },
    );
  });

  group('3. Consistencia entre getVodHomeDataLite y getVodHomeData (sin salto de catálogo)', () {
    test(
      'con >300 películas y >220 series, getVodHomeDataLite y getVodHomeData devuelven exactamente el mismo Top 25 y Hero del día',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Catálogo Grande',
            type: PlaylistType.xtream,
            urlOrPath: 'https://xtream.example.com',
          ),
        );

        const genres = [
          'Acción',
          'Thriller',
          'Ciencia Ficción',
          'Drama',
          'Comedia',
          'Animación',
        ];
        final items = <VodItem>[
          for (var i = 0; i < 340; i++)
            VodItem(
              playlistId: plId,
              contentType: MediaContentType.movie,
              title: 'Movie Catalog $i (2023)',
              cleanTitle: 'Movie Catalog $i',
              normalizedTitle: 'movie catalog $i',
              groupName: genres[i % genres.length],
              platform: i.isEven ? 'Netflix' : 'HBO Max',
              canonicalGenre: genres[i % genres.length],
              streamUrl: 'https://vod.example.com/m_$i.mp4',
              posterUrl: 'https://img.example.com/m_$i.jpg',
              backdropUrl: 'https://img.example.com/m_bg_$i.jpg',
              year: 2023,
              rating: 8.6 - (i * 0.005),
              rankScore: 9.2 - (i * 0.005),
            ),
          for (var i = 0; i < 260; i++)
            VodItem(
              playlistId: plId,
              contentType: MediaContentType.series,
              title: 'Series Catalog $i S01E01',
              cleanTitle: 'Series Catalog $i',
              normalizedTitle: 'series catalog $i',
              groupName: genres[i % genres.length],
              platform: i.isEven ? 'Netflix' : 'Apple TV+',
              canonicalGenre: genres[i % genres.length],
              streamUrl: 'https://vod.example.com/s_${i}_e1.mp4',
              posterUrl: 'https://img.example.com/s_$i.jpg',
              backdropUrl: 'https://img.example.com/s_bg_$i.jpg',
              seriesName: 'Series Catalog $i',
              seasonNumber: 1,
              episodeNumber: 1,
              year: 2023,
              rating: 8.8 - (i * 0.005),
              rankScore: 9.3 - (i * 0.005),
            ),
        ];
        await db.replacePlaylistVodItems(plId, items);

        final liteMovies = await db.getVodHomeDataLite(
          MediaContentType.movie,
          playlistId: plId,
        );
        final fullMovies = await db.getVodHomeData(
          MediaContentType.movie,
          playlistId: plId,
        );
        expect(liteMovies.topMovies, hasLength(25));
        expect(
          fullMovies.topMovies.map((m) => m.normalizedTitle).toList(),
          equals(liteMovies.topMovies.map((m) => m.normalizedTitle).toList()),
        );
        expect(
          fullMovies.heroMovies.map((m) => m.normalizedTitle).toList(),
          equals(liteMovies.heroMovies.map((m) => m.normalizedTitle).toList()),
        );

        final liteSeries = await db.getVodHomeDataLite(
          MediaContentType.series,
          playlistId: plId,
        );
        final fullSeries = await db.getVodHomeData(
          MediaContentType.series,
          playlistId: plId,
        );
        expect(liteSeries.topSeries, hasLength(25));
        expect(
          fullSeries.topSeries.map((s) => s.normalizedTitle).toList(),
          equals(liteSeries.topSeries.map((s) => s.normalizedTitle).toList()),
        );
        expect(
          fullSeries.heroSeries.map((s) => s.normalizedTitle).toList(),
          equals(liteSeries.heroSeries.map((s) => s.normalizedTitle).toList()),
        );

        // Además, al pasar en KromaController de liteOnly=true a liteOnly=false
        // en el mismo día y playlist, se conservan exactamente los mismos títulos
        // mientras se añaden las estanterías completas (géneros/plataformas).
        final repo = _InstrumentedRepo(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _ConfigurableTestController(
                skipBoot: true,
                deferredDelayOverride: const Duration(seconds: 30),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.reloadLibrary(
          preferredPlaylistId: plId,
          forceExplicitPlaylistId: true,
        );
        await ctrl.ensureMoviesLoaded(
          includeExplorerList: false,
          silent: true,
          liteOnly: true,
        );
        final topAfterLite = container
            .read(kromaControllerProvider)
            .movieHomeData
            .topMovies
            .map((m) => m.normalizedTitle)
            .toList();
        expect(topAfterLite, hasLength(25));

        await ctrl.ensureMoviesLoaded(
          includeExplorerList: false,
          silent: true,
          liteOnly: false,
        );
        final movieHomeAfterFull =
            container.read(kromaControllerProvider).movieHomeData;
        expect(
          movieHomeAfterFull.topMovies.map((m) => m.normalizedTitle).toList(),
          equals(topAfterLite),
        );
        expect(movieHomeAfterFull.movieGenreRows, isNotEmpty);
        expect(movieHomeAfterFull.platformCounts, isNotEmpty);
      },
    );
  });

  group('4. Retraso y cesión de prioridad del prewarm y auto-EPG diario frente a TV', () {
    test(
      'usa retardos por defecto seguros (prewarm 4s, auto-EPG diario 25s)',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final repo = _InstrumentedRepo(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _ConfigurableTestController(skipBoot: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        expect(
          ctrl.effectivePrewarmInitialDelayForTesting,
          const Duration(milliseconds: 4000),
        );
        expect(
          ctrl.effectiveDailyEpgDelayForTesting,
          const Duration(seconds: 25),
        );
      },
    );

    test(
      'el prewarm escalonado y el auto-EPG diario ceden prioridad mientras el usuario navega activamente en Live TV y se ejecutan al terminar',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        await _seedMultiGroupTvLibrary(
          db,
          epgUrl: 'https://epg.example.com/guide.xml.gz',
        );

        final repo = _InstrumentedRepo(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _ConfigurableTestController(
                skipBoot: false,
                deferredDelayOverride: const Duration(milliseconds: 40),
                prewarmInitialDelay: const Duration(milliseconds: 40),
                prewarmStepDelay: const Duration(milliseconds: 20),
                tvNavQuietWindow: const Duration(milliseconds: 220),
                groupDebounce: const Duration(milliseconds: 120),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Arranca boot real y espera a que termine la carga inicial.
        container.read(kromaControllerProvider);
        await _waitUntil(
          () => !container.read(kromaControllerProvider).isLoadingData,
        );

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.setActiveSection(AppSection.live);
        ctrl.setFocusZone(GuideFocusZone.categories);

        // Simulamos navegación activa en Live TV durante ~180ms (superando el
        // retardo de 40ms tanto del prewarm como del auto-EPG diario).
        repo.prewarmEvents.clear();
        repo.syncedEpgBatches.clear();

        await ctrl.navigateGuideVertical(1);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await ctrl.navigateGuideVertical(1);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await ctrl.navigateGuideVertical(1);

        // Mientras la navegación activa y la ventana de calma sigan vigentes,
        // ni el prewarm pesado (VOD full) ni el auto-EPG diario deben haberse ejecutado.
        expect(repo.prewarmEvents.contains('moviesFull'), isFalse);
        expect(repo.prewarmEvents.contains('seriesFull'), isFalse);
        expect(repo.syncedEpgBatches, isEmpty);

        // Cuando el usuario deja de navegar y pasa la ventana de calma,
        // ambos se reanudan automáticamente y completan sin consultas pendientes.
        await _waitUntil(
          () {
            final s = container.read(kromaControllerProvider);
            return repo.prewarmEvents.contains('moviesFull') &&
                repo.prewarmEvents.contains('seriesFull') &&
                repo.syncedEpgBatches.isNotEmpty &&
                !s.isSyncingEpg &&
                s.movieHomeData.topMovies.isNotEmpty &&
                s.seriesHomeData.topSeries.isNotEmpty &&
                repo.pendingDbCalls == 0;
          },
          timeout: const Duration(seconds: 4),
        );
        expect(repo.prewarmEvents, containsAll(['moviesFull', 'seriesFull']));
        expect(repo.syncedEpgBatches, hasLength(1));
      },
    );
  });
}
