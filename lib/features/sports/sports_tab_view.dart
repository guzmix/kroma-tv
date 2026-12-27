import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/models/channel.dart';
import '../../data/models/sport_event.dart';
import '../mobile/mobile_theme.dart';
import 'sports_provider.dart';
import 'widgets/sport_match_center_modal.dart';
import 'widgets/sports_news_hero_banner.dart';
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
        unawaited(
          ref.read(sportsNewsProvider.notifier).ensureLoaded(),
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
    final newsState = ref.watch(sportsNewsProvider);
    final newsNotifier = ref.read(sportsNewsProvider.notifier);
    final nowLocal = DateTime.now();

    final liveEvents = schedule.liveEvents;
    final upcomingEvents = schedule.upcomingEvents;
    final upcomingByDay = schedule.upcomingByDay;
    final finishedEvents = schedule.finishedEvents;
    final availableDays = schedule.availableDays;
    final heroNews = newsState.itemsForFilter(schedule.activeFilter);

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
        // ── Editorial Visual Sports News Hero Banner (DAZN style) ───────────
        if (heroNews.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPad,
                widget.isMobile ? 8 : 14,
                horizontalPad,
                6,
              ),
              child: SportsNewsHeroBanner(
                items: heroNews,
                isMobile: widget.isMobile,
                onFocusHeader: widget.isMobile ? null : widget.onFocusHeader,
              ),
            ),
          ),

        // ── Single Unified Toolbar (Sports Filter + Compact Date Menu) ──────
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              heroNews.isNotEmpty ? 8 : (widget.isMobile ? 8 : 14),
              horizontalPad,
              6,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: _buildFilterStrip(
                    schedule,
                    notifier,
                    hasHeroAbove: heroNews.isNotEmpty,
                  ),
                ),
                if (availableDays.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  _buildCompactDayMenu(
                    schedule,
                    notifier,
                    availableDays,
                    nowLocal,
                  ),
                ],
                const SizedBox(width: 6),
                _buildRefreshAction(
                  schedule,
                  notifier,
                  newsNotifier,
                  hasHeroAbove: heroNews.isNotEmpty,
                ),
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
                color: AppColors.ink,
              ),
            ),
          )
        else if (!hasAnyVisible)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _buildEmptyState(schedule, notifier),
          )
        else ...[
          // ── Live Now Section (Left-Rail Aligned) ──────────────────────────
          if (liveEvents.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  14,
                  horizontalPad,
                  0,
                ),
                child: _LeftRailScheduleSection(
                  events: liveEvents,
                  nowLocal: nowLocal,
                  isMobile: widget.isMobile,
                  railHeader: _LiveSectionRailHeader(
                    count: liveEvents.length,
                    isMobile: widget.isMobile,
                  ),
                  mobileHeader: _QuietSectionTitle(
                    title: 'En directo ahora',
                    isLive: true,
                    ink: _ink,
                  ),
                  showTopDivider: false,
                  onTapEvent: _handleEventPrimaryAction,
                ),
              ),
            ),

          // ── Upcoming Schedule Organized Day-by-Day with Left Date Column ──
          if (upcomingEvents.isNotEmpty) ...[
            for (var dIdx = 0; dIdx < upcomingByDay.length; dIdx++)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPad,
                    (dIdx == 0 && liveEvents.isEmpty) ? 14 : 20,
                    horizontalPad,
                    0,
                  ),
                  child: _LeftRailScheduleSection(
                    events: upcomingByDay[dIdx].events,
                    nowLocal: nowLocal,
                    isMobile: widget.isMobile,
                    railHeader: _DaySideRailHeader(
                      day: upcomingByDay[dIdx].day,
                      nowLocal: nowLocal,
                      eventCount: upcomingByDay[dIdx].events.length,
                      isMobile: widget.isMobile,
                    ),
                    mobileHeader: _DaySectionBanner(
                      day: upcomingByDay[dIdx].day,
                      nowLocal: nowLocal,
                      eventCount: upcomingByDay[dIdx].events.length,
                      isMobile: widget.isMobile,
                    ),
                    showTopDivider: dIdx > 0 || liveEvents.isNotEmpty,
                    onTapEvent: _handleEventPrimaryAction,
                  ),
                ),
              ),
          ],

          // ── Recently Finished (Left-Rail Aligned) ─────────────────────────
          if (finishedEvents.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  20,
                  horizontalPad,
                  0,
                ),
                child: _LeftRailScheduleSection(
                  events: finishedEvents,
                  nowLocal: nowLocal,
                  isMobile: widget.isMobile,
                  railHeader: _FinishedSectionRailHeader(
                    count: finishedEvents.length,
                    isMobile: widget.isMobile,
                  ),
                  mobileHeader: _QuietSectionTitle(
                    title: 'Recién finalizados',
                    isLive: false,
                    ink: _inkSecondary,
                  ),
                  showTopDivider:
                      liveEvents.isNotEmpty || upcomingEvents.isNotEmpty,
                  onTapEvent: _handleEventPrimaryAction,
                ),
              ),
            ),

          SliverToBoxAdapter(
            child: SizedBox(
              height: widget.isMobile
                  ? 28 + MediaQuery.paddingOf(context).bottom
                  : 28,
            ),
          ),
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
                onRefresh: () async {
                  await Future.wait([
                    notifier.refresh(forceApi: true),
                    newsNotifier.refresh(force: true),
                  ]);
                },
                child: body,
              ),
            )
          : body,
    );
  }

  Widget _buildRefreshAction(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
    SportsNewsNotifier newsNotifier, {
    bool hasHeroAbove = false,
  }) {
    void triggerRefresh() {
      unawaited(notifier.refresh(forceApi: true));
      unawaited(newsNotifier.refresh(force: true));
    }

    if (widget.isMobile) {
      return IconButton(
        tooltip: 'Actualizar deportes',
        visualDensity: VisualDensity.compact,
        onPressed: schedule.isLoading ? null : triggerRefresh,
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
      onMoveUp: hasHeroAbove ? null : widget.onFocusHeader,
      child: TvFocusable(
        onTap: schedule.isLoading ? null : triggerRefresh,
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
    SportsScheduleNotifier notifier, {
    bool hasHeroAbove = false,
  }) {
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
              onMoveUp: (widget.isMobile || hasHeroAbove)
                  ? null
                  : widget.onFocusHeader,
              child: _SportsGlassPill(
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

  Widget _buildCompactDayMenu(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
    List<DateTime> days,
    DateTime nowLocal,
  ) {
    final selectedDay = schedule.selectedDay;
    final currentLabel = selectedDay == null
        ? '7 días'
        : formatCompactDayChipLabel(selectedDay, nowLocal);
    final ink = widget.isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        widget.isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final hairline =
        widget.isMobile ? MobileColors.hairline : AppColors.hairline;
    final surfaceElevated =
        widget.isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;

    return PopupMenuButton<DateTime?>(
      tooltip: 'Filtrar por día',
      color: surfaceElevated,
      offset: const Offset(0, 40),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: BorderSide(color: hairline),
      ),
      onSelected: (day) {
        if (day == null) {
          notifier.setSelectedDay(null);
        } else {
          final isSame = selectedDay != null &&
              selectedDay.year == day.year &&
              selectedDay.month == day.month &&
              selectedDay.day == day.day;
          notifier.setSelectedDay(isSame ? null : day);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem<DateTime?>(
          value: null,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Toda la semana',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 13,
                    fontWeight:
                        selectedDay == null ? FontWeight.w600 : FontWeight.w400,
                    color: selectedDay == null ? ink : inkSecondary,
                  ),
                ),
              ),
              if (selectedDay == null)
                Icon(
                  Icons.check_rounded,
                  size: 15,
                  color: ink,
                ),
            ],
          ),
        ),
        for (final day in days)
          PopupMenuItem<DateTime?>(
            value: day,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    formatCompactDayChipLabel(day, nowLocal),
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 13,
                      fontWeight: (selectedDay != null &&
                              selectedDay.year == day.year &&
                              selectedDay.month == day.month &&
                              selectedDay.day == day.day)
                          ? FontWeight.w600
                          : FontWeight.w400,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: (selectedDay != null &&
                              selectedDay.year == day.year &&
                              selectedDay.month == day.month &&
                              selectedDay.day == day.day)
                          ? ink
                          : inkSecondary,
                    ),
                  ),
                ),
                if (schedule.liveCountForDay(day) > 0) ...[
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: const BoxDecoration(
                      color: AppColors.onAirRed,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
                if (selectedDay != null &&
                    selectedDay.year == day.year &&
                    selectedDay.month == day.month &&
                    selectedDay.day == day.day)
                  Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: ink,
                  ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selectedDay != null
              ? ink.withValues(alpha: 0.14)
              : ink.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_today_rounded,
              size: 13,
              color: selectedDay != null ? ink : inkSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              currentLabel,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: selectedDay != null ? ink : inkSecondary,
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 15,
              color: selectedDay != null ? ink : inkSecondary,
            ),
          ],
        ),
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

/// DAZN-inspired 2-column schedule block: editorial date/status rail pinned to
/// the left column paired with a full multi-column wrapping grid of the entire
/// day's events on the right (zero horizontal scrolling). Collapses to a sleek
/// top date strip on narrow mobile viewports (<680 px).
class _LeftRailScheduleSection extends StatelessWidget {
  final List<SportEvent> events;
  final DateTime nowLocal;
  final bool isMobile;
  final Widget railHeader;
  final Widget mobileHeader;
  final bool showTopDivider;
  final ValueChanged<SportEvent> onTapEvent;

  const _LeftRailScheduleSection({
    required this.events,
    required this.nowLocal,
    required this.isMobile,
    required this.railHeader,
    required this.mobileHeader,
    required this.showTopDivider,
    required this.onTapEvent,
  });

  @override
  Widget build(BuildContext context) {
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final useSideRail = !isMobile && totalWidth >= 680;
        final railWidth = totalWidth >= 1080 ? 116.0 : 98.0;
        const railGap = 18.0;
        const spacing = 14.0;

        if (!useSideRail) {
          final columns = totalWidth >= 680 ? 2 : 1;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showTopDivider) ...[
                Divider(height: 1, thickness: 1, color: hairline),
                const SizedBox(height: 16),
              ],
              mobileHeader,
              const SizedBox(height: 12),
              _buildWrappedGrid(
                context: context,
                gridWidth: totalWidth,
                columns: columns,
                spacing: spacing,
              ),
            ],
          );
        }

        final gridWidth =
            (totalWidth - railWidth - railGap).clamp(240.0, double.infinity);
        final int columns;
        if (gridWidth >= 1120) {
          columns = 4;
        } else if (gridWidth >= 740) {
          columns = 3;
        } else {
          columns = 2;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showTopDivider) ...[
              Divider(height: 1, thickness: 1, color: hairline),
              const SizedBox(height: 20),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: railWidth,
                  child: railHeader,
                ),
                const SizedBox(width: railGap),
                Expanded(
                  child: _buildWrappedGrid(
                    context: context,
                    gridWidth: gridWidth,
                    columns: columns,
                    spacing: spacing,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildWrappedGrid({
    required BuildContext context,
    required double gridWidth,
    required int columns,
    required double spacing,
  }) {
    if (columns <= 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < events.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            RepaintBoundary(
              child: _CompactSportsCard(
                event: events[i],
                nowLocal: nowLocal,
                isMobile: isMobile,
                expandHeight: false,
                onTap: () => onTapEvent(events[i]),
              ),
            ),
          ],
        ],
      );
    }

    final rows = <Widget>[];
    for (var start = 0; start < events.length; start += columns) {
      final end = (start + columns).clamp(0, events.length);
      rows.add(
        Padding(
          padding: EdgeInsets.only(top: start == 0 ? 0 : spacing),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var col = 0; col < columns; col++) ...[
                if (col > 0) SizedBox(width: spacing),
                Expanded(
                  child: (start + col < end)
                      ? RepaintBoundary(
                          child: _CompactSportsCard(
                            event: events[start + col],
                            nowLocal: nowLocal,
                            isMobile: isMobile,
                            expandHeight: false,
                            onTap: () => onTapEvent(events[start + col]),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

/// Plain editorial date text block (e.g. `HOY / 27 / DIC` + event count).
class _DaySideRailHeader extends StatelessWidget {
  final DateTime day;
  final DateTime nowLocal;
  final int eventCount;
  final bool isMobile;

  const _DaySideRailHeader({
    required this.day,
    required this.nowLocal,
    required this.eventCount,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final parts = formatSideRailDateParts(day, nowLocal);
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    final isToday = parts.isToday;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          parts.eyebrow,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
            color: isToday ? AppColors.signalAmber : inkSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          parts.dayNumber,
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: TextStyle(
            fontFamily: AppFonts.display,
            fontSize: 34,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: ink,
            height: 1.0,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          parts.monthShort,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
            color: inkSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          eventCount == 1 ? '1 evento' : '$eventCount eventos',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: inkMuted,
          ),
        ),
      ],
    );
  }
}

/// Plain editorial status text block for the Live Now section.
class _LiveSectionRailHeader extends StatelessWidget {
  final int count;
  final bool isMobile;

  const _LiveSectionRailHeader({
    required this.count,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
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
            Flexible(
              child: Text(
                'AHORA',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                  color: AppColors.onAirRed,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'En directo ahora',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: ink,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          count == 1 ? '1 directo' : '$count directos',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: inkMuted,
          ),
        ),
      ],
    );
  }
}

/// Plain editorial status text block for Recently Finished events.
class _FinishedSectionRailHeader extends StatelessWidget {
  final int count;
  final bool isMobile;

  const _FinishedSectionRailHeader({
    required this.count,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'FINAL',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
            color: inkMuted,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Recién finalizados',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: inkSecondary,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          count == 1 ? '1 resultado' : '$count resultados',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: inkMuted,
          ),
        ),
      ],
    );
  }
}

/// Clean mobile day heading above each calendar day's match list.
class _DaySectionBanner extends StatelessWidget {
  final DateTime day;
  final DateTime nowLocal;
  final int eventCount;
  final bool isMobile;

  const _DaySectionBanner({
    required this.day,
    required this.nowLocal,
    required this.eventCount,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final parts = formatSideRailDateParts(day, nowLocal);
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;
    final label = formatEditorialDayTitle(day, nowLocal);

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: parts.isToday
                ? AppColors.signalAmber.withValues(alpha: 0.18)
                : ink.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
          child: Text(
            '${parts.eyebrow} ${parts.dayNumber}',
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: parts.isToday ? AppColors.signalAmber : ink,
            ),
          ),
        ),
        const SizedBox(width: 8),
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
        const SizedBox(width: 8),
        Text(
          '$eventCount',
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: inkMuted,
          ),
        ),
      ],
    );
  }
}

/// Apple TV+ / tvOS-inspired translucent glass pill for sport disciplines
/// with crisp monochrome vector icons, soft elevation, and clear D-Pad focus.
class _SportsGlassPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool hasLiveDot;
  final bool isMobile;
  final VoidCallback onTap;

  const _SportsGlassPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.hasLiveDot,
    required this.isMobile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final canvas = isMobile ? MobileColors.canvas : AppColors.canvas;

    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final fgColor = selected
            ? canvas
            : (highlighted || focused ? ink : inkSecondary);

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 120),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white,
                      ink,
                    ],
                  )
                : null,
            color: selected
                ? null
                : (focused
                    ? ink.withValues(alpha: 0.14)
                    : (highlighted
                        ? ink.withValues(alpha: 0.08)
                        : Colors.transparent)),
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: focused
                ? Border.all(
                    color: AppColors.focusRing.withValues(alpha: 0.85),
                    width: 1.5,
                  )
                : null,
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: ink.withValues(alpha: 0.16),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasLiveDot && !selected) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: AppColors.onAirRed,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.onAirRed.withValues(alpha: 0.65),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
              ] else ...[
                Icon(
                  icon,
                  size: 14,
                  color: selected ? canvas : fgColor,
                ),
                const SizedBox(width: 6),
              ],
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
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final hairlineStrong =
        isMobile ? MobileColors.hairlineStrong : AppColors.hairlineStrong;
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    final parsedPass = event.hasMatchup ? null : parseEventPassTitle(event.title);
    final headline = formatSportCardHeadline(
      event,
      parsedPassHeadline: parsedPass?.headline,
    );
    final subline = _buildQuietSubline(parsedPass?.sessionTag);

    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final borderColor = focused
            ? AppColors.focusRing.withValues(alpha: 0.92)
            : (highlighted ? hairlineStrong : hairline);
        final borderRadius = BorderRadius.circular(12);

        final artwork = AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 120),
          ),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            boxShadow: (highlighted || focused)
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.50),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(
              color: borderColor,
              width: focused ? 2.2 : 1.0,
            ),
          ),
          child: event.hasMatchup
              ? DiagonalMatchupArtwork(
                  event: event,
                  isMobile: isMobile,
                  showChannelBadge: true,
                )
              : DiagonalCompetitionArtwork(
                  event: event,
                  isMobile: isMobile,
                  showChannelBadge: true,
                ),
        );

        final tile = Column(
          mainAxisSize: expandHeight ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            artwork,
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    headline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 13,
                      fontWeight:
                          (highlighted || focused) ? FontWeight.w600 : FontWeight.w500,
                      color: ink,
                      height: 1.2,
                    ),
                  ),
                  if (subline != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: inkMuted,
                        height: 1.2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );

        if (isMobile) return tile;
        return AnimatedScale(
          scale: (highlighted || focused) ? 1.02 : 1.0,
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 130),
          ),
          curve: Curves.easeOutCubic,
          child: tile,
        );
      },
    );
  }

  String? _buildQuietSubline(String? sessionTag) {
    final parts = <String>[
      if (sessionTag != null && sessionTag.isNotEmpty) sessionTag,
      if (event.venue != null && event.venue!.trim().isNotEmpty)
        event.venue!.trim(),
      if (!event.hasChannels &&
          (event.venue == null || event.venue!.trim().isEmpty) &&
          event.hasOfficialBroadcasts)
        event.officialBroadcastSummary,
    ];
    if (parts.isEmpty) return null;
    return parts.take(2).join(' · ');
  }
}


// ============================================================================
// CHANNEL / SIGNAL PICKERS (BROADCAST MATCH CENTER DIALOG & MOBILE SHEET)
// ============================================================================

/// Shared Broadcast Match Center modal used by both [SportsTabView] and
/// [UnifiedHomeView] so mobile OLED bottom sheets and TV/Desktop dialogs
/// stay visually and behaviorally consistent.
Future<void> showSportEventChannelPicker(
  BuildContext context, {
  required SportEvent event,
  required bool isMobile,
  required ValueChanged<Channel> onPlayChannel,
  required ValueChanged<String> onSearchChannel,
  SportEventMatchContext? initialContextOverride,
}) async {
  if (isMobile) {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: MobileColors.canvas,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      isScrollControlled: true,
      builder: (sheetCtx) => SportMatchCenterMobileSheet(
        event: event,
        initialContextOverride: initialContextOverride,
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
    barrierColor: Colors.black.withValues(alpha: 0.76),
    builder: (dialogCtx) => SportMatchCenterDialog(
      event: event,
      initialContextOverride: initialContextOverride,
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
