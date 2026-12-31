import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_log.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../data/db/app_database.dart';
import '../../data/models/channel.dart';
import '../../data/models/epg_program.dart';
import '../../data/models/sport_event.dart';
import '../../data/models/sport_news_item.dart';
import '../../data/services/sports_events_service.dart';
import '../../data/services/sports_news_service.dart';
import '../../player/iptv_player_controller.dart';

final sportsEventsServiceProvider = Provider<SportsEventsService>((ref) {
  return SportsEventsService();
});

final sportsNewsServiceProvider = Provider<SportsNewsService>((ref) {
  return SportsNewsService();
});

class SportsNewsState {
  final bool isLoading;
  final List<SportNewsItem> items;
  final DateTime? lastUpdatedUtc;

  const SportsNewsState({
    this.isLoading = false,
    this.items = const [],
    this.lastUpdatedUtc,
  });

  List<SportNewsItem> itemsForFilter(SportsFilter filter) {
    if (filter == SportsFilter.all || filter == SportsFilter.live) {
      return items;
    }
    final matched =
        items.where((item) => item.matchesFilter(filter)).toList(growable: false);
    return matched.isNotEmpty ? matched : items;
  }

  SportsNewsState copyWith({
    bool? isLoading,
    List<SportNewsItem>? items,
    DateTime? lastUpdatedUtc,
  }) {
    return SportsNewsState(
      isLoading: isLoading ?? this.isLoading,
      items: items ?? this.items,
      lastUpdatedUtc: lastUpdatedUtc ?? this.lastUpdatedUtc,
    );
  }
}

class SportsNewsNotifier extends Notifier<SportsNewsState> {
  int _loadToken = 0;

  @override
  SportsNewsState build() => const SportsNewsState();

  bool get hasFreshData =>
      !state.isLoading &&
      state.items.isNotEmpty &&
      state.lastUpdatedUtc != null &&
      DateTime.now().toUtc().difference(state.lastUpdatedUtc!) <
          const Duration(minutes: 10);

  Future<void> ensureLoaded() async {
    if (state.isLoading || hasFreshData) return;
    await refresh(force: false);
  }

  Future<void> refresh({bool force = true}) async {
    final token = ++_loadToken;
    final service = ref.read(sportsNewsServiceProvider);

    state = state.copyWith(isLoading: state.items.isEmpty || force);

    try {
      if (!force && state.items.isEmpty) {
        final cached = await service.loadCachedNews();
        if (token != _loadToken) return;
        if (cached.isNotEmpty) {
          state = state.copyWith(
            isLoading: false,
            items: cached,
          );
        }
      }

      final fresh = await service.loadNews(forceRefresh: force);
      if (token != _loadToken) return;
      state = state.copyWith(
        isLoading: false,
        items: fresh.isNotEmpty ? fresh : state.items,
        lastUpdatedUtc: DateTime.now().toUtc(),
      );
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/sports/sports_provider.dart: news refresh failed',
        e,
        st,
      );
      if (token != _loadToken) return;
      state = state.copyWith(isLoading: false);
    }
  }
}

final sportsNewsProvider =
    NotifierProvider<SportsNewsNotifier, SportsNewsState>(
  SportsNewsNotifier.new,
);

class SportsScheduleState {
  final bool isLoading;
  final SportsFilter activeFilter;
  final DateTime? selectedDay;
  final List<SportEvent> events;
  final DateTime? lastUpdatedUtc;
  final bool apiAvailable;
  final String? errorMessage;

  List<SportEvent>? _sportFilteredCache;
  List<DateTime>? _availableDaysCache;
  Map<int, int>? _dayCountCache;
  Map<int, int>? _dayLiveCountCache;
  List<SportEvent>? _liveEventsCache;
  List<SportEvent>? _upcomingEventsCache;
  List<SportEvent>? _finishedEventsCache;
  List<({DateTime day, List<SportEvent> events})>? _upcomingByDayCache;
  int? _totalLiveCountCache;
  int? _totalUpcomingCountCache;
  Map<SportsFilter, int>? _filterCountCache;

  SportsScheduleState({
    this.isLoading = false,
    this.activeFilter = SportsFilter.all,
    this.selectedDay,
    this.events = const [],
    this.lastUpdatedUtc,
    this.apiAvailable = true,
    this.errorMessage,
  });

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  bool _matchesSelectedDay(SportEvent e) {
    final day = selectedDay;
    if (day == null) return true;
    final d = e.localDate;
    return d.year == day.year && d.month == day.month && d.day == day.day;
  }

  /// Events matching the active sport filter across all days.
  List<SportEvent> get sportFilteredEvents => _sportFilteredCache ??=
      events.where((e) => e.matchesFilter(activeFilter)).toList(growable: false);

  void _ensureDayIndexes() {
    if (_availableDaysCache != null) return;
    final counts = <int, int>{};
    final liveCounts = <int, int>{};
    final dayByKey = <int, DateTime>{};
    for (final e in sportFilteredEvents) {
      final d = e.localDate;
      final k = _dayKey(d);
      dayByKey.putIfAbsent(k, () => d);
      counts[k] = (counts[k] ?? 0) + 1;
      if (e.isLive) {
        liveCounts[k] = (liveCounts[k] ?? 0) + 1;
      }
    }
    final days = dayByKey.values.toList()..sort();
    _availableDaysCache = List<DateTime>.unmodifiable(days);
    _dayCountCache = counts;
    _dayLiveCountCache = liveCounts;
  }

  /// Distinct local calendar days present in [sportFilteredEvents], sorted
  /// chronologically so the day rail stays accurate for any selected sport.
  List<DateTime> get availableDays {
    _ensureDayIndexes();
    return _availableDaysCache!;
  }

  int countForDay(DateTime day) {
    _ensureDayIndexes();
    return _dayCountCache![_dayKey(day)] ?? 0;
  }

  int liveCountForDay(DateTime day) {
    _ensureDayIndexes();
    return _dayLiveCountCache![_dayKey(day)] ?? 0;
  }

  void _ensurePartitioned() {
    if (_liveEventsCache != null) return;
    final live = <SportEvent>[];
    final upcoming = <SportEvent>[];
    final finished = <SportEvent>[];
    for (final e in sportFilteredEvents) {
      if (!_matchesSelectedDay(e)) continue;
      if (e.isLive) {
        live.add(e);
      } else if (e.isUpcoming) {
        upcoming.add(e);
      } else if (e.isFinished) {
        finished.add(e);
      }
    }
    _liveEventsCache = List<SportEvent>.unmodifiable(live);
    _upcomingEventsCache = List<SportEvent>.unmodifiable(upcoming);
    _finishedEventsCache = List<SportEvent>.unmodifiable(finished);
  }

  List<SportEvent> get liveEvents {
    _ensurePartitioned();
    return _liveEventsCache!;
  }

  List<SportEvent> get upcomingEvents {
    _ensurePartitioned();
    return _upcomingEventsCache!;
  }

  List<SportEvent> get finishedEvents {
    _ensurePartitioned();
    return _finishedEventsCache!;
  }

  /// Upcoming events grouped chronologically by local calendar day.
  List<({DateTime day, List<SportEvent> events})> get upcomingByDay {
    final cached = _upcomingByDayCache;
    if (cached != null) return cached;
    final map = <DateTime, List<SportEvent>>{};
    for (final e in upcomingEvents) {
      map.putIfAbsent(e.localDate, () => <SportEvent>[]).add(e);
    }
    final days = map.keys.toList()..sort();
    return _upcomingByDayCache = [
      for (final d in days) (day: d, events: map[d]!),
    ];
  }

  int get totalLiveCount {
    final cached = _totalLiveCountCache;
    if (cached != null) return cached;
    var n = 0;
    for (final e in events) {
      if (e.isLive) n++;
    }
    return _totalLiveCountCache = n;
  }

  int get totalUpcomingCount {
    final cached = _totalUpcomingCountCache;
    if (cached != null) return cached;
    var n = 0;
    for (final e in events) {
      if (e.isUpcoming) n++;
    }
    return _totalUpcomingCountCache = n;
  }

  int countForFilter(SportsFilter filter) {
    final cache = _filterCountCache ??= <SportsFilter, int>{};
    return cache.putIfAbsent(
      filter,
      () => events.where((e) => e.matchesFilter(filter)).length,
    );
  }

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
  bool _loadedFullWeek = false;
  DateTime? _lastLoadCompletedAtUtc;
  Future<void>? _activeRefreshFuture;
  int? _activeRefreshPlaylistId;
  bool _activeRefreshFullWeek = false;
  Map<String, List<EpgProgram>>? _cachedSportsEpgMap;
  List<Channel>? _cachedSportsChannels;
  DateTime? _cachedEpgFetchedAtUtc;
  int? _cachedEpgPlaylistId;
  bool _silentRefreshInFlight = false;
  static const Duration _epgReuseTtl = Duration(minutes: 15);

  bool hasInFlightRefresh({bool fullWeek = false}) {
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    return _activeRefreshFuture != null &&
        _activeRefreshPlaylistId == activePlId &&
        (_activeRefreshFullWeek || !fullWeek);
  }

  bool hasFreshData({bool fullWeek = true}) {
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    final freshnessAnchor = _lastLoadCompletedAtUtc ?? state.lastUpdatedUtc;
    return _hasLoadedOnce &&
        _loadedPlaylistId == activePlId &&
        (!fullWeek || _loadedFullWeek) &&
        !state.isLoading &&
        freshnessAnchor != null &&
        DateTime.now().toUtc().difference(freshnessAnchor) <
            const Duration(minutes: 3);
  }

  static bool _sportLogosChanged(
    List<SportEvent> prev,
    List<SportEvent> next,
  ) {
    if (prev.length != next.length) return true;
    for (var i = 0; i < prev.length; i++) {
      final a = prev[i];
      final b = next[i];
      if (a.id != b.id ||
          a.homeLogoUrl != b.homeLogoUrl ||
          a.awayLogoUrl != b.awayLogoUrl) {
        return true;
      }
    }
    return false;
  }

  @override
  SportsScheduleState build() {
    ref.listen<int?>(
      kromaControllerProvider.select((s) => s.activePlaylistId),
      (prev, next) {
        if (_hasLoadedOnce && prev != next) {
          unawaited(refresh(forceApi: false, fullWeek: _loadedFullWeek));
        }
      },
    );
    return SportsScheduleState();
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

  Future<void> ensureLoaded({
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {
    if (hasFreshData(fullWeek: fullWeek)) {
      return;
    }
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    final inFlight = _activeRefreshFuture;
    if (inFlight != null &&
        _activeRefreshPlaylistId == activePlId &&
        (_activeRefreshFullWeek || !fullWeek)) {
      if (awaitFresh || state.events.isEmpty) {
        await inFlight;
      }
      return;
    }
    await refresh(
      forceApi: false,
      fullWeek: fullWeek,
      awaitFresh: awaitFresh,
    );
  }

  Future<void> refresh({
    bool forceApi = true,
    bool fullWeek = true,
    bool awaitFresh = false,
  }) async {
    final token = ++_loadToken;
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    final repo = ref.read(iptvRepositoryProvider);
    final service = ref.read(sportsEventsServiceProvider);

    final refreshDone = Completer<void>();
    final refreshFuture = refreshDone.future;
    _activeRefreshFuture = refreshFuture;
    _activeRefreshPlaylistId = activePlId;
    _activeRefreshFullWeek = fullWeek;
    var handedOffToBackground = false;

    void finishTracking() {
      if (!refreshDone.isCompleted) {
        refreshDone.complete();
      }
      if (identical(_activeRefreshFuture, refreshFuture)) {
        _activeRefreshFuture = null;
        _activeRefreshPlaylistId = null;
        _activeRefreshFullWeek = false;
      }
    }

    final shouldShowLoading = forceApi || state.events.isEmpty;
    if (shouldShowLoading || state.isLoading || state.errorMessage != null) {
      state = state.copyWith(
        isLoading: shouldShowLoading,
        clearError: true,
      );
    }

    try {
      final nowUtc = DateTime.now().toUtc();
      final epgToUtc = fullWeek
          ? nowUtc.add(const Duration(days: 7))
          : nowUtc.add(const Duration(hours: 26));
      final sportsEpgMap = await repo.getSportsEpgWindowMap(
        nowUtc.subtract(const Duration(hours: 2)),
        epgToUtc,
      );
      if (token != _loadToken) return;

      final List<Channel> channels;
      if (sportsEpgMap.isEmpty) {
        channels = const <Channel>[];
      } else {
        final lookupKeys = AppDatabase.extractEpgLookupKeys(sportsEpgMap.keys);
        channels = await repo.getChannelsMatchingEpgKeys(
          exactTvgIds: lookupKeys.exactTvgIds,
          normalizedKeys: lookupKeys.normalizedKeys,
          playlistId: activePlId,
        );
      }
      if (token != _loadToken) return;

      _cachedSportsEpgMap = sportsEpgMap;
      _cachedSportsChannels = channels;
      _cachedEpgFetchedAtUtc = nowUtc;
      _cachedEpgPlaylistId = activePlId;

      // Stale-while-revalidate: emit persisted snapshot merged with local EPG
      // immediately (<100 ms) while network APIs refresh in the background.
      var emittedCached = false;
      if (!forceApi || state.events.isEmpty) {
        final cachedSnap = await service.loadCachedEvents(
          channels: channels,
          sportsEpgWindowMap: sportsEpgMap,
        );
        if (token != _loadToken) return;
        if (cachedSnap != null && cachedSnap.events.isNotEmpty) {
          emittedCached = true;
          _hasLoadedOnce = true;
          _loadedPlaylistId = activePlId;
          _loadedFullWeek = _loadedFullWeek || fullWeek;
          final cacheAge = nowUtc.difference(cachedSnap.fetchedAtUtc);
          if (!forceApi && cacheAge < service.cacheTtl) {
            _lastLoadCompletedAtUtc = nowUtc;
          }
          state = state.copyWith(
            isLoading: false,
            events: cachedSnap.events,
            lastUpdatedUtc: cachedSnap.fetchedAtUtc,
            apiAvailable: cachedSnap.apiAvailable,
            clearError: true,
          );
          if (!forceApi && cacheAge < service.cacheTtl) {
            return;
          }
        }
      }

      Future<void> fetchFresh() async {
        try {
          final snap = await service.loadEvents(
            channels: channels,
            sportsEpgWindowMap: sportsEpgMap,
            forceRefreshApi: forceApi,
          );
          if (token != _loadToken) return;

          _hasLoadedOnce = true;
          _loadedPlaylistId = activePlId;
          _loadedFullWeek = _loadedFullWeek || fullWeek;
          _lastLoadCompletedAtUtc = DateTime.now().toUtc();
          final keepCachedOnOffline =
              !snap.apiAvailable && emittedCached && state.events.isNotEmpty;
          state = state.copyWith(
            isLoading: false,
            events: keepCachedOnOffline ? state.events : snap.events,
            lastUpdatedUtc:
                keepCachedOnOffline ? state.lastUpdatedUtc : snap.fetchedAtUtc,
            apiAvailable: snap.apiAvailable || keepCachedOnOffline,
            clearError: true,
          );

          final eventsForLogos =
              keepCachedOnOffline ? state.events : snap.events;
          if (service.dynamicLogoLookupEnabled && eventsForLogos.isNotEmpty) {
            unawaited(() async {
              try {
                if (PlatformCapabilities.isAndroidTv) {
                  await Future<void>.delayed(const Duration(milliseconds: 2500));
                  if (token != _loadToken) return;
                }
                final enriched = await service.enrichMissingLogosDynamically(
                  eventsForLogos,
                );
                if (token != _loadToken) return;
                if (_sportLogosChanged(state.events, enriched)) {
                  state = state.copyWith(events: enriched);
                }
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
          AppLog.swallowed(
            'lib/features/sports/sports_provider.dart: network refresh failed',
            e,
            st,
          );
          if (token != _loadToken) return;
          if (!emittedCached) {
            state = state.copyWith(
              isLoading: false,
              errorMessage: 'No se pudo actualizar la agenda deportiva.',
            );
          }
        }
      }

      if (emittedCached && !forceApi && !awaitFresh) {
        handedOffToBackground = true;
        unawaited(fetchFresh().whenComplete(finishTracking));
      } else {
        await fetchFresh();
      }
    } catch (e, st) {
      AppLog.swallowed('lib/features/sports/sports_provider.dart: swallowed error', e, st);
      if (token != _loadToken) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'No se pudo actualizar la agenda deportiva.',
      );
    } finally {
      if (!handedOffToBackground) {
        finishTracking();
      }
    }
  }

  /// Silently refreshes live scores and match clocks without setting
  /// `isLoading: true` or flickering the UI, reusing recent EPG/channels when
  /// fresh to avoid redundant SQLite queries.
  Future<void> refreshLiveScoresSilently() async {
    if (_silentRefreshInFlight || state.isLoading) return;
    if (state.events.isEmpty && !_hasLoadedOnce) return;

    final token = _loadToken;
    final activePlId = ref.read(kromaControllerProvider).activePlaylistId;
    final service = ref.read(sportsEventsServiceProvider);
    _silentRefreshInFlight = true;

    try {
      final nowUtc = DateTime.now().toUtc();
      Map<String, List<EpgProgram>> sportsEpgMap;
      List<Channel> channels;

      final canReuseEpg = _cachedSportsEpgMap != null &&
          _cachedSportsChannels != null &&
          _cachedEpgFetchedAtUtc != null &&
          _cachedEpgPlaylistId == activePlId &&
          nowUtc.difference(_cachedEpgFetchedAtUtc!) < _epgReuseTtl;

      if (canReuseEpg) {
        sportsEpgMap = _cachedSportsEpgMap!;
        channels = _cachedSportsChannels!;
      } else {
        final repo = ref.read(iptvRepositoryProvider);
        final epgToUtc = _loadedFullWeek
            ? nowUtc.add(const Duration(days: 7))
            : nowUtc.add(const Duration(hours: 26));
        sportsEpgMap = await repo.getSportsEpgWindowMap(
          nowUtc.subtract(const Duration(hours: 2)),
          epgToUtc,
        );
        if (token != _loadToken) return;

        if (sportsEpgMap.isEmpty) {
          channels = const <Channel>[];
        } else {
          final lookupKeys =
              AppDatabase.extractEpgLookupKeys(sportsEpgMap.keys);
          channels = await repo.getChannelsMatchingEpgKeys(
            exactTvgIds: lookupKeys.exactTvgIds,
            normalizedKeys: lookupKeys.normalizedKeys,
            playlistId: activePlId,
          );
        }
        if (token != _loadToken) return;

        _cachedSportsEpgMap = sportsEpgMap;
        _cachedSportsChannels = channels;
        _cachedEpgFetchedAtUtc = nowUtc;
        _cachedEpgPlaylistId = activePlId;
      }

      final snap = await service.refreshLiveEvents(
        channels: channels,
        sportsEpgWindowMap: sportsEpgMap,
        currentEvents: state.events,
      );
      if (token != _loadToken || snap == null || !snap.apiAvailable) return;

      _hasLoadedOnce = true;
      _loadedPlaylistId = activePlId;
      _lastLoadCompletedAtUtc = DateTime.now().toUtc();
      state = state.copyWith(
        events: snap.events,
        lastUpdatedUtc: snap.fetchedAtUtc,
        apiAvailable: true,
        clearError: true,
      );
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/sports/sports_provider.dart: silent live refresh failed',
        e,
        st,
      );
    } finally {
      _silentRefreshInFlight = false;
    }
  }
}

final sportsScheduleProvider =
    NotifierProvider<SportsScheduleNotifier, SportsScheduleState>(
  SportsScheduleNotifier.new,
);
