import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/channel_name_normalizer.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/models/channel.dart';
import '../../../data/models/sport_event.dart';
import '../sports_provider.dart';
import '../../mobile/mobile_theme.dart';
import 'sports_visual_widgets.dart';

/// Typed result emitted by [SportMatchCenterDialog] and
/// [SportMatchCenterMobileSheet] so callers trigger playback/search strictly
/// after the modal route has popped cleanly.
sealed class SportEventPickerResult {
  const SportEventPickerResult();
}

final class SportEventPickerPlayChannel extends SportEventPickerResult {
  final Channel channel;

  const SportEventPickerPlayChannel(this.channel);
}

final class SportEventPickerSearch extends SportEventPickerResult {
  const SportEventPickerSearch();
}

/// Broadcast Match Center dialog for Desktop / Android TV / Fire TV:
/// two-column layout with the visual matchup, standings, and recent form on
/// the left, and a flat, D-Pad-ready IPTV signal switcher on the right.
class SportMatchCenterDialog extends ConsumerStatefulWidget {
  final SportEvent event;
  final ValueChanged<Channel> onSelect;
  final VoidCallback onSearch;
  final SportEventMatchContext? initialContextOverride;

  const SportMatchCenterDialog({
    super.key,
    required this.event,
    required this.onSelect,
    required this.onSearch,
    this.initialContextOverride,
  });

  @override
  ConsumerState<SportMatchCenterDialog> createState() =>
      _SportMatchCenterDialogState();
}

class _SportMatchCenterDialogState
    extends ConsumerState<SportMatchCenterDialog> {
  SportEventMatchContext? _matchContext;
  bool _loadingContext = false;
  bool _didAct = false;

  void _handleSelect(Channel channel) {
    if (_didAct) return;
    _didAct = true;
    widget.onSelect(channel);
  }

  void _handleSearch() {
    if (_didAct) return;
    _didAct = true;
    widget.onSearch();
  }

  void _handleClose() {
    if (_didAct) return;
    _didAct = true;
    Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    _matchContext =
        widget.initialContextOverride ?? widget.event.inlineMatchContext;
    if (widget.initialContextOverride == null && widget.event.hasMatchup) {
      _loadingContext = true;
      Future.microtask(_loadStandingsContext);
    }
    Future.microtask(() {
      if (!mounted) return;
      _maybeTriggerLiveRefreshOnOpen(ref, widget.event);
    });
  }

  Future<void> _loadStandingsContext() async {
    if (!mounted) return;
    try {
      final service = ref.read(sportsEventsServiceProvider);
      final fetched = await service.fetchMatchContext(widget.event);
      if (!mounted) return;
      setState(() {
        if (fetched != null && fetched.hasAnyData) {
          _matchContext = fetched;
        }
        _loadingContext = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingContext = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveEvent = ref.watch(
      sportsScheduleProvider.select((state) {
        for (final e in state.events) {
          if (e.id == widget.event.id) return e;
        }
        return null;
      }),
    );
    final currentEvent = liveEvent ?? widget.event;

    final screenSize = MediaQuery.sizeOf(context);
    final useTwoColumns = screenSize.width >= 680;
    final maxWidth = useTwoColumns ? 780.0 : 520.0;
    final maxHeight = (screenSize.height * 0.84).clamp(420.0, 580.0);
    final twoColHeight = currentEvent.hasChannels
        ? (screenSize.height * 0.72).clamp(400.0, 500.0)
        : (screenSize.height * 0.62).clamp(340.0, 420.0);

    return Dialog(
      backgroundColor: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      elevation: 24,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.hairlineStrong),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: useTwoColumns
            ? _buildTwoColumnBody(currentEvent, twoColHeight)
            : _buildStackedBody(currentEvent),
      ),
    );
  }

  Widget _buildTwoColumnBody(SportEvent event, double height) {
    final clubColors = event.hasMatchup
        ? resolveDiagonalTeamColors(
            homeColorHex: event.homeColorHex,
            awayColorHex: event.awayColorHex,
            isMobile: false,
          )
        : (left: AppColors.surfaceElevated, right: AppColors.surface);

    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 11,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(AppColors.canvas, clubColors.left, 0.55)!,
                    AppColors.canvas,
                    Color.lerp(AppColors.canvas, clubColors.right, 0.48)!,
                  ],
                  stops: const [0.0, 0.52, 1.0],
                ),
              ),
              child: SingleChildScrollView(
                child: _MatchupBroadcastColumn(
                  event: event,
                  matchContext: _matchContext,
                  isLoadingContext: _loadingContext,
                  isMobile: false,
                ),
              ),
            ),
          ),
          Container(width: 1, color: AppColors.hairline),
          Expanded(
            flex: 12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    AppColors.surfaceElevated.withValues(alpha: 0.72),
                    AppColors.surface,
                  ],
                ),
              ),
              child: _SignalSwitcherPanel(
                event: event,
                isMobile: false,
                onSelect: _handleSelect,
                onSearch: _handleSearch,
                onClose: _handleClose,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStackedBody(SportEvent event) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              _MatchupBroadcastColumn(
                event: event,
                matchContext: _matchContext,
                isLoadingContext: _loadingContext,
                isMobile: false,
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  tooltip: 'Cerrar',
                  visualDensity: VisualDensity.compact,
                  onPressed: _handleClose,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 19,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
          Container(height: 1, color: AppColors.hairline),
          _SignalSwitcherPanel(
            event: event,
            isMobile: false,
            showHeaderClose: false,
            shrinkWrapList: true,
            onSelect: _handleSelect,
            onSearch: _handleSearch,
            onClose: _handleClose,
          ),
        ],
      ),
    );
  }
}

/// Broadcast Match Center bottom sheet for Mobile OLED:
/// stacked matchup header + standings/form strip + flat signal switcher.
class SportMatchCenterMobileSheet extends ConsumerStatefulWidget {
  final SportEvent event;
  final ValueChanged<Channel> onSelect;
  final VoidCallback onSearch;
  final SportEventMatchContext? initialContextOverride;

  const SportMatchCenterMobileSheet({
    super.key,
    required this.event,
    required this.onSelect,
    required this.onSearch,
    this.initialContextOverride,
  });

  @override
  ConsumerState<SportMatchCenterMobileSheet> createState() =>
      _SportMatchCenterMobileSheetState();
}

class _SportMatchCenterMobileSheetState
    extends ConsumerState<SportMatchCenterMobileSheet> {
  SportEventMatchContext? _matchContext;
  bool _loadingContext = false;
  bool _didAct = false;

  void _handleSelect(Channel channel) {
    if (_didAct) return;
    _didAct = true;
    widget.onSelect(channel);
  }

  void _handleSearch() {
    if (_didAct) return;
    _didAct = true;
    widget.onSearch();
  }

  void _handleClose() {
    if (_didAct) return;
    _didAct = true;
    Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    _matchContext =
        widget.initialContextOverride ?? widget.event.inlineMatchContext;
    if (widget.initialContextOverride == null && widget.event.hasMatchup) {
      _loadingContext = true;
      Future.microtask(_loadStandingsContext);
    }
    Future.microtask(() {
      if (!mounted) return;
      _maybeTriggerLiveRefreshOnOpen(ref, widget.event);
    });
  }

  Future<void> _loadStandingsContext() async {
    if (!mounted) return;
    try {
      final service = ref.read(sportsEventsServiceProvider);
      final fetched = await service.fetchMatchContext(widget.event);
      if (!mounted) return;
      setState(() {
        if (fetched != null && fetched.hasAnyData) {
          _matchContext = fetched;
        }
        _loadingContext = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingContext = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveEvent = ref.watch(
      sportsScheduleProvider.select((state) {
        for (final e in state.events) {
          if (e.id == widget.event.id) return e;
        }
        return null;
      }),
    );
    final currentEvent = liveEvent ?? widget.event;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 8),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: MobileColors.hairlineStrong,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                  ),
                ),
              ),
              Stack(
                children: [
                  _MatchupBroadcastColumn(
                    event: currentEvent,
                    matchContext: _matchContext,
                    isLoadingContext: _loadingContext,
                    isMobile: true,
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: IconButton(
                      tooltip: 'Cerrar',
                      visualDensity: VisualDensity.compact,
                      onPressed: _handleClose,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 19,
                        color: MobileColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
              Container(height: 1, color: MobileColors.hairline),
              _SignalSwitcherPanel(
                event: currentEvent,
                isMobile: true,
                showHeaderClose: false,
                shrinkWrapList: true,
                onSelect: _handleSelect,
                onSearch: _handleSearch,
                onClose: _handleClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _maybeTriggerLiveRefreshOnOpen(WidgetRef ref, SportEvent event) {
  final nowUtc = DateTime.now().toUtc();
  final recentlyStarted = !nowUtc.isBefore(event.startTimeUtc) &&
      nowUtc.difference(event.startTimeUtc) <= const Duration(hours: 3);
  if (!event.isLive && !recentlyStarted) return;

  final schedule = ref.read(sportsScheduleProvider);
  final lastUpdated = schedule.lastUpdatedUtc;
  final isStale = lastUpdated == null ||
      nowUtc.difference(lastUpdated) > const Duration(seconds: 30);
  if (isStale) {
    unawaited(
      ref.read(sportsScheduleProvider.notifier).refreshLiveScoresSilently(),
    );
  }
}

// ============================================================================
// LEFT / TOP: MATCHUP BROADCAST STAGE + STANDINGS + FORM
// ============================================================================

class _MatchupBroadcastColumn extends StatelessWidget {
  final SportEvent event;
  final SportEventMatchContext? matchContext;
  final bool isLoadingContext;
  final bool isMobile;

  const _MatchupBroadcastColumn({
    required this.event,
    required this.matchContext,
    required this.isLoadingContext,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;
    final nowLocal = DateTime.now();
    final venue = event.venue?.trim();
    final hasVenue = venue != null && venue.isNotEmpty;
    final scheduleLabel = _formatMatchScheduleLine(event, nowLocal);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MatchupHeroBanner(
          event: event,
          nowLocal: nowLocal,
          isMobile: isMobile,
        ),
        if (event.hasMatchup)
          _StandingsComparisonBlock(
            event: event,
            matchContext: matchContext,
            isLoading: isLoadingContext,
            isMobile: isMobile,
          ),
        if (hasVenue || scheduleLabel.isNotEmpty) ...[
          Container(height: 1, color: hairline),
          Padding(
            padding: EdgeInsets.fromLTRB(
              isMobile ? 16 : 18,
              12,
              isMobile ? 16 : 18,
              14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasVenue)
                  Row(
                    children: [
                      Icon(
                        Icons.stadium_outlined,
                        size: 14,
                        color: inkMuted,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          venue,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                if (hasVenue && scheduleLabel.isNotEmpty)
                  const SizedBox(height: 6),
                if (scheduleLabel.isNotEmpty)
                  Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 14,
                        color: inkMuted,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          scheduleLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  static String _formatMatchScheduleLine(SportEvent event, DateTime nowLocal) {
    final local = event.startTimeLocal;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final dayTitle = formatEditorialDayTitle(event.localDate, nowLocal);
    if (event.isLive) {
      final detail = event.statusDetail?.trim();
      if (detail != null &&
          detail.isNotEmpty &&
          detail.toLowerCase() != 'en directo') {
        return 'En directo · $detail · Inicio $hh:$mm';
      }
      return 'En directo · Inicio $hh:$mm';
    }
    if (event.isFinished) {
      return 'Finalizado · $dayTitle, $hh:$mm';
    }
    return '$dayTitle · $hh:$mm';
  }
}

class _MatchupHeroBanner extends StatelessWidget {
  final SportEvent event;
  final DateTime nowLocal;
  final bool isMobile;

  const _MatchupHeroBanner({
    required this.event,
    required this.nowLocal,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final colors = event.hasMatchup
        ? resolveDiagonalTeamColors(
            homeColorHex: event.homeColorHex,
            awayColorHex: event.awayColorHex,
            isMobile: isMobile,
          )
        : (
            left: isMobile
                ? MobileColors.surfaceRaised
                : AppColors.surfaceElevated,
            right: isMobile ? MobileColors.surface : AppColors.surface,
          );

    final compLogoUrl = resolveCompetitionLogoUrl(event);
    final shortComp = formatShortCompetitionName(event.competition);

    return ClipRect(
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _HeroDiagonalPainter(
                leftColor: colors.left,
                rightColor: colors.right,
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.22),
                    (isMobile ? MobileColors.canvas : AppColors.canvas)
                        .withValues(alpha: 0.88),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              isMobile ? 16 : 18,
              14,
              isMobile ? 42 : 18,
              18,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CompetitionLogoBadge(
                      logoUrl: compLogoUrl,
                      sport: event.sport,
                      accentColor: AppColors.hairlineStrong,
                      size: 20,
                      withWell: false,
                      isMobile: isMobile,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        shortComp,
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
                    _HeroStatusChip(event: event),
                  ],
                ),
                SizedBox(height: isMobile ? 16 : 20),
                if (event.hasMatchup)
                  _buildTwoTeamStage()
                else
                  _buildSingleEventStage(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTwoTeamStage() {
    final crestSize = isMobile ? 48.0 : 56.0;
    final local = event.startTimeLocal;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final detail = event.statusDetail?.trim();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            children: [
              FlatTeamCrest(
                teamName: event.homeTeam!,
                logoUrl: event.homeLogoUrl,
                abbr: event.homeAbbr,
                size: crestSize,
              ),
              const SizedBox(height: 10),
              Text(
                event.homeTeam!,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (event.hasScore) ...[
                Text(
                  '${event.homeScore} - ${event.awayScore}',
                  style: const TextStyle(
                    fontFamily: AppFonts.display,
                    fontSize: 27,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: AppColors.ink,
                    height: 1.0,
                  ),
                ),
                if (detail != null && detail.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: event.isLive
                          ? AppColors.onAirRed
                          : AppColors.inkSecondary,
                    ),
                  ),
                ],
              ] else ...[
                Text(
                  '$hh:$mm',
                  style: const TextStyle(
                    fontFamily: AppFonts.display,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: AppColors.ink,
                    height: 1.05,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  formatCompactDayChipLabel(event.localDate, nowLocal),
                  style: const TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: Column(
            children: [
              FlatTeamCrest(
                teamName: event.awayTeam!,
                logoUrl: event.awayLogoUrl,
                abbr: event.awayAbbr,
                size: crestSize,
              ),
              const SizedBox(height: 10),
              Text(
                event.awayTeam!,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSingleEventStage() {
    final headline = formatModalEventTitle(event);
    final local = event.startTimeLocal;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          headline,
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
        const SizedBox(height: 6),
        Text(
          '${formatCompactDayChipLabel(event.localDate, nowLocal)} · $hh:$mm',
          style: const TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 13,
            fontWeight: FontWeight.w500,
            fontFeatures: [FontFeature.tabularFigures()],
            color: AppColors.inkSecondary,
          ),
        ),
      ],
    );
  }
}

class _HeroStatusChip extends StatelessWidget {
  final SportEvent event;

  const _HeroStatusChip({required this.event});

  @override
  Widget build(BuildContext context) {
    if (event.isLive) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.onAirRed,
          borderRadius: BorderRadius.circular(AppRadii.xs),
        ),
        child: const Text(
          'EN DIRECTO',
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: AppColors.canvas,
            height: 1.05,
          ),
        ),
      );
    }
    if (event.isFinished) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(AppRadii.xs),
        ),
        child: const Text(
          'FINAL',
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            color: AppColors.inkSecondary,
            height: 1.05,
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _HeroDiagonalPainter extends CustomPainter {
  final Color leftColor;
  final Color rightColor;

  const _HeroDiagonalPainter({
    required this.leftColor,
    required this.rightColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()..isAntiAlias = true;
    paint.color = rightColor;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
    final leftPath = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.56, 0)
      ..lineTo(w * 0.44, h)
      ..lineTo(0, h)
      ..close();
    paint.color = leftColor;
    canvas.drawPath(leftPath, paint);
  }

  @override
  bool shouldRepaint(covariant _HeroDiagonalPainter oldDelegate) =>
      oldDelegate.leftColor != leftColor ||
      oldDelegate.rightColor != rightColor;
}

class _StandingsComparisonBlock extends StatelessWidget {
  final SportEvent event;
  final SportEventMatchContext? matchContext;
  final bool isLoading;
  final bool isMobile;

  const _StandingsComparisonBlock({
    required this.event,
    required this.matchContext,
    required this.isLoading,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final hasData = matchContext?.hasAnyData ?? false;
    if (!hasData && !isLoading) return const SizedBox.shrink();

    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;
    final hPad = isMobile ? 16.0 : 18.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(height: 1, color: hairline),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    'Clasificación y racha',
                    style: TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: inkMuted,
                    ),
                  ),
                  if (isLoading) ...[
                    const SizedBox(width: 8),
                    const SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ],
                ],
              ),
              if (hasData) ...[
                const SizedBox(height: 10),
                _TeamStandingRow(
                  teamName: event.homeTeam!,
                  standing: matchContext?.home,
                  isMobile: isMobile,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Container(height: 1, color: hairline),
                ),
                _TeamStandingRow(
                  teamName: event.awayTeam!,
                  standing: matchContext?.away,
                  isMobile: isMobile,
                ),
              ] else ...[
                const SizedBox(height: 6),
                Text(
                  'Consultando clasificación…',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 12,
                    color: inkMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _TeamStandingRow extends StatelessWidget {
  final String teamName;
  final TeamStandingInfo? standing;
  final bool isMobile;

  const _TeamStandingRow({
    required this.teamName,
    required this.standing,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;

    final rank = standing?.rank;
    final group = standing?.groupName;
    final points = standing?.points;
    final record = standing?.record;
    final statSummary = standing?.statSummary;
    final formTokens = standing?.formTokens ?? const <String>[];

    final metricLabel = _buildMetricLabel(
      points: points,
      record: record,
      statSummary: statSummary,
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 30,
          child: Text(
            rank != null ? '$rank.º' : '—',
            style: TextStyle(
              fontFamily: AppFonts.display,
              fontSize: 19,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: rank != null ? ink : inkMuted,
              height: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                teamName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
              if (group != null && group.isNotEmpty)
                Text(
                  group,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: inkMuted,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isMobile ? 132 : 148),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (metricLabel != null)
                Text(
                  metricLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: inkSecondary,
                  ),
                ),
              if (formTokens.isNotEmpty) ...[
                if (metricLabel != null) const SizedBox(height: 4),
                _FormStrip(tokens: formTokens, isMobile: isMobile),
              ],
            ],
          ),
        ),
      ],
    );
  }

  static String? _buildMetricLabel({
    int? points,
    String? record,
    String? statSummary,
  }) {
    final parts = <String>[];
    if (points != null) parts.add('$points pts');
    if (record != null && record.isNotEmpty) parts.add(record);
    final cleanStat = statSummary?.trim();
    if (cleanStat != null && cleanStat.isNotEmpty && cleanStat != record) {
      parts.add(cleanStat);
    }
    if (parts.isEmpty) return null;
    return parts.join(' · ');
  }
}

class _FormStrip extends StatelessWidget {
  final List<String> tokens;
  final bool isMobile;

  const _FormStrip({required this.tokens, required this.isMobile});

  @override
  Widget build(BuildContext context) {
    final neutralBg =
        isMobile ? MobileColors.surfaceRaised : AppColors.surfaceElevated;
    final neutralFg =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < tokens.length; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          _buildToken(tokens[i], neutralBg: neutralBg, neutralFg: neutralFg),
        ],
      ],
    );
  }

  Widget _buildToken(
    String token, {
    required Color neutralBg,
    required Color neutralFg,
  }) {
    final (label, bg, fg) = switch (token) {
      'W' => (
          'G',
          AppColors.playingGreen.withValues(alpha: 0.20),
          AppColors.playingGreen,
        ),
      'L' => (
          'P',
          AppColors.onAirRed.withValues(alpha: 0.20),
          AppColors.onAirRed,
        ),
      _ => ('E', neutralBg, neutralFg),
    };

    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.0,
        ),
      ),
    );
  }
}

// ============================================================================
// RIGHT / BOTTOM: FLAT IPTV SIGNAL SWITCHER
// ============================================================================

class _SignalSwitcherPanel extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final bool showHeaderClose;
  final bool shrinkWrapList;
  final ValueChanged<Channel> onSelect;
  final VoidCallback onSearch;
  final VoidCallback onClose;

  const _SignalSwitcherPanel({
    required this.event,
    required this.isMobile,
    this.showHeaderClose = true,
    this.shrinkWrapList = false,
    required this.onSelect,
    required this.onSearch,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final inkMuted = isMobile ? MobileColors.inkMuted : AppColors.inkMuted;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;
    final hPad = isMobile ? 16.0 : 20.0;
    final hasChannels = event.hasChannels;
    final totalSignals = event.totalChannelVariants;

    final listWidget = ListView(
      shrinkWrap: shrinkWrapList,
      physics: shrinkWrapList ? const NeverScrollableScrollPhysics() : null,
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
      children: [
        for (var gIdx = 0; gIdx < event.matchedChannels.length; gIdx++) ...[
          if (gIdx > 0) const SizedBox(height: 16),
          _FlatChannelGroupSection(
            group: event.matchedChannels[gIdx],
            isPrimaryGroup: gIdx == 0,
            isMobile: isMobile,
            onSelect: onSelect,
          ),
        ],
      ],
    );

    return Column(
      mainAxisSize: shrinkWrapList ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, isMobile ? 14 : 16, hPad - 6, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasChannels ? 'Elegir señal' : 'Sin canal en tu EPG',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                    if (hasChannels)
                      Text(
                        totalSignals == 1
                            ? '1 señal disponible'
                            : '$totalSignals señales disponibles',
                        style: TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
              if (showHeaderClose)
                IconButton(
                  tooltip: 'Cerrar',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 19,
                    color: inkSecondary,
                  ),
                ),
            ],
          ),
        ),
        if (hasChannels) ...[
          if (shrinkWrapList) listWidget else Expanded(child: listWidget),
          Container(height: 1, color: hairline),
          Padding(
            padding: EdgeInsets.fromLTRB(
              hPad,
              8,
              hPad,
              isMobile ? 14 : 10,
            ),
            child: isMobile
                ? SizedBox(
                    width: double.infinity,
                    child: TextButton.icon(
                      onPressed: onSearch,
                      style: TextButton.styleFrom(
                        foregroundColor: inkSecondary,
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
                  )
                : Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: onSearch,
                      style: TextButton.styleFrom(
                        foregroundColor: inkSecondary,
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
          ),
        ] else ...[
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 16),
            child: _NoEpgBroadcastSection(
              event: event,
              isMobile: isMobile,
              onSearch: onSearch,
            ),
          ),
        ],
      ],
    );
  }
}

class _FlatChannelGroupSection extends StatelessWidget {
  final SportChannelGroup group;
  final bool isPrimaryGroup;
  final bool isMobile;
  final ValueChanged<Channel> onSelect;

  const _FlatChannelGroupSection({
    required this.group,
    required this.isPrimaryGroup,
    required this.isMobile,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final cleanChannelTitle = formatCleanChannelTitle(group.displayName);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              SportChannelLogoWell(
                logoUrl: group.primaryChannel.logoUrl,
                channelName: cleanChannelTitle,
                width: 34,
                height: 22,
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
                Text(
                  'Recomendado',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: isMobile
                        ? MobileColors.inkSecondary
                        : AppColors.inkSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 2),
        for (var vIdx = 0; vIdx < group.variants.length; vIdx++) ...[
          if (vIdx > 0) const SizedBox(height: 6),
          _FlatSignalRow(
            channel: group.variants[vIdx],
            autofocus: !isMobile && isPrimaryGroup && vIdx == 0,
            isMobile: isMobile,
            onTap: () => onSelect(group.variants[vIdx]),
          ),
        ],
      ],
    );
  }
}

class _FlatSignalRow extends StatelessWidget {
  final Channel channel;
  final bool autofocus;
  final bool isMobile;
  final VoidCallback onTap;

  const _FlatSignalRow({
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
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
          child: _buildRowContent(
            ink: ink,
            inkSecondary: inkSecondary,
            originLabel: originLabel,
            isFav: isFav,
            badge: badge,
            focused: false,
            showPlayIcon: true,
          ),
        ),
      );
    }

    return TvFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, highlighted, focused) {
        final rowBg = focused
            ? AppColors.ink.withValues(alpha: 0.13)
            : (highlighted
                ? AppColors.ink.withValues(alpha: 0.06)
                : Colors.transparent);

        return AnimatedContainer(
          duration: AppMotion.duration(
            context,
            const Duration(milliseconds: 110),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: rowBg,
            borderRadius: BorderRadius.circular(AppRadii.md),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: _buildRowContent(
            ink: ink,
            inkSecondary: inkSecondary,
            originLabel: originLabel,
            isFav: isFav,
            badge: badge,
            focused: focused,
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
    required bool focused,
    required bool showPlayIcon,
  }) {
    final is4k = badge != null && badge.toUpperCase() == '4K';

    return Row(
      children: [
        if (isFav) ...[
          Icon(
            Icons.star_rounded,
            size: 14,
            color: focused ? ink : inkSecondary,
          ),
          const SizedBox(width: 7),
        ],
        Expanded(
          child: Text(
            originLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AppFonts.sans,
              fontSize: 13,
              fontWeight: focused ? FontWeight.w600 : FontWeight.w500,
              color: ink,
            ),
          ),
        ),
        if (badge != null) ...[
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: is4k
                  ? ink.withValues(alpha: 0.16)
                  : ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadii.xs),
            ),
            child: Text(
              badge,
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: is4k ? ink : inkSecondary,
              ),
            ),
          ),
        ],
        const SizedBox(width: 8),
        SizedBox(
          width: 16,
          child: showPlayIcon
              ? Icon(
                  isMobile
                      ? Icons.chevron_right_rounded
                      : Icons.play_arrow_rounded,
                  size: 17,
                  color: focused ? ink : inkSecondary,
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _NoEpgBroadcastSection extends StatelessWidget {
  final SportEvent event;
  final bool isMobile;
  final VoidCallback onSearch;

  const _NoEpgBroadcastSection({
    required this.event,
    required this.isMobile,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isMobile ? MobileColors.ink : AppColors.ink;
    final inkSecondary =
        isMobile ? MobileColors.inkSecondary : AppColors.inkSecondary;
    final hairline = isMobile ? MobileColors.hairline : AppColors.hairline;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Este evento no aparece en la guía EPG de tu lista IPTV actual, así que no se abrirá ningún canal al azar.',
          style: TextStyle(
            fontFamily: AppFonts.sans,
            fontSize: 13,
            color: inkSecondary,
            height: 1.45,
          ),
        ),
        if (event.hasOfficialBroadcasts) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            child: Row(
              children: [
                Icon(Icons.tv_rounded, size: 15, color: ink),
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
        const SizedBox(height: 16),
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
            alignment: Alignment.centerLeft,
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
                      ? ink.withValues(alpha: 0.14)
                      : (highlighted
                          ? ink.withValues(alpha: 0.08)
                          : ink.withValues(alpha: 0.05)),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.search_rounded, size: 15, color: ink),
                    const SizedBox(width: 7),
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
