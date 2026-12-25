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

  VideoQualityEngine({ShaderManager? shaders})
      : _shaders = shaders ?? ShaderManager.instance;

  /// One-time high-quality baseline tuning applied when the libmpv Player boots.
  Future<void> configurePlayerBaseline(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;

    if (PlatformCapabilities.isDesktop) {
      await _shaders.ensureInitialized();
    }

    // Hardware decoding with copy-back ensures full GLSL shader & filter compatibility on ANGLE/GLES3
    await _safeSet(platform, 'hwdec', PlatformCapabilities.hwdecValue);

    // High-precision built-in scalers on desktop; pure zero-copy hardware fast path on Android TV / Fire TV
    if (PlatformCapabilities.isDesktop) {
      await _safeSet(platform, 'scale', 'ewa_lanczossharp');
      await _safeSet(platform, 'cscale', 'ewa_lanczos');
      await _safeSet(platform, 'dscale', 'mitchell');
      await _safeSet(platform, 'correct-downscaling', 'yes');
      await _safeSet(platform, 'linear-downscaling', 'yes');
      await _safeSet(platform, 'sigmoid-upscaling', 'yes');
      await _safeSet(platform, 'dither-depth', 'auto');
      await _safeSet(platform, 'dither', 'fruit');
      // HDR perceptual tone-mapping defaults
      await _safeSet(platform, 'hdr-compute-peak', 'yes');
      await _safeSet(platform, 'gamut-mapping-mode', 'perceptual');
    } else {
      await _safeSet(platform, 'profile', 'fast');
      await _safeSet(platform, 'scale', 'bilinear');
      await _safeSet(platform, 'cscale', 'bilinear');
      await _safeSet(platform, 'dscale', 'bilinear');
      await _safeSet(platform, 'correct-downscaling', 'no');
      await _safeSet(platform, 'linear-downscaling', 'no');
      await _safeSet(platform, 'sigmoid-upscaling', 'no');
      await _safeSet(platform, 'dither', 'no');
      await _safeSet(platform, 'deband', 'no');
      await _safeSet(platform, 'deinterlace', 'no');
      await _safeSet(platform, 'interpolation', 'no');
      await _safeSet(platform, 'video-sync', 'audio');
      await _safeSet(platform, 'tone-mapping', 'clip');
      await _safeSet(platform, 'hdr-compute-peak', 'no');
      await _safeSet(platform, 'glsl-shaders', '');
      await _safeSet(platform, 'framedrop', 'vo');
      await _safeSet(platform, 'vd-lavc-fast', 'yes');
      await _safeSet(platform, 'vd-lavc-skiploopfilter', 'nonref');
      await _safeSet(platform, 'vd-lavc-threads', '0');
    }

    // IPTV live-stream fast zapping & automatic network recovery
    // Keep cache lean on 1 GB RAM Fire TV Sticks so we never hit OOM
    await _safeSet(platform, 'cache', 'yes');
    await _safeSet(
      platform,
      'demuxer-max-bytes',
      PlatformCapabilities.isDesktop ? '48MiB' : '20MiB',
    );
    await _safeSet(
      platform,
      'demuxer-max-back-bytes',
      PlatformCapabilities.isDesktop ? '16MiB' : '6MiB',
    );
    await _safeSet(platform, 'network-timeout', '15');
    await _safeSet(
      platform,
      'stream-lavf-o',
      'reconnect=1,reconnect_streamed=1,reconnect_delay_max=4',
    );
    await _safeSet(platform, 'audio-normalize-downmix', 'yes');
    await _safeSet(platform, 'alang', 'es-ES,es-es,spa-es,es,spa,castellano,spanish');
    await _safeSet(platform, 'sid', 'no');
    await _safeSet(platform, 'sub-auto', 'no');
    await _safeSet(platform, 'subs-fallback', 'no');
    await _safeSet(platform, 'keep-open', 'no');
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
          'Auto TV listo — esperando metadatos del canal...',
        );
      }
      final effectiveFps = metrics.fps > 1 ? metrics.fps : metrics.containerFps;
      final highFrameRate = effectiveFps > 30;
      if (highFrameRate) {
        return (
          VideoQualityProfile.fromPreset(VideoQualityPreset.original),
          'Auto TV: >30fps prioriza fluidez (salida original)',
        );
      }
      final wantsEnhance = metrics.isLowBitrate || metrics.isInterlaced || metrics.isSd;
      if (!wantsEnhance) {
        return (
          VideoQualityProfile.fromPreset(VideoQualityPreset.original),
          'Auto TV: señal suficiente → salida original',
        );
      }
      final p = _buildTvEnhanceProfile(
        VideoQualityPreset.auto,
        metrics,
        sharpness: 0.24,
        deblock: true,
      );
      final reason = metrics.isLowBitrate
          ? 'Auto TV → bitrate bajo (${metrics.bitrateBadge.isEmpty ? "estimado" : metrics.bitrateBadge}): Nitidez TV'
          : 'Auto TV → ${metrics.isInterlaced ? "entrelazado" : "SD"}: Nitidez TV';
      return _safeChromaProfile(p, reason, metrics);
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
      return _safeTvPlan('MediaCodec Directo (Ultra Fluido)');
    }

    final enhancementActive = resolved.casSharpness > 0.02 ||
        resolved.deblockLevel != DeblockLevel.off ||
        resolved.debandEnabled ||
        resolved.deinterlaceMode != DeinterlaceMode.off;
    if (!enhancementActive) {
      return _safeTvPlan('Original (seguro)');
    }

    final sharpness = resolved.casSharpness.clamp(0.0, 0.45);
    final properties = <String, String>{
      'scale': 'bicubic',
      'cscale': 'bilinear',
      'dscale': 'bilinear',
      'correct-downscaling': 'no',
      'linear-downscaling': 'no',
      'sigmoid-upscaling': 'no',
      'dither': 'no',
      'interpolation': 'no',
      'video-sync': 'audio',
      'tone-mapping': 'clip',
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

  TvPipelinePlan _safeTvPlan(String modeLabel) {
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
    StreamMetrics metrics,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      return AppliedPipelineReport(
        activeShaderNames: const [],
        autoDecisionSummary: 'Motor nativo no disponible',
        resolvedProfile: requestedProfile,
      );
    }

    final isDesktop = PlatformCapabilities.isDesktop;
    final directSurface = PlatformCapabilities.isAndroid &&
        PlatformCapabilities.androidDirectSurfaceMode;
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
          await _safeSet(platform, entry.key, entry.value);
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
          await _safeSet(platform, entry.key, entry.value);
        }
        await _safeSet(platform, 'glsl-shaders', _shaders.joinForMpv(shaderPaths));
        return AppliedPipelineReport(
          activeShaderNames: plan.shaderLabels,
          autoDecisionSummary: reason,
          resolvedProfile: resolved,
          activeEnhancementMode: plan.activeModeLabel,
          tvEnhancementActive: true,
        );
      } catch (e, st) {
        AppLog.swallowed('lib/player/video_quality_engine.dart: swallowed error', e, st);
        final safe = _safeTvPlan('Original (seguro)');
        for (final entry in safe.properties.entries) {
          await _safeSet(platform, entry.key, entry.value);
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
      await _safeSet(platform, 'glsl-shaders', '');
      await _safeSet(platform, 'deband', 'no');
      await _safeSet(platform, 'deinterlace', 'no');
      await _safeSet(platform, 'interpolation', 'no');
      await _safeSet(platform, 'video-sync', 'audio');
      await _safeSet(platform, 'scale', 'ewa_lanczossharp');
      await _safeSet(platform, 'cscale', 'ewa_lanczos');
      await _safeSet(platform, 'dscale', 'mitchell');
      await _safeSet(platform, 'dither', 'auto');
      await _safeSet(platform, 'tone-mapping', 'clip');
      return AppliedPipelineReport(
        activeShaderNames: const ['Original (Sin Shaders)'],
        autoDecisionSummary: reason,
        resolvedProfile: resolved,
        activeEnhancementMode: 'Original (sin filtros)',
        tvEnhancementActive: false,
      );
    }

    // 1. Core scaler & anti-ringing settings
    if (PlatformCapabilities.isDesktop) {
      await _safeSet(platform, 'scale', 'ewa_lanczossharp');
      await _safeSet(platform, 'cscale', 'ewa_lanczos');
      await _safeSet(platform, 'dscale', 'mitchell');
    }

    // 2. Real-time Debanding (removes ugly color gradients & dark compression steps)
    if (resolved.debandEnabled && resolved.debandStrength > 0.01) {
      final s = resolved.debandStrength.clamp(0.0, 1.0);
      final iterations = s > 0.65 ? 3 : (s > 0.30 ? 2 : 1);
      final threshold = (24 + s * 40).round(); // 24 .. 64
      final range = (12 + s * 10).round(); // 12 .. 22
      await _safeSet(platform, 'deband', 'yes');
      await _safeSet(platform, 'deband-iterations', '$iterations');
      await _safeSet(platform, 'deband-threshold', '$threshold');
      await _safeSet(platform, 'deband-range', '$range');
      await _safeSet(platform, 'deband-grain', '0');
    } else {
      await _safeSet(platform, 'deband', 'no');
    }

    // 3. Motion-adaptive Deinterlacing (turns 1080i/576i sports into true 50fps progressive)
    switch (resolved.deinterlaceMode) {
      case DeinterlaceMode.force:
        await _safeSet(platform, 'deinterlace', 'yes');
      case DeinterlaceMode.auto:
        await _safeSet(platform, 'deinterlace', 'auto');
      case DeinterlaceMode.off:
        await _safeSet(platform, 'deinterlace', 'no');
    }

    // 4. Anti-Judder Temporal Interpolation (smooths 50fps European IPTV on 60Hz PC monitors)
    if (resolved.antiJudderInterpolation) {
      await _safeSet(platform, 'video-sync', 'display-resample');
      await _safeSet(platform, 'interpolation', 'yes');
      await _safeSet(platform, 'tscale', 'oversample');
    } else {
      await _safeSet(platform, 'interpolation', 'no');
      await _safeSet(platform, 'video-sync', 'audio');
    }

    // 5. HDR -> SDR Tone-Mapping
    switch (resolved.hdrToneMapping) {
      case HdrToneMapping.bt2446a:
        await _safeSet(platform, 'tone-mapping', 'bt.2446a');
      case HdrToneMapping.spline:
        await _safeSet(platform, 'tone-mapping', 'spline');
      case HdrToneMapping.hable:
        await _safeSet(platform, 'tone-mapping', 'hable');
      case HdrToneMapping.off:
        await _safeSet(platform, 'tone-mapping', 'clip');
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

    await _safeSet(platform, 'glsl-shaders', _shaders.joinForMpv(shaderPaths));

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

  Future<void> _safeSet(NativePlayer p, String key, String value) async {
    try {
      await p.setProperty(key, value);
    } catch (e) {
      // Expected: individual libmpv properties vary across builds/devices.
      AppLog.debug(
        'lib/player/video_quality_engine.dart: ignored incompatible property ($e)',
      );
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
