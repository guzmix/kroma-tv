import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kroma_tv/core/utils/platform_capabilities.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/stream_metrics.dart';
import 'package:kroma_tv/data/models/video_quality_profile.dart';
import 'package:kroma_tv/features/player_screen/widgets/stream_quality_diagnostics.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:kroma_tv/player/shader_manager.dart';
import 'package:kroma_tv/player/video_quality_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer() : super(configuration: const PlayerConfiguration());

  @override
  Future<void> stop() async {}
}

class _TestController extends KromaController {
  _TestController(Player player) {
    debugPlayerOverride = player;
    debugSkipBoot = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  const lowBitrate1080p = StreamMetrics(
    width: 1920,
    height: 1080,
    fps: 25,
    containerFps: 25,
    videoCodec: 'h264',
    pixelFormat: 'yuv420p',
    videoBitrateKbps: 2500,
  );

  group('TV enhancement profile decision', () {
    final engine = VideoQualityEngine();

    test(
      'tvEnhance applies a lightweight CAS + deblock + deband chain on TV',
      () {
        final (resolved, reason) = engine.resolveAdaptiveProfile(
          VideoQualityProfile.fromPreset(VideoQualityPreset.tvEnhance),
          lowBitrate1080p,
          isDesktopOverride: false,
          tierOverride: HardwareGpuTier.tvLite,
        );

        expect(resolved.preset, VideoQualityPreset.tvEnhance);
        expect(resolved.casSharpness, closeTo(0.24, 0.001));
        expect(resolved.deblockLevel, DeblockLevel.lite);
        expect(resolved.debandEnabled, isTrue);
        expect(resolved.debandStrength, lessThanOrEqualTo(0.30));
        expect(resolved.lumaUpscaler, LumaUpscaler.none);
        expect(resolved.chromaUpscaler, ChromaUpscaler.native);
        expect(resolved.ssimSuperRes, isFalse);
        expect(resolved.ssimDownscaler, isFalse);
        expect(resolved.adaptiveSharpen, isFalse);
        expect(resolved.antiJudderInterpolation, isFalse);
        expect(resolved.deinterlaceMode, DeinterlaceMode.auto);
        expect(reason, contains('Nitidez TV'));
      },
    );

    test('tvEnhance forces deinterlacing for interlaced streams', () {
      const interlaced = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 50,
        containerFps: 50,
        isInterlaced: true,
        pixelFormat: 'yuv420p',
      );
      final (resolved, _) = engine.resolveAdaptiveProfile(
        VideoQualityProfile.fromPreset(VideoQualityPreset.tvEnhance),
        interlaced,
        isDesktopOverride: false,
        tierOverride: HardwareGpuTier.tvLite,
      );

      expect(resolved.deinterlaceMode, DeinterlaceMode.force);
    });

    test(
      'Auto TV activates lightweight CAS 22% + Deband (no deblock shader) for <=30fps low bitrate, SD or interlaced streams',
      () {
        const sdStream = StreamMetrics(
          width: 720,
          height: 576,
          fps: 25,
          containerFps: 25,
          videoBitrateKbps: 1200,
          pixelFormat: 'yuv420p',
        );
        const cinema24LowBitrate = StreamMetrics(
          width: 1920,
          height: 1080,
          fps: 24,
          containerFps: 24,
          videoBitrateKbps: 1800,
          pixelFormat: 'yuv420p',
        );
        const interlaced25 = StreamMetrics(
          width: 1920,
          height: 1080,
          fps: 25,
          containerFps: 25,
          isInterlaced: true,
          videoBitrateKbps: 2000,
          pixelFormat: 'yuv420p',
        );

        for (final sample in [
          lowBitrate1080p,
          sdStream,
          cinema24LowBitrate,
          interlaced25,
        ]) {
          for (final tier in [
            HardwareGpuTier.tvLite,
            HardwareGpuTier.tvBalanced,
          ]) {
            final (resolved, reason) = engine.resolveAdaptiveProfile(
              VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
              sample,
              isDesktopOverride: false,
              tierOverride: tier,
            );
            final plan = engine.buildTvPipelinePlan(
              resolved,
              sample,
              directSurfaceMode: false,
            );
            expect(resolved.preset, VideoQualityPreset.auto);
            expect(resolved.casSharpness, closeTo(0.22, 0.001));
            expect(resolved.deblockLevel, DeblockLevel.off);
            expect(resolved.debandEnabled, isTrue);
            expect(resolved.debandStrength, closeTo(0.22, 0.001));
            expect(
              resolved.deinterlaceMode,
              sample.isInterlaced
                  ? DeinterlaceMode.force
                  : DeinterlaceMode.auto,
            );
            expect(plan.enhancementActive, isTrue);
            expect(plan.shaderFiles, equals(['CAS_LIVE']));
            expect(
              plan.shaderFiles.contains('iptv_deblock_lite.glsl'),
              isFalse,
            );
            expect(plan.properties['deband'], 'yes');
            expect(plan.properties['deband-iterations'], '1');
            expect(plan.properties['scale'], 'bicubic');
            expect(plan.properties['dscale'], 'mitchell');
            expect(plan.properties['correct-downscaling'], 'yes');
            expect(plan.properties['dither-depth'], 'auto');
            expect(plan.properties['dither'], 'ordered');
            expect(plan.properties['tone-mapping'], 'hable');
            expect(plan.properties['hdr-compute-peak'], 'no');
            expect(reason, contains('CAS 22%'));
          }
        }
      },
    );

    test(
      'Auto TV stays shader-free on clean <=30fps HD/4K and when video metadata is not ready yet',
      () {
        const healthyHd = StreamMetrics(
          width: 1920,
          height: 1080,
          fps: 25,
          containerFps: 25,
          videoBitrateKbps: 6000,
        );
        const healthy4k = StreamMetrics(
          width: 3840,
          height: 2160,
          fps: 24,
          containerFps: 24,
          videoBitrateKbps: 15000,
        );
        final (emptyResolved, emptyReason) = engine.resolveAdaptiveProfile(
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          const StreamMetrics(),
          isDesktopOverride: false,
          tierOverride: HardwareGpuTier.tvLite,
        );
        expect(emptyResolved.preset, VideoQualityPreset.original);
        expect(emptyReason, 'Auto TV listo — hardware limpio (bicubic)');

        for (final sample in [healthyHd, healthy4k]) {
          final (resolved, reason) = engine.resolveAdaptiveProfile(
            VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
            sample,
            isDesktopOverride: false,
            tierOverride: HardwareGpuTier.tvLite,
          );
          final plan = engine.buildTvPipelinePlan(
            resolved,
            sample,
            directSurfaceMode: false,
          );
          expect(resolved.preset, VideoQualityPreset.original);
          expect(resolved.casSharpness, 0);
          expect(resolved.debandEnabled, isFalse);
          expect(plan.enhancementActive, isFalse);
          expect(plan.shaderFiles, isEmpty);
          expect(plan.properties['scale'], 'bicubic');
          expect(plan.properties['dither'], 'ordered');
          expect(plan.properties['tone-mapping'], 'hable');
          expect(reason, contains('bicubic sin shaders'));
        }
      },
    );

    test('Auto TV keeps >30fps streams on safe bicubic output without shaders on any TV tier',
        () {
      const sports = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 50,
        containerFps: 50,
        isInterlaced: true,
        videoBitrateKbps: 2500,
      );
      for (final tier in [
        HardwareGpuTier.tvLite,
        HardwareGpuTier.tvBalanced,
      ]) {
        final (resolved, reason) = engine.resolveAdaptiveProfile(
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          sports,
          isDesktopOverride: false,
          tierOverride: tier,
        );
        final plan = engine.buildTvPipelinePlan(
          resolved,
          sports,
          directSurfaceMode: false,
        );

        expect(resolved.casSharpness, 0);
        expect(resolved.deblockLevel, DeblockLevel.off);
        expect(resolved.debandEnabled, isFalse);
        expect(resolved.deinterlaceMode, DeinterlaceMode.off);
        expect(plan.enhancementActive, isFalse);
        expect(plan.shaderFiles, isEmpty);
        expect(plan.properties['scale'], 'bicubic');
        expect(plan.properties['deinterlace'], 'auto');
        expect(plan.properties['dither'], 'ordered');
        expect(plan.properties['tone-mapping'], 'hable');
        expect(
          reason,
          'Auto TV: >30fps prioriza fluidez (bicubic sin shaders)',
        );
      }
    });

    test('direct MediaCodec surface mode never applies shaders', () {
      final (resolved, reason) = engine.resolveAdaptiveProfile(
        VideoQualityProfile.fromPreset(VideoQualityPreset.tvEnhance),
        lowBitrate1080p,
        isDesktopOverride: false,
        directSurfaceOverride: true,
      );

      expect(resolved.preset, VideoQualityPreset.original);
      expect(resolved.casSharpness, 0);
      expect(resolved.debandEnabled, isFalse);
      expect(resolved.deinterlaceMode, DeinterlaceMode.off);
      expect(reason, contains('MediaCodec Directo'));
    });
  });

  group('TV pipeline plan', () {
    final engine = VideoQualityEngine();

    test(
      'uses bicubic, deblock lite, CAS and light deband without heavy shaders',
      () {
        final (resolved, _) = engine.resolveAdaptiveProfile(
          VideoQualityProfile.fromPreset(VideoQualityPreset.tvEnhance),
          lowBitrate1080p,
          isDesktopOverride: false,
          tierOverride: HardwareGpuTier.tvLite,
        );
        final plan = engine.buildTvPipelinePlan(
          resolved,
          lowBitrate1080p,
          directSurfaceMode: false,
        );

        expect(plan.enhancementActive, isTrue);
        expect(plan.activeModeLabel, 'Nitidez TV');
        expect(plan.properties['scale'], 'bicubic');
        expect(plan.properties['cscale'], 'bilinear');
        expect(plan.properties['dscale'], 'mitchell');
        expect(plan.properties['correct-downscaling'], 'yes');
        expect(plan.properties['dither-depth'], 'auto');
        expect(plan.properties['dither'], 'ordered');
        expect(plan.properties['tone-mapping'], 'hable');
        expect(plan.properties['hdr-compute-peak'], 'no');
        expect(plan.properties['deband'], 'yes');
        expect(plan.properties['deband-iterations'], '1');
        expect(plan.properties['deband-grain'], '0');
        expect(plan.properties['deinterlace'], 'auto');
        expect(plan.properties['framedrop'], 'vo');
        expect(
          plan.shaderFiles,
          containsAll(['iptv_deblock_lite.glsl', 'CAS_LIVE']),
        );
        expect(plan.shaderFiles.any((f) => f.contains('FSRCNNX')), isFalse);
        expect(plan.shaderFiles.any((f) => f.contains('CfL')), isFalse);
        expect(plan.shaderFiles.any((f) => f.contains('adaptive')), isFalse);
        expect(plan.shaderLabels, contains('Deblock Lite'));
        expect(plan.shaderLabels, contains('AMD CAS 24%'));
        expect(plan.shaderLabels, contains('Deband'));
        expect(plan.casSharpness, closeTo(0.24, 0.001));
        expect(int.parse(plan.properties['deband-grain']!), 0);
      },
    );

    test('safe/direct-surface plan disables filters and shaders', () {
      final original = VideoQualityProfile.fromPreset(
        VideoQualityPreset.original,
      );
      final direct = engine.buildTvPipelinePlan(
        original,
        lowBitrate1080p,
        directSurfaceMode: true,
      );
      expect(direct.enhancementActive, isFalse);
      expect(direct.activeModeLabel, 'MediaCodec Directo (Ultra Fluido)');
      expect(direct.properties['glsl-shaders'], '');
      expect(direct.properties['scale'], 'bilinear');
      expect(direct.properties['deband'], 'no');
      expect(direct.properties['deinterlace'], 'no');
      expect(direct.shaderFiles, isEmpty);

      final safe = engine.buildTvPipelinePlan(
        original,
        lowBitrate1080p,
        directSurfaceMode: false,
      );
      expect(safe.enhancementActive, isFalse);
      expect(safe.activeModeLabel, 'Original (seguro)');
      expect(safe.properties['scale'], 'bicubic');
      expect(safe.properties['cscale'], 'bilinear');
      expect(safe.properties['dscale'], 'mitchell');
      expect(safe.properties['correct-downscaling'], 'yes');
      expect(safe.properties['dither-depth'], 'auto');
      expect(safe.properties['dither'], 'ordered');
      expect(safe.properties['deinterlace'], 'auto');
      expect(safe.properties['tone-mapping'], 'hable');
      expect(safe.properties['hdr-compute-peak'], 'no');
      expect(safe.properties['deband'], 'no');
      expect(safe.properties['glsl-shaders'], '');
      expect(safe.shaderFiles, isEmpty);
    });

    test('selecting Original disables TV filters and reports safe mode', () {
      final (resolved, reason) = engine.resolveAdaptiveProfile(
        VideoQualityProfile.fromPreset(VideoQualityPreset.original),
        lowBitrate1080p,
        isDesktopOverride: false,
        tierOverride: HardwareGpuTier.tvLite,
      );
      final plan = engine.buildTvPipelinePlan(
        resolved,
        lowBitrate1080p,
        directSurfaceMode: false,
      );

      expect(resolved.casSharpness, 0);
      expect(resolved.debandEnabled, isFalse);
      expect(plan.enhancementActive, isFalse);
      expect(plan.properties['deband'], 'no');
      expect(plan.properties['deband-grain'], isNull);
      expect(plan.shaderFiles, isEmpty);
      expect(reason, contains('Salida directa'));
    });
  });

  group('TV enhancement auto-protection', () {
    final engine = VideoQualityEngine();

    test('falls back when frame drops accumulate during enhancement', () {
      const previous = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        containerFps: 25,
        droppedFrames: 2,
      );
      const current = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        containerFps: 25,
        droppedFrames: 7,
      );
      expect(
        engine.shouldFallbackFromTvEnhancement(
          previous: previous,
          current: current,
          enhancementActive: true,
        ),
        isTrue,
      );
      expect(
        engine.shouldFallbackFromTvEnhancement(
          previous: previous,
          current: current,
          enhancementActive: false,
        ),
        isFalse,
      );
    });

    test('falls back when playback fps collapses below target', () {
      const previous = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        containerFps: 25,
        droppedFrames: 0,
      );
      const current = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 16,
        containerFps: 25,
        droppedFrames: 0,
      );
      expect(
        engine.shouldFallbackFromTvEnhancement(
          previous: previous,
          current: current,
          enhancementActive: true,
        ),
        isTrue,
      );
    });

    test('keeps enhancement when stream stays healthy', () {
      const previous = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        containerFps: 25,
        droppedFrames: 1,
      );
      const current = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 24.8,
        containerFps: 25,
        droppedFrames: 1,
      );
      expect(
        engine.shouldFallbackFromTvEnhancement(
          previous: previous,
          current: current,
          enhancementActive: true,
        ),
        isFalse,
      );
    });
  });

  group('Stream diagnostics formatting', () {
    test('formats bitrate in kbps/Mbps and hwdec mode', () {
      expect(
        const StreamMetrics(videoBitrateKbps: 2500).bitrateBadge,
        '2.50 Mbps',
      );
      expect(
        const StreamMetrics(videoBitrateKbps: 850).bitrateBadge,
        '850 kbps',
      );
      expect(const StreamMetrics().bitrateBadge, '');
      expect(
        const StreamMetrics(hwdecCurrent: 'mediacodec-copy').hwdecBadge,
        'mediacodec-copy',
      );
      expect(const StreamMetrics(hwdecCurrent: 'no').hwdecBadge, 'SW');
      expect(const StreamMetrics().hwdecBadge, '');
    });

    test('builds full diagnostics line from real StreamMetrics', () {
      const metrics = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        containerFps: 25,
        videoCodec: 'h264',
        pixelFormat: 'yuv420p',
        videoBitrateKbps: 2500,
        hwdecCurrent: 'mediacodec-copy',
        activeEnhancementMode: 'Nitidez TV',
      );

      final line = metrics.diagnosticsLine;
      expect(line, contains('1080p'));
      expect(line, contains('25fps'));
      expect(line, contains('H.264'));
      expect(line, contains('2.50 Mbps'));
      expect(line, contains('hwdec mediacodec-copy'));
      expect(line, contains('Nitidez TV'));
    });

    testWidgets('StreamQualityDiagnostics renders diagnostics text', (
      tester,
    ) async {
      const metrics = StreamMetrics(
        width: 1920,
        height: 1080,
        fps: 25,
        containerFps: 25,
        videoCodec: 'hevc',
        videoBitrateKbps: 1800,
        hwdecCurrent: 'mediacodec',
        activeEnhancementMode: 'Nitidez TV',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: StreamQualityDiagnostics(metrics: metrics)),
        ),
      );

      expect(find.textContaining('1080p'), findsOneWidget);
      expect(find.textContaining('1.80 Mbps'), findsOneWidget);
      expect(find.textContaining('HEVC'), findsOneWidget);
      expect(find.textContaining('Nitidez TV'), findsOneWidget);
    });
  });

  group('Default quality preset persistence', () {
    test('missing or unknown stored value falls back to Auto Inteligente', () {
      expect(videoQualityPresetFromStored(null), VideoQualityPreset.auto);
      expect(videoQualityPresetFromStored(''), VideoQualityPreset.auto);
      expect(videoQualityPresetFromStored('bogus'), VideoQualityPreset.auto);
    });

    test('restores explicit stored user choice without overwriting it', () {
      expect(
        videoQualityPresetFromStored(VideoQualityPreset.tvEnhance.name),
        VideoQualityPreset.tvEnhance,
      );
      expect(
        videoQualityPresetFromStored(VideoQualityPreset.original.name),
        VideoQualityPreset.original,
      );
    });
  });

  group('Controller TV quality mode', () {
    testWidgets('defaults to Auto, updates profile/toast and persists choice', (
      tester,
    ) async {
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      final container = ProviderContainer(
        overrides: [
          kromaControllerProvider.overrideWith(() => _TestController(player)),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(kromaControllerProvider.notifier);

      expect(
        ctrl.state.activeQualityProfile.preset,
        VideoQualityPreset.auto,
      );

      await ctrl.setBackgroundQualityMode(VideoQualityPreset.tvEnhance);

      expect(
        ctrl.state.activeQualityProfile.preset,
        VideoQualityPreset.tvEnhance,
      );
      expect(ctrl.state.statusToast, contains('Nitidez TV'));
      await ctrl.setBackgroundQualityMode(VideoQualityPreset.original);
      expect(
        ctrl.state.activeQualityProfile.preset,
        VideoQualityPreset.original,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('kroma_video_quality_preset'),
        VideoQualityPreset.original.name,
      );
    });

    test(
      'configurePlayerBaseline on Android uses crisp bicubic/mitchell/ordered/hable baseline without profile=fast or vd-lavc-fast',
      () async {
        final engine = VideoQualityEngine();
        final fake = _FakePlatformPlayer();
        final player = Player(platformPlayer: fake);
        addTearDown(player.dispose);

        final props = <String, String>{};
        await engine.configurePlayerBaseline(
          player,
          isDesktopOverride: false,
          propertySetterOverride: (k, v) async => props[k] = v,
        );

        expect(props['hwdec-codecs'], 'all');
        expect(props['audio-buffer'], '0.4');
        expect(props['demuxer-readahead-secs'], '12');
        expect(props['cache-secs'], '12');
        expect(props['cache-pause-initial'], 'yes');
        expect(props['cache-pause-wait'], '1.0');
        expect(props['opengl-pbo'], 'yes');
        expect(props['vd-lavc-dr'], 'yes');
        expect(props['hr-seek-framedrop'], 'yes');
        expect(props['video-latency-hacks'], 'no');
        expect(props['vd-lavc-threads'], '0');
        expect(props.containsKey('vd-lavc-skiploopfilter'), isFalse);
        expect(props.containsKey('profile'), isFalse);
        expect(props.containsKey('vd-lavc-fast'), isFalse);

        // Balanced Android TV vo=gpu image quality baseline without shaders.
        expect(props['scale'], 'bicubic');
        expect(props['cscale'], 'bilinear');
        expect(props['dscale'], 'mitchell');
        expect(props['correct-downscaling'], 'yes');
        expect(props['linear-downscaling'], 'no');
        expect(props['sigmoid-upscaling'], 'no');
        expect(props['dither-depth'], 'auto');
        expect(props['dither'], 'ordered');
        expect(props['deband'], 'no');
        expect(props['deinterlace'], 'auto');
        expect(props['interpolation'], 'no');
        expect(props['video-sync'], 'audio');
        expect(props['tone-mapping'], 'hable');
        expect(props['hdr-compute-peak'], 'no');
        expect(props['glsl-shaders'], '');
        expect(props['framedrop'], 'vo');
        expect(props['demuxer-max-bytes'], '24MiB');
        expect(props['demuxer-max-back-bytes'], '6MiB');
        expect(props['alang'], 'es-ES,es-es,spa-es,castellano,es,spa');
      },
    );

    test(
      'Auto TV activates CAS 22% + Deband on <=30fps low bitrate and auto-falls back to Original on dropped frames',
      () async {
        final supportDir =
            await Directory.systemTemp.createTemp('kroma_auto_tv_fallback_');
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
        addTearDown(() async {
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

        final fake = _FakePlatformPlayer();
        final player = Player(platformPlayer: fake);
        final container = ProviderContainer(
          overrides: [
            kromaControllerProvider.overrideWith(() => _TestController(player)),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        ctrl.debugIsDesktopOverride = false;

        final writes = <(String, String)>[];
        ctrl.debugQualityPropertySetter = (k, v) async => writes.add((k, v));

        var currentMetrics = const StreamMetrics(
          width: 1920,
          height: 1080,
          fps: 25,
          containerFps: 25,
          videoCodec: 'h264',
          videoBitrateKbps: 2000,
          droppedFrames: 0,
        );
        ctrl.debugPollMetricsOverride = () async => currentMetrics;

        const sampleChannel = Channel(
          id: 88,
          playlistId: 1,
          channelNumber: 2,
          name: 'Canal SD/Bajo Bitrate',
          normalizedName: 'canalsdbajobitrate',
          streamUrl: 'https://iptv.example.com/live/88.ts',
          groupName: 'TDT',
        );

        ctrl.state = ctrl.state.copyWith(
          playingChannel: sampleChannel,
          isPlaying: true,
          isGuideOpen: false,
          activeQualityProfile: VideoQualityProfile.fromPreset(
            VideoQualityPreset.auto,
          ),
          streamMetrics: const StreamMetrics(),
        );

        // Initial 2.5s probe activates lightweight CAS 22% + Deband (without deblock shader).
        await ctrl.pollMetricsForTesting(fromInitialProbe: true);
        final shadersApplied = writes
            .where((e) => e.$1 == 'glsl-shaders')
            .map((e) => e.$2)
            .toList();
        expect(shadersApplied, isNotEmpty);
        expect(shadersApplied.last, contains('CAS-scaled-live.glsl'));
        expect(shadersApplied.last, isNot(contains('iptv_deblock_lite.glsl')));
        expect(
          writes.any((e) => e.$1 == 'deband' && e.$2 == 'yes'),
          isTrue,
        );

        // Dropping >=3 frames triggers automatic fallback to Original (safe bicubic baseline).
        writes.clear();
        currentMetrics = currentMetrics.copyWith(droppedFrames: 5);
        await ctrl.pollMetricsForTesting();

        expect(
          writes.any((e) => e.$1 == 'glsl-shaders' && e.$2 == ''),
          isTrue,
        );
        expect(
          writes.any((e) => e.$1 == 'deband' && e.$2 == 'no'),
          isTrue,
        );

        // Subsequent polls in the same stream epoch must NOT re-enable shaders.
        writes.clear();
        currentMetrics = currentMetrics.copyWith(droppedFrames: 5);
        await ctrl.pollMetricsForTesting(fromInitialProbe: true);
        expect(writes, isEmpty);
      },
    );

    test(
      'Android fullscreen safe mode skips periodic FFI metrics polling once streamMetrics has video',
      () async {
        final fake = _FakePlatformPlayer();
        final player = Player(platformPlayer: fake);
        final container = ProviderContainer(
          overrides: [
            kromaControllerProvider.overrideWith(() => _TestController(player)),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(kromaControllerProvider.notifier);
        ctrl.debugIsDesktopOverride = false;
        var pollCalls = 0;
        ctrl.debugPollMetricsOverride = () async {
          pollCalls++;
          return const StreamMetrics(
            width: 1920,
            height: 1080,
            fps: 50,
            containerFps: 50,
            videoCodec: 'h264',
            videoBitrateKbps: 5500,
            hwdecCurrent: 'mediacodec-copy',
          );
        };

        const sampleChannel = Channel(
          id: 77,
          playlistId: 1,
          channelNumber: 1,
          name: 'La 1 HD',
          normalizedName: 'la1hd',
          streamUrl: 'https://iptv.example.com/live/77.ts',
          groupName: 'TDT',
        );

        // Simulate active fullscreen playback before initial probe completes.
        ctrl.state = ctrl.state.copyWith(
          playingChannel: sampleChannel,
          isPlaying: true,
          isGuideOpen: false,
          streamMetrics: const StreamMetrics(),
        );

        // Initial stabilized probe populates streamMetrics once.
        await ctrl.pollMetricsForTesting(fromInitialProbe: true);
        expect(pollCalls, 1);
        expect(ctrl.state.streamMetrics.hasVideo, isTrue);
        expect(ctrl.state.streamMetrics.width, 1920);

        // Subsequent periodic ticks during clean fullscreen playback do 0 FFI calls and 0 state mutations.
        var stateMutations = 0;
        final sub = container.listen<StreamMetrics>(
          kromaControllerProvider.select((s) => s.streamMetrics),
          (_, _) => stateMutations++,
        );
        addTearDown(sub.close);

        await ctrl.pollMetricsForTesting();
        await ctrl.pollMetricsForTesting();
        await ctrl.pollMetricsForTesting();

        expect(pollCalls, 1);
        expect(stateMutations, 0);
      },
    );
  });
}
