import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/sport_news_item.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/live_movies_epg_service.dart';
import 'package:kroma_tv/data/services/sports_events_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/startup_splash_gate.dart';
import 'package:kroma_tv/features/home/unified_home_view.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer()
      : super(
          configuration: const PlayerConfiguration(
            title: 'StartupCompleteHomePreloadTest',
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

class _OrderedSplashController extends KromaController {
  final KromaAppState initial;
  final List<String> trace;
  final Completer<void>? moviesGate;
  final Completer<void>? seriesGate;
  final Completer<void>? epgWindowGate;
  int moviesCalls = 0;
  int seriesCalls = 0;
  int epgWindowCalls = 0;
  int engineCalls = 0;
  final List<bool> startupGateTransitions = [];
  int enrichMovieCalls = 0;
  int enrichSeriesCalls = 0;

  _OrderedSplashController(
    this.initial, {
    required this.trace,
    this.moviesGate,
    this.seriesGate,
    this.epgWindowGate,
  });

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initial;
  }

  @override
  void setStartupGateActive(bool active) {
    startupGateTransitions.add(active);
    super.setStartupGateActive(active);
  }

  @override
  Future<void> ensureMoviesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    moviesCalls++;
    trace.add('movies:start');
    if (moviesGate != null) await moviesGate!.future;
    trace.add('movies:done');
  }

  @override
  Future<void> ensureSeriesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    seriesCalls++;
    trace.add('series:start');
    if (seriesGate != null) await seriesGate!.future;
    trace.add('series:done');
  }

  @override
  Future<void> ensureEpgWindowLoaded() async {
    epgWindowCalls++;
    trace.add('epgWindow:start');
    if (epgWindowGate != null) await epgWindowGate!.future;
    trace.add('epgWindow:done');
  }

  @override
  Future<void> ensurePlayerEngineReady() async {
    engineCalls++;
  }

  @override
  Future<VodItem> enrichMovieIfNeeded(
    VodItem movie, {
    bool fetchDetailPlot = false,
  }) async {
    enrichMovieCalls++;
    return movie;
  }

  @override
  Future<SeriesSummary> enrichSeriesIfNeeded(
    SeriesSummary series, {
    bool fetchCastIfMissing = false,
  }) async {
    enrichSeriesCalls++;
    return series;
  }
}

class _TracingSportsScheduleNotifier extends SportsScheduleNotifier {
  final SportsScheduleState initial;
  final List<String> trace;
  final Future<void> Function()? onEnsure;
  int ensureCalls = 0;
  bool? lastFullWeek;
  bool? lastAwaitFresh;

  _TracingSportsScheduleNotifier(
    this.initial, {
    required this.trace,
    this.onEnsure,
  });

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
    trace.add('sports:start');
    if (onEnsure != null) await onEnsure!();
    trace.add('sports:done');
  }
}

class _TracingSportsNewsNotifier extends SportsNewsNotifier {
  final SportsNewsState initial;
  int ensureCalls = 0;

  _TracingSportsNewsNotifier(this.initial);

  @override
  SportsNewsState build() => initial;

  @override
  Future<void> ensureLoaded() async {
    ensureCalls++;
  }
}

class _TracingLiveMoviesNotifier extends HomeLiveMoviesNotifier {
  final HomeLiveMoviesState initial;
  final List<String> trace;
  final Future<void> Function(bool awaitEnrichment)? onEnsure;
  int ensureCalls = 0;
  bool? lastAwaitEnrichment;

  _TracingLiveMoviesNotifier(
    this.initial, {
    required this.trace,
    this.onEnsure,
  });

  @override
  HomeLiveMoviesState build() => initial;

  @override
  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {
    ensureCalls++;
    lastAwaitEnrichment = awaitEnrichment;
    trace.add('liveMovies:start');
    if (onEnsure != null) await onEnsure!(awaitEnrichment);
    trace.add('liveMovies:done');
  }
}

class _FakeSportsEventsService extends SportsEventsService {
  final SportsScheduleSnapshot? cachedSnapshot;
  final Future<SportsScheduleSnapshot> Function() onLoadEvents;
  final Future<List<SportEvent>> Function(List<SportEvent> events)?
      onEnrichLogos;
  int loadEventsCalls = 0;
  int enrichLogosCalls = 0;

  _FakeSportsEventsService({
    this.cachedSnapshot,
    required this.onLoadEvents,
    this.onEnrichLogos,
  });

  @override
  bool get dynamicLogoLookupEnabled => true;

  @override
  Future<SportsScheduleSnapshot?> loadCachedEvents({
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    Duration maxAge = const Duration(hours: 6),
  }) async =>
      cachedSnapshot;

  @override
  Future<SportsScheduleSnapshot> loadEvents({
    required List<Channel> channels,
    required Map<String, List<EpgProgram>> sportsEpgWindowMap,
    bool forceRefreshApi = false,
  }) async {
    loadEventsCalls++;
    return onLoadEvents();
  }

  @override
  Future<List<SportEvent>> enrichMissingLogosDynamically(
    List<SportEvent> events,
  ) async {
    enrichLogosCalls++;
    if (onEnrichLogos != null) {
      return onEnrichLogos!(events);
    }
    return List<SportEvent>.of(events);
  }
}

class _GatedLiveMoviesRepo extends IptvRepository {
  final Completer<void> channelsGate;
  final Completer<void> channelsStarted = Completer<void>();
  int channelLookupCalls = 0;
  final List<Channel> stubChannels;

  _GatedLiveMoviesRepo(
    AppDatabase db, {
    required this.channelsGate,
    required this.stubChannels,
  }) : super(db: db);

  @override
  Future<List<Channel>> getChannelsMatchingEpgKeys({
    required Set<String> exactTvgIds,
    required Set<String> normalizedKeys,
    int? playlistId,
  }) async {
    channelLookupCalls++;
    if (!channelsStarted.isCompleted) channelsStarted.complete();
    await channelsGate.future;
    return stubChannels;
  }
}

class _PrewarmTrackingRepo extends IptvRepository {
  final List<String> events = [];

  _PrewarmTrackingRepo(AppDatabase db) : super(db: db);

  @override
  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) async {
    final res = await super.getVodHomeData(type, playlistId: playlistId);
    events.add(type == MediaContentType.movie ? 'moviesFull' : 'seriesFull');
    return res;
  }
}

class _PrewarmConfigurableController extends KromaController {
  final Duration prewarmInitial;
  final Duration postSplashDelay;
  final Duration prewarmStep;

  _PrewarmConfigurableController({
    required this.prewarmInitial,
    required this.postSplashDelay,
    required this.prewarmStep,
  });

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = true;
    debugUseMobileUiOverride = false;
    debugIsDesktopOverride = true;
    debugPrewarmInitialDelayOverride = prewarmInitial;
    debugPostSplashPrewarmDelayOverride = postSplashDelay;
    debugPrewarmStepDelayOverride = prewarmStep;
    debugDeferredLoadDelay = const Duration(seconds: 30);
    return super.build();
  }
}

SportEvent _makeEvent(
  String id, {
  String? homeLogoUrl,
  String? awayLogoUrl,
}) {
  final now = DateTime.now().toUtc();
  return SportEvent(
    id: id,
    sport: SportKind.football,
    source: SportEventSource.espn,
    competition: 'LaLiga EA Sports',
    title: 'Real Madrid vs Barcelona',
    homeTeam: 'Real Madrid',
    awayTeam: 'Barcelona',
    homeLogoUrl: homeLogoUrl,
    awayLogoUrl: awayLogoUrl,
    startTimeUtc: now.subtract(const Duration(minutes: 15)),
    endTimeUtc: now.add(const Duration(minutes: 90)),
    status: SportEventStatus.live,
    searchQuery: 'Real Madrid Barcelona',
  );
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

  group('1. KromaStartupGate: orden Fase 2, ResizeImage keys exactas y timeout acotado', () {
    testWidgets(
      'ejecuta ensureMoviesLoaded + ensureSeriesLoaded + ensureEpgWindowLoaded ANTES de homeLiveMovies, usa awaitFresh: true en Deportes y acota feeds lentos',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final trace = <String>[];
        final moviesGate = Completer<void>();
        final seriesGate = Completer<void>();
        final epgWindowGate = Completer<void>();
        final hangingSports = Completer<void>();
        final hangingLiveMovies = Completer<void>();

        final ctrl = _OrderedSplashController(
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
          trace: trace,
          moviesGate: moviesGate,
          seriesGate: seriesGate,
          epgWindowGate: epgWindowGate,
        );
        final sports = _TracingSportsScheduleNotifier(
          SportsScheduleState(),
          trace: trace,
          onEnsure: () => hangingSports.future,
        );
        final news = _TracingSportsNewsNotifier(const SportsNewsState());
        final liveMovies = _TracingLiveMoviesNotifier(
          const HomeLiveMoviesState(),
          trace: trace,
          onEnsure: (_) => hangingLiveMovies.future,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(() => sports),
              sportsNewsProvider.overrideWith(() => news),
              homeLiveMoviesProvider.overrideWith(() => liveMovies),
            ],
            child: const MaterialApp(
              home: KromaStartupGate(
                maxWait: Duration(seconds: 12),
                debugExternalFeedTimeout: Duration(milliseconds: 220),
                debugSkipImagePrecache: true,
                child: Scaffold(body: Center(child: Text('HOME_READY'))),
              ),
            ),
          ),
        );
        await tester.pump();

        // Gate activo en el controlador y bloque SQLite local + Deportes en marcha.
        expect(ctrl.startupGateTransitions, [true]);
        expect(ctrl.moviesCalls, 1);
        expect(ctrl.seriesCalls, 1);
        expect(ctrl.epgWindowCalls, 1);
        expect(sports.ensureCalls, 1);
        expect(sports.lastFullWeek, isTrue);
        expect(sports.lastAwaitFresh, isTrue);
        // Live Movies aún no ha empezado porque SQLite local sigue en curso.
        expect(liveMovies.ensureCalls, 0);

        moviesGate.complete();
        seriesGate.complete();
        await tester.pump();
        // Sigue esperando a ensureEpgWindowLoaded antes de lanzar Live Movies.
        expect(liveMovies.ensureCalls, 0);

        epgWindowGate.complete();
        await tester.pump();
        await tester.pump();
        expect(liveMovies.ensureCalls, 1);
        expect(liveMovies.lastAwaitEnrichment, isTrue);

        final moviesDoneIdx = trace.indexOf('movies:done');
        final seriesDoneIdx = trace.indexOf('series:done');
        final epgDoneIdx = trace.indexOf('epgWindow:done');
        final liveMoviesStartIdx = trace.indexOf('liveMovies:start');
        expect(liveMoviesStartIdx, greaterThan(moviesDoneIdx));
        expect(liveMoviesStartIdx, greaterThan(seriesDoneIdx));
        expect(liveMoviesStartIdx, greaterThan(epgDoneIdx));

        // Los feeds lentos quedan acotados por debugExternalFeedTimeout (220ms),
        // desbloquean sin esperar 12s y liberan el flag de startup gate.
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pumpAndSettle();

        expect(find.text('HOME_READY'), findsOneWidget);
        expect(ctrl.startupGateTransitions, [true, false]);
      },
    );

    testWidgets(
      'precarga claves exactas ResizeImage + CachedNetworkImageProvider (Hero, Continue, Live Movies con preferredLandscapeArt, logos de canales, Top Movies y Top Series)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.5;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        final channels = [
          for (var i = 1; i <= 5; i++)
            Channel(
              id: i,
              playlistId: 1,
              channelNumber: i,
              name: 'Canal $i HD',
              normalizedName: 'canal $i',
              groupName: 'Generalistas',
              logoUrl: 'https://img.example.com/logo_$i.png',
              streamUrl: 'https://iptv.example.com/ch_$i.ts',
            ),
        ];
        final continueItems = [
          for (var i = 1; i <= 3; i++)
            VodItem(
              id: 10 + i,
              playlistId: 1,
              contentType: MediaContentType.movie,
              title: 'Continue $i',
              cleanTitle: 'Continue $i',
              normalizedTitle: 'continue $i',
              groupName: 'Cine',
              streamUrl: 'https://vod.example.com/c$i.mp4',
              posterUrl: 'https://img.example.com/cw_poster_$i.jpg',
              backdropUrl: 'https://img.example.com/cw_bg_$i.jpg',
              resumePositionSec: 400,
              durationSec: 3600,
              lastWatchedMs: 1700000000000 + i,
            ),
        ];
        final topMovies = [
          for (var i = 1; i <= 5; i++)
            VodItem(
              id: 100 + i,
              playlistId: 1,
              contentType: MediaContentType.movie,
              title: 'Movie $i',
              cleanTitle: 'Movie $i',
              normalizedTitle: 'movie $i',
              groupName: 'Acción',
              streamUrl: 'https://vod.example.com/m$i.mp4',
              posterUrl: 'https://img.example.com/top_movie_p$i.jpg',
              backdropUrl: 'https://img.example.com/top_movie_bg$i.jpg',
              rating: 8.5,
              rankScore: 9.0 - i * 0.1,
            ),
        ];
        final topSeries = [
          for (var i = 1; i <= 5; i++)
            SeriesSummary(
              playlistId: 1,
              seriesName: 'Series $i',
              normalizedTitle: 'series $i',
              groupName: 'Drama',
              posterUrl: 'https://img.example.com/top_series_p$i.jpg',
              backdropUrl: 'https://img.example.com/top_series_bg$i.jpg',
              rating: 8.7,
              rankScore: 9.1 - i * 0.1,
              seasonCount: 2,
              episodeCount: 16,
            ),
        ];
        final liveMoviesList = [
          for (var i = 1; i <= 4; i++)
            LiveMovieOnTv(
              channel: channels.first,
              program: EpgProgram(
                epgChannelId: 'ch1.es',
                normalizedChannelKey: 'canal 1',
                title: 'Live Movie $i',
                startUtcMs: nowUtc
                    .subtract(const Duration(minutes: 15))
                    .millisecondsSinceEpoch,
                endUtcMs: nowUtc
                    .add(const Duration(minutes: 75))
                    .millisecondsSinceEpoch,
              ),
              cleanTitle: 'Live Movie $i',
              isLive: true,
              posterUrl: 'https://img.example.com/live_poster_$i.jpg',
              backdropUrl: 'https://img.example.com/live_backdrop_$i.jpg',
              imdbRating: 8.2,
            ),
        ];

        final trace = <String>[];
        final ctrl = _OrderedSplashController(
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
            recentChannels: channels,
            visibleChannels: channels,
            movieHomeData: VodHomeData(
              continueWatching: continueItems,
              topMovies: topMovies,
            ),
            seriesHomeData: VodHomeData(topSeries: topSeries),
          ),
          trace: trace,
        );
        final sports = _TracingSportsScheduleNotifier(
          SportsScheduleState(),
          trace: trace,
        );
        final news = _TracingSportsNewsNotifier(
          SportsNewsState(
            items: [
              SportNewsItem(
                id: 'n1',
                headline: 'Titular',
                description: 'Desc',
                imageUrl: 'https://img.example.com/news_lead.jpg',
                sport: SportKind.football,
                categoryLabel: 'LaLiga',
                publishedAtUtc: nowUtc,
                sourceName: 'ESPN',
              ),
            ],
          ),
        );
        final liveMovies = _TracingLiveMoviesNotifier(
          HomeLiveMoviesState(movies: liveMoviesList),
          trace: trace,
        );

        final captured =
            <({ImageProvider<Object> provider, StartupPrecacheTarget target})>[];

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
                debugIsAndroidTvOverride: true,
                debugPrecacheTargetOverride: (provider, target) async {
                  captured.add((provider: provider, target: target));
                },
                child: const Scaffold(body: Center(child: Text('HOME_READY'))),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        expect(find.text('HOME_READY'), findsOneWidget);
        expect(captured.length, lessThanOrEqualTo(18));

        // 1. Hero backdrop en TV: screenW = 1280/1.5 = 853.33, dpr = 1.5 -> (853.33*1.5).round() = 1280
        final heroEntry = captured.firstWhere(
          (e) =>
              e.target.url == 'https://img.example.com/live_backdrop_1.jpg' &&
              e.target.memCacheWidth == 1280,
        );
        expect(heroEntry.target.maxWidthDiskCache, isNull);
        expect(
          heroEntry.provider,
          ResizeImage.resizeIfNeeded(
            1280,
            null,
            const CachedNetworkImageProvider(
              'https://img.example.com/live_backdrop_1.jpg',
            ),
          ),
        );

        // 2. Continue Watching en Android TV: memCacheWidth = 480, disk = null
        final cwEntry = captured.firstWhere(
          (e) => e.target.url.contains('cw_bg_'),
        );
        expect(cwEntry.target.memCacheWidth, 480);
        expect(cwEntry.target.maxWidthDiskCache, isNull);
        expect(
          cwEntry.provider,
          ResizeImage.resizeIfNeeded(
            480,
            null,
            CachedNetworkImageProvider(cwEntry.target.url),
          ),
        );

        // 3. Live Movies usa preferredLandscapeArt (backdrop, nunca poster) con
        //    cardW = 308, dpr = 1.5 -> (308 * 1.5).round().clamp(360, 520) = 462
        final liveCardEntries = captured.where(
          (e) =>
              e.target.url.contains('live_backdrop_') &&
              e.target.memCacheWidth == 462,
        );
        expect(liveCardEntries, isNotEmpty);
        expect(
          captured.any((e) => e.target.url.contains('live_poster_')),
          isFalse,
        );
        expect(liveCardEntries.first.target.maxWidthDiskCache, isNull);

        // 4. Logos de canales: 160x120 RAM + 160 disco (clave exacta de _HomeLiveChannelCard)
        final logoEntry = captured.firstWhere(
          (e) => e.target.url.contains('logo_'),
        );
        expect(logoEntry.target.memCacheWidth, 160);
        expect(logoEntry.target.memCacheHeight, 120);
        expect(logoEntry.target.maxWidthDiskCache, 160);
        expect(
          logoEntry.provider,
          ResizeImage.resizeIfNeeded(
            160,
            120,
            CachedNetworkImageProvider(logoEntry.target.url, maxWidth: 160),
          ),
        );

        // 5. Top Movies & Top Series (VodPosterCard Android): 220 RAM + 220 disco
        final movieEntry = captured.firstWhere(
          (e) => e.target.url.contains('top_movie_p'),
        );
        expect(movieEntry.target.memCacheWidth, 220);
        expect(movieEntry.target.maxWidthDiskCache, 220);
        expect(
          movieEntry.provider,
          ResizeImage.resizeIfNeeded(
            220,
            null,
            CachedNetworkImageProvider(movieEntry.target.url, maxWidth: 220),
          ),
        );

        final seriesEntry = captured.firstWhere(
          (e) => e.target.url.contains('top_series_p'),
        );
        expect(seriesEntry.target.memCacheWidth, 220);
        expect(seriesEntry.target.maxWidthDiskCache, 220);

        // 6. Sports News lead banner en TV: memCacheWidth = 480, disk = null
        final newsEntry = captured.firstWhere(
          (e) => e.target.url == 'https://img.example.com/news_lead.jpg',
        );
        expect(newsEntry.target.memCacheWidth, 480);
        expect(newsEntry.target.maxWidthDiskCache, isNull);
      },
    );
  });

  group('2. Deduplicación en vuelo y cero reconstrucciones espurias de logos', () {
    test(
      'SportsScheduleNotifier deduplica ensureLoaded concurrente para la misma playlist sin cancelar el refresco del splash y omite emisiones si no cambiaron logos',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final repo = IptvRepository(db: db);

        final fetchGate = Completer<void>();
        final fetchStarted = Completer<void>();
        final logoEnrichDone = Completer<void>();
        final eventWithoutLogos = _makeEvent('e1');

        final fakeService = _FakeSportsEventsService(
          onLoadEvents: () async {
            if (!fetchStarted.isCompleted) fetchStarted.complete();
            await fetchGate.future;
            return SportsScheduleSnapshot(
              events: [eventWithoutLogos],
              fetchedAtUtc: DateTime.now().toUtc(),
              apiAvailable: true,
            );
          },
          onEnrichLogos: (events) async {
            // Devuelve exactamente los mismos eventos sin cambiar logos.
            final copy = List<SportEvent>.of(events);
            if (!logoEnrichDone.isCompleted) logoEnrichDone.complete();
            return copy;
          },
        );

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            sportsEventsServiceProvider.overrideWithValue(fakeService),
            kromaControllerProvider.overrideWith(
              () => _OrderedSplashController(
                KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: 1,
                ),
                trace: [],
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(sportsScheduleProvider.notifier);

        // 1. Splash lanza ensureLoaded(fullWeek: true, awaitFresh: true).
        final splashFuture = notifier.ensureLoaded(
          fullWeek: true,
          awaitFresh: true,
        );
        await fetchStarted.future;
        expect(notifier.hasInFlightRefresh(fullWeek: false), isTrue);
        expect(notifier.hasInFlightRefresh(fullWeek: true), isTrue);

        // 2. UnifiedHomeView llama ensureLoaded(fullWeek: false) mientras el
        //    splash sigue en vuelo -> debe reutilizar la promesa sin cancelar.
        final homeFuture = notifier.ensureLoaded(fullWeek: false);

        // Liberamos el fetch del splash.
        fetchGate.complete();
        await Future.wait([splashFuture, homeFuture]);

        expect(fakeService.loadEventsCalls, 1);
        expect(notifier.hasInFlightRefresh(fullWeek: false), isFalse);
        expect(container.read(sportsScheduleProvider).events, hasLength(1));

        // 3. Esperamos al enriquecimiento de logos sin cambios -> NO debe emitir
        //    una nueva instancia de estado.
        var stateEmissionsAfterFresh = 0;
        final sub = container.listen<SportsScheduleState>(
          sportsScheduleProvider,
          (_, _) => stateEmissionsAfterFresh++,
        );
        addTearDown(sub.close);

        await logoEnrichDone.future;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(fakeService.enrichLogosCalls, 1);
        expect(stateEmissionsAfterFresh, 0);
      },
    );

    test(
      'SportsScheduleNotifier sí emite nuevo estado cuando enrichMissingLogosDynamically cambia un logo',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final repo = IptvRepository(db: db);

        final logoEnrichDone = Completer<void>();
        final eventWithoutLogos = _makeEvent('e_logo_change');
        final fakeService = _FakeSportsEventsService(
          onLoadEvents: () async => SportsScheduleSnapshot(
            events: [eventWithoutLogos],
            fetchedAtUtc: DateTime.now().toUtc(),
            apiAvailable: true,
          ),
          onEnrichLogos: (events) async {
            final updated = [
              _makeEvent(
                'e_logo_change',
                homeLogoUrl: 'https://img.example.com/rm.png',
              ),
            ];
            if (!logoEnrichDone.isCompleted) logoEnrichDone.complete();
            return updated;
          },
        );

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            sportsEventsServiceProvider.overrideWithValue(fakeService),
            kromaControllerProvider.overrideWith(
              () => _OrderedSplashController(
                KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: 1,
                ),
                trace: [],
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(sportsScheduleProvider.notifier)
            .ensureLoaded(fullWeek: true, awaitFresh: true);
        await logoEnrichDone.future;
        await _waitUntil(
          () =>
              container
                  .read(sportsScheduleProvider)
                  .events
                  .first
                  .homeLogoUrl ==
              'https://img.example.com/rm.png',
        );
        expect(
          container.read(sportsScheduleProvider).events.first.homeLogoUrl,
          'https://img.example.com/rm.png',
        );
      },
    );

    test(
      'SportsScheduleNotifier mantiene _activeRefreshFuture en stale-while-revalidate (!awaitFresh) para que Inicio no cancele el refresco en segundo plano',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final repo = IptvRepository(db: db);

        final bgFetchGate = Completer<void>();
        final bgFetchStarted = Completer<void>();
        final staleCached = SportsScheduleSnapshot(
          events: [_makeEvent('cached_1')],
          fetchedAtUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 25)),
          apiAvailable: true,
        );
        final fakeService = _FakeSportsEventsService(
          cachedSnapshot: staleCached,
          onLoadEvents: () async {
            if (!bgFetchStarted.isCompleted) bgFetchStarted.complete();
            await bgFetchGate.future;
            return SportsScheduleSnapshot(
              events: [_makeEvent('fresh_1')],
              fetchedAtUtc: DateTime.now().toUtc(),
              apiAvailable: true,
            );
          },
        );

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            sportsEventsServiceProvider.overrideWithValue(fakeService),
            kromaControllerProvider.overrideWith(
              () => _OrderedSplashController(
                KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: 1,
                ),
                trace: [],
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(sportsScheduleProvider.notifier);
        // Emite caché vieja de inmediato y deja fetchFresh() en vuelo en background.
        await notifier.ensureLoaded(fullWeek: true, awaitFresh: false);
        await bgFetchStarted.future;

        expect(container.read(sportsScheduleProvider).events.single.id, 'cached_1');
        expect(notifier.hasInFlightRefresh(fullWeek: false), isTrue);

        // Segunda llamada mientras el background fetch sigue en vuelo -> no relanza.
        await notifier.ensureLoaded(fullWeek: false, awaitFresh: false);
        expect(fakeService.loadEventsCalls, 1);

        // Al terminar el background fetch, actualiza a datos frescos y limpia flag.
        bgFetchGate.complete();
        await _waitUntil(() => !notifier.hasInFlightRefresh(fullWeek: false));
        expect(fakeService.loadEventsCalls, 1);
        expect(container.read(sportsScheduleProvider).events.single.id, 'fresh_1');
      },
    );

    test(
      'HomeLiveMoviesNotifier deduplica ensureLoaded concurrente para la misma playlist sin cancelar la petición del splash',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final channelsGate = Completer<void>();
        final ch = Channel(
          id: 1,
          playlistId: 1,
          channelNumber: 1,
          name: 'M+ Estrenos HD',
          normalizedName: 'm estrenos',
          groupName: 'Cine',
          tvgId: 'estrenos.es',
          streamUrl: 'https://iptv.example.com/live/1.ts',
        );
        final repo = _GatedLiveMoviesRepo(
          db,
          channelsGate: channelsGate,
          stubChannels: [ch],
        );
        final nowUtc = DateTime.now().toUtc();
        final movieProg = EpgProgram(
          epgChannelId: 'estrenos.es',
          normalizedChannelKey: 'm estrenos',
          title: 'Cine: Blade Runner (1982)',
          category: 'Cine',
          startUtcMs: nowUtc
              .subtract(const Duration(minutes: 20))
              .millisecondsSinceEpoch,
          endUtcMs:
              nowUtc.add(const Duration(minutes: 80)).millisecondsSinceEpoch,
        );

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _OrderedSplashController(
                KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: 1,
                  visibleChannels: [ch],
                  nowPlayingEpg: {'estrenos.es': movieProg},
                ),
                trace: [],
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(homeLiveMoviesProvider.notifier);

        // Splash inicia ensureLoaded(awaitEnrichment: true).
        final splashFuture = notifier.ensureLoaded(awaitEnrichment: true);
        await repo.channelsStarted.future;
        expect(notifier.hasInFlightRefresh, isTrue);

        // UnifiedHomeView llama ensureLoaded() en paralelo -> debe esperar
        // la petición en curso y NO disparar una segunda consulta SQLite.
        final homeFuture = notifier.ensureLoaded(awaitEnrichment: false);

        channelsGate.complete();
        await Future.wait([splashFuture, homeFuture]);

        expect(repo.channelLookupCalls, 1);
        expect(notifier.hasFreshData, isTrue);
      },
    );
  });

  group('3. KromaController: pausa prewarm durante splash y lo difiere tras desbloqueo', () {
    test(
      'setStartupGateActive(true) bloquea moviesFull/seriesFull y setStartupGateActive(false) los pospone hasta postSplashDelay',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Lista Test',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/list.m3u',
          ),
        );
        await db.replacePlaylistVodItems(plId, [
          VodItem(
            playlistId: plId,
            contentType: MediaContentType.movie,
            title: 'Dune (2021)',
            cleanTitle: 'Dune',
            normalizedTitle: 'dune',
            groupName: 'Cine',
            streamUrl: 'https://vod.example.com/dune.mp4',
            year: 2021,
            rating: 8.5,
            rankScore: 9.0,
          ),
          VodItem(
            playlistId: plId,
            contentType: MediaContentType.series,
            title: 'Dark S01E01',
            cleanTitle: 'Dark',
            normalizedTitle: 'dark',
            groupName: 'Drama',
            seriesName: 'Dark',
            seasonNumber: 1,
            episodeNumber: 1,
            streamUrl: 'https://vod.example.com/dark.mp4',
            year: 2017,
            rating: 8.8,
            rankScore: 9.1,
          ),
        ]);

        final repo = _PrewarmTrackingRepo(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _PrewarmConfigurableController(
                prewarmInitial: const Duration(milliseconds: 30),
                postSplashDelay: const Duration(milliseconds: 180),
                prewarmStep: const Duration(milliseconds: 15),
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

        // Marcamos startup gate activo y agendamos prewarm.
        ctrl.setStartupGateActive(true);
        ctrl.scheduleHomeBackgroundPrewarmForTesting();

        // Pasado con holgura prewarmInitial (30ms), NO debe haberse ejecutado nada.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(repo.events, isEmpty);

        // Al desbloquear el splash, pospone postSplashDelay (180ms) para no
        // competir con los primeros instantes en Inicio.
        ctrl.setStartupGateActive(false);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(repo.events, isEmpty);

        // Tras vencer postSplashDelay, el prewarm completa moviesFull y seriesFull.
        await _waitUntil(
          () =>
              repo.events.contains('moviesFull') &&
              repo.events.contains('seriesFull'),
        );
        expect(repo.events, containsAll(['moviesFull', 'seriesFull']));
      },
    );
  });

  group('4. Inicio: sin tormenta de enriquecimiento cuando metadataFetched ya es true', () {
    testWidgets(
      'UnifiedHomeView no fuerza enriquecimiento en tarjetas Top Movies/Series con metadataFetched: true aunque castNames sea null',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nowUtc = DateTime.now().toUtc();
        final movie = VodItem(
          id: 501,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Dune (2021)',
          cleanTitle: 'Dune',
          normalizedTitle: 'dune',
          groupName: 'Cine',
          streamUrl: 'https://vod.example.com/dune.mp4',
          posterUrl: null,
          metadataFetched: true,
          castNames: null,
          rating: 8.5,
          rankScore: 9.0,
        );
        final series = SeriesSummary(
          playlistId: 1,
          seriesName: 'Dark',
          normalizedTitle: 'dark',
          groupName: 'Drama',
          posterUrl: null,
          metadataFetched: true,
          castNames: null,
          rating: 8.8,
          rankScore: 9.2,
          seasonCount: 3,
          episodeCount: 26,
        );

        final ctrl = _OrderedSplashController(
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
            movieHomeData: VodHomeData(topMovies: [movie]),
            seriesHomeData: VodHomeData(topSeries: [series]),
          ),
          trace: [],
        );
        final sports = _TracingSportsScheduleNotifier(
          SportsScheduleState(lastUpdatedUtc: nowUtc),
          trace: [],
        );
        final liveMovies = _TracingLiveMoviesNotifier(
          HomeLiveMoviesState(lastUpdatedUtc: nowUtc),
          trace: [],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
              sportsScheduleProvider.overrideWith(() => sports),
              homeLiveMoviesProvider.overrideWith(() => liveMovies),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: UnifiedHomeView(
                  isMobile: false,
                  autoLoad: true,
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
        await tester.pump(const Duration(milliseconds: 500));

        // Ni películas ni series con metadataFetched: true deben pedir
        // enriquecimiento de cast en Inicio.
        expect(ctrl.enrichMovieCalls, 0);
        expect(ctrl.enrichSeriesCalls, 0);
      },
    );
  });
}
