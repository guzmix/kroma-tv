import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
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

/// Visual hybrid Sports schedule tab for Desktop / Android TV / Fire TV and
/// Mobile OLED. Links live & upcoming matches (ESPN API + local EPG) directly
/// to the user's deduplicated IPTV channels.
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

    final liveEvents = schedule.liveEvents;
    final upcomingEvents = schedule.upcomingEvents;
    final finishedEvents = schedule.finishedEvents;
    final hasAnyVisible = liveEvents.isNotEmpty ||
        upcomingEvents.isNotEmpty ||
        finishedEvents.isNotEmpty;

    final horizontalPad = widget.isMobile ? 16.0 : 24.0;

    final body = CustomScrollView(
      controller: _scrollCtrl,
      physics: widget.isMobile
          ? const AlwaysScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              widget.isMobile ? 12 : 20,
              horizontalPad,
              14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeaderRow(schedule, notifier),
                const SizedBox(height: 14),
                _buildFilterStrip(schedule, notifier),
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
          if (liveEvents.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: _SectionHeading(
                title: 'En directo ahora',
                count: liveEvents.length,
                isLive: true,
                horizontalPad: horizontalPad,
                ink: _ink,
                inkSecondary: _inkSecondary,
              ),
            ),
            _buildEventsGridSliver(
              liveEvents,
              horizontalPad: horizontalPad,
              emphasizeLive: true,
            ),
          ],
          if (upcomingEvents.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(top: liveEvents.isNotEmpty ? 22 : 4),
                child: _SectionHeading(
                  title: 'Próximos eventos',
                  count: upcomingEvents.length,
                  isLive: false,
                  horizontalPad: horizontalPad,
                  ink: _ink,
                  inkSecondary: _inkSecondary,
                ),
              ),
            ),
            _buildEventsGridSliver(
              upcomingEvents,
              horizontalPad: horizontalPad,
              emphasizeLive: false,
            ),
          ],
          if (finishedEvents.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 22),
                child: _SectionHeading(
                  title: 'Recién finalizados',
                  count: finishedEvents.length,
                  isLive: false,
                  horizontalPad: horizontalPad,
                  ink: _ink,
                  inkSecondary: _inkSecondary,
                ),
              ),
            ),
            _buildEventsGridSliver(
              finishedEvents,
              horizontalPad: horizontalPad,
              emphasizeLive: false,
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ],
    );

    final content = Container(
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

    return content;
  }

  Widget _buildHeaderRow(
    SportsScheduleState schedule,
    SportsScheduleNotifier notifier,
  ) {
    final summaryParts = <String>[
      '${schedule.totalLiveCount} en directo',
      '${schedule.totalUpcomingCount} próximos',
    ];
    if (!schedule.apiAvailable && schedule.lastUpdatedUtc != null) {
      summaryParts.add('Solo EPG local');
    }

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
                      fontSize: widget.isMobile ? 26 : 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: _ink,
                      height: 1.0,
                    ),
                  ),
                  if (schedule.totalLiveCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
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
                          const SizedBox(width: 5),
                          Text(
                            '${schedule.totalLiveCount} EN DIRECTO',
                            style: TextStyle(
                              fontFamily: AppFonts.sans,
                              fontSize: 11,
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
                summaryParts.join(' · '),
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
                  horizontal: 12,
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

  Widget _buildEventsGridSliver(
    List<SportEvent> events, {
    required double horizontalPad,
    required bool emphasizeLive,
  }) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontalPad, 10, horizontalPad, 0),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns = widget.isMobile || width < 700
              ? 1
              : (width < 1160 ? 2 : 3);
          const spacing = 12.0;

          if (columns == 1) {
            return SliverList.separated(
              itemCount: events.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, idx) => _SportEventCard(
                event: events[idx],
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
                            ? _SportEventCard(
                                event: rowItems[c],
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
    final isFiltered = schedule.activeFilter != SportsFilter.all;
    final title = isFiltered
        ? 'Sin eventos para este filtro'
        : 'Sin eventos deportivos programados ahora';
    final subtitle = isFiltered
        ? 'Prueba con «Todos» para ver el resto de competiciones y directos del EPG.'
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
                  ? () => notifier.setFilter(SportsFilter.all)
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

  const _SectionHeading({
    required this.title,
    required this.count,
    required this.isLive,
    required this.horizontalPad,
    required this.ink,
    required this.inkSecondary,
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
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Icon(
                Icons.schedule_rounded,
                size: 16,
                color: AppColors.signalAmber,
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
          Text(
            '$count',
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: inkSecondary,
            ),
          ),
        ],
      ),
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
            : (focused ? AppColors.surfaceLift : (highlighted ? elevated : surface));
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

class _SportEventCard extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final bool emphasizeLive;
  final bool expandHeight;
  final VoidCallback onPrimaryAction;
  final VoidCallback onSearchChannel;

  const _SportEventCard({
    required this.event,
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
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    final primaryGroup =
        event.hasChannels ? event.matchedChannels.first : null;
    final totalVersions = event.totalChannelVariants;
    final showSecondarySearch =
        event.hasChannels && !event.hasDirectEpgChannel;

    return TvFocusable(
      onTap: onPrimaryAction,
      builder: (context, highlighted, focused) {
        final borderColor = focused
            ? AppColors.signalAmber
            : (emphasizeLive
                ? AppColors.onAirRed.withValues(alpha: 0.35)
                : (highlighted ? hairlineStrong : hairline));

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: focused
                ? AppColors.surfaceLift
                : (highlighted ? elevated : surface),
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(
              color: borderColor,
              width: focused ? 1.8 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: expandHeight ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top meta row: competition + live badge / local time
              Row(
                children: [
                  Icon(
                    _sportIcon(event.sport),
                    size: 14,
                    color: AppColors.signalAmber,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      event.competition,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: inkSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildStatusPill(ink, inkSecondary),
                ],
              ),

              const SizedBox(height: 12),

              // Main matchup or single-title event block
              if (event.hasMatchup)
                _buildMatchupBody(ink, inkSecondary, elevated, hairline)
              else
                _buildSingleEventBody(ink, inkSecondary, elevated, hairline),

              if (expandHeight) const Spacer(),
              const SizedBox(height: 12),

              // Hairline separator
              Container(height: 1, color: hairline),
              const SizedBox(height: 10),

              // Bottom row: matched IPTV channel(s) + primary CTA
              Row(
                children: [
                  Expanded(
                    child: primaryGroup != null
                        ? _buildChannelMeta(
                            primaryGroup,
                            totalVersions,
                            ink,
                            inkSecondary,
                            inkMuted,
                          )
                        : Row(
                            children: [
                              Icon(
                                Icons.tv_off_outlined,
                                size: 14,
                                color: inkMuted,
                              ),
                              const SizedBox(width: 6),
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
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStatusPill(Color ink, Color inkSecondary) {
    if (event.isLive) {
      final detail = event.statusDetail;
      final label = (detail != null &&
              detail.isNotEmpty &&
              detail.toLowerCase() != 'en directo')
          ? 'EN DIRECTO · $detail'
          : 'EN DIRECTO';
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.onAirRed.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(AppRadii.xs),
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
        'Final',
        style: TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: inkSecondary,
        ),
      );
    }

    return Text(
      _formatLocalStartTime(event.startTimeLocal),
      style: const TextStyle(
        fontFamily: AppFonts.sans,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        fontFeatures: [FontFeature.tabularFigures()],
        color: AppColors.signalAmber,
      ),
    );
  }

  Widget _buildMatchupBody(
    Color ink,
    Color inkSecondary,
    Color badgeBg,
    Color hairline,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _TeamScoreRow(
          teamName: event.homeTeam!,
          logoUrl: event.homeLogoUrl,
          score: event.hasScore ? event.homeScore : null,
          sport: event.sport,
          ink: ink,
          inkSecondary: inkSecondary,
          badgeBg: badgeBg,
          hairline: hairline,
        ),
        const SizedBox(height: 8),
        _TeamScoreRow(
          teamName: event.awayTeam!,
          logoUrl: event.awayLogoUrl,
          score: event.hasScore ? event.awayScore : null,
          sport: event.sport,
          ink: ink,
          inkSecondary: inkSecondary,
          badgeBg: badgeBg,
          hairline: hairline,
        ),
      ],
    );
  }

  Widget _buildSingleEventBody(
    Color ink,
    Color inkSecondary,
    Color badgeBg,
    Color hairline,
  ) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: badgeBg,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: hairline),
          ),
          alignment: Alignment.center,
          child: Icon(
            _sportIcon(event.sport),
            size: 18,
            color: AppColors.signalAmber,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            event.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: ink,
              height: 1.25,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildChannelMeta(
    SportChannelGroup primaryGroup,
    int totalVersions,
    Color ink,
    Color inkSecondary,
    Color inkMuted,
  ) {
    final extraChannels = event.matchedChannels.length - 1;
    final subParts = <String>[];
    if (totalVersions > 1) {
      subParts.add('$totalVersions versiones');
    } else if (extraChannels > 0) {
      subParts.add('+$extraChannels canales');
    }
    if (!primaryGroup.isDirectEpgMatch) {
      subParts.add('Canal sugerido');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Icons.live_tv_rounded,
              size: 13,
              color: primaryGroup.isDirectEpgMatch
                  ? AppColors.playingGreen
                  : AppColors.signalAmber,
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                primaryGroup.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ),
          ],
        ),
        if (subParts.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            subParts.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 11,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: inkMuted,
            ),
          ),
        ],
      ],
    );
  }
}

class _TeamScoreRow extends StatelessWidget {
  final String teamName;
  final String? logoUrl;
  final String? score;
  final SportKind sport;
  final Color ink;
  final Color inkSecondary;
  final Color badgeBg;
  final Color hairline;

  const _TeamScoreRow({
    required this.teamName,
    required this.logoUrl,
    required this.score,
    required this.sport,
    required this.ink,
    required this.inkSecondary,
    required this.badgeBg,
    required this.hairline,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _TeamCrest(
          logoUrl: logoUrl,
          sport: sport,
          badgeBg: badgeBg,
          hairline: hairline,
          inkSecondary: inkSecondary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            teamName,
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
        if (score != null) ...[
          const SizedBox(width: 10),
          Text(
            score!,
            style: TextStyle(
              fontFamily: AppFonts.display,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: ink,
              height: 1.0,
            ),
          ),
        ],
      ],
    );
  }
}

class _TeamCrest extends StatelessWidget {
  final String? logoUrl;
  final SportKind sport;
  final Color badgeBg;
  final Color hairline;
  final Color inkSecondary;

  const _TeamCrest({
    required this.logoUrl,
    required this.sport,
    required this.badgeBg,
    required this.hairline,
    required this.inkSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final url = logoUrl?.trim();
    return Container(
      width: 28,
      height: 28,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: badgeBg,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: hairline),
      ),
      child: (url != null && url.isNotEmpty)
          ? CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.contain,
              memCacheWidth: 72,
              fadeInDuration: AppMotion.duration(
                context,
                const Duration(milliseconds: 120),
              ),
              placeholder: (_, _) => Icon(
                _sportIcon(sport),
                size: 15,
                color: inkSecondary,
              ),
              errorWidget: (_, _, _) => Icon(
                _sportIcon(sport),
                size: 15,
                color: inkSecondary,
              ),
            )
          : Icon(
              _sportIcon(sport),
              size: 15,
              color: inkSecondary,
            ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isPrimary;
  final bool focused;

  const _ActionPill({
    required this.label,
    required this.icon,
    required this.isPrimary,
    required this.focused,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isPrimary
        ? (focused ? AppColors.signalAmber : AppColors.ink)
        : AppColors.surfaceElevated;
    final fg = isPrimary ? AppColors.canvas : AppColors.ink;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: isPrimary
            ? null
            : Border.all(
                color: focused ? AppColors.focusRing : AppColors.hairlineStrong,
              ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 12,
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
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 540),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Elegir canal',
                          style: const TextStyle(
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
            const Icon(
              Icons.play_arrow_rounded,
              size: 18,
              color: AppColors.signalAmber,
            ),
            const SizedBox(width: 10),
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
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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

IconData _sportIcon(SportKind kind) {
  return switch (kind) {
    SportKind.football => Icons.sports_soccer_rounded,
    SportKind.basketball => Icons.sports_basketball_rounded,
    SportKind.motorsport => Icons.sports_motorsports_rounded,
    SportKind.other => Icons.emoji_events_outlined,
  };
}

String _formatLocalStartTime(DateTime local) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(local.year, local.month, local.day);
  final diffDays = target.difference(today).inDays;

  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  final hm = '$hh:$mm';

  if (diffDays == 0) return 'Hoy $hm';
  if (diffDays == 1) return 'Mañana $hm';

  const weekdays = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  final wd = weekdays[(local.weekday - 1).clamp(0, 6)];
  return '$wd ${local.day} · $hm';
}
