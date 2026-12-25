class StreamMetrics {
  final int width;
  final int height;
  final double fps;
  final double containerFps;
  final String videoCodec;
  final String audioCodec;
  final String pixelFormat;
  final bool isInterlaced;
  final bool isHdr;
  final int videoBitrateKbps;
  final int droppedFrames;
  final String hwdecCurrent;
  final List<String> activeShaderNames;
  final String autoDecisionSummary;
  final String activeEnhancementMode;

  const StreamMetrics({
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.containerFps = 0,
    this.videoCodec = '',
    this.audioCodec = '',
    this.pixelFormat = '',
    this.isInterlaced = false,
    this.isHdr = false,
    this.videoBitrateKbps = 0,
    this.droppedFrames = 0,
    this.hwdecCurrent = '',
    this.activeShaderNames = const [],
    this.autoDecisionSummary = '',
    this.activeEnhancementMode = '',
  });

  bool get hasVideo => width > 0 && height > 0;

  bool get supports420ChromaUpscaling {
    final format = pixelFormat.toLowerCase();
    return format.contains('420') ||
        const {'nv12', 'nv21', 'p010', 'p010le', 'p016', 'p016le'}
            .contains(format);
  }

  String get resolutionBadge {
    if (!hasVideo) return '';
    if (height >= 2000 || width >= 3500) return '4K UHD';
    if (height >= 1000) return isInterlaced ? '1080i' : '1080p';
    if (height >= 700) return '720p';
    if (height >= 540) return isInterlaced ? '576i' : '576p';
    return '${height}p';
  }

  String get fpsBadge {
    final effective = fps > 1 ? fps : containerFps;
    if (effective <= 0) return '';
    return '${effective.round()}fps';
  }

  String get shortCodec {
    final lower = videoCodec.toLowerCase();
    if (lower.contains('hevc') || lower.contains('265')) return 'HEVC';
    if (lower.contains('264') || lower.contains('avc')) return 'H.264';
    if (lower.contains('av1')) return 'AV1';
    if (lower.contains('vp9')) return 'VP9';
    if (lower.contains('mpeg2')) return 'MPEG2';
    return videoCodec.toUpperCase();
  }

  String get bitrateBadge {
    if (videoBitrateKbps <= 0) return '';
    if (videoBitrateKbps >= 1000) {
      return '${(videoBitrateKbps / 1000).toStringAsFixed(2)} Mbps';
    }
    return '$videoBitrateKbps kbps';
  }

  String get hwdecBadge {
    final raw = hwdecCurrent.trim();
    if (raw.isEmpty) return '';
    final lower = raw.toLowerCase();
    if (lower == 'no' || lower == 'false' || lower == 'none') return 'SW';
    return raw;
  }

  /// Compact real-time diagnostics line for the OSD.
  String get diagnosticsLine {
    final parts = <String>[
      if (resolutionBadge.isNotEmpty) resolutionBadge,
      if (fpsBadge.isNotEmpty) fpsBadge,
      if (shortCodec.isNotEmpty) shortCodec,
      if (bitrateBadge.isNotEmpty) bitrateBadge,
      if (hwdecBadge.isNotEmpty) 'hwdec $hwdecBadge',
      if (activeEnhancementMode.trim().isNotEmpty)
        activeEnhancementMode.trim(),
    ];
    return parts.join(' · ');
  }

  bool get isSd => hasVideo && height <= 600;
  bool get isHd720 => hasVideo && height > 600 && height < 960;
  bool get isFullHd => hasVideo && height >= 960 && height < 1800;
  bool get is4k => hasVideo && height >= 1800;

  /// Heuristic for heavily compressed IPTV channels where pre-upscale deblocking helps.
  bool get isLowBitrate {
    if (videoBitrateKbps <= 0 || !hasVideo) return isSd;
    if (is4k) return videoBitrateKbps < 8500;
    if (isFullHd) return videoBitrateKbps < 3200;
    if (isHd720) return videoBitrateKbps < 1800;
    return videoBitrateKbps < 1200;
  }

  StreamMetrics copyWith({
    int? width,
    int? height,
    double? fps,
    double? containerFps,
    String? videoCodec,
    String? audioCodec,
    String? pixelFormat,
    bool? isInterlaced,
    bool? isHdr,
    int? videoBitrateKbps,
    int? droppedFrames,
    String? hwdecCurrent,
    List<String>? activeShaderNames,
    String? autoDecisionSummary,
    String? activeEnhancementMode,
  }) {
    return StreamMetrics(
      width: width ?? this.width,
      height: height ?? this.height,
      fps: fps ?? this.fps,
      containerFps: containerFps ?? this.containerFps,
      videoCodec: videoCodec ?? this.videoCodec,
      audioCodec: audioCodec ?? this.audioCodec,
      pixelFormat: pixelFormat ?? this.pixelFormat,
      isInterlaced: isInterlaced ?? this.isInterlaced,
      isHdr: isHdr ?? this.isHdr,
      videoBitrateKbps: videoBitrateKbps ?? this.videoBitrateKbps,
      droppedFrames: droppedFrames ?? this.droppedFrames,
      hwdecCurrent: hwdecCurrent ?? this.hwdecCurrent,
      activeShaderNames: activeShaderNames ?? this.activeShaderNames,
      autoDecisionSummary: autoDecisionSummary ?? this.autoDecisionSummary,
      activeEnhancementMode:
          activeEnhancementMode ?? this.activeEnhancementMode,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! StreamMetrics) return false;
    if (width != other.width ||
        height != other.height ||
        fps.round() != other.fps.round() ||
        containerFps.round() != other.containerFps.round() ||
        videoCodec != other.videoCodec ||
        audioCodec != other.audioCodec ||
        pixelFormat != other.pixelFormat ||
        isInterlaced != other.isInterlaced ||
        isHdr != other.isHdr ||
        videoBitrateKbps != other.videoBitrateKbps ||
        droppedFrames != other.droppedFrames ||
        hwdecCurrent != other.hwdecCurrent ||
        autoDecisionSummary != other.autoDecisionSummary ||
        activeEnhancementMode != other.activeEnhancementMode ||
        activeShaderNames.length != other.activeShaderNames.length) {
      return false;
    }
    for (var i = 0; i < activeShaderNames.length; i++) {
      if (activeShaderNames[i] != other.activeShaderNames[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        width,
        height,
        fps.round(),
        containerFps.round(),
        videoCodec,
        audioCodec,
        pixelFormat,
        isInterlaced,
        isHdr,
        videoBitrateKbps,
        droppedFrames,
        hwdecCurrent,
        autoDecisionSummary,
        activeEnhancementMode,
        Object.hashAll(activeShaderNames),
      );
}
