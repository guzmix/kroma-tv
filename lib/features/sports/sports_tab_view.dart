import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/models/channel.dart';
import '../../data/models/sport_event.dart';
import '../../data/services/sports_events_service.dart';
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
        unawaited(ref.read(sportsScheduleProvider.notifier).ensureLoaded());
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
  Color get _surface =>
      widget.isMobile ? MobileColors.surface : AppColors.surface;
  Color get _surfaceElevated =>
      widget.isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
  Color get _hairline =>
      widget.isMobile ? MobileColors.hairline : AppColors.hairline;
  Color get _hairlineStrong =>
      widget.isMobile ? MobileColors.hairlineStrong : AppColors.hairlineStrong;
  Color get _ink => widget.isMobile ? MobileColors.ink : AppColors.ink;
  Color get _inkSecondary =>
      widget.isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
  Color get _inkMuted =>
      widget.isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

  void _handleEventPrimaryAction(SportEvent event) {
    if (!event.hasChannels) {
      widget.onSearchChannel(event.searchQuery);
      return;
    }
    final allVariants = event.allChannelVariants;
    if (allVariants.length == 1) {
      widget.onPlayChannel(allVariants.first);
      return;
    }
    _showChannelPicker(event);
  }

  Future<void> _showChannelPicker(SportEvent event) async {
    if (widget.isMobile) {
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
            widget.onPlayChannel(ch);
          },
          onSearch: () {
            Navigator.of(sheetCtx).pop();
            widget.onSearchChannel(event.searchQuery);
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
          widget.onPlayChannel(ch);
        },
        onSearch: () {
          Navigator.of(dialogCtx).pop();
          widget.onSearchChannel(event.searchQuery);
        },
      ),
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

    // On desktop/TV, showcase the #1 marquee event full-width (first live
    // match if live exists; otherwise first upcoming match on the first day
    // when there are 2+ upcoming events).
    final bool featureLiveSpotlight = !widget.isMobile && liveEvents.isNotEmpty;
    final SportEvent? liveSpotlight =
        featureLiveSpotlight ? liveEvents.first : null;
    final List<SportEvent> otherLiveEvents =
        featureLiveSpotlight ? liveEvents.skip(1).toList() : liveEvents;

    final bool featureUpcomingSpotlight = !widget.isMobile &&
        liveEvents.isEmpty &&
        upcomingEvents.length >= 2;
    final SportEvent? upcomingSpotlight =
        featureUpcomingSpotlight ? upcomingEvents.first : null;

    final body = CustomScrollView(
      controller: _scrollCtrl,
      physics: widget.isMobile
          ? const AlwaysScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      slivers: [
        // ── Top Masthead + Discipline Filters + Day Calendar Rail ────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              widget.isMobile ? 12 : 20,
              horizontalPad,
              12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeaderRow(schedule, notifier),
                const SizedBox(height: 14),
                _buildFilterStrip(schedule, notifier),
                if (availableDays.isNotEmpty) ...[
                  const SizedBox(height: 12),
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
                padding: const EdgeInsets.only(top: 6),
                child: _SectionHeading(
                  title: 'En directo ahora',
                  count: liveEvents.length,
                  isLive: true,
                  horizontalPad: horizontalPad,
                  ink: _ink,
                  inkSecondary: _inkSecondary,
                  hairline: _hairline,
                ),
              ),
            ),
            if (liveSpotlight != null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  12,
                  horizontalPad,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: _SpotlightHeroCard(
                    event: liveSpotlight,
                    nowLocal: nowLocal,
                    onPrimaryAction: () =>
                        _handleEventPrimaryAction(liveSpotlight),
                    onSearchChannel: () =>
                        widget.onSearchChannel(liveSpotlight.searchQuery),
                  ),
                ),
              ),
            if (otherLiveEvents.isNotEmpty)
              _buildEventsGridSliver(
                otherLiveEvents,
                nowLocal: nowLocal,
                horizontalPad: horizontalPad,
                emphasizeLive: true,
              ),
          ],

          // ── Upcoming Schedule Organized Day-by-Day ─────────────────────────
          if (upcomingEvents.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(top: liveEvents.isNotEmpty ? 26 : 6),
                child: _SectionHeading(
                  title: 'Próximos eventos',
                  count: upcomingEvents.length,
                  isLive: false,
                  horizontalPad: horizontalPad,
                  ink: _ink,
                  inkSecondary: _inkSecondary,
                  hairline: _hairline,
                ),
              ),
            ),
            for (var dIdx = 0; dIdx < upcomingByDay.length; dIdx++) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPad,
                    dIdx == 0 ? 14 : 24,
                    horizontalPad,
                    0,
                  ),
                  child: _DaySectionBanner(
                    day: upcomingByDay[dIdx].day,
                    eventCount: upcomingByDay[dIdx].events.length,
                    nowLocal: nowLocal,
                    isMobile: widget.isMobile,
                  ),
                ),
              ),
              if (dIdx == 0 && upcomingSpotlight != null) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPad,
                    12,
                    horizontalPad,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _SpotlightHeroCard(
                      event: upcomingSpotlight,
                      nowLocal: nowLocal,
                      onPrimaryAction: () =>
                          _handleEventPrimaryAction(upcomingSpotlight),
                      onSearchChannel: () =>
                          widget.onSearchChannel(upcomingSpotlight.searchQuery),
                    ),
                  ),
                ),
                if (upcomingByDay[dIdx].events.length > 1)
                  _buildEventsGridSliver(
                    upcomingByDay[dIdx].events.skip(1).toList(),
                    nowLocal: nowLocal,
                    horizontalPad: horizontalPad,
                    emphasizeLive: false,
                  ),
              ] else
                _buildEventsGridSliver(
                  upcomingByDay[dIdx].events,
                  nowLocal: nowLocal,
                  horizontalPad: horizontalPad,
                  emphasizeLive: false,
                ),
            ],
          ],

          // ── Recently Finished ──────────────────────────────────────────────
          if (finishedEvents.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 26),
                child: _SectionHeading(
                  title: 'Recién finalizados',
                  count: finishedEvents.length,
                  isLive: false,
                  horizontalPad: horizontalPad,
                  ink: _ink,
                  inkSecondary: _inkSecondary,
                  hairline: _hairline,
                ),
              ),
            ),
            _buildEventsGridSliver(
              finishedEvents,
              nowLocal: nowLocal,
              horizontalPad: horizontalPad,
              emphasizeLive: false,
            ),
          ],

          const SliverToBoxAdapter(child: SizedBox(height: 32)),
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

  Widget _buildHeaderRow(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
  ) {
    final dayCount = schedule.availableDays.length;
    final subtitle = (!schedule.apiAvailable && schedule.lastUpdatedUtc != null)
        ? '${schedule.totalLiveCount} en directo, ${schedule.totalUpcomingCount} próximos (solo EPG local)'
        : dayCount > 1
            ? '${schedule.totalLiveCount} en directo, ${schedule.totalUpcomingCount} próximos en $dayCount días'
            : '${schedule.totalLiveCount} en directo, ${schedule.totalUpcomingCount} próximos';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Deportes',
                    style: TextStyle(
                      fontFamily: AppFonts.display,
                      fontSize: widget.isMobile ? 27 : 30,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      color: _ink,
                      height: 1.0,
                    ),
                  ),
                  if (schedule.totalLiveCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.onAirRed.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        border: Border.all(
                          color: AppColors.onAirRed.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: AppColors.onAirRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${schedule.totalLiveCount} en directo',
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: _ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: _inkSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        if (widget.isMobile)
          IconButton(
            tooltip: 'Actualizar deportes',
            onPressed: schedule.isLoading
                ? null
                : () => notifier.refresh(forceApi: true),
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
                    size: 22,
                    color: _inkSecondary,
                  ),
          )
        else
          _FocusUpGuard(
            onMoveUp: widget.onFocusHeader,
            child: TvFocusable(
              onTap: schedule.isLoading
                  ? null
                  : () => notifier.refresh(forceApi: true),
              builder: (context, highlighted, focused) => AnimatedContainer(
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 110),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: focused
                      ? AppColors.surfaceLift
                      : (highlighted ? _surfaceElevated : _surface),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: focused ? AppColors.focusRing : _hairlineStrong,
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
                    const SizedBox(width: 6),
                    Text(
                      'Actualizar',
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: highlighted ? _ink : _inkSecondary,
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

  Widget _buildFilterStrip(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
  ) {
    const filters = [
      (SportsFilter.all, 'Todos', Icons.grid_view_rounded),
      (SportsFilter.live, 'En directo', Icons.sensors_rounded),
      (SportsFilter.football, 'Fútbol', Icons.sports_soccer_rounded),
      (SportsFilter.basketball, 'Baloncesto', Icons.sports_basketball_rounded),
      (SportsFilter.padel, 'Pádel', Icons.sports_tennis_rounded),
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
                count: schedule.countForFilter(filters[i].$1),
                selected: schedule.activeFilter == filters[i].$1,
                isLiveChip: filters[i].$1 == SportsFilter.live,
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
          _DayCalendarPill(
            topLabel: 'Agenda',
            mainValue: 'Todos',
            count: schedule.sportFilteredEvents.length,
            hasLive: schedule.sportFilteredEvents.any((e) => e.isLive),
            selected: selectedDay == null,
            isMobile: widget.isMobile,
            onTap: () => notifier.setSelectedDay(null),
          ),
          for (final day in days) ...[
            const SizedBox(width: 8),
            _DayCalendarPill(
              topLabel: formatDayPillWeekday(day, nowLocal),
              mainValue: '${day.day}',
              count: schedule.countForDay(day),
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

  /// Renders events in a spacious max-2-column matchday canvas on desktop/TV
  /// (so every upcoming event card is large and crest-forward) and full-width
  /// on narrow viewports / mobile.
  Widget _buildEventsGridSliver(
    List<SportEvent> events, {
    required DateTime nowLocal,
    required double horizontalPad,
    required bool emphasizeLive,
  }) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontalPad, 12, horizontalPad, 0),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns = widget.isMobile || width < 820 ? 1 : 2;
          const spacing = 14.0;

          if (columns == 1) {
            return SliverList.separated(
              itemCount: events.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (_, idx) => _MatchdayEventCard(
                event: events[idx],
                nowLocal: nowLocal,
                isMobile: widget.isMobile,
                emphasizeLive: emphasizeLive,
                expandHeight: false,
                onPrimaryAction: () => _handleEventPrimaryAction(events[idx]),
                onSearchChannel: () =>
                    widget.onSearchChannel(events[idx].searchQuery),
              ),
            );
          }

          final rows = <List<SportEvent>>[];
          for (var i = 0; i < events.length; i += columns) {
            final end =
                (i + columns < events.length) ? i + columns : events.length;
            rows.add(events.sublist(i, end));
          }

          return SliverList.separated(
            itemCount: rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: spacing),
            itemBuilder: (_, rowIdx) {
              final rowItems = rows[rowIdx];
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < columns; c++) ...[
                      if (c > 0) const SizedBox(width: spacing),
                      Expanded(
                        child: c < rowItems.length
                            ? _MatchdayEventCard(
                                event: rowItems[c],
                                nowLocal: nowLocal,
                                isMobile: widget.isMobile,
                                emphasizeLive: emphasizeLive,
                                expandHeight: true,
                                onPrimaryAction: () =>
                                    _handleEventPrimaryAction(rowItems[c]),
                                onSearchChannel: () => widget
                                    .onSearchChannel(rowItems[c].searchQuery),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              );
            },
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

class _SectionHeading extends StatelessWidget {
  final String title;
  final int count;
  final bool isLive;
  final double horizontalPad;
  final Color ink;
  final Color inkSecondary;
  final Color hairline;

  const _SectionHeading({
    required this.title,
    required this.count,
    required this.isLive,
    required this.horizontalPad,
    required this.ink,
    required this.inkSecondary,
    required this.hairline,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      child: Row(
        children: [
          if (isLive)
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 8),
              decoration: const BoxDecoration(
                color: AppColors.onAirRed,
                shape: BoxShape.circle,
              ),
            )
          else
            Container(
              width: 3,
              height: 16,
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(
                color: AppColors.signalAmber,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
            ),
          Text(
            title,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.ink.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: inkSecondary,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: Container(height: 1, color: hairline)),
        ],
      ),
    );
  }
}

/// Editorial day divider banner separating each calendar day inside Upcoming
/// events with a large tabular calendar numeral and Spanish date heading.
class _DaySectionBanner extends StatelessWidget {
  final DateTime day;
  final int eventCount;
  final DateTime nowLocal;
  final bool isMobile;

  const _DaySectionBanner({
    required this.day,
    required this.eventCount,
    required this.nowLocal,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final isToday = day.year == today.year &&
        day.month == today.month &&
        day.day == today.day;
    final surface = isMobile ? MobileColors.surface : AppColors.surface;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;

    final label = formatEditorialDayTitle(day, nowLocal);
    final countLabel = eventCount == 1 ? '1 evento' : '$eventCount eventos';

    return Row(
      children: [
        Container(
          width: 40,
          height: 36,
          decoration: BoxDecoration(
            color: isToday
                ? AppColors.signalAmber.withValues(alpha: 0.16)
                : surface,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(
              color: isToday
                  ? AppColors.signalAmber.withValues(alpha: 0.50)
                  : hairline,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            '${day.day}',
            style: TextStyle(
              fontFamily: AppFonts.display,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: isToday ? AppColors.signalAmber : ink,
              height: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: isMobile ? 14 : 15,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          countLabel,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 12,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: inkSecondary,
          ),
        ),
      ],
    );
  }
}

class _SportsFilterChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final int count;
  final bool selected;
  final bool isLiveChip;
  final bool isMobile;
  final VoidCallback onTap;

  const _SportsFilterChip({
    required this.label,
    required this.icon,
    required this.count,
    required this.selected,
    required this.isLiveChip,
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

    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final bgColor = selected
            ? AppColors.signalAmber.withValues(alpha: 0.16)
            : (focused
                ? AppColors.surfaceLift
                : (highlighted ? elevated : surface));
        final borderColor = focused
            ? AppColors.focusRing
            : (selected
                ? AppColors.signalAmber.withValues(alpha: 0.6)
                : hairline);

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(
              color: borderColor,
              width: focused ? 1.6 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected
                    ? AppColors.signalAmber
                    : (isLiveChip && count > 0
                        ? AppColors.onAirRed
                        : inkSecondary),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected || highlighted ? ink : inkSecondary,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: selected ? AppColors.signalAmber : inkSecondary,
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

/// Interactive calendar day tile in the Day Rail (shows weekday, large tabular
/// day numeral, event count, and live pulse indicator).
class _DayCalendarPill extends StatelessWidget {
  final String topLabel;
  final String mainValue;
  final int count;
  final bool hasLive;
  final bool selected;
  final bool isMobile;
  final VoidCallback onTap;

  const _DayCalendarPill({
    required this.topLabel,
    required this.mainValue,
    required this.count,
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

    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final bg = selected
            ? AppColors.ink
            : (focused
                ? AppColors.surfaceLift
                : (highlighted ? elevated : surface));
        final fgPrimary = selected ? AppColors.canvas : ink;
        final fgSecondary = selected
            ? AppColors.canvas.withValues(alpha: 0.72)
            : inkSecondary;
        final borderColor = focused
            ? AppColors.signalAmber
            : (selected ? AppColors.ink : hairline);

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          constraints: const BoxConstraints(minWidth: 74),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(
              color: borderColor,
              width: focused ? 1.8 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        topLabel,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: fgSecondary,
                        ),
                      ),
                      if (hasLive) ...[
                        const SizedBox(width: 5),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: AppColors.onAirRed,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        mainValue,
                        style: TextStyle(
                          fontFamily: AppFonts.display,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: fgPrimary,
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '$count',
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: selected
                              ? AppColors.canvas.withValues(alpha: 0.72)
                              : AppColors.signalAmber,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

// ============================================================================
// SPOTLIGHT HERO CARD (FULL-WIDTH MARQUEE MATCHDAY ARENA ON DESKTOP / TV)
// ============================================================================

class _SpotlightHeroCard extends StatelessWidget {
  final SportEvent event;
  final DateTime nowLocal;
  final VoidCallback onPrimaryAction;
  final VoidCallback onSearchChannel;

  const _SpotlightHeroCard({
    required this.event,
    required this.nowLocal,
    required this.onPrimaryAction,
    required this.onSearchChannel,
  });

  @override
  Widget build(BuildContext context) {
    final tournamentAccent =
        resolveCompetitionAccentColor(event.competition, event.sport);
    final homeTint = event.hasMatchup
        ? resolveClubAccentColor(event.homeColorHex, event.homeTeam!)
        : tournamentAccent;
    final awayTint = event.hasMatchup
        ? resolveClubAccentColor(event.awayColorHex, event.awayTeam!)
        : tournamentAccent;
    final primaryGroup =
        event.hasChannels ? event.matchedChannels.first : null;
    final showSecondarySearch =
        event.hasChannels && !event.hasDirectEpgChannel;
    final compNorm = SportsEventsService.normalizeSearchText(event.competition);

    return TvFocusable(
      onTap: onPrimaryAction,
      builder: (context, highlighted, focused) {
        final borderColor = focused
            ? AppColors.signalAmber
            : (event.isLive
                ? AppColors.onAirRed.withValues(alpha: 0.42)
                : (highlighted ? AppColors.hairlineStrong : AppColors.hairline));

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 120),
          ),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: focused ? AppColors.surfaceLift : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(
              color: borderColor,
              width: focused ? 2.0 : 1,
            ),
          ),
          child: Stack(
            children: [
              // Ambient lighting (club dual-glow for matchups; discipline sweep for Event Pass)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: event.hasMatchup
                            ? [
                                homeTint.withValues(
                                  alpha: highlighted ? 0.16 : 0.12,
                                ),
                                Colors.transparent,
                                Colors.transparent,
                                awayTint.withValues(
                                  alpha: highlighted ? 0.16 : 0.12,
                                ),
                              ]
                            : [
                                tournamentAccent.withValues(
                                  alpha: highlighted ? 0.16 : 0.11,
                                ),
                                Colors.transparent,
                                Colors.transparent,
                                tournamentAccent.withValues(alpha: 0.05),
                              ],
                        stops: const [0.0, 0.38, 0.68, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
              if (!event.hasMatchup)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: EventDisciplineBackdropPainter(
                        sport: event.sport,
                        competitionNormalized: compNorm,
                        accent: tournamentAccent,
                      ),
                    ),
                  ),
                ),
              // Subtle ghosted tournament emblem watermark
              Positioned.fill(
                child: Align(
                  alignment: event.hasMatchup
                      ? Alignment.center
                      : Alignment.centerRight,
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: event.hasMatchup ? 0 : 172,
                      bottom: 24,
                    ),
                    child: TournamentWatermarkCrest(
                      event: event,
                      size: 132,
                      opacity: 0.065,
                    ),
                  ),
                ),
              ),
              // Top 2px tournament signature accent hairline
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  height: 2,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        tournamentAccent.withValues(alpha: 0.80),
                        tournamentAccent.withValues(alpha: 0.22),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Top competition emblem + venue + live/day status strip
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: TournamentIdentityHeader(
                            event: event,
                            large: true,
                          ),
                        ),
                        const SizedBox(width: 12),
                        _StatusBadge(
                          event: event,
                          nowLocal: nowLocal,
                          isMobile: false,
                        ),
                      ],
                    ),
                  ),

                  // Center hero stage: Matchup Face-Off OR Asymmetric Event Pass
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
                    child: event.hasMatchup
                        ? _buildHeroMatchupStage()
                        : _buildHeroEventPassStage(tournamentAccent),
                  ),

                  // Broadcast dock bar with real channel logo + CTA
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.canvas.withValues(alpha: 0.48),
                      border: const Border(
                        top: BorderSide(color: AppColors.hairline),
                      ),
                    ),
                    child: _BroadcastFooterRow(
                      event: event,
                      primaryGroup: primaryGroup,
                      showSecondarySearch: showSecondarySearch,
                      focused: focused,
                      isMobile: false,
                      large: true,
                      onSearchChannel: onSearchChannel,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeroMatchupStage() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      event.homeTeam!,
                      textAlign: TextAlign.right,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                        height: 1.2,
                      ),
                    ),
                    if (event.homeAbbr != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        event.homeAbbr!,
                        style: const TextStyle(
                          fontFamily: AppFonts.display,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.0,
                          color: AppColors.inkMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              SportTeamCrest(
                teamName: event.homeTeam!,
                logoUrl: event.homeLogoUrl,
                abbr: event.homeAbbr,
                colorHex: event.homeColorHex,
                sport: event.sport,
                size: 72,
              ),
            ],
          ),
        ),
        SizedBox(
          width: 170,
          child: _CenterScoreOrKickoff(
            event: event,
            nowLocal: nowLocal,
            hero: true,
            isMobile: false,
          ),
        ),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              SportTeamCrest(
                teamName: event.awayTeam!,
                logoUrl: event.awayLogoUrl,
                abbr: event.awayAbbr,
                colorHex: event.awayColorHex,
                sport: event.sport,
                size: 72,
              ),
              const SizedBox(width: 16),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      event.awayTeam!,
                      textAlign: TextAlign.left,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                        height: 1.2,
                      ),
                    ),
                    if (event.awayAbbr != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        event.awayAbbr!,
                        style: const TextStyle(
                          fontFamily: AppFonts.display,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.0,
                          color: AppColors.inkMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeroEventPassStage(Color tournamentAccent) {
    final parsed = parseEventPassTitle(event.title);
    final dayLabel =
        '${formatDayPillWeekday(event.localDate, nowLocal)} ${event.localDate.day}';

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (parsed.sessionTag != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: tournamentAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(
                        color: tournamentAccent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      parsed.sessionTag!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Text(
                  parsed.headline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AppFonts.display,
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                    color: AppColors.ink,
                    height: 1.06,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 22),
            color: AppColors.hairlineStrong,
          ),
          SizedBox(
            width: 152,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                _CenterScoreOrKickoff(
                  event: event,
                  nowLocal: nowLocal,
                  hero: true,
                  isMobile: false,
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.canvas.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    border: Border.all(color: AppColors.hairline),
                  ),
                  child: Text(
                    dayLabel,
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// MATCHDAY FACE-OFF CARD & DISTINCT EDITORIAL EVENT PASS CARD
// ============================================================================

class _MatchdayEventCard extends StatelessWidget {
  final SportEvent event;
  final DateTime nowLocal;
  final bool isMobile;
  final bool emphasizeLive;
  final bool expandHeight;
  final VoidCallback onPrimaryAction;
  final VoidCallback onSearchChannel;

  const _MatchdayEventCard({
    required this.event,
    required this.nowLocal,
    required this.isMobile,
    required this.emphasizeLive,
    required this.expandHeight,
    required this.onPrimaryAction,
    required this.onSearchChannel,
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

    final primaryGroup =
        event.hasChannels ? event.matchedChannels.first : null;
    final showSecondarySearch =
        event.hasChannels && !event.hasDirectEpgChannel;

    final tournamentAccent =
        resolveCompetitionAccentColor(event.competition, event.sport);
    final homeTint = event.hasMatchup
        ? resolveClubAccentColor(event.homeColorHex, event.homeTeam!)
        : tournamentAccent;
    final awayTint = event.hasMatchup
        ? resolveClubAccentColor(event.awayColorHex, event.awayTeam!)
        : tournamentAccent;
    final compNorm = SportsEventsService.normalizeSearchText(event.competition);

    return TvFocusable(
      onTap: onPrimaryAction,
      builder: (context, highlighted, focused) {
        final borderColor = focused
            ? AppColors.signalAmber
            : (emphasizeLive
                ? AppColors.onAirRed.withValues(alpha: 0.42)
                : (highlighted ? hairlineStrong : hairline));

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
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(
              color: borderColor,
              width: focused ? 1.8 : 1,
            ),
          ),
          child: Stack(
            children: [
              // Ambient glow (dual club tones on matchups; tournament wash on Event Pass)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: event.hasMatchup
                            ? [
                                homeTint.withValues(alpha: 0.10),
                                Colors.transparent,
                                awayTint.withValues(alpha: 0.09),
                              ]
                            : [
                                tournamentAccent.withValues(alpha: 0.13),
                                Colors.transparent,
                                tournamentAccent.withValues(alpha: 0.04),
                              ],
                        stops: const [0.0, 0.50, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
              if (!event.hasMatchup)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: EventDisciplineBackdropPainter(
                        sport: event.sport,
                        competitionNormalized: compNorm,
                        accent: tournamentAccent,
                      ),
                    ),
                  ),
                ),
              // Subtle ghosted tournament emblem watermark inside the arena
              Positioned.fill(
                child: Align(
                  alignment: event.hasMatchup
                      ? Alignment.center
                      : Alignment.centerRight,
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: event.hasMatchup ? 0 : (isMobile ? 94 : 114),
                      bottom: 18,
                    ),
                    child: TournamentWatermarkCrest(
                      event: event,
                      size: isMobile ? 96 : 112,
                      opacity: 0.06,
                    ),
                  ),
                ),
              ),
              // Top 2px tournament signature hairline
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  height: 2,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        tournamentAccent.withValues(alpha: 0.78),
                        tournamentAccent.withValues(alpha: 0.18),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.48, 1.0],
                    ),
                  ),
                ),
              ),
              Column(
                mainAxisSize:
                    expandHeight ? MainAxisSize.max : MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top strip: framed tournament emblem + competition name/venue + status
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isMobile ? 14 : 16,
                      14,
                      isMobile ? 14 : 16,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TournamentIdentityHeader(
                            event: event,
                            large: false,
                            isMobile: isMobile,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _StatusBadge(
                          event: event,
                          nowLocal: nowLocal,
                          isMobile: isMobile,
                        ),
                      ],
                    ),
                  ),

                  // Arena body: Symmetric Face-Off (teams) OR Asymmetric Broadcast Pass (non-team)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isMobile ? 12 : 16,
                      isMobile ? 14 : 16,
                      isMobile ? 12 : 16,
                      isMobile ? 14 : 16,
                    ),
                    child: event.hasMatchup
                        ? _buildFaceOffArena(ink)
                        : _buildEventPassArena(
                            ink,
                            inkSecondary,
                            hairlineStrong,
                            tournamentAccent,
                          ),
                  ),

                  if (expandHeight) const Spacer(),

                  // Integrated dark broadcast footer with real channel logo + CTA
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isMobile ? 14 : 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: (isMobile ? MobileColors.canvas : AppColors.canvas)
                          .withValues(alpha: 0.42),
                      border: Border(top: BorderSide(color: hairline)),
                    ),
                    child: _BroadcastFooterRow(
                      event: event,
                      primaryGroup: primaryGroup,
                      showSecondarySearch: showSecondarySearch,
                      focused: focused,
                      isMobile: isMobile,
                      large: false,
                      onSearchChannel: onSearchChannel,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFaceOffArena(Color ink) {
    final crestSize = isMobile ? 50.0 : 58.0;
    final centerWidth = isMobile ? 88.0 : 108.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SportTeamCrest(
                teamName: event.homeTeam!,
                logoUrl: event.homeLogoUrl,
                abbr: event.homeAbbr,
                colorHex: event.homeColorHex,
                sport: event.sport,
                size: crestSize,
                isMobile: isMobile,
              ),
              const SizedBox(height: 9),
              Text(
                event.homeTeam!,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: isMobile ? 13 : 14,
                  fontWeight: FontWeight.w600,
                  color: ink,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          width: centerWidth,
          child: _CenterScoreOrKickoff(
            event: event,
            nowLocal: nowLocal,
            hero: false,
            isMobile: isMobile,
          ),
        ),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SportTeamCrest(
                teamName: event.awayTeam!,
                logoUrl: event.awayLogoUrl,
                abbr: event.awayAbbr,
                colorHex: event.awayColorHex,
                sport: event.sport,
                size: crestSize,
                isMobile: isMobile,
              ),
              const SizedBox(height: 9),
              Text(
                event.awayTeam!,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: isMobile ? 13 : 14,
                  fontWeight: FontWeight.w600,
                  color: ink,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Asymmetric Broadcast Event Pass layout specifically crafted for non-team
  /// spectacles (F1, MotoGP, Cycling, Golf, UFC cards, Tennis tournaments).
  Widget _buildEventPassArena(
    Color ink,
    Color inkSecondary,
    Color dividerColor,
    Color tournamentAccent,
  ) {
    final parsed = parseEventPassTitle(event.title);
    final ticketWidth = isMobile ? 88.0 : 108.0;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left editorial headline + session tag
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (parsed.sessionTag != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: tournamentAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      border: Border.all(
                        color: tournamentAccent.withValues(alpha: 0.42),
                      ),
                    ),
                    child: Text(
                      parsed.sessionTag!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  parsed.headline,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.display,
                    fontSize: isMobile ? 22 : 25,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: ink,
                    height: 1.08,
                  ),
                ),
                if (parsed.sessionTag == null &&
                    event.statusDetail != null &&
                    event.statusDetail!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    event.statusDetail!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Vertical ticket perforation hairline
          Container(
            width: 1,
            margin: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 16),
            color: dividerColor,
          ),

          // Right timing ticket column
          SizedBox(
            width: ticketWidth,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                _CenterScoreOrKickoff(
                  event: event,
                  nowLocal: nowLocal,
                  hero: false,
                  isMobile: isMobile,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Center column of a matchday face-off: bold tabular live/final score OR big
/// kickoff clock with subtle countdown.
class _CenterScoreOrKickoff extends StatelessWidget {
  final SportEvent event;
  final DateTime nowLocal;
  final bool hero;
  final bool isMobile;

  const _CenterScoreOrKickoff({
    required this.event,
    required this.nowLocal,
    required this.hero,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    if (event.hasScore) {
      final scoreSize = hero ? 44.0 : (isMobile ? 28.0 : 32.0);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  event.homeScore!,
                  style: TextStyle(
                    fontFamily: AppFonts.display,
                    fontSize: scoreSize,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: ink,
                    height: 1.0,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '-',
                    style: TextStyle(
                      fontFamily: AppFonts.display,
                      fontSize: scoreSize * 0.72,
                      fontWeight: FontWeight.w600,
                      color: inkMuted,
                      height: 1.0,
                    ),
                  ),
                ),
                Text(
                  event.awayScore!,
                  style: TextStyle(
                    fontFamily: AppFonts.display,
                    fontSize: scoreSize,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: ink,
                    height: 1.0,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (event.isLive)
            Container(
              width: hero ? 42 : 28,
              height: 2,
              decoration: BoxDecoration(
                color: AppColors.onAirRed,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
            )
          else
            Text(
              'Final',
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: inkSecondary,
              ),
            ),
        ],
      );
    }

    if (event.isLive) {
      final liveLabel = event.hasMatchup
          ? 'VS'
          : ((event.statusDetail != null &&
                  event.statusDetail!.isNotEmpty &&
                  event.statusDetail!.toLowerCase() != 'en directo')
              ? event.statusDetail!
              : 'DIRECTO');
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              liveLabel,
              style: TextStyle(
                fontFamily: AppFonts.display,
                fontSize: hero ? 30 : 22,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color: event.hasMatchup ? ink : AppColors.onAirRed,
                height: 1.0,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            width: 28,
            height: 2,
            decoration: BoxDecoration(
              color: AppColors.onAirRed,
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
          ),
        ],
      );
    }

    // Upcoming event: prominent kickoff time + subtle countdown
    final clockText = formatClockHm(event.startTimeLocal);
    final countdown = formatRelativeCountdown(event.startTimeLocal, nowLocal);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          clockText,
          style: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: hero ? 38 : (isMobile ? 26 : 30),
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: AppColors.signalAmber,
            height: 1.0,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          countdown,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: inkSecondary,
          ),
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final SportEvent event;
  final DateTime nowLocal;
  final bool isMobile;

  const _StatusBadge({
    required this.event,
    required this.nowLocal,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;

    if (event.isLive) {
      final detail = event.statusDetail;
      final label = (detail != null &&
              detail.isNotEmpty &&
              detail.toLowerCase() != 'en directo')
          ? 'En directo  $detail'
          : 'En directo';
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.onAirRed.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(
            color: AppColors.onAirRed.withValues(alpha: 0.48),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: AppColors.onAirRed,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: ink,
              ),
            ),
          ],
        ),
      );
    }

    if (event.isFinished) {
      return Text(
        'Finalizado',
        style: TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: inkSecondary,
        ),
      );
    }

    final dayTag = formatDayPillWeekday(event.localDate, nowLocal);
    return Text(
      '$dayTag ${event.localDate.day}',
      style: TextStyle(
        fontFamily: AppFonts.sans,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: inkSecondary,
      ),
    );
  }
}

class _BroadcastFooterRow extends StatelessWidget {
  final SportEvent event;
  final SportChannelGroup? primaryGroup;
  final bool showSecondarySearch;
  final bool focused;
  final bool isMobile;
  final bool large;
  final VoidCallback onSearchChannel;

  const _BroadcastFooterRow({
    required this.event,
    required this.primaryGroup,
    required this.showSecondarySearch,
    required this.focused,
    required this.isMobile,
    required this.large,
    required this.onSearchChannel,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    final totalVersions = event.totalChannelVariants;
    final extraChannels = event.matchedChannels.length - 1;

    String? subMeta;
    if (primaryGroup != null) {
      final parts = <String>[];
      if (totalVersions > 1) {
        parts.add('$totalVersions versiones');
      } else if (extraChannels > 0) {
        parts.add('+$extraChannels canales');
      }
      if (!primaryGroup!.isDirectEpgMatch) {
        parts.add('Canal sugerido');
      }
      if (parts.isNotEmpty) subMeta = parts.join('  ');
    }

    return Row(
      children: [
        Expanded(
          child: primaryGroup != null
              ? Row(
                  children: [
                    SportChannelLogoWell(
                      logoUrl: primaryGroup!.primaryChannel.logoUrl,
                      channelName: primaryGroup!.displayName,
                      width: large ? 46 : 40,
                      height: large ? 28 : 26,
                      highlighted: primaryGroup!.isDirectEpgMatch,
                      isMobile: isMobile,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: primaryGroup!.isDirectEpgMatch
                                      ? AppColors.playingGreen
                                      : AppColors.signalAmber,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  primaryGroup!.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: AppFonts.sans,
                                    fontSize: large ? 13 : 12,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (subMeta != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              subMeta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppFonts.sans,
                                fontSize: 11,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                color: inkMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    Icon(
                      Icons.tv_off_outlined,
                      size: 15,
                      color: inkMuted,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        'Sin canal en el EPG',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 12,
                          color: inkMuted,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(width: 8),
        if (showSecondarySearch) ...[
          InkWell(
            onTap: onSearchChannel,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                Icons.search_rounded,
                size: 16,
                color: inkSecondary,
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
        _ActionPill(
          label: event.hasChannels ? 'Ver ahora' : 'Buscar canal',
          icon: event.hasChannels
              ? Icons.play_arrow_rounded
              : Icons.search_rounded,
          isPrimary: event.hasChannels,
          focused: focused,
          large: large,
        ),
      ],
    );
  }
}

class _ActionPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isPrimary;
  final bool focused;
  final bool large;

  const _ActionPill({
    required this.label,
    required this.icon,
    required this.isPrimary,
    required this.focused,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isPrimary
        ? (focused ? AppColors.signalAmber : AppColors.ink)
        : AppColors.surfaceElevated;
    final fg = isPrimary ? AppColors.canvas : AppColors.ink;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 14 : 11,
        vertical: large ? 8 : 6,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: isPrimary
            ? null
            : Border.all(
                color: focused ? AppColors.focusRing : AppColors.hairlineStrong,
              ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: large ? 17 : 15, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: large ? 13 : 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// CHANNEL / VERSION PICKERS (TV/DESKTOP DIALOG & MOBILE BOTTOM SHEET)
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
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
        side: const BorderSide(color: AppColors.hairlineStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CompetitionLogoBadge(
                    logoUrl: resolveCompetitionLogoUrl(event),
                    sport: event.sport,
                    accentColor: resolveCompetitionAccentColor(
                      event.competition,
                      event.sport,
                    ),
                    size: 30,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Elegir canal',
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          event.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 13,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (var gIdx = 0;
                        gIdx < event.matchedChannels.length;
                        gIdx++) ...[
                      if (gIdx > 0) const SizedBox(height: 12),
                      _ChannelGroupHeading(
                        group: event.matchedChannels[gIdx],
                        isMobile: false,
                      ),
                      const SizedBox(height: 6),
                      for (var vIdx = 0;
                          vIdx < event.matchedChannels[gIdx].variants.length;
                          vIdx++) ...[
                        if (vIdx > 0) const SizedBox(height: 6),
                        _TvChannelVariantRow(
                          channel: event.matchedChannels[gIdx].variants[vIdx],
                          autofocus: gIdx == 0 && vIdx == 0,
                          onTap: () => onSelect(
                            event.matchedChannels[gIdx].variants[vIdx],
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onSearch,
                  icon: const Icon(Icons.search_rounded, size: 16),
                  label: const Text('Buscar otro canal'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvChannelVariantRow extends StatelessWidget {
  final Channel channel;
  final bool autofocus;
  final VoidCallback onTap;

  const _TvChannelVariantRow({
    required this.channel,
    required this.autofocus,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final badge = ChannelNameNormalizer.extractBadgeFromName(channel.name);
    return TvFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 100),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.surfaceLift
              : (highlighted
                  ? AppColors.surfaceElevated
                  : AppColors.canvas),
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(
            color: focused ? AppColors.signalAmber : AppColors.hairline,
            width: focused ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            SportChannelLogoWell(
              logoUrl: channel.logoUrl,
              channelName: channel.name,
              width: 48,
              height: 32,
              highlighted: focused,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ChannelNameNormalizer.cleanDisplayName(channel.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  Text(
                    channel.groupName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 11,
                      color: AppColors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                  border: Border.all(color: AppColors.hairlineStrong),
                ),
                child: Text(
                  badge,
                  style: const TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.signalAmber,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 8),
            Icon(
              Icons.play_arrow_rounded,
              size: 18,
              color: focused ? AppColors.signalAmber : AppColors.inkSecondary,
            ),
          ],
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
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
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
                    accentColor: resolveCompetitionAccentColor(
                      event.competition,
                      event.sport,
                    ),
                    size: 28,
                    isMobile: true,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Elegir canal',
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: MobileColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          event.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 13,
                            color: MobileColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (var gIdx = 0;
                        gIdx < event.matchedChannels.length;
                        gIdx++) ...[
                      if (gIdx > 0) const SizedBox(height: 12),
                      _ChannelGroupHeading(
                        group: event.matchedChannels[gIdx],
                        isMobile: true,
                      ),
                      const SizedBox(height: 6),
                      for (final ch in event.matchedChannels[gIdx].variants)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: ChannelLogoTile(
                            logoUrl: ch.logoUrl,
                            channelName: ch.name,
                            width: 52,
                            height: 36,
                          ),
                          title: Text(
                            ChannelNameNormalizer.cleanDisplayName(ch.name),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: MobileColors.ink,
                            ),
                          ),
                          subtitle: Text(
                            ch.groupName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 12,
                              color: MobileColors.inkSecondary,
                            ),
                          ),
                          trailing: const Icon(
                            Icons.play_arrow_rounded,
                            color: AppColors.signalAmber,
                          ),
                          onTap: () => onSelect(ch),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onSearch,
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: const Text('Buscar otro canal'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChannelGroupHeading extends StatelessWidget {
  final SportChannelGroup group;
  final bool isMobile;

  const _ChannelGroupHeading({
    required this.group,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final secondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    return Row(
      children: [
        Expanded(
          child: Text(
            group.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: secondary,
            ),
          ),
        ),
        Text(
          group.isDirectEpgMatch ? 'EPG confirmado' : 'Sugerido',
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: group.isDirectEpgMatch
                ? AppColors.playingGreen
                : AppColors.signalAmber,
          ),
        ),
      ],
    );
  }
}
