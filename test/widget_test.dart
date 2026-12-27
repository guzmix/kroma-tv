import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/core/utils/platform_capabilities.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/stream_metrics.dart';
import 'package:kroma_tv/data/models/video_quality_profile.dart';
import 'package:kroma_tv/data/models/vod_audio_subtitle_pref.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/parsers/m3u_parser.dart';
import 'package:kroma_tv/data/parsers/xmltv_parser.dart';
import 'package:kroma_tv/data/parsers/xtream_client.dart';
import 'package:kroma_tv/data/services/app_update_service.dart';
import 'package:kroma_tv/data/services/vod_taxonomy.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/vod/widgets/vod_catalog_view.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:kroma_tv/player/video_quality_engine.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ChannelNameNormalizer', () {
    test('normalizes Spanish TV channel names and strips tags', () {
      expect(
        ChannelNameNormalizer.normalize('24 Horas (Spain) (720p) [Geo-blocked]'),
        '24horas',
      );
      expect(
        ChannelNameNormalizer.normalize('24Horas.es@SD'),
        '24horas',
      );
      expect(
        ChannelNameNormalizer.normalize('La 1 FHD España'),
        'la1',
      );
      expect(
        ChannelNameNormalizer.extractBadgeFromName('Antena 3 (1080p)'),
        'FHD',
      );
    });
  });

  group('M3uParser', () {
    test('parses #EXTM3U url-tvg, groups, logos, and VLC opts', () {
      const sample = '''
#EXTM3U x-tvg-url="https://example.com/epg.xml.gz"
#EXTINF:-1 tvg-id="La1.es@HD" tvg-logo="https://img/la1.png" group-title="Public;General",La 1 (1080p) [Geo-blocked]
#EXTVLCOPT:http-user-agent=CustomAgent/1.0
https://stream.example.com/la1.m3u8
#EXTINF:-1 tvg-id="Deportes.es" group-title="Deportes",Teledeporte HD
https://stream.example.com/tdp.m3u8
''';
      final result = M3uParser.parseSync(sample, playlistId: 1);
      expect(result.detectedEpgUrls, ['https://example.com/epg.xml.gz']);
      expect(result.channels.length, 2);
      expect(result.channels[0].name, 'La 1 (1080p)');
      expect(result.channels[0].groupName, 'General');
      expect(result.channels[0].userAgent, 'CustomAgent/1.0');
      expect(result.channels[1].groupName, 'Deportes');
    });

    test('classifies Live TV, Movies, and Series episodes with ratings & seasons', () {
      const sample = '''
#EXTM3U
#EXTINF:-1 tvg-id="mcine.es" group-title="03 · CINE Y SERIES",M+ Cine FHD
http://provider.test/live/u/p/101.ts
#EXTINF:-1 tvg-logo="https://img/dune.jpg" rating="8.6" group-title="VOD · Estrenos",ES | Dune: Parte Dos (2024) [4K]
http://provider.test/movie/u/p/555.mkv
#EXTINF:-1 tvg-logo="https://img/bb.jpg" group-title="VOD · Series",Breaking Bad (2008) S01 E02 ★ 9.5
http://provider.test/series/u/p/9001.mp4
#EXTINF:-1 group-title="Series",La Casa de Papel 2x05
http://provider.test/series/u/p/9002.mkv
''';
      final result = M3uParser.parseSync(sample, playlistId: 1);
      // Live TV channel in "CINE Y SERIES" must NOT be misclassified into VOD
      expect(result.channels.length, 1);
      expect(result.channels.first.name, 'M+ Cine FHD');

      expect(result.vodItems.length, 3);
      final movie = result.vodItems[0];
      expect(movie.contentType, MediaContentType.movie);
      expect(movie.cleanTitle, 'Dune: Parte Dos');
      expect(movie.year, 2024);
      expect(movie.rating, 8.6);

      final ep1 = result.vodItems[1];
      expect(ep1.contentType, MediaContentType.series);
      expect(ep1.seriesName, 'Breaking Bad');
      expect(ep1.seasonNumber, 1);
      expect(ep1.episodeNumber, 2);
      expect(ep1.rating, 9.5);

      final ep2 = result.vodItems[2];
      expect(ep2.contentType, MediaContentType.series);
      expect(ep2.seriesName, 'La Casa de Papel');
      expect(ep2.seasonNumber, 2);
      expect(ep2.episodeNumber, 5);
    });
  });

  group('XtreamClient credential auto-detection', () {
    test('detects credentials from get.php M3U URL', () {
      final creds = XtreamClient.detectCredentials(
        playlistUrl:
            'http://example.top:8080/get.php?username=myuser&password=mypass&type=m3u_plus&output=mpegts',
      );
      expect(creds, isNotNull);
      expect(creds!.serverUrl, 'http://example.top:8080');
      expect(creds.username, 'myuser');
      expect(creds.password, 'mypass');
    });

    test('detects credentials embedded in custom Dropbox M3U stream URLs', () {
      final creds = XtreamClient.detectCredentials(
        playlistUrl: 'https://www.dropbox.com/scl/fi/abc/iptv_organizada.m3u?dl=1',
        sampleStreamUrls: const [
          'http://example.top:8080/user123/pass456/77063',
          'http://example.top:8080/user123/pass456/77064',
          'http://example.top:8080/user123/pass456/77065',
        ],
      );
      expect(creds, isNotNull);
      expect(creds!.serverUrl, 'http://example.top:8080');
      expect(creds.username, 'user123');
      expect(creds.password, 'pass456');
    });

    test('ignores normal public non-Xtream HLS URLs', () {
      final creds = XtreamClient.detectCredentials(
        playlistUrl: 'https://iptv-org.github.io/iptv/countries/es.m3u',
        sampleStreamUrls: const [
          'https://rtvelivestream.rtve.es/rtvesec/24h/24h_main_dvr.m3u8',
          'https://directes-tv-int.3catdirectes.cat/live-origin/canal324-hls/master.m3u8',
          'https://streaming004.gestec-video.com/hls/7TVJAEN.m3u8',
        ],
      );
      expect(creds, isNull);
    });
  });

  group('XmltvParser', () {
    test('parses gzipped XMLTV with timezone offset and channel aliases', () {
      final now = DateTime.now().toUtc();
      String fmt(DateTime dt) =>
          '${dt.year.toString().padLeft(4, '0')}'
          '${dt.month.toString().padLeft(2, '0')}'
          '${dt.day.toString().padLeft(2, '0')}'
          '${dt.hour.toString().padLeft(2, '0')}'
          '${dt.minute.toString().padLeft(2, '0')}'
          '${dt.second.toString().padLeft(2, '0')} +0000';

      final xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="24h.es">
    <display-name>24 Horas</display-name>
  </channel>
  <programme start="${fmt(now.subtract(const Duration(minutes: 15)))}" stop="${fmt(now.add(const Duration(minutes: 45)))}" channel="24h.es">
    <title>Telediario en directo</title>
    <desc>Noticias de última hora.</desc>
    <category>Informativos</category>
  </programme>
</tv>
''';
      final gz = Uint8List.fromList(GZipCodec().encode(utf8.encode(xml)));
      final parsed = XmltvParser.parseBytesSync(gz);
      expect(parsed.programs.length, 1);
      expect(parsed.programs.first.title, 'Telediario en directo');
      expect(parsed.normalizedToChannelId['24horas'], '24h.es');
    });
  });

  group('VideoQualityEngine auto-adaptive rules', () {
    final engine = VideoQualityEngine();

    test('applies strong deblock + FSRCNNX for SD streams', () {
      const metrics = StreamMetrics(width: 720, height: 576, fps: 25);
      final (resolved, reason) = engine.resolveAdaptiveProfile(
        const VideoQualityProfile(preset: VideoQualityPreset.auto),
        metrics,
      );
      expect(resolved.deblockLevel, DeblockLevel.strong);
      expect(resolved.lumaUpscaler, LumaUpscaler.fsrcnnx8);
      expect(reason.contains('SD'), isTrue);
    });

    test('keeps native chroma upscaling for non-4:2:0 pixel formats', () {
      const metrics = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        pixelFormat: 'yuv444p',
      );
      final (resolved, reason) = engine.resolveAdaptiveProfile(
        const VideoQualityProfile(preset: VideoQualityPreset.auto),
        metrics,
        tierOverride: HardwareGpuTier.desktopHigh,
      );

      expect(resolved.chromaUpscaler, ChromaUpscaler.native);
      expect(reason.contains('no identificado como 4:2:0'), isTrue);
    });

    test('waits for pixel-format metadata before enabling CfL', () {
      final (resolved, _) = engine.resolveAdaptiveProfile(
        const VideoQualityProfile(preset: VideoQualityPreset.auto),
        const StreamMetrics(),
        tierOverride: HardwareGpuTier.desktopHigh,
      );

      expect(resolved.chromaUpscaler, ChromaUpscaler.native);
    });

    test('keeps CfL chroma upscaling for 4:2:0 pixel formats', () {
      const metrics = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        pixelFormat: 'yuv420p',
      );
      final (resolved, _) = engine.resolveAdaptiveProfile(
        const VideoQualityProfile(preset: VideoQualityPreset.auto),
        metrics,
        tierOverride: HardwareGpuTier.desktopHigh,
      );

      expect(resolved.chromaUpscaler, ChromaUpscaler.cflFull);
    });

    test('skips 2x luma upscale and activates HDR tone-mapping for 4K HDR', () {
      const metrics = StreamMetrics(
        width: 3840,
        height: 2160,
        fps: 50,
        isHdr: true,
      );
      final (resolved, reason) = engine.resolveAdaptiveProfile(
        const VideoQualityProfile(preset: VideoQualityPreset.auto),
        metrics,
      );
      expect(resolved.lumaUpscaler, LumaUpscaler.none);
      expect(resolved.hdrToneMapping, HdrToneMapping.bt2446a);
      expect(reason.contains('4K HDR'), isTrue);
    });

    test('enforces deinterlacing + anti-judder for 1080i interlaced sports', () {
      const metrics = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 50,
        isInterlaced: true,
      );
      final (resolved, reason) = engine.resolveAdaptiveProfile(
        const VideoQualityProfile(preset: VideoQualityPreset.auto),
        metrics,
      );
      expect(resolved.deinterlaceMode, DeinterlaceMode.force);
      expect(resolved.antiJudderInterpolation, isTrue);
      expect(reason.contains('Deportes/50fps'), isTrue);
    });

    test('tvLite tier disables all heavy GPU shaders & deinterlace for 50/60fps Fire TV', () {
      const metrics = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 50,
        isInterlaced: true,
      );
      final (resolved, _) = engine.resolveAdaptiveProfile(
        const VideoQualityProfile(preset: VideoQualityPreset.auto),
        metrics,
        tierOverride: HardwareGpuTier.tvLite,
      );
      expect(resolved.lumaUpscaler, LumaUpscaler.none);
      expect(resolved.chromaUpscaler, ChromaUpscaler.native);
      expect(resolved.casSharpness, 0.0);
      expect(resolved.vibrance, 0.0);
      expect(resolved.debandEnabled, isFalse);
      expect(resolved.deinterlaceMode, DeinterlaceMode.off);
      expect(resolved.antiJudderInterpolation, isFalse);
    });
  });

  group('VodTaxonomy multi-source ratings, platform/genre unification & Bayesian acclaim', () {
    test('repairs UTF-8 mojibake and extracts unified Platform and Genre across providers', () {
      expect(VodTaxonomy.repairMojibake('ES | NETFLIX | AcciÃ³n'), 'ES | NETFLIX | Acción');
      expect(VodTaxonomy.extractPlatform('ES | NETFLIX | AcciÃ³n'), 'Netflix');
      expect(VodTaxonomy.extractPlatform('ES | HBO | Sci'), 'HBO Max');
      expect(VodTaxonomy.extractPlatform('ES | AMAZON PRIME | Drama'), 'Prime Video');
      expect(VodTaxonomy.extractPlatform('ES | DISNEY | Animacion'), 'Disney+');
      expect(VodTaxonomy.extractPlatform('ES | APPLE TV | Thriller'), 'Apple TV+');

      expect(VodTaxonomy.extractCanonicalGenre('ES | NETFLIX | AcciÃ³n'), 'Acción');
      expect(VodTaxonomy.extractCanonicalGenre('ES | HBO | Sci'), 'Ciencia Ficción');
      expect(VodTaxonomy.extractCanonicalGenre('ES | DISNEY | Animacion'), 'Animación');
      expect(VodTaxonomy.extractCanonicalGenre('ES | HULU | Comedy'), 'Comedia');
    });

    test('averages IMDb, Letterboxd (0..5 -> 0..10), and TMDB cleanly', () {
      final composite = VodTaxonomy.computeCompositeRating(
        imdbRating: 9.2,
        letterboxdRating5: 4.51, // 9.02/10
        tmdbRating: 8.7,
      );
      expect(composite, isNotNull);
      expect(composite!, closeTo(9.0, 0.1));
    });

    test('Bayesian acclaim ranks El Padrino above obscure 1-vote 10/10 movie', () {
      final godfatherRank = VodTaxonomy.computeRankScore(
        cleanTitle: 'El Padrino',
        rawGroup: 'ES | NETFLIX | Drama',
        tmdbRating: 8.7,
        year: 1972,
        hasPoster: true,
      );
      final obscure10Rank = VodTaxonomy.computeRankScore(
        cleanTitle: 'Película Desconocida Rara 2025',
        rawGroup: 'ES | OTROS | Drama',
        tmdbRating: 10.0,
        year: 2025,
        hasPoster: true,
      );
      expect(godfatherRank, greaterThan(obscure10Rank + 2.0));

      // Also verify after real Letterboxd + IMDb vote enrichment
      final enrichedGodfather = VodTaxonomy.computeRankScore(
        cleanTitle: 'El Padrino',
        rawGroup: 'ES | NETFLIX | Drama',
        imdbRating: 9.2,
        letterboxdRating5: 4.51,
        tmdbRating: 8.7,
        voteCount: 3095863,
        year: 1972,
        hasPoster: true,
      );
      final lowVoteMovie = VodTaxonomy.computeRankScore(
        cleanTitle: 'Short Film Niche',
        rawGroup: 'ES | OTROS | Drama',
        imdbRating: 9.5,
        letterboxdRating5: 4.8,
        voteCount: 40,
        year: 2024,
        hasPoster: true,
      );
      expect(enrichedGodfather, greaterThan(lowVoteMovie + 2.0));
    });
  });

  group('Default Spanish (Spain) audio track preference', () {
    test('prefers Castilian / Spain over Latino and English tracks', () {
      final tracks = [
        const AudioTrack('1', 'English', 'eng'),
        const AudioTrack('2', 'Español Latino', 'spa'),
        const AudioTrack('3', 'Castellano AC3 5.1', 'spa'),
      ];
      final picked = KromaController.pickPreferredSpanishAudioTrack(tracks);
      expect(picked?.id, '3');
    });

    test('prefers neutral Spanish over Latin American Spanish', () {
      final tracks = [
        const AudioTrack('1', 'Latino', 'es-419'),
        const AudioTrack('2', 'Spanish 5.1', 'spa'),
        const AudioTrack('3', 'English', 'eng'),
      ];
      final picked = KromaController.pickPreferredSpanishAudioTrack(tracks);
      expect(picked?.id, '2');
    });

    test('returns null when only non-Spanish tracks exist', () {
      final tracks = [
        const AudioTrack('1', 'English', 'eng'),
        const AudioTrack('2', 'French', 'fre'),
      ];
      expect(KromaController.pickPreferredSpanishAudioTrack(tracks), isNull);
    });

    test('never selects Latin American Spanish as standard audio and picks non-Latino fallback', () {
      const latino419 = AudioTrack('1', 'Español Latino', 'es-419');
      const latinoLatam = AudioTrack('2', 'Spanish (LatAm)', 'spa');
      const latinoAr = AudioTrack('3', 'Español Argentina', 'es-ar');
      const latinoLa = AudioTrack('4', 'Audio Latin America', 'es-la');
      const english = AudioTrack('5', 'English 5.1', 'en');
      const french = AudioTrack('6', 'Français', 'fr');

      expect(VodTrackMatcher.isLatinoAudioTrack(latino419), isTrue);
      expect(VodTrackMatcher.isLatinoAudioTrack(latinoLatam), isTrue);
      expect(VodTrackMatcher.isLatinoAudioTrack(latinoAr), isTrue);
      expect(VodTrackMatcher.isLatinoAudioTrack(latinoLa), isTrue);
      expect(VodTrackMatcher.isLatinoAudioTrack(english), isFalse);

      // [es-419, en] -> pickSpanishSpainAudioTrack returns null, never es-419
      expect(
        VodTrackMatcher.pickSpanishSpainAudioTrack([latino419, english]),
        isNull,
      );
      expect(
        VodTrackMatcher.resolveForPreset(
          VodAudioSubtitlePreset.spanishSpainNoSubs,
          Tracks(audio: [latino419, english]),
        ).audio,
        isNull,
      );

      // Non-Latino fallback prefers English, else first non-Latino track
      expect(
        VodTrackMatcher.pickNonLatinoFallbackAudioTrack([latino419, english, french])?.id,
        '5',
      );
      expect(
        VodTrackMatcher.pickNonLatinoFallbackAudioTrack([latino419, french])?.id,
        '6',
      );

      // [es-419 only] -> returns null cleanly (never mutes or crashes)
      expect(
        VodTrackMatcher.pickNonLatinoFallbackAudioTrack([latino419]),
        isNull,
      );
    });

    test('KromaController switches away from mpv-selected Latino audio when non-Latino exists, and keeps sole Latino track intact', () async {
      const latino = AudioTrack('1', 'Español (Latinoamérica)', 'es-419');
      const english = AudioTrack('2', 'English', 'en');

      final fakePlatform = _RecordingAudioPlatformPlayer(initialAudio: latino);
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider.overrideWith(
            () => _AudioDefaultsTestController(
              Player(platformPlayer: fakePlatform),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(kromaControllerProvider.notifier)
          as _AudioDefaultsTestController;

      // Live TV with [es-419, en] while mpv defaulted to es-419 -> switches to English
      await ctrl.applyDefaultLanguageAndSubtitlesForTesting(
        Tracks(audio: [latino, english]),
        epoch: 1,
      );
      expect(fakePlatform.appliedAudioIds, ['2']);

      // VOD standard playback with [es-419, en] -> switches to English
      fakePlatform.appliedAudioIds.clear();
      fakePlatform.setCurrentAudio(latino);
      ctrl.setPlayingVodForTest(
        VodItem(
          id: 77,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Movie',
          cleanTitle: 'Movie',
          normalizedTitle: 'movie',
          groupName: 'Cine',
          streamUrl: 'https://example.com/movie.mkv',
        ),
      );
      await ctrl.applyDefaultLanguageAndSubtitlesForTesting(
        Tracks(audio: [latino, english]),
        epoch: 2,
      );
      expect(fakePlatform.appliedAudioIds, ['2']);

      // [es-419 only] -> never sets 'no' or crashes
      fakePlatform.appliedAudioIds.clear();
      fakePlatform.setCurrentAudio(latino);
      await ctrl.applyDefaultLanguageAndSubtitlesForTesting(
        Tracks(audio: [latino]),
        epoch: 3,
      );
      expect(fakePlatform.appliedAudioIds, isEmpty);
    });
  });

  group('Fire TV / Android codec policy & Live TV error classification', () {
    test('uses safe mediacodec-copy default on vo=gpu and fallback list on direct surface', () {
      expect(
        PlatformCapabilities.hwdecForAndroid(directSurfaceMode: false),
        'auto-safe',
      );
      expect(
        PlatformCapabilities.hwdecForAndroid(directSurfaceMode: true),
        'mediacodec,mediacodec-copy,auto-safe',
      );
    });

    test('treats decoder/hwdec/mid-GOP warnings as transient and never triggers Live TV reconnect', () {
      for (final msg in const [
        'Could not open codec.',
        'Failed to initialize hardware decoding for h264.',
        'mediacodec: configure failed',
        'Error while decoding frame!',
        'Invalid data found when processing input',
      ]) {
        expect(KromaController.isTransientDecoderError(msg), isTrue, reason: msg);
        expect(KromaController.isReconnectableStreamError(msg), isFalse, reason: msg);
      }
    });

    test('identifies genuine network/stream drops as reconnectable', () {
      for (final msg in const [
        'Failed to open http://iptv.example/live/123.ts.',
        'tcp: Connection to iptv.example failed: Connection timed out',
        'HTTP error 503 Service Unavailable',
        'End of file',
      ]) {
        expect(KromaController.isTransientDecoderError(msg), isFalse, reason: msg);
        expect(KromaController.isReconnectableStreamError(msg), isTrue, reason: msg);
      }
    });
  });

  group('AppUpdateService OTA version & asset resolution', () {
    test('compares semantic versions accurately including multi-digit & pre-releases', () {
      expect(AppUpdateService.compareVersions('v1.0.1', '1.0.0'), greaterThan(0));
      expect(AppUpdateService.compareVersions('1.0.10', '1.0.2'), greaterThan(0));
      expect(AppUpdateService.compareVersions('v1.1.0', '1.1.0+5'), 0);
      expect(AppUpdateService.compareVersions('1.1.0', '1.1.0-beta.1'), greaterThan(0));
      expect(AppUpdateService.compareVersions('1.0.0', '1.2.0'), lessThan(0));
    });

    test('selects Fire TV armeabi-v7a, Android arm64-v8a, and Windows zip cleanly', () {
      final assets = [
        {
          'name': 'KromaTV-v1.1.0-android-armeabi-v7a.apk',
          'browser_download_url': 'https://example.com/v7a.apk',
          'size': 59000000,
        },
        {
          'name': 'KromaTV-v1.1.0-android-arm64-v8a.apk',
          'browser_download_url': 'https://example.com/v8a.apk',
          'size': 62000000,
        },
        {
          'name': 'KromaTV-v1.1.0-windows-x64.zip',
          'browser_download_url': 'https://example.com/win.zip',
          'size': 48000000,
        },
      ];

      final fireTvAsset = AppUpdateService.selectAssetForPlatform(
        assets,
        isAndroid: true,
        isWindows: false,
        androidAbis: const ['armeabi-v7a', 'armeabi'],
      );
      expect(fireTvAsset?['name'], 'KromaTV-v1.1.0-android-armeabi-v7a.apk');

      final arm64Asset = AppUpdateService.selectAssetForPlatform(
        assets,
        isAndroid: true,
        isWindows: false,
        androidAbis: const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(arm64Asset?['name'], 'KromaTV-v1.1.0-android-arm64-v8a.apk');

      final winAsset = AppUpdateService.selectAssetForPlatform(
        assets,
        isAndroid: false,
        isWindows: true,
      );
      expect(winAsset?['name'], 'KromaTV-v1.1.0-windows-x64.zip');
    });

    test('builds UTF-8 BOM PowerShell updater and NUL-redirected cmd wrapper', () {
      final cmd = AppUpdateService.buildWindowsUpdaterCmdWrapper();
      expect(cmd, isNot(contains('chcp')));
      expect(cmd, contains('< NUL'));
      expect(cmd, contains('apply_kromatv_update.ps1'));

      final ps = AppUpdateService.buildWindowsUpdaterPowerShellScript(
        targetPid: 99999,
        zipPath: r"C:\Temp\O'Brien\KromaTV-v1.1.2-windows-x64.zip",
        extractDir: r"C:\Temp\O'Brien\extracted",
        installDir: r'C:\Users\Adrián\KromaTV',
        exePath: r'C:\Users\Adrián\KromaTV\kroma_tv.exe',
        logPath: r"C:\Temp\O'Brien\update.log",
      );
      expect(ps.startsWith('\uFEFF'), isTrue);
      expect(ps, contains("O''Brien"));
      expect(ps, contains(r'C:\Users\Adrián\KromaTV'));
      expect(ps, contains('ZipFile]::ExtractToDirectory'));
      expect(ps, contains('robocopy.exe'));
    });

    test(
      'Windows detached updater extracts zip and overwrites install dir end-to-end',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp('kromatv_ota_test_');
        try {
          final workDir = Directory(p.join(tempRoot.path, 'work Adrián'));
          final payloadDir = Directory(p.join(tempRoot.path, 'payload'));
          final installDir = Directory(p.join(tempRoot.path, 'install Adrián'));
          await Future.wait([
            workDir.create(recursive: true),
            Directory(p.join(payloadDir.path, 'data', 'flutter_assets'))
                .create(recursive: true),
            Directory(p.join(installDir.path, 'data', 'flutter_assets'))
                .create(recursive: true),
          ]);

          // Old installed files + extra user file that must be preserved
          final installedExe = File(p.join(installDir.path, 'kroma_tv.exe'));
          final installedAppSo = File(p.join(installDir.path, 'data', 'app.so'));
          final userExtraFile = File(p.join(installDir.path, 'custom_note.txt'));
          await installedExe.writeAsString('OLD_EXE_1.1.0');
          await installedAppSo.writeAsString('OLD_APP_SO_1.1.0');
          await userExtraFile.writeAsString('KEEP_ME');

          // New payload files to zip
          await File(p.join(payloadDir.path, 'kroma_tv.exe'))
              .writeAsString('NEW_EXE_1.1.2');
          await File(p.join(payloadDir.path, 'data', 'app.so'))
              .writeAsString('NEW_APP_SO_1.1.2');
          await File(
            p.join(payloadDir.path, 'data', 'flutter_assets', 'font.txt'),
          ).writeAsString('NEW_FONT');

          final zipPath = p.join(workDir.path, 'KromaTV-v1.1.2-windows-x64.zip');
          final zipResult = await Process.run('powershell.exe', [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            'Add-Type -AssemblyName System.IO.Compression.FileSystem; '
                "[System.IO.Compression.ZipFile]::CreateFromDirectory('${payloadDir.path}', '$zipPath')",
          ]);
          expect(zipResult.exitCode, 0, reason: '${zipResult.stderr}');

          final logFile = File(p.join(workDir.path, 'update.log'));
          final psFile = File(p.join(workDir.path, 'apply_kromatv_update.ps1'));
          final cmdFile = File(p.join(workDir.path, 'apply_kromatv_update.cmd'));

          final script = AppUpdateService.buildWindowsUpdaterPowerShellScript(
            targetPid: 999999,
            zipPath: zipPath,
            extractDir: p.join(workDir.path, 'extracted'),
            installDir: installDir.path,
            exePath: installedExe.path,
            logPath: logFile.path,
            launchAfterUpdate: false,
          );
          await psFile.writeAsBytes(utf8.encode(script), flush: true);
          await cmdFile.writeAsString(
            AppUpdateService.buildWindowsUpdaterCmdWrapper(),
            flush: true,
          );

          final bootFile = File(p.join(workDir.path, 'update_bootstrap.log'));
          final proc = await AppUpdateService.launchWindowsUpdaterCmd(
            workDir: workDir.path,
          );

          var succeeded = false;
          for (var i = 0; i < 60; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            if (await logFile.exists()) {
              final text = await logFile.readAsString();
              if (text.contains('Update applied successfully.')) {
                succeeded = true;
                break;
              }
              if (text.contains('UPDATE FAILED:')) {
                fail('Updater script failed:\n$text');
              }
            }
          }

          if (!succeeded) {
            final entries = await workDir.list().map((e) => e.path).toList();
            final boot = await bootFile.exists()
                ? await bootFile.readAsString()
                : '<no bootstrap log>';
            final ulog = await logFile.exists()
                ? await logFile.readAsString()
                : '<no update.log>';
            fail(
              'Updater did not succeed (pid=${proc.pid}, SystemRoot=${Platform.environment['SystemRoot']}, '
              'ComSpec=${Platform.environment['ComSpec']})\n'
              'workDir=$entries\nbootstrapLog=$boot\nupdateLog=$ulog',
            );
          }
          expect(await installedExe.readAsString(), 'NEW_EXE_1.1.2');
          expect(await installedAppSo.readAsString(), 'NEW_APP_SO_1.1.2');
          expect(
            await File(
              p.join(installDir.path, 'data', 'flutter_assets', 'font.txt'),
            ).readAsString(),
            'NEW_FONT',
          );
          expect(await userExtraFile.readAsString(), 'KEEP_ME');
          expect(await File(zipPath).exists(), isFalse);
          expect(
            await Directory(p.join(workDir.path, 'extracted')).exists(),
            isFalse,
          );
        } finally {
          try {
            await tempRoot.delete(recursive: true);
          } catch (_) {}
        }
      },
      skip: !Platform.isWindows,
    );
  });

  group('Playback stop on section switch & desktop volume stepping', () {
    test('stops active Live TV when switching to Movies or Series tabs', () {
      expect(
        KromaController.shouldStopLiveForSection(
          AppSection.movies,
          hasPlayingChannel: true,
        ),
        isTrue,
      );
      expect(
        KromaController.shouldStopLiveForSection(
          AppSection.series,
          hasPlayingChannel: true,
        ),
        isTrue,
      );
      expect(
        KromaController.shouldStopLiveForSection(
          AppSection.live,
          hasPlayingChannel: true,
        ),
        isFalse,
      );
      expect(
        KromaController.shouldStopLiveForSection(
          AppSection.movies,
          hasPlayingChannel: false,
        ),
        isFalse,
      );
    });

    test('computes clamped volume and mute transitions cleanly', () {
      final down = KromaController.computeNextVolume(
        currentVolume: 100,
        isMuted: false,
        delta: -5,
      );
      expect(down.volume, 95);
      expect(down.isMuted, isFalse);

      final muted = KromaController.computeNextVolume(
        currentVolume: 5,
        isMuted: false,
        delta: -5,
      );
      expect(muted.volume, 0);
      expect(muted.isMuted, isTrue);

      final unmuted = KromaController.computeNextVolume(
        currentVolume: 0,
        isMuted: true,
        delta: 5,
      );
      expect(unmuted.volume, 5);
      expect(unmuted.isMuted, isFalse);

      final capped = KromaController.computeNextVolume(
        currentVolume: 98,
        isMuted: false,
        delta: 5,
      );
      expect(capped.volume, 100);
      expect(capped.isMuted, isFalse);
    });
  });

  group('Cast & director normalization, search scoring, and compact cover grid', () {
    test('unifies accented and unaccented person names and filters junk tokens', () {
      expect(
        VodTaxonomy.normalizePersonKey('Penélope Cruz'),
        VodTaxonomy.normalizePersonKey('Penelope Cruz'),
      );
      expect(
        VodTaxonomy.parsePeopleList(
          'Penélope Cruz, Penelope Cruz, N/A, Unknown, Javier Bardem (voz), ',
        ),
        ['Penélope Cruz', 'Javier Bardem'],
      );
      expect(
        VodTaxonomy.matchesPerson(
          'Penélope Cruz, Antonio Banderas',
          'penelope cruz',
        ),
        isTrue,
      );
      expect(
        VodTaxonomy.matchesPerson(
          'Almodovar, Pedro',
          'Almodóvar',
        ),
        isTrue,
      );
    });

    test('matches accent-insensitive multi-token search queries and ranks exact titles highest', () {
      expect(
        VodTaxonomy.matchesSearchQuery(
          'Dolor y gloria Pedro Almodóvar Penélope Cruz',
          'almodovar penelope',
        ),
        isTrue,
      );

      final exactScore = AppDatabase.scoreSearchMatch(
        query: 'dune',
        title: 'Dune',
        normalizedTitle: 'dune',
        rankScore: 8.5,
      );
      final prefixScore = AppDatabase.scoreSearchMatch(
        query: 'dune',
        title: 'Dune: Parte Dos',
        normalizedTitle: 'dunepartedos',
        rankScore: 8.8,
      );
      final castScore = AppDatabase.scoreSearchMatch(
        query: 'villeneuve',
        title: 'La Llegada',
        normalizedTitle: 'lallegada',
        director: 'Denis Villeneuve',
        rankScore: 8.2,
      );
      expect(exactScore, greaterThan(prefixScore));
      expect(castScore, greaterThan(0));
    });

    test('VodLayoutMetrics scales larger posters cleanly across 960dp Fire TV and 1440px desktop', () {
      final fireTv = VodLayoutMetrics.forViewport(960, isAndroid: true);
      expect(fireTv.columnCountForWidth(960), greaterThanOrEqualTo(5));
      expect(fireTv.shelfCardWidth, inInclusiveRange(150, 175));
      expect(fireTv.verticalCacheExtent, lessThanOrEqualTo(300));

      final desktop = VodLayoutMetrics.forViewport(1440, isAndroid: false);
      expect(desktop.columnCountForWidth(1440), greaterThanOrEqualTo(6));
      expect(desktop.shelfCardWidth, inInclusiveRange(180, 210));
    });

    test('VodTaxonomy.dedupeMoviesBestQuality keeps highest quality copy for duplicate Xtream movies', () {
      const sdCopy = VodItem(
        id: 1,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Los 4 Fantásticos: Primeros pasos (2025) [SD]',
        cleanTitle: 'Los 4 Fantásticos: Primeros pasos',
        normalizedTitle: 'los 4 fantasticos primeros pasos',
        groupName: 'Estrenos',
        streamUrl: 'https://iptv.example/movie/1.mp4',
        year: 2025,
      );
      const uhdCopy = VodItem(
        id: 2,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Los 4 Fantásticos: Primeros pasos (2025) [4K UHD HDR]',
        cleanTitle: 'Los 4 Fantásticos: Primeros pasos',
        normalizedTitle: 'los 4 fantasticos primeros pasos',
        groupName: '4K',
        streamUrl: 'https://iptv.example/movie/2.mkv',
        year: 2025,
        rating: 7.4,
      );
      const hdCopy = VodItem(
        id: 3,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Los 4 Fantásticos: Primeros pasos (2025) [FHD]',
        cleanTitle: 'Los 4 Fantásticos: Primeros pasos',
        normalizedTitle: 'los 4 fantasticos primeros pasos',
        groupName: 'Estrenos FHD',
        streamUrl: 'https://iptv.example/movie/3.mp4',
        year: 2025,
      );

      final deduped = VodTaxonomy.dedupeMoviesBestQuality([
        sdCopy,
        hdCopy,
        uhdCopy,
      ]);
      expect(deduped, hasLength(1));
      expect(deduped.single.id, 2);
    });
  });

  group('Daily Top 25 rotation and Cloudflare WARP VPN helpers', () {
    test('selectDailyTop stays stable within the same day and rotates sharply across days with genre diversity', () {
      const genres = ['Acción', 'Drama', 'Ciencia Ficción', 'Thriller', 'Comedia', 'Animación'];
      final pool = List.generate(
        180,
        (i) => (
          key: 'movie_$i',
          score: 9.4 - (i * 0.01),
          genre: genres[i % genres.length],
        ),
      );

      final day1Morning = VodTaxonomy.selectDailyTop(
        pool,
        count: 25,
        heroVarietySlots: 7,
        date: DateTime(2026, 12, 14, 8, 0),
        salt: 'movies',
        keyOf: (e) => e.key,
        scoreOf: (e) => e.score,
        genreOf: (e) => e.genre,
      );
      final day1Evening = VodTaxonomy.selectDailyTop(
        pool,
        count: 25,
        heroVarietySlots: 7,
        date: DateTime(2026, 12, 14, 23, 30),
        salt: 'movies',
        keyOf: (e) => e.key,
        scoreOf: (e) => e.score,
        genreOf: (e) => e.genre,
      );
      final day2 = VodTaxonomy.selectDailyTop(
        pool,
        count: 25,
        heroVarietySlots: 7,
        date: DateTime(2026, 12, 15, 8, 0),
        salt: 'movies',
        keyOf: (e) => e.key,
        scoreOf: (e) => e.score,
        genreOf: (e) => e.genre,
      );

      expect(day1Morning.length, 25);
      expect(
        day1Morning.map((e) => e.key).toList(),
        day1Evening.map((e) => e.key).toList(),
      );

      final day1Set = day1Morning.map((e) => e.key).toSet();
      final day2Set = day2.map((e) => e.key).toSet();
      final overlap = day1Set.intersection(day2Set).length;
      expect(overlap, lessThan(12));

      // Top 7 hero slots should not stack more than 2 of the same genre
      final heroGenreCounts = <String, int>{};
      for (final item in day1Morning.take(7)) {
        heroGenreCounts[item.genre] = (heroGenreCounts[item.genre] ?? 0) + 1;
      }
      expect(heroGenreCounts.values.every((c) => c <= 2), isTrue);
    });

    test('WarpVpnService parses warp-cli status outputs and validates WireGuard configs', () {
      expect(
        WarpVpnService.parseWarpCliStatus('Status update: Connected\nSuccess').state,
        WarpVpnState.connected,
      );
      expect(
        WarpVpnService.parseWarpCliStatus('Status update: Connecting').state,
        WarpVpnState.connecting,
      );
      expect(
        WarpVpnService.parseWarpCliStatus('Status update: Disconnected. Reason: Manual').state,
        WarpVpnState.disconnected,
      );
      final regMissing = WarpVpnService.parseWarpCliStatus(
        'Status update: Unable\nReason: Registration Missing',
      );
      expect(regMissing.needsRegistration, isTrue);

      const validConf = '''
[Interface]
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 172.16.0.2/32
DNS = 1.1.1.1

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
AllowedIPs = 0.0.0.0/0
Endpoint = 162.159.192.1:2408
''';
      expect(WarpVpnService.isValidWireGuardConfig(validConf), isTrue);
      expect(WarpVpnService.isValidWireGuardConfig('not a wireguard file'), isFalse);
    });
  });
}

class _RecordingAudioPlatformPlayer extends PlatformPlayer {
  final List<String> appliedAudioIds = [];

  _RecordingAudioPlatformPlayer({required AudioTrack initialAudio})
      : super(
          configuration: const PlayerConfiguration(title: 'AudioDefaultsTest'),
        ) {
    state = state.copyWith(track: Track(audio: initialAudio));
  }

  void setCurrentAudio(AudioTrack audio) {
    state = state.copyWith(track: Track(audio: audio));
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    appliedAudioIds.add(track.id);
    state = state.copyWith(track: state.track.copyWith(audio: track));
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}

  @override
  Future<void> open(Playable playable, {bool play = true}) async {}

  @override
  Future<void> stop() async {}
}

class _AudioDefaultsTestController extends KromaController {
  final Player fakePlayer;

  _AudioDefaultsTestController(this.fakePlayer);

  @override
  KromaAppState build() {
    debugPlayerOverride = fakePlayer;
    debugSkipBoot = true;
    return super.build();
  }

  void setPlayingVodForTest(VodItem vod) {
    state = state.copyWith(playingVod: vod);
  }
}
