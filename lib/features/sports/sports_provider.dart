import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../data/models/sport_event.dart';
import '../../data/services/sports_events_service.dart';
import '../../player/iptv_player_controller.dart';

final sportsEventsServiceProvider = Provider<SportsEventsService>((ref) {
  return SportsEventsService();
});

class SportsScheduleState {
  final bool isLoading;
  final SportsFilter activeFilter;
  final List<SportEvent> events;
  final DateTime? lastUpdatedUtc;
  final bool apiAvailable;
  final String? errorMessage;

  const SportsScheduleState({
    this.isLoading = false,
    this.activeFilter = SportsFilter.all,
    this.events = const [],
    this.lastUpdatedUtc,
    this.apiAvailable = true,
    this.errorMessage,
  });

  List<SportEvent> get liveEvents => events
      .where((e) => e.isLive && e.matchesFilter(activeFilter))
      .toList(growable: false);

  List<SportEvent> get upcomingEvents => events
      .where((e) => e.isUpcoming && e.matchesFilter(activeFilter))
      .toList(growable: false);

  List<SportEvent> get finishedEvents => events
      .where((e) => e.isFinished && e.matchesFilter(activeFilter))
      .toList(growable: false);

  int get totalLiveCount => events.where((e) => e.isLive).length;
  int get totalUpcomingCount => events.where((e) => e.isUpcoming).length;

  int countForFilter(SportsFilter filter) =>
      events.where((e) => e.matchesFilter(filter)).length;

  SportsScheduleState copyWith({
    bool? isLoading,
    SportsFilter? activeFilter,
    List<SportEvent>? events,
    DateTime? lastUpdatedUtc,
    bool? apiAvailable,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SportsScheduleState(
      isLoading: isLoading ?? this.isLoading,
      activeFilter: activeFilter ?? this.activeFilter,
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
    state = state.copyWith(activeFilter: filter);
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
      final results = await Future.wait<dynamic>([
        repo.getChannelsForGroup(AppConstants.groupAll, playlistId: activePlId),
        repo.getSportsEpgWindowMap(
          nowUtc.subtract(const Duration(hours: 2)),
          nowUtc.add(const Duration(hours: 48)),
        ),
      ]);
      if (token != _loadToken) return;

      final channels = results[0] as List<dynamic>;
      final sportsEpgMap = results[1] as Map<String, List<dynamic>>;

      final snap = await service.loadEvents(
        channels: channels.cast(),
        sportsEpgWindowMap: {
          for (final kv in sportsEpgMap.entries) kv.key: kv.value.cast(),
        },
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
    } catch (_) {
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
