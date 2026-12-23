import 'dart:io';

import 'package:flutter/services.dart';
import 'app_log.dart';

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

  /// True when running on Android TV / Google TV / Amazon Fire TV.
  /// Detected via native MethodChannel in `main()` before `runApp()`.
  static bool isAndroidTv = false;

  /// Compile-time override (`--dart-define=KROMA_MOBILE_PREVIEW=true`) for
  /// previewing the mobile portrait UI on desktop during development.
  static const bool forceMobilePreview = bool.fromEnvironment(
    'KROMA_MOBILE_PREVIEW',
    defaultValue: false,
  );

  /// Whether the app should render the portrait-first mobile interface.
  static bool get useMobileUi =>
      forceMobilePreview || (isAndroid && !isAndroidTv);

  /// Queries Android native side to distinguish TV (Leanback / Fire TV) from phone/tablet.
  static Future<bool> detectAndroidTv() async {
    if (!isAndroid) return false;
    try {
      const channel = MethodChannel('com.kromatv.kroma_tv/remote');
      final res = await channel.invokeMethod<bool>('isTvDevice');
      isAndroidTv = res ?? false;
    } catch (e, st) {
      AppLog.swallowed('lib/core/utils/platform_capabilities.dart: swallowed error', e, st);
      isAndroidTv = false;
    }
    return isAndroidTv;
  }

  /// Locks mobile phones to portrait with clean dark edge-to-edge system bars.
  static Future<void> enterMobilePortraitMode() async {
    if (!isAndroid) return;
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Color(0x00000000),
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Color(0xFF060709),
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
  }

  /// Switches mobile phones to immersive landscape for fullscreen video playback.
  static Future<void> enterMobileLandscapeFullscreen() async {
    if (!isAndroid) return;
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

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
