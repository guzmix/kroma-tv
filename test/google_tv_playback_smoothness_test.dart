import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/core/utils/platform_capabilities.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/epg_update_status.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/stream_metrics.dart';
import 'package:kroma_tv/data/models/video_quality_profile.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:kroma_tv/player/video_quality_engine.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'Test'));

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

class _SmoothnessTestController extends KromaController {
  final Player fakePlayer;
  final KromaAppState? initialState;

  _SmoothnessTestController({
    required this.fakePlayer,
    this.initialState,
  });

  @override
  KromaAppState build() {
    debugPlayerOverride = fakePlayer;
    debugSkipBoot = true;
    debugUseMobileUiOverride = false;
    debugIsDesktopOverride = false;
    debugDeferredLoadDelay = const Duration(seconds: 30);
    debugPrewarmInitialDelayOverride = const Duration(milliseconds: 10);
    debugPrewarmStepDelayOverride = const Duration(milliseconds: 5);
    debugTvNavQuietWindowOverride = Duration.zero;
    debugPropertySetter = (_, _) {};
    final base = super.build();
    return initialState ?? base;
  }
}

class _CountingSmoothnessRepo extends IptvRepository {
  int getNowPlayingCalls = 0;
  int getEpgWindowCalls = 0;
  int getEpgStatusCalls = 0;
  int moviesHomeCalls = 0;
  int seriesHomeCalls = 0;
  int moviesHomeCompleted = 0;
  int seriesHomeCompleted = 0;
  final List<List<String>> syncedUrlBatches = [];
  EpgUpdateStatus storedEpgStatus = const EpgUpdateStatus.never();
  final List<PlaylistSource> storedPlaylists;
  final Map<String, EpgProgram> fakeNowPlaying;

  _CountingSmoothnessRepo({
    required AppDatabase db,
    required this.storedPlaylists,
    this.fakeNowPlaying = const {},
  }) : super(db: db);

  @override
  Future<int> hydrateXtreamVodForExistingPlaylist(PlaylistSource source) async =>
      0;

  @override
  Future<List<PlaylistSource>> getPlaylists() async => storedPlaylists;

  @override
  Future<Map<String, EpgProgram>> getNowPlayingMap() async {
    getNowPlayingCalls++;
    if (fakeNowPlaying.isNotEmpty) return fakeNowPlaying;
    return super.getNowPlayingMap();
  }

  @override
  Future<Map<String, List<EpgProgram>>> getEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) async {
    getEpgWindowCalls++;
    return super.getEpgWindowMap(fromUtc, toUtc);
  }

  @override
  Future<EpgUpdateStatus> getEpgUpdateStatus() async {
    getEpgStatusCalls++;
    return storedEpgStatus;
  }

  @override
  Future<int> syncEpgUrls(
    List<String> epgUrls, {
    String userAgent = AppConstants.defaultUserAgent,
    int offsetMinutes = 0,
    int? playlistId,
    void Function(ImportProgress progress)? onProgress,
  }) async {
    syncedUrlBatches.add(List<String>.from(epgUrls));
    storedEpgStatus = EpgUpdateStatus(
      lastUpdatedMs: DateTime.now().millisecondsSinceEpoch,
      success: true,
      summary: 'Actualizado en test',
      urlCount: epgUrls.length,
    );
    return 1;
  }

  @override
  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) async {
    if (type == MediaContentType.movie) {
      moviesHomeCalls++;
    } else if (type == MediaContentType.series) {
      seriesHomeCalls++;
    }
    final res = await super.getVodHomeData(type, playlistId: playlistId);
    if (type == MediaContentType.movie) {
      moviesHomeCompleted++;
    } else if (type == MediaContentType.series) {
      seriesHomeCompleted++;
    }
    return res;
  }

  @override
  Future<VodHomeData> getVodHomeDataLite(
    MediaContentType type, {
    int? playlistId,
  }) async {
    if (type == MediaContentType.movie) {
      moviesHomeCalls++;
    } else if (type == MediaContentType.series) {
      seriesHomeCalls++;
    }
    final res = await super.getVodHomeDataLite(type, playlistId: playlistId);
    if (type == MediaContentType.movie) {
      moviesHomeCompleted++;
    } else if (type == MediaContentType.series) {
      seriesHomeCompleted++;
    }
    return res;
  }
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within ${timeout.inMilliseconds}ms');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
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
    PlatformCapabilities.androidDirectSurfaceMode = false;
  });

  const samplePlaylist = PlaylistSource(
    id: 1,
    name: 'TDT España',
    type: PlaylistType.m3uUrl,
    urlOrPath: 'https://iptv.example.com/list.m3u',
    epgUrl: 'https://epg.example.com/guide.xml.gz',
  );

  const sampleChannel = Channel(
    id: 101,
    playlistId: 1,
    channelNumber: 1,
    name: 'La 1 HD',
    normalizedName: 'la1hd',
    tvgId: 'la1.es',
    streamUrl: 'https://iptv.example.com/live/101.ts',
    groupName: 'TDT',
  );

  const sampleMovie = VodItem(
    id: 501,
    playlistId: 1,
    contentType: MediaContentType.movie,
    title: 'Película de prueba',
    cleanTitle: 'Película de prueba',
    normalizedTitle: 'pelicula de prueba',
    streamUrl: 'https://iptv.example.com/movie/501.mp4',
    groupName: 'Cine',
  );

  group('Google TV / Android TV libmpv baseline tuning', () {
    test(
      'configurePlayerBaseline on Android sets PBO, direct rendering, larger IPTV cache, and preserves Fire TV auto-safe hwdec',
      () async {
        final engine = VideoQualityEngine();
        final player = Player(platformPlayer: _FakePlatformPlayer());
        addTearDown(player.dispose);

        final androidProps = <String, String>{};
        await engine.configurePlayerBaseline(
          player,
          isDesktopOverride: false,
          propertySetterOverride: (k, v) async => androidProps[k] = v,
        );

        expect(androidProps['scale'], 'bicubic');
        expect(androidProps['cscale'], 'bilinear');
        expect(androidProps['dscale'], 'mitchell');
        expect(androidProps['correct-downscaling'], 'yes');
        expect(androidProps['dither-depth'], 'auto');
        expect(androidProps['dither'], 'ordered');
        expect(androidProps['deinterlace'], 'auto');
        expect(androidProps['tone-mapping'], 'hable');
        expect(androidProps.containsKey('profile'), isFalse);
        expect(androidProps.containsKey('vd-lavc-fast'), isFalse);
        expect(androidProps['opengl-pbo'], 'yes');
        expect(androidProps['vd-lavc-dr'], 'yes');
        expect(androidProps['hr-seek-framedrop'], 'yes');
        expect(androidProps['video-latency-hacks'], 'no');
        expect(androidProps['demuxer-readahead-secs'], '12');
        expect(androidProps['cache-secs'], '12');
        expect(androidProps['cache-pause-initial'], 'yes');
        expect(androidProps['cache-pause-wait'], '1.0');
        expect(androidProps['demuxer-max-bytes'], '24MiB');
        expect(androidProps['demuxer-max-back-bytes'], '6MiB');
        expect(androidProps['hwdec'], PlatformCapabilities.hwdecValue);

        // Fire TV vo=gpu invariant must remain auto-safe.
        expect(
          PlatformCapabilities.hwdecForAndroid(directSurfaceMode: false),
          'auto-safe',
        );
        expect(
          PlatformCapabilities.hwdecForAndroid(directSurfaceMode: true),
          'mediacodec,mediacodec-copy,auto-safe',
        );

        // Desktop policy remains intact on a separate Player instance.
        final desktopPlayer = Player(platformPlayer: _FakePlatformPlayer());
        addTearDown(desktopPlayer.dispose);
        final desktopProps = <String, String>{};
        await engine.configurePlayerBaseline(
          desktopPlayer,
          isDesktopOverride: true,
          propertySetterOverride: (k, v) async => desktopProps[k] = v,
        );
        expect(desktopProps['scale'], 'ewa_lanczossharp');
        expect(desktopProps['demuxer-max-bytes'], '48MiB');
        expect(desktopProps['demuxer-max-back-bytes'], '16MiB');
        expect(desktopProps.containsKey('opengl-pbo'), isFalse);
        expect(desktopProps.containsKey('vd-lavc-dr'), isFalse);
        expect(desktopProps.containsKey('cache-secs'), isFalse);
      },
    );

    test(
      'VideoQualityEngine caches applied properties per Player and skips redundant no-op setProperty calls',
      () async {
        final engine = VideoQualityEngine();
        final playerA = Player(platformPlayer: _FakePlatformPlayer());
        final playerB = Player(platformPlayer: _FakePlatformPlayer());
        addTearDown(playerA.dispose);
        addTearDown(playerB.dispose);

        final callsA = <(String, String)>[];
        Future<void> setterA(String k, String v) async => callsA.add((k, v));

        // 1. First baseline writes every Android baseline property once.
        await engine.configurePlayerBaseline(
          playerA,
          isDesktopOverride: false,
          propertySetterOverride: setterA,
        );
        final baselineCount = callsA.length;
        expect(baselineCount, greaterThan(20));

        // 2. Second baseline on same Player is a complete no-op.
        callsA.clear();
        await engine.configurePlayerBaseline(
          playerA,
          isDesktopOverride: false,
          propertySetterOverride: setterA,
        );
        expect(callsA, isEmpty);

        // 3. Applying Android auto (50fps) and original safe plan after baseline emits 0 writes.
        const metrics1080p50 = StreamMetrics(
          width: 1920,
          height: 1080,
          fps: 50,
          containerFps: 50,
          videoCodec: 'h264',
        );
        final report = await engine.applyProfile(
          playerA,
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          metrics1080p50,
          isDesktopOverride: false,
          directSurfaceOverride: false,
          propertySetterOverride: setterA,
        );
        expect(report.tvEnhancementActive, isFalse);
        expect(callsA, isEmpty);

        final originalReport = await engine.applyProfile(
          playerA,
          VideoQualityProfile.fromPreset(VideoQualityPreset.original),
          metrics1080p50,
          isDesktopOverride: false,
          directSurfaceOverride: false,
          propertySetterOverride: setterA,
        );
        expect(originalReport.tvEnhancementActive, isFalse);
        expect(callsA, isEmpty);

        // 4. Separate Player instance has its own independent cache.
        final callsB = <(String, String)>[];
        await engine.applyProfile(
          playerB,
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          metrics1080p50,
          isDesktopOverride: false,
          directSurfaceOverride: false,
          propertySetterOverride: (k, v) async => callsB.add((k, v)),
        );
        expect(callsB, hasLength(16));

        // Repeating applyProfile on playerB emits 0 redundant writes.
        callsB.clear();
        await engine.applyProfile(
          playerB,
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          metrics1080p50,
          isDesktopOverride: false,
          directSurfaceOverride: false,
          propertySetterOverride: (k, v) async => callsB.add((k, v)),
        );
        expect(callsB, isEmpty);

        // 5. Resetting cache forces properties to be written again.
        engine.resetAppliedProperties(playerB);
        await engine.applyProfile(
          playerB,
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          metrics1080p50,
          isDesktopOverride: false,
          directSurfaceOverride: false,
          propertySetterOverride: (k, v) async => callsB.add((k, v)),
        );
        expect(callsB, hasLength(16));
      },
    );
  });

  group('Android auto preset initial 2.5s metrics probe', () {
    test(
      'pollMetricsForTesting(fromInitialProbe: true) updates streamMetrics without re-applying libmpv properties in auto mode',
      () async {
        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            kromaControllerProvider.overrideWith(
              () => _SmoothnessTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.live,
                  isGuideOpen: false,
                  playingChannel: sampleChannel,
                  isPlaying: true,
                  activeQualityProfile: VideoQualityProfile.fromPreset(
                    VideoQualityPreset.auto,
                  ),
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        final appliedProps = <(String, String)>[];
        ctrl.debugQualityPropertySetter = (k, v) async {
          appliedProps.add((k, v));
        };

        var currentMetrics = const StreamMetrics(
          width: 1920,
          height: 1080,
          fps: 50,
          containerFps: 50,
          videoCodec: 'hevc',
          isHdr: true,
          hwdecCurrent: 'mediacodec-copy',
        );
        ctrl.debugPollMetricsOverride = () async => currentMetrics;

        await ctrl.pollMetricsForTesting(fromInitialProbe: true);

        final stateAfter = container.read(kromaControllerProvider);
        expect(stateAfter.streamMetrics.hasVideo, isTrue);
        expect(stateAfter.streamMetrics.width, 1920);
        expect(stateAfter.streamMetrics.height, 1080);
        expect(stateAfter.streamMetrics.fps, 50);
        expect(stateAfter.streamMetrics.isHdr, isTrue);
        expect(
          appliedProps,
          isEmpty,
          reason:
              'Auto preset in direct hardware mode must not touch libmpv during live playback',
        );

        // Even if resolution changes on a later probe, auto mode still updates
        // OSD metrics without touching libmpv.
        currentMetrics = const StreamMetrics(
          width: 3840,
          height: 2160,
          fps: 50,
          containerFps: 50,
          videoCodec: 'hevc',
          isHdr: true,
        );
        await ctrl.pollMetricsForTesting(fromInitialProbe: true);
        expect(container.read(kromaControllerProvider).streamMetrics.width, 3840);
        expect(appliedProps, isEmpty);
      },
    );
  });

  group('Fullscreen playback defers heavy background work', () {
    test(
      'periodic EPG refresh skips SQLite during fullscreen playback and flushes when reopening the guide',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final nowUtc = DateTime.now().toUtc();
        final liveProgram = EpgProgram(
          epgChannelId: 'la1.es',
          normalizedChannelKey: 'la1es',
          title: 'Telediario 21h',
          startUtcMs:
              nowUtc.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
          endUtcMs:
              nowUtc.add(const Duration(minutes: 50)).millisecondsSinceEpoch,
        );
        final repo = _CountingSmoothnessRepo(
          db: db,
          storedPlaylists: const [samplePlaylist],
          fakeNowPlaying: {'la1.es': liveProgram},
        );
        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _SmoothnessTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.live,
                  isGuideOpen: false,
                  playlists: const [samplePlaylist],
                  visibleChannels: const [sampleChannel],
                  playingChannel: sampleChannel,
                  isPlaying: true,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        // Tick during fullscreen playback -> 0 SQLite queries, marked deferred.
        await ctrl.refreshEpgMapsFromDbForTesting();
        expect(repo.getNowPlayingCalls, 0);
        expect(repo.getEpgWindowCalls, 0);
        expect(ctrl.isEpgRefreshDeferredForTesting, isTrue);

        // Reopening the guide clears the deferred flag and refreshes from DB.
        await ctrl.toggleGuide(true);
        await _waitUntil(
          () =>
              container.read(kromaControllerProvider).nowPlayingEpg['la1.es'] !=
              null,
        );

        expect(ctrl.isEpgRefreshDeferredForTesting, isFalse);
        expect(repo.getNowPlayingCalls, 1);
        expect(
          container.read(kromaControllerProvider).nowPlayingEpg['la1.es']?.title,
          'Telediario 21h',
        );
      },
    );

    test(
      'staggered background prewarm pauses during fullscreen playback and resumes on toggleGuide(true)',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final repo = _CountingSmoothnessRepo(
          db: db,
          storedPlaylists: const [samplePlaylist],
        );
        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _SmoothnessTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.live,
                  isGuideOpen: false,
                  playlists: const [samplePlaylist],
                  visibleChannels: const [sampleChannel],
                  playingChannel: sampleChannel,
                  isPlaying: true,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        ctrl.scheduleHomeBackgroundPrewarmForTesting();

        // Wait well past initialDelay (10ms) + stepDelay (5ms): must stay paused.
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(repo.getEpgWindowCalls, 0);
        expect(repo.moviesHomeCalls, 0);
        expect(repo.seriesHomeCalls, 0);

        // Opening the guide wakes the parked completer and completes prewarm.
        await ctrl.toggleGuide(true);
        await _waitUntil(
          () =>
              repo.getEpgWindowCalls >= 1 &&
              repo.moviesHomeCompleted >= 1 &&
              repo.seriesHomeCompleted >= 1,
        );
        expect(repo.getEpgWindowCalls, 1);
        expect(repo.moviesHomeCalls, greaterThanOrEqualTo(1));
        expect(repo.seriesHomeCalls, greaterThanOrEqualTo(1));
      },
    );

    test(
      'staggered background prewarm resumes on stopLivePlayback and cleans up cleanly on dispose',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final repo = _CountingSmoothnessRepo(
          db: db,
          storedPlaylists: const [samplePlaylist],
        );
        final player1 = Player(platformPlayer: _FakePlatformPlayer());
        final container1 = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _SmoothnessTestController(
                fakePlayer: player1,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.live,
                  isGuideOpen: false,
                  playlists: const [samplePlaylist],
                  visibleChannels: const [sampleChannel],
                  playingChannel: sampleChannel,
                  isPlaying: true,
                ),
              ),
            ),
          ],
        );
        addTearDown(container1.dispose);

        final ctrl1 = container1.read(kromaControllerProvider.notifier);
        ctrl1.scheduleHomeBackgroundPrewarmForTesting();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(repo.moviesHomeCalls, 0);

        // Stopping playback clears hasActivePlayback -> prewarm resumes.
        await ctrl1.stopLivePlayback();
        await _waitUntil(
          () => repo.moviesHomeCompleted >= 1 && repo.seriesHomeCompleted >= 1,
        );
        expect(repo.moviesHomeCalls, greaterThanOrEqualTo(1));
        expect(repo.seriesHomeCalls, greaterThanOrEqualTo(1));

        // Disposing while paused in fullscreen must leave no dangling timers or DB calls.
        final repo2 = _CountingSmoothnessRepo(
          db: db,
          storedPlaylists: const [samplePlaylist],
        );
        final player2 = Player(platformPlayer: _FakePlatformPlayer());
        final container2 = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo2),
            kromaControllerProvider.overrideWith(
              () => _SmoothnessTestController(
                fakePlayer: player2,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.live,
                  isGuideOpen: false,
                  playlists: const [samplePlaylist],
                  visibleChannels: const [sampleChannel],
                  playingChannel: sampleChannel,
                  isPlaying: true,
                ),
              ),
            ),
          ],
        );
        final ctrl2 = container2.read(kromaControllerProvider.notifier);
        ctrl2.scheduleHomeBackgroundPrewarmForTesting();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        container2.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(repo2.getEpgWindowCalls, 0);
        expect(repo2.moviesHomeCalls, 0);
        expect(repo2.seriesHomeCalls, 0);
      },
    );

    test(
      'maybeAutoRefreshDailyEpg defers XMLTV sync during fullscreen playback and runs when exiting to guide or stopping VOD',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        // Scenario A: Live TV fullscreen -> toggleGuide(true) triggers deferred daily EPG.
        final repoLive = _CountingSmoothnessRepo(
          db: db,
          storedPlaylists: const [samplePlaylist],
        );
        final playerLive = Player(platformPlayer: _FakePlatformPlayer());
        final containerLive = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repoLive),
            kromaControllerProvider.overrideWith(
              () => _SmoothnessTestController(
                fakePlayer: playerLive,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.live,
                  isGuideOpen: false,
                  playlists: const [samplePlaylist],
                  visibleChannels: const [sampleChannel],
                  playingChannel: sampleChannel,
                  isPlaying: true,
                ),
              ),
            ),
          ],
        );
        addTearDown(containerLive.dispose);

        final ctrlLive = containerLive.read(kromaControllerProvider.notifier);
        final ranDuringLive = await ctrlLive.maybeAutoRefreshDailyEpg(
          nowLocal: DateTime(2026, 12, 31, 14, 0),
        );
        expect(ranDuringLive, isFalse);
        expect(ctrlLive.isDailyEpgDeferredForTesting, isTrue);
        expect(repoLive.getEpgStatusCalls, 0);
        expect(repoLive.syncedUrlBatches, isEmpty);

        await ctrlLive.toggleGuide(true);
        await _waitUntil(() => repoLive.syncedUrlBatches.isNotEmpty);
        expect(ctrlLive.isDailyEpgDeferredForTesting, isFalse);
        expect(repoLive.syncedUrlBatches, [
          ['https://epg.example.com/guide.xml.gz'],
        ]);

        // Scenario B: VOD fullscreen -> exitVodToCatalog() triggers deferred daily EPG.
        final repoVod = _CountingSmoothnessRepo(
          db: db,
          storedPlaylists: const [samplePlaylist],
        );
        final playerVod = Player(platformPlayer: _FakePlatformPlayer());
        final containerVod = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repoVod),
            kromaControllerProvider.overrideWith(
              () => _SmoothnessTestController(
                fakePlayer: playerVod,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activeSection: AppSection.movies,
                  isGuideOpen: false,
                  playlists: const [samplePlaylist],
                  playingVod: sampleMovie,
                  isPlaying: true,
                ),
              ),
            ),
          ],
        );
        addTearDown(containerVod.dispose);

        final ctrlVod = containerVod.read(kromaControllerProvider.notifier);
        final ranDuringVod = await ctrlVod.maybeAutoRefreshDailyEpg(
          nowLocal: DateTime(2026, 12, 31, 14, 5),
        );
        expect(ranDuringVod, isFalse);
        expect(ctrlVod.isDailyEpgDeferredForTesting, isTrue);
        expect(repoVod.syncedUrlBatches, isEmpty);

        await ctrlVod.exitVodToCatalog();
        await _waitUntil(() => repoVod.syncedUrlBatches.isNotEmpty);
        expect(ctrlVod.isDailyEpgDeferredForTesting, isFalse);
        expect(repoVod.syncedUrlBatches, [
          ['https://epg.example.com/guide.xml.gz'],
        ]);
      },
    );
  });
}
