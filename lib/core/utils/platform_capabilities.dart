import 'dart:io';

enum HardwareGpuTier {
  /// Desktop GPUs (Windows/macOS/Linux): full FSRCNNX + CfL + SSimSuperRes + CAS + ColorGrade
  desktopHigh,

  /// High-end Android TV / Google TV / Shield: CfL_Lite + CAS + Deband + Hardware MediaCodec
  tvBalanced,

  /// Budget Fire TV Stick / older Android boxes: lightweight CAS + hardware decode
  tvLite,
}

class PlatformCapabilities {
  static bool get isWindows => Platform.isWindows;
  static bool get isAndroid => Platform.isAndroid;
  static bool get isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Automatically chooses safe GPU shader budget based on host platform.
  /// On Windows (e.g. Radeon 680M / dGPU), enables the full neural shader pipeline.
  /// On Android / Fire TV / Google TV, scales cleanly without dropping frames.
  static HardwareGpuTier get defaultGpuTier {
    if (isDesktop) return HardwareGpuTier.desktopHigh;
    // Fire TV Stick & mobile Android TV GPUs (e.g. PowerVR GE8300 / Mali-G31)
    // stay 50/60fps fluid with lightweight hardware decode + CAS + ColorGrade.
    if (isAndroid) return HardwareGpuTier.tvLite;
    return HardwareGpuTier.tvLite;
  }

  /// Optional Android-only ultra-fast surface output (`vo=mediacodec_embed`),
  /// persisted via SharedPreferences and loaded in `main()` before creating VideoController.
  static const String androidDirectSurfacePrefKey =
      'kroma_android_direct_surface';
  static bool androidDirectSurfaceMode = false;

  static String get androidVideoOutput =>
      androidDirectSurfaceMode ? 'mediacodec_embed' : 'gpu';

  /// Resolves a safe Android `hwdec` policy matching the active video output.
  /// - Default (`vo=gpu`): `auto-safe` (`mediacodec-copy` with silent SW fallback).
  ///   Using zero-copy `mediacodec` on `vo=gpu` triggers `Could not open codec.` on Fire TV.
  /// - Direct surface (`vo=mediacodec_embed`): zero-copy `mediacodec` with safe copy/SW fallback.
  static String hwdecForAndroid({required bool directSurfaceMode}) =>
      directSurfaceMode ? 'mediacodec,mediacodec-copy,auto-safe' : 'auto-safe';

  static String get hwdecValue {
    if (Platform.isWindows) return 'auto-copy';
    if (Platform.isAndroid) {
      return hwdecForAndroid(directSurfaceMode: androidDirectSurfaceMode);
    }
    return 'auto-copy';
  }
}
