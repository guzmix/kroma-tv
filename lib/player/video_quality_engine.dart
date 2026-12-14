import 'package:media_kit/media_kit.dart';

import '../core/utils/platform_capabilities.dart';
import '../data/models/stream_metrics.dart';
import '../data/models/video_quality_profile.dart';
import 'shader_manager.dart';

class AppliedPipelineReport {
  final List<String> activeShaderNames;
  final String autoDecisionSummary;
  final VideoQualityProfile resolvedProfile;

  const AppliedPipelineReport({
    required this.activeShaderNames,
    required this.autoDecisionSummary,
    required this.resolvedProfile,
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

    await _shaders.ensureInitialized();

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
  }) {
    final tier = tierOverride ?? PlatformCapabilities.defaultGpuTier;

    if (requested.preset == VideoQualityPreset.original) {
      return _safeChromaProfile(
        requested,
        'Salida directa sin shaders ni filtros',
        metrics,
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

    await _shaders.ensureInitialized();
    final (resolved, reason) = resolveAdaptiveProfile(requestedProfile, metrics);

    if (resolved.preset == VideoQualityPreset.original ||
        !PlatformCapabilities.isDesktop) {
      await _safeSet(platform, 'glsl-shaders', '');
      await _safeSet(platform, 'deband', 'no');
      await _safeSet(platform, 'deinterlace', 'no');
      await _safeSet(platform, 'interpolation', 'no');
      await _safeSet(platform, 'video-sync', 'audio');
      await _safeSet(platform, 'scale', 'bilinear');
      await _safeSet(platform, 'cscale', 'bilinear');
      await _safeSet(platform, 'dscale', 'bilinear');
      await _safeSet(platform, 'dither', 'no');
      await _safeSet(platform, 'tone-mapping', 'clip');
      return AppliedPipelineReport(
        activeShaderNames: [
          if (PlatformCapabilities.isDesktop)
            'Original (Sin Shaders)'
          else if (PlatformCapabilities.androidDirectSurfaceMode)
            'MediaCodec Directo (Ultra Fluido)'
          else
            'Hardware Directo (Zero-Shader)',
        ],
        autoDecisionSummary: reason,
        resolvedProfile: resolved,
      );
    }

    // 1. Core scaler & anti-ringing settings
    if (PlatformCapabilities.isDesktop) {
      await _safeSet(platform, 'scale', 'ewa_lanczossharp');
      await _safeSet(platform, 'cscale', 'ewa_lanczos');
      await _safeSet(platform, 'dscale', 'mitchell');
    } else {
      await _safeSet(platform, 'scale', 'bilinear');
      await _safeSet(platform, 'cscale', 'bilinear');
      await _safeSet(platform, 'dscale', 'bilinear');
      await _safeSet(platform, 'dither', 'no');
    }

    // 2. Real-time Debanding (removes ugly color gradients & dark compression steps)
    if (resolved.debandEnabled && resolved.debandStrength > 0.01) {
      final s = resolved.debandStrength.clamp(0.0, 1.0);
      final iterations = s > 0.65 ? 3 : (s > 0.30 ? 2 : 1);
      final threshold = (24 + s * 40).round(); // 24 .. 64
      final range = (12 + s * 10).round(); // 12 .. 22
      final grain = (6 + s * 16).round(); // 6 .. 22
      await _safeSet(platform, 'deband', 'yes');
      await _safeSet(platform, 'deband-iterations', '$iterations');
      await _safeSet(platform, 'deband-threshold', '$threshold');
      await _safeSet(platform, 'deband-range', '$range');
      await _safeSet(platform, 'deband-grain', '$grain');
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
    );
  }

  /// Reads real-time stream metadata directly from libmpv properties.
  Future<StreamMetrics> pollStreamMetrics(
    Player player, {
    required List<String> activeShaderNames,
    required String autoDecisionSummary,
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return const StreamMetrics();

    final w = int.tryParse(await _safeGet(platform, 'video-params/w')) ?? 0;
    final h = int.tryParse(await _safeGet(platform, 'video-params/h')) ?? 0;
    final estFps =
        double.tryParse(await _safeGet(platform, 'estimated-vf-fps')) ?? 0;
    final contFps =
        double.tryParse(await _safeGet(platform, 'container-fps')) ?? 0;
    final vCodec = await _safeGet(platform, 'video-codec');
    final aCodec = await _safeGet(platform, 'audio-codec-name');
    final pixFmt = await _safeGet(platform, 'video-params/pixelformat');
    final interlacedRaw = await _safeGet(platform, 'video-frame-info/interlaced');
    final sigPeak =
        double.tryParse(await _safeGet(platform, 'video-params/sig-peak')) ?? 1.0;
    final primaries = (await _safeGet(platform, 'video-params/primaries')).toLowerCase();
    final bitrateRaw =
        double.tryParse(await _safeGet(platform, 'video-bitrate')) ?? 0;
    final dropped =
        int.tryParse(await _safeGet(platform, 'frame-drop-count')) ?? 0;
    final hwdecCurr = await _safeGet(platform, 'hwdec-current');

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
    );
  }

  Future<void> _safeSet(NativePlayer p, String key, String value) async {
    try {
      await p.setProperty(key, value);
    } catch (_) {
      // Ignore individual property incompatibilities across libmpv builds
    }
  }

  Future<String> _safeGet(NativePlayer p, String key) async {
    try {
      return await p.getProperty(key);
    } catch (_) {
      return '';
    }
  }
}
