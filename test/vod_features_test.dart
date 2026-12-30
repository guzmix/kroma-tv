import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/cloud_sync_payload.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/subtitle_settings.dart';
import 'package:kroma_tv/data/models/vod_audio_subtitle_pref.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/episode_segments_service.dart';
import 'package:kroma_tv/features/player_screen/widgets/audio_subtitle_dialog.dart';
import 'package:kroma_tv/features/player_screen/widgets/osd_channel_banner.dart';
import 'package:kroma_tv/features/player_screen/widgets/vod_segment_overlay.dart';
import 'package:kroma_tv/features/vod/widgets/vod_detail_dialogs.dart';
import 'package:kroma_tv/features/vod/widgets/vod_nuvio_shelves.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

VodItem _makeEpisode({
  int? id,
  int playlistId = 1,
  String seriesName = 'Breaking Bad',
  int season = 1,
  int episode = 1,
  bool isWatched = false,
  int resumeSec = 0,
  int durationSec = 2800,
  int? lastWatchedMs,
  String? imdbId = 'tt0903747',
}) {
  return VodItem(
    id: id,
    playlistId: playlistId,
    contentType: MediaContentType.series,
    title: '$seriesName S0${season}E0$episode',
    cleanTitle: seriesName,
    normalizedTitle: 'breakingbad',
    groupName: 'Series',
    streamUrl: 'https://vod.example/$seriesName/s${season}e$episode.mkv',
    seriesName: seriesName,
    seasonNumber: season,
    episodeNumber: episode,
    imdbId: imdbId,
    isWatched: isWatched,
    resumePositionSec: resumeSec,
    durationSec: durationSec,
    lastWatchedMs: lastWatchedMs,
  );
}

void main() {
  group('1. Watched episodes, smart Continue Watching & DB/Cloud persistence', () {
    test(
      'resolveSeriesContinueItem returns in-progress episode, advances to next at 0:00 when completed, and clears after last episode',
      () {
        // Case A: Episode 1 in progress -> stays on E01 with its position
        final inProgressEps = [
          _makeEpisode(id: 1, episode: 1, resumeSec: 720, lastWatchedMs: 1000),
          _makeEpisode(id: 2, episode: 2),
        ];
        final resA =
            VodSeriesProgressHelper.resolveSeriesContinueItem(inProgressEps);
        expect(resA?.id, 1);
        expect(resA?.resumePositionSec, 720);
        expect(resA?.hasResume, isTrue);

        // Case B: Episode 1 watched -> Continue Watching shows Episode 2 at 0:00
        final afterE1Watched = [
          _makeEpisode(
            id: 1,
            episode: 1,
            isWatched: true,
            resumeSec: 0,
            lastWatchedMs: 2000,
          ),
          _makeEpisode(id: 2, episode: 2),
          _makeEpisode(id: 3, episode: 3),
        ];
        final resB =
            VodSeriesProgressHelper.resolveSeriesContinueItem(afterE1Watched);
        expect(resB?.id, 2);
        expect(resB?.episodeNumber, 2);
        expect(resB?.resumePositionSec, 0);
        expect(resB?.isWatched, isFalse);
        expect(resB?.lastWatchedMs, 2000);

        // Case C: Last available episode watched -> removed from Continue Watching
        final allWatched = [
          _makeEpisode(id: 1, episode: 1, isWatched: true, lastWatchedMs: 1000),
          _makeEpisode(id: 2, episode: 2, isWatched: true, lastWatchedMs: 3000),
        ];
        expect(
          VodSeriesProgressHelper.resolveSeriesContinueItem(allWatched),
          isNull,
        );
      },
    );

    test(
      'resolveSeriesPrimaryPlayEpisode targets in-progress or next unwatched episode',
      () {
        final epsWithNext = [
          _makeEpisode(id: 1, episode: 1, isWatched: true, lastWatchedMs: 1000),
          _makeEpisode(id: 2, episode: 2, isWatched: false),
          _makeEpisode(id: 3, episode: 3, isWatched: false),
        ];
        expect(
          VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(epsWithNext)
              ?.id,
          2,
        );

        final epsWithResume = [
          _makeEpisode(id: 1, episode: 1, isWatched: true, lastWatchedMs: 1000),
          _makeEpisode(
            id: 2,
            episode: 2,
            resumeSec: 400,
            lastWatchedMs: 2000,
          ),
          _makeEpisode(id: 3, episode: 3),
        ];
        expect(
          VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(epsWithResume)
              ?.id,
          2,
        );
      },
    );

    test(
      'SQLite persists isWatched across playlist refresh, drives smart Continue Watching, and syncs across DBs via CloudSyncPayload',
      () async {
        final dbA = await AppDatabase.openInMemoryForTesting();
        final dbB = await AppDatabase.openInMemoryForTesting();
        addTearDown(() async {
          await dbA.closeForTesting();
          await dbB.closeForTesting();
        });

        final pl = PlaylistSource(
          name: 'Test IPTV',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://iptv.test/main.m3u',
          userAgent: 'VLC/3.0',
        );
        final plIdA = await dbA.insertPlaylist(pl);
        final plIdB = await dbB.insertPlaylist(pl);

        final episodesA = [
          _makeEpisode(playlistId: plIdA, season: 1, episode: 1),
          _makeEpisode(playlistId: plIdA, season: 1, episode: 2),
        ];
        final episodesB = [
          _makeEpisode(playlistId: plIdB, season: 1, episode: 1),
          _makeEpisode(playlistId: plIdB, season: 1, episode: 2),
        ];
        await dbA.replacePlaylistVodItems(plIdA, episodesA);
        await dbB.replacePlaylistVodItems(plIdB, episodesB);

        final loadedA = await dbA.getEpisodesForSeries('Breaking Bad');
        expect(loadedA.length, 2);

        // Complete episode 1 in dbA
        await dbA.updateVodResume(
          vodId: loadedA[0].id!,
          positionSec: 0,
          durationSec: 2800,
          isWatched: true,
        );

        // Refresh playlist in dbA -> is_watched must be preserved!
        await dbA.replacePlaylistVodItems(plIdA, episodesA);
        final refreshedA = await dbA.getEpisodesForSeries('Breaking Bad');
        expect(refreshedA[0].isWatched, isTrue);
        expect(refreshedA[1].isWatched, isFalse);

        // Smart Continue Watching in dbA must surface Episode 2 at 0:00
        final homeAfterE1 =
            await dbA.getVodHomeData(MediaContentType.series, playlistId: plIdA);
        expect(homeAfterE1.continueWatching.length, 1);
        expect(homeAfterE1.continueWatching.first.episodeNumber, 2);
        expect(homeAfterE1.continueWatching.first.resumePositionSec, 0);

        // Save series audio/subtitle preference in dbA
        await dbA.saveSeriesAudioPref(
          SeriesAudioSubtitlePref.fromPreset(
            seriesName: 'Breaking Bad',
            preset: VodAudioSubtitlePreset.englishSpanishSubs,
            updatedAtMs: 50000,
          ),
        );

        // Sync dbA -> CloudSyncPayload -> Supabase JSON -> dbB
        final exported = await dbA.exportCloudSyncPayload();
        final row = exported.toSupabaseRow('uid-1');
        final fromCloud = CloudSyncPayload.fromSupabaseRow(
          jsonDecode(jsonEncode(row)) as Map<String, dynamic>,
        );
        await dbB.applyCloudSyncPayload(fromCloud);

        // Verify dbB received both watched status and series audio preference
        final loadedB = await dbB.getEpisodesForSeries('Breaking Bad');
        expect(loadedB[0].isWatched, isTrue);
        expect(loadedB[1].isWatched, isFalse);

        final homeB =
            await dbB.getVodHomeData(MediaContentType.series, playlistId: plIdB);
        expect(homeB.continueWatching.length, 1);
        expect(homeB.continueWatching.first.episodeNumber, 2);

        final prefB = await dbB.getSeriesAudioPref(
          SeriesAudioSubtitlePref.normalizeSeriesKey('Breaking Bad'),
        );
        expect(prefB, isNotNull);
        expect(prefB!.preset, VodAudioSubtitlePreset.englishSpanishSubs);

        // Complete final episode (E02) in dbA -> removed from Continue Watching
        await dbA.updateVodResume(
          vodId: refreshedA[1].id!,
          positionSec: 0,
          durationSec: 2800,
          isWatched: true,
        );
        final homeAfterAll =
            await dbA.getVodHomeData(MediaContentType.series, playlistId: plIdA);
        expect(homeAfterAll.continueWatching, isEmpty);
      },
    );
  });

  group('2. EpisodeSegmentsService & Skip Intro / Next Episode overlay', () {
    test('parses real IntroDB JSON, caches results, and merges embedded chapters', () async {
      var httpCalls = 0;
      final diskCache = <String, EpisodeSegments>{};

      final mock = MockClient((req) async {
        httpCalls++;
        expect(req.url.host, 'api.introdb.app');
        expect(req.url.path, '/segments');
        expect(req.url.queryParameters['imdb_id'], 'tt0944947');
        expect(req.url.queryParameters['season'], '1');
        expect(req.url.queryParameters['episode'], '2');
        return http.Response(
          jsonEncode({
            'imdb_id': 'tt0944947',
            'season': 1,
            'episode': 2,
            'intro': {
              'start_sec': 6,
              'end_sec': 105,
              'start_ms': 6000,
              'end_ms': 105000,
            },
            'outro': {
              'start_sec': 3252,
              'end_sec': 3320,
              'start_ms': 3252000,
              'end_ms': 3320000,
            },
          }),
          200,
        );
      });

      final service = EpisodeSegmentsService(
        httpClient: mock,
        readCache: (k) async => diskCache[k],
        writeCache: (k, v) async => diskCache[k] = v,
      );

      final first = await service.fetchSegments(
        imdbId: 'tt0944947',
        season: 1,
        episode: 2,
      );
      expect(first.hasIntro, isTrue);
      expect(first.intro!.start, const Duration(seconds: 6));
      expect(first.intro!.end, const Duration(seconds: 105));
      expect(first.hasOutro, isTrue);
      expect(first.outro!.start, const Duration(seconds: 3252));
      expect(httpCalls, 1);

      // Second call hits memory cache (zero extra HTTP calls)
      final second = await service.fetchSegments(
        imdbId: 'tt0944947',
        season: 1,
        episode: 2,
      );
      expect(second.intro, first.intro);
      expect(httpCalls, 1);

      // New service instance hits disk cache (zero extra HTTP calls)
      final service2 = EpisodeSegmentsService(
        httpClient: mock,
        readCache: (k) async => diskCache[k],
        writeCache: (k, v) async => diskCache[k] = v,
      );
      final third = await service2.fetchSegments(
        imdbId: 'tt0944947',
        season: 1,
        episode: 2,
      );
      expect(third.outro, first.outro);
      expect(httpCalls, 1);

      // Embedded mpv chapter-list parsing & fallback merge
      final chapters = EpisodeSegmentsService.parseEmbeddedChaptersJson(
        jsonEncode([
          {'title': 'Cold Open', 'time': 0.0},
          {'title': 'Opening Credits', 'time': 42.0},
          {'title': 'Act 1', 'time': 112.0},
          {'title': 'End Credits', 'time': 2500.0},
        ]),
        totalDuration: const Duration(seconds: 2600),
      );
      expect(chapters.hasIntro, isTrue);
      expect(chapters.intro!.start, const Duration(seconds: 42));
      expect(chapters.intro!.end, const Duration(seconds: 112));
      expect(chapters.hasOutro, isTrue);
      expect(chapters.outro!.start, const Duration(seconds: 2500));
    });

    test('visibility rules for Skip Intro and Next Episode (including 45s fallback & end stop)', () {
      const withIntroAndOutro = EpisodeSegments(
        intro: SegmentInterval(
          start: Duration(seconds: 10),
          end: Duration(seconds: 90),
        ),
        outro: SegmentInterval(
          start: Duration(minutes: 42),
          end: Duration(minutes: 43),
        ),
        source: 'introdb',
      );

      expect(
        withIntroAndOutro.shouldShowSkipIntro(const Duration(seconds: 5)),
        isFalse,
      );
      expect(
        withIntroAndOutro.shouldShowSkipIntro(const Duration(seconds: 10)),
        isTrue,
      );
      expect(
        withIntroAndOutro.shouldShowSkipIntro(const Duration(seconds: 14)),
        isTrue,
      );
      expect(
        withIntroAndOutro.shouldShowSkipIntro(const Duration(seconds: 15)),
        isFalse,
      );
      expect(
        withIntroAndOutro.shouldShowSkipIntro(const Duration(seconds: 30)),
        isFalse,
      );
      expect(
        withIntroAndOutro.shouldShowSkipIntro(const Duration(seconds: 90)),
        isFalse,
      );

      // Short intros (< 5s) must still respect their own end cutoff
      const shortIntro = EpisodeSegments(
        intro: SegmentInterval(
          start: Duration(seconds: 10),
          end: Duration(seconds: 13),
        ),
        source: 'introdb',
      );
      expect(shortIntro.shouldShowSkipIntro(const Duration(seconds: 10)), isTrue);
      expect(shortIntro.shouldShowSkipIntro(const Duration(seconds: 11)), isTrue);
      expect(shortIntro.shouldShowSkipIntro(const Duration(seconds: 12)), isFalse);
      expect(shortIntro.shouldShowSkipIntro(const Duration(seconds: 13)), isFalse);

      expect(
        withIntroAndOutro.shouldShowNextEpisode(
          const Duration(minutes: 41),
          duration: const Duration(minutes: 43),
          hasNextEpisode: true,
        ),
        isFalse,
      );
      expect(
        withIntroAndOutro.shouldShowNextEpisode(
          const Duration(minutes: 42, seconds: 5),
          duration: const Duration(minutes: 43),
          hasNextEpisode: true,
        ),
        isTrue,
      );
      expect(
        withIntroAndOutro.shouldShowNextEpisode(
          const Duration(minutes: 42, seconds: 5),
          duration: const Duration(minutes: 43),
          hasNextEpisode: false,
        ),
        isFalse,
      );

      // No metadata: Skip Intro must NEVER show; Next Episode uses last-45s fallback
      expect(
        EpisodeSegments.empty.shouldShowSkipIntro(const Duration(seconds: 30)),
        isFalse,
      );
      expect(
        EpisodeSegments.empty.shouldShowNextEpisode(
          const Duration(minutes: 20),
          duration: const Duration(minutes: 25),
          hasNextEpisode: true,
        ),
        isFalse,
      );
      expect(
        EpisodeSegments.empty.shouldShowNextEpisode(
          const Duration(minutes: 24, seconds: 20),
          duration: const Duration(minutes: 25),
          hasNextEpisode: true,
        ),
        isTrue,
      );
      // Playback completed at end stays stopped and keeps Next Episode visible for manual trigger
      expect(
        EpisodeSegments.empty.shouldShowNextEpisode(
          const Duration(minutes: 25),
          duration: const Duration(minutes: 25),
          hasNextEpisode: true,
          playbackCompleted: true,
        ),
        isTrue,
      );
    });

    testWidgets(
      'VodSegmentActionOverlay triggers Skip Intro and Next Episode via TV Select and tap without auto-advancing',
      (tester) async {
        var skipped = 0;
        var nextPressed = 0;
        var movedToOsd = 0;
        final skipFocus = FocusNode();
        final nextFocus = FocusNode();
        addTearDown(() {
          skipFocus.dispose();
          nextFocus.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: Stack(
                children: [
                  VodSegmentActionOverlay(
                    showSkipIntro: true,
                    showNextEpisode: true,
                    nextEpisodeCode: 'T01 · E02',
                    osdVisible: false,
                    skipIntroFocusNode: skipFocus,
                    nextEpisodeFocusNode: nextFocus,
                    onSkipIntro: () => skipped++,
                    onNextEpisode: () => nextPressed++,
                    onMoveDownToOsd: () => movedToOsd++,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Saltar introducción'), findsOneWidget);
        expect(find.text('Siguiente episodio'), findsOneWidget);
        expect(find.text('T01 · E02'), findsOneWidget);

        // No auto-advance happens on mount/idle
        expect(nextPressed, 0);

        // TV Select on Skip Intro
        skipFocus.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(skipped, 1);

        // ArrowDown from overlay focuses OSD
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(movedToOsd, 1);

        // Tap / Select on Next Episode
        nextFocus.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(nextPressed, 1);
      },
    );
  });

  group('3. Unified Audio & Subtitles presets, matching & series memory', () {
    test('VodTrackMatcher resolves all 3 presets accurately and degrades cleanly', () {
      final fullTracks = Tracks(
        audio: [
          AudioTrack('1', 'Español Latino', 'es-419'),
          AudioTrack('2', 'Castellano (España)', 'es-ES'),
          AudioTrack('3', 'English 5.1', 'en'),
        ],
        subtitle: [
          SubtitleTrack('10', 'Español Forzados', 'es'),
          SubtitleTrack('11', 'Español (España)', 'es-ES'),
          SubtitleTrack('12', 'English SDH', 'en'),
          SubtitleTrack('13', 'English', 'en'),
        ],
      );

      // Preset 1: Español (España) · Sin subtítulos
      final p1 = VodTrackMatcher.resolveForPreset(
        VodAudioSubtitlePreset.spanishSpainNoSubs,
        fullTracks,
      );
      expect(p1.audio?.id, '2');
      expect(p1.subtitle.id, 'no');
      expect(p1.missingAudio, isFalse);

      // Preset 2: Inglés · Subtítulos en español (prefers full Spain over forced)
      final p2 = VodTrackMatcher.resolveForPreset(
        VodAudioSubtitlePreset.englishSpanishSubs,
        fullTracks,
      );
      expect(p2.audio?.id, '3');
      expect(p2.subtitle.id, '11');

      // Preset 3: Inglés · Subtítulos en inglés (prefers normal over SDH)
      final p3 = VodTrackMatcher.resolveForPreset(
        VodAudioSubtitlePreset.englishEnglishSubs,
        fullTracks,
      );
      expect(p3.audio?.id, '3');
      expect(p3.subtitle.id, '13');

      // Clean degradation when English audio & subtitles are absent
      final spanishOnlyTracks = Tracks(
        audio: [AudioTrack('1', 'Español', 'es')],
        subtitle: const [],
      );
      final degraded = VodTrackMatcher.resolveForPreset(
        VodAudioSubtitlePreset.englishSpanishSubs,
        spanishOnlyTracks,
      );
      expect(degraded.audio, isNull);
      expect(degraded.subtitle.id, 'no');
      expect(degraded.missingAudio, isTrue);
      expect(degraded.missingSubtitle, isTrue);
    });

    test('SeriesAudioSubtitlePref persists in SQLite by normalized key', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final key = SeriesAudioSubtitlePref.normalizeSeriesKey('The Last of Us');
      expect(await db.getSeriesAudioPref(key), isNull);

      final pref = SeriesAudioSubtitlePref.fromPreset(
        seriesName: 'The Last of Us',
        preset: VodAudioSubtitlePreset.englishEnglishSubs,
        updatedAtMs: 123456,
      );
      await db.saveSeriesAudioPref(pref);

      final loaded = await db.getSeriesAudioPref(key);
      expect(loaded, isNotNull);
      expect(loaded!.preset, VodAudioSubtitlePreset.englishEnglishSubs);
      expect(loaded.audioLang, 'en');
      expect(loaded.subtitleLang, 'en');
      expect(loaded.subtitleDisabled, isFalse);
    });

    testWidgets(
      'OsdChannelBanner shows single unified Audio y subtítulos button for VOD and AudioSubtitleDialog exposes 3 presets + manual tracks',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ep = _makeEpisode(id: 1, episode: 1, resumeSec: 120);
        final tracks = Tracks(
          audio: [
            AudioTrack('1', 'Castellano', 'es-ES'),
            AudioTrack('2', 'English', 'en'),
          ],
          subtitle: [
            SubtitleTrack('10', 'Español', 'es'),
            SubtitleTrack('11', 'English', 'en'),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(
                () => _TestVodKromaController(
                  KromaAppState(
                    playingVod: ep,
                    isGuideOpen: false,
                    isLoadingData: false,
                    playbackPosition: const Duration(seconds: 120),
                    playbackDuration: const Duration(seconds: 2800),
                    availableTracks: tracks,
                    activeTrack: Track(
                      audio: tracks.audio.first,
                      subtitle: SubtitleTrack.no(),
                    ),
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: OsdChannelBanner(
                    visible: true,
                    isOsFullscreen: false,
                    onToggleOsFullscreen: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Unified single button in VOD OSD (no separate audio/sub popup icons)
        expect(find.text('Audio y subtítulos'), findsOneWidget);
        expect(find.byTooltip('Pista de audio'), findsNothing);
        expect(find.byTooltip('Subtítulos'), findsNothing);
      },
    );

    testWidgets(
      'AudioSubtitleDialog exposes 3 presets + manual tracks and dispatches selections',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tracks = Tracks(
          audio: [
            AudioTrack('1', 'Castellano', 'es-ES'),
            AudioTrack('2', 'English', 'en'),
          ],
          subtitle: [
            SubtitleTrack('10', 'Español', 'es'),
            SubtitleTrack('11', 'English', 'en'),
          ],
        );

        VodAudioSubtitlePreset? chosenPreset;
        AudioTrack? chosenAudio;
        SubtitleTrack? chosenSub;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: AudioSubtitleDialog(
                  tracksOverride: tracks,
                  activeTrackOverride: Track(
                    audio: tracks.audio.first,
                    subtitle: SubtitleTrack.no(),
                  ),
                  seriesNameOverride: 'Breaking Bad',
                  onSelectPresetOverride: (p) => chosenPreset = p,
                  onSelectAudioOverride: (a) => chosenAudio = a,
                  onSelectSubtitleOverride: (s) => chosenSub = s,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Español (España) · Sin subtítulos'),
          findsOneWidget,
        );
        expect(
          find.text('Inglés · Subtítulos en español'),
          findsOneWidget,
        );
        expect(
          find.text('Inglés · Subtítulos en inglés'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Preferencia guardada automáticamente para Breaking Bad'),
          findsOneWidget,
        );

        // Manual audio & subtitle selection
        await tester.tap(find.text('English').first);
        await tester.pumpAndSettle();
        expect(chosenAudio?.id, '2');

        await tester.tap(find.text('Español'));
        await tester.pumpAndSettle();
        expect(chosenSub?.id, '10');

        // Preset selection
        await tester.tap(find.text('Inglés · Subtítulos en español'));
        await tester.pumpAndSettle();
        expect(chosenPreset, VodAudioSubtitlePreset.englishSpanishSubs);
      },
    );

    testWidgets(
      'ContinueWatchingCard displays next episode at 0:00 and SeriesDetailDialog shows Visto badge + smart primary CTA',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ep1Watched = _makeEpisode(
          id: 1,
          episode: 1,
          isWatched: true,
          lastWatchedMs: 5000,
        );
        final nextEp = _makeEpisode(
          id: 2,
          episode: 2,
          resumeSec: 0,
          isWatched: false,
          lastWatchedMs: 5000,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: SizedBox(
                height: 164,
                child: ContinueWatchingCard(
                  item: nextEp,
                  onTap: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('T01 · E02'), findsOneWidget);
        expect(find.text('Siguiente · 0:00'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);

        const series = SeriesSummary(
          playlistId: 1,
          seriesName: 'Breaking Bad',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          seasonCount: 1,
          episodeCount: 2,
          metadataFetched: true,
          castNames: 'Bryan Cranston',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              iptvRepositoryProvider.overrideWithValue(
                _FakeSeriesRepository([ep1Watched, nextEp]),
              ),
              kromaControllerProvider.overrideWith(
                () => _TestVodKromaController(KromaAppState(isLoadingData: false)),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(body: SeriesDetailDialog(series: series)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Visto'), findsOneWidget);
        expect(find.text('Continuar T01 · E02'), findsOneWidget);
      },
    );

    test(
      'AppDatabase.setVodEpisodesWatched bulk marks/unmarks episodes & seasons, updates Continue Watching and exports to cloud sync',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final plId = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Test IPTV',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.test/bulk.m3u',
            userAgent: 'VLC/3.0',
          ),
        );
        await db.replacePlaylistVodItems(plId, [
          _makeEpisode(playlistId: plId, season: 1, episode: 1),
          _makeEpisode(playlistId: plId, season: 1, episode: 2),
          _makeEpisode(playlistId: plId, season: 2, episode: 1),
          _makeEpisode(playlistId: plId, season: 2, episode: 2),
        ]);

        final initial = await db.getEpisodesForSeries('Breaking Bad');
        final s1Ids = initial
            .where((e) => e.seasonNumber == 1)
            .map((e) => e.id!)
            .toList();
        final s2Ids = initial
            .where((e) => e.seasonNumber == 2)
            .map((e) => e.id!)
            .toList();

        // Mark Season 1 watched in bulk -> Continue Watching points to T02 · E01 at 0:00
        final ts1 = await db.setVodEpisodesWatched(s1Ids, watched: true);
        expect(ts1, isNotNull);

        final afterS1 = await db.getEpisodesForSeries('Breaking Bad');
        expect(
          afterS1.where((e) => e.seasonNumber == 1).every((e) => e.isWatched),
          isTrue,
        );
        expect(
          afterS1.where((e) => e.seasonNumber == 2).every((e) => !e.isWatched),
          isTrue,
        );

        final homeS1 =
            await db.getVodHomeData(MediaContentType.series, playlistId: plId);
        expect(homeS1.continueWatching.length, 1);
        expect(homeS1.continueWatching.first.seasonNumber, 2);
        expect(homeS1.continueWatching.first.episodeNumber, 1);
        expect(homeS1.continueWatching.first.resumePositionSec, 0);

        // Cloud export includes both watched episodes of Season 1
        final exportedS1 = await db.exportCloudSyncPayload();
        expect(
          exportedS1.vodProgress.where((p) => p.isWatched).length,
          2,
        );

        // Mark Season 2 watched -> entire series watched -> removed from Continue Watching
        await db.setVodEpisodesWatched(s2Ids, watched: true);
        final homeAll =
            await db.getVodHomeData(MediaContentType.series, playlistId: plId);
        expect(homeAll.continueWatching, isEmpty);

        // Unmark Season 2 -> Continue Watching returns to T02 · E01 at 0:00
        await db.setVodEpisodesWatched(s2Ids, watched: false);
        final afterUnmarkS2 = await db.getEpisodesForSeries('Breaking Bad');
        expect(
          afterUnmarkS2
              .where((e) => e.seasonNumber == 2)
              .every((e) => !e.isWatched && e.lastWatchedMs != null),
          isTrue,
        );
        final exportedUnmarkS2 = await db.exportCloudSyncPayload();
        expect(
          exportedUnmarkS2.vodProgress
              .where((p) => !p.isWatched && p.seasonNumber == 2)
              .length,
          2,
        );
        final homeUnmarkS2 =
            await db.getVodHomeData(MediaContentType.series, playlistId: plId);
        expect(homeUnmarkS2.continueWatching.length, 1);
        expect(homeUnmarkS2.continueWatching.first.seasonNumber, 2);
        expect(homeUnmarkS2.continueWatching.first.episodeNumber, 1);

        // Unmark Season 1 -> nothing watched -> Continue Watching empty
        await db.setVodEpisodesWatched(s1Ids, watched: false);
        final homeNone =
            await db.getVodHomeData(MediaContentType.series, playlistId: plId);
        expect(homeNone.continueWatching, isEmpty);
      },
    );

    testWidgets(
      'SeriesDetailDialog marks/unmarks single episode via right-click and TV Select long-press without triggering playback',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = _FakeSeriesRepository([
          _makeEpisode(id: 1, playlistId: 1, season: 1, episode: 1),
          _makeEpisode(id: 2, playlistId: 1, season: 1, episode: 2),
        ]);
        late _TestVodKromaController ctrl;

        const series = SeriesSummary(
          playlistId: 1,
          seriesName: 'Breaking Bad',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          seasonCount: 1,
          episodeCount: 2,
          metadataFetched: true,
          castNames: 'Bryan Cranston',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              iptvRepositoryProvider.overrideWithValue(repo),
              kromaControllerProvider.overrideWith(() {
                ctrl = _TestVodKromaController(
                  KromaAppState(isLoadingData: false),
                );
                return ctrl;
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(body: SeriesDetailDialog(series: series)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Visto'), findsNothing);
        expect(find.text('Reproducir'), findsOneWidget);

        // 1. Right-click on episode 1 -> mark as watched
        await tester.tap(
          find.text('T1 E1'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        expect(find.text('Marcar como visto'), findsOneWidget);
        expect(find.text('Marcar como no visto'), findsNothing);

        await tester.tap(find.text('Marcar como visto'));
        await tester.pumpAndSettle();

        expect(ctrl.playedVods, isEmpty);
        expect(find.text('Visto'), findsOneWidget);
        expect(find.text('Continuar T01 · E02'), findsOneWidget);

        expect(repo.episodes[0].isWatched, isTrue);
        expect(repo.episodes[0].resumePositionSec, 0);
        expect(repo.episodes[0].lastWatchedMs, isNotNull);
        expect(repo.episodes[1].isWatched, isFalse);
        expect(ctrl.state.seriesHomeData.continueWatching.length, 1);
        expect(
          ctrl.state.seriesHomeData.continueWatching.first.episodeNumber,
          2,
        );

        // 2. Focus episode 1 and hold Select/Enter (~500ms) -> unmark as watched
        //    Releasing Select must NOT trigger playback!
        final ep1El = tester.element(find.text('T1 E1'));
        Focus.of(ep1El).requestFocus();
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();

        expect(ctrl.playedVods, isEmpty);
        expect(find.text('Marcar como no visto'), findsOneWidget);
        expect(find.text('Marcar como visto'), findsNothing);

        // Activate focused option via Enter key on D-pad
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(ctrl.playedVods, isEmpty);
        expect(find.text('Visto'), findsNothing);
        expect(find.text('Reproducir'), findsOneWidget);

        expect(repo.episodes[0].isWatched, isFalse);
        expect(repo.episodes[0].resumePositionSec, 0);
        expect(repo.episodes[0].lastWatchedMs, isNull);
        expect(ctrl.state.seriesHomeData.continueWatching, isEmpty);
      },
    );

    testWidgets(
      'SeriesDetailDialog marks/unmarks entire seasons in bulk via right-click and TV Enter long-press',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = _FakeSeriesRepository([
          _makeEpisode(id: 1, playlistId: 1, season: 1, episode: 1),
          _makeEpisode(id: 2, playlistId: 1, season: 1, episode: 2),
          _makeEpisode(id: 3, playlistId: 1, season: 2, episode: 1),
          _makeEpisode(id: 4, playlistId: 1, season: 2, episode: 2),
        ]);
        late _TestVodKromaController ctrl;

        const series = SeriesSummary(
          playlistId: 1,
          seriesName: 'Breaking Bad',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          seasonCount: 2,
          episodeCount: 4,
          metadataFetched: true,
          castNames: 'Bryan Cranston',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              iptvRepositoryProvider.overrideWithValue(repo),
              kromaControllerProvider.overrideWith(() {
                ctrl = _TestVodKromaController(
                  KromaAppState(isLoadingData: false),
                );
                return ctrl;
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(body: SeriesDetailDialog(series: series)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Right-click "Temporada 1" -> mark full season 1 as watched
        await tester.tap(
          find.text('Temporada 1'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        expect(find.text('Marcar temporada 1 como vista'), findsOneWidget);
        expect(find.text('Marcar temporada 1 como no vista'), findsNothing);

        await tester.tap(find.text('Marcar temporada 1 como vista'));
        await tester.pumpAndSettle();

        // Both episodes in season 1 show "Visto", CTA jumps to T02 · E01
        expect(find.text('Visto'), findsNWidgets(2));
        expect(find.text('Continuar T02 · E01'), findsOneWidget);

        // Live controller Continue Watching points to T02 · E01 at 0:00
        expect(ctrl.state.seriesHomeData.continueWatching.length, 1);
        expect(
          ctrl.state.seriesHomeData.continueWatching.first.seasonNumber,
          2,
        );
        expect(
          ctrl.state.seriesHomeData.continueWatching.first.episodeNumber,
          1,
        );
        expect(
          ctrl.state.seriesHomeData.continueWatching.first.resumePositionSec,
          0,
        );

        // 2. Mark T02E01 watched to test partial season menu (both options visible)
        await tester.tap(find.text('Temporada 2'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('T2 E1'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Marcar como visto'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Temporada 2'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Marcar temporada 2 como vista'), findsOneWidget);
        expect(find.text('Marcar temporada 2 como no vista'), findsOneWidget);

        // Mark full season 2 as watched -> whole series watched -> removed from Continue Watching
        await tester.tap(find.text('Marcar temporada 2 como vista'));
        await tester.pumpAndSettle();

        expect(find.text('Visto'), findsNWidgets(2));
        expect(ctrl.state.seriesHomeData.continueWatching, isEmpty);

        // 3. Long-press Enter on "Temporada 2" -> unmark full season 2
        final s2Tab = tester.element(find.text('Temporada 2'));
        Focus.of(s2Tab).requestFocus();
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.text('Marcar temporada 2 como no vista'), findsOneWidget);
        expect(find.text('Marcar temporada 2 como vista'), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // Season 2 unmarked while Season 1 stays watched -> Continue Watching points back to T02 · E01
        expect(find.text('Visto'), findsNothing);
        expect(find.text('Continuar T02 · E01'), findsOneWidget);
        expect(ctrl.state.seriesHomeData.continueWatching.length, 1);
        expect(
          ctrl.state.seriesHomeData.continueWatching.first.seasonNumber,
          2,
        );
        expect(
          ctrl.state.seriesHomeData.continueWatching.first.episodeNumber,
          1,
        );

        expect(
          repo.episodes
              .where((e) => e.seasonNumber == 1)
              .every((e) => e.isWatched),
          isTrue,
        );
        expect(
          repo.episodes
              .where((e) => e.seasonNumber == 2)
              .every((e) => !e.isWatched),
          isTrue,
        );
        expect(ctrl.playedVods, isEmpty);
      },
    );

    test(
      'AppDatabase keeps schema version 9 and settings table to avoid v1.4.1 downgrade crash',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(() => db.closeForTesting());

        final rawDb = await db.database;
        final versionRows = await rawDb.rawQuery('PRAGMA user_version');
        expect(versionRows.first['user_version'], 9);

        final settingsTable = await rawDb.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'settings'",
        );
        expect(settingsTable, hasLength(1));
      },
    );
  });

  group('4. SubtitleSettings (native Flutter SubtitleView), local persistence & AudioSubtitleDialog controls', () {
    test(
      'SubtitleSettings defaults match media_kit_video SubtitleViewConfiguration style 1:1 with slightly raised bottom padding',
      () {
        const mediaKitDefault = SubtitleViewConfiguration();
        const settings = SubtitleSettings();
        final config = settings.toSubtitleViewConfiguration();

        expect(settings.size, SubtitleSize.normal);
        expect(settings.position, SubtitlePosition.standard);

        // Exact 1:1 visual styling match with media_kit_video default
        expect(config.visible, mediaKitDefault.visible);
        expect(config.textAlign, mediaKitDefault.textAlign);
        expect(config.textScaler, isNull);
        expect(config.style.fontSize, mediaKitDefault.style.fontSize);
        expect(config.style.height, mediaKitDefault.style.height);
        expect(config.style.letterSpacing, mediaKitDefault.style.letterSpacing);
        expect(config.style.wordSpacing, mediaKitDefault.style.wordSpacing);
        expect(config.style.color, mediaKitDefault.style.color);
        expect(config.style.fontWeight, mediaKitDefault.style.fontWeight);
        expect(
          config.style.backgroundColor,
          mediaKitDefault.style.backgroundColor,
        );
        expect(config.padding.left, mediaKitDefault.padding.left);
        expect(config.padding.top, mediaKitDefault.padding.top);
        expect(config.padding.right, mediaKitDefault.padding.right);

        // Raised slightly above the original 24.0 bottom padding
        expect(config.padding.bottom, greaterThan(mediaKitDefault.padding.bottom));
        expect(config.padding.bottom, SubtitlePosition.standard.bottomPadding);

        // Low position reproduces media_kit_video's original padding 1:1
        const lowSettings = SubtitleSettings(position: SubtitlePosition.low);
        expect(
          lowSettings.toSubtitleViewConfiguration().padding,
          mediaKitDefault.padding,
        );

        // Strictly monotonic size and position steps
        final sizes = SubtitleSize.values.map((s) => s.fontSize).toList();
        for (var i = 1; i < sizes.length; i++) {
          expect(sizes[i], greaterThan(sizes[i - 1]));
        }
        final positions =
            SubtitlePosition.values.map((p) => p.bottomPadding).toList();
        for (var i = 1; i < positions.length; i++) {
          expect(positions[i], greaterThan(positions[i - 1]));
        }

        // JSON serialization & safe fallback
        const custom = SubtitleSettings(
          size: SubtitleSize.xlarge,
          position: SubtitlePosition.high,
        );
        expect(
          SubtitleSettings.fromJsonString(custom.toJsonString()),
          custom,
        );
        expect(
          SubtitleSettings.fromJsonString('invalid-json'),
          const SubtitleSettings(),
        );
        expect(
          SubtitleSettings.fromJsonString(null),
          const SubtitleSettings(),
        );
      },
    );

    test(
      'AppDatabase persists SubtitleSettings locally in settings table without touching CloudSyncPayload',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(() => db.closeForTesting());

        expect(await db.getSubtitleSettings(), const SubtitleSettings());

        const custom = SubtitleSettings(
          size: SubtitleSize.large,
          position: SubtitlePosition.veryHigh,
        );
        await db.saveSubtitleSettings(custom);
        expect(await db.getSubtitleSettings(), custom);

        // Must never leak into CloudSyncPayload or be overwritten by cloud sync
        final payload = await db.exportCloudSyncPayload();
        final encoded = jsonEncode(payload.toSupabaseRow('uid-1'));
        expect(encoded.contains('subtitle_settings'), isFalse);
        expect(encoded.contains('very_high'), isFalse);

        await db.applyCloudSyncPayload(const CloudSyncPayload());
        expect(await db.getSubtitleSettings(), custom);
      },
    );

    testWidgets(
      'AudioSubtitleDialog updates SubtitleSettings live via tap and TV keyboard without closing dialog',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tracks = Tracks(
          audio: [
            AudioTrack('1', 'Castellano', 'es'),
            AudioTrack('2', 'English', 'en'),
          ],
          subtitle: [
            SubtitleTrack('10', 'Español', 'es'),
            SubtitleTrack('11', 'English', 'en'),
          ],
        );

        var currentSettings = const SubtitleSettings();
        final updates = <SubtitleSettings>[];

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => AudioSubtitleDialog(
                    tracksOverride: tracks,
                    activeTrackOverride: Track(
                      audio: tracks.audio[0],
                      subtitle: SubtitleTrack.no(),
                    ),
                    seriesNameOverride: 'Andor',
                    subtitleSettingsOverride: currentSettings,
                    onChangeSubtitleSettingsOverride: (next) {
                      updates.add(next);
                      setState(() => currentSettings = next);
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('SUBTÍTULOS (ESTE DISPOSITIVO)'), findsOneWidget);
        expect(find.text('Tamaño'), findsOneWidget);
        expect(find.text('Posición'), findsOneWidget);

        // Tap size "Grande" -> applies live and keeps dialog open
        await tester.ensureVisible(find.text('Grande'));
        await tester.tap(find.text('Grande'));
        await tester.pumpAndSettle();

        expect(updates.last.size, SubtitleSize.large);
        expect(updates.last.position, SubtitlePosition.standard);
        expect(find.byType(AudioSubtitleDialog), findsOneWidget);

        // Tap position "Alta" -> updates position live while keeping size
        await tester.ensureVisible(find.text('Alta'));
        await tester.tap(find.text('Alta'));
        await tester.pumpAndSettle();

        expect(
          currentSettings,
          const SubtitleSettings(
            size: SubtitleSize.large,
            position: SubtitlePosition.high,
          ),
        );
        expect(find.byType(AudioSubtitleDialog), findsOneWidget);

        // Activate "Muy alta" via TV keyboard (Enter)
        final veryHighFocus = find.ancestor(
          of: find.text('Muy alta'),
          matching: find.byType(Focus),
        );
        Focus.of(tester.element(find.text('Muy alta'))).requestFocus();
        await tester.pump();
        expect(veryHighFocus, findsWidgets);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(
          currentSettings,
          const SubtitleSettings(
            size: SubtitleSize.large,
            position: SubtitlePosition.veryHigh,
          ),
        );
        expect(find.byType(AudioSubtitleDialog), findsOneWidget);
      },
    );
  });

  group('5. Series subtitle auto-load & title-based episode reconciliation', () {
    test(
      'canLockAutoSubtitleSelection waits for real subtitle tracks when saved series pref enables subtitles',
      () {
        final prefPreset = SeriesAudioSubtitlePref.fromPreset(
          seriesName: 'Breaking Bad',
          preset: VodAudioSubtitlePreset.englishSpanishSubs,
          updatedAtMs: 1000,
        );
        final prefManual = SeriesAudioSubtitlePref(
          seriesKey: SeriesAudioSubtitlePref.normalizeSeriesKey('Breaking Bad'),
          seriesName: 'Breaking Bad',
          audioLang: 'en',
          subtitleLang: 'es',
          subtitleLabel: 'Español',
          subtitleDisabled: false,
          updatedAtMs: 1000,
        );
        final prefNoSubs = SeriesAudioSubtitlePref.fromPreset(
          seriesName: 'Breaking Bad',
          preset: VodAudioSubtitlePreset.spanishSpainNoSubs,
          updatedAtMs: 1000,
        );

        final emptySubTracks = Tracks(
          audio: [AudioTrack('1', 'English', 'en')],
          subtitle: [SubtitleTrack.auto(), SubtitleTrack.no()],
        );
        final onlyEnglishSubTracks = Tracks(
          audio: [AudioTrack('1', 'English', 'en')],
          subtitle: [
            SubtitleTrack.auto(),
            SubtitleTrack.no(),
            SubtitleTrack('10', 'English', 'en'),
          ],
        );
        final fullTracks = Tracks(
          audio: [AudioTrack('1', 'English', 'en')],
          subtitle: [
            SubtitleTrack.auto(),
            SubtitleTrack.no(),
            SubtitleTrack('10', 'English', 'en'),
            SubtitleTrack('11', 'Español', 'es'),
          ],
        );

        // Preset wanting Spanish subs MUST NOT lock on empty or partial tracks
        final selEmpty =
            VodTrackMatcher.resolveForSeriesPref(prefPreset, emptySubTracks);
        expect(
          VodTrackMatcher.canLockAutoSubtitleSelection(
            seriesPref: prefPreset,
            tracks: emptySubTracks,
            selection: selEmpty,
          ),
          isFalse,
        );

        final selPartial = VodTrackMatcher.resolveForSeriesPref(
          prefPreset,
          onlyEnglishSubTracks,
        );
        expect(
          VodTrackMatcher.canLockAutoSubtitleSelection(
            seriesPref: prefPreset,
            tracks: onlyEnglishSubTracks,
            selection: selPartial,
          ),
          isFalse,
        );

        // Once Spanish subtitle arrives, it locks and selects it
        final selFull =
            VodTrackMatcher.resolveForSeriesPref(prefPreset, fullTracks);
        expect(selFull.subtitle.id, '11');
        expect(
          VodTrackMatcher.canLockAutoSubtitleSelection(
            seriesPref: prefPreset,
            tracks: fullTracks,
            selection: selFull,
          ),
          isTrue,
        );

        // Manual subtitle pref behaves identically
        final selManualEmpty =
            VodTrackMatcher.resolveForSeriesPref(prefManual, emptySubTracks);
        expect(
          VodTrackMatcher.canLockAutoSubtitleSelection(
            seriesPref: prefManual,
            tracks: emptySubTracks,
            selection: selManualEmpty,
          ),
          isFalse,
        );
        final selManualFull =
            VodTrackMatcher.resolveForSeriesPref(prefManual, fullTracks);
        expect(selManualFull.subtitle.id, '11');
        expect(
          VodTrackMatcher.canLockAutoSubtitleSelection(
            seriesPref: prefManual,
            tracks: fullTracks,
            selection: selManualFull,
          ),
          isTrue,
        );

        // Disabled-subs preset can lock immediately even with empty subtitle tracks
        final selNoSubs =
            VodTrackMatcher.resolveForSeriesPref(prefNoSubs, emptySubTracks);
        expect(
          VodTrackMatcher.canLockAutoSubtitleSelection(
            seriesPref: prefNoSubs,
            tracks: emptySubTracks,
            selection: selNoSubs,
          ),
          isTrue,
        );
      },
    );

    test(
      'resolveEpisodeIdentity & findNextEpisode reconcile misaligned provider numbers from episode titles',
      () {
        // Provider metadata says S05E02, but the episode title explicitly says T5 E3
        final epMisaligned3 = VodItem(
          id: 102,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Breaking Bad - T5 E3 - Hazard Pay',
          cleanTitle: 'Breaking Bad - T5 E3 - Hazard Pay',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          streamUrl: 'https://vod.example/bb/s5e3.mkv',
          seriesName: 'Breaking Bad',
          seasonNumber: 5,
          episodeNumber: 2,
        );
        final epMisaligned2 = VodItem(
          id: 101,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Breaking Bad - S05E02 - Madrigal',
          cleanTitle: 'Breaking Bad - S05E02 - Madrigal',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          streamUrl: 'https://vod.example/bb/s5e2.mkv',
          seriesName: 'Breaking Bad',
          seasonNumber: 5,
          episodeNumber: 3, // swapped by provider!
        );
        final epMisaligned4 = VodItem(
          id: 103,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Breaking Bad 5x04 Fifty-One',
          cleanTitle: 'Breaking Bad 5x04 Fifty-One',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          streamUrl: 'https://vod.example/bb/s5e4.mkv',
          seriesName: 'Breaking Bad',
          seasonNumber: 5,
          episodeNumber: 4,
        );
        final epWordFormat = VodItem(
          id: 104,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Breaking Bad Temporada 5 Episodio 5',
          cleanTitle: 'Breaking Bad Temporada 5 Episodio 5',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          streamUrl: 'https://vod.example/bb/s5e5.mkv',
          seriesName: 'Breaking Bad',
          seasonNumber: 5,
          episodeNumber: 1,
        );
        final epNoMarker = VodItem(
          id: 105,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Ozymandias',
          cleanTitle: 'Ozymandias',
          normalizedTitle: 'breakingbad',
          groupName: 'Series',
          streamUrl: 'https://vod.example/bb/s5e14.mkv',
          seriesName: 'Breaking Bad',
          seasonNumber: 5,
          episodeNumber: 14,
        );

        expect(
          VodSeriesProgressHelper.resolveEpisodeIdentity(epMisaligned3),
          const EpisodeIdentity(season: 5, episode: 3, fromTitle: true),
        );
        expect(epMisaligned3.episodeCode, 'T05 · E03');
        expect(epMisaligned2.episodeCode, 'T05 · E02');
        expect(epMisaligned4.episodeCode, 'T05 · E04');
        expect(epWordFormat.episodeCode, 'T05 · E05');
        expect(epNoMarker.episodeCode, 'T05 · E14');

        final list = [epMisaligned3, epWordFormat, epMisaligned2, epMisaligned4];
        final nextAfter2 =
            VodSeriesProgressHelper.findNextEpisode(epMisaligned2, list);
        expect(nextAfter2?.id, epMisaligned3.id);

        final nextAfter3 =
            VodSeriesProgressHelper.findNextEpisode(epMisaligned3, list);
        expect(nextAfter3?.id, epMisaligned4.id);

        final nextAfter4 =
            VodSeriesProgressHelper.findNextEpisode(epMisaligned4, list);
        expect(nextAfter4?.id, epWordFormat.id);

        // Duplicate link for S05E03 should be skipped when advancing from S05E03
        final epMisaligned3Dup = epMisaligned3.copyWith(
          id: 999,
          streamUrl: 'https://vod.example/bb/s5e3-alt.mkv',
        );
        final nextSkippingDup = VodSeriesProgressHelper.findNextEpisode(
          epMisaligned3,
          [epMisaligned2, epMisaligned3, epMisaligned3Dup, epMisaligned4],
        );
        expect(nextSkippingDup?.id, epMisaligned4.id);
      },
    );

    test(
      'resolveSeriesContinueItem & replaceSeries propagate series imdbId, backdrop, and Spanish metadata to Continue Watching',
      () {
        const ep1Watched = VodItem(
          id: 1,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Mindhunter S01E01',
          cleanTitle: 'Mindhunter',
          normalizedTitle: 'mindhunter',
          groupName: 'Series',
          streamUrl: 'https://vod.example/mh/s1e1.mkv',
          seriesName: 'Mindhunter',
          seasonNumber: 1,
          episodeNumber: 1,
          isWatched: true,
          lastWatchedMs: 9000,
          imdbId: 'tt5290382',
          backdropUrl: 'https://img.example/mindhunter-bg.jpg',
          year: 2017,
          rating: 8.6,
          genres: 'Crime, Drama',
          plot: 'Dos agentes del FBI entrevistan a asesinos en serie.',
          metadataFetched: true,
        );
        const ep2Next = VodItem(
          id: 2,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'Mindhunter S01E02',
          cleanTitle: 'Mindhunter',
          normalizedTitle: 'mindhunter',
          groupName: 'Series',
          streamUrl: 'https://vod.example/mh/s1e2.mkv',
          seriesName: 'Mindhunter',
          seasonNumber: 1,
          episodeNumber: 2,
          resumePositionSec: 0,
          isWatched: false,
        );

        final resolved = VodSeriesProgressHelper.resolveSeriesContinueItem([
          ep1Watched,
          ep2Next,
        ]);
        expect(resolved, isNotNull);
        expect(resolved!.id, ep2Next.id);
        expect(resolved.imdbId, 'tt5290382');
        expect(resolved.backdropUrl, 'https://img.example/mindhunter-bg.jpg');
        expect(resolved.rating, 8.6);
        expect(resolved.year, 2017);
        expect(resolved.genres, 'Crime, Drama');
        expect(resolved.metadataFetched, isTrue);

        // Also verify VodHomeData.replaceSeries hydrates an unenriched continueWatching item
        const bareEp = VodItem(
          id: 3,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'El mentalista S06E09',
          cleanTitle: 'El mentalista',
          normalizedTitle: 'elmentalista',
          groupName: 'Series',
          streamUrl: 'https://vod.example/mentalist/s6e9.mkv',
          seriesName: 'El mentalista',
          seasonNumber: 6,
          episodeNumber: 9,
          resumePositionSec: 600,
          durationSec: 2700,
          lastWatchedMs: 12000,
        );
        const home = VodHomeData(continueWatching: [bareEp]);
        const enrichedSummary = SeriesSummary(
          playlistId: 1,
          seriesName: 'El mentalista',
          normalizedTitle: 'elmentalista',
          groupName: 'Series',
          imdbId: 'tt1196946',
          backdropUrl: 'https://img.example/mentalist-bg.jpg',
          year: 2008,
          rating: 8.2,
          genres: 'Crime, Mystery',
          plot: 'Patrick Jane colabora con el CBI.',
          metadataFetched: true,
          seasonCount: 7,
          episodeCount: 151,
        );

        final updatedHome = home.replaceSeries(enrichedSummary);
        expect(updatedHome.continueWatching, hasLength(1));
        final patched = updatedHome.continueWatching.single;
        expect(patched.imdbId, 'tt1196946');
        expect(patched.backdropUrl, 'https://img.example/mentalist-bg.jpg');
        expect(patched.rating, 8.2);
        expect(patched.year, 2008);
        expect(patched.genres, 'Crime, Mystery');
        expect(patched.plot, 'Patrick Jane colabora con el CBI.');
        // Episode playback progress is preserved untouched
        expect(patched.seasonNumber, 6);
        expect(patched.episodeNumber, 9);
        expect(patched.resumePositionSec, 600);
        expect(patched.lastWatchedMs, 12000);
      },
    );

    testWidgets(
      'ContinueWatchingCard uses official logo without UI-font overlay and reveals localized metadata after 3s keyboard dwell',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const withLogo = VodItem(
          id: 10,
          playlistId: 1,
          contentType: MediaContentType.series,
          title: 'MINDHUNTER S02E01',
          cleanTitle: 'MINDHUNTER',
          normalizedTitle: 'mindhunter',
          groupName: 'Series',
          streamUrl: 'https://vod.example/mh/s2e1.mkv',
          seriesName: 'MINDHUNTER',
          seasonNumber: 2,
          episodeNumber: 1,
          resumePositionSec: 0,
          isWatched: false,
          lastWatchedMs: 5000,
          imdbId: 'tt5290382',
          year: 2017,
          rating: 8.6,
          genres: 'Crime, Drama',
          plot: 'Dos agentes del FBI estudian la mente criminal.',
          metadataFetched: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: SizedBox(
                height: 236,
                child: ContinueWatchingCard(
                  item: withLogo,
                  onTap: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // With an official imdbId logo, UI-font title is NOT stamped over the artwork or duplicated
        expect(find.text('MINDHUNTER'), findsNothing);
        expect(find.text('T02 · E01'), findsOneWidget);
        expect(find.text('Siguiente · 0:00'), findsOneWidget);
        // Dwell metadata is NOT visible before 3s
        expect(
          find.text('Dos agentes del FBI estudian la mente criminal.'),
          findsNothing,
        );

        // Focus via keyboard/D-Pad (Tab) and wait 3 seconds for dwell reveal
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 2500));
        expect(
          find.text('Dos agentes del FBI estudian la mente criminal.'),
          findsNothing,
        );

        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.text('8.6'), findsOneWidget);
        expect(find.text('2017'), findsOneWidget);
        expect(find.text('Crimen, Drama'), findsOneWidget);
        expect(
          find.text('Dos agentes del FBI estudian la mente criminal.'),
          findsOneWidget,
        );
        // Still no duplicate UI-font title when official logo is present
        expect(find.text('MINDHUNTER'), findsNothing);

        // Unfocus cleanly collapses the dwell details
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          find.text('Dos agentes del FBI estudian la mente criminal.'),
          findsNothing,
        );
      },
    );
  });
}

class _FakeSeriesRepository extends IptvRepository {
  List<VodItem> episodes;
  int _clockMs = 10000;

  _FakeSeriesRepository(List<VodItem> initialEpisodes)
      : episodes = [...initialEpisodes];

  @override
  Future<List<VodItem>> getEpisodesForSeries(
    String seriesName, {
    int? playlistId,
    SeriesSummary? seriesSummary,
  }) async =>
      [...episodes];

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
  }) async =>
      const [];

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
  }) async =>
      const [];

  @override
  Future<int?> setEpisodesWatched(
    List<VodItem> targets, {
    required bool watched,
  }) async {
    final ids = targets.map((e) => e.id).whereType<int>().toSet();
    final ts = watched ? (++_clockMs) : null;
    episodes = episodes.map((e) {
      if (e.id != null && ids.contains(e.id)) {
        return e.copyWith(
          isWatched: watched,
          resumePositionSec: 0,
          lastWatchedMs: ts,
          clearLastWatchedMs: !watched,
        );
      }
      return e;
    }).toList();
    return ts;
  }
}

class _TestVodKromaController extends KromaController {
  final KromaAppState _initial;
  final List<VodItem> playedVods = [];

  _TestVodKromaController(this._initial);

  @override
  KromaAppState build() => _initial;

  @override
  Future<void> playVod(
    VodItem item, {
    bool isSoftwareFallback = false,
    bool startFromBeginning = false,
    List<VodItem>? seriesEpisodes,
    Map<String, String>? extraHeaders,
  }) async {
    playedVods.add(item);
  }
}
