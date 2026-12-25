import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/features/player_screen/widgets/epg_timeline_grid.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:kroma_tv/player/osd_auto_hide.dart';
import 'package:kroma_tv/player/shader_manager.dart';

class _StubPlatformPlayer extends PlatformPlayer {
  _StubPlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'AuditFixTest'));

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
  KromaAppState initial;

  _TestKromaController(this.initial);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _StubPlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initial;
  }
}

VodItem _seriesEpisode({
  required String seriesName,
  required int season,
  required int episode,
  required int playlistId,
}) {
  return VodItem(
    playlistId: playlistId,
    contentType: MediaContentType.series,
    title: '$seriesName S${season}E$episode',
    cleanTitle: 'Episode $season-$episode',
    normalizedTitle: ChannelNameNormalizer.normalize(seriesName),
    groupName: 'Series',
    streamUrl:
        'https://iptv.example.com/series/$seriesName/s${season}e$episode.mkv',
    seriesName: seriesName,
    seasonNumber: season,
    episodeNumber: episode,
  );
}

bool _hasLiveDotNear(WidgetTester tester, String title) {
  final titleFinder = find.text(title);
  if (titleFinder.evaluate().isEmpty) return false;
  final titleBox = tester.getRect(titleFinder);
  final dots = find.byWidgetPredicate((widget) {
    if (widget is! Container) return false;
    final decoration = widget.decoration;
    return decoration is BoxDecoration &&
        decoration.color == AppColors.onAirRed &&
        decoration.shape == BoxShape.circle;
  });
  for (final element in dots.evaluate()) {
    final box = element.renderObject as RenderBox?;
    if (box == null || !box.hasSize) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final horizontallyAdjacent =
        rect.right <= titleBox.left + 2 && titleBox.left - rect.right < 16;
    if ((rect.center.dy - titleBox.center.dy).abs() < 16 &&
        horizontallyAdjacent) {
      return true;
    }
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1 mobile OSD during continuous scrub', () {
    testWidgets('keeps OSD visible while scrubbing continues past the 4s hide delay',
        (tester) async {
      final osd = OsdAutoHideController();
      addTearDown(osd.dispose);
      osd.kick(force: true);
      expect(osd.visible.value, isTrue);

      osd.beginScrub();
      for (var i = 0; i < 24; i++) {
        osd.kick(force: true);
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(osd.visible.value, isTrue);
      expect(osd.isScrubbing, isTrue);

      osd.endScrub();
      await tester.pump(const Duration(seconds: 4));
      expect(osd.visible.value, isFalse);
    });
  });

  group('P2 desktop hover OSD timer', () {
    testWidgets('resets the auto-hide timer while hover events keep arriving',
        (tester) async {
      final osd = OsdAutoHideController();
      addTearDown(osd.dispose);
      osd.kick(force: true);
      await tester.pump(const Duration(seconds: 3));
      expect(osd.visible.value, isTrue);

      for (var i = 0; i < 24; i++) {
        osd.kick(fromHover: true);
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(osd.visible.value, isTrue);

      await tester.pump(const Duration(seconds: 4));
      expect(osd.visible.value, isFalse);
    });
  });

  group('P2 EPG live indicator', () {
    testWidgets('reacts to nowNotifier without waiting for a parent rebuild',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        debugEpgTimelineNow = DateTime.now;
      });

      var now = DateTime.utc(2026, 12, 25, 12, 10);
      debugEpgTimelineNow = () => now;

      const channel = Channel(
        id: 1,
        playlistId: 1,
        channelNumber: 1,
        name: 'La 1 HD',
        normalizedName: 'la1',
        streamUrl: 'https://iptv.example.com/live/1.ts',
        groupName: 'Generalistas',
      );
      final liveNow = EpgProgram(
        epgChannelId: 'la1',
        normalizedChannelKey: 'la1',
        title: 'Telediario Matinal',
        startUtcMs: DateTime.utc(2026, 12, 25, 12, 0).millisecondsSinceEpoch,
        endUtcMs: DateTime.utc(2026, 12, 25, 12, 20).millisecondsSinceEpoch,
      );
      final nextUp = EpgProgram(
        epgChannelId: 'la1',
        normalizedChannelKey: 'la1',
        title: 'Informe Semanal',
        startUtcMs: DateTime.utc(2026, 12, 25, 12, 20).millisecondsSinceEpoch,
        endUtcMs: DateTime.utc(2026, 12, 25, 13, 30).millisecondsSinceEpoch,
      );

      final ctrl = _TestKromaController(
        KromaAppState(
          isLoadingData: false,
          visibleChannels: const [channel],
          highlightedChannel: channel,
          timelineStartLocal: DateTime.utc(2026, 12, 25, 12, 0).toLocal(),
          timelineVisibleHours: 3,
          epgWindowMap: {
            'norm:la1': [liveNow, nextUp],
          },
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            kromaControllerProvider.overrideWith(() => ctrl),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  EpgTimelineGrid(),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Telediario Matinal'), findsOneWidget);
      expect(find.text('Informe Semanal'), findsOneWidget);
      expect(_hasLiveDotNear(tester, 'Telediario Matinal'), isTrue);
      expect(_hasLiveDotNear(tester, 'Informe Semanal'), isFalse);

      now = DateTime.utc(2026, 12, 25, 12, 25);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();

      expect(_hasLiveDotNear(tester, 'Telediario Matinal'), isFalse);
      expect(_hasLiveDotNear(tester, 'Informe Semanal'), isTrue);
    });
  });

  group('P2 ShaderManager content-hash stamp', () {
    late Directory supportDir;

    setUp(() async {
      supportDir = await Directory.systemTemp.createTemp('kroma_shader_stamp_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            return supportDir.path;
          }
          return null;
        },
      );
      ShaderManager.instance.resetForTesting();
    });

    tearDown(() async {
      ShaderManager.instance.resetForTesting();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      if (await supportDir.exists()) {
        await supportDir.delete(recursive: true);
      }
    });

    test('rewrites extracted shaders when the stamp hash no longer matches',
        () async {
      await ShaderManager.instance.ensureInitialized();
      final shaderDir = Directory(p.join(supportDir.path, 'kroma_shaders_v1'));
      final stampFile = File(p.join(shaderDir.path, '.kroma_shaders_stamp_v1'));
      final casFile = File(p.join(shaderDir.path, 'CAS-scaled.glsl'));

      final expectedStamp = await ShaderManager.instance.debugContentStamp();
      expect(await stampFile.readAsString(), expectedStamp);
      expect(expectedStamp.startsWith('14_shaders_v2:'), isTrue);

      await casFile.writeAsString('stale-shader-source');
      await stampFile.writeAsString('14_shaders_v1');
      ShaderManager.instance.resetForTesting();

      await ShaderManager.instance.ensureInitialized();
      expect(await stampFile.readAsString(), expectedStamp);
      expect(await casFile.readAsString(), isNot('stale-shader-source'));
      expect(await casFile.readAsString(), contains('SHARPNESS'));
    });
  });

  group('P2 AppDatabase EPG and series audit fixes', () {
    test('in-flight alias cache fill cannot overwrite a newer replaceEpgData',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final now = DateTime.now().toUtc();
      final live = EpgProgram(
        epgChannelId: 'cid.live',
        normalizedChannelKey: 'lalive',
        title: 'Ahora',
        startUtcMs: now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
        endUtcMs: now.add(const Duration(minutes: 50)).millisecondsSinceEpoch,
      );

      await db.replaceEpgData([live], {'oldalias': 'cid.live'});
      db.debugClearEpgAliasesCache();

      final gate = Completer<void>();
      db.debugBeforeEpgAliasCacheWrite = () => gate.future;

      final pending = db.getNowPlayingMap();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      db.debugBeforeEpgAliasCacheWrite = null;
      await db.replaceEpgData([live], {'newalias': 'cid.live'});
      gate.complete();
      final nowMap = await pending;

      expect(
        db.debugEpgAliasesCache?.map((e) => e.norm).toList(),
        ['newalias'],
      );
      expect(nowMap.containsKey('norm:newalias'), isTrue);
      expect(nowMap.containsKey('norm:oldalias'), isFalse);
    });

    test('getNowPlayingMap keeps currently airing programmes started >24h ago',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final now = DateTime.now().toUtc();
      final marathon = EpgProgram(
        epgChannelId: 'cid.marathon',
        normalizedChannelKey: 'marathon',
        title: 'Maraton 30h',
        startUtcMs:
            now.subtract(const Duration(hours: 30)).millisecondsSinceEpoch,
        endUtcMs: now.add(const Duration(hours: 2)).millisecondsSinceEpoch,
      );
      final ended = EpgProgram(
        epgChannelId: 'cid.ended',
        normalizedChannelKey: 'ended',
        title: 'Ya termino',
        startUtcMs:
            now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch,
        endUtcMs: now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
      );

      await db.replaceEpgData([marathon, ended], const {});
      final nowMap = await db.getNowPlayingMap();
      expect(nowMap['cid.marathon']?.title, 'Maraton 30h');
      expect(nowMap.containsKey('cid.ended'), isFalse);
    });

    test('getSeriesSummaryByName does not merge normalized_title collisions',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Series',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://iptv.example.com/series.m3u',
        ),
      );
      expect(ChannelNameNormalizer.normalize('Dark'), 'dark');
      expect(ChannelNameNormalizer.normalize('Dark HD'), 'dark');

      await db.replacePlaylistVodItems(plId, [
        _seriesEpisode(
          seriesName: 'Dark',
          season: 1,
          episode: 1,
          playlistId: plId,
        ),
        _seriesEpisode(
          seriesName: 'Dark',
          season: 1,
          episode: 2,
          playlistId: plId,
        ),
        _seriesEpisode(
          seriesName: 'Dark HD',
          season: 1,
          episode: 1,
          playlistId: plId,
        ),
      ]);

      final dark = await db.getSeriesSummaryByName('Dark', playlistId: plId);
      final darkHd =
          await db.getSeriesSummaryByName('Dark HD', playlistId: plId);
      expect(dark, isNotNull);
      expect(darkHd, isNotNull);
      expect(dark!.seriesName, 'Dark');
      expect(dark.episodeCount, 2);
      expect(darkHd!.seriesName, 'Dark HD');
      expect(darkHd.episodeCount, 1);
    });
  });
}
