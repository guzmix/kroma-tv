import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/app_update_service.dart';
import '../../player/iptv_player_controller.dart';
import '../onboarding/playlist_setup_dialog.dart';
import '../updates/update_dialog.dart';
import '../vod/widgets/vod_catalog_view.dart';
import 'widgets/epg_timeline_grid.dart';
import 'widgets/groups_sidebar.dart';
import 'widgets/hero_preview_section.dart';
import 'widgets/osd_channel_banner.dart';
import 'widgets/quick_search_overlay.dart';
import 'widgets/top_header_bar.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  bool _osdVisible = true;
  bool _isOsFullscreen = false;
  bool _enteredOsFullscreenDirectlyFromGuide = false;
  Timer? _osdTimer;
  Timer? _startupUpdateTimer;
  AppReleaseInfo? _availableUpdate;
  bool _checkingUpdates = false;
  ListenerId? _windowListenerId;
  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'PlayerRoot');
  final FocusNode _headerBarNode = FocusNode(debugLabel: 'HeaderBarGroup');
  final FocusNode _liveTabNode = FocusNode(debugLabel: 'LiveTab');
  final FocusNode _moviesTabNode = FocusNode(debugLabel: 'MoviesTab');
  final FocusNode _seriesTabNode = FocusNode(debugLabel: 'SeriesTab');
  final FocusNode _liveGuideNode = FocusNode(debugLabel: 'LiveGuideSurface');
  final FocusNode _vodBodyNode = FocusNode(debugLabel: 'VodBodyGroup');
  final FocusNode _videoSurfaceNode = FocusNode(debugLabel: 'VideoSurface');
  final FocusNode _osdBarNode = FocusNode(debugLabel: 'OsdControlsBar');
  final FocusNode _osdPlayButtonNode = FocusNode(debugLabel: 'OsdPlayButton');
  DateTime? _lastBackPressAt;

  static bool _isSelectKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.gameButtonA;

  static bool _isPlayPauseKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.mediaPlayPause ||
      key == LogicalKeyboardKey.mediaPlay ||
      key == LogicalKeyboardKey.mediaPause;

  static bool _isMenuKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.contextMenu ||
      key == LogicalKeyboardKey.info ||
      key == LogicalKeyboardKey.guide;

  static bool _isChannelUp(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.channelUp;

  static bool _isChannelDown(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.pageDown ||
      key == LogicalKeyboardKey.channelDown;

  static bool _isFastForward(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.mediaFastForward ||
      key == LogicalKeyboardKey.mediaTrackNext;

  static bool _isRewind(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.mediaRewind ||
      key == LogicalKeyboardKey.mediaTrackPrevious;

  @override
  void initState() {
    super.initState();
    _kickOsdTimer();
    _headerBarNode.addListener(_onHeaderFocusChanged);
    _startupUpdateTimer = Timer(
      const Duration(seconds: 6),
      () => _checkForUpdates(manual: false),
    );
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      _windowListenerId = WindowManager.instance.addListener((event) {
        if (!mounted) return;
        if (event is WindowEnteredFullScreenEvent) {
          setState(() => _isOsFullscreen = true);
        } else if (event is WindowExitedFullScreenEvent) {
          setState(() {
            _isOsFullscreen = false;
            _enteredOsFullscreenDirectlyFromGuide = false;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _headerBarNode.removeListener(_onHeaderFocusChanged);
    if (_windowListenerId != null) {
      WindowManager.instance.removeListener(_windowListenerId!);
    }
    _osdTimer?.cancel();
    _startupUpdateTimer?.cancel();
    _rootFocusNode.dispose();
    _headerBarNode.dispose();
    _liveTabNode.dispose();
    _moviesTabNode.dispose();
    _seriesTabNode.dispose();
    _liveGuideNode.dispose();
    _vodBodyNode.dispose();
    _videoSurfaceNode.dispose();
    _osdBarNode.dispose();
    _osdPlayButtonNode.dispose();
    super.dispose();
  }

  Future<void> _checkForUpdates({required bool manual}) async {
    if (_checkingUpdates || !mounted) return;
    _checkingUpdates = true;
    final ctrl = ref.read(kromaControllerProvider.notifier);
    if (manual) {
      ctrl.showToast('Buscando actualizaciones en GitHub...');
    }
    try {
      final result = await AppUpdateService.instance.checkForUpdate(
        force: manual,
        includeIgnored: manual,
      );
      if (!mounted) return;

      if (result.status == UpdateCheckStatus.updateAvailable &&
          result.release != null) {
        final release = result.release!;
        setState(() => _availableUpdate = release);
        final inGuide = ref.read(kromaControllerProvider).isGuideOpen;
        if (manual || inGuide) {
          await AppUpdateDialog.show(
            context,
            release: release,
            isManualCheck: manual,
          );
        }
      } else if (manual) {
        switch (result.status) {
          case UpdateCheckStatus.upToDate:
            ctrl.showToast('KromaTV v${result.currentVersion} está actualizado');
          case UpdateCheckStatus.noReleasesYet:
            ctrl.showToast(
              'KromaTV v${result.currentVersion} — aún no hay versiones publicadas',
            );
          case UpdateCheckStatus.error:
            ctrl.showToast(
              result.errorMessage ?? 'No se pudo comprobar actualizaciones',
            );
          case UpdateCheckStatus.updateAvailable:
            break;
        }
      }
    } finally {
      _checkingUpdates = false;
    }
  }

  void _openAndFocusOsd() {
    _kickOsdTimer(duration: const Duration(seconds: 6));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_osdPlayButtonNode.canRequestFocus) {
        _osdPlayButtonNode.requestFocus();
      } else {
        final first = _osdBarNode.traversalDescendants
            .where((n) => n.canRequestFocus && !n.skipTraversal)
            .firstOrNull;
        first?.requestFocus();
      }
    });
  }

  void _dismissOsdControls() {
    _osdTimer?.cancel();
    _videoSurfaceNode.requestFocus();
    if (_osdVisible && mounted) {
      setState(() => _osdVisible = false);
    }
  }

  void _onHeaderFocusChanged() {
    if (!mounted) return;
    final ctrl = ref.read(kromaControllerProvider.notifier);
    if (_headerBarNode.hasFocus) {
      ctrl.enterHeaderFocus();
    } else {
      ctrl.leaveHeaderFocus();
    }
  }

  void _focusHeaderBar() {
    final section = ref.read(kromaControllerProvider).activeSection;
    ref.read(kromaControllerProvider.notifier).enterHeaderFocus();
    switch (section) {
      case AppSection.live:
        _liveTabNode.requestFocus();
      case AppSection.movies:
        _moviesTabNode.requestFocus();
      case AppSection.series:
        _seriesTabNode.requestFocus();
    }
  }

  void _focusLiveGuide() {
    _liveGuideNode.requestFocus();
    ref.read(kromaControllerProvider.notifier).leaveHeaderFocus();
  }

  bool _focusFirstVodChild() {
    final descendants = _vodBodyNode.traversalDescendants
        .where((n) => n.canRequestFocus && !n.skipTraversal)
        .toList();
    if (descendants.isEmpty) return false;
    descendants.first.requestFocus();
    return true;
  }

  void _kickOsdTimer({Duration duration = const Duration(seconds: 4)}) {
    if (!_osdVisible && mounted) {
      setState(() => _osdVisible = true);
    }
    _osdTimer?.cancel();
    _osdTimer = Timer(duration, () {
      if (!mounted) return;
      final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
      if (!isCurrent) {
        _kickOsdTimer(duration: const Duration(seconds: 6));
        return;
      }
      if (_osdBarNode.hasFocus) {
        _videoSurfaceNode.requestFocus();
      }
      setState(() => _osdVisible = false);
    });
  }

  void _setOsFullscreen(bool enabled, {bool directFromGuide = false}) {
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    final win = WindowManager.instance.getCurrent();
    if (win != null) {
      win.isFullScreen = enabled;
    }
    if (mounted) {
      setState(() {
        _isOsFullscreen = enabled;
        _enteredOsFullscreenDirectlyFromGuide = enabled && directFromGuide;
      });
    }
  }

  void _toggleOsFullscreen() {
    _setOsFullscreen(!_isOsFullscreen, directFromGuide: false);
    _kickOsdTimer();
  }

  /// 1-click jump from Guide/Mini-player straight into real Monitor Fullscreen.
  void _enterMonitorFullscreenFromGuide() {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    if (ref.read(kromaControllerProvider).playingChannel == null) return;
    ctrl.toggleGuide(false);
    _setOsFullscreen(true, directFromGuide: true);
    _kickOsdTimer();
  }

  void _openPlaylistDialog() {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => const Center(
        child: Material(
          color: Colors.transparent,
          child: PlaylistSetupDialog(isFirstRun: false),
        ),
      ),
    );
  }

  void _openShortcutsDialog() {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.7),
      builder: (ctx) => Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 560,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AppColors.bgSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderStrong),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.65),
                  blurRadius: 30,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.keyboard_rounded,
                      color: AppColors.accentCyan,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Atajos de teclado',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const Divider(color: AppColors.borderSubtle, height: 22),
                const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'EN LA GUÍA',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                              color: AppColors.accentCyan,
                            ),
                          ),
                          SizedBox(height: 10),
                          _ShortcutLine('↑ / ↓', 'Mover por canales o categorías'),
                          _ShortcutLine('← / →', 'Categorías ↔ Canales ↔ EPG'),
                          _ShortcutLine('Enter', '1º reproduce · 2º solo vídeo'),
                          _ShortcutLine('RePág / AvPág', 'Saltar 8 canales rápido'),
                          _ShortcutLine('1 / 2 / 3', 'TV · Películas · Series'),
                          _ShortcutLine('S', 'Añadir / quitar favorito'),
                          _ShortcutLine('F', 'Búsqueda global'),
                        ],
                      ),
                    ),
                    SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'VIENDO VÍDEO',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                              color: AppColors.accentCyan,
                            ),
                          ),
                          SizedBox(height: 10),
                          _ShortcutLine('↑ / ↓', 'Zapping TV (o Volumen en VOD)'),
                          _ShortcutLine('← / →', 'Volumen TV (o ±10s en VOD)'),
                          _ShortcutLine('Espacio', 'Pausar / reanudar'),
                          _ShortcutLine('M', 'Silenciar / activar sonido'),
                          _ShortcutLine('G / Enter', 'Mostrar u ocultar guía'),
                          _ShortcutLine('F11 / Doble clic', 'Pantalla completa monitor'),
                          _ShortcutLine('Esc', 'Salir pantalla completa / guía'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool get _isTextInputFocused {
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// Unified Back / Escape handler for both Desktop Escape and Fire TV / Android TV Back button.
  bool _handleBackAction({required bool fromSystemBack}) {
    final state = ref.read(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (state.isSearchOpen) {
      ctrl.toggleSearch(false);
      return true;
    }
    if (_isTextInputFocused) {
      FocusManager.instance.primaryFocus?.unfocus();
      return true;
    }
    if (_headerBarNode.hasFocus) {
      if (state.activeSection == AppSection.live) {
        _focusLiveGuide();
      } else {
        _focusFirstVodChild();
      }
      return true;
    }
    if (_isOsFullscreen) {
      final backToGuide = _enteredOsFullscreenDirectlyFromGuide;
      _setOsFullscreen(false);
      if (backToGuide && !state.isGuideOpen) {
        ctrl.toggleGuide(true);
      }
      _kickOsdTimer();
      return true;
    }
    if (!state.isGuideOpen) {
      if (_osdBarNode.hasFocus) {
        _dismissOsdControls();
        return true;
      }
      ctrl.toggleGuide(true);
      return true;
    }
    if (state.activeSection == AppSection.movies && state.movieExplorerOpen) {
      ctrl.closeMovieExplorer();
      return true;
    }
    if (state.activeSection == AppSection.series && state.seriesExplorerOpen) {
      ctrl.closeSeriesExplorer();
      return true;
    }
    if (fromSystemBack && state.activeSection != AppSection.live) {
      ctrl.setActiveSection(AppSection.live);
      return true;
    }
    if (fromSystemBack &&
        state.activeSection == AppSection.live &&
        state.focusZone == GuideFocusZone.epg) {
      ctrl.setFocusZone(GuideFocusZone.channels);
      return true;
    }
    if (fromSystemBack &&
        state.activeSection == AppSection.live &&
        state.focusZone == GuideFocusZone.channels &&
        !state.isSidebarCollapsed) {
      ctrl.setFocusZone(GuideFocusZone.categories);
      return true;
    }
    if (!fromSystemBack &&
        state.activeSection == AppSection.live &&
        state.playingChannel != null) {
      ctrl.toggleGuide(false);
      _kickOsdTimer();
      return true;
    }
    if (fromSystemBack) {
      final now = DateTime.now();
      if (_lastBackPressAt != null &&
          now.difference(_lastBackPressAt!) < const Duration(seconds: 2)) {
        SystemNavigator.pop();
        return true;
      }
      _lastBackPressAt = now;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Pulsa Atrás otra vez para salir de KromaTV'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return true;
    }
    return false;
  }

  /// Global shortcuts handled at the PlayerScreen root Focus node (AFTER child Focus
  /// nodes like Live TV Guide, Header Bar, Video Surface, or OSD have had first refusal).
  /// Because this runs inside Flutter's FocusManager, returning [KeyEventResult.handled]
  /// stops propagation completely and prevents DirectionalFocusIntent from stealing focus.
  KeyEventResult _handleRootKeyEvent(FocusNode node, KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return KeyEventResult.ignored;

    final state = ref.read(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final key = event.logicalKey;
    final isRepeat = event is KeyRepeatEvent;

    if (state.isSearchOpen) {
      if (key == LogicalKeyboardKey.escape && !isRepeat) {
        ctrl.toggleSearch(false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_isTextInputFocused) {
      if (key == LogicalKeyboardKey.escape && !isRepeat) {
        FocusManager.instance.primaryFocus?.unfocus();
        if (state.isGuideOpen && state.activeSection == AppSection.live) {
          _focusLiveGuide();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (!state.hasPlaylists) return KeyEventResult.ignored;

    final altPressed = HardwareKeyboard.instance.isAltPressed;
    final ctrlPressed = HardwareKeyboard.instance.isControlPressed;

    if (_isMenuKey(key) && !isRepeat) {
      if (!state.isGuideOpen) {
        if (_osdBarNode.hasFocus) {
          _dismissOsdControls();
        } else {
          _openAndFocusOsd();
        }
      } else if (_headerBarNode.hasFocus) {
        if (state.activeSection == AppSection.live) {
          _focusLiveGuide();
        } else {
          _focusFirstVodChild();
        }
      } else {
        _focusHeaderBar();
      }
      return KeyEventResult.handled;
    }

    if ((key == LogicalKeyboardKey.f11 ||
            (altPressed && key == LogicalKeyboardKey.enter)) &&
        !isRepeat) {
      _toggleOsFullscreen();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.f1 && !isRepeat) {
      _openShortcutsDialog();
      return KeyEventResult.handled;
    }

    if ((key == LogicalKeyboardKey.keyF ||
            (ctrlPressed && key == LogicalKeyboardKey.keyF)) &&
        !isRepeat) {
      ctrl.toggleSearch(true);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.keyM && !isRepeat) {
      ctrl.toggleMute();
      _kickOsdTimer();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.keyS && !isRepeat) {
      ctrl.toggleFavoriteActive();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.digit1 && !isRepeat) {
      ctrl.setActiveSection(AppSection.live);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusLiveGuide();
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit2 && !isRepeat) {
      ctrl.setActiveSection(AppSection.movies);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusFirstVodChild();
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit3 && !isRepeat) {
      ctrl.setActiveSection(AppSection.series);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusFirstVodChild();
      });
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.keyG && !isRepeat) {
      if (state.hasActivePlayback) {
        ctrl.toggleGuide();
        _kickOsdTimer();
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.escape && !isRepeat) {
      return _handleBackAction(fromSystemBack: false)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    // If user clicked blank VOD area so nothing in VOD/Header has focus, first arrow enters VOD
    if (state.isGuideOpen &&
        state.activeSection != AppSection.live &&
        !_vodBodyNode.hasFocus &&
        !_headerBarNode.hasFocus &&
        (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      if (_focusFirstVodChild()) {
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  KeyEventResult _handleHeaderKeyEvent(FocusNode node, KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final state = ref.read(kromaControllerProvider);
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowDown && state.isGuideOpen) {
      if (state.activeSection == AppSection.live) {
        _focusLiveGuide();
        return KeyEventResult.handled;
      }
      if (_focusFirstVodChild()) {
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Handles ALL Live TV 3-column guide keys (Categories | Channels | EPG) directly
  /// inside FocusManager so Flutter's DirectionalFocusIntent can NEVER steal focus
  /// up into TopHeaderBar on ↑ / ↓ / ← / →.
  KeyEventResult _handleLiveGuideKeyEvent(FocusNode node, KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_isTextInputFocused) return KeyEventResult.ignored;

    final state = ref.read(kromaControllerProvider);
    if (!state.hasPlaylists ||
        !state.isGuideOpen ||
        state.activeSection != AppSection.live ||
        state.isSearchOpen) {
      return KeyEventResult.ignored;
    }

    final ctrl = ref.read(kromaControllerProvider.notifier);
    final key = event.logicalKey;
    final isRepeat = event is KeyRepeatEvent;

    if (key == LogicalKeyboardKey.tab && !isRepeat) {
      ctrl.cycleLiveFocusColumn();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      ctrl.navigateGuideVertical(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      ctrl.navigateGuideVertical(-1);
      return KeyEventResult.handled;
    }
    if (_isChannelDown(key) || _isFastForward(key)) {
      ctrl.navigateGuideVertical(8);
      return KeyEventResult.handled;
    }
    if (_isChannelUp(key) || _isRewind(key)) {
      ctrl.navigateGuideVertical(-8);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      final openHeader = ctrl.navigateGuideHorizontal(-1);
      if (openHeader && !isRepeat) {
        _focusHeaderBar();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      ctrl.navigateGuideHorizontal(1);
      return KeyEventResult.handled;
    }
    if (_isSelectKey(key) && !isRepeat) {
      ctrl.confirmGuideSelection();
      return KeyEventResult.handled;
    }
    if (_isPlayPauseKey(key) && !isRepeat) {
      ctrl.togglePlayPause();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleOsdKeyEvent(FocusNode node, KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final isRepeat = event is KeyRepeatEvent;

    _kickOsdTimer(duration: const Duration(seconds: 6));
    if (key == LogicalKeyboardKey.arrowUp && !isRepeat) {
      _dismissOsdControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    if (_isPlayPauseKey(key) && !isRepeat && key != LogicalKeyboardKey.space) {
      ref.read(kromaControllerProvider.notifier).togglePlayPause();
      return KeyEventResult.handled;
    }
    // Let Flutter move ← / → and activate Enter / OK cleanly across OSD buttons & Audio/Subtitles menus
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleVideoKeyEvent(FocusNode node, KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // When OSD controls bar holds focus, let OSD & Flutter directional traversal handle arrows/Enter
    if (_osdBarNode.hasFocus) return KeyEventResult.ignored;

    final state = ref.read(kromaControllerProvider);
    if (!state.hasPlaylists || state.isGuideOpen || state.isSearchOpen) {
      return KeyEventResult.ignored;
    }

    final ctrl = ref.read(kromaControllerProvider.notifier);
    final key = event.logicalKey;
    final isRepeat = event is KeyRepeatEvent;

    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.numpadAdd) {
      ctrl.adjustVolume(5);
      _kickOsdTimer();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      ctrl.adjustVolume(-5);
      _kickOsdTimer();
      return KeyEventResult.handled;
    }

    if (state.isPlayingVod) {
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp) {
        if (!isRepeat) {
          _openAndFocusOsd();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        ctrl.seekRelative(const Duration(seconds: 10));
        _kickOsdTimer();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        ctrl.seekRelative(const Duration(seconds: -10));
        _kickOsdTimer();
        return KeyEventResult.handled;
      }
      if (_isFastForward(key)) {
        ctrl.seekRelative(const Duration(seconds: 30));
        _kickOsdTimer();
        return KeyEventResult.handled;
      }
      if (_isRewind(key)) {
        ctrl.seekRelative(const Duration(seconds: -30));
        _kickOsdTimer();
        return KeyEventResult.handled;
      }
      if ((_isPlayPauseKey(key) || _isSelectKey(key)) && !isRepeat) {
        ctrl.togglePlayPause();
        _kickOsdTimer();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.arrowUp || _isChannelUp(key)) {
      if (!isRepeat) {
        ctrl.zapRelative(-1);
        _kickOsdTimer();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || _isChannelDown(key)) {
      if (!isRepeat) {
        ctrl.zapRelative(1);
        _kickOsdTimer();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      ctrl.adjustVolume(5);
      _kickOsdTimer();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      ctrl.adjustVolume(-5);
      _kickOsdTimer();
      return KeyEventResult.handled;
    }
    if (_isPlayPauseKey(key) && !isRepeat) {
      ctrl.togglePlayPause();
      _kickOsdTimer();
      return KeyEventResult.handled;
    }
    if (_isSelectKey(key) && !isRepeat) {
      ctrl.toggleGuide(true);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackAction(fromSystemBack: true);
        }
      },
      child: Focus(
        focusNode: _rootFocusNode,
        skipTraversal: true,
        onKeyEvent: _handleRootKeyEvent,
        child: Scaffold(
      backgroundColor: AppColors.bgVoid,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // MODE A: Full Dashboard (Live TV Guide | Movies Catalog | Series Catalog)
          if (state.hasPlaylists && state.isGuideOpen)
            Column(
              children: [
                TopHeaderBar(
                  headerFocusNode: _headerBarNode,
                  onHeaderKeyEvent: _handleHeaderKeyEvent,
                  liveTabFocusNode: _liveTabNode,
                  moviesTabFocusNode: _moviesTabNode,
                  seriesTabFocusNode: _seriesTabNode,
                  onOpenPlaylists: _openPlaylistDialog,
                  onOpenSearch: () => ctrl.toggleSearch(true),
                  onOpenShortcuts: _openShortcutsDialog,
                  onCheckUpdates: () => _checkForUpdates(manual: true),
                  availableUpdateVersion: _availableUpdate?.latestVersion,
                  isOsFullscreen: _isOsFullscreen,
                  onToggleOsFullscreen: _toggleOsFullscreen,
                ),
                Expanded(
                  child: switch (state.activeSection) {
                    AppSection.live => Focus(
                        focusNode: _liveGuideNode,
                        autofocus: true,
                        onKeyEvent: _handleLiveGuideKeyEvent,
                        child: Listener(
                          onPointerDown: (_) {
                            if (!_liveGuideNode.hasFocus) {
                              _focusLiveGuide();
                            }
                          },
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const GroupsSidebar(),
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final heroH = (constraints.maxHeight * 0.36)
                                        .clamp(168.0, 340.0);
                                    return Column(
                                      children: [
                                        HeroPreviewSection(
                                          height: heroH,
                                          onEnterMonitorFullscreen:
                                              _enterMonitorFullscreenFromGuide,
                                        ),
                                        EpgTimelineGrid(
                                          onOpenSearch: () =>
                                              ctrl.toggleSearch(true),
                                          onOpenPlaylists: _openPlaylistDialog,
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    AppSection.movies => Focus(
                        focusNode: _vodBodyNode,
                        canRequestFocus: false,
                        skipTraversal: true,
                        child: VodCatalogView(
                          isSeries: false,
                          onOpenPlaylists: _openPlaylistDialog,
                        ),
                      ),
                    AppSection.series => Focus(
                        focusNode: _vodBodyNode,
                        canRequestFocus: false,
                        skipTraversal: true,
                        child: VodCatalogView(
                          isSeries: true,
                          onOpenPlaylists: _openPlaylistDialog,
                        ),
                      ),
                  },
                ),
              ],
            ),

          // MODE B: Video Only (Windowed Theater OR OS Monitor Fullscreen)
          if (state.hasPlaylists && !state.isGuideOpen)
            Focus(
              focusNode: _videoSurfaceNode,
              autofocus: true,
              onKeyEvent: _handleVideoKeyEvent,
              child: MouseRegion(
                onHover: (_) => _kickOsdTimer(),
                child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: _kickOsdTimer,
                    onDoubleTap: _toggleOsFullscreen,
                    child: Container(
                      color: Colors.black,
                      child: state.hasActivePlayback
                          ? Video(
                              controller: ctrl.videoController,
                              controls: NoVideoControls,
                              fill: Colors.black,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  if (state.isBuffering && state.hasActivePlayback)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.bgVoid.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: AppColors.accentCyan,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              'Cargando ${state.playingVod?.cleanTitle ?? state.playingChannel?.name ?? ""}...',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (state.errorMessage != null)
                    Positioned(
                      top: 24,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.bgSurface.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color:
                                  AppColors.accentLive.withValues(alpha: 0.65),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.wifi_off_rounded,
                                color: AppColors.accentLive,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 460),
                                child: Text(
                                  state.errorMessage!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              TextButton(
                                onPressed: () {
                                  if (state.playingVod != null) {
                                    ctrl.playVod(state.playingVod!);
                                  } else if (state.playingChannel != null) {
                                    ctrl.playChannel(state.playingChannel!);
                                  }
                                },
                                child: const Text('Reintentar'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: OsdChannelBanner(
                      visible: _osdVisible,
                      isOsFullscreen: _isOsFullscreen,
                      onToggleOsFullscreen: _toggleOsFullscreen,
                      osdBarFocusNode: _osdBarNode,
                      playButtonFocusNode: _osdPlayButtonNode,
                      onOsdKeyEvent: _handleOsdKeyEvent,
                    ),
                  ),
                ],
              ),
              ),
            ),

          // Global Search Overlay
          if (state.isSearchOpen) const QuickSearchOverlay(),

          // First-run Onboarding when no playlists exist
          if (!state.isLoadingData && !state.hasPlaylists)
            Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(-0.4, -0.6),
                  radius: 1.4,
                  colors: [Color(0xFF102038), AppColors.bgVoid],
                ),
              ),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(24),
              child: const PlaylistSetupDialog(isFirstRun: true),
            ),

          // Non-intrusive Status Toast
          if (state.statusToast != null)
            Positioned(
              top: 64,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.bgElevated.withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.accentCyan.withValues(alpha: 0.55),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.55),
                          blurRadius: 16,
                        ),
                      ],
                    ),
                    child: Text(
                      state.statusToast!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      ),
      ),
    );
  }
}

class _ShortcutLine extends StatelessWidget {
  final String keys;
  final String description;

  const _ShortcutLine(this.keys, this.description);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.bgElevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.borderStrong),
            ),
            child: Text(
              keys,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.accentCyan,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              description,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
