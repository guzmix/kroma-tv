import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../data/models/sport_event.dart';
import '../../data/services/sports_events_service.dart';
import '../../player/iptv_player_controller.dart';
import '../../core/utils/app_log.dart';

final sportsEventsServiceProvider = Provider<SportsEventsService>((ref) {
  return SportsEventsService();
});

class SportsScheduleState {
  final bool isLoading;
  final SportsFilter activeFilter;
  final DateTime? selectedDay;
  final List<SportEvent> events;
  final DateTime? lastUpdatedUtc;
  final bool apiAvailable;
  final String? errorMessage;

  const SportsScheduleState({
    this.isLoading = false,
    this.activeFilter = SportsFilter.all,
    this.selectedDay,
    this.events = const [],
    this.lastUpdatedUtc,
    this.apiAvailable = true,
    this.errorMessage,
  });

  bool _matchesSelectedDay(SportEvent e) {
    final day = selectedDay;
    if (day == null) return true;
    final d = e.localDate;
    return d.year == day.year && d.month == day.month && d.day == day.day;
  }

  /// Events matching the active sport filter across all days.
  List<SportEvent> get sportFilteredEvents => events
      .where((e) => e.matchesFilter(activeFilter))
      .toList(growable: false);

  /// Distinct local calendar days present in [sportFilteredEvents], sorted
  /// chronologically so the day rail stays accurate for any selected sport.
  List<DateTime> get availableDays {
    final seen = <DateTime>{};
    for (final e in sportFilteredEvents) {
      seen.add(e.localDate);
    }
    final list = seen.toList()..sort();
    return list;
  }

  int countForDay(DateTime day) => sportFilteredEvents
      .where(
        (e) =>
            e.localDate.year == day.year &&
            e.localDate.month == day.month &&
            e.localDate.day == day.day,
      )
      .length;

  int liveCountForDay(DateTime day) => sportFilteredEvents
      .where(
        (e) =>
            e.isLive &&
            e.localDate.year == day.year &&
            e.localDate.month == day.month &&
            e.localDate.day == day.day,
      )
      .length;

  List<SportEvent> get liveEvents => events
      .where(
        (e) =>
            e.isLive && e.matchesFilter(activeFilter) && _matchesSelectedDay(e),
      )
      .toList(growable: false);

  List<SportEvent> get upcomingEvents => events
      .where(
        (e) =>
            e.isUpcoming &&
            e.matchesFilter(activeFilter) &&
            _matchesSelectedDay(e),
      )
      .toList(growable: false);

  List<SportEvent> get finishedEvents => events
      .where(
        (e) =>
            e.isFinished &&
            e.matchesFilter(activeFilter) &&
            _matchesSelectedDay(e),
      )
      .toList(growable: false);

  /// Upcoming events grouped chronologically by local calendar day.
  List<({DateTime day, List<SportEvent> events})> get upcomingByDay {
    final map = <DateTime, List<SportEvent>>{};
    for (final e in upcomingEvents) {
      map.putIfAbsent(e.localDate, () => <SportEvent>[]).add(e);
    }
    final days = map.keys.toList()..sort();
    return [
      for (final d in days) (day: d, events: map[d]!),
    ];
  }

  int get totalLiveCount => events.where((e) => e.isLive).length;
  int get totalUpcomingCount => events.where((e) => e.isUpcoming).length;

  int countForFilter(SportsFilter filter) =>
      events.where((e) => e.matchesFilter(filter)).length;

  SportsScheduleState copyWith({
    bool? isLoading,
    SportsFilter? activeFilter,
    DateTime? selectedDay,
    bool clearSelectedDay = false,
    List<SportEvent>? events,
    DateTime? lastUpdatedUtc,
    bool? apiAvailable,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SportsScheduleState(
      isLoading: isLoading ?? this.isLoading,
      activeFilter: activeFilter ?? this.activeFilter,
      selectedDay: clearSelectedDay ? null : (selectedDay ?? this.selectedDay),
      events: events ?? this.events,
      lastUpdatedUtc: lastUpdatedUtc ?? this.lastUpdatedUtc,
      apiAvailable: apiAvailable ?? this.apiAvailable,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class SportsScheduleNotifier extends Notifier<SportsScheduleState> {
  int _loadToken = 0;
  int? _loadedPlaylistId;
  bool _hasLoadedOnce = false;

  @override
  SportsScheduleState build() {
    ref.listen<int?>(
      kromaControllerProvider.select((s) => s.activePlaylistId),
      (prev, next) {
        if (_hasLoadedOnce && prev != next) {
          unawaited(refresh(forceApi: false));
        }
      },
    );
    return const SportsScheduleState();
  }

  void setFilter(SportsFilter filter) {
    if (state.activeFilter == filter) return;
    final next = state.copyWith(activeFilter: filter);
    final sel = next.selectedDay;
    if (sel != null && next.countForDay(sel) == 0) {
      state = next.copyWith(clearSelectedDay: true);
    } else {
      state = next;
    }
  }

  void setSelectedDay(DateTime? day) {
    final normalized =
        day == null ? null : DateTime(day.year, day.month, day.day);
    final current = state.selectedDay;
    if (current == normalized) return;
    state = normalized == null
        ? state.copyWith(clearSelectedDay: true)
        : state.copyWith(selectedDay: normalized);
  }

  Future<void> ensureLoaded() async {
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    if (_hasLoadedOnce &&
        _loadedPlaylistId == activePlId &&
        !state.isLoading &&
        state.lastUpdatedUtc != null &&
        DateTime.now().toUtc().difference(state.lastUpdatedUtc!) <
            const Duration(minutes: 3)) {
      return;
    }
    await refresh(forceApi: false);
  }

  Future<void> refresh({bool forceApi = true}) async {
    final token = ++_loadToken;
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    final repo = ref.read(iptvRepositoryProvider);
    final service = ref.read(sportsEventsServiceProvider);

    state = state.copyWith(isLoading: true, clearError: true);

    try {
      final nowUtc = DateTime.now().toUtc();
      final (channels, sportsEpgMap) = await (
        repo.getChannelsForGroup(AppConstants.groupAll, playlistId: activePlId),
        repo.getSportsEpgWindowMap(
          nowUtc.subtract(const Duration(hours: 2)),
          nowUtc.add(const Duration(days: 7)),
        ),
      ).wait;
      if (token != _loadToken) return;

      final snap = await service.loadEvents(
        channels: channels,
        sportsEpgWindowMap: sportsEpgMap,
        forceRefreshApi: forceApi,
      );
      if (token != _loadToken) return;

      _hasLoadedOnce = true;
      _loadedPlaylistId = activePlId;
      state = state.copyWith(
        isLoading: false,
        events: snap.events,
        lastUpdatedUtc: snap.fetchedAtUtc,
        apiAvailable: snap.apiAvailable,
        clearError: true,
      );

      if (service.dynamicLogoLookupEnabled) {
        unawaited(() async {
          try {
            final enriched = await service.enrichMissingLogosDynamically(
              snap.events,
            );
            if (token != _loadToken) return;
            state = state.copyWith(events: enriched);
          } catch (e, st) {
            AppLog.swallowed(
              'lib/features/sports/sports_provider.dart: logo enrichment failed',
              e,
              st,
            );
          }
        }());
      }
    } catch (e, st) {
      AppLog.swallowed('lib/features/sports/sports_provider.dart: swallowed error', e, st);
      if (token != _loadToken) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'No se pudo actualizar la agenda deportiva.',
      );
    }
  }
}

final sportsScheduleProvider =
    NotifierProvider<SportsScheduleNotifier, SportsScheduleState>(
  SportsScheduleNotifier.new,
);
