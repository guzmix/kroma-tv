import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/epg_program.dart';
import '../../../player/iptv_player_controller.dart';

/// Clock used by the EPG NOW ticker. Overridable in tests so live cells can
/// advance without waiting on wall-clock time.
@visibleForTesting
DateTime Function() debugEpgTimelineNow = DateTime.now;

/// Flush Swiss-timetable EPG grid:
/// Compact context & time strip + pinned channel column + edge-to-edge program timeline
/// with crisp 1.5px amber NOW marker. Zero resting boxes around text.
class EpgTimelineGrid extends ConsumerStatefulWidget {
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenPlaylists;

  const EpgTimelineGrid({
    super.key,
    this.onOpenSearch,
    this.onOpenPlaylists,
  });

  @override
  ConsumerState<EpgTimelineGrid> createState() => _EpgTimelineGridState();
}

class _EpgTimelineGridState extends ConsumerState<EpgTimelineGrid> {
  static const double _channelColWidth = 276;
  static const double _rowHeight = 58;

  final _inlineFilterCtrl = TextEditingController();
  final _listScrollCtrl = ScrollController();
  bool _showInlineFilter = false;
  String _inlineQuery = '';
  final ValueNotifier<DateTime> _nowNotifier =
      ValueNotifier<DateTime>(debugEpgTimelineNow());
  Timer? _nowTicker;

  static const _weekdaysEs = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  static const _monthsShortEs = [
    'ene',
    'feb',
    'mar',
    'abr',
    'may',
    'jun',
    'jul',
    'ago',
    'sep',
    'oct',
    'nov',
    'dic',
  ];

  List<Channel> _filteredChannelsFor(List<Channel> channels) {
    final lowerQuery = _inlineQuery.toLowerCase();
    if (lowerQuery.isEmpty) return channels;
    return channels
        .where((c) => c.name.toLowerCase().contains(lowerQuery))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _nowTicker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) _nowNotifier.value = debugEpgTimelineNow();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = ref.read(kromaControllerProvider);
      _ensureHighlightedChannelVisible(
        _filteredChannelsFor(s.visibleChannels),
        s.highlightedChannel?.id,
        jump: true,
      );
    });
  }

  @override
  void dispose() {
    _nowTicker?.cancel();
    _nowNotifier.dispose();
    _listScrollCtrl.dispose();
    _inlineFilterCtrl.dispose();
    super.dispose();
  }

  void _ensureHighlightedChannelVisible(
    List<Channel> channels,
    int? channelId, {
    bool jump = false,
  }) {
    if (!_listScrollCtrl.hasClients || channelId == null) return;
    final idx = channels.indexWhere((c) => c.id == channelId);
    if (idx < 0) return;

    final itemTop = idx * _rowHeight;
    final itemBottom = itemTop + _rowHeight;
    final current = _listScrollCtrl.offset;
    final viewport = _listScrollCtrl.position.viewportDimension;
    final maxScroll = _listScrollCtrl.position.maxScrollExtent;

    if (jump) {
      final centered =
          (itemTop - (viewport - _rowHeight) * 0.5).clamp(0.0, maxScroll);
      if ((centered - current).abs() > 0.5) {
        _listScrollCtrl.jumpTo(centered);
      }
      return;
    }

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

  String _activeGroupTitle(
    String selectedGroupKey,
    List<ChannelGroupSummary> groups,
  ) {
    switch (selectedGroupKey) {
      case AppConstants.groupFavorites:
        return 'Favoritos';
      case AppConstants.groupRecents:
        return 'Recientes';
      case AppConstants.groupAll:
        return 'Todos los canales';
      default:
        return groups
                .where((g) => g.key == selectedGroupKey)
                .firstOrNull
                ?.title ??
            'Canales';
    }
  }

  @override
  Widget build(BuildContext context) {
    final grid = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          visibleChannels: s.visibleChannels,
          groups: s.groups,
          selectedGroupKey: s.selectedGroupKey,
          timelineStartLocal: s.timelineStartLocal,
          timelineVisibleHours: s.timelineVisibleHours,
          epgWindowMap: s.epgWindowMap,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    final filteredChannels = _filteredChannelsFor(grid.visibleChannels);

    ref.listen<({List<Channel> visibleChannels, int? highlightedId})>(
      kromaControllerProvider.select(
        (s) => (
          visibleChannels: s.visibleChannels,
          highlightedId: s.highlightedChannel?.id,
        ),
      ),
      (prev, next) {
        if (prev?.visibleChannels != next.visibleChannels) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _ensureHighlightedChannelVisible(
                _filteredChannelsFor(next.visibleChannels),
                next.highlightedId,
                jump: true,
              );
            }
          });
        }
      },
    );

    ref.listen<int>(
      kromaControllerProvider.select((s) => s.keyboardScrollNonce),
      (_, _) {
        final s = ref.read(kromaControllerProvider);
        if (s.focusZone == GuideFocusZone.channels ||
            s.focusZone == GuideFocusZone.epg) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _ensureHighlightedChannelVisible(
                _filteredChannelsFor(s.visibleChannels),
                s.highlightedChannel?.id,
              );
            }
          });
        }
      },
    );

    final windowStartLocal = grid.timelineStartLocal;
    final visibleHours = grid.timelineVisibleHours;
    final windowEndLocal = windowStartLocal.add(Duration(hours: visibleHours));
    final windowStartMs = windowStartLocal.toUtc().millisecondsSinceEpoch;
    final windowEndMs = windowEndLocal.toUtc().millisecondsSinceEpoch;
    final totalWindowMs = (windowEndMs - windowStartMs).toDouble();

    final dateLabel =
        '${_weekdaysEs[windowStartLocal.weekday - 1]} ${windowStartLocal.day} ${_monthsShortEs[windowStartLocal.month - 1]}';

    return Expanded(
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.canvas,
          border: Border(top: BorderSide(color: AppColors.hairline)),
        ),
        child: Column(
          children: [
            // 1. Slim unified context & time-axis bar (no duplicate header buttons, zero boxes)
            ExcludeFocus(
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(bottom: BorderSide(color: AppColors.hairline)),
                ),
                child: Row(
                  children: [
                    Text(
                      _activeGroupTitle(grid.selectedGroupKey, grid.groups),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${filteredChannels.length}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: AppColors.inkMuted,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      dateLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkMuted,
                      ),
                    ),
                    const SizedBox(width: 14),
                    _QuietInlineAction(
                      tooltip: 'Retroceder 1 hora',
                      onTap: () => ctrl.shiftTimelineHours(-1),
                      child: const Icon(
                        Icons.chevron_left_rounded,
                        size: 18,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                    _QuietInlineAction(
                      tooltip: 'Volver a la hora actual',
                      onTap: ctrl.jumpTimelineToNow,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          'Ahora',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                    ),
                    _QuietInlineAction(
                      tooltip: 'Avanzar 1 hora',
                      onTap: () => ctrl.shiftTimelineHours(1),
                      child: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    PopupMenuButton<int>(
                      tooltip: 'Ventana horaria visible',
                      onSelected: ctrl.setTimelineWindowHours,
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 2, child: Text('2 horas')),
                        PopupMenuItem(value: 3, child: Text('3 horas')),
                        PopupMenuItem(value: 4, child: Text('4 horas')),
                        PopupMenuItem(value: 6, child: Text('6 horas')),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${visibleHours}h',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                                color: AppColors.inkSecondary,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 15,
                              color: AppColors.inkMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 2. Column Headers + Flush Synchronized List + Crisp Amber NOW Line
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final chColW =
                      constraints.maxWidth < 800 ? 226.0 : _channelColWidth;
                  final timelineWidth =
                      (constraints.maxWidth - chColW).clamp(240.0, 4000.0);

                  return Stack(
                    children: [
                      Column(
                        children: [
                          // Column Headers Row (Canales + Sort | Hour Ruler)
                          Container(
                            height: 34,
                            decoration: const BoxDecoration(
                              color: AppColors.canvas,
                              border: Border(
                                bottom: BorderSide(color: AppColors.hairline),
                              ),
                            ),
                            child: Row(
                              children: [
                                _ChannelsColumnHeader(
                                  width: chColW,
                                  showInlineFilter: _showInlineFilter,
                                  inlineFilterCtrl: _inlineFilterCtrl,
                                  onQueryChanged: (v) => setState(
                                    () => _inlineQuery = v.trim(),
                                  ),
                                  onOpenFilter: () =>
                                      setState(() => _showInlineFilter = true),
                                  onClearFilter: () {
                                    _inlineFilterCtrl.clear();
                                    setState(() {
                                      _inlineQuery = '';
                                      _showInlineFilter = false;
                                    });
                                  },
                                  onSelectSort: ctrl.setSortMode,
                                ),
                                Expanded(
                                  child: _HourRulerHeader(
                                    windowStartLocal: windowStartLocal,
                                    visibleHours: visibleHours,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Synchronized Channels + Flush EPG Rows
                          Expanded(
                            child: filteredChannels.isEmpty
                                ? const Center(
                                    child: Text(
                                      'No hay canales en esta categoría.',
                                      style: TextStyle(
                                        color: AppColors.inkMuted,
                                        fontSize: 13,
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
                                          grid.epgWindowMap,
                                        );

                                        return RepaintBoundary(
                                          child: _SynchronizedGuideRow(
                                            channel: ch,
                                            programs: programs,
                                            channelColWidth: chColW,
                                            timelineWidth: timelineWidth,
                                            visibleHours: visibleHours,
                                            windowStartMs: windowStartMs,
                                            windowEndMs: windowEndMs,
                                            nowNotifier: _nowNotifier,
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
                                              if (prog.isLiveAtMs(
                                                _nowNotifier.value
                                                    .toUtc()
                                                    .millisecondsSinceEpoch,
                                              )) {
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
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                          ),
                        ],
                      ),

                      // Crisp 1.5px Amber Vertical NOW Line (isolated clock updates)
                      _NowIndicatorOverlay(
                        nowNotifier: _nowNotifier,
                        channelColWidth: chColW,
                        timelineWidth: timelineWidth,
                        windowStartMs: windowStartMs,
                        totalWindowMs: totalWindowMs,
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

class _ChannelsColumnHeader extends ConsumerWidget {
  final double width;
  final bool showInlineFilter;
  final TextEditingController inlineFilterCtrl;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onOpenFilter;
  final VoidCallback onClearFilter;
  final ValueChanged<ChannelSortMode> onSelectSort;

  const _ChannelsColumnHeader({
    required this.width,
    required this.showInlineFilter,
    required this.inlineFilterCtrl,
    required this.onQueryChanged,
    required this.onOpenFilter,
    required this.onClearFilter,
    required this.onSelectSort,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channelsZoneFocused = ref.watch(
      kromaControllerProvider
          .select((s) => s.focusZone == GuideFocusZone.channels),
    );
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(
            color: channelsZoneFocused
                ? AppColors.hairlineStrong
                : AppColors.hairline,
          ),
        ),
      ),
      child: showInlineFilter
          ? Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: inlineFilterCtrl,
                    autofocus: true,
                    onChanged: onQueryChanged,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.ink,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Filtrar canales',
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 15),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                  onPressed: onClearFilter,
                ),
              ],
            )
          : ExcludeFocus(
              child: Row(
                children: [
                  Text(
                    'Canales',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: channelsZoneFocused
                          ? AppColors.ink
                          : AppColors.inkMuted,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Filtrar en esta categoría',
                    icon: const Icon(Icons.search_rounded, size: 15),
                    color: AppColors.inkMuted,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    onPressed: onOpenFilter,
                  ),
                  const Spacer(),
                  PopupMenuButton<ChannelSortMode>(
                    tooltip: 'Ordenar canales',
                    onSelected: onSelectSort,
                    itemBuilder: (_) => ChannelSortMode.values
                        .map(
                          (m) => PopupMenuItem(
                            value: m,
                            child: Text(m.label),
                          ),
                        )
                        .toList(),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Ordenar',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                        SizedBox(width: 1),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 15,
                          color: AppColors.inkMuted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _HourRulerHeader extends ConsumerWidget {
  final DateTime windowStartLocal;
  final int visibleHours;

  const _HourRulerHeader({
    required this.windowStartLocal,
    required this.visibleHours,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final epgZoneFocused = ref.watch(
      kromaControllerProvider.select((s) => s.focusZone == GuideFocusZone.epg),
    );
    return Row(
      children: List.generate(visibleHours, (i) {
        final slotTime = windowStartLocal.add(Duration(hours: i));
        final lbl = '${slotTime.hour.toString().padLeft(2, '0')}:00';
        return Expanded(
          child: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(
                left: i == 0
                    ? BorderSide.none
                    : const BorderSide(color: AppColors.hairline),
              ),
            ),
            child: Text(
              lbl,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: epgZoneFocused ? FontWeight.w600 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: epgZoneFocused ? AppColors.ink : AppColors.inkMuted,
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _NowIndicatorOverlay extends StatelessWidget {
  final ValueNotifier<DateTime> nowNotifier;
  final double channelColWidth;
  final double timelineWidth;
  final int windowStartMs;
  final double totalWindowMs;

  const _NowIndicatorOverlay({
    required this.nowNotifier,
    required this.channelColWidth,
    required this.timelineWidth,
    required this.windowStartMs,
    required this.totalWindowMs,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DateTime>(
      valueListenable: nowNotifier,
      builder: (context, now, _) {
        final nowMs = now.toUtc().millisecondsSinceEpoch;
        final nowFraction = (nowMs - windowStartMs) / totalWindowMs;
        if (nowFraction < 0.0 || nowFraction > 1.0) {
          return const SizedBox.shrink();
        }
        final nowX = channelColWidth + (nowFraction * timelineWidth);
        final nowLabel =
            '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
        return Positioned(
          left: nowX - 22,
          top: 7,
          bottom: 0,
          width: 44,
          child: RepaintBoundary(
            child: IgnorePointer(
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.signalAmber,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      nowLabel,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: AppColors.canvas,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Container(
                      width: 1.5,
                      color: AppColors.signalAmber.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SynchronizedGuideRow extends ConsumerWidget {
  final Channel channel;
  final List<EpgProgram> programs;
  final double channelColWidth;
  final double timelineWidth;
  final int visibleHours;
  final int windowStartMs;
  final int windowEndMs;
  final ValueNotifier<DateTime> nowNotifier;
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
    required this.nowNotifier,
    required this.onHoverChannel,
    required this.onTapChannel,
    required this.onDoubleTapChannel,
    required this.onToggleFavorite,
    required this.onTapProgram,
    required this.onDoubleTapProgram,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rowState = ref.watch(
      kromaControllerProvider.select((s) {
        final isHighlighted = s.highlightedChannel?.id == channel.id;
        return (
          isPlaying: s.playingChannel?.id == channel.id,
          isHighlighted: isHighlighted,
          hasChannelFocus:
              isHighlighted && s.focusZone == GuideFocusZone.channels,
          hasEpgZoneFocus: isHighlighted && s.focusZone == GuideFocusZone.epg,
          selectedProgramId: isHighlighted ? s.selectedProgram?.id : null,
        );
      }),
    );

    final isPlaying = rowState.isPlaying;
    final isHighlighted = rowState.isHighlighted;
    final hasChannelFocus = rowState.hasChannelFocus;
    final hasEpgZoneFocus = rowState.hasEpgZoneFocus;
    final selectedProgramId = rowState.selectedProgramId;

    final totalMs = (windowEndMs - windowStartMs).toDouble();
    final visiblePrograms = programs
        .where((p) => p.endUtcMs > windowStartMs && p.startUtcMs < windowEndMs)
        .toList();

    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // LEFT PINNED CHANNEL CELL (unboxed logo, no quality tag boxes)
          SizedBox(
            width: channelColWidth,
            child: MouseRegion(
              onEnter: (_) => onHoverChannel(),
              child: GestureDetector(
                onTap: onTapChannel,
                onDoubleTap: onDoubleTapChannel,
                child: Container(
                  padding: const EdgeInsets.only(left: 12, right: 6),
                  decoration: BoxDecoration(
                    color: hasChannelFocus
                        ? AppColors.surfaceLift
                        : (isPlaying
                            ? AppColors.ink.withValues(alpha: 0.05)
                            : (isHighlighted
                                ? AppColors.ink.withValues(alpha: 0.03)
                                : AppColors.canvas)),
                    border: hasChannelFocus
                        ? Border.all(color: AppColors.focusRing, width: 1.5)
                        : Border(
                            left: BorderSide(
                              color: isPlaying
                                  ? AppColors.playingGreen
                                  : Colors.transparent,
                              width: 2.5,
                            ),
                            right: const BorderSide(color: AppColors.hairline),
                          ),
                  ),
                  child: Row(
                    children: [
                      _ChannelThumb(
                        logoUrl: channel.logoUrl,
                        name: channel.name,
                      ),
                      const SizedBox(width: 11),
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
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: (hasChannelFocus || isPlaying)
                                ? AppColors.ink
                                : AppColors.ink.withValues(alpha: 0.88),
                          ),
                        ),
                      ),
                      if (isPlaying) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.graphic_eq_rounded,
                          size: 14,
                          color: AppColors.playingGreen,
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
                          size: 16,
                          color: channel.isFavorite
                              ? AppColors.onAirRed
                              : (isHighlighted
                                  ? AppColors.inkMuted
                                  : Colors.transparent),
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

          // RIGHT FLUSH EPG TIMELINE TRACK (edge-to-edge cells, hairline dividers)
          Expanded(
            child: ValueListenableBuilder<DateTime>(
              valueListenable: nowNotifier,
              builder: (context, now, _) {
                final nowMs = now.toUtc().millisecondsSinceEpoch;
                return ClipRect(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Row(
                        children: List.generate(
                          visibleHours,
                          (i) => Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.canvas,
                                border: Border(
                                  left: i == 0
                                      ? BorderSide.none
                                      : const BorderSide(
                                          color: Color(0x0AFFFFFF),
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
                              'Sin programación',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.inkMuted,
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
                          final rawWidth =
                              ((clampedEnd - clampedStart) / totalMs) *
                                  timelineWidth;
                          if (rawWidth < 2) return const SizedBox.shrink();
                          final cellWidth = rawWidth.clamp(2.0, timelineWidth);

                          final isLive = prog.isLiveAtMs(nowMs);
                          final isSelectedProg =
                              isHighlighted && selectedProgramId == prog.id;

                          return Positioned(
                            left: left,
                            top: 0,
                            bottom: 0,
                            width: cellWidth,
                            child: _ProgramTimelineCell(
                              program: prog,
                              cellWidth: cellWidth,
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
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgramTimelineCell extends StatefulWidget {
  final EpgProgram program;
  final double cellWidth;
  final bool isLive;
  final bool isSelected;
  final bool hasActiveFocus;
  final bool isPlayingRow;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  const _ProgramTimelineCell({
    required this.program,
    required this.cellWidth,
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
        ? AppColors.surfaceLift
        : (widget.isSelected
            ? AppColors.surfaceElevated
            : (_hovered
                ? AppColors.surface
                : (widget.isLive && widget.isPlayingRow
                    ? AppColors.epgPlayingLiveCell
                    : (widget.isLive
                        ? AppColors.epgLiveCell
                        : AppColors.canvas))));

    final cellWidth = widget.cellWidth;
    final isMicro = cellWidth < 28;
    final isCompact = cellWidth < 64;
    final horizontalPad = isMicro ? 0.0 : (isCompact ? 6.0 : 12.0);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: Container(
          clipBehavior: Clip.hardEdge,
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPad,
            vertical: isMicro ? 0 : 8,
          ),
          decoration: BoxDecoration(
            color: bg,
            border: activeFocus
                ? Border.all(color: AppColors.focusRing, width: 1.5)
                : const Border(
                    right: BorderSide(color: AppColors.hairline),
                  ),
          ),
          child: isMicro
              ? const SizedBox.expand()
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (widget.isLive && !isCompact) ...[
                          Container(
                            width: 5,
                            height: 5,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: const BoxDecoration(
                              color: AppColors.onAirRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                        Expanded(
                          child: Text(
                            widget.program.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.8,
                              fontWeight: (widget.isLive || activeFocus)
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: (widget.isLive || activeFocus)
                                  ? AppColors.ink
                                  : AppColors.ink.withValues(alpha: 0.82),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!isCompact) ...[
                      const SizedBox(height: 2),
                      Text(
                        widget.program.timeRangeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: const TextStyle(
                          fontSize: 11,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: AppColors.inkMuted,
                        ),
                      ),
                    ],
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

    return SizedBox(
      width: 34,
      height: 24,
      child: (logoUrl != null && logoUrl!.startsWith('http'))
          ? CachedNetworkImage(
              imageUrl: logoUrl!,
              fit: BoxFit.contain,
              memCacheWidth: 80,
              memCacheHeight: 56,
              maxWidthDiskCache: 96,
              maxHeightDiskCache: 72,
              fadeInDuration: Duration.zero,
              filterQuality: FilterQuality.low,
              errorWidget: (_, _, _) => _fallback(initials),
            )
          : _fallback(initials),
    );
  }

  Widget _fallback(String initials) => Center(
        child: Text(
          initials,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: AppColors.inkMuted,
          ),
        ),
      );
}

class _QuietInlineAction extends StatefulWidget {
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  const _QuietInlineAction({
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  @override
  State<_QuietInlineAction> createState() => _QuietInlineActionState();
}

class _QuietInlineActionState extends State<_QuietInlineAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            decoration: BoxDecoration(
              color: _hovered
                  ? AppColors.ink.withValues(alpha: 0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
