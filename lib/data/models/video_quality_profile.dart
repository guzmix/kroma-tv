enum VideoQualityPreset {
  auto,
  tvEnhance,
  sports50,
  cinema,
  ultraSharp,
  lite,
  original,
}

enum LumaUpscaler { none, fsrcnnx8, fsrcnnx16 }

enum ChromaUpscaler { native, cflLite, cflFull, krig }

enum DeblockLevel { off, lite, strong }

enum DeinterlaceMode { auto, force, off }

enum HdrToneMapping { bt2446a, spline, hable, off }

/// Restores the persisted quality preset; missing or unknown values fall back
/// to Auto Inteligente so an explicit user choice is never overwritten.
VideoQualityPreset videoQualityPresetFromStored(String? stored) {
  if (stored == null || stored.isEmpty) return VideoQualityPreset.auto;
  for (final preset in VideoQualityPreset.values) {
    if (preset.name == stored) return preset;
  }
  return VideoQualityPreset.auto;
}

extension VideoQualityPresetMeta on VideoQualityPreset {
  String get label {
    switch (this) {
      case VideoQualityPreset.auto:
        return 'Auto Inteligente';
      case VideoQualityPreset.tvEnhance:
        return 'Nitidez TV';
      case VideoQualityPreset.sports50:
        return 'Deportes 50fps';
      case VideoQualityPreset.cinema:
        return 'Cine / Series';
      case VideoQualityPreset.ultraSharp:
        return 'Ultra Nitidez';
      case VideoQualityPreset.lite:
        return 'Ligero / TV';
      case VideoQualityPreset.original:
        return 'Original (Raw)';
    }
  }

  String get shortTag {
    switch (this) {
      case VideoQualityPreset.auto:
        return 'AUTO';
      case VideoQualityPreset.tvEnhance:
        return 'TV';
      case VideoQualityPreset.sports50:
        return 'DEPORTES';
      case VideoQualityPreset.cinema:
        return 'CINE';
      case VideoQualityPreset.ultraSharp:
        return 'ULTRA';
      case VideoQualityPreset.lite:
        return 'LIGERO';
      case VideoQualityPreset.original:
        return 'RAW';
    }
  }

  String get subtitle {
    switch (this) {
      case VideoQualityPreset.auto:
        return 'Se adapta a resolución, entrelazado, FPS y HDR del canal';
      case VideoQualityPreset.tvEnhance:
        return 'CAS suave, deblock/deband ligero y desentrelazado en Android/Google TV';
      case VideoQualityPreset.sports50:
        return 'Desentrelazado 50fps, anti-judder, CAS y césped vivo';
      case VideoQualityPreset.cinema:
        return 'FSRCNNX-16, CfL, deband fino, negros profundos y HDR fiel';
      case VideoQualityPreset.ultraSharp:
        return 'Máximo detalle: FSRCNNX-16 + SSim + CAS alto + Adaptive';
      case VideoQualityPreset.lite:
        return 'Bajo consumo GPU (ideal para Fire TV / Android TV)';
      case VideoQualityPreset.original:
        return 'Sin shaders ni filtros (salida directa de decodificación)';
    }
  }
}

class VideoQualityProfile {
  final VideoQualityPreset preset;
  final DeblockLevel deblockLevel;
  final LumaUpscaler lumaUpscaler;
  final ChromaUpscaler chromaUpscaler;
  final bool ssimSuperRes;
  final bool ssimDownscaler;
  final double casSharpness; // 0.0 .. 1.0
  final bool adaptiveSharpen;
  final bool debandEnabled;
  final double debandStrength; // 0.0 .. 1.0
  final DeinterlaceMode deinterlaceMode;
  final bool antiJudderInterpolation;
  final HdrToneMapping hdrToneMapping;
  final double vibrance; // -0.25 .. 0.45
  final double contrastCurve; // -0.15 .. 0.35
  final double blackFloor; // 0.0 .. 0.035
  final bool abCompareEnabled;
  final double abSplitPosition; // 0.10 .. 0.90

  const VideoQualityProfile({
    this.preset = VideoQualityPreset.auto,
    this.deblockLevel = DeblockLevel.lite,
    this.lumaUpscaler = LumaUpscaler.fsrcnnx8,
    this.chromaUpscaler = ChromaUpscaler.cflFull,
    this.ssimSuperRes = true,
    this.ssimDownscaler = true,
    this.casSharpness = 0.42,
    this.adaptiveSharpen = false,
    this.debandEnabled = true,
    this.debandStrength = 0.55,
    this.deinterlaceMode = DeinterlaceMode.auto,
    this.antiJudderInterpolation = true,
    this.hdrToneMapping = HdrToneMapping.bt2446a,
    this.vibrance = 0.14,
    this.contrastCurve = 0.10,
    this.blackFloor = 0.008,
    this.abCompareEnabled = false,
    this.abSplitPosition = 0.50,
  });

  factory VideoQualityProfile.fromPreset(
    VideoQualityPreset preset, {
    bool abCompareEnabled = false,
    double abSplitPosition = 0.50,
  }) {
    switch (preset) {
      case VideoQualityPreset.auto:
        return VideoQualityProfile(
          preset: VideoQualityPreset.auto,
          deblockLevel: DeblockLevel.lite,
          lumaUpscaler: LumaUpscaler.fsrcnnx8,
          chromaUpscaler: ChromaUpscaler.cflFull,
          ssimSuperRes: true,
          ssimDownscaler: true,
          casSharpness: 0.42,
          adaptiveSharpen: false,
          debandEnabled: true,
          debandStrength: 0.55,
          deinterlaceMode: DeinterlaceMode.auto,
          antiJudderInterpolation: true,
          hdrToneMapping: HdrToneMapping.bt2446a,
          vibrance: 0.14,
          contrastCurve: 0.10,
          blackFloor: 0.008,
          abCompareEnabled: abCompareEnabled,
          abSplitPosition: abSplitPosition,
        );
      case VideoQualityPreset.tvEnhance:
        return VideoQualityProfile(
          preset: VideoQualityPreset.tvEnhance,
          deblockLevel: DeblockLevel.lite,
          lumaUpscaler: LumaUpscaler.none,
          chromaUpscaler: ChromaUpscaler.native,
          ssimSuperRes: false,
          ssimDownscaler: false,
          casSharpness: 0.24,
          adaptiveSharpen: false,
          debandEnabled: true,
          debandStrength: 0.25,
          deinterlaceMode: DeinterlaceMode.auto,
          antiJudderInterpolation: false,
          hdrToneMapping: HdrToneMapping.off,
          vibrance: 0.0,
          contrastCurve: 0.0,
          blackFloor: 0.0,
          abCompareEnabled: abCompareEnabled,
          abSplitPosition: abSplitPosition,
        );
      case VideoQualityPreset.sports50:
        return VideoQualityProfile(
          preset: VideoQualityPreset.sports50,
          deblockLevel: DeblockLevel.lite,
          lumaUpscaler: LumaUpscaler.fsrcnnx8,
          chromaUpscaler: ChromaUpscaler.cflLite,
          ssimSuperRes: true,
          ssimDownscaler: true,
          casSharpness: 0.52,
          adaptiveSharpen: false,
          debandEnabled: true,
          debandStrength: 0.40,
          deinterlaceMode: DeinterlaceMode.force,
          antiJudderInterpolation: true,
          hdrToneMapping: HdrToneMapping.spline,
          vibrance: 0.20,
          contrastCurve: 0.12,
          blackFloor: 0.006,
          abCompareEnabled: abCompareEnabled,
          abSplitPosition: abSplitPosition,
        );
      case VideoQualityPreset.cinema:
        return VideoQualityProfile(
          preset: VideoQualityPreset.cinema,
          deblockLevel: DeblockLevel.off,
          lumaUpscaler: LumaUpscaler.fsrcnnx16,
          chromaUpscaler: ChromaUpscaler.cflFull,
          ssimSuperRes: true,
          ssimDownscaler: true,
          casSharpness: 0.24,
          adaptiveSharpen: false,
          debandEnabled: true,
          debandStrength: 0.75,
          deinterlaceMode: DeinterlaceMode.auto,
          antiJudderInterpolation: true,
          hdrToneMapping: HdrToneMapping.bt2446a,
          vibrance: 0.10,
          contrastCurve: 0.14,
          blackFloor: 0.012,
          abCompareEnabled: abCompareEnabled,
          abSplitPosition: abSplitPosition,
        );
      case VideoQualityPreset.ultraSharp:
        return VideoQualityProfile(
          preset: VideoQualityPreset.ultraSharp,
          deblockLevel: DeblockLevel.lite,
          lumaUpscaler: LumaUpscaler.fsrcnnx16,
          chromaUpscaler: ChromaUpscaler.cflFull,
          ssimSuperRes: true,
          ssimDownscaler: true,
          casSharpness: 0.72,
          adaptiveSharpen: true,
          debandEnabled: true,
          debandStrength: 0.50,
          deinterlaceMode: DeinterlaceMode.auto,
          antiJudderInterpolation: true,
          hdrToneMapping: HdrToneMapping.bt2446a,
          vibrance: 0.22,
          contrastCurve: 0.16,
          blackFloor: 0.010,
          abCompareEnabled: abCompareEnabled,
          abSplitPosition: abSplitPosition,
        );
      case VideoQualityPreset.lite:
        return VideoQualityProfile(
          preset: VideoQualityPreset.lite,
          deblockLevel: DeblockLevel.off,
          lumaUpscaler: LumaUpscaler.none,
          chromaUpscaler: ChromaUpscaler.cflLite,
          ssimSuperRes: false,
          ssimDownscaler: false,
          casSharpness: 0.38,
          adaptiveSharpen: false,
          debandEnabled: true,
          debandStrength: 0.35,
          deinterlaceMode: DeinterlaceMode.auto,
          antiJudderInterpolation: false,
          hdrToneMapping: HdrToneMapping.hable,
          vibrance: 0.10,
          contrastCurve: 0.06,
          blackFloor: 0.004,
          abCompareEnabled: abCompareEnabled,
          abSplitPosition: abSplitPosition,
        );
      case VideoQualityPreset.original:
        return VideoQualityProfile(
          preset: VideoQualityPreset.original,
          deblockLevel: DeblockLevel.off,
          lumaUpscaler: LumaUpscaler.none,
          chromaUpscaler: ChromaUpscaler.native,
          ssimSuperRes: false,
          ssimDownscaler: false,
          casSharpness: 0.0,
          adaptiveSharpen: false,
          debandEnabled: false,
          debandStrength: 0.0,
          deinterlaceMode: DeinterlaceMode.off,
          antiJudderInterpolation: false,
          hdrToneMapping: HdrToneMapping.off,
          vibrance: 0.0,
          contrastCurve: 0.0,
          blackFloor: 0.0,
          abCompareEnabled: false,
          abSplitPosition: abSplitPosition,
        );
    }
  }

  VideoQualityProfile copyWith({
    VideoQualityPreset? preset,
    DeblockLevel? deblockLevel,
    LumaUpscaler? lumaUpscaler,
    ChromaUpscaler? chromaUpscaler,
    bool? ssimSuperRes,
    bool? ssimDownscaler,
    double? casSharpness,
    bool? adaptiveSharpen,
    bool? debandEnabled,
    double? debandStrength,
    DeinterlaceMode? deinterlaceMode,
    bool? antiJudderInterpolation,
    HdrToneMapping? hdrToneMapping,
    double? vibrance,
    double? contrastCurve,
    double? blackFloor,
    bool? abCompareEnabled,
    double? abSplitPosition,
  }) {
    return VideoQualityProfile(
      preset: preset ?? this.preset,
      deblockLevel: deblockLevel ?? this.deblockLevel,
      lumaUpscaler: lumaUpscaler ?? this.lumaUpscaler,
      chromaUpscaler: chromaUpscaler ?? this.chromaUpscaler,
      ssimSuperRes: ssimSuperRes ?? this.ssimSuperRes,
      ssimDownscaler: ssimDownscaler ?? this.ssimDownscaler,
      casSharpness: casSharpness ?? this.casSharpness,
      adaptiveSharpen: adaptiveSharpen ?? this.adaptiveSharpen,
      debandEnabled: debandEnabled ?? this.debandEnabled,
      debandStrength: debandStrength ?? this.debandStrength,
      deinterlaceMode: deinterlaceMode ?? this.deinterlaceMode,
      antiJudderInterpolation:
          antiJudderInterpolation ?? this.antiJudderInterpolation,
      hdrToneMapping: hdrToneMapping ?? this.hdrToneMapping,
      vibrance: vibrance ?? this.vibrance,
      contrastCurve: contrastCurve ?? this.contrastCurve,
      blackFloor: blackFloor ?? this.blackFloor,
      abCompareEnabled: abCompareEnabled ?? this.abCompareEnabled,
      abSplitPosition: abSplitPosition ?? this.abSplitPosition,
    );
  }
}
