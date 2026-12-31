import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/stream_metrics.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';
import 'package:kroma_tv/features/home/home_live_movies_provider.dart';
import 'package:kroma_tv/features/home/startup_splash_gate.dart';
import 'package:kroma_tv/features/player_screen/widgets/epg_timeline_grid.dart';
import 'package:kroma_tv/features/player_screen/widgets/groups_sidebar.dart';
import 'package:kroma_tv/features/player_screen/widgets/osd_channel_banner.dart';
import 'package:kroma_tv/features/player_screen/widgets/top_header_bar.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/vod/widgets/vod_catalog_view.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  final List<Media> openedMedia = [];
  bool stopped = false;

  _FakePlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'Test'));

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    if (playable is Media) {
      openedMedia.add(playable);
    }
  }

  @override
  Future<void> stop() async {
    stopped = true;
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

  @override
  Future<void> dispose() async {
    await super.dispose();
  }
}

/// Instrumented repository wrapping a real in-memory [AppDatabase] to verify
/// which queries run on the critical startup path vs. deferred/lazy paths.
class _TrackingRepository extends IptvRepository {
  int getNowPlayingCalls = 0;
  int getEpgWindowCalls = 0;
  int getVodCountsCalls = 0;
  int getVodGroupSummariesCalls = 0;
  int getVodHomeMoviesCalls = 0;
  int getVodHomeSeriesCalls = 0;
  int getVodHomeMoviesLiteCalls = 0;
  int getVodHomeSeriesLiteCalls = 0;
  int queryUnifiedMoviesCalls = 0;
  int queryUnifiedSeriesCalls = 0;
  Future<void> Function(MediaContentType type, int callIndex)? onVodHomeGate;
  Future<void> Function(int callIndex)? onUnifiedMoviesGate;
  Future<void> Function(int callIndex)? onUnifiedSeriesGate;

  _TrackingRepository(AppDatabase db) : super(db: db);

  @override
  Future<Map<String, EpgProgram>> getNowPlayingMap() {
    getNowPlayingCalls++;
    return super.getNowPlayingMap();
  }

  @override
  Future<Map<String, List<EpgProgram>>> getEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) {
    getEpgWindowCalls++;
    return super.getEpgWindowMap(fromUtc, toUtc);
  }

  @override
  Future<(int, int)> getVodCounts({int? playlistId}) {
    getVodCountsCalls++;
    return super.getVodCounts(playlistId: playlistId);
  }

  @override
  Future<List<ChannelGroupSummary>> getVodGroupSummaries(
    MediaContentType type, {
    int? playlistId,
  }) {
    getVodGroupSummariesCalls++;
    return super.getVodGroupSummaries(type, playlistId: playlistId);
  }

  @override
  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) async {
    final callIdx = type == MediaContentType.movie
        ? ++getVodHomeMoviesCalls
        : ++getVodHomeSeriesCalls;
    final gate = onVodHomeGate;
    if (gate != null) {
      await gate(type, callIdx);
    }
    return super.getVodHomeData(type, playlistId: playlistId);
  }

  @override
  Future<VodHomeData> getVodHomeDataLite(
    MediaContentType type, {
    int? playlistId,
  }) async {
    if (type == MediaContentType.movie) {
      getVodHomeMoviesLiteCalls++;
    } else {
      getVodHomeSeriesLiteCalls++;
    }
    return super.getVodHomeDataLite(type, playlistId: playlistId);
  }

  @override
  Future<List<VodItem>> queryUnifiedMovies({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) async {
    final callIdx = ++queryUnifiedMoviesCalls;
    final gate = onUnifiedMoviesGate;
    if (gate != null) {
      await gate(callIdx);
    }
    return super.queryUnifiedMovies(
      playlistId: playlistId,
      platform: platform,
      genre: genre,
      decadeId: decadeId,
      person: person,
      onlyFavorites: onlyFavorites,
      searchQuery: searchQuery,
      sortMode: sortMode,
      limit: limit,
    );
  }

  @override
  Future<List<SeriesSummary>> queryUnifiedSeries({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) async {
    final callIdx = ++queryUnifiedSeriesCalls;
    final gate = onUnifiedSeriesGate;
    if (gate != null) {
      await gate(callIdx);
    }
    return super.queryUnifiedSeries(
      playlistId: playlistId,
      platform: platform,
      genre: genre,
      decadeId: decadeId,
      person: person,
      onlyFavorites: onlyFavorites,
      searchQuery: searchQuery,
      sortMode: sortMode,
      limit: limit,
    );
  }
}

class _TestBootController extends KromaController {
  final Player fakePlayer;
  final Future<void> Function()? waitPlatform;
  final Future<void> Function(Player player)? configureBaseline;
  final bool? useMobileUi;
  final Duration deferredDelay;
  final bool skipBoot;

  _TestBootController({
    required this.fakePlayer,
    this.waitPlatform,
    this.configureBaseline,
    this.useMobileUi,
    this.deferredDelay = const Duration(milliseconds: 25),
    this.skipBoot = false,
  });

  @override
  KromaAppState build() {
    debugPlayerOverride = fakePlayer;
    debugSkipBoot = skipBoot;
    debugWaitVideoPlatformOverride = waitPlatform;
    debugConfigureBaselineOverride = configureBaseline;
    debugUseMobileUiOverride = useMobileUi;
    debugDeferredLoadDelay = deferredDelay;
    return super.build();
  }
}

class _MutableStateController extends KromaController {
  KromaAppState initialState;

  _MutableStateController(this.initialState);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initialState;
  }

  void setTestState(KromaAppState next) {
    state = next;
  }
}

Future<int> _seedSampleLibrary(AppDatabase db) async {
  final plId = await db.insertPlaylist(
    const PlaylistSource(
      name: 'Lista Principal',
      type: PlaylistType.m3uUrl,
      urlOrPath: 'https://iptv.example.com/playlist.m3u',
    ),
  );

  final nowMs = DateTime.now().millisecondsSinceEpoch;
  await db.replacePlaylistChannels(plId, [
    Channel(
      playlistId: plId,
      channelNumber: 1,
      name: 'La 1 HD',
      normalizedName: 'la 1',
      streamUrl: 'https://iptv.example.com/live/1.ts',
      groupName: 'Generalistas',
      tvgId: 'la1.es',
      isFavorite: true,
      lastWatchedMs: nowMs - 1000,
    ),
    Channel(
      playlistId: plId,
      channelNumber: 2,
      name: 'DAZN 1 FHD',
      normalizedName: 'dazn 1',
      streamUrl: 'https://iptv.example.com/live/2.ts',
      groupName: 'Deportes',
      tvgId: 'dazn1.es',
    ),
    Channel(
      playlistId: plId,
      channelNumber: 3,
      name: 'Canal Oculto',
      normalizedName: 'canal oculto',
      streamUrl: 'https://iptv.example.com/live/3.ts',
      groupName: 'Adultos',
    ),
  ]);

  final nowUtc = DateTime.now().toUtc();
  await db.replaceEpgData(
    [
      EpgProgram(
        epgChannelId: 'la1.es',
        normalizedChannelKey: 'la 1',
        title: 'Telediario',
        startUtcMs: nowUtc
            .subtract(const Duration(minutes: 15))
            .millisecondsSinceEpoch,
        endUtcMs: nowUtc
            .add(const Duration(minutes: 45))
            .millisecondsSinceEpoch,
      ),
      EpgProgram(
        epgChannelId: 'la1.es',
        normalizedChannelKey: 'la 1',
        title: 'Película de la noche',
        startUtcMs:
            nowUtc.add(const Duration(hours: 2)).millisecondsSinceEpoch,
        endUtcMs:
            nowUtc.add(const Duration(hours: 4)).millisecondsSinceEpoch,
      ),
    ],
    const {'la 1': 'la1.es'},
  );

  await db.replacePlaylistVodItems(plId, [
    const VodItem(
      playlistId: 0,
      contentType: MediaContentType.movie,
      title: 'Interstellar (2014)',
      cleanTitle: 'Interstellar',
      normalizedTitle: 'interstellar',
      groupName: 'Ciencia Ficción',
      platform: 'Netflix',
      canonicalGenre: 'Ciencia Ficción',
      streamUrl: 'https://iptv.example.com/movie/1.mp4',
      posterUrl: 'https://img.example.com/interstellar.jpg',
      year: 2014,
      rating: 8.7,
      rankScore: 9.1,
    ).copyWith(playlistId: plId),
    const VodItem(
      playlistId: 0,
      contentType: MediaContentType.series,
      title: 'Breaking Bad S01E01',
      cleanTitle: 'Breaking Bad',
      normalizedTitle: 'breaking bad',
      groupName: 'Drama',
      platform: 'Netflix',
      canonicalGenre: 'Drama',
      streamUrl: 'https://iptv.example.com/series/bb_s1e1.mp4',
      posterUrl: 'https://img.example.com/bb.jpg',
      seriesName: 'Breaking Bad',
      seasonNumber: 1,
      episodeNumber: 1,
      year: 2008,
      rating: 9.5,
      rankScore: 9.6,
    ).copyWith(playlistId: plId),
  ]);

  return plId;
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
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

  group('Phase 1: Non-blocking startup & silent background sync', () {
    test(
      '_boot() completes initial library load without blocking on video platform or configurePlayerBaseline',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        await _seedSampleLibrary(db);

        final repo = _TrackingRepository(db);
        final platformGate = Completer<void>();
        final baselineGate = Completer<void>();
        var baselineStarted = false;
        var baselineFinished = false;
        final fakePlatform = _FakePlatformPlayer();

        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: fakePlatform),
                waitPlatform: () => platformGate.future,
                configureBaseline: (_) async {
                  baselineStarted = true;
                  await baselineGate.future;
                  baselineFinished = true;
                },
                useMobileUi: false,
                deferredDelay: const Duration(milliseconds: 200),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Trigger provider build & microtask _boot().
        container.read(kromaControllerProvider);

        // Library must become usable while video engine platform/baseline are STILL pending.
        await _waitUntil(
          () => !container.read(kromaControllerProvider).isLoadingData,
        );
        final state = container.read(kromaControllerProvider);
        expect(state.isLoadingData, isFalse);
        expect(state.playlists, hasLength(1));
        expect(state.visibleChannels, hasLength(3));
        expect(state.nowPlayingEpg, isNotEmpty);
        expect(state.recentChannels, hasLength(1));
        expect(platformGate.isCompleted, isFalse);
        expect(baselineStarted, isFalse);
        expect(baselineFinished, isFalse);

        // Starting playback while baseline is pending must wait cleanly for baseline
        // before applying per-stream properties and opening the stream.
        final setProps = <String>[];
        container.read(kromaControllerProvider.notifier).debugPropertySetter =
            (k, v) => setProps.add(k);

        final playFuture = container
            .read(kromaControllerProvider.notifier)
            .playChannel(state.visibleChannels.first);

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(fakePlatform.openedMedia, isEmpty);

        // Release platform and baseline gates.
        platformGate.complete();
        await _waitUntil(() => baselineStarted);
        expect(fakePlatform.openedMedia, isEmpty);

        baselineGate.complete();
        await playFuture;
        expect(baselineFinished, isTrue);
        expect(setProps, contains('hwdec'));
        expect(fakePlatform.openedMedia, hasLength(1));
      },
    );

    test(
      'reloadLibrary(silent: true) never sets isLoadingData=true and preserves current user navigation',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        await _seedSampleLibrary(db);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: false,
                deferredDelay: const Duration(milliseconds: 20),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.reloadLibrary();
        await ctrl.selectGroup('Deportes');
        final deportesBefore = container.read(kromaControllerProvider);
        expect(deportesBefore.selectedGroupKey, 'Deportes');
        expect(deportesBefore.highlightedChannel?.name, 'DAZN 1 FHD');

        // Record every isLoadingData transition during silent refresh.
        final loadingHistory = <bool>[];
        final sub = container.listen<bool>(
          kromaControllerProvider.select((s) => s.isLoadingData),
          (_, next) => loadingHistory.add(next),
        );
        addTearDown(sub.close);

        await ctrl.reloadLibrary(silent: true, autoSelectFirstGroup: false);

        expect(loadingHistory, isNot(contains(true)));
        final after = container.read(kromaControllerProvider);
        expect(after.isLoadingData, isFalse);
        expect(after.selectedGroupKey, 'Deportes');
        expect(after.highlightedChannel?.name, 'DAZN 1 FHD');
      },
    );

    test(
      'AccountSyncNotifier._silentStartupSync uses silent=true when local playlists exist and cloud merges without replacement, and silent=false when empty or replaced',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        await _seedSampleLibrary(db);

        final nowIso = DateTime.now().toUtc().toIso8601String();
        String remoteEpoch = 'ep_same';
        final mock = MockClient((req) async {
          if (req.url.path == '/auth/v1/user') {
            return http.Response(jsonEncode({'id': 'uid-1'}), 200);
          }
          if (req.method == 'GET' &&
              req.url.path == '/rest/v1/user_account_state') {
            return http.Response(
              jsonEncode([
                {
                  'playlists': const [],
                  'favorite_channels': const [],
                  'hidden_groups': const ['CloudHidden'],
                  'recent_channels': const [],
                  'favorite_vods': const [],
                  'vod_progress': const [],
                  'sync_epoch': remoteEpoch,
                  'updated_at': nowIso,
                },
              ]),
              200,
            );
          }
          if (req.method == 'POST' &&
              req.url.path == '/rest/v1/user_account_state') {
            return http.Response('', 201);
          }
          return http.Response('unexpected', 500);
        });

        final sessionJson = jsonEncode({
          'user_id': 'uid-1',
          'email': 'test@kromatv.app',
          'access_token': 'tok-1',
          'refresh_token': 'ref-1',
          'expires_at_utc': DateTime.now()
              .toUtc()
              .add(const Duration(hours: 1))
              .toIso8601String(),
        });

        SharedPreferences.setMockInitialValues({
          'kroma_supabase_url_override': 'https://example.supabase.co',
          'kroma_supabase_anon_key_override': 'anon-key',
          'kroma_account_session_v1': sessionJson,
          'kroma_account_sync_epoch_v1': 'ep_same',
        });

        final calls = <({bool autoSelectFirstGroup, bool silent})>[];
        final container = ProviderContainer(
          overrides: [
            accountSyncProvider.overrideWith(
              () => AccountSyncNotifier(
                client: SupabaseAccountClient(httpClient: mock),
                db: db,
                reloadLibraryWithOptions: ({
                  required bool autoSelectFirstGroup,
                  required bool silent,
                }) async {
                  calls.add((
                    autoSelectFirstGroup: autoSelectFirstGroup,
                    silent: silent,
                  ));
                },
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(accountSyncProvider.notifier);
        // Wait for _restore() + automatic _silentStartupSync() to settle.
        await _waitUntil(() => calls.isNotEmpty);

        // Case 1: Same epoch, local playlists existed -> silent refresh without resetting group.
        expect(calls.last.silent, isTrue);
        expect(calls.last.autoSelectFirstGroup, isFalse);

        // Case 2: Remote epoch changed (full replacement from cloud) -> non-silent reset.
        calls.clear();
        remoteEpoch = 'ep_new_authoritative';
        await notifier.runSilentStartupSyncForTesting();
        expect(calls, hasLength(1));
        expect(calls.single.silent, isFalse);
        expect(calls.single.autoSelectFirstGroup, isTrue);

        // Case 3: Local had NO playlists before -> non-silent reset.
        final emptyDb = await AppDatabase.openInMemoryForTesting();
        addTearDown(emptyDb.closeForTesting);
        SharedPreferences.setMockInitialValues({
          'kroma_supabase_url_override': 'https://example.supabase.co',
          'kroma_supabase_anon_key_override': 'anon-key',
          'kroma_account_session_v1': sessionJson,
          'kroma_account_sync_epoch_v1': 'ep_new_authoritative',
        });
        final emptyCalls = <({bool autoSelectFirstGroup, bool silent})>[];
        final emptyContainer = ProviderContainer(
          overrides: [
            accountSyncProvider.overrideWith(
              () => AccountSyncNotifier(
                client: SupabaseAccountClient(httpClient: mock),
                db: emptyDb,
                reloadLibraryWithOptions: ({
                  required bool autoSelectFirstGroup,
                  required bool silent,
                }) async {
                  emptyCalls.add((
                    autoSelectFirstGroup: autoSelectFirstGroup,
                    silent: silent,
                  ));
                },
              ),
            ),
          ],
        );
        addTearDown(emptyContainer.dispose);
        emptyContainer.read(accountSyncProvider);
        await _waitUntil(() => emptyCalls.isNotEmpty);
        expect(emptyCalls.last.silent, isFalse);
        expect(emptyCalls.last.autoSelectFirstGroup, isTrue);
      },
    );
  });

  group('Phase 2: Lazy loading of EPG window & VOD catalog', () {
    test(
      'TV/Desktop reloadLibrary loads only Live TV critical path first, defers 30h EPG window, and loads Movies/Series on demand',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        await _seedSampleLibrary(db);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: false,
                deferredDelay: const Duration(milliseconds: 60),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.setActiveSection(AppSection.live);
        repo.getEpgWindowCalls = 0;
        await ctrl.reloadLibrary();

        // Immediately after reloadLibrary returns: Live TV is interactive,
        // heavy EPG window & VOD queries have NOT run yet.
        final immediate = container.read(kromaControllerProvider);
        expect(immediate.isLoadingData, isFalse);
        expect(immediate.visibleChannels, hasLength(3));
        expect(immediate.nowPlayingEpg, isNotEmpty);
        expect(immediate.recentChannels, hasLength(1));
        expect(immediate.epgWindowMap, isEmpty);
        expect(repo.getNowPlayingCalls, 1);
        expect(repo.getEpgWindowCalls, 0);
        expect(repo.getVodGroupSummariesCalls, 0);
        expect(repo.getVodHomeMoviesCalls, 0);
        expect(repo.getVodHomeSeriesCalls, 0);
        expect(repo.queryUnifiedMoviesCalls, 0);
        expect(repo.queryUnifiedSeriesCalls, 0);

        // After deferred post-frame task runs: 30h EPG window is populated,
        // but Movies & Series heavy queries STILL stay lazy (0 calls on Live TV).
        await _waitUntil(
          () => container.read(kromaControllerProvider).epgWindowMap.isNotEmpty,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(repo.getEpgWindowCalls, 1);
        expect(repo.getVodGroupSummariesCalls, 0);
        expect(repo.getVodHomeMoviesCalls, 0);
        expect(repo.getVodHomeSeriesCalls, 0);
        expect(repo.queryUnifiedMoviesCalls, 0);
        expect(repo.queryUnifiedSeriesCalls, 0);

        // Switching to Movies loads Movies home on demand, without loading Series.
        await ctrl.setActiveSection(AppSection.movies);
        final moviesState = container.read(kromaControllerProvider);
        expect(moviesState.movieHomeData.topMovies, isNotEmpty);
        expect(repo.getVodHomeMoviesCalls, 1);
        expect(repo.getVodHomeSeriesCalls, 0);
        expect(repo.queryUnifiedSeriesCalls, 0);

        // Switching to Series loads Series home on demand.
        await ctrl.setActiveSection(AppSection.series);
        final seriesState = container.read(kromaControllerProvider);
        expect(seriesState.seriesHomeData.topSeries, isNotEmpty);
        expect(repo.getVodHomeSeriesCalls, 1);

        // Switching back to Movies on the same day reuses cached home without re-querying.
        await ctrl.setActiveSection(AppSection.movies);
        expect(repo.getVodHomeMoviesCalls, 1);
      },
    );

    test(
      'Mobile reloadLibrary still exits loading immediately and hydrates VOD Home data in background for MobileHomeTab',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        await _seedSampleLibrary(db);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: true,
                deferredDelay: const Duration(milliseconds: 40),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.reloadLibrary();

        // First frame ready immediately without blocking on VOD queries.
        final immediate = container.read(kromaControllerProvider);
        expect(immediate.isLoadingData, isFalse);
        expect(immediate.isLoadingMovies, isTrue);
        expect(immediate.isLoadingSeries, isTrue);
        expect(repo.getVodHomeMoviesCalls, 0);
        expect(repo.getVodHomeSeriesCalls, 0);

        // Background task hydrates Movies & Series home data via lightweight
        // getVodHomeDataLite (0 full home scans, 0 30h EPG window on mobile boot).
        await _waitUntil(() {
          final s = container.read(kromaControllerProvider);
          return s.movieHomeData.topMovies.isNotEmpty &&
              s.seriesHomeData.topSeries.isNotEmpty &&
              !s.isLoadingMovies &&
              !s.isLoadingSeries;
        });

        expect(repo.getEpgWindowCalls, 0);
        expect(repo.getVodHomeMoviesLiteCalls, 1);
        expect(repo.getVodHomeSeriesLiteCalls, 1);
        expect(repo.getVodHomeMoviesCalls, 0);
        expect(repo.getVodHomeSeriesCalls, 0);
        // Explorer lists stay deferred until Movies/Series tabs request them.
        expect(repo.queryUnifiedMoviesCalls, 0);
        expect(repo.queryUnifiedSeriesCalls, 0);

        // Opening Movies tab transparently upgrades from lite -> full + explorer.
        await ctrl.ensureMoviesLoaded(includeExplorerList: true);
        expect(
          container.read(kromaControllerProvider).visibleMovies,
          isNotEmpty,
        );
        expect(repo.getVodHomeMoviesCalls, 1);
        expect(repo.queryUnifiedMoviesCalls, 1);
      },
    );
  });

  group('Phase 3: SQL single-scan summaries, safe indexes & UI ref.select isolation', () {
    test(
      'AppDatabase keeps version 9, installs safe composite indexes, and single-scan getGroupSummaries matches exact counts',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedSampleLibrary(db);
        await db.toggleGroupHidden('Adultos');

        final raw = await db.database;
        final version = (await raw.rawQuery('PRAGMA user_version'))
            .first['user_version'];
        expect(version, 9);

        final indexRows = await raw.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'index'",
        );
        final indexNames = indexRows.map((r) => r['name'] as String).toSet();
        expect(
          indexNames,
          containsAll([
            'idx_ch_pl_hidden_group',
            'idx_ch_pl_norm',
            'idx_epg_end_start',
            'idx_vod_type_genre_rank',
            'idx_vod_type_pl_genre_rank',
            'idx_vod_type_pl_platform_rank',
            'idx_vod_type_resume',
          ]),
        );

        final summaries = await db.getGroupSummaries(
          includeHidden: false,
          playlistId: plId,
        );
        final byKey = {for (final g in summaries) g.key: g};
        expect(byKey[AppConstants.groupFavorites]?.channelCount, 1);
        expect(byKey[AppConstants.groupRecents]?.channelCount, 1);
        expect(byKey[AppConstants.groupAll]?.channelCount, 3);
        expect(byKey['Generalistas']?.channelCount, 1);
        expect(byKey['Deportes']?.channelCount, 1);
        expect(byKey.containsKey('Adultos'), isFalse);

        final withHidden = await db.getGroupSummaries(
          includeHidden: true,
          playlistId: plId,
        );
        expect(
          withHidden.any((g) => g.key == 'Adultos' && g.isHidden),
          isTrue,
        );

        // Verify parallelized getVodHomeData populates movie & series shelves accurately.
        final movieHome = await db.getVodHomeData(
          MediaContentType.movie,
          playlistId: plId,
        );
        expect(movieHome.topMovies, hasLength(1));
        expect(movieHome.movieGenreRows.keys, contains('Ciencia Ficción'));
        expect(movieHome.movieGenreRows.keys, isNot(contains('Animación')));

        final seriesHome = await db.getVodHomeData(
          MediaContentType.series,
          playlistId: plId,
        );
        expect(seriesHome.topSeries, hasLength(1));
        expect(seriesHome.seriesGenreRows.keys, contains('Drama'));
      },
    );

    testWidgets(
      'TopHeaderBar and GroupsSidebar do not rebuild on high-frequency playbackPosition, buffering, or streamMetrics ticks',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ctrl = _MutableStateController(
          KromaAppState(
            isLoadingData: false,
            playlists: const [
              PlaylistSource(
                id: 1,
                name: 'Mi Lista',
                type: PlaylistType.m3uUrl,
                urlOrPath: 'https://iptv.example.com/a.m3u',
              ),
            ],
            activePlaylistId: 1,
            groups: const [
              ChannelGroupSummary(
                key: AppConstants.groupAll,
                title: 'Todos los canales',
                channelCount: 2,
                isVirtual: true,
              ),
              ChannelGroupSummary(
                key: 'Deportes',
                title: 'Deportes',
                channelCount: 2,
              ),
            ],
          ),
        );

        final rebuiltTypes = <Type>[];
        final prevHook = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element e, bool _) {
          rebuiltTypes.add(e.widget.runtimeType);
        };
        addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 1280,
                  height: 720,
                  child: Column(
                    children: [
                      TopHeaderBar(
                        onOpenPlaylists: () {},
                        onOpenSearch: () {},
                        onOpenShortcuts: () {},
                        isOsFullscreen: false,
                        onToggleOsFullscreen: () {},
                      ),
                      const Expanded(
                        child: Row(
                          children: [
                            GroupsSidebar(),
                            Expanded(child: SizedBox.shrink()),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        rebuiltTypes.clear();

        // Emit rapid playback ticks (position, buffering, metrics, toast).
        for (var sec = 1; sec <= 5; sec++) {
          ctrl.setTestState(
            ctrl.state.copyWith(
              playbackPosition: Duration(seconds: sec),
              isBuffering: sec.isOdd,
              streamMetrics: StreamMetrics(
                width: 1920,
                height: 1080,
                fps: 50,
                videoBitrateKbps: 3000 + sec * 100,
              ),
              statusToast: 'Tick $sec',
            ),
          );
          await tester.pump();
        }

        expect(rebuiltTypes, isNot(contains(TopHeaderBar)));
        expect(rebuiltTypes, isNot(contains(GroupsSidebar)));

        // Changing a relevant field (activeSection) must rebuild TopHeaderBar, not GroupsSidebar.
        rebuiltTypes.clear();
        ctrl.setTestState(
          ctrl.state.copyWith(activeSection: AppSection.movies),
        );
        await tester.pump();
        expect(rebuiltTypes, contains(TopHeaderBar));
        expect(rebuiltTypes, isNot(contains(GroupsSidebar)));

        // Changing selectedGroupKey must rebuild GroupsSidebar, not TopHeaderBar.
        rebuiltTypes.clear();
        ctrl.setTestState(
          ctrl.state.copyWith(selectedGroupKey: 'Deportes'),
        );
        await tester.pump();
        expect(rebuiltTypes, contains(GroupsSidebar));
        expect(rebuiltTypes, isNot(contains(TopHeaderBar)));
      },
    );

    testWidgets(
      'EpgTimelineGrid and OsdChannelBanner stay isolated from playbackPosition & streamMetrics ticks',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const sampleMovie = VodItem(
          id: 10,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Interstellar',
          cleanTitle: 'Interstellar',
          normalizedTitle: 'interstellar',
          groupName: 'Sci-Fi',
          streamUrl: 'https://iptv.example.com/movie/10.mp4',
          durationSec: 6000,
        );
        const sampleChannel = Channel(
          id: 1,
          playlistId: 1,
          channelNumber: 1,
          name: 'La 1 HD',
          normalizedName: 'la 1',
          streamUrl: 'https://iptv.example.com/live/1.ts',
          groupName: 'Generalistas',
        );

        final ctrl = _MutableStateController(
          KromaAppState(
            isLoadingData: false,
            visibleChannels: const [sampleChannel],
            highlightedChannel: sampleChannel,
            playingVod: sampleMovie,
            playbackPosition: const Duration(seconds: 10),
            playbackDuration: const Duration(seconds: 6000),
            isPlaying: true,
          ),
        );

        final rebuiltTypes = <Type>[];
        final prevHook = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element e, bool _) {
          rebuiltTypes.add(e.widget.runtimeType);
        };
        addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    const EpgTimelineGrid(),
                    OsdChannelBanner(
                      visible: true,
                      isOsFullscreen: false,
                      onToggleOsFullscreen: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        rebuiltTypes.clear();

        // Emit 5 seconds of VOD playback position + live bitrate/metrics ticks.
        for (var sec = 11; sec <= 15; sec++) {
          ctrl.setTestState(
            ctrl.state.copyWith(
              playbackPosition: Duration(seconds: sec),
              isBuffering: sec.isEven,
              streamMetrics: StreamMetrics(
                width: 1920,
                height: 1080,
                fps: 24,
                videoBitrateKbps: 2500 + sec * 50,
              ),
            ),
          );
          await tester.pump();
        }

        // Neither the heavy EPG grid nor the full OsdChannelBanner root rebuilds.
        expect(rebuiltTypes, isNot(contains(EpgTimelineGrid)));
        expect(rebuiltTypes, isNot(contains(OsdChannelBanner)));
      },
    );
  });

  group('QA regression checks: VOD race conditions & loading spinners', () {
    test(
      'Mobile Movies/Series tabs reload unified explorer list when silent sync or playlist switch interrupts in-flight load',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final pl1Id = await _seedSampleLibrary(db);

        final pl2Id = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Lista Secundaria',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/playlist2.m3u',
          ),
        );
        await db.replacePlaylistVodItems(pl2Id, [
          VodItem(
            playlistId: pl2Id,
            contentType: MediaContentType.series,
            title: 'Dark S01E01',
            cleanTitle: 'Dark',
            normalizedTitle: 'dark',
            groupName: 'Sci-Fi',
            platform: 'Netflix',
            canonicalGenre: 'Ciencia Ficción',
            streamUrl: 'https://iptv.example.com/series/dark_s1e1.mp4',
            seriesName: 'Dark',
            seasonNumber: 1,
            episodeNumber: 1,
            year: 2017,
            rating: 8.8,
            rankScore: 9.0,
          ),
        ]);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: true,
                deferredDelay: const Duration(milliseconds: 25),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        await ctrl.reloadLibrary(
          preferredPlaylistId: pl1Id,
          forceExplicitPlaylistId: true,
        );
        await _waitUntil(
          () => container
              .read(kromaControllerProvider)
              .movieHomeData
              .topMovies
              .isNotEmpty,
        );

        // User enters Mobile Movies tab while queryUnifiedMovies is still in flight.
        final firstMoviesExplorerGate = Completer<void>();
        final firstMoviesExplorerStarted = Completer<void>();
        repo.onUnifiedMoviesGate = (callIdx) async {
          if (callIdx == 1) {
            firstMoviesExplorerStarted.complete();
            await firstMoviesExplorerGate.future;
          }
        };

        ctrl.setMobileVodTabActive(movies: true, series: false);
        final inFlightMovies = ctrl.ensureMoviesLoaded(
          includeExplorerList: true,
        );
        await firstMoviesExplorerStarted.future;
        expect(
          container.read(kromaControllerProvider).isLoadingMovies,
          isTrue,
        );

        // Silent startup sync arrives and bumps _reloadToken, aborting call 1.
        await ctrl.reloadLibrary(silent: true, autoSelectFirstGroup: false);
        // Spinner stays up while visibleMovies is still empty and new load runs.
        expect(
          container.read(kromaControllerProvider).isLoadingMovies,
          isTrue,
        );

        // Complete the stale call 1 after reloadLibrary already invalidated it.
        firstMoviesExplorerGate.complete();
        await inFlightMovies;

        // Post-reload VOD task must reload with includeExplorerList: true.
        await _waitUntil(() {
          final s = container.read(kromaControllerProvider);
          return s.visibleMovies.isNotEmpty && !s.isLoadingMovies;
        });

        final afterSync = container.read(kromaControllerProvider);
        expect(afterSync.moviesTotalCount, greaterThan(0));
        expect(afterSync.visibleMovies.map((m) => m.cleanTitle), ['Interstellar']);
        expect(afterSync.isLoadingMovies, isFalse);

        // Now switch to Mobile Series tab and change playlist: visibleSeries must
        // repopulate for the new playlist instead of getting stuck empty.
        repo.onUnifiedMoviesGate = null;
        ctrl.setMobileVodTabActive(movies: false, series: true);
        await ctrl.ensureSeriesLoaded(includeExplorerList: true);
        expect(
          container.read(kromaControllerProvider).visibleSeries.first.seriesName,
          'Breaking Bad',
        );

        await ctrl.reloadLibrary(
          autoSelectFirstGroup: true,
          preferredPlaylistId: pl2Id,
          forceExplicitPlaylistId: true,
        );
        await _waitUntil(() {
          final s = container.read(kromaControllerProvider);
          return s.visibleSeries.isNotEmpty && !s.isLoadingSeries;
        });
        final afterPlSwitch = container.read(kromaControllerProvider);
        expect(afterPlSwitch.activePlaylistId, pl2Id);
        expect(afterPlSwitch.seriesTotalCount, 1);
        expect(afterPlSwitch.visibleSeries.map((s) => s.seriesName), ['Dark']);
        expect(afterPlSwitch.isLoadingSeries, isFalse);
      },
    );

    test(
      'Stale ensureMoviesLoaded / ensureSeriesLoaded finally blocks do not clear spinner of a newer reload',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedSampleLibrary(db);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: false,
                deferredDelay: const Duration(milliseconds: 20),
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
        await _waitUntil(
          () => container.read(kromaControllerProvider).moviesTotalCount > 0,
        );

        // --- Movies race ---
        final staleMovieGate = Completer<void>();
        final freshMovieGate = Completer<void>();
        final staleMovieStarted = Completer<void>();
        final freshMovieStarted = Completer<void>();
        repo.onVodHomeGate = (type, callIdx) async {
          if (type != MediaContentType.movie) return;
          if (callIdx == 1) {
            staleMovieStarted.complete();
            await staleMovieGate.future;
          } else if (callIdx == 2) {
            freshMovieStarted.complete();
            await freshMovieGate.future;
          }
        };

        final staleMovieFuture = ctrl.setActiveSection(AppSection.movies);
        await staleMovieStarted.future;
        expect(
          container.read(kromaControllerProvider).isLoadingMovies,
          isTrue,
        );

        // Trigger a new reload while staleMovieFuture is still pending.
        await ctrl.reloadLibrary(
          autoSelectFirstGroup: true,
          preferredPlaylistId: plId,
          forceExplicitPlaylistId: true,
        );
        await freshMovieStarted.future;
        expect(
          container.read(kromaControllerProvider).isLoadingMovies,
          isTrue,
        );

        // Finish the stale call first: its finally MUST NOT turn off isLoadingMovies.
        staleMovieGate.complete();
        await staleMovieFuture;
        expect(
          container.read(kromaControllerProvider).isLoadingMovies,
          isTrue,
        );

        // Finish the active call: spinner turns off and data populates.
        freshMovieGate.complete();
        await _waitUntil(
          () => !container.read(kromaControllerProvider).isLoadingMovies,
        );
        expect(
          container.read(kromaControllerProvider).movieHomeData.topMovies,
          isNotEmpty,
        );

        // --- Series race ---
        final staleSeriesGate = Completer<void>();
        final freshSeriesGate = Completer<void>();
        final staleSeriesStarted = Completer<void>();
        final freshSeriesStarted = Completer<void>();
        repo.onVodHomeGate = (type, callIdx) async {
          if (type != MediaContentType.series) return;
          if (callIdx == 1) {
            staleSeriesStarted.complete();
            await staleSeriesGate.future;
          } else if (callIdx == 2) {
            freshSeriesStarted.complete();
            await freshSeriesGate.future;
          }
        };

        final staleSeriesFuture = ctrl.setActiveSection(AppSection.series);
        await staleSeriesStarted.future;
        expect(
          container.read(kromaControllerProvider).isLoadingSeries,
          isTrue,
        );

        await ctrl.reloadLibrary(
          autoSelectFirstGroup: true,
          preferredPlaylistId: plId,
          forceExplicitPlaylistId: true,
        );
        await freshSeriesStarted.future;
        expect(
          container.read(kromaControllerProvider).isLoadingSeries,
          isTrue,
        );

        staleSeriesGate.complete();
        await staleSeriesFuture;
        expect(
          container.read(kromaControllerProvider).isLoadingSeries,
          isTrue,
        );

        freshSeriesGate.complete();
        await _waitUntil(
          () => !container.read(kromaControllerProvider).isLoadingSeries,
        );
        expect(
          container.read(kromaControllerProvider).seriesHomeData.topSeries,
          isNotEmpty,
        );
      },
    );

    test(
      'Concurrent ensureMoviesLoaded / ensureSeriesLoaded deduplicates getVodHomeData after awaiting in-flight load',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedSampleLibrary(db);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: false,
                deferredDelay: const Duration(seconds: 5),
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

        final movieHomeGate = Completer<void>();
        final movieHomeStarted = Completer<void>();
        final seriesHomeGate = Completer<void>();
        final seriesHomeStarted = Completer<void>();
        repo.onVodHomeGate = (type, callIdx) async {
          if (type == MediaContentType.movie && callIdx == 1) {
            movieHomeStarted.complete();
            await movieHomeGate.future;
          } else if (type == MediaContentType.series && callIdx == 1) {
            seriesHomeStarted.complete();
            await seriesHomeGate.future;
          }
        };

        final movieHomeOnly = ctrl.ensureMoviesLoaded(includeExplorerList: false);
        await movieHomeStarted.future;
        final movieWithExplorer =
            ctrl.ensureMoviesLoaded(includeExplorerList: true);
        movieHomeGate.complete();
        await Future.wait([movieHomeOnly, movieWithExplorer]);

        expect(repo.getVodHomeMoviesCalls, 1);
        expect(repo.queryUnifiedMoviesCalls, 1);
        expect(
          container.read(kromaControllerProvider).visibleMovies,
          isNotEmpty,
        );

        final seriesHomeOnly = ctrl.ensureSeriesLoaded(includeExplorerList: false);
        await seriesHomeStarted.future;
        final seriesWithExplorer =
            ctrl.ensureSeriesLoaded(includeExplorerList: true);
        seriesHomeGate.complete();
        await Future.wait([seriesHomeOnly, seriesWithExplorer]);

        expect(repo.getVodHomeSeriesCalls, 1);
        expect(repo.queryUnifiedSeriesCalls, 1);
        expect(
          container.read(kromaControllerProvider).visibleSeries,
          isNotEmpty,
        );
      },
    );

    testWidgets(
      'VodCatalogView renders loading spinner when section is loading with non-zero DB counts but empty home/explorer data',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ctrl = _MutableStateController(
          KromaAppState(
            isLoadingData: false,
            moviesTotalCount: 25,
            isLoadingMovies: true,
            movieHomeData: const VodHomeData(),
            movieExplorerOpen: false,
            seriesTotalCount: 12,
            isLoadingSeries: true,
            seriesHomeData: const VodHomeData(),
            seriesExplorerOpen: true,
            visibleSeries: const [],
          ),
        );

        // 1) TV/Desktop Movies Cinematic Home loading after Live TV already populated moviesTotalCount > 0.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: VodCatalogView(
                  isSeries: false,
                  onOpenPlaylists: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Once homeData loads and isLoadingMovies turns false, spinner disappears.
        ctrl.setTestState(
          ctrl.state.copyWith(
            isLoadingMovies: false,
            movieHomeData: const VodHomeData(
              topMovies: [
                VodItem(
                  id: 1,
                  playlistId: 1,
                  contentType: MediaContentType.movie,
                  title: 'Interstellar',
                  cleanTitle: 'Interstellar',
                  normalizedTitle: 'interstellar',
                  groupName: 'Sci-Fi',
                  streamUrl: 'https://iptv.example.com/m1.mp4',
                ),
              ],
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsNothing);

        // 2) TV/Desktop Series Explorer loading with seriesTotalCount > 0 and empty visibleSeries.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(() => ctrl),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: VodCatalogView(
                  isSeries: true,
                  onOpenPlaylists: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
      },
    );

    test(
      'startup sync is a true no-op (zero DB writes, zero library reload) when cloud already matches local state, and selectGroup caches categories in memory',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final rawDb = await db.database;

        final plId = await rawDb.insert('playlists', {
          'name': 'Mi Lista',
          'type': 'm3uUrl',
          'url_or_path': 'https://iptv.example.com/list.m3u',
          'user_agent': AppConstants.defaultUserAgent,
          'epg_offset_minutes': 0,
        });
        await rawDb.insert('channels', {
          'playlist_id': plId,
          'channel_number': 1,
          'name': 'DAZN 1',
          'normalized_name': 'dazn1',
          'stream_url': 'https://iptv.example.com/live/1.ts',
          'group_name': 'Deportes',
          'is_favorite': 1,
          'is_hidden': 0,
        });
        await rawDb.insert('channels', {
          'playlist_id': plId,
          'channel_number': 2,
          'name': 'Canal Cine',
          'normalized_name': 'canalcine',
          'stream_url': 'https://iptv.example.com/live/2.ts',
          'group_name': 'Cine',
          'is_favorite': 0,
          'is_hidden': 0,
        });

        final localPayload = await db.exportCloudSyncPayload();
        var upserts = 0;
        final mock = MockClient((req) async {
          if (req.url.path == '/auth/v1/user') {
            return http.Response(jsonEncode({'id': 'uid-1'}), 200);
          }
          if (req.method == 'GET' &&
              req.url.path == '/rest/v1/user_account_state') {
            return http.Response(
              jsonEncode([
                {
                  ...localPayload.toSupabaseRow('uid-1'),
                  'sync_epoch': 'ep_synced',
                },
              ]),
              200,
            );
          }
          if (req.method == 'POST' &&
              req.url.path == '/rest/v1/user_account_state') {
            upserts++;
            return http.Response('', 201);
          }
          return http.Response('unexpected', 500);
        });

        final sessionJson = jsonEncode({
          'user_id': 'uid-1',
          'email': 'test@kromatv.app',
          'access_token': 'tok-1',
          'refresh_token': 'ref-1',
          'expires_at_utc': DateTime.now()
              .toUtc()
              .add(const Duration(hours: 1))
              .toIso8601String(),
        });
        SharedPreferences.setMockInitialValues({
          'kroma_supabase_url_override': 'https://example.supabase.co',
          'kroma_supabase_anon_key_override': 'anon-key',
          'kroma_account_session_v1': sessionJson,
          'kroma_account_sync_epoch_v1': 'ep_synced',
        });

        var reloadCalls = 0;
        final container = ProviderContainer(
          overrides: [
            accountSyncProvider.overrideWith(
              () => AccountSyncNotifier(
                client: SupabaseAccountClient(httpClient: mock),
                db: db,
                reloadLibraryWithOptions: ({
                  required bool autoSelectFirstGroup,
                  required bool silent,
                }) async {
                  reloadCalls++;
                },
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(accountSyncProvider.notifier);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        final res = await notifier.syncNow(allowSeedEmptyCloud: false);
        expect(res.appliedRemote, isFalse);
        expect(reloadCalls, 0);
        expect(upserts, 0);

        // Verify selectGroup caches loaded categories in memory (0 extra DB queries on revisit).
        var groupQueries = 0;
        final countingRepo = _GroupCountingRepo(db, onQuery: () => groupQueries++);
        final player = Player(platformPlayer: _FakePlatformPlayer());
        addTearDown(player.dispose);

        final ctrlContainer = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(countingRepo),
            kromaControllerProvider.overrideWith(() {
              final c = KromaController();
              c.debugPlayerOverride = player;
              c.debugWaitVideoPlatformOverride = () async {};
              c.debugConfigureBaselineOverride = (_) async {};
              c.debugDeferredLoadDelay = const Duration(milliseconds: 20);
              return c;
            }),
          ],
        );
        addTearDown(ctrlContainer.dispose);
        final ctrl = ctrlContainer.read(kromaControllerProvider.notifier);
        await _waitUntil(() => !ctrlContainer.read(kromaControllerProvider).isLoadingData);

        final queriesAfterBoot = groupQueries;
        await ctrl.selectGroup('Deportes');
        expect(groupQueries, queriesAfterBoot + 1);
        await ctrl.selectGroup('Cine');
        expect(groupQueries, queriesAfterBoot + 2);
        // Revisiting Deportes & Cine hits the in-memory cache (0 SQLite queries!)
        await ctrl.selectGroup('Deportes');
        await ctrl.selectGroup('Cine');
        expect(groupQueries, queriesAfterBoot + 2);
        expect(
          ctrlContainer.read(kromaControllerProvider).visibleChannels.single.name,
          'Canal Cine',
        );
      },
    );
  });

  group('Phase 4: Netflix-grade Home/Startup SQL & EPG optimizations', () {
    test(
      'AppDatabase.getSportsEpgWindowMap SQL prefilter matches accented and unaccented Fútbol, Fórmula 1, Pádel, Atlético/Atletico and excludes non-sport rows',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final nowUtc = DateTime.now().toUtc();
        final startMs = nowUtc.millisecondsSinceEpoch;
        final endMs =
            nowUtc.add(const Duration(hours: 2)).millisecondsSinceEpoch;

        await db.replaceEpgData(
          [
            EpgProgram(
              epgChannelId: 'ch.futbol.lower',
              normalizedChannelKey: 'ch1',
              title: 'Partido de Fútbol sala',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.futbol.upper',
              normalizedChannelKey: 'ch2',
              title: 'LIGA FÚTBOL',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.f1',
              normalizedChannelKey: 'ch3',
              title: 'Fórmula 1 Clasificación',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.f1.upper',
              normalizedChannelKey: 'ch4',
              title: 'FÓRMULA 1 GP Mónaco',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.padel',
              normalizedChannelKey: 'ch5',
              title: 'Premier Pádel Final',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.padel.upper',
              normalizedChannelKey: 'ch6',
              title: 'TORNEO PÁDEL',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.atletico',
              normalizedChannelKey: 'ch7',
              title: 'Atlético - Sevilla',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.atletico.upper',
              normalizedChannelKey: 'ch7b',
              title: 'ATLÉTICO - BETIS',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.atletico.ascii',
              normalizedChannelKey: 'ch7c',
              title: 'Atletico Madrid - Getafe',
              category: 'General',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.news',
              normalizedChannelKey: 'ch8',
              title: 'Telediario 2',
              category: 'Informativos',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
            EpgProgram(
              epgChannelId: 'ch.cooking',
              normalizedChannelKey: 'ch9',
              title: 'Recetas de la abuela',
              category: 'Cocina',
              startUtcMs: startMs,
              endUtcMs: endMs,
            ),
          ],
          const {},
        );

        final map = await db.getSportsEpgWindowMap(
          nowUtc.subtract(const Duration(hours: 1)),
          nowUtc.add(const Duration(hours: 24)),
        );
        expect(map.containsKey('ch.futbol.lower'), isTrue);
        expect(map.containsKey('ch.futbol.upper'), isTrue);
        expect(map.containsKey('ch.f1'), isTrue);
        expect(map.containsKey('ch.f1.upper'), isTrue);
        expect(map.containsKey('ch.padel'), isTrue);
        expect(map.containsKey('ch.padel.upper'), isTrue);
        expect(map.containsKey('ch.atletico'), isTrue);
        expect(map.containsKey('ch.atletico.upper'), isTrue);
        expect(map.containsKey('ch.atletico.ascii'), isTrue);
        expect(map.containsKey('ch.news'), isFalse);
        expect(map.containsKey('ch.cooking'), isFalse);
      },
    );

    test(
      'AppDatabase.getChannelsMatchingEpgKeys filters by tvg_id/normalized_name and respects hidden_groups, is_hidden and playlistId',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final pl1 = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Lista 1',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/1.m3u',
          ),
        );
        final pl2 = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Lista 2',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/2.m3u',
          ),
        );

        await db.replacePlaylistChannels(pl1, [
          Channel(
            playlistId: pl1,
            channelNumber: 1,
            name: 'DAZN 1 FHD',
            normalizedName: 'dazn1',
            streamUrl: 'https://iptv.example.com/1.ts',
            groupName: 'Deportes',
            tvgId: 'dazn1.es',
          ),
          Channel(
            playlistId: pl1,
            channelNumber: 2,
            name: 'M+ Deportes HD',
            normalizedName: 'mplusdeportes',
            streamUrl: 'https://iptv.example.com/2.ts',
            groupName: 'Deportes',
          ),
          Channel(
            playlistId: pl1,
            channelNumber: 3,
            name: 'Canal Oculto Individual',
            normalizedName: 'dazn1',
            streamUrl: 'https://iptv.example.com/3.ts',
            groupName: 'Deportes',
            tvgId: 'dazn1.es',
            isHidden: true,
          ),
          Channel(
            playlistId: pl1,
            channelNumber: 4,
            name: 'DAZN Grupo Oculto',
            normalizedName: 'dazn1',
            streamUrl: 'https://iptv.example.com/4.ts',
            groupName: 'Ocultos',
            tvgId: 'dazn1.es',
          ),
          Channel(
            playlistId: pl1,
            channelNumber: 5,
            name: 'Canal Cocina',
            normalizedName: 'canalcocina',
            streamUrl: 'https://iptv.example.com/5.ts',
            groupName: 'Cocina',
            tvgId: 'cocina.es',
          ),
        ]);
        await db.replacePlaylistChannels(pl2, [
          Channel(
            playlistId: pl2,
            channelNumber: 10,
            name: 'DAZN 1 Lista 2',
            normalizedName: 'dazn1',
            streamUrl: 'https://iptv.example.com/10.ts',
            groupName: 'Deportes',
            tvgId: 'dazn1.es',
          ),
        ]);
        await db.toggleGroupHidden('Ocultos');

        expect(
          await db.getChannelsMatchingEpgKeys(
            exactTvgIds: const {},
            normalizedKeys: const {},
            playlistId: pl1,
          ),
          isEmpty,
        );

        final matchedPl1 = await db.getChannelsMatchingEpgKeys(
          exactTvgIds: const {'dazn1.es'},
          normalizedKeys: const {'mplusdeportes'},
          playlistId: pl1,
        );
        expect(
          matchedPl1.map((c) => c.name).toList(),
          ['DAZN 1 FHD', 'M+ Deportes HD'],
        );

        final matchedAll = await db.getChannelsMatchingEpgKeys(
          exactTvgIds: const {'dazn1.es'},
          normalizedKeys: const {'mplusdeportes'},
        );
        expect(
          matchedAll.map((c) => c.name).toList(),
          ['DAZN 1 FHD', 'M+ Deportes HD', 'DAZN 1 Lista 2'],
        );
      },
    );

    test(
      'AppDatabase.getVodHomeDataLite omits heavy shelves and KromaController transparently upgrades lite -> full',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedSampleLibrary(db);

        // Mark Interstellar as in-progress so continueWatching is populated.
        final movies = await db.queryUnifiedMovies(playlistId: plId);
        await db.updateVodResume(
          vodId: movies.single.id!,
          positionSec: 120,
          durationSec: 6000,
          isWatched: false,
        );

        final liteMovie = await db.getVodHomeDataLite(
          MediaContentType.movie,
          playlistId: plId,
        );
        expect(liteMovie.topMovies, hasLength(1));
        expect(liteMovie.heroMovies, hasLength(1));
        expect(liteMovie.continueWatching, hasLength(1));
        expect(liteMovie.platformCounts, isEmpty);
        expect(liteMovie.genreCards, isEmpty);
        expect(liteMovie.decadeCounts, isEmpty);
        expect(liteMovie.directorCards, isEmpty);
        expect(liteMovie.actorCards, isEmpty);
        expect(liteMovie.movieGenreRows, isEmpty);

        final liteSeries = await db.getVodHomeDataLite(
          MediaContentType.series,
          playlistId: plId,
        );
        expect(liteSeries.topSeries, hasLength(1));
        expect(liteSeries.heroSeries, hasLength(1));
        expect(liteSeries.seriesGenreRows, isEmpty);
        expect(liteSeries.platformCounts, isEmpty);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: false,
                deferredDelay: const Duration(seconds: 10),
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

        // Entering Home runs only lite queries (0 full VOD home queries).
        await ctrl.setActiveSection(AppSection.home);
        await _waitUntil(
          () =>
              container
                  .read(kromaControllerProvider)
                  .movieHomeData
                  .topMovies
                  .isNotEmpty &&
              container
                  .read(kromaControllerProvider)
                  .seriesHomeData
                  .topSeries
                  .isNotEmpty,
        );
        expect(repo.getVodHomeMoviesLiteCalls, 1);
        expect(repo.getVodHomeSeriesLiteCalls, 1);
        expect(repo.getVodHomeMoviesCalls, 0);
        expect(repo.getVodHomeSeriesCalls, 0);
        expect(
          container.read(kromaControllerProvider).movieHomeData.movieGenreRows,
          isEmpty,
        );

        // Switching to Movies upgrades transparently to full getVodHomeData.
        await ctrl.setActiveSection(AppSection.movies);
        expect(repo.getVodHomeMoviesCalls, 1);
        expect(
          container.read(kromaControllerProvider).movieHomeData.movieGenreRows,
          isNotEmpty,
        );

        // Returning to Home reuses full data without re-querying lite or full.
        await ctrl.setActiveSection(AppSection.home);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(repo.getVodHomeMoviesLiteCalls, 1);
        expect(repo.getVodHomeMoviesCalls, 1);
      },
    );

    test(
      'AppDatabase.findMoviesByNormalizedTitles runs indexed batch lookup filtering by movie type and playlistId',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final pl1 = await _seedSampleLibrary(db);
        final pl2 = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Lista 2',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/2.m3u',
          ),
        );
        await db.replacePlaylistVodItems(pl2, [
          VodItem(
            playlistId: pl2,
            contentType: MediaContentType.movie,
            title: 'Dune (2021)',
            cleanTitle: 'Dune',
            normalizedTitle: 'dune',
            groupName: 'Sci-Fi',
            streamUrl: 'https://iptv.example.com/movie/dune.mp4',
            year: 2021,
            rating: 8.2,
            rankScore: 8.5,
          ),
        ]);

        expect(await db.findMoviesByNormalizedTitles(const []), isEmpty);

        // 'breaking bad' is a series, so it MUST NOT be returned.
        final pl1Hits = await db.findMoviesByNormalizedTitles(
          const ['interstellar', 'dune', 'breaking bad', 'interstellar'],
          playlistId: pl1,
        );
        expect(pl1Hits.map((v) => v.normalizedTitle).toList(), ['interstellar']);

        final allHits = await db.findMoviesByNormalizedTitles(
          const ['interstellar', 'dune', 'breaking bad'],
        );
        expect(
          allHits.map((v) => v.normalizedTitle).toSet(),
          {'interstellar', 'dune'},
        );
      },
    );

    test(
      '_refreshEpgMapsFromDb skips during video & VOD tabs, refreshes only nowPlaying on Home, and throttles 30h window to 5 minutes on Live TV',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final plId = await _seedSampleLibrary(db);

        final repo = _TrackingRepository(db);
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _TestBootController(
                fakePlayer: Player(platformPlayer: _FakePlatformPlayer()),
                skipBoot: true,
                useMobileUi: false,
                deferredDelay: const Duration(seconds: 10),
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

        final t0 = DateTime.utc(2026, 12, 25, 22, 0);
        repo.getNowPlayingCalls = 0;
        repo.getEpgWindowCalls = 0;

        // 1. Live TV with guide open: first tick loads both nowPlaying & 30h window.
        await ctrl.refreshEpgMapsFromDbForTesting(nowUtc: t0);
        expect(repo.getNowPlayingCalls, 1);
        expect(repo.getEpgWindowCalls, 1);

        // 2. 2 minutes later on Live TV: refreshes ONLY nowPlaying (window throttled < 5m).
        await ctrl.refreshEpgMapsFromDbForTesting(
          nowUtc: t0.add(const Duration(minutes: 2)),
        );
        expect(repo.getNowPlayingCalls, 2);
        expect(repo.getEpgWindowCalls, 1);

        // 3. 5 minutes later on Live TV: window refreshes again.
        await ctrl.refreshEpgMapsFromDbForTesting(
          nowUtc: t0.add(const Duration(minutes: 5)),
        );
        expect(repo.getNowPlayingCalls, 3);
        expect(repo.getEpgWindowCalls, 2);

        // 4. On Home tab (even after 10 min): refreshes ONLY nowPlaying, never 30h window.
        await ctrl.setActiveSection(AppSection.home);
        await ctrl.refreshEpgMapsFromDbForTesting(
          nowUtc: t0.add(const Duration(minutes: 10)),
        );
        expect(repo.getNowPlayingCalls, 4);
        expect(repo.getEpgWindowCalls, 2);

        // 5. On Movies / Series tabs: completely skipped (0 queries).
        await ctrl.setActiveSection(AppSection.movies);
        await ctrl.refreshEpgMapsFromDbForTesting(
          nowUtc: t0.add(const Duration(minutes: 20)),
        );
        await ctrl.setActiveSection(AppSection.series);
        await ctrl.refreshEpgMapsFromDbForTesting(
          nowUtc: t0.add(const Duration(minutes: 25)),
        );
        expect(repo.getNowPlayingCalls, 4);
        expect(repo.getEpgWindowCalls, 2);

        // 6. During fullscreen video (isGuideOpen == false): completely skipped (0 queries).
        await ctrl.setActiveSection(AppSection.live);
        ctrl.debugPropertySetter = (_, _) {};
        await ctrl.playChannel(
          container.read(kromaControllerProvider).visibleChannels.first,
          keepGuideOpen: false,
        );
        expect(container.read(kromaControllerProvider).isGuideOpen, isFalse);
        await ctrl.refreshEpgMapsFromDbForTesting(
          nowUtc: t0.add(const Duration(minutes: 30)),
        );
        expect(repo.getNowPlayingCalls, 4);
        expect(repo.getEpgWindowCalls, 2);
      },
    );
  });

  group('KromaStartupGate — splash inicial y precarga de Inicio', () {
    testWidgets(
      'muestra el splash mientras precarga las fuentes de Inicio y desbloquea al completar',
      (tester) async {
        final moviesGate = Completer<void>();
        final seriesGate = Completer<void>();
        final epgWindowGate = Completer<void>();
        final sportsGate = Completer<void>();
        final newsGate = Completer<void>();
        final liveMoviesGate = Completer<void>();
        final engineGate = Completer<void>();

        final ctrl = _SplashStubKromaController(
          KromaAppState(
            isLoadingData: true,
            playlists: const [],
          ),
          moviesFuture: () => moviesGate.future,
          seriesFuture: () => seriesGate.future,
          epgWindowFuture: () => epgWindowGate.future,
          engineFuture: () => engineGate.future,
        );
        final sports = _SplashStubSportsNotifier(() => sportsGate.future);
        final news = _SplashStubSportsNewsNotifier(() => newsGate.future);
        final liveMovies = _SplashStubLiveMoviesNotifier(
          (awaitEnrich) => liveMoviesGate.future,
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
                maxWait: Duration(seconds: 6),
                debugSkipImagePrecache: true,
                child: Scaffold(body: Center(child: Text('HOME_READY'))),
              ),
            ),
          ),
        );
        await tester.pump();

        // Fase 1: splash visible en estado "Cargando biblioteca...".
        expect(find.text('KROMA'), findsOneWidget);
        expect(find.text('Cargando biblioteca...'), findsOneWidget);
        expect(find.text('HOME_READY'), findsNothing);

        // Termina la carga inicial con playlist configurada -> entra en Fase 2.
        ctrl.setTestState(
          ctrl.state.copyWith(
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
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Preparando Inicio...'), findsOneWidget);
        expect(find.text('HOME_READY'), findsNothing);
        expect(ctrl.moviesCalls, 1);
        expect(ctrl.seriesCalls, 1);
        expect(ctrl.epgWindowCalls, 1);
        expect(ctrl.engineReadyCalls, 1);
        expect(sports.ensureCalls, 1);
        expect(sports.lastFullWeek, isTrue);
        expect(sports.lastAwaitFresh, isTrue);
        expect(news.ensureCalls, 1);
        // Live Movies espera a que terminen Movies + Series + EPG window locales.
        expect(liveMovies.ensureCalls, 0);

        // Completar bloque SQLite local dispara liveMovies con awaitEnrichment: true.
        moviesGate.complete();
        seriesGate.complete();
        epgWindowGate.complete();
        await tester.pump();
        await tester.pump();
        expect(liveMovies.ensureCalls, 1);
        expect(liveMovies.lastAwaitEnrichment, isTrue);

        // Completar el resto de fuentes desbloquea y muestra el hijo.
        sportsGate.complete();
        newsGate.complete();
        liveMoviesGate.complete();
        engineGate.complete();
        await tester.pump();
        await tester.pumpAndSettle();

        expect(find.text('HOME_READY'), findsOneWidget);
        expect(find.byKey(const Key('kroma_startup_status_label')), findsNothing);
      },
    );

    testWidgets(
      'si !hasPlaylists al terminar la carga inicial, desbloquea inmediatamente sin esperar maxWait ni precargar feeds',
      (tester) async {
        final ctrl = _SplashStubKromaController(
          KromaAppState(
            isLoadingData: true,
            playlists: const [],
          ),
        );
        final sports = _SplashStubSportsNotifier(() async {});
        final news = _SplashStubSportsNewsNotifier(() async {});
        final liveMovies = _SplashStubLiveMoviesNotifier((_) async {});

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
                maxWait: Duration(seconds: 8),
                debugSkipImagePrecache: true,
                child: Scaffold(body: Center(child: Text('ONBOARDING_READY'))),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('ONBOARDING_READY'), findsNothing);

        // Carga inicial completa sin playlists -> desbloqueo inmediato.
        ctrl.setTestState(
          ctrl.state.copyWith(isLoadingData: false, playlists: const []),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        expect(find.text('ONBOARDING_READY'), findsOneWidget);
        expect(ctrl.moviesCalls, 0);
        expect(ctrl.seriesCalls, 0);
        expect(sports.ensureCalls, 0);
        expect(news.ensureCalls, 0);
        expect(liveMovies.ensureCalls, 0);
        expect(ctrl.engineReadyCalls, 0);
      },
    );

    testWidgets(
      'si una fuente se cuelga más allá de maxWait, desbloquea exactamente al cumplirse maxWait',
      (tester) async {
        final hangingSports = Completer<void>();
        final ctrl = _SplashStubKromaController(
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
        );
        final sports = _SplashStubSportsNotifier(() => hangingSports.future);
        final news = _SplashStubSportsNewsNotifier(() async {});
        final liveMovies = _SplashStubLiveMoviesNotifier((_) async {});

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
                maxWait: Duration(seconds: 2),
                debugSkipImagePrecache: true,
                child: Scaffold(body: Center(child: Text('FALLBACK_HOME'))),
              ),
            ),
          ),
        );
        await tester.pump();

        // Antes del tope global sigue el splash.
        await tester.pump(const Duration(milliseconds: 1500));
        expect(find.text('FALLBACK_HOME'), findsNothing);
        expect(find.text('KROMA'), findsOneWidget);

        // Al cumplirse maxWait desbloquea aunque la fuente siga colgada.
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        expect(find.text('FALLBACK_HOME'), findsOneWidget);
      },
    );
  });
}

class _SplashStubKromaController extends KromaController {
  final KromaAppState initial;
  final Future<void> Function()? moviesFuture;
  final Future<void> Function()? seriesFuture;
  final Future<void> Function()? epgWindowFuture;
  final Future<void> Function()? engineFuture;
  int moviesCalls = 0;
  int seriesCalls = 0;
  int epgWindowCalls = 0;
  int engineReadyCalls = 0;

  _SplashStubKromaController(
    this.initial, {
    this.moviesFuture,
    this.seriesFuture,
    this.epgWindowFuture,
    this.engineFuture,
  });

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
  Future<void> ensurePlayerEngineReady() async {
    engineReadyCalls++;
    if (engineFuture != null) {
      await engineFuture!();
    }
  }

  @override
  Future<void> ensureEpgWindowLoaded() async {
    epgWindowCalls++;
    if (epgWindowFuture != null) {
      await epgWindowFuture!();
    }
  }

  @override
  Future<void> ensureMoviesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    moviesCalls++;
    if (moviesFuture != null) {
      await moviesFuture!();
    }
  }

  @override
  Future<void> ensureSeriesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    seriesCalls++;
    if (seriesFuture != null) {
      await seriesFuture!();
    }
  }
}

class _SplashStubSportsNotifier extends SportsScheduleNotifier {
  final Future<void> Function() onEnsure;
  int ensureCalls = 0;
  bool? lastFullWeek;
  bool? lastAwaitFresh;
  bool _freshFullWeek = false;

  _SplashStubSportsNotifier(this.onEnsure);

  @override
  SportsScheduleState build() => SportsScheduleState();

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
    await onEnsure();
    if (fullWeek) _freshFullWeek = true;
  }
}

class _SplashStubSportsNewsNotifier extends SportsNewsNotifier {
  final Future<void> Function() onEnsure;
  int ensureCalls = 0;
  bool _fresh = false;

  _SplashStubSportsNewsNotifier(this.onEnsure);

  @override
  SportsNewsState build() => const SportsNewsState();

  @override
  bool get hasFreshData => _fresh;

  @override
  Future<void> ensureLoaded() async {
    ensureCalls++;
    await onEnsure();
    _fresh = true;
  }
}

class _SplashStubLiveMoviesNotifier extends HomeLiveMoviesNotifier {
  final Future<void> Function(bool awaitEnrichment) onEnsure;
  int ensureCalls = 0;
  bool? lastAwaitEnrichment;

  _SplashStubLiveMoviesNotifier(this.onEnsure);

  @override
  HomeLiveMoviesState build() => const HomeLiveMoviesState();

  @override
  Future<void> ensureLoaded({bool awaitEnrichment = false}) async {
    ensureCalls++;
    lastAwaitEnrichment = awaitEnrichment;
    await onEnsure(awaitEnrichment);
  }
}

class _GroupCountingRepo extends IptvRepository {
  final VoidCallback onQuery;
  _GroupCountingRepo(AppDatabase db, {required this.onQuery}) : super(db: db);

  @override
  Future<List<Channel>> getChannelsForGroup(
    String groupKey, {
    int? playlistId,
  }) {
    onQuery();
    return super.getChannelsForGroup(groupKey, playlistId: playlistId);
  }
}
