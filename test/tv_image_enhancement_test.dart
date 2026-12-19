import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kroma_tv/core/utils/platform_capabilities.dart';
import 'package:kroma_tv/data/models/stream_metrics.dart';
import 'package:kroma_tv/data/models/video_quality_profile.dart';
import 'package:kroma_tv/features/player_screen/widgets/stream_quality_diagnostics.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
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
      'Auto TV enables light enhancement only for low bitrate/SD/interlaced',
      () {
        final (autoLow, reasonLow) = engine.resolveAdaptiveProfile(
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          lowBitrate1080p,
          isDesktopOverride: false,
          tierOverride: HardwareGpuTier.tvLite,
        );
        expect(autoLow.casSharpness, greaterThan(0));
        expect(autoLow.debandEnabled, isTrue);
        expect(autoLow.deblockLevel, DeblockLevel.lite);
        expect(reasonLow, contains('bitrate bajo'));

        const healthy = StreamMetrics(
          width: 1920,
          height: 1080,
          fps: 25,
          containerFps: 25,
          videoBitrateKbps: 6000,
        );
        final (autoHealthy, _) = engine.resolveAdaptiveProfile(
          VideoQualityProfile.fromPreset(VideoQualityPreset.auto),
          healthy,
          isDesktopOverride: false,
          tierOverride: HardwareGpuTier.tvLite,
        );
        expect(autoHealthy.casSharpness, 0);
        expect(autoHealthy.debandEnabled, isFalse);
        expect(autoHealthy.deinterlaceMode, DeinterlaceMode.off);
      },
    );

    test('Auto TV keeps >30fps streams on safe original output on any TV tier',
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

        expect(resolved.casSharpness, 0);
        expect(resolved.deblockLevel, DeblockLevel.off);
        expect(resolved.debandEnabled, isFalse);
        expect(resolved.deinterlaceMode, DeinterlaceMode.off);
        expect(reason, contains('>30fps'));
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
  });
}
