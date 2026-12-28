import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/video_quality_profile.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/account_sync_service.dart';
import '../../../data/services/warp_vpn_service.dart';
import '../../../player/iptv_player_controller.dart';

class TopHeaderBar extends ConsumerWidget {
  final FocusNode? headerFocusNode;
  final FocusOnKeyEventCallback? onHeaderKeyEvent;
  final FocusNode? homeTabFocusNode;
  final FocusNode? liveTabFocusNode;
  final FocusNode? moviesTabFocusNode;
  final FocusNode? seriesTabFocusNode;
  final FocusNode? sportsTabFocusNode;
  final VoidCallback onOpenPlaylists;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenShortcuts;
  final VoidCallback? onOpenVpnSettings;
  final VoidCallback? onOpenAccount;
  final VoidCallback? onCheckUpdates;
  final String? availableUpdateVersion;
  final bool isOsFullscreen;
  final VoidCallback onToggleOsFullscreen;
  final bool overlayOnHero;
  final ValueListenable<double>? scrollProgress;

  const TopHeaderBar({
    super.key,
    this.headerFocusNode,
    this.onHeaderKeyEvent,
    this.homeTabFocusNode,
    this.liveTabFocusNode,
    this.moviesTabFocusNode,
    this.seriesTabFocusNode,
    this.sportsTabFocusNode,
    required this.onOpenPlaylists,
    required this.onOpenSearch,
    required this.onOpenShortcuts,
    this.onOpenVpnSettings,
    this.onOpenAccount,
    this.onCheckUpdates,
    this.availableUpdateVersion,
    required this.isOsFullscreen,
    required this.onToggleOsFullscreen,
    this.overlayOnHero = false,
    this.scrollProgress,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final header = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          isSidebarCollapsed: s.isSidebarCollapsed,
          activeSection: s.activeSection,
          playlists: s.playlists,
          activePlaylistId: s.activePlaylistId,
          activePlaylist: s.activePlaylist,
          isHydratingVod: s.isHydratingVod,
          isSyncingEpg: s.isSyncingEpg,
          showHiddenGroups: s.showHiddenGroups,
          qualityPreset: s.activeQualityProfile.preset,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final activePl = header.activePlaylist;
    final activePlaylistLabel = activePl?.name ??
        (header.playlists.length > 1
            ? 'Todas las listas'
            : (header.playlists.isNotEmpty
                ? header.playlists.first.name
                : 'Sin lista'));

    final iconColor = overlayOnHero
        ? AppColors.ink.withValues(alpha: 0.86)
        : AppColors.inkSecondary;
    final iconButtonStyle = _headerIconButtonStyle();

    final headerContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
              // Sidebar toggle when collapsed in Live TV
              if (header.isSidebarCollapsed &&
                  header.activeSection == AppSection.live) ...[
                _HeaderKeyActivatedIconButton(
                  tooltip: 'Mostrar categorías',
                  icon: const Icon(Icons.menu_rounded, size: 19),
                  color: iconColor,
                  style: iconButtonStyle,
                  onPressed: ctrl.toggleSidebar,
                ),
                const SizedBox(width: 4),
              ],

              // Minimal broadcast wordmark (no gradient box)
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Text(
                    'KROMA',
                    style: TextStyle(
                      fontFamily: AppFonts.display,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.6,
                      color: AppColors.ink,
                      height: 1.0,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Container(
                    width: 5,
                    height: 5,
                    margin: const EdgeInsets.only(top: 1),
                    decoration: const BoxDecoration(
                      color: AppColors.signalAmber,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),

              const SizedBox(width: 14),

              // Left-aligned clean typographic navigation tabs (overflow-safe down to 1024px)
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _HeaderSectionTab(
                          focusNode: homeTabFocusNode,
                          label: 'Inicio',
                          active: header.activeSection == AppSection.home,
                          overlayOnHero: overlayOnHero,
                          onTap: () => ctrl.setActiveSection(AppSection.home),
                        ),
                        const SizedBox(width: 2),
                        _HeaderSectionTab(
                          focusNode: liveTabFocusNode,
                          label: 'TV',
                          active: header.activeSection == AppSection.live,
                          overlayOnHero: overlayOnHero,
                          onTap: () => ctrl.setActiveSection(AppSection.live),
                        ),
                        const SizedBox(width: 2),
                        _HeaderSectionTab(
                          focusNode: sportsTabFocusNode,
                          label: 'Deportes',
                          active: header.activeSection == AppSection.sports,
                          overlayOnHero: overlayOnHero,
                          onTap: () => ctrl.setActiveSection(AppSection.sports),
                        ),
                        const SizedBox(width: 2),
                        _HeaderSectionTab(
                          focusNode: moviesTabFocusNode,
                          label: 'Películas',
                          active: header.activeSection == AppSection.movies,
                          overlayOnHero: overlayOnHero,
                          onTap: () => ctrl.setActiveSection(AppSection.movies),
                        ),
                        const SizedBox(width: 2),
                        _HeaderSectionTab(
                          focusNode: seriesTabFocusNode,
                          label: 'Series',
                          active: header.activeSection == AppSection.series,
                          overlayOnHero: overlayOnHero,
                          onTap: () => ctrl.setActiveSection(AppSection.series),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 10),

              // Quiet tabular clock (isolated so minute ticks never rebuild TopHeaderBar)
              _HeaderClock(overlayOnHero: overlayOnHero),

              const SizedBox(width: 8),

              // Quick 1-click Cloudflare WARP VPN toggle switch (isolated ConsumerWidget)
              _HeaderWarpSwitch(
                overlayOnHero: overlayOnHero,
                onOpenSettings: onOpenVpnSettings,
              ),

              const SizedBox(width: 6),

              // Clean borderless playlist switcher (hover/focus wash only)
              _FocusablePopupWrapper(
                borderRadius: 10,
                filledSurface: false,
                child: _KeyboardPopupMenuButton<int>(
                  tooltip: 'Cambiar de lista IPTV',
                  borderRadius: BorderRadius.circular(10),
                  onSelected: (value) {
                    if (value == -2) {
                      onOpenPlaylists();
                    } else if (value == -1) {
                      ctrl.selectPlaylist(null);
                    } else {
                      ctrl.selectPlaylist(value);
                    }
                  },
                  itemBuilder: (_) => [
                    if (header.playlists.length > 1)
                      _KeyActivatedPopupMenuItem<int>(
                        value: -1,
                        child: Row(
                          children: [
                            Icon(
                              header.activePlaylistId == null
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.activePlaylistId == null
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Todas las listas combinadas'),
                            ),
                          ],
                        ),
                      ),
                    ...header.playlists.map(
                      (pl) => _KeyActivatedPopupMenuItem<int>(
                        value: pl.id ?? 0,
                        child: Row(
                          children: [
                            Icon(
                              header.activePlaylistId == pl.id
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.activePlaylistId == pl.id
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                pl.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const PopupMenuDivider(),
                    const _KeyActivatedPopupMenuItem<int>(
                      value: -2,
                      child: Row(
                        children: [
                          Icon(
                            Icons.playlist_add_rounded,
                            size: 16,
                            color: AppColors.signalAmber,
                          ),
                          SizedBox(width: 8),
                          Flexible(child: Text('Gestionar listas')),
                        ],
                      ),
                    ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (header.isHydratingVod) ...[
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.6,
                              color: AppColors.signalAmber,
                            ),
                          ),
                          const SizedBox(width: 7),
                        ],
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 112),
                          child: Text(
                            header.isHydratingVod
                                ? 'Actualizando catálogo...'
                                : activePlaylistLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: header.isHydratingVod
                                  ? AppColors.signalAmber
                                  : iconColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 16,
                          color: overlayOnHero
                              ? AppColors.ink.withValues(alpha: 0.72)
                              : AppColors.inkMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 6),

              _HeaderKeyActivatedIconButton(
                tooltip: 'Buscar (F)',
                icon: const Icon(Icons.search_rounded, size: 19),
                color: iconColor,
                style: iconButtonStyle,
                onPressed: onOpenSearch,
              ),

              _HeaderKeyActivatedIconButton(
                tooltip: 'Actualizar guía EPG',
                icon: header.isSyncingEpg
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: AppColors.signalAmber,
                        ),
                      )
                    : const Icon(Icons.sync_rounded, size: 19),
                color: iconColor,
                style: iconButtonStyle,
                onPressed: header.isSyncingEpg ? null : ctrl.refreshAllEpg,
              ),

              if (PlatformCapabilities.isDesktop) ...[
                _HeaderKeyActivatedIconButton(
                  tooltip: 'Atajos de teclado (F1)',
                  icon: const Icon(Icons.keyboard_outlined, size: 19),
                  color: iconColor,
                  style: iconButtonStyle,
                  onPressed: onOpenShortcuts,
                ),
                _HeaderKeyActivatedIconButton(
                  tooltip: isOsFullscreen
                      ? 'Salir de pantalla completa (F11)'
                      : 'Pantalla completa (F11)',
                  icon: Icon(
                    isOsFullscreen
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                    size: 20,
                  ),
                  color: isOsFullscreen ? AppColors.ink : iconColor,
                  style: iconButtonStyle,
                  onPressed: onToggleOsFullscreen,
                ),
              ],

              if (onOpenAccount != null)
                _HeaderAccountButton(
                  onOpenAccount: onOpenAccount!,
                  overlayOnHero: overlayOnHero,
                ),

              _KeyboardPopupMenuButton<String>(
                tooltip: availableUpdateVersion != null
                    ? 'Actualización disponible (v$availableUpdateVersion)'
                    : 'Opciones',
                style: _headerIconButtonStyle(fixedTriggerSize: true),
                menuConstraints: const BoxConstraints(
                  minWidth: 240,
                  maxWidth: 360,
                ),
                padding: EdgeInsets.zero,
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      Icons.settings_outlined,
                      size: 19,
                      color: iconColor,
                    ),
                    if (availableUpdateVersion != null)
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: AppColors.signalAmber,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
                onSelected: (value) {
                  if (value == 'playlists') {
                    onOpenPlaylists();
                  } else if (value == 'vpn_settings') {
                    onOpenVpnSettings?.call();
                  } else if (value == 'hidden') {
                    ctrl.toggleShowHiddenGroups();
                  } else if (value == 'q_tv') {
                    ctrl.setBackgroundQualityMode(
                      VideoQualityPreset.tvEnhance,
                    );
                  } else if (value == 'q_auto') {
                    ctrl.setBackgroundQualityMode(VideoQualityPreset.auto);
                  } else if (value == 'q_lite') {
                    ctrl.setBackgroundQualityMode(VideoQualityPreset.lite);
                  } else if (value == 'q_raw') {
                    ctrl.setBackgroundQualityMode(
                      VideoQualityPreset.original,
                    );
                  } else if (value == 'tv_gpu_fast') {
                    ctrl.setAndroidDirectSurfaceMode(false);
                  } else if (value == 'tv_direct_surface') {
                    ctrl.setAndroidDirectSurfaceMode(true);
                  } else if (value == 'check_updates') {
                    onCheckUpdates?.call();
                  }
                },
                itemBuilder: (_) {
                  final vpnConnected = ref.read(warpVpnProvider).isConnected;
                  return [
                    const _KeyActivatedPopupMenuItem<String>(
                      value: 'playlists',
                      child: Text('Gestionar listas M3U / Xtream / EPG'),
                    ),
                    _KeyActivatedPopupMenuItem<String>(
                      value: 'vpn_settings',
                      child: Row(
                        children: [
                          Icon(
                            vpnConnected
                                ? Icons.verified_user_rounded
                                : Icons.shield_outlined,
                            size: 15,
                            color: vpnConnected
                                ? AppColors.playingGreen
                                : AppColors.inkSecondary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              vpnConnected
                                  ? 'VPN WARP (Conectada) · Configurar'
                                  : 'VPN rápida (Cloudflare WARP)',
                            ),
                          ),
                        ],
                      ),
                    ),
                    _KeyActivatedPopupMenuItem<String>(
                      value: 'hidden',
                      child: Text(
                        header.showHiddenGroups
                            ? 'Ocultar categorías escondidas'
                            : 'Mostrar categorías ocultas',
                      ),
                    ),
                    const PopupMenuDivider(),
                    if (PlatformCapabilities.isDesktop) ...[
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'q_auto',
                        child: Row(
                          children: [
                            Icon(
                              header.qualityPreset == VideoQualityPreset.auto
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.qualityPreset ==
                                      VideoQualityPreset.auto
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Mejora GPU automática'),
                            ),
                          ],
                        ),
                      ),
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'q_lite',
                        child: Row(
                          children: [
                            Icon(
                              header.qualityPreset == VideoQualityPreset.lite
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.qualityPreset ==
                                      VideoQualityPreset.lite
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(child: Text('Mejora GPU ligera')),
                          ],
                        ),
                      ),
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'q_raw',
                        child: Row(
                          children: [
                            Icon(
                              header.qualityPreset ==
                                      VideoQualityPreset.original
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.qualityPreset ==
                                      VideoQualityPreset.original
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Imagen original (sin shaders)'),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'q_tv',
                        child: Row(
                          children: [
                            Icon(
                              header.qualityPreset ==
                                      VideoQualityPreset.tvEnhance
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.qualityPreset ==
                                      VideoQualityPreset.tvEnhance
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Nitidez TV (CAS + Deblock)'),
                            ),
                          ],
                        ),
                      ),
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'q_auto',
                        child: Row(
                          children: [
                            Icon(
                              header.qualityPreset == VideoQualityPreset.auto
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.qualityPreset ==
                                      VideoQualityPreset.auto
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Auto TV (según bitrate)'),
                            ),
                          ],
                        ),
                      ),
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'q_raw',
                        child: Row(
                          children: [
                            Icon(
                              header.qualityPreset ==
                                      VideoQualityPreset.original
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: header.qualityPreset ==
                                      VideoQualityPreset.original
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Imagen original (sin filtros)'),
                            ),
                          ],
                        ),
                      ),
                      const PopupMenuDivider(),
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'tv_gpu_fast',
                        child: Row(
                          children: [
                            Icon(
                              !PlatformCapabilities.androidDirectSurfaceMode
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: !PlatformCapabilities
                                      .androidDirectSurfaceMode
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Motor hardware directo'),
                            ),
                          ],
                        ),
                      ),
                      _KeyActivatedPopupMenuItem<String>(
                        value: 'tv_direct_surface',
                        child: Row(
                          children: [
                            Icon(
                              PlatformCapabilities.androidDirectSurfaceMode
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 15,
                              color: PlatformCapabilities
                                      .androidDirectSurfaceMode
                                  ? AppColors.signalAmber
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text('Motor fluido (MediaCodec)'),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const PopupMenuDivider(),
                    _KeyActivatedPopupMenuItem<String>(
                      value: 'check_updates',
                      child: Row(
                        children: [
                          Icon(
                            Icons.system_update_alt_rounded,
                            size: 15,
                            color: availableUpdateVersion != null
                                ? AppColors.signalAmber
                                : AppColors.inkSecondary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              availableUpdateVersion != null
                                  ? 'Actualizar a v$availableUpdateVersion'
                                  : 'Buscar actualizaciones (v${AppConstants.appVersion})',
                              style: TextStyle(
                                color: availableUpdateVersion != null
                                    ? AppColors.signalAmber
                                    : AppColors.ink,
                                fontWeight: availableUpdateVersion != null
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ];
                },
              ),
            ],
          ),
        );

    return Focus(
      focusNode: headerFocusNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: onHeaderKeyEvent,
      child: FocusTraversalGroup(
        child: overlayOnHero
            ? _IntegratedHeaderFrame(
                scrollProgress: scrollProgress,
                child: headerContent,
              )
            : Container(
                key: const Key('top_header_solid_surface'),
                height: 56,
                decoration: const BoxDecoration(
                  color: AppColors.canvas,
                  border: Border(
                    bottom: BorderSide(color: AppColors.hairline),
                  ),
                ),
                child: headerContent,
              ),
      ),
    );
  }
}

class _IntegratedHeaderFrame extends StatelessWidget {
  final ValueListenable<double>? scrollProgress;
  final Widget child;

  const _IntegratedHeaderFrame({
    required this.scrollProgress,
    required this.child,
  });

  Widget _buildBackdrop(double rawProgress) {
    final t = rawProgress.clamp(0.0, 1.0);
    final scrimOpacity = (1.0 - t).clamp(0.0, 1.0);
    final useDesktopBlur =
        PlatformCapabilities.isDesktop && !PlatformCapabilities.isAndroidTv;

    final solidBar = DecoratedBox(
      key: const Key('top_header_scrolled_bar'),
      decoration: BoxDecoration(
        color: AppColors.canvas.withValues(alpha: 0.94 * t),
        border: t > 0.02
            ? Border(
                bottom: BorderSide(
                  color: AppColors.hairline.withValues(alpha: t),
                ),
              )
            : null,
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (scrimOpacity > 0.01)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 74,
            child: IgnorePointer(
              child: DecoratedBox(
                key: const Key('top_header_overlay_scrim'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.50, 1.0],
                    colors: [
                      AppColors.canvas.withValues(alpha: 0.88 * scrimOpacity),
                      AppColors.canvas.withValues(alpha: 0.62 * scrimOpacity),
                      AppColors.canvas.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (t > 0.01)
          Positioned.fill(
            child: IgnorePointer(
              child: useDesktopBlur
                  ? ClipRect(
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(
                          sigmaX: 10.0 * t,
                          sigmaY: 10.0 * t,
                        ),
                        child: solidBar,
                      ),
                    )
                  : solidBar,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = scrollProgress;
    return SizedBox(
      key: const Key('top_header_overlay_surface'),
      height: 56,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          if (listenable != null)
            ValueListenableBuilder<double>(
              valueListenable: listenable,
              builder: (_, progress, _) => _buildBackdrop(progress),
            )
          else
            _buildBackdrop(0.0),
          child,
        ],
      ),
    );
  }
}

class _HeaderClock extends StatefulWidget {
  final bool overlayOnHero;

  const _HeaderClock({this.overlayOnHero = false});

  @override
  State<_HeaderClock> createState() => _HeaderClockState();
}

class _HeaderClockState extends State<_HeaderClock> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _scheduleNextMinute();
  }

  void _scheduleNextMinute() {
    _timer?.cancel();
    final now = DateTime.now();
    final delayMs = ((60 - now.second) * 1000 - now.millisecond).clamp(
      1000,
      60000,
    );
    _timer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _scheduleNextMinute();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timeStr =
        '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';
    return Text(
      timeStr,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: widget.overlayOnHero
            ? AppColors.ink.withValues(alpha: 0.78)
            : AppColors.inkMuted,
      ),
    );
  }
}

bool _isHeaderActivationKey(LogicalKeyboardKey key) {
  final kb = HardwareKeyboard.instance;
  if (kb.isAltPressed || kb.isControlPressed || kb.isMetaPressed) {
    return false;
  }
  return key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.gameButtonA;
}

class _HeaderKeyActivatedIconButton extends StatelessWidget {
  final String tooltip;
  final Widget icon;
  final Color? color;
  final ButtonStyle style;
  final VoidCallback? onPressed;

  const _HeaderKeyActivatedIconButton({
    required this.tooltip,
    required this.icon,
    this.color,
    required this.style,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (onPressed == null || event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }
        if (_isHeaderActivationKey(event.logicalKey)) {
          onPressed!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: IconButton(
        tooltip: tooltip,
        icon: icon,
        color: color,
        style: style,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        padding: EdgeInsets.zero,
        onPressed: onPressed,
      ),
    );
  }
}

class _KeyboardPopupMenuButton<T> extends StatefulWidget {
  final String? tooltip;
  final ButtonStyle? style;
  final EdgeInsetsGeometry padding;
  final BorderRadius? borderRadius;
  final BoxConstraints? menuConstraints;
  final Widget? icon;
  final Widget? child;
  final PopupMenuItemSelected<T>? onSelected;
  final PopupMenuItemBuilder<T> itemBuilder;

  const _KeyboardPopupMenuButton({
    this.tooltip,
    this.style,
    this.padding = const EdgeInsets.all(8.0),
    this.borderRadius,
    this.menuConstraints,
    this.icon,
    this.child,
    this.onSelected,
    required this.itemBuilder,
  });

  @override
  State<_KeyboardPopupMenuButton<T>> createState() =>
      _KeyboardPopupMenuButtonState<T>();
}

class _KeyboardPopupMenuButtonState<T>
    extends State<_KeyboardPopupMenuButton<T>> {
  final GlobalKey<PopupMenuButtonState<T>> _menuKey =
      GlobalKey<PopupMenuButtonState<T>>();

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (_isHeaderActivationKey(event.logicalKey)) {
          _menuKey.currentState?.showButtonMenu();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: PopupMenuButton<T>(
        key: _menuKey,
        tooltip: widget.tooltip,
        style: widget.style,
        padding: widget.padding,
        borderRadius: widget.borderRadius,
        constraints: widget.menuConstraints,
        icon: widget.icon,
        onSelected: widget.onSelected,
        itemBuilder: widget.itemBuilder,
        child: widget.child,
      ),
    );
  }
}

class _KeyActivatedPopupMenuItem<T> extends PopupMenuItem<T> {
  const _KeyActivatedPopupMenuItem({
    super.value,
    required super.child,
  });

  @override
  PopupMenuItemState<T, _KeyActivatedPopupMenuItem<T>> createState() =>
      _KeyActivatedPopupMenuItemState<T>();
}

class _KeyActivatedPopupMenuItemState<T>
    extends PopupMenuItemState<T, _KeyActivatedPopupMenuItem<T>> {
  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (!widget.enabled || event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }
        if (_isHeaderActivationKey(event.logicalKey)) {
          handleTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: super.build(context),
    );
  }
}

ButtonStyle _headerIconButtonStyle({bool fixedTriggerSize = false}) {
  return ButtonStyle(
    fixedSize: fixedTriggerSize
        ? WidgetStateProperty.all(const Size(34, 34))
        : null,
    minimumSize: fixedTriggerSize
        ? WidgetStateProperty.all(const Size(34, 34))
        : null,
    maximumSize: fixedTriggerSize
        ? WidgetStateProperty.all(const Size(34, 34))
        : null,
    padding: fixedTriggerSize
        ? WidgetStateProperty.all(EdgeInsets.zero)
        : null,
    tapTargetSize: fixedTriggerSize ? MaterialTapTargetSize.shrinkWrap : null,
    visualDensity: fixedTriggerSize ? VisualDensity.standard : null,
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return AppColors.surfaceLift;
      }
      if (states.contains(WidgetState.hovered)) {
        return AppColors.ink.withValues(alpha: 0.09);
      }
      return Colors.transparent;
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused) ||
          states.contains(WidgetState.hovered)) {
        return AppColors.ink;
      }
      return null;
    }),
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return Colors.transparent;
      }
      return AppColors.ink.withValues(alpha: 0.08);
    }),
    shape: WidgetStateProperty.all(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return const BorderSide(color: AppColors.focusRing, width: 1.8);
      }
      return BorderSide.none;
    }),
  );
}

class _HeaderAccountButton extends ConsumerWidget {
  final VoidCallback onOpenAccount;
  final bool overlayOnHero;

  const _HeaderAccountButton({
    required this.onOpenAccount,
    this.overlayOnHero = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountSnap = ref.watch(
      accountSyncProvider.select(
        (s) => (
          isSignedIn: s.isSignedIn,
          isSyncing: s.isSyncing,
          email: s.session?.email,
        ),
      ),
    );
    return _HeaderKeyActivatedIconButton(
      tooltip: accountSnap.isSignedIn
          ? 'Cuenta: ${accountSnap.email ?? ""}'
          : 'Cuenta y sincronización',
      icon: accountSnap.isSyncing
          ? const SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: AppColors.signalAmber,
              ),
            )
          : Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  accountSnap.isSignedIn
                      ? Icons.account_circle_rounded
                      : Icons.account_circle_outlined,
                  size: 20,
                  color: accountSnap.isSignedIn
                      ? AppColors.ink
                      : (overlayOnHero
                          ? AppColors.ink.withValues(alpha: 0.86)
                          : AppColors.inkSecondary),
                ),
                if (accountSnap.isSignedIn)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: AppColors.playingGreen,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.canvas,
                          width: 1.2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
      style: _headerIconButtonStyle(),
      onPressed: onOpenAccount,
    );
  }
}

class _FocusablePopupWrapper extends StatefulWidget {
  final Widget child;
  final double borderRadius;
  final bool filledSurface;

  const _FocusablePopupWrapper({
    required this.child,
    this.borderRadius = 8,
    this.filledSurface = false,
  });

  @override
  State<_FocusablePopupWrapper> createState() => _FocusablePopupWrapperState();
}

class _FocusablePopupWrapperState extends State<_FocusablePopupWrapper> {
  bool _hasFocus = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (_hasFocus != focused) setState(() => _hasFocus = focused);
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          decoration: BoxDecoration(
            color: _hasFocus
                ? AppColors.surfaceLift
                : (_hovered
                    ? AppColors.ink.withValues(alpha: 0.07)
                    : (widget.filledSurface
                        ? AppColors.surface
                        : Colors.transparent)),
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: Border.all(
              color: _hasFocus
                  ? AppColors.focusRing
                  : (widget.filledSurface
                      ? AppColors.hairline
                      : Colors.transparent),
              width: _hasFocus ? 1.8 : 1.0,
            ),
            boxShadow: _hasFocus
                ? [
                    BoxShadow(
                      color: AppColors.focusRing.withValues(alpha: 0.28),
                      blurRadius: 10,
                    ),
                  ]
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _HeaderSectionTab extends StatelessWidget {
  final FocusNode? focusNode;
  final String label;
  final bool active;
  final bool overlayOnHero;
  final VoidCallback onTap;

  const _HeaderSectionTab({
    this.focusNode,
    required this.label,
    required this.active,
    this.overlayOnHero = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      ensureVisibleOnFocus: false,
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 110),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.surfaceLift
              : (active
                  ? AppColors.ink.withValues(alpha: 0.16)
                  : (highlighted
                      ? AppColors.ink.withValues(
                          alpha: overlayOnHero ? 0.10 : 0.06,
                        )
                      : Colors.transparent)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused
                ? AppColors.focusRing
                : (active
                    ? AppColors.ink.withValues(alpha: 0.22)
                    : Colors.transparent),
            width: focused ? 1.5 : 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: (active || focused) ? FontWeight.w600 : FontWeight.w500,
            color: (active || focused || highlighted)
                ? AppColors.ink
                : (overlayOnHero
                    ? AppColors.ink.withValues(alpha: 0.82)
                    : AppColors.inkSecondary),
          ),
        ),
      ),
    );
  }
}

class _HeaderWarpSwitch extends ConsumerWidget {
  final bool overlayOnHero;
  final VoidCallback? onOpenSettings;

  const _HeaderWarpSwitch({
    this.overlayOnHero = false,
    this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(warpVpnProvider);
    final vpnCtrl = ref.read(warpVpnProvider.notifier);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final connected = snapshot.isConnected;
    final connecting = snapshot.isConnecting;
    const connectedGreen = AppColors.playingGreen;
    final accent = connected
        ? connectedGreen
        : (connecting ? AppColors.signalAmber : AppColors.inkMuted);

    final tooltip = connected
        ? 'VPN WARP activa (${snapshot.detail}) · Clic para apagar · Clic derecho para opciones'
        : (connecting
            ? 'Conectando VPN WARP...'
            : 'Activar VPN Cloudflare WARP · Clic derecho para opciones');

    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onSecondaryTap: onOpenSettings,
        onLongPress: onOpenSettings,
        child: TvFocusable(
          onTap: () async {
            final handled = await vpnCtrl.toggle();
            if (!context.mounted) return;
            if (!handled) {
              onOpenSettings?.call();
              return;
            }
            final latest = ref.read(warpVpnProvider);
            if (latest.lastError != null && latest.lastError!.isNotEmpty) {
              ctrl.showToast('VPN WARP: ${latest.lastError}');
            } else if (latest.isConnected) {
              ctrl.showToast('VPN WARP conectada');
            } else if (!latest.isConnecting) {
              ctrl.showToast('VPN WARP desconectada');
            }
          },
          ensureVisibleOnFocus: false,
          builder: (context, highlighted, focused) => AnimatedContainer(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 130),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: focused
                  ? AppColors.surfaceLift
                  : (connected
                      ? connectedGreen.withValues(alpha: 0.14)
                      : (highlighted
                          ? AppColors.ink.withValues(alpha: 0.06)
                          : Colors.transparent)),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (connected
                        ? connectedGreen.withValues(alpha: 0.45)
                        : Colors.transparent),
                width: focused ? 1.8 : 1.0,
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: AppColors.focusRing.withValues(alpha: 0.28),
                        blurRadius: 10,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (connecting)
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: AppColors.signalAmber,
                    ),
                  )
                else
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                const SizedBox(width: 6),
                Icon(
                  connected
                      ? Icons.verified_user_rounded
                      : Icons.shield_outlined,
                  size: 13.5,
                  color: connected || focused ? AppColors.ink : accent,
                ),
                const SizedBox(width: 4),
                Text(
                  'WARP',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: (connected || focused || highlighted)
                        ? AppColors.ink
                        : (overlayOnHero
                            ? AppColors.ink.withValues(alpha: 0.84)
                            : AppColors.inkSecondary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
