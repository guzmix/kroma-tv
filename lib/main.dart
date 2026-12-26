import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'core/constants/app_constants.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/platform_capabilities.dart';
import 'features/home/startup_splash_gate.dart';
import 'features/mobile/mobile_shell.dart';
import 'features/player_screen/player_screen.dart';
import 'player/iptv_player_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize libmpv native media engine
  MediaKit.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    if (PlatformCapabilities.forceMobilePreview) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final win = WindowManager.instance.getCurrent();
        if (win != null) {
          win.title = '${AppConstants.appName} Mobile Preview';
          win.setSize(const Size(412, 915).toNative(), false);
          win.minimumSize = const Size(360, 680).toNative();
          win.center();
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final win = WindowManager.instance.getCurrent();
        if (win != null) {
          win.title = '${AppConstants.appName} — ${AppConstants.appTagline}';
          win.setSize(const Size(1440, 860).toNative(), false);
          win.minimumSize = const Size(1024, 640).toNative();
          win.center();
        }
      });
    }
  }

  if (Platform.isAndroid) {
    // Keep decoded bitmap memory lean on 1-2 GB Fire TV / Android TV devices
    PaintingBinding.instance.imageCache.maximumSize = 90;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 36 * 1024 * 1024;
    final prefs = await SharedPreferences.getInstance();
    PlatformCapabilities.androidDirectSurfaceMode =
        prefs.getBool(PlatformCapabilities.androidDirectSurfacePrefKey) ??
            false;
    final isTv = await PlatformCapabilities.detectAndroidTv();
    if (isTv) {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await PlatformCapabilities.enterMobilePortraitMode();
    }
  }

  runApp(const ProviderScope(child: KromaTvApp()));
}

class KromaTvApp extends ConsumerStatefulWidget {
  const KromaTvApp({super.key});

  @override
  ConsumerState<KromaTvApp> createState() => _KromaTvAppState();
}

class _KromaTvAppState extends ConsumerState<KromaTvApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(
        ref.read(kromaControllerProvider.notifier).maybeAutoRefreshDailyEpg(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      shortcuts: <ShortcutActivator, Intent>{
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.gameButtonA):
            const ActivateIntent(),
      },
      theme: AppTheme.dark(),
      home: KromaStartupGate(
        child: PlatformCapabilities.useMobileUi
            ? const KromaMobileShell()
            : const PlayerScreen(),
      ),
    );
  }
}
