import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/subtitle_settings.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/app_update_service.dart';
import '../../player/iptv_player_controller.dart';
import '../../player/osd_auto_hide.dart';
import '../onboarding/playlist_setup_dialog.dart';
import '../account/account_dialog.dart';
import '../home/unified_home_view.dart';
import '../sports/sports_tab_view.dart';
import '../updates/update_dialog.dart';
import '../vod/widgets/vod_catalog_view.dart';
import '../vod/widgets/vod_detail_dialogs.dart';
import '../vpn/vpn_control_dialog.dart';
import 'header_navigation.dart';
import 'widgets/channel_epg_guide_dialog.dart';
import 'widgets/epg_timeline_grid.dart';
import 'widgets/groups_sidebar.dart';
import 'widgets/hero_preview_section.dart';
import 'widgets/osd_channel_banner.dart';
import 'widgets/quick_search_overlay.dart';
import 'widgets/top_header_bar.dart';
import 'widgets/vod_segment_overlay.dart';
import 'widgets/volume_scroll_listener.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  final ValueChanged<EdgeInsets>? debugOnSubtitlePaddingApplied;

  const PlayerScreen({
    super.key,
    this.debugOnSubtitlePaddingApplied,
  });

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  static const MethodChannel _remoteChannel =
      MethodChannel('com.kromatv.kroma_tv/remote');
  static const Duration _backLongPressDuration = Duration(milliseconds: 480);

  late final OsdAutoHideController _osdAutoHide = OsdAutoHideController(
    onBeforeHide: _handleOsdBeforeHide,
  );
  ValueNotifier<bool> get _osdVisibleNotifier => _osdAutoHide.visible;
  bool _isOsFullscreen = false;
  bool _enteredOsFullscreenDirectlyFromGuide = false;
  Timer? _startupUpdateTimer;
  Timer? _backHoldTimer;
  bool _backKeyHeld = false;
  bool _backLongPressFired = false;
  AppReleaseInfo? _availableUpdate;
  bool _checkingUpdates = false;
  ListenerId? _windowListenerId;
  final FocusNode _rootFocusNode = FocusNode(debugLabel: 'PlayerRoot');
  final FocusNode _headerBarNode = FocusNode(debugLabel: 'HeaderBarGroup');
  final FocusNode _homeTabNode = FocusNode(debugLabel: 'HomeTab');
  final FocusNode _liveTabNode = FocusNode(debugLabel: 'LiveTab');
  final FocusNode _moviesTabNode = FocusNode(debugLabel: 'MoviesTab');
  final FocusNode _seriesTabNode = FocusNode(debugLabel: 'SeriesTab');
  final FocusNode _sportsTabNode = FocusNode(debugLabel: 'SportsTab');
  final FocusNode _homeBodyNode = FocusNode(debugLabel: 'HomeBodyGroup');
  final FocusNode _liveGuideNode = FocusNode(debugLabel: 'LiveGuideSurface');
  final FocusNode _sportsBodyNode = FocusNode(debugLabel: 'SportsBodyGroup');
  final FocusNode _moviesBodyNode = FocusNode(debugLabel: 'MoviesBodyGroup');
  final FocusNode _seriesBodyNode = FocusNode(debugLabel: 'SeriesBodyGroup');
  final HomeFocusHandle _homeFocusHandle = HomeFocusHandle();
  final VodCatalogFocusHandle _moviesFocusHandle = VodCatalogFocusHandle();
  final VodCatalogFocusHandle _seriesFocusHandle = VodCatalogFocusHandle();
  static const List<AppSection> _sectionOrder = [
    AppSection.home,
    AppSection.live,
    AppSection.sports,
    AppSection.movies,
    AppSection.series,
  ];
  final Set<AppSection> _visitedSections = <AppSection>{};
  final ValueNotifier<double> _headerScrollProgress =
      ValueNotifier<double>(0.0);
  final GlobalKey<VideoState> _videoKey = GlobalKey<VideoState>();
  final FocusNode _videoSurfaceNode = FocusNode(debugLabel: 'VideoSurface');
  final FocusNode _osdBarNode = FocusNode(debugLabel: 'OsdControlsBar');
  final FocusNode _osdTitleNode = FocusNode(debugLabel: 'OsdTitle');
  final FocusNode _osdFirstControlNode =
      FocusNode(debugLabel: 'OsdFirstControl');
  final FocusNode _osdPlayButtonNode = FocusNode(debugLabel: 'OsdPlayButton');
  final FocusNode _skipIntroFocusNode = FocusNode(debugLabel: 'SkipIntroBtn');
  final FocusNode _nextEpisodeFocusNode =
      FocusNode(debugLabel: 'NextEpisodeBtn');
  bool _wasSkipIntroVisible = false;
  bool _wasNextEpisodeVisible = false;
  bool _initialHomeFocusApplied = false;
  DateTime? _lastBackPressAt;

  void _handleVodSegmentVisibilityChanged({
    required bool showSkipIntro,
    required bool showNextEpisode,
  }) {
    final skipIntroAppeared = showSkipIntro && !_wasSkipIntroVisible;
    final nextEpAppeared = showNextEpisode && !_wasNextEpisodeVisible;
    final overlayDisappeared =
        (_wasSkipIntroVisible && !showSkipIntro) ||
            (_wasNextEpisodeVisible && !showNextEpisode);
    _wasSkipIntroVisible = showSkipIntro;
    _wasNextEpisodeVisible = showNextEpisode;

    if (skipIntroAppeared || nextEpAppeared || overlayDisappeared) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ref.read(kromaControllerProvider).isGuideOpen) return;
        final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
        if (!isCurrent) return;
        if (nextEpAppeared &&
            !_osdBarNode.hasFocus &&
            _nextEpisodeFocusNode.canRequestFocus) {
          _nextEpisodeFocusNode.requestFocus();
        } else if (skipIntroAppeared &&
            !_osdBarNode.hasFocus &&
            _skipIntroFocusNode.canRequestFocus) {
          _skipIntroFocusNode.requestFocus();
        } else if (overlayDisappeared &&
            !showSkipIntro &&
            !showNextEpisode &&
            !_osdBarNode.hasFocus &&
            !_videoSurfaceNode.hasFocus &&
            _videoSurfaceNode.canRequestFocus) {
          _videoSurfaceNode.requestFocus();
        }
      });
    }
  }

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

  void _syncSubtitlePadding() {
    if (!mounted) return;
    final s = ref.read(kromaControllerProvider);
    final next = s.subtitleSettings.effectivePadding(
      isVod: s.playingVod != null,
      osdVisible: _osdVisibleNotifier.value,
      osdBottomClearance: SubtitleSettings.desktopOsdBottomClearance,
    );
    _videoKey.currentState?.setSubtitleViewPadding(next);
    widget.debugOnSubtitlePaddingApplied?.call(next);
  }

  @override
  void initState() {
    super.initState();
    _osdVisibleNotifier.addListener(_syncSubtitlePadding);
    _kickOsdTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncSubtitlePadding());
    _headerBarNode.addListener(_onHeaderFocusChanged);
    _requestInitialHomeFocusIfNeeded();
    _startupUpdateTimer = Timer(
      const Duration(seconds: 6),
      () => _checkForUpdates(manual: false),
    );
    if (Platform.isAndroid) {
      _remoteChannel.setMethodCallHandler((call) async {
        if (call.method == 'onBackLongPress') {
          await _handleLongPressBack();
        }
      });
    }
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      try {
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
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _osdVisibleNotifier.removeListener(_syncSubtitlePadding);
    _headerBarNode.removeListener(_onHeaderFocusChanged);
    if (_windowListenerId != null) {
      try {
        WindowManager.instance.removeListener(_windowListenerId!);
      } catch (_) {}
    }
    if (Platform.isAndroid) {
      _remoteChannel.setMethodCallHandler(null);
    }
    _osdAutoHide.dispose();
    _startupUpdateTimer?.cancel();
    _backHoldTimer?.cancel();
    _rootFocusNode.dispose();
    _headerBarNode.dispose();
    _homeTabNode.dispose();
    _liveTabNode.dispose();
    _moviesTabNode.dispose();
    _seriesTabNode.dispose();
    _sportsTabNode.dispose();
    _homeBodyNode.dispose();
    _liveGuideNode.dispose();
    _sportsBodyNode.dispose();
    _moviesBodyNode.dispose();
    _seriesBodyNode.dispose();
    _headerScrollProgress.dispose();
    _videoSurfaceNode.dispose();
    _osdBarNode.dispose();
    _osdTitleNode.dispose();
    _osdFirstControlNode.dispose();
    _osdPlayButtonNode.dispose();
    _skipIntroFocusNode.dispose();
    _nextEpisodeFocusNode.dispose();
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
        final first = _osdBarNode.descendants
            .where((n) => n.canRequestFocus && !n.skipTraversal)
            .firstOrNull;
        first?.requestFocus();
      }
    });
  }

  void _dismissOsdControls() {
    _videoSurfaceNode.requestFocus();
    if (mounted) {
      _osdAutoHide.hide();
    }
  }

  bool _handleOsdBeforeHide() {
    if (!mounted) return false;
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (!isCurrent) {
      _kickOsdTimer(duration: const Duration(seconds: 6));
      return false;
    }
    if (_osdBarNode.hasFocus) {
      _videoSurfaceNode.requestFocus();
    }
    return true;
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

  void _requestInitialHomeFocusIfNeeded() {
    if (_initialHomeFocusApplied) return;
    final current = ref.read(kromaControllerProvider);
    if (!current.hasPlaylists ||
        !current.isGuideOpen ||
        current.isLoadingData ||
        current.activeSection != AppSection.home) {
      return;
    }
    _initialHomeFocusApplied = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      final latest = ref.read(kromaControllerProvider);
      if (!latest.hasPlaylists ||
          !latest.isGuideOpen ||
          latest.activeSection != AppSection.home) {
        return;
      }
      if (_homeTabNode.canRequestFocus) {
        _homeTabNode.requestFocus();
      }
    });
  }

  void _focusHeaderBar() {
    final section = ref.read(kromaControllerProvider).activeSection;
    ref.read(kromaControllerProvider.notifier).enterHeaderFocus();
    switch (section) {
      case AppSection.home:
        _homeTabNode.requestFocus();
      case AppSection.live:
        _liveTabNode.requestFocus();
      case AppSection.movies:
        _moviesTabNode.requestFocus();
      case AppSection.series:
        _seriesTabNode.requestFocus();
      case AppSection.sports:
        _sportsTabNode.requestFocus();
    }
  }

  FocusNode _bodyFocusNodeForSection(AppSection section) {
    return switch (section) {
      AppSection.home => _homeBodyNode,
      AppSection.live => _liveGuideNode,
      AppSection.sports => _sportsBodyNode,
      AppSection.movies => _moviesBodyNode,
      AppSection.series => _seriesBodyNode,
    };
  }

  void _focusLiveGuide() {
    _liveGuideNode.requestFocus();
    ref.read(kromaControllerProvider.notifier).leaveHeaderFocus();
  }

  bool _focusFirstVodChild() {
    final section = ref.read(kromaControllerProvider).activeSection;
    final bodyNode = _bodyFocusNodeForSection(section);
    final allFocusable = bodyNode.descendants
        .where(
          (n) =>
              n is! FocusScopeNode &&
              n.canRequestFocus &&
              !n.skipTraversal &&
              n.context != null,
        )
        .toList();
    if (allFocusable.isEmpty) return false;
    final visible = allFocusable
        .where((n) => n.rect.width > 0 && n.rect.height > 0)
        .toList();
    if (visible.isNotEmpty) {
      visible.sort((a, b) {
        final dy = a.rect.top - b.rect.top;
        if (dy.abs() > 8.0) return dy < 0 ? -1 : 1;
        return a.rect.left.compareTo(b.rect.left);
      });
      visible.first.requestFocus();
      return true;
    }
    allFocusable.first.requestFocus();
    return true;
  }

  bool _focusActiveNonLiveBody() {
    final section = ref.read(kromaControllerProvider).activeSection;
    if (section == AppSection.home && _homeFocusHandle.focusHero()) {
      return true;
    }
    if (section == AppSection.movies && _moviesFocusHandle.focusHero()) {
      return true;
    }
    if (section == AppSection.series && _seriesFocusHandle.focusHero()) {
      return true;
    }
    return _focusFirstVodChild();
  }

  void _kickOsdTimer({
    Duration duration = const Duration(seconds: 4),
    bool fromHover = false,
  }) {
    _osdAutoHide.kick(
      duration: duration,
      fromHover: fromHover,
      force: !fromHover,
    );
  }

  void _setOsFullscreen(bool enabled, {bool directFromGuide = false}) {
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    try {
      final win = WindowManager.instance.getCurrent();
      if (win != null) {
        win.isFullScreen = enabled;
      }
    } catch (_) {}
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

  Future<void> _exitVideoPlayer() async {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    if (_isOsFullscreen) {
      _setOsFullscreen(false);
    }
    await ctrl.toggleGuide(true);
    if (!mounted) return;
    final section = ref.read(kromaControllerProvider).activeSection;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (section == AppSection.live) {
        _focusLiveGuide();
      } else {
        _focusActiveNonLiveBody();
      }
    });
  }

  Future<void> _handleLongPressBack() async {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final state = ref.read(kromaControllerProvider);
    if (!state.hasPlaylists || !state.isGuideOpen || !state.hasActivePlayback) {
      return;
    }
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final returned = await ctrl.returnToActivePlaybackFullscreen();
    if (!returned || !mounted) return;
    _kickOsdTimer(duration: const Duration(seconds: 3));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _videoSurfaceNode.requestFocus();
    });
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

  void _openMovieDetail(VodItem movie) {
    showDialog<void>(
      context: context,
      barrierColor: AppColors.canvas,
      builder: (_) => MovieDetailDialog(movie: movie),
    );
  }

  void _openSeriesDetail(SeriesSummary series) {
    showDialog<void>(
      context: context,
      barrierColor: AppColors.canvas,
      builder: (_) => SeriesDetailDialog(series: series),
    );
  }

  Future<void> _handleOsdTitleTap() async {
    final state = ref.read(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (state.playingVod != null) {
      final vod = state.playingVod!;
      if (vod.contentType == MediaContentType.series) {
        final summary = await ctrl.resolveSeriesForVodItem(vod);
        if (!mounted) return;
        _openSeriesDetail(summary);
      } else {
        _openMovieDetail(vod);
      }
      return;
    }

    final channel = state.playingChannel;
    if (channel != null) {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.72),
        builder: (_) => ChannelEpgGuideDialog(
          channel: channel,
          onOpenFullGuide: _exitVideoPlayer,
        ),
      );
    }
  }

  void _openShortcutsDialog() {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (ctx) => Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 600,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.hairlineStrong),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.68),
                  blurRadius: 32,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Atajos de teclado',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.25,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 19),
                      color: AppColors.inkSecondary,
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const Divider(color: AppColors.hairline, height: 22),
                const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'En la guía',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                          SizedBox(height: 12),
                          _ShortcutLine('↑ / ↓', 'Mover por canales o categorías'),
                          _ShortcutLine('← / →', 'Categorías, canales y EPG'),
                          _ShortcutLine('Enter', '1.º reproduce, 2.º solo vídeo'),
                          _ShortcutLine('RePág / AvPág', 'Saltar 8 canales'),
                          _ShortcutLine(
                            '1–5',
                            'Inicio, TV, Deportes, Películas y Series',
                          ),
                          _ShortcutLine('S', 'Añadir o quitar favorito'),
                          _ShortcutLine('F', 'Búsqueda global'),
                          _ShortcutLine(
                            'Esc',
                            'Subir a la barra superior',
                          ),
                          _ShortcutLine('Mantener Esc', 'Volver al canal en reproducción'),
                        ],
                      ),
                    ),
                    SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'En reproducción',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                          SizedBox(height: 12),
                          _ShortcutLine('↑ / ↓', 'Zapping TV o controles VOD'),
                          _ShortcutLine('← / →', 'Volumen TV o ±10s en VOD'),
                          _ShortcutLine('Rueda ratón', 'Subir o bajar volumen'),
                          _ShortcutLine('Enter', 'Mostrar controles'),
                          _ShortcutLine('Espacio', 'Pausar o reanudar'),
                          _ShortcutLine('M', 'Silenciar sonido'),
                          _ShortcutLine('G', 'Mostrar u ocultar guía'),
                          _ShortcutLine('F11 / Doble clic', 'Pantalla completa'),
                          _ShortcutLine('Esc', 'Volver a la guía / catálogo'),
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
    if (!state.isGuideOpen && _osdBarNode.hasFocus) {
      _dismissOsdControls();
      return true;
    }
    if (_isOsFullscreen) {
      final backToGuide = _enteredOsFullscreenDirectlyFromGuide;
      _setOsFullscreen(false);
      if (backToGuide && !state.isGuideOpen) {
        _exitVideoPlayer();
      } else {
        _kickOsdTimer();
      }
      return true;
    }
    if (!state.isGuideOpen) {
      _exitVideoPlayer();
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
    // From anywhere inside Live TV Guide, Movies, or Series: jump up to the
    // TV / Películas / Series top selector bar for intuitive section switching.
    if (!_headerBarNode.hasFocus) {
      _focusHeaderBar();
      return true;
    }
    // Already on top bar: on Desktop return focus to body; on Fire TV double-Back exits.
    if (!fromSystemBack) {
      if (state.activeSection == AppSection.live) {
        _focusLiveGuide();
      } else {
        _focusFirstVodChild();
      }
      return true;
    }
    if (fromSystemBack) {
      final now = DateTime.now();
      if (_lastBackPressAt != null &&
          now.difference(_lastBackPressAt!) < const Duration(seconds: 2)) {
        unawaited(() async {
          await ctrl.handleAppLifecycleState(AppLifecycleState.detached);
          SystemNavigator.pop();
        }());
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

    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final isBackKey =
        key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack;

    // Handle KeyUp for Escape/GoBack hold-to-return-to-channel detection
    if (event is KeyUpEvent) {
      if (isBackKey && _backKeyHeld) {
        _backHoldTimer?.cancel();
        final firedLong = _backLongPressFired;
        _backKeyHeld = false;
        _backLongPressFired = false;
        if (!firedLong) {
          _handleBackAction(fromSystemBack: key == LogicalKeyboardKey.goBack);
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final state = ref.read(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final isRepeat = event is KeyRepeatEvent;

    if (state.isSearchOpen) {
      if (isBackKey && !isRepeat) {
        ctrl.toggleSearch(false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_isTextInputFocused) {
      if (isBackKey && !isRepeat) {
        FocusManager.instance.primaryFocus?.unfocus();
        if (state.isGuideOpen && state.activeSection == AppSection.live) {
          _focusLiveGuide();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (!state.hasPlaylists) return KeyEventResult.ignored;

    // Escape (Windows) / GoBack (remote): hold 480ms while exploring to jump back
    // to the active channel in fill-window / fullscreen video mode; short press backs out.
    if (isBackKey) {
      final canHoldReturn = state.isGuideOpen && state.hasActivePlayback;
      if (canHoldReturn) {
        if (event is KeyDownEvent && !_backKeyHeld) {
          _backKeyHeld = true;
          _backLongPressFired = false;
          _backHoldTimer?.cancel();
          _backHoldTimer = Timer(_backLongPressDuration, () {
            if (!mounted || !_backKeyHeld) return;
            _backLongPressFired = true;
            _handleLongPressBack();
          });
        }
        return KeyEventResult.handled;
      }
      if (!isRepeat) {
        return _handleBackAction(
          fromSystemBack: key == LogicalKeyboardKey.goBack,
        )
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }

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
          _focusActiveNonLiveBody();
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
      ctrl.setActiveSection(AppSection.home);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusActiveNonLiveBody();
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit2 && !isRepeat) {
      ctrl.setActiveSection(AppSection.live);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusLiveGuide();
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit3 && !isRepeat) {
      ctrl.setActiveSection(AppSection.sports);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusFirstVodChild();
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit4 && !isRepeat) {
      ctrl.setActiveSection(AppSection.movies);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusActiveNonLiveBody();
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit5 && !isRepeat) {
      ctrl.setActiveSection(AppSection.series);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusActiveNonLiveBody();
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

    // If user clicked blank VOD area so nothing in VOD/Header has focus, first arrow enters VOD
    if (state.isGuideOpen &&
        state.activeSection != AppSection.live &&
        !_bodyFocusNodeForSection(state.activeSection).hasFocus &&
        !_headerBarNode.hasFocus &&
        (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      if (_focusActiveNonLiveBody()) {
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
    final primaryFocus = FocusManager.instance.primaryFocus;

    final sectionTabResult = handleHeaderSectionTabKeyEvent(
      event,
      primaryFocus: primaryFocus,
      homeTabNode: _homeTabNode,
      liveTabNode: _liveTabNode,
      moviesTabNode: _moviesTabNode,
      seriesTabNode: _seriesTabNode,
      sportsTabNode: _sportsTabNode,
      orderedTabs: [
        _homeTabNode,
        _liveTabNode,
        _sportsTabNode,
        _moviesTabNode,
        _seriesTabNode,
      ],
    );
    if (sectionTabResult == KeyEventResult.handled) {
      return sectionTabResult;
    }

    final headerHorizontalResult = handleHeaderHorizontalKeyEvent(
      event,
      headerNode: node,
      primaryFocus: primaryFocus,
    );
    if (headerHorizontalResult == KeyEventResult.handled) {
      return headerHorizontalResult;
    }

    if (key == LogicalKeyboardKey.arrowDown && state.isGuideOpen) {
      if (state.activeSection == AppSection.live) {
        _focusLiveGuide();
        return KeyEventResult.handled;
      }
      if (_focusActiveNonLiveBody()) {
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _handlePlaybackDirectionalKey(
    LogicalKeyboardKey key, {
    required bool isRepeat,
  }) {
    final state = ref.read(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (state.isPlayingVod) {
      if (key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowLeft) {
        ctrl.seekRelative(
          Duration(seconds: key == LogicalKeyboardKey.arrowRight ? 10 : -10),
        );
        _kickOsdTimer();
        return true;
      }
      return false;
    }

    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      if (!isRepeat) {
        // Up moves forward in channel list (1 -> 2), Down moves back (2 -> 1)
        ctrl.zapRelative(key == LogicalKeyboardKey.arrowUp ? 1 : -1);
        _kickOsdTimer();
      }
      return true;
    }
    return false;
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
    final state = ref.read(kromaControllerProvider);

    // When the VOD OSD menu is open and focused, let ←/→ navigate the OSD controls
    // instead of seeking the movie/series (seeking via ←/→ still works in _handleVideoKeyEvent
    // whenever the OSD menu is not open).
    if (!state.isPlayingVod &&
        _handlePlaybackDirectionalKey(key, isRepeat: isRepeat)) {
      return KeyEventResult.handled;
    }

    _kickOsdTimer(duration: const Duration(seconds: 6));
    if (key == LogicalKeyboardKey.arrowUp && !isRepeat) {
      if (_nextEpisodeFocusNode.canRequestFocus) {
        _nextEpisodeFocusNode.requestFocus();
      } else if (_skipIntroFocusNode.canRequestFocus) {
        _skipIntroFocusNode.requestFocus();
      } else {
        _dismissOsdControls();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (key == LogicalKeyboardKey.arrowLeft &&
        primaryFocus == _osdFirstControlNode) {
      _osdTitleNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight &&
        primaryFocus == _osdTitleNode) {
      _osdFirstControlNode.requestFocus();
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

    if (_handlePlaybackDirectionalKey(key, isRepeat: isRepeat)) {
      return KeyEventResult.handled;
    }

    if (_osdVisibleNotifier.value &&
        !_osdBarNode.hasFocus &&
        (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.arrowUp)) {
      if (!isRepeat) _openAndFocusOsd();
      return KeyEventResult.handled;
    }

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
      if (_isSelectKey(key) && !isRepeat) {
        _openAndFocusOsd();
        return KeyEventResult.handled;
      }
      if (_isPlayPauseKey(key) && !isRepeat) {
        ctrl.togglePlayPause();
        _kickOsdTimer();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_isChannelUp(key)) {
      if (!isRepeat) {
        ctrl.zapRelative(1);
        _kickOsdTimer();
      }
      return KeyEventResult.handled;
    }
    if (_isChannelDown(key)) {
      if (!isRepeat) {
        ctrl.zapRelative(-1);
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
      _openAndFocusOsd();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final layout = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          hasPlaylists: s.hasPlaylists,
          isGuideOpen: s.isGuideOpen,
          isLoadingData: s.isLoadingData,
          activeSection: s.activeSection,
          movieExplorerOpen: s.movieExplorerOpen,
          seriesExplorerOpen: s.seriesExplorerOpen,
          moviesTotalCount: s.moviesTotalCount,
          seriesTotalCount: s.seriesTotalCount,
          isSearchOpen: s.isSearchOpen,
          pendingSearchQuery: s.pendingSearchQuery,
          pendingSearchLiveOnly: s.pendingSearchLiveOnly,
          hasActivePlayback: s.hasActivePlayback,
          isPlayingVod: s.playingVod != null,
          subtitleSettings: s.subtitleSettings,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    ref.listen<({EdgeInsets padding, bool isVod, bool isGuideOpen})>(
      kromaControllerProvider.select(
        (s) => (
          padding: s.subtitleSettings.padding,
          isVod: s.playingVod != null,
          isGuideOpen: s.isGuideOpen,
        ),
      ),
      (previous, next) {
        if (previous != next) {
          _syncSubtitlePadding();
          if (previous?.isGuideOpen == true && !next.isGuideOpen) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _syncSubtitlePadding();
            });
          }
        }
      },
    );
    ref.listen<
      ({
        bool hasPlaylists,
        bool isLoadingData,
        AppSection activeSection,
        bool movieExplorerOpen,
        bool seriesExplorerOpen,
      })
    >(
      kromaControllerProvider.select(
        (s) => (
          hasPlaylists: s.hasPlaylists,
          isLoadingData: s.isLoadingData,
          activeSection: s.activeSection,
          movieExplorerOpen: s.movieExplorerOpen,
          seriesExplorerOpen: s.seriesExplorerOpen,
        ),
      ),
      (previous, next) {
        if (previous?.activeSection != next.activeSection ||
            previous?.movieExplorerOpen != next.movieExplorerOpen ||
            previous?.seriesExplorerOpen != next.seriesExplorerOpen) {
          if (_headerScrollProgress.value != 0.0) {
            _headerScrollProgress.value = 0.0;
          }
        }
        if (next.hasPlaylists &&
            !next.isLoadingData &&
            next.activeSection == AppSection.home) {
          _requestInitialHomeFocusIfNeeded();
        }
      },
    );
    ref.listen<bool>(
      kromaControllerProvider
          .select((s) => s.hasActivePlayback && !s.isGuideOpen),
      (previous, isVideoMode) {
        if (isVideoMode && previous != true) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
            _openAndFocusOsd();
          });
        }
      },
    );

    if (layout.isGuideOpen && (_wasSkipIntroVisible || _wasNextEpisodeVisible)) {
      _wasSkipIntroVisible = false;
      _wasNextEpisodeVisible = false;
    }

    final overlayTopBar = layout.activeSection == AppSection.home ||
        (layout.activeSection == AppSection.movies &&
            !layout.movieExplorerOpen &&
            layout.moviesTotalCount > 0) ||
        (layout.activeSection == AppSection.series &&
            !layout.seriesExplorerOpen &&
            layout.seriesTotalCount > 0);

    final topHeader = TopHeaderBar(
      headerFocusNode: _headerBarNode,
      onHeaderKeyEvent: _handleHeaderKeyEvent,
      homeTabFocusNode: _homeTabNode,
      liveTabFocusNode: _liveTabNode,
      moviesTabFocusNode: _moviesTabNode,
      seriesTabFocusNode: _seriesTabNode,
      sportsTabFocusNode: _sportsTabNode,
      onOpenPlaylists: _openPlaylistDialog,
      onOpenSearch: () => ctrl.toggleSearch(true),
      onOpenShortcuts: _openShortcutsDialog,
      onOpenVpnSettings: () => VpnControlDialog.show(context),
      onOpenAccount: () => AccountDialog.show(context),
      onCheckUpdates: () => _checkForUpdates(manual: true),
      availableUpdateVersion: _availableUpdate?.latestVersion,
      isOsFullscreen: _isOsFullscreen,
      onToggleOsFullscreen: _toggleOsFullscreen,
      overlayOnHero: overlayTopBar,
      scrollProgress: overlayTopBar ? _headerScrollProgress : null,
    );

    _visitedSections.add(layout.activeSection);
    final moviesOverlayInset =
        (!layout.movieExplorerOpen && layout.moviesTotalCount > 0) ? 56.0 : 0.0;
    final seriesOverlayInset =
        (!layout.seriesExplorerOpen && layout.seriesTotalCount > 0)
            ? 56.0
            : 0.0;

    final sectionBody = IndexedStack(
      index: _sectionOrder.indexOf(layout.activeSection),
      children: [
        if (_visitedSections.contains(AppSection.home))
          ExcludeFocus(
            excluding: layout.activeSection != AppSection.home,
            child: Focus(
              focusNode: _homeBodyNode,
              canRequestFocus: false,
              skipTraversal: true,
              child: UnifiedHomeView(
                isMobile: false,
                topOverlayInset: 56.0,
                focusHandle: _homeFocusHandle,
                onFocusHeader: _focusHeaderBar,
                onPlayChannel: (ch) {
                  unawaited(
                    ctrl.playChannel(ch, keepGuideOpen: false),
                  );
                  _kickOsdTimer();
                },
                onSearchChannel: (query) =>
                    ctrl.openSearchWithQuery(query, liveOnly: true),
                onSelectMovie: (movie) {
                  showDialog<void>(
                    context: context,
                    barrierColor: AppColors.canvas,
                    builder: (_) => MovieDetailDialog(movie: movie),
                  );
                },
                onSelectSeries: (series) {
                  showDialog<void>(
                    context: context,
                    barrierColor: AppColors.canvas,
                    builder: (_) => SeriesDetailDialog(series: series),
                  );
                },
                onResumeVod: (vod) {
                  unawaited(() async {
                    if (vod.contentType == MediaContentType.series) {
                      final summary = await ctrl.resolveSeriesForVodItem(vod);
                      final repo = ref.read(iptvRepositoryProvider);
                      List<VodItem> episodes = const [];
                      try {
                        episodes = await repo.getEpisodesForSeries(
                          summary.seriesName,
                          playlistId: summary.playlistId,
                          seriesSummary: summary,
                        );
                      } catch (_) {}
                      await ctrl.playVod(
                        vod,
                        seriesEpisodes: episodes,
                        startFromBeginning: false,
                      );
                    } else {
                      await ctrl.playVod(
                        vod,
                        startFromBeginning: false,
                      );
                    }
                    if (mounted) _kickOsdTimer();
                  }());
                },
                onSeeAllSports: () => ctrl.setActiveSection(AppSection.sports),
                onSeeAllTv: () => ctrl.setActiveSection(AppSection.live),
                onSeeAllMovies: () => ctrl.setActiveSection(AppSection.movies),
                onSeeAllSeries: () => ctrl.setActiveSection(AppSection.series),
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        if (_visitedSections.contains(AppSection.live))
          ExcludeFocus(
            excluding: layout.activeSection != AppSection.live,
            child: Focus(
              focusNode: _liveGuideNode,
              autofocus: layout.activeSection == AppSection.live,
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
                          final heroH =
                              (constraints.maxHeight * 0.42).clamp(196.0, 405.0);
                          return Column(
                            children: [
                              HeroPreviewSection(
                                height: heroH,
                                onEnterMonitorFullscreen:
                                    _enterMonitorFullscreenFromGuide,
                              ),
                              const EpgTimelineGrid(),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        if (_visitedSections.contains(AppSection.sports))
          ExcludeFocus(
            excluding: layout.activeSection != AppSection.sports,
            child: Focus(
              focusNode: _sportsBodyNode,
              canRequestFocus: false,
              skipTraversal: true,
              child: SportsTabView(
                isMobile: false,
                isActive: layout.activeSection == AppSection.sports,
                onFocusHeader: _focusHeaderBar,
                onPlayChannel: (ch) {
                  unawaited(
                    ctrl.playChannel(ch, keepGuideOpen: false),
                  );
                  _kickOsdTimer();
                },
                onSearchChannel: (query) =>
                    ctrl.openSearchWithQuery(query, liveOnly: true),
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        if (_visitedSections.contains(AppSection.movies))
          ExcludeFocus(
            excluding: layout.activeSection != AppSection.movies,
            child: Focus(
              focusNode: _moviesBodyNode,
              canRequestFocus: false,
              skipTraversal: true,
              child: VodCatalogView(
                isSeries: false,
                topOverlayInset: moviesOverlayInset,
                focusHandle: _moviesFocusHandle,
                onFocusHeader: _focusHeaderBar,
                onOpenPlaylists: _openPlaylistDialog,
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        if (_visitedSections.contains(AppSection.series))
          ExcludeFocus(
            excluding: layout.activeSection != AppSection.series,
            child: Focus(
              focusNode: _seriesBodyNode,
              canRequestFocus: false,
              skipTraversal: true,
              child: VodCatalogView(
                isSeries: true,
                topOverlayInset: seriesOverlayInset,
                focusHandle: _seriesFocusHandle,
                onFocusHeader: _focusHeaderBar,
                onOpenPlaylists: _openPlaylistDialog,
              ),
            ),
          )
        else
          const SizedBox.shrink(),
      ],
    );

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
        child: FocusScope(
          autofocus: true,
          child: Scaffold(
      backgroundColor: AppColors.canvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // MODE A: Full Dashboard (Live TV Guide | Movies Catalog | Series Catalog)
          // Keep one stable Stack structure across overlay/solid header modes so
          // switching tabs never unmounts TopHeaderBar or detaches its FocusNodes.
          if (layout.hasPlaylists && layout.isGuideOpen)
            Stack(
              key: const Key('player_overlay_header_stack'),
              fit: StackFit.expand,
              children: [
                Positioned(
                  top: overlayTopBar ? 0.0 : 56.0,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (overlayTopBar &&
                          notification.depth == 0 &&
                          notification.metrics.axis == Axis.vertical &&
                          (notification is ScrollUpdateNotification ||
                              notification is ScrollEndNotification)) {
                        final next = (notification.metrics.pixels / 64.0)
                            .clamp(0.0, 1.0);
                        if ((next - _headerScrollProgress.value).abs() >
                                0.005 ||
                            (next == 0.0 &&
                                _headerScrollProgress.value != 0.0) ||
                            (next == 1.0 &&
                                _headerScrollProgress.value != 1.0)) {
                          _headerScrollProgress.value = next;
                        }
                      }
                      return false;
                    },
                    child: sectionBody,
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: topHeader,
                ),
              ],
            ),

          // MODE B: Video Only (Windowed Theater OR OS Monitor Fullscreen)
          if (layout.hasPlaylists && !layout.isGuideOpen)
            Focus(
              focusNode: _videoSurfaceNode,
              autofocus: true,
              onKeyEvent: _handleVideoKeyEvent,
              child: VolumeScrollListener(
                enabled: layout.hasActivePlayback && !layout.isSearchOpen,
                onVolumeDelta: (delta) {
                  ctrl.adjustVolume(delta);
                  _kickOsdTimer();
                },
                child: MouseRegion(
                  onHover: (_) => _kickOsdTimer(fromHover: true),
                  child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: _kickOsdTimer,
                    onDoubleTap: _toggleOsFullscreen,
                    child: Container(
                      color: Colors.black,
                      child: layout.hasActivePlayback && ctrl.hasVideoController
                          ? RepaintBoundary(
                              child: Video(
                                key: _videoKey,
                                controller: ctrl.videoController,
                                controls: NoVideoControls,
                                fill: Colors.black,
                                subtitleViewConfiguration: layout.subtitleSettings
                                    .toSubtitleViewConfiguration(
                                  isVod: layout.isPlayingVod,
                                  osdVisible: _osdVisibleNotifier.value,
                                  osdBottomClearance:
                                      SubtitleSettings.desktopOsdBottomClearance,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  const _PlayerBufferingOverlay(),
                  const _PlayerErrorBanner(),
                  ValueListenableBuilder<bool>(
                    valueListenable: _osdVisibleNotifier,
                    builder: (context, osdVisible, _) =>
                        _PlayerVodSegmentLayer(
                      osdVisible: osdVisible,
                      skipIntroFocusNode: _skipIntroFocusNode,
                      nextEpisodeFocusNode: _nextEpisodeFocusNode,
                      onSkipIntro: ctrl.skipIntro,
                      onNextEpisode: ctrl.playNextEpisode,
                      onMoveDownToOsd: _openAndFocusOsd,
                      onVisibilityChanged: _handleVodSegmentVisibilityChanged,
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _osdVisibleNotifier,
                      builder: (context, osdVisible, _) => OsdTopBackBar(
                        visible: osdVisible,
                        onBack: _exitVideoPlayer,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _osdVisibleNotifier,
                      builder: (context, osdVisible, _) => OsdChannelBanner(
                        visible: osdVisible,
                        isOsFullscreen: _isOsFullscreen,
                        onToggleOsFullscreen: _toggleOsFullscreen,
                        onTitleTap: _handleOsdTitleTap,
                        osdBarFocusNode: _osdBarNode,
                        titleFocusNode: _osdTitleNode,
                        firstControlFocusNode: _osdFirstControlNode,
                        playButtonFocusNode: _osdPlayButtonNode,
                        onOsdKeyEvent: _handleOsdKeyEvent,
                      ),
                    ),
                  ),
                ],
              ),
              ),
              ),
            ),

          // Global Search Overlay
          if (layout.isSearchOpen)
            QuickSearchOverlay(
              initialQuery: layout.pendingSearchQuery,
              initialLiveTab: layout.pendingSearchLiveOnly,
              onOpenMovieDetail: _openMovieDetail,
              onOpenSeriesDetail: _openSeriesDetail,
            ),

          // First-run Onboarding when no playlists exist
          if (!layout.isLoadingData && !layout.hasPlaylists)
            Container(
              color: AppColors.canvas,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(24),
              child: const PlaylistSetupDialog(isFirstRun: true),
            ),

          // Non-intrusive Status Toast (isolated via ref.select)
          const _PlayerStatusToast(),
        ],
      ),
      ),
      ),
      ),
    );
  }
}

class _PlayerBufferingOverlay extends ConsumerWidget {
  const _PlayerBufferingOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final buf = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          show: s.isBuffering && s.hasActivePlayback,
          label: s.playingVod?.cleanTitle ?? s.playingChannel?.name ?? '',
        ),
      ),
    );
    if (!buf.show) return const SizedBox.shrink();
    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 11,
              ),
              decoration: BoxDecoration(
                color: AppColors.canvas.withValues(alpha: 0.84),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Cargando ${buf.label}...',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerErrorBanner extends ConsumerWidget {
  const _PlayerErrorBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final err = ref.watch(
      kromaControllerProvider.select((s) => s.errorMessage),
    );
    if (err == null) return const SizedBox.shrink();
    final ctrl = ref.read(kromaControllerProvider.notifier);
    return Positioned(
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
            color: AppColors.surface.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: AppColors.onAirRed.withValues(alpha: 0.55),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.wifi_off_rounded,
                color: AppColors.onAirRed,
                size: 17,
              ),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Text(
                  err,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.ink,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              TextButton(
                onPressed: () {
                  final s = ref.read(kromaControllerProvider);
                  if (s.playingVod != null) {
                    ctrl.retryCurrentVod();
                  } else if (s.playingChannel != null) {
                    ctrl.playChannel(s.playingChannel!);
                  }
                },
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.ink,
                ),
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerVodSegmentLayer extends ConsumerWidget {
  final bool osdVisible;
  final FocusNode skipIntroFocusNode;
  final FocusNode nextEpisodeFocusNode;
  final VoidCallback onSkipIntro;
  final VoidCallback onNextEpisode;
  final VoidCallback onMoveDownToOsd;
  final void Function({
    required bool showSkipIntro,
    required bool showNextEpisode,
  }) onVisibilityChanged;

  const _PlayerVodSegmentLayer({
    required this.osdVisible,
    required this.skipIntroFocusNode,
    required this.nextEpisodeFocusNode,
    required this.onSkipIntro,
    required this.onNextEpisode,
    required this.onMoveDownToOsd,
    required this.onVisibilityChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seg = ref.watch(
      kromaControllerProvider.select((s) {
        final isSeriesVod = !s.isGuideOpen &&
            s.playingVod != null &&
            s.playingVod!.contentType == MediaContentType.series;
        if (!isSeriesVod) {
          return (
            showSkipIntro: false,
            showNextEpisode: false,
            nextCode: null as String?,
            nextTitle: null as String?,
          );
        }
        final segments = s.activeEpisodeSegments;
        final nextEp = s.nextEpisode;
        final showSkip = !s.vodPlaybackCompleted &&
            (segments?.shouldShowSkipIntro(s.playbackPosition) ?? false);
        final showNext = nextEp != null &&
            (segments?.shouldShowNextEpisode(
                  s.playbackPosition,
                  duration: s.playbackDuration,
                  hasNextEpisode: true,
                  playbackCompleted: s.vodPlaybackCompleted,
                ) ??
                (s.vodPlaybackCompleted ||
                    (s.playbackDuration >= const Duration(minutes: 5) &&
                        s.playbackPosition > Duration.zero &&
                        (s.playbackDuration - s.playbackPosition) <=
                            const Duration(seconds: 45))));
        return (
          showSkipIntro: showSkip,
          showNextEpisode: showNext,
          nextCode: nextEp?.episodeCode,
          nextTitle: nextEp?.title,
        );
      }),
    );

    onVisibilityChanged(
      showSkipIntro: seg.showSkipIntro,
      showNextEpisode: seg.showNextEpisode,
    );

    return VodSegmentActionOverlay(
      showSkipIntro: seg.showSkipIntro,
      showNextEpisode: seg.showNextEpisode,
      nextEpisodeCode: seg.nextCode,
      nextEpisodeTitle: seg.nextTitle,
      osdVisible: osdVisible,
      skipIntroFocusNode: skipIntroFocusNode,
      nextEpisodeFocusNode: nextEpisodeFocusNode,
      onSkipIntro: onSkipIntro,
      onNextEpisode: onNextEpisode,
      onMoveDownToOsd: onMoveDownToOsd,
    );
  }
}

class _PlayerStatusToast extends ConsumerWidget {
  const _PlayerStatusToast();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(
      kromaControllerProvider.select((s) => s.statusToast),
    );
    if (toast == null) return const SizedBox.shrink();
    return Positioned(
      top: 62,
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
              color: AppColors.surfaceElevated.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.hairlineStrong),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 16,
                ),
              ],
            ),
            child: Text(
              toast,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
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
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(
            width: 102,
            child: Text(
              keys,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
                color: AppColors.signalAmber,
              ),
            ),
          ),
          Expanded(
            child: Text(
              description,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
