import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/core/constants/app_constants.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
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

class _VariantOriginTestController extends KromaController {
  final Player fakePlayer;
  final KromaAppState initialState;

  _VariantOriginTestController({
    required this.fakePlayer,
    required this.initialState,
  });

  @override
  KromaAppState build() {
    debugPlayerOverride = fakePlayer;
    debugSkipBoot = true;
    debugUseMobileUiOverride = false;
    debugIsDesktopOverride = false;
    debugEnableLiveStartupWatchdog = false;
    debugForceAndroidSurfaceWait = false;
    debugPropertySetter = (_, _) {};
    debugQualityPropertySetter = (_, _) async {};
    debugConfigureBaselineOverride = (_) async {};
    super.build();
    return initialState;
  }

  @override
  Future<void> ensureEpgWindowLoaded() async {}
}

class _TestVariantRepo extends IptvRepository {
  _TestVariantRepo({required AppDatabase db}) : super(db: db);

  @override
  Future<void> markWatched(Channel channel) async {}
}

Future<int> _seedVariantLibrary(AppDatabase db) async {
  final plId = await db.insertPlaylist(
    const PlaylistSource(
      name: 'Lista España',
      type: PlaylistType.m3uUrl,
      urlOrPath: 'https://iptv.example.com/es.m3u',
    ),
  );
  await db.replacePlaylistChannels(plId, [
    Channel(
      playlistId: plId,
      channelNumber: 1,
      name: 'Canal Previo',
      normalizedName: 'canalprevio',
      tvgId: 'prev.es',
      streamUrl: 'https://iptv.example.com/live/prev.ts',
      groupName: 'G1',
    ),
    Channel(
      playlistId: plId,
      channelNumber: 2,
      name: 'LaLiga TV HD',
      normalizedName: 'laligatv',
      tvgId: 'laliga.es',
      streamUrl: 'https://iptv.example.com/live/laliga_a.ts',
      groupName: 'G1',
      isFavorite: true,
    ),
    Channel(
      playlistId: plId,
      channelNumber: 3,
      name: 'Canal Siguiente',
      normalizedName: 'canalsiguiente',
      tvgId: 'next.es',
      streamUrl: 'https://iptv.example.com/live/next.ts',
      groupName: 'G1',
    ),
    Channel(
      playlistId: plId,
      channelNumber: 4,
      name: 'LaLiga TV FHD',
      normalizedName: 'laligatv',
      tvgId: 'laliga.es',
      streamUrl: 'https://iptv.example.com/live/laliga_b.ts',
      groupName: 'G2',
    ),
    Channel(
      playlistId: plId,
      channelNumber: 5,
      name: 'LaLiga TV 4K',
      normalizedName: 'laligatv',
      tvgId: 'laliga.es',
      streamUrl: 'https://iptv.example.com/live/laliga_c.ts',
      groupName: 'G2',
    ),
    Channel(
      playlistId: plId,
      channelNumber: 6,
      name: 'Cine Acción',
      normalizedName: 'cineaccion',
      tvgId: 'cine.es',
      streamUrl: 'https://iptv.example.com/live/cine.ts',
      groupName: 'G3',
    ),
  ]);

  final nowUtc = DateTime.now().toUtc();
  await db.replaceEpgData(
    [
      EpgProgram(
        epgChannelId: 'laliga.es',
        normalizedChannelKey: 'laligaes',
        title: 'Partido en Directo',
        startUtcMs:
            nowUtc.subtract(const Duration(minutes: 15)).millisecondsSinceEpoch,
        endUtcMs: nowUtc.add(const Duration(minutes: 75)).millisecondsSinceEpoch,
      ),
      EpgProgram(
        epgChannelId: 'cine.es',
        normalizedChannelKey: 'cinees',
        title: 'Película Nocturna',
        startUtcMs:
            nowUtc.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
        endUtcMs: nowUtc.add(const Duration(minutes: 90)).millisecondsSinceEpoch,
      ),
    ],
    const {},
  );

  return plId;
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

  group('EPG return origin anchor across channel variant switches', () {
    test(
      'switching variants B -> C and reconnecting keeps EPG return anchor on original channel A in G1 while playing C',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await db.closeForTesting();
        });
        final plId = await _seedVariantLibrary(db);
        final repo = _TestVariantRepo(db: db);

        final groups = await repo.getGroupSummaries(playlistId: plId);
        final g1Channels = await repo.getChannelsForGroup('G1', playlistId: plId);
        final g2Channels = await repo.getChannelsForGroup('G2', playlistId: plId);
        final nowMap = await repo.getNowPlayingMap();

        final chA = g1Channels.firstWhere((c) => c.name == 'LaLiga TV HD');
        final chB = g2Channels.firstWhere((c) => c.name == 'LaLiga TV FHD');
        final chC = g2Channels.firstWhere((c) => c.name == 'LaLiga TV 4K');

        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _VariantOriginTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: plId,
                  activeSection: AppSection.live,
                  isGuideOpen: true,
                  groups: groups,
                  selectedGroupKey: 'G1',
                  visibleChannels: g1Channels,
                  highlightedChannel: chA,
                  nowPlayingEpg: nowMap,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        // 1. Open original channel A from EPG group G1.
        await ctrl.playChannel(chA, keepGuideOpen: false);
        expect(ctrl.state.playingChannel?.id, chA.id);
        expect(ctrl.state.isGuideOpen, isFalse);

        // 2. Switch to variant B (group G2) preserving EPG origin.
        await ctrl.playChannel(
          chB,
          keepGuideOpen: false,
          preserveEpgOrigin: true,
        );
        expect(ctrl.state.playingChannel?.id, chB.id);
        expect(ctrl.state.highlightedChannel?.id, chA.id);

        // 3. Switch again to variant C (group G2) preserving EPG origin.
        await ctrl.playChannel(
          chC,
          keepGuideOpen: false,
          preserveEpgOrigin: true,
        );
        expect(ctrl.state.playingChannel?.id, chC.id);
        expect(ctrl.state.highlightedChannel?.id, chA.id);

        // 4. Reconnect on C must also preserve the EPG return anchor on A.
        await ctrl.playChannel(
          chC,
          keepGuideOpen: false,
          isReconnect: true,
        );
        expect(ctrl.state.playingChannel?.id, chC.id);
        expect(ctrl.state.highlightedChannel?.id, chA.id);

        // 5. Press Back (toggleGuide(true)): lands in G1 highlighting A while C keeps playing.
        await ctrl.toggleGuide(true);
        final after = container.read(kromaControllerProvider);
        expect(after.isGuideOpen, isTrue);
        expect(after.selectedGroupKey, 'G1');
        expect(after.highlightedChannel?.id, chA.id);
        expect(after.selectedProgram?.title, 'Partido en Directo');
        expect(after.playingChannel?.id, chC.id);
      },
    );

    test(
      'opening A from virtual group Favoritos and switching to variant B returns to Favoritos highlighting A',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await db.closeForTesting();
        });
        final plId = await _seedVariantLibrary(db);
        final repo = _TestVariantRepo(db: db);

        final groups = await repo.getGroupSummaries(playlistId: plId);
        final favChannels = await repo.getChannelsForGroup(
          AppConstants.groupFavorites,
          playlistId: plId,
        );
        final g2Channels = await repo.getChannelsForGroup('G2', playlistId: plId);
        final nowMap = await repo.getNowPlayingMap();

        final chA = favChannels.single;
        final chB = g2Channels.firstWhere((c) => c.name == 'LaLiga TV FHD');

        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _VariantOriginTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: plId,
                  activeSection: AppSection.live,
                  isGuideOpen: true,
                  groups: groups,
                  selectedGroupKey: AppConstants.groupFavorites,
                  visibleChannels: favChannels,
                  highlightedChannel: chA,
                  nowPlayingEpg: nowMap,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        await ctrl.playChannel(chA, keepGuideOpen: false);
        await ctrl.playChannel(
          chB,
          keepGuideOpen: false,
          preserveEpgOrigin: true,
        );

        // Even if visibleChannels temporarily reflects another group, toggleGuide
        // must prioritize _epgReturnGroupKey (Favoritos) over anchor.groupName (G1).
        ctrl.state = ctrl.state.copyWith(
          selectedGroupKey: 'G2',
          visibleChannels: g2Channels,
        );

        await ctrl.toggleGuide(true);
        final after = container.read(kromaControllerProvider);
        expect(after.isGuideOpen, isTrue);
        expect(after.selectedGroupKey, AppConstants.groupFavorites);
        expect(after.highlightedChannel?.id, chA.id);
        expect(after.playingChannel?.id, chB.id);
      },
    );

    test(
      'opening A from Home and switching to variant B returns to A.groupName (G1) highlighting A',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await db.closeForTesting();
        });
        final plId = await _seedVariantLibrary(db);
        final repo = _TestVariantRepo(db: db);

        final groups = await repo.getGroupSummaries(playlistId: plId);
        final g1Channels = await repo.getChannelsForGroup('G1', playlistId: plId);
        final g2Channels = await repo.getChannelsForGroup('G2', playlistId: plId);
        final g3Channels = await repo.getChannelsForGroup('G3', playlistId: plId);
        final nowMap = await repo.getNowPlayingMap();

        final chA = g1Channels.firstWhere((c) => c.name == 'LaLiga TV HD');
        final chB = g2Channels.firstWhere((c) => c.name == 'LaLiga TV FHD');

        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _VariantOriginTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: plId,
                  activeSection: AppSection.home,
                  isGuideOpen: true,
                  groups: groups,
                  selectedGroupKey: 'G3',
                  visibleChannels: g3Channels,
                  nowPlayingEpg: nowMap,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        await ctrl.playChannel(chA, keepGuideOpen: false);
        await ctrl.playChannel(
          chB,
          keepGuideOpen: false,
          preserveEpgOrigin: true,
        );

        await ctrl.toggleGuide(true);
        final after = container.read(kromaControllerProvider);
        expect(after.isGuideOpen, isTrue);
        expect(after.activeSection, AppSection.live);
        expect(after.selectedGroupKey, 'G1');
        expect(after.highlightedChannel?.id, chA.id);
        expect(after.playingChannel?.id, chB.id);
      },
    );

    test(
      'zapRelative(1) after switching to variant B from another group advances from original channel A and updates the anchor',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await db.closeForTesting();
        });
        final plId = await _seedVariantLibrary(db);
        final repo = _TestVariantRepo(db: db);

        final groups = await repo.getGroupSummaries(playlistId: plId);
        final g1Channels = await repo.getChannelsForGroup('G1', playlistId: plId);
        final g2Channels = await repo.getChannelsForGroup('G2', playlistId: plId);

        final chA = g1Channels[1]; // LaLiga TV HD (index 1 in G1)
        final chNext = g1Channels[2]; // Canal Siguiente (index 2 in G1)
        final chB = g2Channels.firstWhere((c) => c.name == 'LaLiga TV FHD');

        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _VariantOriginTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: plId,
                  activeSection: AppSection.live,
                  isGuideOpen: true,
                  groups: groups,
                  selectedGroupKey: 'G1',
                  visibleChannels: g1Channels,
                  highlightedChannel: chA,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        await ctrl.playChannel(chA, keepGuideOpen: false);
        await ctrl.playChannel(
          chB,
          keepGuideOpen: false,
          preserveEpgOrigin: true,
        );
        expect(ctrl.state.playingChannel?.id, chB.id);

        // CH+ must step from original channel A (index 1 -> index 2), NOT reset to index 0.
        await ctrl.zapRelative(1);
        expect(ctrl.state.playingChannel?.id, chNext.id);

        // Anchor must now point to chNext.
        await ctrl.toggleGuide(true);
        expect(ctrl.state.selectedGroupKey, 'G1');
        expect(ctrl.state.highlightedChannel?.id, chNext.id);
      },
    );

    test(
      'normal playChannel(D) replaces anchor and stopLivePlayback clears anchor',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await db.closeForTesting();
        });
        final plId = await _seedVariantLibrary(db);
        final repo = _TestVariantRepo(db: db);

        final groups = await repo.getGroupSummaries(playlistId: plId);
        final g1Channels = await repo.getChannelsForGroup('G1', playlistId: plId);
        final g2Channels = await repo.getChannelsForGroup('G2', playlistId: plId);
        final g3Channels = await repo.getChannelsForGroup('G3', playlistId: plId);
        final nowMap = await repo.getNowPlayingMap();

        final chA = g1Channels.firstWhere((c) => c.name == 'LaLiga TV HD');
        final chB = g2Channels.firstWhere((c) => c.name == 'LaLiga TV FHD');
        final chD = g3Channels.single;

        final player = Player(platformPlayer: _FakePlatformPlayer());
        final container = ProviderContainer(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(
              () => _VariantOriginTestController(
                fakePlayer: player,
                initialState: KromaAppState(
                  isLoadingData: false,
                  activePlaylistId: plId,
                  activeSection: AppSection.live,
                  isGuideOpen: true,
                  groups: groups,
                  selectedGroupKey: 'G1',
                  visibleChannels: g1Channels,
                  highlightedChannel: chA,
                  nowPlayingEpg: nowMap,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);

        await ctrl.playChannel(chA, keepGuideOpen: false);
        await ctrl.playChannel(
          chB,
          keepGuideOpen: false,
          preserveEpgOrigin: true,
        );

        // Normal channel switch to D (e.g. Recents/Search) updates anchor to D.
        await ctrl.playChannel(chD, keepGuideOpen: false);
        await ctrl.toggleGuide(true);
        expect(ctrl.state.selectedGroupKey, 'G3');
        expect(ctrl.state.highlightedChannel?.id, chD.id);
        expect(ctrl.state.selectedProgram?.title, 'Película Nocturna');

        // Re-anchor on A -> B, then stopLivePlayback clears anchor completely.
        await ctrl.playChannel(chA, keepGuideOpen: false);
        await ctrl.playChannel(
          chB,
          keepGuideOpen: false,
          preserveEpgOrigin: true,
        );
        await ctrl.stopLivePlayback();
        expect(ctrl.state.playingChannel, isNull);

        // Mounting a new playingChannel directly (no playChannel call) falls back to playingChannel.
        ctrl.state = ctrl.state.copyWith(
          isGuideOpen: false,
          selectedGroupKey: 'G1',
          visibleChannels: g1Channels,
          playingChannel: chD,
        );
        await ctrl.toggleGuide(true);
        expect(ctrl.state.selectedGroupKey, 'G3');
        expect(ctrl.state.highlightedChannel?.id, chD.id);
      },
    );
  });
}
