import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/epg_program.dart';
import '../../../player/iptv_player_controller.dart';

/// Synchronized bottom TV Guide matching modern desktop/TV EPG layout:
/// Action toolbar + Pinned Channels Column (left) + Hourly EPG Timeline Grid (right)
/// with live glowing vertical NOW time marker.
class EpgTimelineGrid extends ConsumerStatefulWidget {
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenPlaylists;

  const EpgTimelineGrid({
    super.key,
    required this.onOpenSearch,
    required this.onOpenPlaylists,
  });

  @override
  ConsumerState<EpgTimelineGrid> createState() => _EpgTimelineGridState();
}

class _EpgTimelineGridState extends ConsumerState<EpgTimelineGrid> {
  static const double _channelColWidth = 290;
  static const double _rowHeight = 64;

  final _inlineFilterCtrl = TextEditingController();
  final _listScrollCtrl = ScrollController();
  bool _showInlineFilter = false;
  String _inlineQuery = '';
  late DateTime _now;
  Timer? _nowTicker;

  static const _weekdaysEs = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  static const _monthsShortEs = [
    'ene', 'feb', 'mar', 'abr', 'may', 'jun',
    'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
  ];

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _nowTicker = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _nowTicker?.cancel();
    _listScrollCtrl.dispose();
    _inlineFilterCtrl.dispose();
    super.dispose();
  }

  void _ensureHighlightedChannelVisible(
    List<Channel> channels,
    int? channelId,
  ) {
    if (!_listScrollCtrl.hasClients || channelId == null) return;
    final idx = channels.indexWhere((c) => c.id == channelId);
    if (idx < 0) return;

    final itemTop = idx * _rowHeight;
    final itemBottom = itemTop + _rowHeight;
    final current = _listScrollCtrl.offset;
    final viewport = _listScrollCtrl.position.viewportDimension;
    final maxScroll = _listScrollCtrl.position.maxScrollExtent;

    if (itemTop < current + _rowHeight * 0.5) {
      final target = (itemTop - _rowHeight * 0.5).clamp(0.0, maxScroll);
      _listScrollCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
      );
    } else if (itemBottom > current + viewport - _rowHeight * 0.5) {
      final target =
          (itemBottom - viewport + _rowHeight * 0.5).clamp(0.0, maxScroll);
      _listScrollCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final filteredChannels = _inlineQuery.isEmpty
        ? state.visibleChannels
        : state.visibleChannels
            .where(
              (c) => c.name.toLowerCase().contains(_inlineQuery.toLowerCase()),
            )
            .toList();

    final channelsZoneFocused = state.focusZone == GuideFocusZone.channels;
    final epgZoneFocused = state.focusZone == GuideFocusZone.epg;

    ref.listen<int>(
      kromaControllerProvider.select((s) => s.keyboardScrollNonce),
      (_, _) {
        final s = ref.read(kromaControllerProvider);
        if (s.focusZone == GuideFocusZone.channels ||
            s.focusZone == GuideFocusZone.epg) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _ensureHighlightedChannelVisible(
                filteredChannels,
                s.highlightedChannel?.id,
              );
            }
          });
        }
      },
    );

    final windowStartLocal = state.timelineStartLocal;
    final visibleHours = state.timelineVisibleHours;
    final windowEndLocal = windowStartLocal.add(Duration(hours: visibleHours));
    final windowStartMs = windowStartLocal.toUtc().millisecondsSinceEpoch;
    final windowEndMs = windowEndLocal.toUtc().millisecondsSinceEpoch;
    final totalWindowMs = (windowEndMs - windowStartMs).toDouble();

    final nowMs = _now.toUtc().millisecondsSinceEpoch;
    final nowFraction = (nowMs - windowStartMs) / totalWindowMs;
    final showNowLine = nowFraction >= 0.0 && nowFraction <= 1.0;

    final dateLabel =
        '${_weekdaysEs[windowStartLocal.weekday - 1]}, ${windowStartLocal.day} ${_monthsShortEs[windowStartLocal.month - 1]}';
    final nowLabel =
        '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';

    return Expanded(
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.bgSurface,
          border: Border(top: BorderSide(color: AppColors.borderSubtle)),
        ),
        child: Column(
          children: [
            // 1. Guide Toolbar (Búsqueda global | Listas/EPG | ↻ | 3h ▾ | fecha < Ahora >)
            ExcludeFocus(
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: const BoxDecoration(
                  color: AppColors.bgSurface,
                  border: Border(
                    bottom: BorderSide(color: AppColors.borderSubtle),
                  ),
                ),
              child: Row(
                children: [
                  _ToolbarPill(
                    icon: Icons.search_rounded,
                    label: 'Búsqueda global',
                    onTap: widget.onOpenSearch,
                  ),
                  const SizedBox(width: 8),
                  _ToolbarPill(
                    label: 'Editar EPG / Listas',
                    onTap: widget.onOpenPlaylists,
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Actualizar guía EPG',
                    icon: state.isSyncingEpg
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accentCyan,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded, size: 19),
                    color: AppColors.textSecondary,
                    visualDensity: VisualDensity.compact,
                    onPressed: state.isSyncingEpg ? null : ctrl.refreshAllEpg,
                  ),
                  const SizedBox(width: 10),
                  // Time-span dropdown (2h, 3h, 4h, 6h)
                  PopupMenuButton<int>(
                    tooltip: 'Ventana horaria visible',
                    color: AppColors.bgElevated,
                    onSelected: ctrl.setTimelineWindowHours,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 2, child: Text('2 horas')),
                      PopupMenuItem(value: 3, child: Text('3 horas')),
                      PopupMenuItem(value: 4, child: Text('4 horas')),
                      PopupMenuItem(value: 6, child: Text('6 horas')),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.bgElevated,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${visibleHours}h',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),

                  const Spacer(),

                  // Date + Time Navigation (< Ahora >)
                  Icon(
                    Icons.calendar_today_outlined,
                    size: 14,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    dateLabel,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  _NavIconButton(
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Retroceder 1 hora',
                    onTap: () => ctrl.shiftTimelineHours(-1),
                  ),
                  const SizedBox(width: 4),
                  _ToolbarPill(
                    label: 'Ahora',
                    highlighted: true,
                    onTap: ctrl.jumpTimelineToNow,
                  ),
                  const SizedBox(width: 4),
                  _NavIconButton(
                    icon: Icons.chevron_right_rounded,
                    tooltip: 'Avanzar 1 hora',
                    onTap: () => ctrl.shiftTimelineHours(1),
                  ),
                ],
              ),
              ),
            ),

            // 2. Column Headers + Synchronized List Body with Unified NOW Line
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final chColW =
                      constraints.maxWidth < 800 ? 235.0 : _channelColWidth;
                  final timelineWidth =
                      (constraints.maxWidth - chColW).clamp(240.0, 4000.0);
                  final nowX = showNowLine
                      ? chColW + (nowFraction * timelineWidth)
                      : -100.0;

                  return Stack(
                    children: [
                      Column(
                        children: [
                          // Column Headers Row (Canales + Sort | Hour Markers 19:00, 20:00, 21:00)
                          Container(
                            height: 40,
                            decoration: const BoxDecoration(
                              color: AppColors.bgVoid,
                              border: Border(
                                bottom: BorderSide(color: AppColors.borderSubtle),
                              ),
                            ),
                            child: Row(
                              children: [
                                // Left Channels Header
                                Container(
                                  width: chColW,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    border: Border(
                                      right: BorderSide(
                                        color: channelsZoneFocused
                                            ? AppColors.accentCyan
                                                .withValues(alpha: 0.4)
                                            : AppColors.borderSubtle,
                                      ),
                                    ),
                                  ),
                                  child: _showInlineFilter
                                      ? Row(
                                          children: [
                                            Expanded(
                                              child: TextField(
                                                controller: _inlineFilterCtrl,
                                                autofocus: true,
                                                onChanged: (v) => setState(
                                                  () => _inlineQuery = v.trim(),
                                                ),
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                ),
                                                decoration: const InputDecoration(
                                                  hintText: 'Filtrar canales...',
                                                  isDense: true,
                                                  border: InputBorder.none,
                                                  enabledBorder: InputBorder.none,
                                                  focusedBorder: InputBorder.none,
                                                  filled: false,
                                                  contentPadding:
                                                      EdgeInsets.zero,
                                                ),
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.close,
                                                size: 16,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onPressed: () {
                                                _inlineFilterCtrl.clear();
                                                setState(() {
                                                  _inlineQuery = '';
                                                  _showInlineFilter = false;
                                                });
                                              },
                                            ),
                                          ],
                                        )
                                      : ExcludeFocus(
                                          child: Row(
                                            children: [
                                              Text(
                                                'Canales',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: channelsZoneFocused
                                                      ? FontWeight.w700
                                                      : FontWeight.w600,
                                                  color: channelsZoneFocused
                                                      ? AppColors.textPrimary
                                                      : AppColors.textSecondary,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              IconButton(
                                                tooltip:
                                                    'Filtrar en esta categoría',
                                                icon: const Icon(
                                                  Icons.search_rounded,
                                                  size: 16,
                                                ),
                                                color: AppColors.textMuted,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                onPressed: () => setState(
                                                  () => _showInlineFilter = true,
                                                ),
                                              ),
                                              const Spacer(),
                                              PopupMenuButton<ChannelSortMode>(
                                                tooltip: 'Ordenar canales',
                                                color: AppColors.bgElevated,
                                                onSelected: ctrl.setSortMode,
                                                itemBuilder: (_) =>
                                                    ChannelSortMode.values
                                                        .map(
                                                          (m) => PopupMenuItem(
                                                            value: m,
                                                            child: Text(m.label),
                                                          ),
                                                        )
                                                        .toList(),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    horizontal: 9,
                                                    vertical: 4,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: AppColors.bgElevated,
                                                    borderRadius:
                                                        BorderRadius.circular(6),
                                                    border: Border.all(
                                                      color:
                                                          AppColors.borderSubtle,
                                                    ),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        'Ordenar',
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: AppColors
                                                              .textPrimary,
                                                        ),
                                                      ),
                                                      SizedBox(width: 2),
                                                      Icon(
                                                        Icons.arrow_drop_down,
                                                        size: 16,
                                                        color: AppColors
                                                            .textSecondary,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                ),

                                // Right Hourly Time Markers Header
                                Expanded(
                                  child: Row(
                                    children: List.generate(visibleHours, (i) {
                                      final slotTime = windowStartLocal
                                          .add(Duration(hours: i));
                                      final lbl =
                                          '${slotTime.hour.toString().padLeft(2, '0')}:00';
                                      return Expanded(
                                        child: Container(
                                          alignment: Alignment.centerLeft,
                                          padding:
                                              const EdgeInsets.only(left: 10),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              left: i == 0
                                                  ? BorderSide.none
                                                  : const BorderSide(
                                                      color: AppColors
                                                          .borderSubtle,
                                                    ),
                                            ),
                                          ),
                                          child: Text(
                                            lbl,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: epgZoneFocused
                                                  ? FontWeight.w700
                                                  : FontWeight.w600,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                              color: epgZoneFocused
                                                  ? AppColors.textPrimary
                                                  : AppColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                      );
                                    }),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Synchronized Channels + EPG Rows (100% locked 60fps virtualized)
                          Expanded(
                            child: filteredChannels.isEmpty
                                ? const Center(
                                    child: Text(
                                      'No hay canales en esta categoría',
                                      style: TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  )
                                : ExcludeFocus(
                                    child: ListView.builder(
                                      controller: _listScrollCtrl,
                                      itemCount: filteredChannels.length,
                                      itemExtent: _rowHeight,
                                      itemBuilder: (context, index) {
                                        final ch = filteredChannels[index];
                                        final programs =
                                            AppDatabase.lookupChannelPrograms(
                                          ch,
                                          state.epgWindowMap,
                                        );
                                        final isPlaying =
                                            state.playingChannel?.id == ch.id;
                                        final isHighlighted =
                                            state.highlightedChannel?.id ==
                                                ch.id;

                                        return _SynchronizedGuideRow(
                                          channel: ch,
                                          programs: programs,
                                          channelColWidth: chColW,
                                          timelineWidth: timelineWidth,
                                          visibleHours: visibleHours,
                                          windowStartMs: windowStartMs,
                                          windowEndMs: windowEndMs,
                                          now: _now,
                                          isPlaying: isPlaying,
                                          isHighlighted: isHighlighted,
                                          hasChannelFocus: channelsZoneFocused &&
                                              isHighlighted,
                                          hasEpgZoneFocus: epgZoneFocused,
                                          selectedProgramId:
                                              state.selectedProgram?.id,
                                          onHoverChannel: () =>
                                              ctrl.inspectChannelAndProgram(
                                            ch,
                                            null,
                                            true,
                                          ),
                                          onTapChannel: () {
                                            ctrl.setFocusZone(
                                              GuideFocusZone.channels,
                                            );
                                            ctrl.activateChannelTwoStep(ch);
                                          },
                                          onDoubleTapChannel: () =>
                                              ctrl.playChannel(
                                            ch,
                                            keepGuideOpen: false,
                                          ),
                                          onToggleFavorite: () =>
                                              ctrl.toggleFavorite(ch),
                                          onTapProgram: (prog) {
                                            ctrl.setFocusZone(
                                              GuideFocusZone.epg,
                                            );
                                            if (prog.isLiveAt(_now)) {
                                              ctrl.activateChannelTwoStep(
                                                ch,
                                                program: prog,
                                              );
                                            } else {
                                              ctrl.inspectChannelAndProgram(
                                                ch,
                                                prog,
                                              );
                                            }
                                          },
                                          onDoubleTapProgram: (prog) =>
                                              ctrl.playChannel(
                                            ch,
                                            keepGuideOpen: false,
                                            selectedProgram: prog,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                          ),
                        ],
                      ),

                      // Glowing Electric-Cyan Vertical NOW Time Line + Top Time Pill
                      if (showNowLine)
                        Positioned(
                          left: nowX - 24,
                          top: 4,
                          bottom: 0,
                          width: 48,
                          child: IgnorePointer(
                            child: Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.accentCyan,
                                    borderRadius: BorderRadius.circular(10),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.accentCyan
                                            .withValues(alpha: 0.55),
                                        blurRadius: 10,
                                      ),
                                    ],
                                  ),
                                  child: Text(
                                    nowLabel,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: AppColors.bgVoid,
                                    ),
                                  ),
                                ),
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: const BoxDecoration(
                                    color: AppColors.accentCyan,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                Expanded(
                                  child: Container(
                                    width: 2,
                                    decoration: BoxDecoration(
                                      color: AppColors.accentCyan
                                          .withValues(alpha: 0.85),
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppColors.accentCyan
                                              .withValues(alpha: 0.45),
                                          blurRadius: 6,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SynchronizedGuideRow extends StatelessWidget {
  final Channel channel;
  final List<EpgProgram> programs;
  final double channelColWidth;
  final double timelineWidth;
  final int visibleHours;
  final int windowStartMs;
  final int windowEndMs;
  final DateTime now;
  final bool isPlaying;
  final bool isHighlighted;
  final bool hasChannelFocus;
  final bool hasEpgZoneFocus;
  final int? selectedProgramId;
  final VoidCallback onHoverChannel;
  final VoidCallback onTapChannel;
  final VoidCallback onDoubleTapChannel;
  final VoidCallback onToggleFavorite;
  final ValueChanged<EpgProgram> onTapProgram;
  final ValueChanged<EpgProgram> onDoubleTapProgram;

  const _SynchronizedGuideRow({
    required this.channel,
    required this.programs,
    required this.channelColWidth,
    required this.timelineWidth,
    required this.visibleHours,
    required this.windowStartMs,
    required this.windowEndMs,
    required this.now,
    required this.isPlaying,
    required this.isHighlighted,
    required this.hasChannelFocus,
    required this.hasEpgZoneFocus,
    required this.selectedProgramId,
    required this.onHoverChannel,
    required this.onTapChannel,
    required this.onDoubleTapChannel,
    required this.onToggleFavorite,
    required this.onTapProgram,
    required this.onDoubleTapProgram,
  });

  @override
  Widget build(BuildContext context) {
    final totalMs = (windowEndMs - windowStartMs).toDouble();
    final visiblePrograms = programs
        .where((p) => p.endUtcMs > windowStartMs && p.startUtcMs < windowEndMs)
        .toList();
    final badge = ChannelNameNormalizer.extractBadgeFromName(channel.name);

    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // LEFT PINNED CHANNEL CELL
          SizedBox(
            width: channelColWidth,
            child: MouseRegion(
              onEnter: (_) => onHoverChannel(),
              child: GestureDetector(
                onTap: onTapChannel,
                onDoubleTap: onDoubleTapChannel,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 110),
                  margin: hasChannelFocus
                      ? const EdgeInsets.symmetric(horizontal: 4, vertical: 2)
                      : EdgeInsets.zero,
                  padding: EdgeInsets.symmetric(
                    horizontal: hasChannelFocus ? 8 : 10,
                  ),
                  decoration: BoxDecoration(
                    color: hasChannelFocus
                        ? const Color(0xFF153654)
                        : (isPlaying
                            ? AppColors.accentBluePill.withValues(alpha: 0.4)
                            : (isHighlighted
                                ? AppColors.bgElevated.withValues(alpha: 0.75)
                                : AppColors.bgSurface)),
                    borderRadius: hasChannelFocus
                        ? BorderRadius.circular(7)
                        : BorderRadius.zero,
                    border: hasChannelFocus
                        ? Border.all(color: AppColors.accentCyan, width: 1.5)
                        : Border(
                            left: BorderSide(
                              color: isPlaying
                                  ? AppColors.accentEmerald
                                  : (isHighlighted
                                      ? AppColors.accentCyan
                                          .withValues(alpha: 0.3)
                                      : Colors.transparent),
                              width: 2.5,
                            ),
                            right: const BorderSide(
                              color: AppColors.borderSubtle,
                            ),
                          ),
                  ),
                  child: Row(
                    children: [
                      _ChannelThumb(
                        logoUrl: channel.logoUrl,
                        name: channel.name,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: (hasChannelFocus ||
                                    isPlaying ||
                                    isHighlighted)
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: hasChannelFocus
                                ? Colors.white
                                : AppColors.textPrimary,
                          ),
                        ),
                      ),
                      if (isPlaying) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.graphic_eq_rounded,
                          size: 15,
                          color: AppColors.accentEmerald,
                        ),
                      ],
                      if (badge != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.bgVoid.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                      IconButton(
                        tooltip: channel.isFavorite
                            ? 'Quitar de favoritos'
                            : 'Añadir a favoritos',
                        icon: Icon(
                          channel.isFavorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 17,
                          color: channel.isFavorite
                              ? AppColors.accentLive
                              : AppColors.textMuted.withValues(alpha: 0.7),
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: onToggleFavorite,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // RIGHT SYNCHRONIZED HORIZONTAL EPG TIMELINE TRACK
          Expanded(
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Subtle vertical hour guidelines
                  Row(
                    children: List.generate(
                      visibleHours,
                      (i) => Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.bgCell,
                            border: Border(
                              left: i == 0
                                  ? BorderSide.none
                                  : BorderSide(
                                      color: AppColors.borderSubtle
                                          .withValues(alpha: 0.45),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  if (visiblePrograms.isEmpty)
                    GestureDetector(
                      onTap: onTapChannel,
                      onDoubleTap: onDoubleTapChannel,
                      child: Container(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        color: Colors.transparent,
                        child: const Text(
                          'Sin programación EPG disponible',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                    )
                  else
                    ...visiblePrograms.map((prog) {
                      final clampedStart = prog.startUtcMs < windowStartMs
                          ? windowStartMs
                          : prog.startUtcMs;
                      final clampedEnd = prog.endUtcMs > windowEndMs
                          ? windowEndMs
                          : prog.endUtcMs;

                      final left =
                          ((clampedStart - windowStartMs) / totalMs) *
                              timelineWidth;
                      final width =
                          ((clampedEnd - clampedStart) / totalMs) *
                              timelineWidth;
                      if (width < 2) return const SizedBox.shrink();

                      final isLive = prog.isLiveAt(now);
                      final isSelectedProg =
                          isHighlighted && selectedProgramId == prog.id;

                      return Positioned(
                        left: left,
                        top: 2,
                        bottom: 2,
                        width: (width - 2).clamp(2.0, timelineWidth),
                        child: _ProgramTimelineCell(
                          program: prog,
                          isLive: isLive,
                          isSelected: isSelectedProg,
                          hasActiveFocus: hasEpgZoneFocus && isSelectedProg,
                          isPlayingRow: isPlaying,
                          onTap: () => onTapProgram(prog),
                          onDoubleTap: () => onDoubleTapProgram(prog),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgramTimelineCell extends StatefulWidget {
  final EpgProgram program;
  final bool isLive;
  final bool isSelected;
  final bool hasActiveFocus;
  final bool isPlayingRow;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  const _ProgramTimelineCell({
    required this.program,
    required this.isLive,
    required this.isSelected,
    required this.hasActiveFocus,
    required this.isPlayingRow,
    required this.onTap,
    required this.onDoubleTap,
  });

  @override
  State<_ProgramTimelineCell> createState() => _ProgramTimelineCellState();
}

class _ProgramTimelineCellState extends State<_ProgramTimelineCell> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final activeFocus = widget.hasActiveFocus;
    final bg = activeFocus
        ? const Color(0xFF153858)
        : (widget.isSelected
            ? AppColors.bgCardHover
            : (_hovered
                ? AppColors.bgElevated
                : (widget.isLive && widget.isPlayingRow
                    ? AppColors.accentBluePill.withValues(alpha: 0.32)
                    : AppColors.bgCellAlt)));

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(activeFocus ? 6 : 5),
            border: Border.all(
              color: activeFocus
                  ? AppColors.accentCyan
                  : (widget.isSelected
                      ? AppColors.accentCyan.withValues(alpha: 0.32)
                      : AppColors.borderSubtle.withValues(alpha: 0.8)),
              width: activeFocus ? 1.6 : 1.0,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (widget.isLive) ...[
                    const Icon(
                      Icons.play_arrow_rounded,
                      size: 13,
                      color: AppColors.accentLive,
                    ),
                    const SizedBox(width: 2),
                  ],
                  Expanded(
                    child: Text(
                      widget.program.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: widget.isLive
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                widget.program.timeRangeLabel,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: const TextStyle(
                  fontSize: 11,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChannelThumb extends StatelessWidget {
  final String? logoUrl;
  final String name;

  const _ChannelThumb({required this.logoUrl, required this.name});

  @override
  Widget build(BuildContext context) {
    final initials = name.trim().isEmpty
        ? 'TV'
        : name.trim().substring(0, name.trim().length >= 2 ? 2 : 1).toUpperCase();

    return Container(
      width: 38,
      height: 28,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: AppColors.bgVoid,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: (logoUrl != null && logoUrl!.startsWith('http'))
          ? CachedNetworkImage(
              imageUrl: logoUrl!,
              fit: BoxFit.contain,
              memCacheWidth: 80,
              errorWidget: (_, _, _) => Center(
                child: Text(
                  initials,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            )
          : Center(
              child: Text(
                initials,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
    );
  }
}

class _ToolbarPill extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool highlighted;
  final VoidCallback onTap;

  const _ToolbarPill({
    this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: highlighted ? AppColors.bgElevated : AppColors.bgPanel,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: highlighted
                ? AppColors.borderStrong
                : AppColors.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: AppColors.textSecondary),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: highlighted
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _NavIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          width: 30,
          height: 29,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.bgPanel,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Icon(icon, size: 18, color: AppColors.textSecondary),
        ),
      ),
    );
  }
}
