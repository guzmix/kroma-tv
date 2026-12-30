import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/core/utils/secret_box.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/models/stream_metrics.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/vod_taxonomy.dart';
import 'package:kroma_tv/features/mobile/mobile_home_tab.dart';
import 'package:kroma_tv/features/mobile/mobile_live_tv_tab.dart';
import 'package:kroma_tv/features/mobile/mobile_shell.dart';
import 'package:kroma_tv/features/mobile/mobile_vod_tabs.dart';
import 'package:kroma_tv/features/sports/sports_provider.dart';
import 'package:kroma_tv/features/sports/sports_tab_view.dart';
import 'package:kroma_tv/features/vod/vod_detail_logic.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _StubPlatformPlayer extends PlatformPlayer {
  _StubPlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'FluidityTest'));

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

class _NoopSportsNotifier extends SportsScheduleNotifier {
  @override
  SportsScheduleState build() => SportsScheduleState();

  @override
  Future<void> ensureLoaded({
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {}
}

VodItem _episode({
  int? id,
  required String seriesName,
  required int season,
  required int episode,
  bool isWatched = false,
  int resumeSec = 0,
  int durationSec = 3000,
  int? lastWatchedMs,
}) {
  final s = season.toString().padLeft(2, '0');
  final e = episode.toString().padLeft(2, '0');
  return VodItem(
    id: id,
    playlistId: 1,
    contentType: MediaContentType.series,
    title: '$seriesName S${s}E$e',
    cleanTitle: 'Episode $season-$episode',
    normalizedTitle: ChannelNameNormalizer.normalize(seriesName),
    groupName: 'Series',
    streamUrl: 'https://iptv.example.com/series/$seriesName/s${s}e$e.mkv',
    seriesName: seriesName,
    seasonNumber: season,
    episodeNumber: episode,
    isWatched: isWatched,
    resumePositionSec: resumeSec,
    durationSec: durationSec,
    lastWatchedMs: lastWatchedMs,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Core models & crypto fluidity optimizations', () {
    test('StreamMetrics implements value equality and hashCode', () {
      const a = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 50.0,
        videoBitrateKbps: 6500,
        videoCodec: 'h264',
        audioCodec: 'aac',
        hwdecCurrent: 'mediacodec',
        isHdr: false,
      );
      const b = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 50.0,
        videoBitrateKbps: 6500,
        videoCodec: 'h264',
        audioCodec: 'aac',
        hwdecCurrent: 'mediacodec',
        isHdr: false,
      );
      const c = StreamMetrics(
        width: 3840,
        height: 2160,
        fps: 50.0,
        videoBitrateKbps: 14000,
        videoCodec: 'hevc',
        audioCodec: 'eac3',
        hwdecCurrent: 'mediacodec',
        isHdr: true,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('EpgProgram ms helpers match DateTime helpers across boundaries', () {
      final start = DateTime.utc(2026, 12, 24, 20, 0);
      final end = DateTime.utc(2026, 12, 24, 21, 0);
      final prog = EpgProgram(
        epgChannelId: 'es.1',
        normalizedChannelKey: 'la1',
        title: 'Telediario',
        startUtcMs: start.millisecondsSinceEpoch,
        endUtcMs: end.millisecondsSinceEpoch,
      );

      final before = DateTime.utc(2026, 12, 24, 19, 30);
      final mid = DateTime.utc(2026, 12, 24, 20, 30);
      final after = DateTime.utc(2026, 12, 24, 21, 15);

      for (final t in [before, mid, after]) {
        final ms = t.millisecondsSinceEpoch;
        expect(prog.isLiveAtMs(ms), prog.isLiveAt(t));
        expect(prog.isPastAtMs(ms), prog.isPastAt(t));
        expect(prog.progressAtMs(ms), closeTo(prog.progressAt(t), 1e-9));
      }
      expect(prog.isLiveAtMs(mid.millisecondsSinceEpoch), isTrue);
      expect(prog.progressAtMs(mid.millisecondsSinceEpoch), closeTo(0.5, 1e-9));
      expect(prog.isPastAtMs(after.millisecondsSinceEpoch), isTrue);
    });

    test('SecretBox cached subkeys roundtrip across multiple plaintexts and reset', () async {
      SharedPreferences.setMockInitialValues({});
      SecretBox.resetCacheForTesting();

      final c1 = await SecretBox.encrypt('super-secret-password-1');
      final c2 = await SecretBox.encrypt('super-secret-password-2');
      expect(c1, isNot(contains('super-secret')));
      expect(c1, isNot(equals(c2)));
      expect(await SecretBox.decrypt(c1), 'super-secret-password-1');
      expect(await SecretBox.decrypt(c2), 'super-secret-password-2');

      final cloudEnc = SecretBox.encryptForCloud('xtream-pass', 'user-42');
      expect(SecretBox.decryptForCloud(cloudEnc, 'user-42'), 'xtream-pass');

      SecretBox.resetCacheForTesting();
      expect(await SecretBox.decrypt(c1), 'super-secret-password-1');
      expect(SecretBox.decryptForCloud(cloudEnc, 'user-42'), 'xtream-pass');
    });

    test('VodTaxonomy.parsePeopleWithKeys deduplicates accents & case', () {
      final parsed = VodTaxonomy.parsePeopleWithKeys(
        'Penélope Cruz, penelope cruz, Javier Bardem, JAVIER BARDEM',
      );
      expect(parsed.map((e) => e.display).toList(), [
        'Penélope Cruz',
        'Javier Bardem',
      ]);
      expect(parsed.map((e) => e.key).toList(), [
        'penelope cruz',
        'javier bardem',
      ]);
    });

    test('VodSeriesProgressHelper & VodDetailLogic sort once and filter cleanly', () {
      final unsorted = [
        _episode(id: 4, seriesName: 'Dark', season: 2, episode: 1),
        _episode(id: 2, seriesName: 'Dark', season: 1, episode: 2),
        _episode(id: 1, seriesName: 'Dark', season: 1, episode: 1, isWatched: true),
        _episode(id: 3, seriesName: 'Dark', season: 2, episode: 2),
      ];
      final sorted = VodSeriesProgressHelper.sortEpisodes(unsorted);
      expect(sorted.map((e) => e.id).toList(), [1, 2, 4, 3]);

      final s2Direct = VodDetailLogic.episodesForSeason(unsorted, 2);
      final s2PreSorted = VodDetailLogic.episodesForSeason(
        sorted,
        2,
        alreadySorted: true,
      );
      expect(s2Direct.map((e) => e.id).toList(), [4, 3]);
      expect(s2PreSorted.map((e) => e.id).toList(), [4, 3]);

      final state = KromaAppState(
        playingVod: sorted[1],
        playingSeriesEpisodes: sorted,
      );
      final next1 = state.nextEpisode;
      final next2 = state.nextEpisode;
      expect(next1?.id, 4);
      expect(identical(next1, next2), isTrue);
    });
  });

  group('SportsScheduleState lazy memoization', () {
    test('memoizes filtered lists, day buckets, and counts across reads and invalidates on copyWith', () {
      final day1 = DateTime.utc(2026, 12, 25, 19, 0);
      final day2 = DateTime.utc(2026, 12, 26, 20, 0);
      final events = [
        SportEvent(
          id: 'ev1',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'LaLiga',
          title: 'Real Madrid vs Barcelona',
          startTimeUtc: day1,
          status: SportEventStatus.live,
          searchQuery: 'real madrid barcelona',
        ),
        SportEvent(
          id: 'ev2',
          sport: SportKind.basketball,
          source: SportEventSource.espn,
          competition: 'NBA',
          title: 'Lakers vs Celtics',
          startTimeUtc: day2,
          status: SportEventStatus.upcoming,
          searchQuery: 'lakers celtics',
        ),
        SportEvent(
          id: 'ev3',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'Champions',
          title: 'Atleti vs Arsenal',
          startTimeUtc: day2,
          status: SportEventStatus.upcoming,
          searchQuery: 'atleti arsenal',
        ),
      ];

      final state = SportsScheduleState(events: events);
      expect(identical(state.sportFilteredEvents, state.sportFilteredEvents), isTrue);
      expect(identical(state.availableDays, state.availableDays), isTrue);
      expect(identical(state.liveEvents, state.liveEvents), isTrue);
      expect(identical(state.upcomingEvents, state.upcomingEvents), isTrue);
      expect(identical(state.upcomingByDay, state.upcomingByDay), isTrue);

      expect(state.totalLiveCount, 1);
      expect(state.totalUpcomingCount, 2);
      expect(state.countForFilter(SportsFilter.football), 2);
      expect(state.countForFilter(SportsFilter.basketball), 1);

      final footballOnly = state.copyWith(activeFilter: SportsFilter.football);
      expect(footballOnly.sportFilteredEvents.length, 2);
      expect(footballOnly.liveEvents.length, 1);
      expect(footballOnly.upcomingEvents.length, 1);
      expect(footballOnly.totalLiveCount, 1);
      expect(footballOnly.totalUpcomingCount, 2);
    });
  });

  group('AppDatabase v9 supplementary indexes & batched series queries', () {
    test('keeps schema v9, installs supplementary indexes, and resolves series summary/continue watching', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final raw = await db.database;
      final version = (await raw.rawQuery('PRAGMA user_version')).first['user_version'];
      expect(version, 9);

      final indexRows = await raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      final indexNames = indexRows.map((r) => r['name'] as String).toSet();
      expect(indexNames, containsAll(['idx_ch_tvg_id', 'idx_vod_type_platform_rank']));

      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Test VOD',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://iptv.example.com/vod.m3u',
        ),
      );
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      await db.replacePlaylistVodItems(plId, [
        _episode(
          seriesName: 'Severance',
          season: 1,
          episode: 1,
          isWatched: true,
          lastWatchedMs: nowMs - 2000,
        ).copyWith(playlistId: plId),
        _episode(
          seriesName: 'Severance',
          season: 1,
          episode: 2,
          resumeSec: 420,
          durationSec: 3000,
          lastWatchedMs: nowMs - 1000,
        ).copyWith(playlistId: plId),
        _episode(
          seriesName: 'Andor',
          season: 1,
          episode: 1,
          resumeSec: 600,
          durationSec: 2800,
          lastWatchedMs: nowMs,
        ).copyWith(playlistId: plId),
      ]);

      final summary = await db.getSeriesSummaryByName(
        'Severance',
        playlistId: plId,
      );
      expect(summary, isNotNull);
      expect(summary!.seriesName, 'Severance');
      expect(summary.episodeCount, 2);

      final home = await db.getVodHomeData(
        MediaContentType.series,
        playlistId: plId,
      );
      expect(home.continueWatching.length, 2);
      expect(home.continueWatching.first.seriesName, 'Andor');
      expect(home.continueWatching.last.seriesName, 'Severance');
    });
  });

  group('Mobile shell lazy tab mounting', () {
    testWidgets('mounts only Home tab on cold start and lazily mounts tabs on visit', (tester) async {
      final state = KromaAppState(
        isLoadingData: false,
        playlists: const [
          PlaylistSource(
            id: 1,
            name: 'Lista',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.example.com/list.m3u',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            kromaControllerProvider.overrideWith(() => _TestKromaController(state)),
            sportsScheduleProvider.overrideWith(() => _NoopSportsNotifier()),
          ],
          child: const MaterialApp(home: KromaMobileShell()),
        ),
      );
      await tester.pump();

      expect(find.byType(MobileHomeTab, skipOffstage: false), findsOneWidget);
      expect(find.byType(SportsTabView, skipOffstage: false), findsNothing);
      expect(find.byType(MobileLiveTvTab, skipOffstage: false), findsNothing);
      expect(find.byType(MobileMoviesTab, skipOffstage: false), findsNothing);
      expect(find.byType(MobileSeriesTab, skipOffstage: false), findsNothing);
      expect(find.byType(MobileFavoritesTab, skipOffstage: false), findsNothing);

      await tester.tap(find.byTooltip('Películas'));
      await tester.pump();
      expect(find.byType(MobileMoviesTab), findsOneWidget);
      expect(find.byType(MobileHomeTab, skipOffstage: false), findsOneWidget);
      expect(find.byType(MobileSeriesTab, skipOffstage: false), findsNothing);

      await tester.tap(find.byTooltip('TV'));
      await tester.pump();
      expect(find.byType(MobileLiveTvTab), findsOneWidget);
      expect(find.byType(MobileMoviesTab, skipOffstage: false), findsOneWidget);
    });
  });
}
