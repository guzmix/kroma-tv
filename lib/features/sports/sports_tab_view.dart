import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/models/channel.dart';
import '../../data/models/sport_event.dart';
import '../mobile/mobile_theme.dart';
import 'sports_provider.dart';
import 'widgets/sports_visual_widgets.dart';

/// Visual broadcast matchday hub for Desktop / Android TV / Fire TV and Mobile
/// OLED. Organizes live action and upcoming schedules day-by-day with large
/// team crests, dark-theme competition emblems, and real IPTV channel logos.
class SportsTabView extends ConsumerStatefulWidget {
  final bool isMobile;
  final bool autoLoad;
  final ValueChanged<Channel> onPlayChannel;
  final ValueChanged<String> onSearchChannel;
  final VoidCallback? onFocusHeader;

  const SportsTabView({
    super.key,
    this.isMobile = false,
    this.autoLoad = true,
    required this.onPlayChannel,
    required this.onSearchChannel,
    this.onFocusHeader,
  });

  @override
  ConsumerState<SportsTabView> createState() => _SportsTabViewState();
}

class _SportsTabViewState extends ConsumerState<SportsTabView> {
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    if (widget.autoLoad) {
      Future.microtask(() {
        if (!mounted) return;
        unawaited(
          ref.read(sportsScheduleProvider.notifier).ensureLoaded(fullWeek: true),
        );
      });
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Color get _canvas =>
      widget.isMobile ? MobileColors.canvas : AppColors.canvas;
  Color get _surfaceElevated =>
      widget.isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
  Color get _ink => widget.isMobile ? MobileColors.ink : AppColors.ink;
  Color get _inkSecondary =>
      widget.isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
  Color get _inkMuted =>
      widget.isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

  void _handleEventPrimaryAction(SportEvent event) {
    if (!event.hasChannels) {
      _showChannelPicker(event);
      return;
    }
    final allVariants = event.allChannelVariants;
    if (allVariants.length == 1) {
      widget.onPlayChannel(allVariants.first);
      return;
    }
    _showChannelPicker(event);
  }

  Future<void> _showChannelPicker(SportEvent event) {
    return showSportEventChannelPicker(
      context,
      event: event,
      isMobile: widget.isMobile,
      onPlayChannel: widget.onPlayChannel,
      onSearchChannel: widget.onSearchChannel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final schedule = ref.watch(sportsScheduleProvider);
    final notifier = ref.read(sportsScheduleProvider.notifier);
    final nowLocal = DateTime.now();

    final liveEvents = schedule.liveEvents;
    final upcomingEvents = schedule.upcomingEvents;
    final upcomingByDay = schedule.upcomingByDay;
    final finishedEvents = schedule.finishedEvents;
    final availableDays = schedule.availableDays;

    final hasAnyVisible = liveEvents.isNotEmpty ||
        upcomingEvents.isNotEmpty ||
        finishedEvents.isNotEmpty;

    final horizontalPad = widget.isMobile ? 16.0 : 28.0;

    final body = CustomScrollView(
      controller: _scrollCtrl,
      physics: widget.isMobile
          ? const AlwaysScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      slivers: [
        // ── Compact 2-Line Top Control Strip (Sport Filters + Refresh / Date Rail)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              widget.isMobile ? 8 : 14,
              horizontalPad,
              4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: _buildFilterStrip(schedule, notifier)),
                    const SizedBox(width: 10),
                    _buildRefreshAction(schedule, notifier),
                  ],
                ),
                if (availableDays.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buildDayCalendarRail(
                    schedule,
                    notifier,
                    availableDays,
                    nowLocal,
                  ),
                ],
              ],
            ),
          ),
        ),

        if (schedule.isLoading && schedule.events.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: AppColors.signalAmber,
              ),
            ),
          )
        else if (!hasAnyVisible)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _buildEmptyState(schedule, notifier),
          )
        else ...[
          // ── Live Now Section ───────────────────────────────────────────────
          if (liveEvents.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  10,
                  horizontalPad,
                  0,
                ),
                child: _QuietSectionTitle(
                  title: 'En directo ahora',
                  isLive: true,
                  ink: _ink,
                ),
              ),
            ),
            _buildEventsGridSliver(
              liveEvents,
              nowLocal: nowLocal,
              horizontalPad: horizontalPad,
            ),
          ],

          // ── Upcoming Schedule Organized Day-by-Day ─────────────────────────
          if (upcomingEvents.isNotEmpty) ...[
            for (var dIdx = 0; dIdx < upcomingByDay.length; dIdx++) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPad,
                    (dIdx == 0 && liveEvents.isEmpty) ? 12 : 22,
                    horizontalPad,
                    0,
                  ),
                  child: _DaySectionBanner(
                    day: upcomingByDay[dIdx].day,
                    nowLocal: nowLocal,
                    isMobile: widget.isMobile,
                  ),
                ),
              ),
              _buildEventsGridSliver(
                upcomingByDay[dIdx].events,
                nowLocal: nowLocal,
                horizontalPad: horizontalPad,
              ),
            ],
          ],

          // ── Recently Finished ──────────────────────────────────────────────
          if (finishedEvents.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  22,
                  horizontalPad,
                  0,
                ),
                child: _QuietSectionTitle(
                  title: 'Recién finalizados',
                  isLive: false,
                  ink: _inkSecondary,
                ),
              ),
            ),
            _buildEventsGridSliver(
              finishedEvents,
              nowLocal: nowLocal,
              horizontalPad: horizontalPad,
            ),
          ],

          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ],
    );

    return Container(
      color: _canvas,
      child: widget.isMobile
          ? SafeArea(
              bottom: false,
              child: RefreshIndicator(
                color: AppColors.signalAmber,
                backgroundColor: _surfaceElevated,
                onRefresh: () => notifier.refresh(forceApi: true),
                child: body,
              ),
            )
          : body,
    );
  }

  Widget _buildRefreshAction(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
  ) {
    if (widget.isMobile) {
      return IconButton(
        tooltip: 'Actualizar deportes',
        visualDensity: VisualDensity.compact,
        onPressed:
            schedule.isLoading ? null : () => notifier.refresh(forceApi: true),
        icon: schedule.isLoading
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.signalAmber,
                ),
              )
            : Icon(
                Icons.refresh_rounded,
                size: 20,
                color: _inkSecondary,
              ),
      );
    }

    return _FocusUpGuard(
      onMoveUp: widget.onFocusHeader,
      child: TvFocusable(
        onTap:
            schedule.isLoading ? null : () => notifier.refresh(forceApi: true),
        builder: (context, highlighted, focused) => AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: focused
                ? AppColors.surfaceLift
                : (highlighted ? _surfaceElevated : Colors.transparent),
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(
              color: focused ? AppColors.focusRing : Colors.transparent,
              width: focused ? 1.6 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (schedule.isLoading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: AppColors.signalAmber,
                  ),
                )
              else
                Icon(
                  Icons.refresh_rounded,
                  size: 16,
                  color: highlighted ? _ink : _inkSecondary,
                ),
              const SizedBox(width: 5),
              Text(
                'Actualizar',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: highlighted ? _ink : _inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterStrip(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
  ) {
    const filters = [
      (SportsFilter.all, 'Todos', Icons.grid_view_rounded),
      (SportsFilter.live, 'En directo', Icons.sensors_rounded),
      (SportsFilter.football, 'Fútbol', Icons.sports_soccer_rounded),
      (SportsFilter.basketball, 'Baloncesto', Icons.sports_basketball_rounded),
      (
        SportsFilter.americanFootball,
        'Fútbol americano',
        Icons.sports_football_rounded,
      ),
      (SportsFilter.tennis, 'Tenis', Icons.sports_tennis_rounded),
      (SportsFilter.padel, 'Pádel', Icons.sports_tennis_outlined),
      (SportsFilter.motorsport, 'Motor', Icons.sports_motorsports_rounded),
      (SportsFilter.other, 'Otros', Icons.emoji_events_outlined),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < filters.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _FocusUpGuard(
              onMoveUp: widget.isMobile ? null : widget.onFocusHeader,
              child: _SportsFilterChip(
                label: filters[i].$2,
                icon: filters[i].$3,
                selected: schedule.activeFilter == filters[i].$1,
                hasLiveDot: filters[i].$1 == SportsFilter.live &&
                    schedule.totalLiveCount > 0,
                isMobile: widget.isMobile,
                onTap: () => notifier.setFilter(filters[i].$1),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDayCalendarRail(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
    List<DateTime> days,
    DateTime nowLocal,
  ) {
    final selectedDay = schedule.selectedDay;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _DayFilterChip(
            label: 'Todos',
            hasLive: false,
            selected: selectedDay == null,
            isMobile: widget.isMobile,
            onTap: () => notifier.setSelectedDay(null),
          ),
          for (final day in days) ...[
            const SizedBox(width: 8),
            _DayFilterChip(
              label: formatCompactDayChipLabel(day, nowLocal),
              hasLive: schedule.liveCountForDay(day) > 0,
              selected: selectedDay != null &&
                  selectedDay.year == day.year &&
                  selectedDay.month == day.month &&
                  selectedDay.day == day.day,
              isMobile: widget.isMobile,
              onTap: () {
                final isSame = selectedDay != null &&
                    selectedDay.year == day.year &&
                    selectedDay.month == day.month &&
                    selectedDay.day == day.day;
                notifier.setSelectedDay(isSame ? null : day);
              },
            ),
          ],
        ],
      ),
    );
  }

  /// Renders compact, fully clickable Apple TV / YouTube TV-inspired sports
  /// cards in a responsive 3–4 column grid on Desktop/TV and 1–2 columns on
  /// mobile/narrow viewports.
  Widget _buildEventsGridSliver(
    List<SportEvent> events, {
    required DateTime nowLocal,
    required double horizontalPad,
  }) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontalPad, 12, horizontalPad, 0),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final int columns;
          if (widget.isMobile) {
            columns = width >= 680 ? 2 : 1;
          } else if (width >= 1220) {
            columns = 4;
          } else if (width >= 860) {
            columns = 3;
          } else if (width >= 560) {
            columns = 2;
          } else {
            columns = 1;
          }
          const spacing = 14.0;

          if (columns == 1) {
            return SliverList.separated(
              itemCount: events.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (_, idx) => RepaintBoundary(
                child: _CompactSportsCard(
                  event: events[idx],
                  nowLocal: nowLocal,
                  isMobile: widget.isMobile,
                  expandHeight: false,
                  onTap: () => _handleEventPrimaryAction(events[idx]),
                ),
              ),
            );
          }

          final cardWidth =
              ((width - spacing * (columns - 1)) / columns).clamp(120.0, 900.0);
          final textScale =
              MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.4);
          final cardHeight = (cardWidth * 9 / 16) + (116.0 * textScale);

          return SliverGrid.builder(
            itemCount: events.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: spacing,
              mainAxisSpacing: spacing,
              mainAxisExtent: cardHeight,
            ),
            itemBuilder: (_, idx) => RepaintBoundary(
              child: _CompactSportsCard(
                event: events[idx],
                nowLocal: nowLocal,
                isMobile: widget.isMobile,
                expandHeight: true,
                onTap: () => _handleEventPrimaryAction(events[idx]),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
  ) {
    final isFiltered = schedule.activeFilter != SportsFilter.all ||
        schedule.selectedDay != null;
    final title = isFiltered
        ? 'Sin eventos para este filtro'
        : 'Sin eventos deportivos programados ahora';
    final subtitle = isFiltered
        ? 'Vuelve a «Todos» para ver la agenda completa de competiciones y directos del EPG.'
        : (schedule.errorMessage ??
            'Actualiza la guía EPG o pulsa Actualizar para consultar la jornada deportiva.');

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sports_outlined,
              size: 40,
              color: _inkMuted,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: _ink,
              ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  color: _inkSecondary,
                  height: 1.4,
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: isFiltered
                  ? () {
                      notifier.setSelectedDay(null);
                      notifier.setFilter(SportsFilter.all);
                    }
                  : () => notifier.refresh(forceApi: true),
              icon: Icon(
                isFiltered ? Icons.filter_alt_off_rounded : Icons.refresh_rounded,
                size: 18,
              ),
              label: Text(isFiltered ? 'Ver todos' : 'Actualizar'),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// NAVIGATION & SECTION CHROME
// ============================================================================

class _FocusUpGuard extends StatelessWidget {
  final VoidCallback? onMoveUp;
  final Widget child;

  const _FocusUpGuard({this.onMoveUp, required this.child});

  @override
  Widget build(BuildContext context) {
    if (onMoveUp == null) return child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowUp) {
          onMoveUp!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}

class _QuietSectionTitle extends StatelessWidget {
  final String title;
  final bool isLive;
  final Color ink;

  const _QuietSectionTitle({
    required this.title,
    required this.isLive,
    required this.ink,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (isLive)
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsets.only(right: 8),
            decoration: const BoxDecoration(
              color: AppColors.onAirRed,
              shape: BoxShape.circle,
            ),
          ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
        ),
      ],
    );
  }
}

/// Clean, discreet day heading above each calendar day's match grid.
class _DaySectionBanner extends StatelessWidget {
  final DateTime day;
  final DateTime nowLocal;
  final bool isMobile;

  const _DaySectionBanner({
    required this.day,
    required this.nowLocal,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final label = formatEditorialDayTitle(day, nowLocal);

    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: AppFonts.sans,
        fontSize: isMobile ? 14 : 15,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
    );
  }
}

/// Unified compact filter pill for sport disciplines (white active pill, subtle
/// dark gray inactive pill, zero numeric counters).
class _SportsFilterChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool hasLiveDot;
  final bool isMobile;
  final VoidCallback onTap;

  const _SportsFilterChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.hasLiveDot,
    required this.isMobile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final surface = isMobile ? MobileColors.surface : AppColors.surface;
    final elevated =
        isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final canvas = isMobile ? MobileColors.canvas : AppColors.canvas;

    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final bgColor = selected
            ? ink
            : (focused
                ? AppColors.surfaceLift
                : (highlighted ? elevated : surface));
        final fgColor = selected ? canvas : (highlighted ? ink : inkSecondary);
        final borderColor = focused
            ? AppColors.signalAmber
            : (selected ? ink : hairline);

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(
              color: borderColor,
              width: focused ? 1.8 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected
                    ? canvas
                    : (hasLiveDot ? AppColors.onAirRed : fgColor),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fgColor,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Compact single-line date pill matching [_SportsFilterChip] exactly (white
/// active state, subtle dark gray inactive state, zero numeric counters).
class _DayFilterChip extends StatelessWidget {
  final String label;
  final bool hasLive;
  final bool selected;
  final bool isMobile;
  final VoidCallback onTap;

  const _DayFilterChip({
    required this.label,
    required this.hasLive,
    required this.selected,
    required this.isMobile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final surface = isMobile ? MobileColors.surface : AppColors.surface;
    final elevated =
        isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final canvas = isMobile ? MobileColors.canvas : AppColors.canvas;

    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final bgColor = selected
            ? ink
            : (focused
                ? AppColors.surfaceLift
                : (highlighted ? elevated : surface));
        final fgColor = selected ? canvas : (highlighted ? ink : inkSecondary);
        final borderColor = focused
            ? AppColors.signalAmber
            : (selected ? ink : hairline);

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(
              color: borderColor,
              width: focused ? 1.8 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: fgColor,
                ),
              ),
              if (hasLive) ...[
                const SizedBox(width: 5),
                Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                    color: AppColors.onAirRed,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

// ============================================================================
// COMPACT FLAT SPORTS CARD (APPLE TV DIAGONAL SPLIT + YOUTUBE TV METADATA)
// ============================================================================

class _CompactSportsCard extends StatelessWidget {
  final SportEvent event;
  final DateTime nowLocal;
  final bool isMobile;
  final bool expandHeight;
  final VoidCallback onTap;

  const _CompactSportsCard({
    required this.event,
    required this.nowLocal,
    required this.isMobile,
    required this.expandHeight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final surface = isMobile ? MobileColors.surface : AppColors.surface;
    final elevated =
        isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final hairlineStrong =
        isMobile ? MobileColors.hairlineStrong : AppColors.hairlineStrong;
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    final parsedPass = event.hasMatchup ? null : parseEventPassTitle(event.title);
    final metaLine = formatCardMetaLine(
      event,
      sessionTag: parsedPass?.sessionTag,
    );
    final headline = _buildHeadline(parsedPass?.headline);
    final secondaryLine = _buildSecondaryLine();

    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final borderColor = focused
            ? AppColors.signalAmber
            : (highlighted ? hairlineStrong : hairline);

        final borderRadius = BorderRadius.circular(AppRadii.lg);
        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: focused
                ? AppColors.surfaceLift
                : (highlighted ? elevated : surface),
            borderRadius: borderRadius,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(
              color: borderColor,
              width: focused ? 2.0 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: expandHeight ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              event.hasMatchup
                  ? DiagonalMatchupArtwork(
                      event: event,
                      isMobile: isMobile,
                    )
                  : DiagonalCompetitionArtwork(
                      event: event,
                      isMobile: isMobile,
                    ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      metaLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: inkSecondary,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      headline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        fontFeatures: event.hasScore
                            ? const [FontFeature.tabularFigures()]
                            : null,
                        color: ink,
                        height: 1.25,
                      ),
                    ),
                    if (secondaryLine != null) ...[
                      const SizedBox(height: 5),
                      Text(
                        secondaryLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: inkMuted,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _buildHeadline(String? parsedPassHeadline) {
    if (event.hasMatchup) {
      if (event.hasScore) {
        return '${event.homeTeam} ${event.homeScore} - ${event.awayScore} ${event.awayTeam}';
      }
      return '${event.homeTeam} vs ${event.awayTeam}';
    }
    return parsedPassHeadline ?? event.title;
  }

  String? _buildSecondaryLine() {
    if (!event.hasChannels) {
      final broadcast = formatOfficialBroadcastLine(event);
      if (broadcast != null) return broadcast;
      final venue = event.venue?.trim();
      if (venue != null && venue.isNotEmpty) {
        return venue;
      }
      return 'Pulsa para buscar en tu lista IPTV';
    }
    final venue = event.venue?.trim();
    if (venue != null && venue.isNotEmpty) {
      return venue;
    }
    if (event.isUpcoming) {
      return formatRelativeCountdown(event.startTimeLocal, nowLocal);
    }
    return null;
  }
}

// ============================================================================
// CHANNEL / SIGNAL PICKERS (TV/DESKTOP DIALOG & MOBILE BOTTOM SHEET)
// ============================================================================

class _TvChannelPickerDialog extends StatelessWidget {
  final SportEvent event;
  final ValueChanged<Channel> onSelect;
  final VoidCallback onSearch;

  const _TvChannelPickerDialog({
    required this.event,
    required this.onSelect,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final headline = formatModalEventTitle(event);
    final hasChannels = event.hasChannels;
    final subtitle = hasChannels
        ? '${formatShortCompetitionName(event.competition)} · Elegir señal'
        : '${formatShortCompetitionName(event.competition)} · Sin canal en tu EPG';

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        side: const BorderSide(color: AppColors.hairlineStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CompetitionLogoBadge(
                    logoUrl: resolveCompetitionLogoUrl(event),
                    sport: event.sport,
                    accentColor: AppColors.hairlineStrong,
                    size: 32,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Cerrar',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (hasChannels) ...[
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 4),
                    children: [
                      for (var gIdx = 0;
                          gIdx < event.matchedChannels.length;
                          gIdx++) ...[
                        if (gIdx > 0) const SizedBox(height: 16),
                        _ChannelGroupSection(
                          group: event.matchedChannels[gIdx],
                          isPrimaryGroup: gIdx == 0,
                          isMobile: false,
                          onSelect: onSelect,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(height: 1, color: AppColors.hairline),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: onSearch,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.inkSecondary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    icon: const Icon(Icons.search_rounded, size: 15),
                    label: const Text(
                      'Buscar otro canal',
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ] else ...[
                _NoEpgOfficialBroadcastBody(
                  event: event,
                  isMobile: false,
                  onSearch: onSearch,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileChannelPickerSheet extends StatelessWidget {
  final SportEvent event;
  final ValueChanged<Channel> onSelect;
  final VoidCallback onSearch;

  const _MobileChannelPickerSheet({
    required this.event,
    required this.onSelect,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final headline = formatModalEventTitle(event);
    final hasChannels = event.hasChannels;
    final subtitle = hasChannels
        ? '${formatShortCompetitionName(event.competition)} · Elegir señal'
        : '${formatShortCompetitionName(event.competition)} · Sin canal en tu EPG';

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.76,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: MobileColors.hairlineStrong,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  CompetitionLogoBadge(
                    logoUrl: resolveCompetitionLogoUrl(event),
                    sport: event.sport,
                    accentColor: MobileColors.hairlineStrong,
                    size: 30,
                    isMobile: true,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: MobileColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: MobileColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: MobileColors.inkSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (hasChannels) ...[
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 6),
                    children: [
                      for (var gIdx = 0;
                          gIdx < event.matchedChannels.length;
                          gIdx++) ...[
                        if (gIdx > 0) const SizedBox(height: 14),
                        _ChannelGroupSection(
                          group: event.matchedChannels[gIdx],
                          isPrimaryGroup: gIdx == 0,
                          isMobile: true,
                          onSelect: onSelect,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(height: 1, color: MobileColors.hairline),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: onSearch,
                    style: TextButton.styleFrom(
                      foregroundColor: MobileColors.inkSecondary,
                    ),
                    icon: const Icon(Icons.search_rounded, size: 16),
                    label: const Text(
                      'Buscar otro canal',
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ] else ...[
                _NoEpgOfficialBroadcastBody(
                  event: event,
                  isMobile: true,
                  onSearch: onSearch,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NoEpgOfficialBroadcastBody extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final VoidCallback onSearch;

  const _NoEpgOfficialBroadcastBody({
    required this.event,
    required this.isMobile,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final surface = isMobile ? MobileColors.surface : AppColors.canvas;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final accent = isMobile ? MobileColors.accent : AppColors.signalAmber;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Sin canal en tu EPG',
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Este evento no aparece en la guía EPG de tu lista IPTV actual, así que no se abrirá ningún canal al azar.',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  color: inkSecondary,
                  height: 1.4,
                ),
              ),
              if (event.hasOfficialBroadcasts) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(color: accent.withValues(alpha: 0.34)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.tv_rounded, size: 15, color: accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Dónde verlo: ${event.officialBroadcastSummary}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (isMobile)
          OutlinedButton.icon(
            onPressed: onSearch,
            style: OutlinedButton.styleFrom(
              foregroundColor: ink,
              side: BorderSide(color: hairline),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
            ),
            icon: const Icon(Icons.search_rounded, size: 16),
            label: const Text(
              'Buscar en tu lista IPTV',
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else
          Align(
            alignment: Alignment.centerRight,
            child: TvFocusable(
              autofocus: true,
              onTap: onSearch,
              builder: (context, highlighted, focused) => AnimatedContainer(
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 110),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: focused
                      ? AppColors.surfaceLift
                      : (highlighted
                          ? AppColors.surfaceElevated
                          : Colors.transparent),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: focused
                        ? AppColors.focusRing
                        : AppColors.hairlineStrong,
                    width: focused ? 1.8 : 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.search_rounded, size: 15, color: ink),
                    const SizedBox(width: 6),
                    Text(
                      'Buscar en tu lista IPTV',
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Renders one logical channel group cleanly: logo + sanitized channel name
/// once in the group header (with a single discreet `Recomendado` tag on the
/// primary option only), followed by compact divided signal rows.
class _ChannelGroupSection extends StatelessWidget {
  final SportChannelGroup group;
  final bool isPrimaryGroup;
  final bool isMobile;
  final ValueChanged<Channel> onSelect;

  const _ChannelGroupSection({
    required this.group,
    required this.isPrimaryGroup,
    required this.isMobile,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final listSurface = isMobile ? MobileColors.surface : AppColors.canvas;
    final cleanChannelTitle = formatCleanChannelTitle(group.displayName);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SportChannelLogoWell(
              logoUrl: group.primaryChannel.logoUrl,
              channelName: cleanChannelTitle,
              width: 38,
              height: 24,
              highlighted: false,
              isMobile: isMobile,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                cleanChannelTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ),
            if (isPrimaryGroup) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: ink.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  'Recomendado',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: inkSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: listSurface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: hairline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var vIdx = 0; vIdx < group.variants.length; vIdx++) ...[
                if (vIdx > 0) Container(height: 1, color: hairline),
                _ChannelSignalRow(
                  channel: group.variants[vIdx],
                  autofocus: !isMobile && isPrimaryGroup && vIdx == 0,
                  isMobile: isMobile,
                  onTap: () => onSelect(group.variants[vIdx]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ChannelSignalRow extends StatelessWidget {
  final Channel channel;
  final bool autofocus;
  final bool isMobile;
  final VoidCallback onTap;

  const _ChannelSignalRow({
    required this.channel,
    required this.autofocus,
    required this.isMobile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final badge = ChannelNameNormalizer.extractBadgeFromName(channel.name);
    final isFav = isFavoriteChannelGroup(
      channel.groupName,
      isFavoriteFlag: channel.isFavorite,
    );
    final cleanGroup = formatCleanM3uGroupName(channel.groupName);
    final isBackup =
        RegExp(r'\bbackup\b', caseSensitive: false).hasMatch(channel.name);
    final originLabel = isBackup ? '$cleanGroup · Backup' : cleanGroup;

    if (isMobile) {
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: _buildRowContent(
            ink: ink,
            inkSecondary: inkSecondary,
            originLabel: originLabel,
            isFav: isFav,
            badge: badge,
            showPlayIcon: false,
          ),
        ),
      );
    }

    return TvFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final rowBg = focused
            ? AppColors.surfaceLift
            : (highlighted
                ? AppColors.ink.withValues(alpha: 0.05)
                : Colors.transparent);

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 100),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: rowBg,
            border: focused
                ? Border.all(
                    color: AppColors.focusRing.withValues(alpha: 0.55),
                    width: 1.2,
                  )
                : null,
          ),
          child: _buildRowContent(
            ink: ink,
            inkSecondary: inkSecondary,
            originLabel: originLabel,
            isFav: isFav,
            badge: badge,
            showPlayIcon: highlighted || focused,
          ),
        );
      },
    );
  }

  Widget _buildRowContent({
    required Color ink,
    required Color inkSecondary,
    required String originLabel,
    required bool isFav,
    required String? badge,
    required bool showPlayIcon,
  }) {
    return Row(
      children: [
        if (isFav) ...[
          Icon(
            Icons.star_rounded,
            size: 13,
            color: inkSecondary,
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            originLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: ink,
            ),
          ),
        ),
        if (badge != null) ...[
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadii.xs),
            ),
            child: Text(
              badge,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: inkSecondary,
              ),
            ),
          ),
        ],
        if (!isMobile) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 16,
            child: showPlayIcon
                ? Icon(
                    Icons.play_arrow_rounded,
                    size: 16,
                    color: ink,
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ],
    );
  }
}

/// Shared channel/signal picker modal used by both [SportsTabView] and
/// [UnifiedHomeView] so mobile bottom sheets and TV/Desktop dialogs stay
/// visually and behaviorally identical.
Future<void> showSportEventChannelPicker(
  BuildContext context, {
  required SportEvent event,
  required bool isMobile,
  required ValueChanged<Channel> onPlayChannel,
  required ValueChanged<String> onSearchChannel,
}) async {
  if (isMobile) {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: MobileColors.canvas,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      isScrollControlled: true,
      builder: (sheetCtx) => _MobileChannelPickerSheet(
        event: event,
        onSelect: (ch) {
          Navigator.of(sheetCtx).pop();
          onPlayChannel(ch);
        },
        onSearch: () {
          Navigator.of(sheetCtx).pop();
          onSearchChannel(event.searchQuery);
        },
      ),
    );
    return;
  }

  await showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (dialogCtx) => _TvChannelPickerDialog(
      event: event,
      onSelect: (ch) {
        Navigator.of(dialogCtx).pop();
        onPlayChannel(ch);
      },
      onSearch: () {
        Navigator.of(dialogCtx).pop();
        onSearchChannel(event.searchQuery);
      },
    ),
  );
}
