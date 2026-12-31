import 'package:media_kit/media_kit.dart';

import '../core/utils/platform_capabilities.dart';
import '../data/models/stream_metrics.dart';
import '../data/models/video_quality_profile.dart';
import 'shader_manager.dart';
import '../core/utils/app_log.dart';

class AppliedPipelineReport {
  final List<String> activeShaderNames;
  final String autoDecisionSummary;
  final VideoQualityProfile resolvedProfile;
  final String activeEnhancementMode;
  final bool tvEnhancementActive;

  const AppliedPipelineReport({
    required this.activeShaderNames,
    required this.autoDecisionSummary,
    required this.resolvedProfile,
    this.activeEnhancementMode = '',
    this.tvEnhancementActive = false,
  });
}

class TvPipelinePlan {
  final Map<String, String> properties;
  final List<String> shaderFiles;
  final List<String> shaderLabels;
  final double? casSharpness;
  final String activeModeLabel;
  final bool enhancementActive;

  const TvPipelinePlan({
    required this.properties,
    required this.shaderFiles,
    required this.shaderLabels,
    required this.casSharpness,
    required this.activeModeLabel,
    required this.enhancementActive,
  });
}

/// Core stream-aware GPU video quality enhancement engine backed by libmpv.
class VideoQualityEngine {
  final ShaderManager _shaders;
  final Expando<Map<String, String>> _appliedPropertiesByPlayer =
      Expando<Map<String, String>>('kroma_video_quality_applied_props');

  VideoQualityEngine({ShaderManager? shaders})
      : _shaders = shaders ?? ShaderManager.instance;

  /// Clears cached libmpv property values for [player] so subsequent
  /// configuration/profile calls re-apply every property.
  void resetAppliedProperties(Player player) {
    _appliedPropertiesByPlayer[player]?.clear();
  }

  Map<String, String> _appliedPropsFor(Player player) {
    var map = _appliedPropertiesByPlayer[player];
    if (map == null) {
      map = <String, String>{};
      _appliedPropertiesByPlayer[player] = map;
    }
    return map;
  }

  Future<void> _setPropertyIfChanged(
    Player player,
    String key,
    String value, {
    Future<void> Function(String key, String value)? propertySetterOverride,
  }) async {
    final applied = _appliedPropsFor(player);
    if (applied[key] == value) return;
    if (propertySetterOverride != null) {
      await propertySetterOverride(key, value);
      applied[key] = value;
      return;
    }
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final ok = await _safeSet(platform, key, value);
    if (ok) {
      applied[key] = value;
    }
  }

  /// One-time high-quality baseline tuning applied when the libmpv Player boots.
  Future<void> configurePlayerBaseline(
    Player player, {
    bool? isDesktopOverride,
    Future<void> Function(String key, String value)? propertySetterOverride,
  }) async {
    final platform = player.platform;
    if (propertySetterOverride == null && platform is! NativePlayer) return;
    final isDesktop = isDesktopOverride ?? PlatformCapabilities.isDesktop;

    Future<void> setProp(String key, String value) => _setPropertyIfChanged(
          player,
          key,
          value,
          propertySetterOverride: propertySetterOverride,
        );

    if (isDesktop && propertySetterOverride == null) {
      await _shaders.ensureInitialized();
    }

    // Hardware decoding with copy-back ensures full GLSL shader & filter compatibility on ANGLE/GLES3
    await setProp('hwdec', PlatformCapabilities.hwdecValue);

    // High-precision built-in scalers on desktop; pure zero-copy hardware fast path on Android TV / Fire TV
    if (isDesktop) {
      await setProp('scale', 'ewa_lanczossharp');
      await setProp('cscale', 'ewa_lanczos');
      await setProp('dscale', 'mitchell');
      await setProp('correct-downscaling', 'yes');
      await setProp('linear-downscaling', 'yes');
      await setProp('sigmoid-upscaling', 'yes');
      await setProp('dither-depth', 'auto');
      await setProp('dither', 'fruit');
      // HDR perceptual tone-mapping defaults
      await setProp('hdr-compute-peak', 'yes');
      await setProp('gamut-mapping-mode', 'perceptual');
    } else {
      await setProp('hwdec-codecs', 'all');
      await setProp('scale', 'bicubic');
      await setProp('cscale', 'bilinear');
      await setProp('dscale', 'mitchell');
      await setProp('correct-downscaling', 'yes');
      await setProp('linear-downscaling', 'no');
      await setProp('sigmoid-upscaling', 'no');
      await setProp('dither-depth', 'auto');
      await setProp('dither', 'ordered');
      await setProp('deband', 'no');
      await setProp('deinterlace', 'auto');
      await setProp('interpolation', 'no');
      await setProp('video-sync', 'audio');
      await setProp('tone-mapping', 'hable');
      await setProp('hdr-compute-peak', 'no');
      await setProp('glsl-shaders', '');
      await setProp('framedrop', 'vo');
      await setProp('opengl-pbo', 'yes');
      await setProp('vd-lavc-dr', 'yes');
      await setProp('hr-seek-framedrop', 'yes');
      await setProp('video-latency-hacks', 'no');
      await setProp('vd-lavc-threads', '0');
      await setProp('audio-buffer', '0.4');
      await setProp('demuxer-readahead-secs', '12');
      await setProp('cache-secs', '12');
      await setProp('cache-pause-initial', 'yes');
      await setProp('cache-pause-wait', '1.0');
    }

    // IPTV live-stream fast zapping & automatic network recovery
    // Keep cache lean on 1 GB RAM Fire TV Sticks so we never hit OOM
    await setProp('cache', 'yes');
    await setProp(
      'demuxer-max-bytes',
      isDesktop ? '48MiB' : '24MiB',
    );
    await setProp(
      'demuxer-max-back-bytes',
      isDesktop ? '16MiB' : '6MiB',
    );
    await setProp('network-timeout', '15');
    await setProp(
      'stream-lavf-o',
      'reconnect=1,reconnect_streamed=1,reconnect_delay_max=4',
    );
    await setProp('audio-normalize-downmix', 'yes');
    await setProp('alang', 'es-ES,es-es,spa-es,castellano,es,spa');
    await setProp('sid', 'no');
    await setProp('sub-auto', 'no');
    await setProp('subs-fallback', 'no');
    await setProp('keep-open', 'no');
  }

  /// Resolves auto-adaptive decisions based on real-time stream telemetry and host GPU tier.
  (VideoQualityProfile, String) resolveAdaptiveProfile(
    VideoQualityProfile requested,
    StreamMetrics metrics, {
    HardwareGpuTier? tierOverride,
    bool? isDesktopOverride,
    bool? directSurfaceOverride,
  }) {
    final tier = tierOverride ?? PlatformCapabilities.defaultGpuTier;
    final isDesktop = isDesktopOverride ?? PlatformCapabilities.isDesktop;
    final directSurface = directSurfaceOverride ??
        (PlatformCapabilities.isAndroid &&
            PlatformCapabilities.androidDirectSurfaceMode);

    if (requested.preset == VideoQualityPreset.original) {
      return _safeChromaProfile(
        requested,
        'Salida directa sin shaders ni filtros',
        metrics,
      );
    }

    if (!isDesktop) {
      return _resolveTvProfile(
        requested,
        metrics,
        directSurface: directSurface,
      );
    }

    if (tier == HardwareGpuTier.tvLite &&
        requested.preset == VideoQualityPreset.auto) {
      return _safeChromaProfile(
        _clampForHardwareTier(requested, tier),
        'Hardware directo Fire TV / Android (zero-copy 50/60fps)',
        metrics,
      );
    }

    if (requested.preset != VideoQualityPreset.auto) {
      final adjusted = _clampForHardwareTier(requested, tier);
      return _safeChromaProfile(
        adjusted,
        'Preset manual: ${requested.preset.label}',
        metrics,
      );
    }

    // ---- AUTO INTELLIGENT STREAM-AWARE ENGINE ----
    if (!metrics.hasVideo) {
      final base = _clampForHardwareTier(requested, tier);
      return _safeChromaProfile(
        base,
        'Auto listo — esperando metadatos del canal...',
        metrics,
      );
    }

    // 1. Native 4K UHD stream: skip 2x luma neural upscale, focus on chroma, downscaler & HDR
    if (metrics.is4k) {
      final p = requested.copyWith(
        deblockLevel: metrics.isLowBitrate ? DeblockLevel.lite : DeblockLevel.off,
        lumaUpscaler: LumaUpscaler.none,
        chromaUpscaler: tier == HardwareGpuTier.desktopHigh
            ? ChromaUpscaler.cflFull
            : ChromaUpscaler.cflLite,
        ssimSuperRes: false,
        ssimDownscaler: tier == HardwareGpuTier.desktopHigh,
        casSharpness: 0.28,
        adaptiveSharpen: false,
        debandEnabled: true,
        debandStrength: 0.45,
        deinterlaceMode: DeinterlaceMode.auto,
        antiJudderInterpolation:
            tier == HardwareGpuTier.desktopHigh && metrics.fps < 55,
        hdrToneMapping: metrics.isHdr
            ? HdrToneMapping.bt2446a
            : HdrToneMapping.spline,
      );
      final reason = metrics.isHdr
          ? 'Auto 4K HDR → CfL Chroma + SSimDownscaler + HDR BT.2446a'
          : 'Auto 4K UHD → CfL Chroma + SSimDownscaler + CAS sutil';
      return _safeChromaProfile(_clampForHardwareTier(p, tier), reason, metrics);
    }

    // 2. Heavily compressed SD (480p/576p) stream: strong pre-upscale cleanup BEFORE neural upscale
    if (metrics.isSd) {
      final p = requested.copyWith(
        deblockLevel: DeblockLevel.strong,
        lumaUpscaler: tier == HardwareGpuTier.desktopHigh
            ? LumaUpscaler.fsrcnnx8
            : LumaUpscaler.none,
        chromaUpscaler: ChromaUpscaler.cflLite,
        ssimSuperRes: tier == HardwareGpuTier.desktopHigh,
        ssimDownscaler: false,
        casSharpness: 0.44,
        adaptiveSharpen: false,
        debandEnabled: true,
        debandStrength: 0.72,
        deinterlaceMode:
            metrics.isInterlaced ? DeinterlaceMode.force : DeinterlaceMode.auto,
        antiJudderInterpolation: tier == HardwareGpuTier.desktopHigh,
      );
      return _safeChromaProfile(
        _clampForHardwareTier(p, tier),
        'Auto SD (${metrics.resolutionBadge}) → Limpieza fuerte + FSRCNNX + CfL + Deband',
        metrics,
      );
    }

    // 3. Interlaced broadcast or 50/60fps Sports feed: keep frame time crisp & silky motion
    if (metrics.isInterlaced || metrics.fps >= 48 || metrics.containerFps >= 48) {
      final p = requested.copyWith(
        deblockLevel: metrics.isLowBitrate ? DeblockLevel.lite : DeblockLevel.off,
        lumaUpscaler: tier == HardwareGpuTier.desktopHigh
            ? LumaUpscaler.fsrcnnx8
            : LumaUpscaler.none,
        chromaUpscaler: ChromaUpscaler.cflLite,
        ssimSuperRes: tier == HardwareGpuTier.desktopHigh,
        ssimDownscaler: tier == HardwareGpuTier.desktopHigh,
        casSharpness: 0.48,
        adaptiveSharpen: false,
        debandEnabled: true,
        debandStrength: 0.45,
        deinterlaceMode: DeinterlaceMode.force,
        antiJudderInterpolation: tier == HardwareGpuTier.desktopHigh,
        vibrance: 0.18,
      );
      return _safeChromaProfile(
        _clampForHardwareTier(p, tier),
        'Auto Deportes/50fps (${metrics.resolutionBadge}) → Desentrelazado 50p + FSRCNNX-8 + Anti-Judder',
        metrics,
      );
    }

    // 4. Standard HD 720p / Full HD 1080p (25/30fps): highest neural fidelity!
    final p = requested.copyWith(
      deblockLevel:
          (metrics.isHd720 || metrics.isLowBitrate) ? DeblockLevel.lite : DeblockLevel.off,
      lumaUpscaler: tier == HardwareGpuTier.desktopHigh
          ? (metrics.isHd720 ? LumaUpscaler.fsrcnnx16 : LumaUpscaler.fsrcnnx8)
          : LumaUpscaler.none,
      chromaUpscaler: tier == HardwareGpuTier.desktopHigh
          ? ChromaUpscaler.cflFull
          : ChromaUpscaler.cflLite,
      ssimSuperRes: tier == HardwareGpuTier.desktopHigh,
      ssimDownscaler: tier == HardwareGpuTier.desktopHigh,
      casSharpness: metrics.isHd720 ? 0.46 : 0.36,
      adaptiveSharpen: false,
      debandEnabled: true,
      debandStrength: metrics.isLowBitrate ? 0.65 : 0.50,
      deinterlaceMode: DeinterlaceMode.auto,
      antiJudderInterpolation: tier == HardwareGpuTier.desktopHigh,
    );
    return _safeChromaProfile(
      _clampForHardwareTier(p, tier),
      'Auto ${metrics.resolutionBadge} → ${p.lumaUpscaler == LumaUpscaler.fsrcnnx16 ? "FSRCNNX-16" : "FSRCNNX-8"} + CfL + SSim + CAS',
      metrics,
    );
  }

  (VideoQualityProfile, String) _resolveTvProfile(
    VideoQualityProfile requested,
    StreamMetrics metrics, {
    required bool directSurface,
  }) {
    if (directSurface) {
      return (
        VideoQualityProfile.fromPreset(VideoQualityPreset.original),
        'MediaCodec Directo (Ultra Fluido) — sin shaders GLSL',
      );
    }

    if (requested.preset == VideoQualityPreset.tvEnhance) {
      final p = _buildTvEnhanceProfile(
        VideoQualityPreset.tvEnhance,
        metrics,
        sharpness: 0.24,
        deblock: true,
      );
      return _safeChromaProfile(
        p,
        'Nitidez TV → CAS 24% + Deblock lite + Deband + '
            '${metrics.isInterlaced ? "desentrelazado" : "bicubic"}',
        metrics,
      );
    }

    if (requested.preset == VideoQualityPreset.lite) {
      final p = _buildTvEnhanceProfile(
        VideoQualityPreset.lite,
        metrics,
        sharpness: 0.18,
        deblock: false,
        debandStrength: 0.20,
      );
      return _safeChromaProfile(
        p,
        'Ligero TV → CAS 18% + Deband + bicubic',
        metrics,
      );
    }

    if (requested.preset == VideoQualityPreset.auto) {
      if (!metrics.hasVideo) {
        return (
          VideoQualityProfile.fromPreset(VideoQualityPreset.original),
          'Auto TV listo — hardware limpio (bicubic)',
        );
      }
      final effectiveFps = metrics.fps > 1 ? metrics.fps : metrics.containerFps;
      if (effectiveFps > 30) {
        return (
          VideoQualityProfile.fromPreset(VideoQualityPreset.original),
          'Auto TV: >30fps prioriza fluidez (bicubic sin shaders)',
        );
      }
      final wantsEnhance =
          metrics.isLowBitrate || metrics.isSd || metrics.isInterlaced;
      if (!wantsEnhance) {
        return (
          VideoQualityProfile.fromPreset(VideoQualityPreset.original),
          'Auto TV: señal limpia → bicubic sin shaders',
        );
      }
      final p = _buildTvEnhanceProfile(
        VideoQualityPreset.auto,
        metrics,
        sharpness: 0.22,
        deblock: false,
        debandStrength: 0.22,
      );
      return _safeChromaProfile(
        p,
        'Auto TV → CAS 22% + Deband + '
            '${metrics.isInterlaced ? "desentrelazado" : "bicubic"}',
        metrics,
      );
    }

    // Otros presets manuales (deportes, cine, ultra) se ejecutan en TV con
    // una cadena ligera para no saturar GPUs de Android TV / Fire TV.
    final p = _buildTvSafeFromProfile(requested, metrics);
    return _safeChromaProfile(
      p,
      'Preset TV (${requested.preset.label}) → cadena ligera',
      metrics,
    );
  }

  VideoQualityProfile _buildTvEnhanceProfile(
    VideoQualityPreset preset,
    StreamMetrics metrics, {
    required double sharpness,
    required bool deblock,
    double debandStrength = 0.25,
  }) {
    return VideoQualityProfile(
      preset: preset,
      deblockLevel: deblock ? DeblockLevel.lite : DeblockLevel.off,
      lumaUpscaler: LumaUpscaler.none,
      chromaUpscaler: ChromaUpscaler.native,
      ssimSuperRes: false,
      ssimDownscaler: false,
      casSharpness: sharpness,
      adaptiveSharpen: false,
      debandEnabled: true,
      debandStrength: debandStrength,
      deinterlaceMode:
          metrics.isInterlaced ? DeinterlaceMode.force : DeinterlaceMode.auto,
      antiJudderInterpolation: false,
      hdrToneMapping: HdrToneMapping.off,
      vibrance: 0.0,
      contrastCurve: 0.0,
      blackFloor: 0.0,
    );
  }

  VideoQualityProfile _buildTvSafeFromProfile(
    VideoQualityProfile requested,
    StreamMetrics metrics,
  ) {
    return _buildTvEnhanceProfile(
      requested.preset,
      metrics,
      sharpness: requested.casSharpness <= 0.02
          ? 0.24
          : requested.casSharpness.clamp(0.12, 0.30),
      deblock: requested.deblockLevel != DeblockLevel.off,
      debandStrength: requested.debandEnabled
          ? requested.debandStrength.clamp(0.20, 0.50)
          : 0.0,
    ).copyWith(debandEnabled: requested.debandEnabled);
  }

  /// Builds the hardware-safe Android TV / Google TV pipeline plan.
  /// Pure decision helper so the TV path can be unit-tested without libmpv.
  TvPipelinePlan buildTvPipelinePlan(
    VideoQualityProfile resolved,
    StreamMetrics metrics, {
    required bool directSurfaceMode,
  }) {
    if (directSurfaceMode) {
      return _safeTvPlan(
        'MediaCodec Directo (Ultra Fluido)',
        directSurfaceMode: true,
      );
    }

    final enhancementActive = resolved.casSharpness > 0.02 ||
        resolved.deblockLevel != DeblockLevel.off ||
        resolved.debandEnabled ||
        resolved.deinterlaceMode != DeinterlaceMode.off;
    if (!enhancementActive) {
      return _safeTvPlan('Original (seguro)', directSurfaceMode: false);
    }

    final sharpness = resolved.casSharpness.clamp(0.0, 0.45);
    final properties = <String, String>{
      'scale': 'bicubic',
      'cscale': 'bilinear',
      'dscale': 'mitchell',
      'correct-downscaling': 'yes',
      'linear-downscaling': 'no',
      'sigmoid-upscaling': 'no',
      'dither-depth': 'auto',
      'dither': 'ordered',
      'interpolation': 'no',
      'video-sync': 'audio',
      'tone-mapping': 'hable',
      'hdr-compute-peak': 'no',
      'framedrop': 'vo',
      'deinterlace': switch (resolved.deinterlaceMode) {
        DeinterlaceMode.force => 'yes',
        DeinterlaceMode.auto => 'auto',
        DeinterlaceMode.off => 'no',
      },
    };

    final shaderFiles = <String>[];
    final shaderLabels = <String>[];
    if (resolved.deblockLevel != DeblockLevel.off) {
      shaderFiles.add('iptv_deblock_lite.glsl');
      shaderLabels.add('Deblock Lite');
    }
    if (sharpness > 0.02) {
      shaderFiles.add('CAS_LIVE');
      shaderLabels.add('AMD CAS ${(sharpness * 100).round()}%');
    }

    if (resolved.debandEnabled && resolved.debandStrength > 0.01) {
      final s = resolved.debandStrength.clamp(0.0, 1.0);
      properties['deband'] = 'yes';
      properties['deband-iterations'] = '1';
      properties['deband-threshold'] = '${(24 + s * 24).round()}';
      properties['deband-range'] = '${(12 + s * 8).round()}';
      properties['deband-grain'] = '0';
      shaderLabels.add('Deband');
    } else {
      properties['deband'] = 'no';
    }

    return TvPipelinePlan(
      properties: properties,
      shaderFiles: shaderFiles,
      shaderLabels: shaderLabels,
      casSharpness: sharpness > 0.02 ? sharpness : null,
      activeModeLabel: 'Nitidez TV',
      enhancementActive: true,
    );
  }

  TvPipelinePlan _safeTvPlan(
    String modeLabel, {
    required bool directSurfaceMode,
  }) {
    if (directSurfaceMode) {
      return TvPipelinePlan(
        properties: const {
          'glsl-shaders': '',
          'deband': 'no',
          'deinterlace': 'no',
          'interpolation': 'no',
          'video-sync': 'audio',
          'scale': 'bilinear',
          'cscale': 'bilinear',
          'dscale': 'bilinear',
          'dither': 'no',
          'tone-mapping': 'clip',
          'hdr-compute-peak': 'no',
          'framedrop': 'vo',
        },
        shaderFiles: const [],
        shaderLabels: const [],
        casSharpness: null,
        activeModeLabel: modeLabel,
        enhancementActive: false,
      );
    }

    return TvPipelinePlan(
      properties: const {
        'glsl-shaders': '',
        'deband': 'no',
        'deinterlace': 'auto',
        'interpolation': 'no',
        'video-sync': 'audio',
        'scale': 'bicubic',
        'cscale': 'bilinear',
        'dscale': 'mitchell',
        'correct-downscaling': 'yes',
        'linear-downscaling': 'no',
        'sigmoid-upscaling': 'no',
        'dither-depth': 'auto',
        'dither': 'ordered',
        'tone-mapping': 'hable',
        'hdr-compute-peak': 'no',
        'framedrop': 'vo',
      },
      shaderFiles: const [],
      shaderLabels: const [],
      casSharpness: null,
      activeModeLabel: modeLabel,
      enhancementActive: false,
    );
  }

  /// True when an active TV enhancement starts dropping frames or collapses
  /// below a healthy playback rate and must fall back to the safe pipeline.
  bool shouldFallbackFromTvEnhancement({
    required StreamMetrics previous,
    required StreamMetrics current,
    required bool enhancementActive,
  }) {
    if (!enhancementActive || !current.hasVideo) return false;
    if (!previous.hasVideo) return false;
    final droppedDelta = current.droppedFrames - previous.droppedFrames;
    if (droppedDelta >= 3) return true;
    if (current.fps >= 1) {
      final targetFps = current.containerFps >= 24
          ? current.containerFps
          : (current.fps > 0 ? current.fps : 0);
      if (targetFps >= 24 && current.fps < targetFps * 0.75) return true;
      if (current.fps < 15) return true;
    }
    return false;
  }

  (VideoQualityProfile, String) _safeChromaProfile(
    VideoQualityProfile profile,
    String reason,
    StreamMetrics metrics,
  ) {
    if (profile.chromaUpscaler == ChromaUpscaler.native ||
        metrics.supports420ChromaUpscaling) {
      return (profile, reason);
    }
    return (
      profile.copyWith(chromaUpscaler: ChromaUpscaler.native),
      '$reason — CfL desactivado: formato no identificado como 4:2:0',
    );
  }

  VideoQualityProfile _clampForHardwareTier(
    VideoQualityProfile p,
    HardwareGpuTier tier,
  ) {
    if (tier == HardwareGpuTier.desktopHigh) return p;
    if (tier == HardwareGpuTier.tvBalanced) {
      return p.copyWith(
        lumaUpscaler: LumaUpscaler.none,
        chromaUpscaler: p.chromaUpscaler == ChromaUpscaler.native
            ? ChromaUpscaler.native
            : ChromaUpscaler.cflLite,
        ssimSuperRes: false,
        ssimDownscaler: false,
        adaptiveSharpen: false,
        antiJudderInterpolation: false,
      );
    }
    return p.copyWith(
      deblockLevel: DeblockLevel.off,
      lumaUpscaler: LumaUpscaler.none,
      chromaUpscaler: ChromaUpscaler.native,
      casSharpness: 0.0,
      debandEnabled: false,
      deinterlaceMode: DeinterlaceMode.off,
      ssimSuperRes: false,
      ssimDownscaler: false,
      adaptiveSharpen: false,
      antiJudderInterpolation: false,
      hdrToneMapping: HdrToneMapping.off,
      vibrance: 0.0,
      contrastCurve: 0.0,
      blackFloor: 0.0,
    );
  }

  /// Applies the full resolved video quality pipeline (mpv properties + ordered GLSL shader chain).
  Future<AppliedPipelineReport> applyProfile(
    Player player,
    VideoQualityProfile requestedProfile,
    StreamMetrics metrics, {
    bool? isDesktopOverride,
    bool? directSurfaceOverride,
    Future<void> Function(String key, String value)? propertySetterOverride,
  }) async {
    final platform = player.platform;
    if (propertySetterOverride == null && platform is! NativePlayer) {
      return AppliedPipelineReport(
        activeShaderNames: const [],
        autoDecisionSummary: 'Motor nativo no disponible',
        resolvedProfile: requestedProfile,
      );
    }

    Future<void> setProp(String key, String value) => _setPropertyIfChanged(
          player,
          key,
          value,
          propertySetterOverride: propertySetterOverride,
        );

    final isDesktop = isDesktopOverride ?? PlatformCapabilities.isDesktop;
    final directSurface = directSurfaceOverride ??
        (PlatformCapabilities.isAndroid &&
            PlatformCapabilities.androidDirectSurfaceMode);
    final (resolved, reason) = resolveAdaptiveProfile(
      requestedProfile,
      metrics,
      isDesktopOverride: isDesktop,
      directSurfaceOverride: directSurface,
    );

    if (!isDesktop) {
      final plan = buildTvPipelinePlan(
        resolved,
        metrics,
        directSurfaceMode: directSurface,
      );
      if (!plan.enhancementActive) {
        for (final entry in plan.properties.entries) {
          await setProp(entry.key, entry.value);
        }
        return AppliedPipelineReport(
          activeShaderNames: [plan.activeModeLabel],
          autoDecisionSummary: reason,
          resolvedProfile: resolved,
          activeEnhancementMode: plan.activeModeLabel,
          tvEnhancementActive: false,
        );
      }
      try {
        await _shaders.ensureInitialized();
        final shaderPaths = <String>[];
        for (final file in plan.shaderFiles) {
          if (file == 'CAS_LIVE') {
            shaderPaths.add(
              await _shaders.writeCasShader(plan.casSharpness ?? 0.24),
            );
          } else {
            shaderPaths.add(_shaders.shaderPath(file));
          }
        }
        for (final entry in plan.properties.entries) {
          await setProp(entry.key, entry.value);
        }
        await setProp('glsl-shaders', _shaders.joinForMpv(shaderPaths));
        return AppliedPipelineReport(
          activeShaderNames: plan.shaderLabels,
          autoDecisionSummary: reason,
          resolvedProfile: resolved,
          activeEnhancementMode: plan.activeModeLabel,
          tvEnhancementActive: true,
        );
      } catch (e, st) {
        AppLog.swallowed('lib/player/video_quality_engine.dart: swallowed error', e, st);
        final safe = _safeTvPlan(
          'Original (seguro)',
          directSurfaceMode: directSurface,
        );
        for (final entry in safe.properties.entries) {
          await setProp(entry.key, entry.value);
        }
        return AppliedPipelineReport(
          activeShaderNames: [safe.activeModeLabel],
          autoDecisionSummary: 'Fallback seguro: no se pudo preparar el shader TV',
          resolvedProfile: VideoQualityProfile.fromPreset(
            VideoQualityPreset.original,
          ),
          activeEnhancementMode: safe.activeModeLabel,
          tvEnhancementActive: false,
        );
      }
    }

    if (resolved.preset == VideoQualityPreset.original) {
      await setProp('glsl-shaders', '');
      await setProp('deband', 'no');
      await setProp('deinterlace', 'no');
      await setProp('interpolation', 'no');
      await setProp('video-sync', 'audio');
      await setProp('scale', 'ewa_lanczossharp');
      await setProp('cscale', 'ewa_lanczos');
      await setProp('dscale', 'mitchell');
      await setProp('dither', 'auto');
      await setProp('tone-mapping', 'clip');
      return AppliedPipelineReport(
        activeShaderNames: const ['Original (Sin Shaders)'],
        autoDecisionSummary: reason,
        resolvedProfile: resolved,
        activeEnhancementMode: 'Original (sin filtros)',
        tvEnhancementActive: false,
      );
    }

    // 1. Core scaler & anti-ringing settings
    if (isDesktop) {
      await setProp('scale', 'ewa_lanczossharp');
      await setProp('cscale', 'ewa_lanczos');
      await setProp('dscale', 'mitchell');
    }

    // 2. Real-time Debanding (removes ugly color gradients & dark compression steps)
    if (resolved.debandEnabled && resolved.debandStrength > 0.01) {
      final s = resolved.debandStrength.clamp(0.0, 1.0);
      final iterations = s > 0.65 ? 3 : (s > 0.30 ? 2 : 1);
      final threshold = (24 + s * 40).round(); // 24 .. 64
      final range = (12 + s * 10).round(); // 12 .. 22
      await setProp('deband', 'yes');
      await setProp('deband-iterations', '$iterations');
      await setProp('deband-threshold', '$threshold');
      await setProp('deband-range', '$range');
      await setProp('deband-grain', '0');
    } else {
      await setProp('deband', 'no');
    }

    // 3. Motion-adaptive Deinterlacing (turns 1080i/576i sports into true 50fps progressive)
    switch (resolved.deinterlaceMode) {
      case DeinterlaceMode.force:
        await setProp('deinterlace', 'yes');
      case DeinterlaceMode.auto:
        await setProp('deinterlace', 'auto');
      case DeinterlaceMode.off:
        await setProp('deinterlace', 'no');
    }

    // 4. Anti-Judder Temporal Interpolation (smooths 50fps European IPTV on 60Hz PC monitors)
    if (resolved.antiJudderInterpolation) {
      await setProp('video-sync', 'display-resample');
      await setProp('interpolation', 'yes');
      await setProp('tscale', 'oversample');
    } else {
      await setProp('interpolation', 'no');
      await setProp('video-sync', 'audio');
    }

    // 5. HDR -> SDR Tone-Mapping
    switch (resolved.hdrToneMapping) {
      case HdrToneMapping.bt2446a:
        await setProp('tone-mapping', 'bt.2446a');
      case HdrToneMapping.spline:
        await setProp('tone-mapping', 'spline');
      case HdrToneMapping.hable:
        await setProp('tone-mapping', 'hable');
      case HdrToneMapping.off:
        await setProp('tone-mapping', 'clip');
    }

    // 6. Ordered GLSL Shader Chain
    await _shaders.ensureInitialized();
    final shaderPaths = <String>[];
    final shaderLabels = <String>[];

    final abOn = resolved.abCompareEnabled;
    if (abOn) {
      shaderPaths.add(_shaders.shaderPath('iptv_ab_save.glsl'));
    }

    // Stage A: Pre-upscale compression cleanup (LUMA)
    if (resolved.deblockLevel == DeblockLevel.lite) {
      shaderPaths.add(_shaders.shaderPath('iptv_deblock_lite.glsl'));
      shaderLabels.add('Deblock Lite');
    } else if (resolved.deblockLevel == DeblockLevel.strong) {
      shaderPaths.add(_shaders.shaderPath('iptv_deblock_strong.glsl'));
      shaderLabels.add('Deblock Fuerte');
    }

    // Stage B: Neural 2x Luma Super-Resolution (LUMA)
    if (resolved.lumaUpscaler == LumaUpscaler.fsrcnnx8) {
      shaderPaths.add(_shaders.shaderPath('FSRCNNX_x2_8-0-4-1.glsl'));
      shaderLabels.add('FSRCNNX-8 2×');
    } else if (resolved.lumaUpscaler == LumaUpscaler.fsrcnnx16) {
      shaderPaths.add(_shaders.shaderPath('FSRCNNX_x2_16-0-4-1.glsl'));
      shaderLabels.add('FSRCNNX-16 2×');
    }

    // Stage C: Chroma-from-Luma / KrigBilateral 4:2:0 Upscaling (CHROMA)
    switch (resolved.chromaUpscaler) {
      case ChromaUpscaler.cflFull:
        shaderPaths.add(_shaders.shaderPath('CfL_Prediction.glsl'));
        shaderLabels.add('CfL Chroma');
      case ChromaUpscaler.cflLite:
        shaderPaths.add(_shaders.shaderPath('CfL_Prediction_Lite.glsl'));
        shaderLabels.add('CfL Lite');
      case ChromaUpscaler.krig:
        shaderPaths.add(_shaders.shaderPath('KrigBilateral.glsl'));
        shaderLabels.add('KrigBilateral');
      case ChromaUpscaler.native:
        break;
    }

    // Stage D: AMD FidelityFX Contrast Adaptive Sharpening (MAIN)
    if (resolved.casSharpness > 0.02) {
      final casPath = await _shaders.writeCasShader(resolved.casSharpness);
      shaderPaths.add(casPath);
      shaderLabels.add('AMD CAS ${(resolved.casSharpness * 100).round()}%');
    }

    // Stage E: Perceptual Structural-Similarity Scaling (POSTKERNEL)
    if (resolved.ssimSuperRes) {
      shaderPaths.add(_shaders.shaderPath('SSimSuperRes.glsl'));
      shaderLabels.add('SSimSuperRes');
    }
    if (resolved.ssimDownscaler) {
      shaderPaths.add(_shaders.shaderPath('SSimDownscaler.glsl'));
      shaderLabels.add('SSimDownscaler');
    }

    // Stage F: Optional Post-Resize Adaptive Sharpen (OUTPUT)
    if (resolved.adaptiveSharpen) {
      shaderPaths.add(_shaders.shaderPath('adaptive-sharpen.glsl'));
      shaderLabels.add('AdaptiveSharpen');
    }

    // Stage G: Skin-Safe Smart Vibrance, S-Curve & Black-Floor Recovery (OUTPUT)
    final hasColorGrade = resolved.vibrance.abs() > 0.005 ||
        resolved.contrastCurve.abs() > 0.005 ||
        resolved.blackFloor > 0.0005;
    if (hasColorGrade) {
      final cgPath = await _shaders.writeColorGradeShader(
        contrastS: resolved.contrastCurve,
        vibrance: resolved.vibrance,
        blackFloor: resolved.blackFloor,
      );
      shaderPaths.add(cgPath);
      shaderLabels.add('Color+Vibrance');
    }

    if (abOn) {
      final splitPath = await _shaders.writeAbSplitShader(resolved.abSplitPosition);
      shaderPaths.add(splitPath);
    }

    await setProp('glsl-shaders', _shaders.joinForMpv(shaderPaths));

    if (resolved.debandEnabled && resolved.debandStrength > 0.01) {
      shaderLabels.add('Deband');
    }
    if (resolved.antiJudderInterpolation) {
      shaderLabels.add('Anti-Judder');
    }

    return AppliedPipelineReport(
      activeShaderNames: shaderLabels,
      autoDecisionSummary: reason,
      resolvedProfile: resolved,
      activeEnhancementMode: 'Mejora GPU (${resolved.preset.label})',
      tvEnhancementActive: false,
    );
  }

  /// Reads real-time stream metadata directly from libmpv properties.
  Future<StreamMetrics> pollStreamMetrics(
    Player player, {
    required List<String> activeShaderNames,
    required String autoDecisionSummary,
    String activeEnhancementMode = '',
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return const StreamMetrics();

    final props = await Future.wait<String>([
      _safeGet(platform, 'video-params/w'),
      _safeGet(platform, 'video-params/h'),
      _safeGet(platform, 'estimated-vf-fps'),
      _safeGet(platform, 'container-fps'),
      _safeGet(platform, 'video-codec'),
      _safeGet(platform, 'audio-codec-name'),
      _safeGet(platform, 'video-params/pixelformat'),
      _safeGet(platform, 'video-frame-info/interlaced'),
      _safeGet(platform, 'video-params/sig-peak'),
      _safeGet(platform, 'video-params/primaries'),
      _safeGet(platform, 'video-bitrate'),
      _safeGet(platform, 'frame-drop-count'),
      _safeGet(platform, 'hwdec-current'),
    ]);

    final w = int.tryParse(props[0]) ?? 0;
    final h = int.tryParse(props[1]) ?? 0;
    final estFps = double.tryParse(props[2]) ?? 0;
    final contFps = double.tryParse(props[3]) ?? 0;
    final vCodec = props[4];
    final aCodec = props[5];
    final pixFmt = props[6];
    final interlacedRaw = props[7];
    final sigPeak = double.tryParse(props[8]) ?? 1.0;
    final primaries = props[9].toLowerCase();
    final bitrateRaw = double.tryParse(props[10]) ?? 0;
    final dropped = int.tryParse(props[11]) ?? 0;
    final hwdecCurr = props[12];

    return StreamMetrics(
      width: w,
      height: h,
      fps: estFps,
      containerFps: contFps,
      videoCodec: vCodec,
      audioCodec: aCodec,
      pixelFormat: pixFmt,
      isInterlaced: interlacedRaw == 'yes' || interlacedRaw == 'true',
      isHdr: sigPeak > 1.2 || primaries.contains('2020'),
      videoBitrateKbps: (bitrateRaw / 1000).round(),
      droppedFrames: dropped,
      hwdecCurrent: hwdecCurr,
      activeShaderNames: activeShaderNames,
      autoDecisionSummary: autoDecisionSummary,
      activeEnhancementMode: activeEnhancementMode,
    );
  }

  Future<bool> _safeSet(NativePlayer p, String key, String value) async {
    try {
      await p.setProperty(key, value);
      return true;
    } catch (e) {
      // Expected: individual libmpv properties vary across builds/devices.
      AppLog.debug(
        'lib/player/video_quality_engine.dart: ignored incompatible property ($e)',
      );
      return false;
    }
  }

  Future<String> _safeGet(NativePlayer p, String key) async {
    try {
      return await p.getProperty(key);
    } catch (e, st) {
      AppLog.swallowed('lib/player/video_quality_engine.dart: swallowed error', e, st);
      return '';
    }
  }
}
