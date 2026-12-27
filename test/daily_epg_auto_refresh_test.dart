import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/epg_update_status.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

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

class _FakeEpgRepository extends IptvRepository {
  EpgUpdateStatus storedStatus;
  List<PlaylistSource> storedPlaylists;
  Map<String, EpgProgram> nowPlaying;
  bool shouldFailSync = false;
  DateTime Function() clockLocal;

  int getStatusCalls = 0;
  final List<List<String>> syncedUrlBatches = [];

  _FakeEpgRepository({
    required AppDatabase db,
    required this.storedStatus,
    required this.storedPlaylists,
    required this.clockLocal,
  }) : nowPlaying = const {},
       super(db: db);

  @override
  Future<List<PlaylistSource>> getPlaylists() async => storedPlaylists;

  @override
  Future<EpgUpdateStatus> getEpgUpdateStatus() async {
    getStatusCalls++;
    return storedStatus;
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
    if (shouldFailSync) {
      storedStatus = EpgUpdateStatus(
        lastUpdatedMs: clockLocal().millisecondsSinceEpoch,
        success: false,
        summary: 'Error de red',
        errorMessage: 'Timeout XMLTV',
        urlCount: epgUrls.length,
      );
      throw Exception('Timeout XMLTV');
    }
    final now = clockLocal();
    storedStatus = EpgUpdateStatus(
      lastUpdatedMs: now.millisecondsSinceEpoch,
      success: true,
      summary: '42 programas sincronizados',
      programCount: 42,
      urlCount: epgUrls.length,
    );
    nowPlaying = {
      'la1.es': EpgProgram(
        epgChannelId: 'la1.es',
        normalizedChannelKey: 'la1',
        title: 'Telediario Actualizado ${now.day}',
        startUtcMs:
            now.toUtc().subtract(const Duration(minutes: 15)).millisecondsSinceEpoch,
        endUtcMs:
            now.toUtc().add(const Duration(minutes: 45)).millisecondsSinceEpoch,
      ),
    };
    return 42;
  }

  @override
  Future<Map<String, EpgProgram>> getNowPlayingMap() async => nowPlaying;
}

class _TestEpgController extends KromaController {
  final KromaAppState initialState;
  final Duration deferredDelay;

  _TestEpgController(
    this.initialState, {
    this.deferredDelay = const Duration(milliseconds: 20),
  });

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = true;
    debugDeferredLoadDelay = deferredDelay;
    super.build();
    return initialState;
  }
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('EpgUpdateStatus.needsDailyRefresh', () {
    test('returns true when never updated or last attempt failed today', () {
      final today = DateTime(2026, 12, 26, 10, 30);

      expect(const EpgUpdateStatus.never().needsDailyRefresh(nowLocal: today), isTrue);

      final failedToday = EpgUpdateStatus(
        lastUpdatedMs: DateTime(2026, 12, 26, 8, 0).millisecondsSinceEpoch,
        success: false,
        summary: 'Fallo',
        errorMessage: 'HTTP 503',
      );
      expect(failedToday.needsDailyRefresh(nowLocal: today), isTrue);
    });

    test('returns false when already succeeded today and true after midnight or previous day', () {
      final updatedAt = DateTime(2026, 12, 26, 8, 15);
      final status = EpgUpdateStatus(
        lastUpdatedMs: updatedAt.millisecondsSinceEpoch,
        success: true,
        summary: 'OK',
        programCount: 120,
      );

      // Same local day later
      expect(
        status.needsDailyRefresh(nowLocal: DateTime(2026, 12, 26, 23, 59, 59)),
        isFalse,
      );

      // Exact same timestamp
      expect(status.needsDailyRefresh(nowLocal: updatedAt), isFalse);

      // Midnight rollover -> next local day
      expect(
        status.needsDailyRefresh(nowLocal: DateTime(2026, 12, 27, 0, 0, 1)),
        isTrue,
      );

      // Yesterday's success checked today
      final yesterdayStatus = EpgUpdateStatus(
        lastUpdatedMs: DateTime(2026, 12, 25, 23, 59, 59).millisecondsSinceEpoch,
        success: true,
        summary: 'OK',
      );
      expect(
        yesterdayStatus.needsDailyRefresh(nowLocal: DateTime(2026, 12, 26, 0, 0, 1)),
        isTrue,
      );

      // Clock moved backwards (lastUpdatedLocal in the future)
      expect(
        status.needsDailyRefresh(nowLocal: DateTime(2026, 12, 26, 7, 0)),
        isTrue,
      );
    });
  });

  group('KromaController.maybeAutoRefreshDailyEpg', () {
    const playlistWithEpg = PlaylistSource(
      id: 1,
      name: 'Lista EPG',
      type: PlaylistType.m3uUrl,
      urlOrPath: 'https://iptv.example.com/list.m3u',
      epgUrl: 'https://epg.example.com/guide.xml.gz',
    );
    const playlistWithoutEpg = PlaylistSource(
      id: 2,
      name: 'Sin EPG',
      type: PlaylistType.m3uUrl,
      urlOrPath: 'https://iptv.example.com/no-epg.m3u',
      epgUrl: '   ',
    );

    test('triggers silent sync once on first entry, skips same day, and runs again next day', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      var currentLocal = DateTime(2026, 12, 26, 9, 0);
      final repo = _FakeEpgRepository(
        db: db,
        storedStatus: const EpgUpdateStatus.never(),
        storedPlaylists: const [playlistWithEpg],
        clockLocal: () => currentLocal,
      );

      final container = ProviderContainer(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(
            () => _TestEpgController(
              KromaAppState(
                isLoadingData: false,
                activeSection: AppSection.home,
                isGuideOpen: false,
                playlists: const [playlistWithEpg],
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(kromaControllerProvider.notifier);

      // 1. First entry of the day -> silent sync + refreshes nowPlayingEpg + no toast
      final firstRan = await ctrl.maybeAutoRefreshDailyEpg(nowLocal: currentLocal);
      expect(firstRan, isTrue);
      expect(repo.syncedUrlBatches, [
        ['https://epg.example.com/guide.xml.gz'],
      ]);
      final afterFirst = container.read(kromaControllerProvider);
      expect(afterFirst.isSyncingEpg, isFalse);
      expect(afterFirst.statusToast, isNull);
      expect(
        afterFirst.nowPlayingEpg['la1.es']?.title,
        'Telediario Actualizado 26',
      );

      // 2. Second call same day (normal and forceCheck) -> skips sync
      currentLocal = DateTime(2026, 12, 26, 18, 30);
      expect(
        await ctrl.maybeAutoRefreshDailyEpg(nowLocal: currentLocal),
        isFalse,
      );
      expect(
        await ctrl.maybeAutoRefreshDailyEpg(
          nowLocal: currentLocal,
          forceCheck: true,
        ),
        isFalse,
      );
      expect(repo.syncedUrlBatches, hasLength(1));

      // 3. Next local day -> triggers sync again silently
      currentLocal = DateTime(2026, 12, 27, 8, 5);
      final nextDayRan = await ctrl.maybeAutoRefreshDailyEpg(nowLocal: currentLocal);
      expect(nextDayRan, isTrue);
      expect(repo.syncedUrlBatches, hasLength(2));
      expect(
        container.read(kromaControllerProvider).nowPlayingEpg['la1.es']?.title,
        'Telediario Actualizado 27',
      );
      expect(container.read(kromaControllerProvider).statusToast, isNull);
    });

    test('does nothing when playlists have no configured EPG URLs', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final repo = _FakeEpgRepository(
        db: db,
        storedStatus: const EpgUpdateStatus.never(),
        storedPlaylists: const [playlistWithoutEpg],
        clockLocal: () => DateTime(2026, 12, 26, 10, 0),
      );

      final container = ProviderContainer(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(
            () => _TestEpgController(
              KromaAppState(
                isLoadingData: false,
                playlists: const [playlistWithoutEpg],
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(kromaControllerProvider.notifier);
      final ran = await ctrl.maybeAutoRefreshDailyEpg(
        nowLocal: DateTime(2026, 12, 26, 10, 0),
      );
      expect(ran, isFalse);
      expect(repo.getStatusCalls, 0);
      expect(repo.syncedUrlBatches, isEmpty);
    });

    test('does not retry in a loop on the same day in the same session after a network failure', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      var currentLocal = DateTime(2026, 12, 26, 11, 0);
      final repo = _FakeEpgRepository(
        db: db,
        storedStatus: const EpgUpdateStatus.never(),
        storedPlaylists: const [playlistWithEpg],
        clockLocal: () => currentLocal,
      )..shouldFailSync = true;

      final container = ProviderContainer(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(
            () => _TestEpgController(
              KromaAppState(
                isLoadingData: false,
                playlists: const [playlistWithEpg],
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(kromaControllerProvider.notifier);

      // Attempt 1 fails silently (no error toast, resets isSyncingEpg)
      expect(
        await ctrl.maybeAutoRefreshDailyEpg(nowLocal: currentLocal),
        isTrue,
      );
      expect(repo.syncedUrlBatches, hasLength(1));
      expect(container.read(kromaControllerProvider).isSyncingEpg, isFalse);
      expect(container.read(kromaControllerProvider).statusToast, isNull);

      // Attempt 2 same day in same session does NOT loop
      currentLocal = DateTime(2026, 12, 26, 15, 0);
      expect(
        await ctrl.maybeAutoRefreshDailyEpg(nowLocal: currentLocal),
        isFalse,
      );
      expect(repo.syncedUrlBatches, hasLength(1));

      // Next day recovers cleanly when network returns
      repo.shouldFailSync = false;
      currentLocal = DateTime(2026, 12, 27, 9, 0);
      expect(
        await ctrl.maybeAutoRefreshDailyEpg(nowLocal: currentLocal),
        isTrue,
      );
      expect(repo.syncedUrlBatches, hasLength(2));
    });

    test('manual refreshAllEpg keeps visible toast feedback while reloadLibrary triggers deferred silent daily refresh', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      await db.insertPlaylist(playlistWithEpg);
      final savedPlaylists = await db.getPlaylists();

      final currentLocal = DateTime.now();
      final repo = _FakeEpgRepository(
        db: db,
        storedStatus: const EpgUpdateStatus.never(),
        storedPlaylists: savedPlaylists,
        clockLocal: () => currentLocal,
      );

      final container = ProviderContainer(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(
            () => _TestEpgController(
              KromaAppState(isLoadingData: false),
              deferredDelay: const Duration(milliseconds: 10),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(kromaControllerProvider.notifier);
      await ctrl.reloadLibrary();
      // Non-blocking: sync has not run synchronously before deferred timer fires
      expect(repo.syncedUrlBatches, isEmpty);

      await _waitFor(() => repo.syncedUrlBatches.isNotEmpty);
      expect(repo.syncedUrlBatches, hasLength(1));
      expect(container.read(kromaControllerProvider).statusToast, isNull);

      // Manual refresh keeps user-visible toast
      await ctrl.refreshAllEpg();
      expect(repo.syncedUrlBatches, hasLength(2));
      expect(
        container.read(kromaControllerProvider).statusToast,
        'Guía EPG actualizada (42 programas)',
      );
    });
  });
}
