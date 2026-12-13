import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/platform_capabilities.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/playlist_source.dart';
import '../../../data/models/video_quality_profile.dart';
import '../../../data/models/vod_item.dart';
import '../../../player/iptv_player_controller.dart';

class TopHeaderBar extends ConsumerStatefulWidget {
  final FocusNode? headerFocusNode;
  final FocusOnKeyEventCallback? onHeaderKeyEvent;
  final FocusNode? liveTabFocusNode;
  final FocusNode? moviesTabFocusNode;
  final FocusNode? seriesTabFocusNode;
  final VoidCallback onOpenPlaylists;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenShortcuts;
  final VoidCallback? onCheckUpdates;
  final String? availableUpdateVersion;
  final bool isOsFullscreen;
  final VoidCallback onToggleOsFullscreen;

  const TopHeaderBar({
    super.key,
    this.headerFocusNode,
    this.onHeaderKeyEvent,
    this.liveTabFocusNode,
    this.moviesTabFocusNode,
    this.seriesTabFocusNode,
    required this.onOpenPlaylists,
    required this.onOpenSearch,
    required this.onOpenShortcuts,
    this.onCheckUpdates,
    this.availableUpdateVersion,
    required this.isOsFullscreen,
    required this.onToggleOsFullscreen,
  });

  @override
  ConsumerState<TopHeaderBar> createState() => _TopHeaderBarState();
}

class _TopHeaderBarState extends ConsumerState<TopHeaderBar> {
  late DateTime _now;
  Timer? _clockTimer;

  static const _monthsEs = [
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre',
  ];

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _clockTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final timeStr =
        '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';
    final dateStr = '${_now.day} de ${_monthsEs[_now.month - 1]}';
    final activePl = state.activePlaylist;
    final activePlaylistLabel = activePl?.name ??
        (state.playlists.length > 1
            ? 'Todas las listas'
            : (state.playlists.isNotEmpty
                ? state.playlists.first.name
                : 'Sin lista'));
    final activePlaylistSub = activePl != null
        ? (activePl.type == PlaylistType.xtream ? 'Xtream' : 'M3U')
        : '${state.playlists.length} listas';

    return Focus(
      focusNode: widget.headerFocusNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: widget.onHeaderKeyEvent,
      child: FocusTraversalGroup(
        child: Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: const BoxDecoration(
            color: AppColors.bgSurface,
            border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
          ),
      child: Row(
        children: [
          // Brand Logo + Sidebar Toggle when collapsed
          if (state.isSidebarCollapsed)
            IconButton(
              tooltip: 'Mostrar categorías',
              icon: const Icon(Icons.menu_open_rounded, size: 20),
              color: AppColors.textSecondary,
              onPressed: ctrl.toggleSidebar,
            ),
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF4F46E5), AppColors.accentCyan],
              ),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.live_tv_rounded,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),

          // Live Clock & Date
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                timeStr,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                dateStr,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),

          const Spacer(),

          // Center 3 Section Tabs: TV en directo | Películas | Series
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _HeaderSectionTab(
                focusNode: widget.liveTabFocusNode,
                icon: Icons.tv_rounded,
                label: 'TV en directo',
                active: state.activeSection == AppSection.live,
                onTap: () => ctrl.setActiveSection(AppSection.live),
              ),
              const SizedBox(width: 8),
              _HeaderSectionTab(
                focusNode: widget.moviesTabFocusNode,
                icon: Icons.local_movies_outlined,
                label: 'Películas',
                count: state.moviesTotalCount,
                active: state.activeSection == AppSection.movies,
                onTap: () => ctrl.setActiveSection(AppSection.movies),
              ),
              const SizedBox(width: 8),
              _HeaderSectionTab(
                focusNode: widget.seriesTabFocusNode,
                icon: Icons.video_library_outlined,
                label: 'Series',
                count: state.seriesTotalCount,
                active: state.activeSection == AppSection.series,
                onTap: () => ctrl.setActiveSection(AppSection.series),
              ),
            ],
          ),

          const Spacer(),

          // Right Actions: Real Instant Playlist Switcher Dropdown + Search + Refresh + Settings
          _FocusablePopupWrapper(
            child: PopupMenuButton<int>(
              tooltip: 'Cambiar de lista IPTV',
              color: AppColors.bgElevated,
              onSelected: (value) {
                if (value == -2) {
                  widget.onOpenPlaylists();
                } else if (value == -1) {
                  ctrl.selectPlaylist(null);
                } else {
                  ctrl.selectPlaylist(value);
                }
              },
              itemBuilder: (_) => [
                if (state.playlists.length > 1)
                  PopupMenuItem<int>(
                    value: -1,
                    child: Row(
                      children: [
                        Icon(
                          state.activePlaylistId == null
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: state.activePlaylistId == null
                              ? AppColors.accentCyan
                              : AppColors.textMuted,
                        ),
                        const SizedBox(width: 8),
                        const Text('Todas las listas combinadas'),
                      ],
                    ),
                  ),
                ...state.playlists.map(
                  (pl) => PopupMenuItem<int>(
                    value: pl.id ?? 0,
                    child: Row(
                      children: [
                        Icon(
                          state.activePlaylistId == pl.id
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: state.activePlaylistId == pl.id
                              ? AppColors.accentCyan
                              : AppColors.textMuted,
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
                const PopupMenuItem<int>(
                  value: -2,
                  child: Row(
                    children: [
                      Icon(
                        Icons.playlist_add_rounded,
                        size: 17,
                        color: AppColors.accentCyan,
                      ),
                      SizedBox(width: 8),
                      Text('Añadir / gestionar listas...'),
                    ],
                  ),
                ),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.bgElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.playlist_play_rounded,
                      size: 17,
                      color: AppColors.accentCyan,
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activePlaylistLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            state.isHydratingVod
                                ? 'Detectando Pelis/Series...'
                                : activePlaylistSub,
                            style: TextStyle(
                              fontSize: 9.5,
                              color: state.isHydratingVod
                                  ? AppColors.accentCyan
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(width: 6),

          IconButton(
            tooltip: 'Búsqueda global (F)',
            icon: const Icon(Icons.search_rounded, size: 20),
            color: AppColors.textSecondary,
            onPressed: widget.onOpenSearch,
          ),

          IconButton(
            tooltip: 'Actualizar guía EPG',
            icon: state.isSyncingEpg
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.accentCyan,
                    ),
                  )
                : const Icon(Icons.sync_rounded, size: 20),
            color: AppColors.textSecondary,
            onPressed: state.isSyncingEpg ? null : ctrl.refreshAllEpg,
          ),

          if (PlatformCapabilities.isDesktop) ...[
            IconButton(
              tooltip: 'Atajos de teclado (F1)',
              icon: const Icon(Icons.keyboard_outlined, size: 20),
              color: AppColors.textSecondary,
              onPressed: widget.onOpenShortcuts,
            ),
            IconButton(
              tooltip: widget.isOsFullscreen
                  ? 'Salir de pantalla completa del monitor (F11)'
                  : 'Pantalla completa del monitor (F11)',
              icon: Icon(
                widget.isOsFullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                size: 21,
              ),
              color: widget.isOsFullscreen
                  ? AppColors.accentCyan
                  : AppColors.textSecondary,
              onPressed: widget.onToggleOsFullscreen,
            ),
          ],

          _FocusablePopupWrapper(
            borderRadius: 20,
            child: PopupMenuButton<String>(
              tooltip: widget.availableUpdateVersion != null
                  ? 'Actualización disponible (v${widget.availableUpdateVersion})'
                  : 'Opciones',
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(
                    Icons.settings_outlined,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                  if (widget.availableUpdateVersion != null)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: AppColors.accentCyan,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
              color: AppColors.bgElevated,
              onSelected: (value) {
                if (value == 'playlists') {
                  widget.onOpenPlaylists();
                } else if (value == 'hidden') {
                  ctrl.toggleShowHiddenGroups();
                } else if (value == 'q_auto') {
                  ctrl.setBackgroundQualityMode(VideoQualityPreset.auto);
                } else if (value == 'q_lite') {
                  ctrl.setBackgroundQualityMode(VideoQualityPreset.lite);
                } else if (value == 'q_raw') {
                  ctrl.setBackgroundQualityMode(VideoQualityPreset.original);
                } else if (value == 'tv_gpu_fast') {
                  ctrl.setAndroidDirectSurfaceMode(false);
                } else if (value == 'tv_direct_surface') {
                  ctrl.setAndroidDirectSurfaceMode(true);
                } else if (value == 'check_updates') {
                  widget.onCheckUpdates?.call();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'playlists',
                  child: Text('Gestionar listas M3U / Xtream / EPG'),
                ),
                PopupMenuItem(
                  value: 'hidden',
                  child: Text(
                    state.showHiddenGroups
                        ? 'Ocultar categorías escondidas'
                        : 'Mostrar categorías ocultas',
                  ),
                ),
                const PopupMenuDivider(),
                if (PlatformCapabilities.isDesktop) ...[
                  PopupMenuItem(
                    value: 'q_auto',
                    child: Row(
                      children: [
                        Icon(
                          state.activeQualityProfile.preset ==
                                  VideoQualityPreset.auto
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: AppColors.accentCyan,
                        ),
                        const SizedBox(width: 8),
                        const Text('Mejora GPU Automática (Recomendado)'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'q_lite',
                    child: Row(
                      children: [
                        Icon(
                          state.activeQualityProfile.preset ==
                                  VideoQualityPreset.lite
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        const Text('Mejora GPU Ligera (bajo consumo)'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'q_raw',
                    child: Row(
                      children: [
                        Icon(
                          state.activeQualityProfile.preset ==
                                  VideoQualityPreset.original
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        const Text('Sin mejora GPU (Original)'),
                      ],
                    ),
                  ),
                ] else ...[
                  PopupMenuItem(
                    value: 'tv_gpu_fast',
                    child: Row(
                      children: [
                        Icon(
                          !PlatformCapabilities.androidDirectSurfaceMode
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: AppColors.accentCyan,
                        ),
                        const SizedBox(width: 8),
                        const Text('Motor Hardware Directo (Recomendado)'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'tv_direct_surface',
                    child: Row(
                      children: [
                        Icon(
                          PlatformCapabilities.androidDirectSurfaceMode
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        const Text('Motor Ultra Fluido (MediaCodec Embed)'),
                      ],
                    ),
                  ),
                ],
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'check_updates',
                  child: Row(
                    children: [
                      Icon(
                        Icons.system_update_alt_rounded,
                        size: 16,
                        color: widget.availableUpdateVersion != null
                            ? AppColors.accentCyan
                            : AppColors.textSecondary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        widget.availableUpdateVersion != null
                            ? 'Actualizar a v${widget.availableUpdateVersion}'
                            : 'Buscar actualizaciones (v${AppConstants.appVersion})',
                        style: TextStyle(
                          color: widget.availableUpdateVersion != null
                              ? AppColors.accentCyan
                              : AppColors.textPrimary,
                          fontWeight: widget.availableUpdateVersion != null
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
        ),
      ),
    );
  }
}

class _FocusablePopupWrapper extends StatefulWidget {
  final Widget child;
  final double borderRadius;

  const _FocusablePopupWrapper({
    required this.child,
    this.borderRadius = 11,
  });

  @override
  State<_FocusablePopupWrapper> createState() => _FocusablePopupWrapperState();
}

class _FocusablePopupWrapperState extends State<_FocusablePopupWrapper> {
  bool _hasFocus = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (_hasFocus != focused) setState(() => _hasFocus = focused);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: Border.all(
            color: _hasFocus
                ? AppColors.accentCyan.withValues(alpha: 0.9)
                : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class _HeaderSectionTab extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final String label;
  final int? count;
  final bool active;
  final VoidCallback onTap;

  const _HeaderSectionTab({
    this.focusNode,
    required this.icon,
    required this.label,
    this.count,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      ensureVisibleOnFocus: false,
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: focused
              ? const Color(0xFF163858)
              : (active
                  ? AppColors.accentBluePill
                  : (highlighted ? AppColors.bgElevated : Colors.transparent)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused
                ? AppColors.accentCyan
                : (active
                    ? AppColors.accentCyan.withValues(alpha: 0.5)
                    : Colors.transparent),
            width: focused ? 1.6 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: (active || focused)
                  ? AppColors.accentCyan
                  : AppColors.textSecondary,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight:
                    (active || focused) ? FontWeight.w700 : FontWeight.w600,
                color: focused
                    ? Colors.white
                    : (active
                        ? AppColors.accentCyan
                        : AppColors.textSecondary),
              ),
            ),
            if (count != null && count! > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
                decoration: BoxDecoration(
                  color: (active || focused)
                      ? AppColors.accentCyan.withValues(alpha: 0.2)
                      : AppColors.bgElevated,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: (active || focused)
                        ? AppColors.accentCyan
                        : AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
