import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/platform_capabilities.dart';
import '../data/db/app_database.dart';
import '../data/models/channel.dart';
import '../data/models/epg_program.dart';
import '../data/models/playlist_source.dart';
import '../data/models/stream_metrics.dart';
import '../data/models/subtitle_settings.dart';
import '../data/models/video_quality_profile.dart';
import '../data/models/vod_audio_subtitle_pref.dart';
import '../data/models/vod_item.dart';
import '../data/repositories/iptv_repository.dart';
import '../data/services/account_sync_service.dart';
import '../data/services/episode_segments_service.dart';
import '../data/services/latest_releases_popularity_service.dart';
import '../data/services/media_metadata_service.dart';
import '../data/services/vod_taxonomy.dart';
import '../features/sports/sports_provider.dart';
import 'video_quality_engine.dart';
import 'vod_stream_headers.dart';
import '../core/utils/app_log.dart';

const String _qualityPresetPrefKey = 'kroma_video_quality_preset';

enum ChannelSortMode { number, nameAsc, favoritesFirst }

enum GuideFocusZone { header, categories, channels, epg }

extension ChannelSortModeLabel on ChannelSortMode {
  String get label {
    switch (this) {
      case ChannelSortMode.number:
        return 'Por orden';
      case ChannelSortMode.nameAsc:
        return 'Nombre A–Z';
      case ChannelSortMode.favoritesFirst:
        return 'Favoritos primero';
    }
  }
}

class KromaAppState {
  final AppSection activeSection;
  final List<PlaylistSource> playlists;
  final int? activePlaylistId; // null = Todas las listas
  final bool isHydratingVod;
  final bool isLoadingMovies;
  final bool isLoadingSeries;

  // Live TV state
  final List<ChannelGroupSummary> groups;
  final String selectedGroupKey;
  final List<Channel> visibleChannels;
  final List<Channel> recentChannels;
  final Channel? highlightedChannel;
  final Channel? playingChannel;
  final List<Channel> playingChannelVariants;
  final EpgProgram? selectedProgram;
  final Map<String, EpgProgram> nowPlayingEpg;
  final Map<String, List<EpgProgram>> epgWindowMap;

  // Movies & Series VOD state (Nuvio Cinematic Home + Unified Explorer)
  final int moviesTotalCount;
  final int seriesTotalCount;
  final VodHomeData movieHomeData;
  final VodHomeData seriesHomeData;
  final bool movieExplorerOpen;
  final String? moviePlatformFilter;
  final String? movieGenreFilter;
  final String? movieDecadeFilter;
  final String? moviePersonFilter;
  final bool movieOnlyFavorites;
  final String movieSearchQuery;
  final bool seriesExplorerOpen;
  final String? seriesPlatformFilter;
  final String? seriesGenreFilter;
  final String? seriesDecadeFilter;
  final String? seriesPersonFilter;
  final bool seriesOnlyFavorites;
  final String seriesSearchQuery;
  final List<ChannelGroupSummary> movieGroups;
  final String selectedMovieGroupKey;
  final List<VodItem> visibleMovies;
  final VodSortMode movieSortMode;
  final List<ChannelGroupSummary> seriesGroups;
  final String selectedSeriesGroupKey;
  final List<SeriesSummary> visibleSeries;
  final VodSortMode seriesSortMode;
  final VodItem? playingVod;
  final List<VodItem> playingSeriesEpisodes;
  final EpisodeSegments? activeEpisodeSegments;
  final bool vodPlaybackCompleted;
  final SeriesAudioSubtitlePref? activeSeriesAudioPref;
  final Duration playbackPosition;
  final Duration playbackDuration;
  final Tracks availableTracks;
  final Track activeTrack;
  final SubtitleSettings subtitleSettings;

  // Shared player & UI state
  final VideoQualityProfile activeQualityProfile;
  final StreamMetrics streamMetrics;
  final bool isGuideOpen;
  final bool isSearchOpen;
  final String? pendingSearchQuery;
  final bool pendingSearchLiveOnly;
  final bool isSidebarCollapsed;
  final bool showHiddenGroups;
  final ChannelSortMode sortMode;
  final int timelineVisibleHours;
  final DateTime timelineStartLocal;
  final GuideFocusZone focusZone;
  final int keyboardScrollNonce;
  final bool isBuffering;
  final bool isPlaying;
  final bool isMuted;
  final double volume;
  final bool isSyncingEpg;
  final String? errorMessage;
  final String? statusToast;
  final bool isLoadingData;

  KromaAppState({
    this.activeSection = AppSection.home,
    this.playlists = const [],
    this.activePlaylistId,
    this.isHydratingVod = false,
    this.isLoadingMovies = false,
    this.isLoadingSeries = false,
    this.groups = const [],
    this.selectedGroupKey = AppConstants.groupAll,
    this.visibleChannels = const [],
    this.recentChannels = const [],
    this.highlightedChannel,
    this.playingChannel,
    this.playingChannelVariants = const [],
    this.selectedProgram,
    this.nowPlayingEpg = const {},
    this.epgWindowMap = const {},
    this.moviesTotalCount = 0,
    this.seriesTotalCount = 0,
    this.movieHomeData = const VodHomeData(),
    this.seriesHomeData = const VodHomeData(),
    this.movieExplorerOpen = false,
    this.moviePlatformFilter,
    this.movieGenreFilter,
    this.movieDecadeFilter,
    this.moviePersonFilter,
    this.movieOnlyFavorites = false,
    this.movieSearchQuery = '',
    this.seriesExplorerOpen = false,
    this.seriesPlatformFilter,
    this.seriesGenreFilter,
    this.seriesDecadeFilter,
    this.seriesPersonFilter,
    this.seriesOnlyFavorites = false,
    this.seriesSearchQuery = '',
    this.movieGroups = const [],
    this.selectedMovieGroupKey = AppConstants.vodGroupAll,
    this.visibleMovies = const [],
    this.movieSortMode = VodSortMode.acclaimed,
    this.seriesGroups = const [],
    this.selectedSeriesGroupKey = AppConstants.vodGroupAll,
    this.visibleSeries = const [],
    this.seriesSortMode = VodSortMode.acclaimed,
    this.playingVod,
    this.playingSeriesEpisodes = const [],
    this.activeEpisodeSegments,
    this.vodPlaybackCompleted = false,
    this.activeSeriesAudioPref,
    this.playbackPosition = Duration.zero,
    this.playbackDuration = Duration.zero,
    this.availableTracks = const Tracks(),
    this.activeTrack = const Track(),
    this.subtitleSettings = const SubtitleSettings(),
    this.activeQualityProfile = const VideoQualityProfile(
      preset: VideoQualityPreset.auto,
    ),
    this.streamMetrics = const StreamMetrics(),
    this.isGuideOpen = true,
    this.isSearchOpen = false,
    this.pendingSearchQuery,
    this.pendingSearchLiveOnly = false,
    this.isSidebarCollapsed = false,
    this.showHiddenGroups = false,
    this.sortMode = ChannelSortMode.number,
    this.timelineVisibleHours = 3,
    DateTime? timelineStartLocal,
    this.focusZone = GuideFocusZone.channels,
    this.keyboardScrollNonce = 0,
    this.isBuffering = false,
    this.isPlaying = false,
    this.isMuted = false,
    this.volume = 100.0,
    this.isSyncingEpg = false,
    this.errorMessage,
    this.statusToast,
    this.isLoadingData = true,
    this._nextEpisodeComputed = false,
    this._cachedNextEpisode,
  }) : timelineStartLocal = timelineStartLocal ?? _defaultTimelineAnchor();

  bool _nextEpisodeComputed;
  VodItem? _cachedNextEpisode;

  static DateTime _defaultTimelineAnchor() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, now.hour);
  }

  bool get hasPlaylists => playlists.isNotEmpty;
  bool get hasActivePlayback => playingChannel != null || playingVod != null;
  bool get isPlayingVod => playingVod != null;

  VodItem? get nextEpisode {
    if (_nextEpisodeComputed) return _cachedNextEpisode;
    _nextEpisodeComputed = true;
    final cur = playingVod;
    if (cur == null ||
        cur.contentType != MediaContentType.series ||
        playingSeriesEpisodes.isEmpty) {
      _cachedNextEpisode = null;
      return null;
    }
    _cachedNextEpisode =
        VodSeriesProgressHelper.findNextEpisode(cur, playingSeriesEpisodes);
    return _cachedNextEpisode;
  }

  PlaylistSource? get activePlaylist {
    if (activePlaylistId == null) return null;
    for (final p in playlists) {
      if (p.id == activePlaylistId) return p;
    }
    return null;
  }

  KromaAppState copyWith({
    AppSection? activeSection,
    List<PlaylistSource>? playlists,
    int? activePlaylistId,
    bool clearActivePlaylistId = false,
    bool? isHydratingVod,
    bool? isLoadingMovies,
    bool? isLoadingSeries,
    List<ChannelGroupSummary>? groups,
    String? selectedGroupKey,
    List<Channel>? visibleChannels,
    List<Channel>? recentChannels,
    Channel? highlightedChannel,
    bool clearHighlightedChannel = false,
    Channel? playingChannel,
    bool clearPlayingChannel = false,
    List<Channel>? playingChannelVariants,
    EpgProgram? selectedProgram,
    bool clearSelectedProgram = false,
    Map<String, EpgProgram>? nowPlayingEpg,
    Map<String, List<EpgProgram>>? epgWindowMap,
    int? moviesTotalCount,
    int? seriesTotalCount,
    VodHomeData? movieHomeData,
    VodHomeData? seriesHomeData,
    bool? movieExplorerOpen,
    String? moviePlatformFilter,
    bool clearMoviePlatformFilter = false,
    String? movieGenreFilter,
    bool clearMovieGenreFilter = false,
    String? movieDecadeFilter,
    bool clearMovieDecadeFilter = false,
    String? moviePersonFilter,
    bool clearMoviePersonFilter = false,
    bool? movieOnlyFavorites,
    String? movieSearchQuery,
    bool? seriesExplorerOpen,
    String? seriesPlatformFilter,
    bool clearSeriesPlatformFilter = false,
    String? seriesGenreFilter,
    bool clearSeriesGenreFilter = false,
    String? seriesDecadeFilter,
    bool clearSeriesDecadeFilter = false,
    String? seriesPersonFilter,
    bool clearSeriesPersonFilter = false,
    bool? seriesOnlyFavorites,
    String? seriesSearchQuery,
    List<ChannelGroupSummary>? movieGroups,
    String? selectedMovieGroupKey,
    List<VodItem>? visibleMovies,
    VodSortMode? movieSortMode,
    List<ChannelGroupSummary>? seriesGroups,
    String? selectedSeriesGroupKey,
    List<SeriesSummary>? visibleSeries,
    VodSortMode? seriesSortMode,
    VodItem? playingVod,
    bool clearPlayingVod = false,
    List<VodItem>? playingSeriesEpisodes,
    EpisodeSegments? activeEpisodeSegments,
    bool clearActiveEpisodeSegments = false,
    bool? vodPlaybackCompleted,
    SeriesAudioSubtitlePref? activeSeriesAudioPref,
    bool clearActiveSeriesAudioPref = false,
    Duration? playbackPosition,
    Duration? playbackDuration,
    Tracks? availableTracks,
    Track? activeTrack,
    SubtitleSettings? subtitleSettings,
    VideoQualityProfile? activeQualityProfile,
    StreamMetrics? streamMetrics,
    bool? isGuideOpen,
    bool? isSearchOpen,
    String? pendingSearchQuery,
    bool clearPendingSearchQuery = false,
    bool? pendingSearchLiveOnly,
    bool? isSidebarCollapsed,
    bool? showHiddenGroups,
    ChannelSortMode? sortMode,
    int? timelineVisibleHours,
    DateTime? timelineStartLocal,
    GuideFocusZone? focusZone,
    int? keyboardScrollNonce,
    bool? isBuffering,
    bool? isPlaying,
    bool? isMuted,
    double? volume,
    bool? isSyncingEpg,
    String? errorMessage,
    bool clearError = false,
    String? statusToast,
    bool clearToast = false,
    bool? isLoadingData,
  }) {
    return KromaAppState(
      activeSection: activeSection ?? this.activeSection,
      playlists: playlists ?? this.playlists,
      activePlaylistId: clearActivePlaylistId
          ? null
          : (activePlaylistId ?? this.activePlaylistId),
      isHydratingVod: isHydratingVod ?? this.isHydratingVod,
      isLoadingMovies: isLoadingMovies ?? this.isLoadingMovies,
      isLoadingSeries: isLoadingSeries ?? this.isLoadingSeries,
      groups: groups ?? this.groups,
      selectedGroupKey: selectedGroupKey ?? this.selectedGroupKey,
      visibleChannels: visibleChannels ?? this.visibleChannels,
      recentChannels: recentChannels ?? this.recentChannels,
      highlightedChannel: clearHighlightedChannel
          ? null
          : (highlightedChannel ?? this.highlightedChannel),
      playingChannel: clearPlayingChannel
          ? null
          : (playingChannel ?? this.playingChannel),
      playingChannelVariants: clearPlayingChannel
          ? const []
          : (playingChannelVariants ?? this.playingChannelVariants),
      selectedProgram: clearSelectedProgram
          ? null
          : (selectedProgram ?? this.selectedProgram),
      nowPlayingEpg: nowPlayingEpg ?? this.nowPlayingEpg,
      epgWindowMap: epgWindowMap ?? this.epgWindowMap,
      moviesTotalCount: moviesTotalCount ?? this.moviesTotalCount,
      seriesTotalCount: seriesTotalCount ?? this.seriesTotalCount,
      movieHomeData: movieHomeData ?? this.movieHomeData,
      seriesHomeData: seriesHomeData ?? this.seriesHomeData,
      movieExplorerOpen: movieExplorerOpen ?? this.movieExplorerOpen,
      moviePlatformFilter: clearMoviePlatformFilter
          ? null
          : (moviePlatformFilter ?? this.moviePlatformFilter),
      movieGenreFilter: clearMovieGenreFilter
          ? null
          : (movieGenreFilter ?? this.movieGenreFilter),
      movieDecadeFilter: clearMovieDecadeFilter
          ? null
          : (movieDecadeFilter ?? this.movieDecadeFilter),
      moviePersonFilter: clearMoviePersonFilter
          ? null
          : (moviePersonFilter ?? this.moviePersonFilter),
      movieOnlyFavorites: movieOnlyFavorites ?? this.movieOnlyFavorites,
      movieSearchQuery: movieSearchQuery ?? this.movieSearchQuery,
      seriesExplorerOpen: seriesExplorerOpen ?? this.seriesExplorerOpen,
      seriesPlatformFilter: clearSeriesPlatformFilter
          ? null
          : (seriesPlatformFilter ?? this.seriesPlatformFilter),
      seriesGenreFilter: clearSeriesGenreFilter
          ? null
          : (seriesGenreFilter ?? this.seriesGenreFilter),
      seriesDecadeFilter: clearSeriesDecadeFilter
          ? null
          : (seriesDecadeFilter ?? this.seriesDecadeFilter),
      seriesPersonFilter: clearSeriesPersonFilter
          ? null
          : (seriesPersonFilter ?? this.seriesPersonFilter),
      seriesOnlyFavorites: seriesOnlyFavorites ?? this.seriesOnlyFavorites,
      seriesSearchQuery: seriesSearchQuery ?? this.seriesSearchQuery,
      movieGroups: movieGroups ?? this.movieGroups,
      selectedMovieGroupKey:
          selectedMovieGroupKey ?? this.selectedMovieGroupKey,
      visibleMovies: visibleMovies ?? this.visibleMovies,
      movieSortMode: movieSortMode ?? this.movieSortMode,
      seriesGroups: seriesGroups ?? this.seriesGroups,
      selectedSeriesGroupKey:
          selectedSeriesGroupKey ?? this.selectedSeriesGroupKey,
      visibleSeries: visibleSeries ?? this.visibleSeries,
      seriesSortMode: seriesSortMode ?? this.seriesSortMode,
      playingVod: clearPlayingVod ? null : (playingVod ?? this.playingVod),
      playingSeriesEpisodes:
          clearPlayingVod ? const [] : (playingSeriesEpisodes ?? this.playingSeriesEpisodes),
      activeEpisodeSegments: (clearPlayingVod || clearActiveEpisodeSegments)
          ? null
          : (activeEpisodeSegments ?? this.activeEpisodeSegments),
      vodPlaybackCompleted: clearPlayingVod
          ? false
          : (vodPlaybackCompleted ?? this.vodPlaybackCompleted),
      activeSeriesAudioPref: (clearPlayingVod || clearActiveSeriesAudioPref)
          ? null
          : (activeSeriesAudioPref ?? this.activeSeriesAudioPref),
      playbackPosition: playbackPosition ?? this.playbackPosition,
      playbackDuration: playbackDuration ?? this.playbackDuration,
      availableTracks: availableTracks ?? this.availableTracks,
      activeTrack: activeTrack ?? this.activeTrack,
      subtitleSettings: subtitleSettings ?? this.subtitleSettings,
      activeQualityProfile: activeQualityProfile ?? this.activeQualityProfile,
      streamMetrics: streamMetrics ?? this.streamMetrics,
      isGuideOpen: isGuideOpen ?? this.isGuideOpen,
      isSearchOpen: isSearchOpen ?? this.isSearchOpen,
      pendingSearchQuery: clearPendingSearchQuery
          ? null
          : (pendingSearchQuery ?? this.pendingSearchQuery),
      pendingSearchLiveOnly:
          pendingSearchLiveOnly ?? this.pendingSearchLiveOnly,
      isSidebarCollapsed: isSidebarCollapsed ?? this.isSidebarCollapsed,
      showHiddenGroups: showHiddenGroups ?? this.showHiddenGroups,
      sortMode: sortMode ?? this.sortMode,
      timelineVisibleHours: timelineVisibleHours ?? this.timelineVisibleHours,
      timelineStartLocal: timelineStartLocal ?? this.timelineStartLocal,
      focusZone: focusZone ?? this.focusZone,
      keyboardScrollNonce: keyboardScrollNonce ?? this.keyboardScrollNonce,
      isBuffering: isBuffering ?? this.isBuffering,
      isPlaying: isPlaying ?? this.isPlaying,
      isMuted: isMuted ?? this.isMuted,
      volume: volume ?? this.volume,
      isSyncingEpg: isSyncingEpg ?? this.isSyncingEpg,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      statusToast: clearToast ? null : (statusToast ?? this.statusToast),
      isLoadingData: isLoadingData ?? this.isLoadingData,
      nextEpisodeComputed: !clearPlayingVod &&
              playingVod == null &&
              playingSeriesEpisodes == null
          ? _nextEpisodeComputed
          : false,
      cachedNextEpisode: !clearPlayingVod &&
              playingVod == null &&
              playingSeriesEpisodes == null
          ? _cachedNextEpisode
          : null,
    );
  }
}

final iptvRepositoryProvider = Provider<IptvRepository>((ref) {
  return IptvRepository();
});

final kromaControllerProvider =
    NotifierProvider<KromaController, KromaAppState>(KromaController.new);

class KromaController extends Notifier<KromaAppState> {
  @visibleForTesting
  Player? debugPlayerOverride;
  @visibleForTesting
  LatestReleasesPopularityService? debugLatestPopularityServiceOverride;
  @visibleForTesting
  bool debugSkipBoot = false;
  @visibleForTesting
  void Function(String property, String value)? debugPropertySetter;
  @visibleForTesting
  Future<void> Function(String key, String value)? debugQualityPropertySetter;
  @visibleForTesting
  Future<void> Function()? debugWaitVideoPlatformOverride;
  @visibleForTesting
  Future<void> Function(Player player)? debugConfigureBaselineOverride;
  static const Duration _defaultDeferredLoadDelay = Duration(milliseconds: 16);
  static const Duration defaultPrewarmInitialDelay =
      Duration(milliseconds: 4000);
  static const Duration defaultPostSplashPrewarmDelay = Duration(seconds: 8);
  static const Duration defaultDailyEpgDelay = Duration(seconds: 25);
  static const Duration defaultTvNavQuietWindow = Duration(milliseconds: 2500);
  static const Duration defaultGroupKeyboardDebounce =
      Duration(milliseconds: 110);

  @visibleForTesting
  bool? debugUseMobileUiOverride;
  @visibleForTesting
  bool? debugIsDesktopOverride;
  @visibleForTesting
  Future<StreamMetrics> Function()? debugPollMetricsOverride;
  @visibleForTesting
  Duration debugDeferredLoadDelay = _defaultDeferredLoadDelay;
  @visibleForTesting
  Duration? debugPrewarmInitialDelayOverride;
  @visibleForTesting
  Duration? debugPostSplashPrewarmDelayOverride;
  @visibleForTesting
  Duration? debugPrewarmStepDelayOverride;
  @visibleForTesting
  Duration? debugTvNavQuietWindowOverride;
  @visibleForTesting
  Duration debugGroupKeyboardDebounce = defaultGroupKeyboardDebounce;
  @visibleForTesting
  Duration liveStartupWatchdogTimeout = const Duration(seconds: 14);
  @visibleForTesting
  bool debugEnableLiveStartupWatchdog = true;
  @visibleForTesting
  bool? debugForceAndroidSurfaceWait;

  bool get _isDesktopPlatform =>
      debugIsDesktopOverride ?? PlatformCapabilities.isDesktop;

  Duration get _effectiveDeferredLoadDelay {
    if (PlatformCapabilities.isAndroidTv &&
        debugDeferredLoadDelay == _defaultDeferredLoadDelay) {
      return const Duration(milliseconds: 250);
    }
    return debugDeferredLoadDelay;
  }

  Duration get _effectiveDailyEpgDelay {
    if (debugDeferredLoadDelay == _defaultDeferredLoadDelay) {
      return defaultDailyEpgDelay;
    }
    return debugDeferredLoadDelay;
  }

  Duration get _effectiveTvNavQuietWindow =>
      debugTvNavQuietWindowOverride ?? defaultTvNavQuietWindow;

  @visibleForTesting
  Duration get effectivePrewarmInitialDelayForTesting =>
      debugPrewarmInitialDelayOverride ?? defaultPrewarmInitialDelay;

  @visibleForTesting
  Duration get effectiveDailyEpgDelayForTesting => _effectiveDailyEpgDelay;

  late final Player player;
  late final VideoController videoController;
  bool get hasVideoController => _hasVideoController;
  final VideoQualityEngine _qualityEngine = VideoQualityEngine();

  final List<StreamSubscription<dynamic>> _subs = [];
  final Set<int> _enrichingMovieIds = {};
  final Set<int> _castAttemptedMovieIds = {};
  final Set<String> _enrichingSeriesNames = {};
  final Set<String> _castAttemptedSeriesNames = {};
  Timer? _metricsTimer;
  Timer? _initialMetricsTimer;
  Timer? _epgRefreshTimer;
  Timer? _reconnectTimer;
  Timer? _codecFallbackTimer;
  Timer? _liveStartupWatchdogTimer;
  Timer? _resumeSaveTimer;
  Timer? _toastTimer;
  Timer? _moviePeopleRefreshTimer;
  Timer? _seriesPeopleRefreshTimer;
  Timer? _enrichmentFlushTimer;
  Timer? _deferredEpgTimer;
  Timer? _deferredDailyEpgTimer;
  Timer? _deferredVodTimer;
  Timer? _homePrewarmTimer;
  Completer<void>? _homePrewarmWaitCompleter;
  Completer<void>? _fullscreenPlaybackResumeCompleter;
  Completer<void>? _startupGateResumeCompleter;
  bool _isStartupGateActive = false;
  int _prewarmGeneration = 0;
  bool _epgRefreshDeferredDuringPlayback = false;
  bool _dailyEpgDeferredDuringPlayback = false;
  DateTime? _deferredDailyEpgNowLocal;
  bool _deferredDailyEpgForceCheck = false;

  bool get _isFullscreenPlaybackActive =>
      state.hasActivePlayback && !state.isGuideOpen;

  @visibleForTesting
  bool get isEpgRefreshDeferredForTesting => _epgRefreshDeferredDuringPlayback;

  @visibleForTesting
  bool get isDailyEpgDeferredForTesting => _dailyEpgDeferredDuringPlayback;
  final Map<int, VodItem> _pendingEnrichedMovies = {};
  final Map<String, SeriesSummary> _pendingEnrichedSeries = {};
  int _creditsHydrationToken = 0;

  bool _isDisposed = false;
  bool _hasVideoController = false;
  Future<void>? _playerBaselineFuture;
  int _reloadToken = 0;
  bool _epgWindowLoaded = false;
  Future<void>? _epgWindowLoadInFlight;
  DateTime? _lastEpgWindowLoadedAtUtc;
  String? _lastAutoEpgAttemptDayKey;
  bool _autoEpgCheckInFlight = false;
  bool _vodCountsLoaded = false;
  bool _moviesHomeLiteLoaded = false;
  bool _moviesHomeLoaded = false;
  bool _moviesExplorerLoaded = false;
  bool _seriesHomeLiteLoaded = false;
  bool _seriesHomeLoaded = false;
  bool _seriesExplorerLoaded = false;
  final Set<String> _popularLatestHydratedKeys = {};

  LatestReleasesPopularityService get _latestPopularityService =>
      debugLatestPopularityServiceOverride ??
      LatestReleasesPopularityService.instance;
  bool _mobileMoviesTabActive = false;
  bool _mobileSeriesTabActive = false;
  bool _moviesExplorerRequested = false;
  bool _seriesExplorerRequested = false;
  int _moviesLoadSeq = 0;
  int _seriesLoadSeq = 0;
  Future<void>? _moviesLoadInFlight;
  Future<void>? _seriesLoadInFlight;
  int? _vodDataPlaylistId;

  bool get _isMobileUi =>
      debugUseMobileUiOverride ?? PlatformCapabilities.useMobileUi;

  /// Tracks which VOD explorer tab is active in the mobile shell so background
  /// syncs and playlist switches reload the visible explorer grid too.
  void setMobileVodTabActive({
    required bool movies,
    required bool series,
  }) {
    _mobileMoviesTabActive = movies;
    _mobileSeriesTabActive = series;
    if (movies) _moviesExplorerRequested = true;
    if (series) _seriesExplorerRequested = true;
  }

  int _reconnectAttempts = 0;
  int _swFallbackTriedEpoch = -1;
  String _lastAutoSignature = '';
  List<String> _activeShaders = const [];
  String _autoDecisionSummary = '';
  String _activeEnhancementMode = '';
  bool _tvEnhanceActive = false;
  int _tvFallbackEpoch = -1;
  bool _initialized = false;
  GuideFocusZone _lastLiveFocusZone = GuideFocusZone.channels;
  Channel? _epgReturnChannel;
  String? _epgReturnGroupKey;
  DateTime? _lastKeyboardNavAt;
  int _selectGroupToken = 0;
  int _inFlightGroupQueries = 0;
  Timer? _pendingGroupDebounceTimer;
  String? _pendingDebouncedGroupKey;
  int? _pendingDebouncedGroupToken;
  Future<void>? _activeGroupQueryFuture;
  int? _activeGroupQueryToken;
  bool _enterChannelsWhenGroupLoaded = false;
  final Map<String, List<Channel>> _groupChannelsCache = {};

  bool get _groupQueryInFlight => _inFlightGroupQueries > 0;

  bool get _hasPendingGroupLoadForSelected =>
      (_pendingGroupDebounceTimer?.isActive == true &&
          _pendingDebouncedGroupKey == state.selectedGroupKey &&
          _pendingDebouncedGroupToken == _selectGroupToken) ||
      (_groupQueryInFlight &&
          _activeGroupQueryFuture != null &&
          _activeGroupQueryToken == _selectGroupToken);

  void _cancelPendingGroupDebounce() {
    _pendingGroupDebounceTimer?.cancel();
    _pendingGroupDebounceTimer = null;
    _pendingDebouncedGroupKey = null;
    _pendingDebouncedGroupToken = null;
    _activeGroupQueryFuture = null;
    _activeGroupQueryToken = null;
    _enterChannelsWhenGroupLoaded = false;
  }

  Duration _tvNavRemainingQuietDuration() {
    final quietWindow = _effectiveTvNavQuietWindow;
    if (quietWindow <= Duration.zero) return Duration.zero;
    if (_pendingGroupDebounceTimer?.isActive == true || _groupQueryInFlight) {
      return const Duration(milliseconds: 150);
    }
    final lastNav = _lastKeyboardNavAt;
    if (lastNav != null &&
        state.activeSection == AppSection.live &&
        state.isGuideOpen) {
      final elapsed = DateTime.now().difference(lastNav);
      if (elapsed < quietWindow) {
        return quietWindow - elapsed;
      }
    }
    return Duration.zero;
  }

  String _groupCacheKey(int? playlistId, String groupKey) =>
      '${playlistId ?? "all"}|$groupKey';

  void _invalidateGroupChannelsCache([String? singleGroupKey]) {
    if (singleGroupKey == null) {
      _groupChannelsCache.clear();
      return;
    }
    _groupChannelsCache.removeWhere((k, _) => k.endsWith('|$singleGroupKey'));
  }

  // Per-stream track default enforcement (Castilian Spanish audio + subtitles OFF)
  int _streamLoadEpoch = 0;
  int _audioDefaultsAppliedEpoch = -1;
  int _subDefaultsAppliedEpoch = -1;
  int _userOverrodeAudioEpoch = -1;
  int _userOverrodeSubEpoch = -1;
  int _userTrackActionSeq = 0;
  int _chaptersCheckedEpoch = -1;
  late final EpisodeSegmentsService _segmentsService = EpisodeSegmentsService(
    readCache: (key) => _repo.getCachedEpisodeSegments(key),
    writeCache: (key, seg) => _repo.saveCachedEpisodeSegments(key, seg),
  );

  // Reliable VOD resume seek fallback once libmpv reports valid duration
  int? _pendingResumeVodId;
  int _pendingResumeSec = 0;
  final VodExtraHeaders _vodExtraHeaders = VodExtraHeaders();

  /// Returns true when a libmpv error log is a transient/recoverable decoder
  /// fallback or mid-GOP frame warning (e.g. hwdec falling back to swdec or
  /// live MPEG-TS tuning before the first IDR keyframe) that must NOT trigger
  /// Live TV reconnect loops or flash fatal banners while video recovers.
  static bool isTransientDecoderError(String rawError) {
    final e = rawError.toLowerCase();
    return e.contains('could not open codec') ||
        e.contains('hardware decoding') ||
        e.contains('hwdec') ||
        e.contains('mediacodec') ||
        e.contains('error while decoding frame') ||
        e.contains('error submitting packet to decoder') ||
        e.contains('invalid data found when processing input') ||
        e.contains('missing picture in access unit') ||
        e.contains('non-existing pps') ||
        (e.contains('sps') && e.contains('decode')) ||
        e.contains('no frame') ||
        e.contains('broken frame') ||
        e.contains('corrupt');
  }

  /// Returns true when an error indicates a genuine unreachable/dropped stream
  /// that merits automatic reconnection on Live TV.
  static bool isReconnectableStreamError(String rawError) {
    if (isTransientDecoderError(rawError)) return false;
    final e = rawError.toLowerCase();
    return e.contains('failed to open') ||
        e.contains('tcp:') ||
        e.contains('http') ||
        e.contains('tls') ||
        e.contains('ssl') ||
        e.contains('connection') ||
        e.contains('timed out') ||
        e.contains('timeout') ||
        e.contains('unreachable') ||
        e.contains('refused') ||
        e.contains('reset by peer') ||
        e.contains('end of file') ||
        e.contains('eof') ||
        e.contains('403') ||
        e.contains('404') ||
        e.contains('500') ||
        e.contains('502') ||
        e.contains('503') ||
        e.contains('504') ||
        e.contains('network') ||
        e.contains('io error');
  }

  /// Picks the best Spanish (Spain / Castilian) audio track, strictly preferring
  /// explicit Spain/Castilian labels over neutral Spanish, and neutral Spanish
  /// over Latin American Spanish. Returns null if no Spanish track is present.
  static AudioTrack? pickPreferredSpanishAudioTrack(List<AudioTrack> tracks) =>
      VodTrackMatcher.pickSpanishSpainAudioTrack(tracks);

  IptvRepository get _repo => ref.read(iptvRepositoryProvider);

  Future<void> _setPlayerProperty(String property, String value) async {
    final debug = debugPropertySetter;
    if (debug != null) {
      debug(property, value);
      return;
    }
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(property, value);
      } catch (e, st) {
        AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      }
    }
  }

  @override
  KromaAppState build() {
    if (!_initialized) {
      _initialized = true;
      player = debugPlayerOverride ??
          Player(
            configuration: PlayerConfiguration(
              title: AppConstants.appName,
              logLevel: MPVLogLevel.warn,
              bufferSize: PlatformCapabilities.isDesktop
                  ? 48 * 1024 * 1024
                  : 20 * 1024 * 1024,
            ),
          );
      if (debugSkipBoot) {
        _attachPlayerListeners();
        ref.onDispose(_disposeResources);
        return KromaAppState(isLoadingData: false);
      }
      if (debugWaitVideoPlatformOverride == null) {
        videoController = VideoController(
          player,
          configuration: PlatformCapabilities.isAndroid
              ? VideoControllerConfiguration(
                  enableHardwareAcceleration: true,
                  vo: PlatformCapabilities.androidVideoOutput,
                  hwdec: PlatformCapabilities.hwdecValue,
                )
              : const VideoControllerConfiguration(),
        );
        _hasVideoController = true;
      }
      _attachPlayerListeners();
      ref.onDispose(_disposeResources);
      Future.microtask(_boot);
    }
    return KromaAppState();
  }

  /// Ensures the native libmpv/video controller baseline is warmed up.
  /// Safe to call repeatedly; shares a single in-flight future.
  Future<void> ensurePlayerEngineReady() => _ensurePlayerEngineReady();

  Future<void> _ensurePlayerEngineReady() {
    final existing = _playerBaselineFuture;
    if (existing != null) return existing;
    final future = () async {
      try {
        final waitOverride = debugWaitVideoPlatformOverride;
        if (waitOverride != null) {
          await waitOverride().timeout(const Duration(seconds: 5));
        } else if (_hasVideoController) {
          await videoController.platform.future
              .timeout(const Duration(seconds: 5));
        }
      } catch (e, st) {
        AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      }
      if (_isDisposed) return;
      try {
        final baselineOverride = debugConfigureBaselineOverride;
        if (baselineOverride != null) {
          await baselineOverride(player);
        } else {
          await _qualityEngine.configurePlayerBaseline(
            player,
            isDesktopOverride: _isDesktopPlatform,
            propertySetterOverride: debugQualityPropertySetter,
          );
        }
      } catch (e, st) {
        AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      }
    }();
    _playerBaselineFuture = future;
    return future;
  }

  Future<void> _waitForPlayerBaselineReady() async {
    final future = _playerBaselineFuture;
    if (future == null) return;
    try {
      await future;
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
    }
  }

  Future<void> _boot() async {
    // Initialize the native video engine & mpv baseline in parallel so library
    // loading and first interactive paint never block on GPU/surface startup.
    unawaited(_ensurePlayerEngineReady());

    final bootData = await Future.wait<dynamic>([
      _repo.getSubtitleSettings(),
      SharedPreferences.getInstance(),
    ]);
    if (_isDisposed) return;

    final savedSubtitleSettings = bootData[0] as SubtitleSettings;
    final prefs = bootData[1] as SharedPreferences;
    final restoredPreset = videoQualityPresetFromStored(
      prefs.getString(_qualityPresetPrefKey),
    );
    state = state.copyWith(
      subtitleSettings: savedSubtitleSettings,
      activeQualityProfile: VideoQualityProfile.fromPreset(restoredPreset),
    );
    final savedPlId = prefs.getInt('kroma_active_playlist_id');
    await reloadLibrary(preferredPlaylistId: savedPlId);
    if (_isDisposed) return;

    _epgRefreshTimer = Timer.periodic(const Duration(seconds: 60), (_) async {
      await _refreshEpgMapsFromDb();
    });

    _metricsTimer = Timer.periodic(
      _isDesktopPlatform
          ? const Duration(milliseconds: 1200)
          : const Duration(seconds: 8),
      (_) => _pollMetricsAndAutoAdapt(),
    );

    _resumeSaveTimer = Timer.periodic(
      _isDesktopPlatform
          ? const Duration(seconds: 12)
          : const Duration(seconds: 30),
      (_) {
        if (!state.isGuideOpen && state.playingVod != null) {
          _persistActiveVodResume();
        }
      },
    );

    _scheduleHomeBackgroundPrewarm();
  }

  void _completeFullscreenPlaybackResumeWaiter() {
    final pending = _fullscreenPlaybackResumeCompleter;
    _fullscreenPlaybackResumeCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }

  bool _flushDeferredEpgRefreshIfEligible() {
    if (_isDisposed ||
        _isFullscreenPlaybackActive ||
        !_epgRefreshDeferredDuringPlayback ||
        !state.isGuideOpen ||
        state.activeSection == AppSection.movies ||
        state.activeSection == AppSection.series) {
      return false;
    }
    _epgRefreshDeferredDuringPlayback = false;
    unawaited(_refreshEpgMapsFromDb());
    return true;
  }

  void _onFullscreenPlaybackExited({bool allowDeferredEpgRefresh = true}) {
    if (_isDisposed || _isFullscreenPlaybackActive) return;

    _completeFullscreenPlaybackResumeWaiter();

    if (allowDeferredEpgRefresh) {
      _flushDeferredEpgRefreshIfEligible();
    }

    if (_dailyEpgDeferredDuringPlayback) {
      final deferredNowLocal = _deferredDailyEpgNowLocal;
      final deferredForce = _deferredDailyEpgForceCheck;
      _dailyEpgDeferredDuringPlayback = false;
      _deferredDailyEpgNowLocal = null;
      _deferredDailyEpgForceCheck = false;
      unawaited(
        maybeAutoRefreshDailyEpg(
          nowLocal: deferredNowLocal,
          forceCheck: deferredForce,
        ),
      );
    }
  }

  void _completeStartupGateResumeWaiter() {
    final pending = _startupGateResumeCompleter;
    _startupGateResumeCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }

  /// Coordinates staggered heavy background prewarm (`moviesFull`/`seriesFull`)
  /// with [KromaStartupGate] so full-catalog scans never contend with the splash
  /// preload or the user's initial Home navigation right after unlocking.
  void setStartupGateActive(bool active) {
    if (_isDisposed || _isStartupGateActive == active) return;
    _isStartupGateActive = active;
    if (active) {
      _homePrewarmTimer?.cancel();
      _homePrewarmTimer = null;
      return;
    }
    _completeStartupGateResumeWaiter();
    if (state.hasPlaylists) {
      final postSplashDelay = debugPostSplashPrewarmDelayOverride ??
          debugPrewarmInitialDelayOverride ??
          defaultPostSplashPrewarmDelay;
      _scheduleHomeBackgroundPrewarm(delayOverride: postSplashDelay);
    }
  }

  void _cancelHomePrewarm() {
    _prewarmGeneration++;
    _homePrewarmTimer?.cancel();
    _homePrewarmTimer = null;
    final pending = _homePrewarmWaitCompleter;
    _homePrewarmWaitCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
    _completeStartupGateResumeWaiter();
    _completeFullscreenPlaybackResumeWaiter();
  }

  /// Staggered background prewarm after initial Home startup so Live TV
  /// (30h EPG window), Movies, and Series are ready before switching tabs,
  /// without contending with first-frame startup, SQLite Live TV navigation,
  /// or video decoding.
  void _scheduleHomeBackgroundPrewarm({Duration? delayOverride}) {
    _cancelHomePrewarm();
    if (_isDisposed || !state.hasPlaylists || _isStartupGateActive) return;
    final expectedToken = _reloadToken;
    final expectedGen = _prewarmGeneration;
    final initialDelay = delayOverride ??
        debugPrewarmInitialDelayOverride ??
        defaultPrewarmInitialDelay;
    _homePrewarmTimer = Timer(initialDelay, () {
      _homePrewarmTimer = null;
      unawaited(_runStaggeredBackgroundPrewarm(expectedToken, expectedGen));
    });
  }

  @visibleForTesting
  void scheduleHomeBackgroundPrewarmForTesting() =>
      _scheduleHomeBackgroundPrewarm();

  Future<void> _runStaggeredBackgroundPrewarm(
    int expectedToken,
    int expectedGen,
  ) async {
    bool canContinue() =>
        !_isDisposed &&
        expectedToken == _reloadToken &&
        expectedGen == _prewarmGeneration &&
        state.hasPlaylists;

    if (!canContinue()) return;

    final stepDelay = debugPrewarmStepDelayOverride ??
        const Duration(milliseconds: 400);

    Future<bool> waitCancellable(Duration delay) async {
      if (!canContinue()) return false;
      if (delay <= Duration.zero) return true;
      final completer = Completer<void>();
      _homePrewarmWaitCompleter = completer;
      _homePrewarmTimer?.cancel();
      _homePrewarmTimer = Timer(delay, () {
        _homePrewarmTimer = null;
        if (_homePrewarmWaitCompleter == completer) {
          _homePrewarmWaitCompleter = null;
        }
        if (!completer.isCompleted) completer.complete();
      });
      await completer.future;
      return canContinue();
    }

    Future<bool> waitWhileStartupGateActive() async {
      while (canContinue() && _isStartupGateActive) {
        final existing = _startupGateResumeCompleter;
        final completer = (existing != null && !existing.isCompleted)
            ? existing
            : (_startupGateResumeCompleter = Completer<void>());
        await completer.future;
      }
      return canContinue();
    }

    Future<bool> waitWhileFullscreenPlayback() async {
      while (canContinue() && _isFullscreenPlaybackActive) {
        final existing = _fullscreenPlaybackResumeCompleter;
        final completer = (existing != null && !existing.isCompleted)
            ? existing
            : (_fullscreenPlaybackResumeCompleter = Completer<void>());
        await completer.future;
      }
      return canContinue();
    }

    Future<bool> waitUntilIdle() async {
      while (canContinue()) {
        if (_isStartupGateActive) {
          if (!await waitWhileStartupGateActive()) return false;
          continue;
        }
        if (_isFullscreenPlaybackActive) {
          if (!await waitWhileFullscreenPlayback()) return false;
          continue;
        }
        final remaining = _tvNavRemainingQuietDuration();
        if (remaining <= Duration.zero) return true;
        if (!await waitCancellable(remaining)) return false;
      }
      return false;
    }

    Future<bool> pauseBetweenSteps() async {
      if (!await waitCancellable(stepDelay)) return false;
      return waitUntilIdle();
    }

    if (!await waitUntilIdle()) return;

    // Step 1: 30h EPG window for Live TV (Desktop / Android TV)
    if (!_isMobileUi && !_epgWindowLoaded) {
      await ensureEpgWindowLoaded();
      if (!await pauseBetweenSteps()) return;
    }

    // Step 2: Full Movies home catalog (plus explorer list on Mobile)
    if (!await waitUntilIdle()) return;
    await ensureMoviesLoaded(
      includeExplorerList: _isMobileUi,
      silent: true,
      liteOnly: false,
    );
    if (!await pauseBetweenSteps()) return;

    // Step 3: Full Series home catalog (plus explorer list on Mobile)
    if (!await waitUntilIdle()) return;
    await ensureSeriesLoaded(
      includeExplorerList: _isMobileUi,
      silent: true,
      liteOnly: false,
    );
  }

  void _attachPlayerListeners() {
    _subs.add(
      player.stream.buffering.listen((buffering) {
        if (state.isBuffering != buffering) {
          state = state.copyWith(isBuffering: buffering);
        }
      }),
    );

    _subs.add(
      player.stream.playing.listen((playing) {
        if (playing) {
          _reconnectTimer?.cancel();
          final vp = player.state.videoParams;
          if (!player.state.buffering &&
              (((vp.w ?? 0) > 0 && (vp.h ?? 0) > 0) ||
                  player.state.position > Duration.zero)) {
            _cancelLiveStartupWatchdog();
          }
          if (state.vodPlaybackCompleted || !state.isPlaying) {
            state = state.copyWith(
              vodPlaybackCompleted: false,
              isPlaying: true,
            );
          }
          return;
        }
        if (!state.isGuideOpen && state.playingVod != null) {
          _persistActiveVodResume();
        }
        if (state.isPlaying != playing) {
          state = state.copyWith(isPlaying: playing);
        }
      }),
    );

    _subs.add(
      player.stream.videoParams.listen((params) {
        if ((params.w ?? 0) > 0 && (params.h ?? 0) > 0) {
          _reconnectAttempts = 0;
          _reconnectTimer?.cancel();
          _codecFallbackTimer?.cancel();
          _cancelLiveStartupWatchdog();
          if (state.errorMessage != null) {
            state = state.copyWith(clearError: true);
          }
        }
      }),
    );

    _subs.add(
      player.stream.completed.listen((completed) {
        if (completed && state.playingVod != null) {
          unawaited(_handleVodPlaybackCompleted());
        }
      }),
    );

    _subs.add(
      player.stream.position.listen((pos) {
        if (state.playingVod != null &&
            (pos.inSeconds - state.playbackPosition.inSeconds).abs() >= 1) {
          state = state.copyWith(playbackPosition: pos);
        }
        if (pos >= const Duration(seconds: 2) &&
            state.playingChannel != null) {
          _cancelLiveStartupWatchdog();
          if (_reconnectAttempts > 0 || state.errorMessage != null) {
            _reconnectAttempts = 0;
            _reconnectTimer?.cancel();
            _codecFallbackTimer?.cancel();
            if (state.errorMessage != null) {
              state = state.copyWith(clearError: true);
            }
          }
        }
      }),
    );

    _subs.add(
      player.stream.duration.listen((dur) {
        if (state.playingVod != null && dur != state.playbackDuration) {
          state = state.copyWith(playbackDuration: dur);
          if (dur > Duration.zero &&
              state.playingVod!.contentType == MediaContentType.series &&
              _chaptersCheckedEpoch != _streamLoadEpoch) {
            _chaptersCheckedEpoch = _streamLoadEpoch;
            unawaited(_tryMergeEmbeddedChapters(_streamLoadEpoch, dur));
          }
        }
        // Fallback seek if the IPTV stream ignored mpv's initial `start` option until demuxed
        final pendingId = _pendingResumeVodId;
        if (pendingId != null &&
            state.playingVod?.id == pendingId &&
            dur > Duration.zero &&
            _pendingResumeSec >= 10) {
          final targetSec = _pendingResumeSec;
          _pendingResumeVodId = null;
          _pendingResumeSec = 0;
          final curSec = player.state.position.inSeconds;
          if (curSec < targetSec - 6 && targetSec < dur.inSeconds - 10) {
            player.seek(Duration(seconds: targetSec));
            state = state.copyWith(
              playbackPosition: Duration(seconds: targetSec),
            );
          }
        }
      }),
    );

    _subs.add(
      player.stream.tracks.listen((tracks) {
        if (state.availableTracks != tracks) {
          state = state.copyWith(availableTracks: tracks);
        }
        _applyDefaultLanguageAndSubtitles(tracks);
      }),
    );

    _subs.add(
      player.stream.track.listen((track) {
        if (state.activeTrack != track) {
          state = state.copyWith(activeTrack: track);
        }
      }),
    );

    _subs.add(
      player.stream.error.listen((err) {
        final msg = err.trim();
        if (msg.isEmpty) return;

        // Recoverable decoder fallback or mid-GOP MPEG-TS frame warning:
        // do not flash fatal errors or enter a Live TV reconnect loop.
        if (isTransientDecoderError(msg)) {
          _handleTransientCodecError(msg);
          return;
        }

        _cancelLiveStartupWatchdog();
        state = state.copyWith(errorMessage: msg);
        if (state.playingChannel != null && isReconnectableStreamError(msg)) {
          _scheduleAutoReconnect();
        }
      }),
    );
  }

  Future<void> _applyDefaultLanguageAndSubtitles(Tracks tracks) async {
    final epoch = _streamLoadEpoch;
    if (epoch == 0) return;

    final realSubs = VodTrackMatcher.realSubtitleTracks(tracks.subtitle);
    final realAudio = VodTrackMatcher.realAudioTracks(tracks.audio);
    final playingVod = state.playingVod;

    if (playingVod != null) {
      final pref = playingVod.contentType == MediaContentType.series
          ? state.activeSeriesAudioPref
          : null;
      final selection = pref != null
          ? VodTrackMatcher.resolveForSeriesPref(pref, tracks)
          : VodTrackMatcher.resolveForPreset(
              VodAudioSubtitlePreset.spanishSpainNoSubs,
              tracks,
            );

      final canLockSub = VodTrackMatcher.canLockAutoSubtitleSelection(
        seriesPref: pref,
        tracks: tracks,
        selection: selection,
      );

      if (_subDefaultsAppliedEpoch != epoch &&
          _userOverrodeSubEpoch != epoch &&
          canLockSub) {
        _subDefaultsAppliedEpoch = epoch;
        if (epoch == _streamLoadEpoch && _userOverrodeSubEpoch != epoch) {
          // Apply once per stream load epoch so both explicit saved subtitle
          // preferences and IPTV default 'no' subs are enforced deterministically.
          try {
            await player.setSubtitleTrack(selection.subtitle);
          } catch (e, st) {
            AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
          }
        }
      }

      if (_audioDefaultsAppliedEpoch != epoch &&
          _userOverrodeAudioEpoch != epoch &&
          realAudio.isNotEmpty) {
        _audioDefaultsAppliedEpoch = epoch;
        final allowLatinoManual = pref != null && pref.preset == null;
        var targetAudio = selection.audio;
        if (targetAudio == null &&
            !allowLatinoManual &&
            (VodTrackMatcher.isLatinoAudioTrack(player.state.track.audio) ||
                realAudio.any(VodTrackMatcher.isLatinoAudioTrack))) {
          targetAudio =
              VodTrackMatcher.pickNonLatinoFallbackAudioTrack(realAudio);
        }
        if (targetAudio != null &&
            epoch == _streamLoadEpoch &&
            _userOverrodeAudioEpoch != epoch &&
            player.state.track.audio.id != targetAudio.id) {
          try {
            await player.setAudioTrack(targetAudio);
          } catch (e, st) {
            AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
          }
        }
      }
      return;
    }

    // Live TV defaults: subtitles OFF + Español (España / Castellano)
    if (_subDefaultsAppliedEpoch != epoch &&
        _userOverrodeSubEpoch != epoch &&
        realSubs.isNotEmpty) {
      _subDefaultsAppliedEpoch = epoch;
      if (epoch == _streamLoadEpoch && _userOverrodeSubEpoch != epoch) {
        try {
          await player.setSubtitleTrack(SubtitleTrack.no());
        } catch (e, st) {
          AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
        }
      }
    }

    if (_audioDefaultsAppliedEpoch != epoch &&
        _userOverrodeAudioEpoch != epoch &&
        realAudio.isNotEmpty) {
      _audioDefaultsAppliedEpoch = epoch;
      var preferred = pickPreferredSpanishAudioTrack(realAudio);
      if (preferred == null &&
          (VodTrackMatcher.isLatinoAudioTrack(player.state.track.audio) ||
              realAudio.any(VodTrackMatcher.isLatinoAudioTrack))) {
        preferred = VodTrackMatcher.pickNonLatinoFallbackAudioTrack(realAudio);
      }
      if (preferred != null &&
          epoch == _streamLoadEpoch &&
          _userOverrodeAudioEpoch != epoch &&
          player.state.track.audio.id != preferred.id) {
        try {
          await player.setAudioTrack(preferred);
        } catch (e, st) {
          AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
        }
      }
    }
  }

  @visibleForTesting
  Future<void> applyDefaultLanguageAndSubtitlesForTesting(
    Tracks tracks, {
    int epoch = 1,
  }) async {
    _streamLoadEpoch = epoch;
    _audioDefaultsAppliedEpoch = 0;
    _subDefaultsAppliedEpoch = 0;
    _userOverrodeAudioEpoch = 0;
    _userOverrodeSubEpoch = 0;
    await _applyDefaultLanguageAndSubtitles(tracks);
  }

  Future<void> _refreshEpgMapsFromDb({
    DateTime? nowUtc,
    bool forceRefresh = false,
  }) async {
    if (_isDisposed) return;
    if (!forceRefresh && _isFullscreenPlaybackActive) {
      _epgRefreshDeferredDuringPlayback = true;
      return;
    }
    if (!forceRefresh &&
        (!state.isGuideOpen ||
            state.activeSection == AppSection.movies ||
            state.activeSection == AppSection.series)) {
      return;
    }

    final now = (nowUtc ?? DateTime.now()).toUtc();
    final shouldRefreshWindow = !_isMobileUi &&
        state.activeSection == AppSection.live &&
        state.isGuideOpen &&
        (forceRefresh ||
            _lastEpgWindowLoadedAtUtc == null ||
            now.difference(_lastEpgWindowLoadedAtUtc!) >=
                const Duration(minutes: 5));

    if (shouldRefreshWindow) {
      final fromUtc = now.subtract(const Duration(hours: 2));
      final toUtc = now.add(const Duration(hours: 28));
      final results = await Future.wait([
        _repo.getNowPlayingMap(),
        _repo.getEpgWindowMap(fromUtc, toUtc),
      ]);
      if (_isDisposed) return;
      _epgWindowLoaded = true;
      _lastEpgWindowLoadedAtUtc = now;
      state = state.copyWith(
        nowPlayingEpg: results[0] as Map<String, EpgProgram>,
        epgWindowMap: results[1] as Map<String, List<EpgProgram>>,
      );
      return;
    }

    final nowMap = await _repo.getNowPlayingMap();
    if (_isDisposed) return;
    if (forceRefresh) {
      _epgWindowLoaded = false;
      _lastEpgWindowLoadedAtUtc = null;
    }
    state = state.copyWith(nowPlayingEpg: nowMap);
  }

  @visibleForTesting
  Future<void> refreshEpgMapsFromDbForTesting({DateTime? nowUtc}) =>
      _refreshEpgMapsFromDb(nowUtc: nowUtc);

  List<Channel> _applySort(List<Channel> list, ChannelSortMode mode) {
    if (mode == ChannelSortMode.number) {
      var alreadySorted = true;
      for (var i = 1; i < list.length; i++) {
        if (list[i - 1].channelNumber > list[i].channelNumber) {
          alreadySorted = false;
          break;
        }
      }
      if (alreadySorted) return list;
    }
    final copy = [...list];
    switch (mode) {
      case ChannelSortMode.number:
        copy.sort((a, b) => a.channelNumber.compareTo(b.channelNumber));
      case ChannelSortMode.nameAsc:
        copy.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case ChannelSortMode.favoritesFirst:
        copy.sort((a, b) {
          if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
          return a.channelNumber.compareTo(b.channelNumber);
        });
    }
    return copy;
  }

  Future<void> selectPlaylist(int? playlistId) async {
    final prefs = await SharedPreferences.getInstance();
    if (playlistId == null) {
      await prefs.remove('kroma_active_playlist_id');
    } else {
      await prefs.setInt('kroma_active_playlist_id', playlistId);
    }
    await reloadLibrary(
      autoSelectFirstGroup: true,
      preferredPlaylistId: playlistId,
      forceExplicitPlaylistId: true,
    );
    final pl = state.activePlaylist;
    showToast(
      pl != null ? 'Lista activa: ${pl.name}' : 'Mostrando todas las listas',
    );
  }

  Future<void> reloadLibrary({
    bool autoSelectFirstGroup = false,
    int? preferredPlaylistId,
    bool forceExplicitPlaylistId = false,
    bool silent = false,
  }) async {
    final reloadToken = ++_reloadToken;
    final groupTokenAtStart = _selectGroupToken;
    _deferredEpgTimer?.cancel();
    _deferredDailyEpgTimer?.cancel();
    _deferredVodTimer?.cancel();
    _epgRefreshDeferredDuringPlayback = false;
    _dailyEpgDeferredDuringPlayback = false;
    _deferredDailyEpgNowLocal = null;
    _deferredDailyEpgForceCheck = false;
    _epgWindowLoadInFlight = null;
    _epgReturnChannel = null;
    _epgReturnGroupKey = null;
    _cancelHomePrewarm();
    _cancelPendingGroupDebounce();
    _invalidateGroupChannelsCache();

    if (!silent) {
      state = state.copyWith(isLoadingData: true);
    }

    final playlists = await _repo.getPlaylists();
    if (_isDisposed || reloadToken != _reloadToken) return;

    int? resolvedPlId = forceExplicitPlaylistId
        ? preferredPlaylistId
        : (preferredPlaylistId ?? state.activePlaylistId);
    if (playlists.isEmpty) {
      resolvedPlId = null;
    } else if (resolvedPlId != null &&
        !playlists.any((p) => p.id == resolvedPlId)) {
      resolvedPlId = playlists.first.id;
    } else if (!forceExplicitPlaylistId &&
        resolvedPlId == null &&
        playlists.length == 1) {
      resolvedPlId = playlists.first.id;
    }

    final requestedGroup = autoSelectFirstGroup
        ? AppConstants.groupAll
        : state.selectedGroupKey;

    // Critical path: load ONLY what is needed for immediate Live TV / Shell
    // interactivity (groups, active group channels, now-playing EPG, recents).
    final critical = await Future.wait<dynamic>([
      _repo.getGroupSummaries(
        includeHidden: state.showHiddenGroups,
        playlistId: resolvedPlId,
      ),
      _repo.getNowPlayingMap(),
      _repo.getChannelsForGroup(requestedGroup, playlistId: resolvedPlId),
      _repo.getChannelsForGroup(
        AppConstants.groupRecents,
        playlistId: resolvedPlId,
      ),
    ]);
    if (_isDisposed || reloadToken != _reloadToken) return;

    final groups = critical[0] as List<ChannelGroupSummary>;
    final nowMap = critical[1] as Map<String, EpgProgram>;
    var rawChannels = critical[2] as List<Channel>;
    final recentChannels = (critical[3] as List<Channel>).take(12).toList();

    var selectedGroup = requestedGroup;
    final groupKeys = groups.map((g) => g.key).toSet();
    // If the user switched to another IPTV category while a silent background
    // reload was in flight, respect their newly chosen category instead of
    // snapping them back to the old one.
    if (silent &&
        !autoSelectFirstGroup &&
        _selectGroupToken != groupTokenAtStart &&
        groupKeys.contains(state.selectedGroupKey) &&
        state.selectedGroupKey != selectedGroup) {
      selectedGroup = state.selectedGroupKey;
      rawChannels = await _repo.getChannelsForGroup(
        selectedGroup,
        playlistId: resolvedPlId,
      );
      if (_isDisposed || reloadToken != _reloadToken) return;
    } else if (!groupKeys.contains(selectedGroup)) {
      selectedGroup = AppConstants.groupAll;
      rawChannels = await _repo.getChannelsForGroup(
        selectedGroup,
        playlistId: resolvedPlId,
      );
      if (_isDisposed || reloadToken != _reloadToken) return;
    }

    final channels = _applySort(rawChannels, state.sortMode);
    _groupChannelsCache[_groupCacheKey(resolvedPlId, selectedGroup)] = channels;
    _groupChannelsCache[_groupCacheKey(resolvedPlId, AppConstants.groupRecents)] =
        recentChannels;

    Channel? highlighted = state.highlightedChannel;
    if (highlighted == null && channels.isNotEmpty) {
      highlighted = channels.first;
    } else if (highlighted != null &&
        !channels.any((c) => c.id == highlighted!.id) &&
        channels.isNotEmpty) {
      highlighted = channels.first;
    } else if (channels.isEmpty) {
      highlighted = null;
    }

    final liveProg = highlighted != null
        ? AppDatabase.lookupLiveProgram(highlighted, nowMap)
        : null;

    final playlistChanged = resolvedPlId != _vodDataPlaylistId;
    final shouldClearVodNow =
        playlists.isEmpty || (playlistChanged && !silent) || autoSelectFirstGroup;
    final includeMoviesExplorer = playlists.isNotEmpty &&
        (_isMobileUi
            ? (_mobileMoviesTabActive ||
                _moviesExplorerLoaded ||
                _moviesExplorerRequested)
            : (!autoSelectFirstGroup &&
                (state.movieExplorerOpen || _moviesExplorerLoaded)));
    final includeSeriesExplorer = playlists.isNotEmpty &&
        (_isMobileUi
            ? (_mobileSeriesTabActive ||
                _seriesExplorerLoaded ||
                _seriesExplorerRequested)
            : (!autoSelectFirstGroup &&
                (state.seriesExplorerOpen || _seriesExplorerLoaded)));
    final willLoadMoviesImmediately = playlists.isNotEmpty &&
        (_isMobileUi || state.activeSection == AppSection.movies);
    final willLoadSeriesImmediately = playlists.isNotEmpty &&
        (_isMobileUi || state.activeSection == AppSection.series);
    final showMoviesSpinner = willLoadMoviesImmediately &&
        ((!silent &&
                (shouldClearVodNow ||
                    state.movieHomeData.isEmpty ||
                    (includeMoviesExplorer && state.visibleMovies.isEmpty))) ||
            (silent &&
                includeMoviesExplorer &&
                state.visibleMovies.isEmpty));
    final showSeriesSpinner = willLoadSeriesImmediately &&
        ((!silent &&
                (shouldClearVodNow ||
                    state.seriesHomeData.isEmpty ||
                    (includeSeriesExplorer && state.visibleSeries.isEmpty))) ||
            (silent &&
                includeSeriesExplorer &&
                state.visibleSeries.isEmpty));

    final preserveEpgWindow =
        silent && !playlistChanged && playlists.isNotEmpty && _epgWindowLoaded;
    if (!preserveEpgWindow) {
      _epgWindowLoaded = false;
      _lastEpgWindowLoadedAtUtc = null;
    }
    _vodCountsLoaded = false;
    _moviesHomeLiteLoaded = false;
    _moviesHomeLoaded = false;
    _moviesExplorerLoaded = false;
    _seriesHomeLiteLoaded = false;
    _seriesHomeLoaded = false;
    _seriesExplorerLoaded = false;
    if (!silent || playlistChanged || playlists.isEmpty) {
      _popularLatestHydratedKeys.clear();
    }
    if (playlists.isEmpty) {
      if (!_mobileMoviesTabActive) _moviesExplorerRequested = false;
      if (!_mobileSeriesTabActive) _seriesExplorerRequested = false;
    }
    _moviesLoadInFlight = null;
    _seriesLoadInFlight = null;
    _vodDataPlaylistId = resolvedPlId;

    state = state.copyWith(
      playlists: playlists,
      activePlaylistId: resolvedPlId,
      clearActivePlaylistId: resolvedPlId == null,
      groups: groups,
      selectedGroupKey: selectedGroup,
      visibleChannels: channels,
      recentChannels: recentChannels,
      highlightedChannel: highlighted,
      clearHighlightedChannel: highlighted == null,
      selectedProgram: liveProg,
      clearSelectedProgram: liveProg == null,
      nowPlayingEpg: nowMap,
      epgWindowMap: playlists.isEmpty ? const {} : null,
      moviesTotalCount: (playlists.isEmpty || (playlistChanged && !silent)) ? 0 : null,
      seriesTotalCount: (playlists.isEmpty || (playlistChanged && !silent)) ? 0 : null,
      movieHomeData: shouldClearVodNow ? const VodHomeData() : null,
      seriesHomeData: shouldClearVodNow ? const VodHomeData() : null,
      movieExplorerOpen: autoSelectFirstGroup ? false : state.movieExplorerOpen,
      clearMoviePlatformFilter: autoSelectFirstGroup,
      clearMovieGenreFilter: autoSelectFirstGroup,
      clearMovieDecadeFilter: autoSelectFirstGroup,
      clearMoviePersonFilter: autoSelectFirstGroup,
      movieOnlyFavorites: autoSelectFirstGroup ? false : state.movieOnlyFavorites,
      movieSearchQuery: autoSelectFirstGroup ? '' : state.movieSearchQuery,
      seriesExplorerOpen: autoSelectFirstGroup ? false : state.seriesExplorerOpen,
      clearSeriesPlatformFilter: autoSelectFirstGroup,
      clearSeriesGenreFilter: autoSelectFirstGroup,
      clearSeriesDecadeFilter: autoSelectFirstGroup,
      clearSeriesPersonFilter: autoSelectFirstGroup,
      seriesOnlyFavorites: autoSelectFirstGroup ? false : state.seriesOnlyFavorites,
      seriesSearchQuery: autoSelectFirstGroup ? '' : state.seriesSearchQuery,
      movieGroups: shouldClearVodNow ? const [] : null,
      selectedMovieGroupKey:
          autoSelectFirstGroup ? AppConstants.vodGroupAll : null,
      visibleMovies: shouldClearVodNow ? const [] : null,
      seriesGroups: shouldClearVodNow ? const [] : null,
      selectedSeriesGroupKey:
          autoSelectFirstGroup ? AppConstants.vodGroupAll : null,
      visibleSeries: shouldClearVodNow ? const [] : null,
      isLoadingMovies: showMoviesSpinner,
      isLoadingSeries: showSeriesSpinner,
      isLoadingData: false,
    );

    if (playlists.isEmpty) return;

    // Defer the heavy 30h EPG window strictly on demand for Live TV with the
    // guide open, so Mobile Home and other tabs never marshal 30h of EPG at boot.
    final deferredDelay = _effectiveDeferredLoadDelay;
    if (!preserveEpgWindow &&
        !_isMobileUi &&
        state.activeSection == AppSection.live &&
        state.isGuideOpen) {
      _deferredEpgTimer = Timer(deferredDelay, () {
        unawaited(_loadEpgWindowDeferred(reloadToken));
      });
    }

    _deferredVodTimer = Timer(deferredDelay, () {
      unawaited(
        _runPostReloadVodTasks(
          reloadToken,
          resolvedPlId,
          silent: silent,
          includeMoviesExplorer: includeMoviesExplorer,
          includeSeriesExplorer: includeSeriesExplorer,
        ),
      );
    });

    final hasConfiguredEpg = playlists.any(
      (p) => p.epgUrl != null && p.epgUrl!.trim().isNotEmpty,
    );
    if (hasConfiguredEpg) {
      _scheduleDeferredDailyEpg(reloadToken, _effectiveDailyEpgDelay);
    }
  }

  void _scheduleDeferredDailyEpg(int expectedToken, Duration delay) {
    _deferredDailyEpgTimer?.cancel();
    _deferredDailyEpgTimer = Timer(delay, () {
      _deferredDailyEpgTimer = null;
      if (_isDisposed || expectedToken != _reloadToken) return;
      final tvWait = _tvNavRemainingQuietDuration();
      if (tvWait > Duration.zero) {
        _scheduleDeferredDailyEpg(expectedToken, tvWait);
        return;
      }
      unawaited(maybeAutoRefreshDailyEpg());
    });
  }

  Future<void> _loadEpgWindowDeferred(int expectedToken) {
    if (_isDisposed || expectedToken != _reloadToken) {
      return Future<void>.value();
    }
    final existing = _epgWindowLoadInFlight;
    if (existing != null) return existing;
    late final Future<void> future;
    future = () async {
      try {
        final nowUtc = DateTime.now().toUtc();
        final windowMap = await _repo.getEpgWindowMap(
          nowUtc.subtract(const Duration(hours: 2)),
          nowUtc.add(const Duration(hours: 28)),
        );
        if (_isDisposed || expectedToken != _reloadToken) return;
        _epgWindowLoaded = true;
        _lastEpgWindowLoadedAtUtc = nowUtc;

        EpgProgram? updatedProgram;
        if (state.selectedProgram == null && state.highlightedChannel != null) {
          final list = AppDatabase.lookupChannelPrograms(
            state.highlightedChannel!,
            windowMap,
          );
          if (list.isNotEmpty) {
            updatedProgram = list.first;
          }
        }
        state = state.copyWith(
          epgWindowMap: windowMap,
          selectedProgram: updatedProgram,
        );
      } finally {
        if (identical(_epgWindowLoadInFlight, future)) {
          _epgWindowLoadInFlight = null;
        }
      }
    }();
    _epgWindowLoadInFlight = future;
    return future;
  }

  Future<void> ensureEpgWindowLoaded() async {
    if (_epgWindowLoaded || _isDisposed) return;
    _deferredEpgTimer?.cancel();
    await _loadEpgWindowDeferred(_reloadToken);
  }

  Future<void> _runPostReloadVodTasks(
    int expectedToken,
    int? playlistId, {
    required bool silent,
    bool includeMoviesExplorer = false,
    bool includeSeriesExplorer = false,
  }) async {
    if (_isDisposed || expectedToken != _reloadToken) return;

    // Mobile Home tab displays daily top movies/series & Continue Watching, so
    // hydrate VOD home data in the background right after the first frame.
    // When the user is on Movies/Series or already opened an explorer tab,
    // also reload the unified explorer list so visibleMovies/visibleSeries
    // never stay stuck empty after a sync or playlist switch.
    if (_isMobileUi) {
      final moviesFull = includeMoviesExplorer ||
          _mobileMoviesTabActive ||
          _moviesExplorerRequested;
      final seriesFull = includeSeriesExplorer ||
          _mobileSeriesTabActive ||
          _seriesExplorerRequested;
      await Future.wait([
        ensureMoviesLoaded(
          includeExplorerList: moviesFull,
          silent: silent,
          liteOnly: !moviesFull,
        ),
        ensureSeriesLoaded(
          includeExplorerList: seriesFull,
          silent: silent,
          liteOnly: !seriesFull,
        ),
      ]);
      return;
    }

    // TV / Desktop: only load the active VOD tab immediately; when on Home,
    // hydrate lightweight Home shelves; when on Live TV, keep heavy VOD queries
    // lazy until the user switches to Movies/Series.
    if (state.activeSection == AppSection.home) {
      await Future.wait([
        ensureMoviesLoaded(
          includeExplorerList: false,
          silent: silent,
          liteOnly: true,
        ),
        ensureSeriesLoaded(
          includeExplorerList: false,
          silent: silent,
          liteOnly: true,
        ),
      ]);
      return;
    }
    if (state.activeSection == AppSection.movies) {
      await ensureMoviesLoaded(
        includeExplorerList: state.movieExplorerOpen || includeMoviesExplorer,
        silent: silent,
      );
      return;
    }
    if (state.activeSection == AppSection.series) {
      await ensureSeriesLoaded(
        includeExplorerList: state.seriesExplorerOpen || includeSeriesExplorer,
        silent: silent,
      );
      return;
    }

    // On Live TV, only check lightweight counts in background to trigger
    // legacy M3U->Xtream VOD hydration or movie credits backfill if applicable.
    final (moviesCount, seriesCount) =
        await _repo.getVodCounts(playlistId: playlistId);
    if (_isDisposed || expectedToken != _reloadToken) return;
    _vodCountsLoaded = true;
    state = state.copyWith(
      moviesTotalCount: moviesCount,
      seriesTotalCount: seriesCount,
    );

    if (moviesCount == 0 && seriesCount == 0 && state.playlists.isNotEmpty) {
      unawaited(_autoHydrateExistingPlaylistsVod(state.playlists, playlistId));
    } else if (moviesCount > 0) {
      unawaited(_scheduleBackgroundCreditsHydration(playlistId));
    }
  }

  /// Lazily loads Movies home data (and optionally unified explorer items) on
  /// demand, deduplicating concurrent requests and guarding against stale
  /// playlist/reload switches. When [liteOnly] is true, runs the lightweight
  /// 2-query Home summary and transparently upgrades to full when Movies opens.
  Future<void> ensureMoviesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    if (_isDisposed) return;
    if (includeExplorerList) {
      _moviesExplorerRequested = true;
    }
    bool hasHomeForMode() =>
        liteOnly ? (_moviesHomeLoaded || _moviesHomeLiteLoaded) : _moviesHomeLoaded;

    var plId = state.activePlaylistId;
    final todayKey = VodTaxonomy.dailyDateKey(DateTime.now());
    var needsHome = forceRefresh ||
        !hasHomeForMode() ||
        _vodDataPlaylistId != plId ||
        _moviesHomeDayKey != todayKey;
    var needsExplorer = includeExplorerList &&
        (forceRefresh ||
            !_moviesExplorerLoaded ||
            _vodDataPlaylistId != plId);
    if (!needsHome && !needsExplorer) return;

    final existing = _moviesLoadInFlight;
    if (existing != null && !forceRefresh) {
      await existing;
      if (_isDisposed) return;
      plId = state.activePlaylistId;
      needsHome = !hasHomeForMode() ||
          _vodDataPlaylistId != plId ||
          _moviesHomeDayKey != todayKey;
      needsExplorer = includeExplorerList &&
          (!_moviesExplorerLoaded || _vodDataPlaylistId != plId);
      if (!needsHome && !needsExplorer) return;
    }

    final token = _reloadToken;
    final reqSeq = ++_moviesLoadSeq;
    final showSpinner = !silent &&
        !state.isLoadingMovies &&
        ((needsHome && state.movieHomeData.isEmpty) ||
            (needsExplorer && state.visibleMovies.isEmpty));
    if (showSpinner) {
      state = state.copyWith(isLoadingMovies: true);
    }

    final future = () async {
      try {
        final fetchCounts = !_vodCountsLoaded || forceRefresh;
        final futures = <Future<dynamic>>[
          if (fetchCounts) _repo.getVodCounts(playlistId: plId),
          if (needsHome)
            liteOnly
                ? _repo.getVodHomeDataLite(
                    MediaContentType.movie,
                    playlistId: plId,
                  )
                : _repo.getVodHomeData(
                    MediaContentType.movie,
                    playlistId: plId,
                  ),
          if (needsExplorer)
            _repo.queryUnifiedMovies(
              playlistId: plId,
              platform: state.moviePlatformFilter,
              genre: state.movieGenreFilter,
              decadeId: state.movieDecadeFilter,
              person: state.moviePersonFilter,
              onlyFavorites: state.movieOnlyFavorites,
              searchQuery: state.movieSearchQuery,
              sortMode: state.movieSortMode,
            ),
        ];
        final results = await Future.wait<dynamic>(futures);
        if (_isDisposed ||
            token != _reloadToken ||
            state.activePlaylistId != plId ||
            reqSeq != _moviesLoadSeq) {
          return;
        }
        var i = 0;
        int? mCnt;
        int? sCnt;
        if (fetchCounts) {
          final counts = results[i++] as (int, int);
          mCnt = counts.$1;
          sCnt = counts.$2;
          _vodCountsLoaded = true;
        }
        VodHomeData? home;
        if (needsHome) {
          home = results[i++] as VodHomeData;
          if (!liteOnly &&
              !forceRefresh &&
              _moviesHomeLiteLoaded &&
              !_moviesHomeLoaded &&
              _moviesHomeDayKey == todayKey &&
              _vodDataPlaylistId == plId &&
              state.movieHomeData.topMovies.isNotEmpty) {
            home = home.withPreservedDailyTop(
              heroMovies: state.movieHomeData.heroMovies.isNotEmpty
                  ? state.movieHomeData.heroMovies
                  : null,
              topMovies: state.movieHomeData.topMovies,
            );
          }
          _moviesHomeLiteLoaded = true;
          if (!liteOnly) {
            _moviesHomeLoaded = true;
          } else if (forceRefresh) {
            _moviesHomeLoaded = false;
          }
          _moviesHomeDayKey = todayKey;
        }
        List<VodItem>? movies;
        if (needsExplorer) {
          movies = results[i++] as List<VodItem>;
          _moviesExplorerLoaded = true;
        }
        _vodDataPlaylistId = plId;
        state = state.copyWith(
          moviesTotalCount: mCnt,
          seriesTotalCount: sCnt,
          movieHomeData: home,
          visibleMovies: movies,
          isLoadingMovies: false,
        );
        if (needsHome && !liteOnly && home != null) {
          final hasMovies = (mCnt ?? state.moviesTotalCount) > 0 ||
              home.latestQualityMovies.isNotEmpty ||
              home.topMovies.isNotEmpty;
          if (hasMovies) {
            unawaited(
              _hydratePopularLatestReleases(
                MediaContentType.movie,
                plId,
                token,
                todayKey,
                forceRefresh: forceRefresh,
              ),
            );
          }
        }
        if (mCnt != null && sCnt != null) {
          if (mCnt == 0 && sCnt == 0 && state.playlists.isNotEmpty) {
            unawaited(_autoHydrateExistingPlaylistsVod(state.playlists, plId));
          } else if (mCnt > 0) {
            unawaited(_scheduleBackgroundCreditsHydration(plId));
          }
        }
      } finally {
        if (!_isDisposed &&
            token == _reloadToken &&
            state.activePlaylistId == plId &&
            reqSeq == _moviesLoadSeq &&
            state.isLoadingMovies) {
          state = state.copyWith(isLoadingMovies: false);
        }
      }
    }();
    _moviesLoadInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_moviesLoadInFlight, future)) {
        _moviesLoadInFlight = null;
      }
    }
  }

  /// Lazily loads Series home data (and optionally unified explorer items) on
  /// demand, deduplicating concurrent requests and guarding against stale
  /// playlist/reload switches. When [liteOnly] is true, runs the lightweight
  /// 2-query Home summary and transparently upgrades to full when Series opens.
  Future<void> ensureSeriesLoaded({
    bool includeExplorerList = false,
    bool forceRefresh = false,
    bool silent = false,
    bool liteOnly = false,
  }) async {
    if (_isDisposed) return;
    if (includeExplorerList) {
      _seriesExplorerRequested = true;
    }
    bool hasHomeForMode() =>
        liteOnly ? (_seriesHomeLoaded || _seriesHomeLiteLoaded) : _seriesHomeLoaded;

    var plId = state.activePlaylistId;
    final todayKey = VodTaxonomy.dailyDateKey(DateTime.now());
    var needsHome = forceRefresh ||
        !hasHomeForMode() ||
        _vodDataPlaylistId != plId ||
        _seriesHomeDayKey != todayKey;
    var needsExplorer = includeExplorerList &&
        (forceRefresh ||
            !_seriesExplorerLoaded ||
            _vodDataPlaylistId != plId);
    if (!needsHome && !needsExplorer) return;

    final existing = _seriesLoadInFlight;
    if (existing != null && !forceRefresh) {
      await existing;
      if (_isDisposed) return;
      plId = state.activePlaylistId;
      needsHome = !hasHomeForMode() ||
          _vodDataPlaylistId != plId ||
          _seriesHomeDayKey != todayKey;
      needsExplorer = includeExplorerList &&
          (!_seriesExplorerLoaded || _vodDataPlaylistId != plId);
      if (!needsHome && !needsExplorer) return;
    }

    final token = _reloadToken;
    final reqSeq = ++_seriesLoadSeq;
    final showSpinner = !silent &&
        !state.isLoadingSeries &&
        ((needsHome && state.seriesHomeData.isEmpty) ||
            (needsExplorer && state.visibleSeries.isEmpty));
    if (showSpinner) {
      state = state.copyWith(isLoadingSeries: true);
    }

    final future = () async {
      try {
        final fetchCounts = !_vodCountsLoaded || forceRefresh;
        final futures = <Future<dynamic>>[
          if (fetchCounts) _repo.getVodCounts(playlistId: plId),
          if (needsHome)
            liteOnly
                ? _repo.getVodHomeDataLite(
                    MediaContentType.series,
                    playlistId: plId,
                  )
                : _repo.getVodHomeData(
                    MediaContentType.series,
                    playlistId: plId,
                  ),
          if (needsExplorer)
            _repo.queryUnifiedSeries(
              playlistId: plId,
              platform: state.seriesPlatformFilter,
              genre: state.seriesGenreFilter,
              decadeId: state.seriesDecadeFilter,
              person: state.seriesPersonFilter,
              onlyFavorites: state.seriesOnlyFavorites,
              searchQuery: state.seriesSearchQuery,
              sortMode: state.seriesSortMode,
            ),
        ];
        final results = await Future.wait<dynamic>(futures);
        if (_isDisposed ||
            token != _reloadToken ||
            state.activePlaylistId != plId ||
            reqSeq != _seriesLoadSeq) {
          return;
        }
        var i = 0;
        int? mCnt;
        int? sCnt;
        if (fetchCounts) {
          final counts = results[i++] as (int, int);
          mCnt = counts.$1;
          sCnt = counts.$2;
          _vodCountsLoaded = true;
        }
        VodHomeData? home;
        if (needsHome) {
          home = results[i++] as VodHomeData;
          if (!liteOnly &&
              !forceRefresh &&
              _seriesHomeLiteLoaded &&
              !_seriesHomeLoaded &&
              _seriesHomeDayKey == todayKey &&
              _vodDataPlaylistId == plId &&
              state.seriesHomeData.topSeries.isNotEmpty) {
            home = home.withPreservedDailyTop(
              heroSeries: state.seriesHomeData.heroSeries.isNotEmpty
                  ? state.seriesHomeData.heroSeries
                  : null,
              topSeries: state.seriesHomeData.topSeries,
            );
          }
          _seriesHomeLiteLoaded = true;
          if (!liteOnly) {
            _seriesHomeLoaded = true;
          } else if (forceRefresh) {
            _seriesHomeLoaded = false;
          }
          _seriesHomeDayKey = todayKey;
        }
        List<SeriesSummary>? series;
        if (needsExplorer) {
          series = results[i++] as List<SeriesSummary>;
          _seriesExplorerLoaded = true;
        }
        _vodDataPlaylistId = plId;
        state = state.copyWith(
          moviesTotalCount: mCnt,
          seriesTotalCount: sCnt,
          seriesHomeData: home,
          visibleSeries: series,
          isLoadingSeries: false,
        );
        if (needsHome && !liteOnly && home != null) {
          final hasSeries = (sCnt ?? state.seriesTotalCount) > 0 ||
              home.latestQualitySeries.isNotEmpty ||
              home.topSeries.isNotEmpty;
          if (hasSeries) {
            unawaited(
              _hydratePopularLatestReleases(
                MediaContentType.series,
                plId,
                token,
                todayKey,
                forceRefresh: forceRefresh,
              ),
            );
          }
        }
      } finally {
        if (!_isDisposed &&
            token == _reloadToken &&
            state.activePlaylistId == plId &&
            reqSeq == _seriesLoadSeq &&
            state.isLoadingSeries) {
          state = state.copyWith(isLoadingSeries: false);
        }
      }
    }();
    _seriesLoadInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_seriesLoadInFlight, future)) {
        _seriesLoadInFlight = null;
      }
    }
  }

  Future<void> _hydratePopularLatestReleases(
    MediaContentType type,
    int? playlistId,
    int token,
    int dayKey, {
    bool forceRefresh = false,
  }) async {
    if (_isDisposed ||
        token != _reloadToken ||
        state.activePlaylistId != playlistId) {
      return;
    }
    final cacheKey = '${type.name}|${playlistId ?? 'all'}|$dayKey';
    if (!forceRefresh && _popularLatestHydratedKeys.contains(cacheKey)) {
      return;
    }
    _popularLatestHydratedKeys.add(cacheKey);

    try {
      final popular = await _latestPopularityService.fetchPopularLatest(type);
      if (_isDisposed ||
          token != _reloadToken ||
          state.activePlaylistId != playlistId ||
          popular.isEmpty) {
        return;
      }

      if (type == MediaContentType.movie) {
        final current = state.movieHomeData.latestQualityMovies;
        final resolved = await _repo.resolvePopularLatestMovies(
          popular,
          playlistId: playlistId,
          fallbackPool: current,
        );
        if (_isDisposed ||
            token != _reloadToken ||
            state.activePlaylistId != playlistId ||
            resolved.isEmpty) {
          return;
        }
        if (!_sameLatestMovies(state.movieHomeData.latestQualityMovies, resolved)) {
          state = state.copyWith(
            movieHomeData: state.movieHomeData.withLatestQuality(
              latestQualityMovies: resolved,
            ),
          );
        }
      } else if (type == MediaContentType.series) {
        final current = state.seriesHomeData.latestQualitySeries;
        final resolved = await _repo.resolvePopularLatestSeries(
          popular,
          playlistId: playlistId,
          fallbackPool: current,
        );
        if (_isDisposed ||
            token != _reloadToken ||
            state.activePlaylistId != playlistId ||
            resolved.isEmpty) {
          return;
        }
        if (!_sameLatestSeries(state.seriesHomeData.latestQualitySeries, resolved)) {
          state = state.copyWith(
            seriesHomeData: state.seriesHomeData.withLatestQuality(
              latestQualitySeries: resolved,
            ),
          );
        }
      }
    } catch (e, st) {
      AppLog.swallowed('vod.hydrate_popular_latest', e, st);
    }
  }

  static bool _sameLatestMovies(List<VodItem> a, List<VodItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].normalizedTitle != b[i].normalizedTitle ||
          a[i].rating != b[i].rating ||
          a[i].imdbRating != b[i].imdbRating) {
        return false;
      }
    }
    return true;
  }

  static bool _sameLatestSeries(List<SeriesSummary> a, List<SeriesSummary> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].seriesName != b[i].seriesName ||
          a[i].normalizedTitle != b[i].normalizedTitle ||
          a[i].rating != b[i].rating ||
          a[i].imdbRating != b[i].imdbRating) {
        return false;
      }
    }
    return true;
  }

  Future<void> _autoHydrateExistingPlaylistsVod(
    List<PlaylistSource> playlists,
    int? activePlId,
  ) async {
    if (_isDisposed || state.isHydratingVod) return;
    final targets = activePlId != null
        ? playlists.where((p) => p.id == activePlId).toList()
        : playlists;
    if (targets.isEmpty) return;

    state = state.copyWith(isHydratingVod: true);
    try {
      var hydratedTotal = 0;
      for (final pl in targets) {
        hydratedTotal += await _repo.hydrateXtreamVodForExistingPlaylist(pl);
        if (_isDisposed) return;
      }
      if (hydratedTotal > 0) {
        final plId = state.activePlaylistId;
        final (mCnt, sCnt) = await _repo.getVodCounts(playlistId: plId);
        if (_isDisposed) return;
        _vodCountsLoaded = true;
        _moviesHomeLiteLoaded = false;
        _moviesHomeLoaded = false;
        _moviesExplorerLoaded = false;
        _seriesHomeLiteLoaded = false;
        _seriesHomeLoaded = false;
        _seriesExplorerLoaded = false;
        state = state.copyWith(
          moviesTotalCount: mCnt,
          seriesTotalCount: sCnt,
        );
        if (_isMobileUi) {
          final moviesFull = _mobileMoviesTabActive || _moviesExplorerRequested;
          final seriesFull = _mobileSeriesTabActive || _seriesExplorerRequested;
          await Future.wait([
            ensureMoviesLoaded(
              includeExplorerList: moviesFull,
              forceRefresh: true,
              liteOnly: !moviesFull,
            ),
            ensureSeriesLoaded(
              includeExplorerList: seriesFull,
              forceRefresh: true,
              liteOnly: !seriesFull,
            ),
          ]);
        } else if (state.activeSection == AppSection.movies) {
          await ensureMoviesLoaded(
            includeExplorerList: state.movieExplorerOpen,
            forceRefresh: true,
          );
        } else if (state.activeSection == AppSection.series) {
          await ensureSeriesLoaded(
            includeExplorerList: state.seriesExplorerOpen,
            forceRefresh: true,
          );
        }
        showToast('Detectadas $mCnt películas y $sCnt series desde tu servidor');
        if (mCnt > 0) {
          Future.microtask(() => _scheduleBackgroundCreditsHydration(plId));
        }
      }
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
    
    } finally {
      if (!_isDisposed) {
        state = state.copyWith(isHydratingVod: false);
      }
    }
  }

  /// Gently hydrates cast & director metadata for top-ranked movies in the background
  /// so Director and Actor shelves accurately reflect the catalog without lagging Fire TV.
  Future<void> _scheduleBackgroundCreditsHydration(int? playlistId) async {
    final token = ++_creditsHydrationToken;
    // Wait briefly so initial UI renders completely smoothly first
    await Future<void>.delayed(
      PlatformCapabilities.isAndroid
          ? const Duration(seconds: 15)
          : const Duration(milliseconds: 1200),
    );
    if (token != _creditsHydrationToken) return;

    final pending = await _repo.getMoviesPendingCredits(
      playlistId: playlistId,
      limit: PlatformCapabilities.isAndroid ? 60 : 180,
    );
    if (pending.isEmpty || token != _creditsHydrationToken) return;

    final playlistMap = <int, PlaylistSource>{
      for (final p in state.playlists)
        if (p.id != null) p.id!: p,
    };

    var updatedCount = 0;
    final batchSize = PlatformCapabilities.isAndroid ? 1 : 2;
    for (var i = 0; i < pending.length; i += batchSize) {
      if (token != _creditsHydrationToken) return;
      // On Android / Fire TV, pause background hydration while video is playing
      // or while the user is browsing the Home tab.
      while (PlatformCapabilities.isAndroid &&
          (!state.isGuideOpen ||
              state.hasActivePlayback ||
              state.activeSection == AppSection.home)) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (token != _creditsHydrationToken) return;
      }

      final end = (i + batchSize < pending.length) ? i + batchSize : pending.length;
      final slice = pending.sublist(i, end);
      final results = await Future.wait(
        slice.map(
          (m) => _repo.hydrateMovieCreditsFast(m, playlistMap: playlistMap),
        ),
      );
      final addedInSlice = results.where((ok) => ok).length;
      if (addedInSlice > 0) {
        updatedCount += addedInSlice;
        if (_moviesHomeLoaded && (updatedCount % 10 == 0 || updatedCount <= 3)) {
          _schedulePeopleShelfRefresh(MediaContentType.movie);
        }
      }

      await Future<void>.delayed(
        PlatformCapabilities.isAndroid
            ? const Duration(milliseconds: 550)
            : const Duration(milliseconds: 110),
      );
    }

    if (updatedCount > 0 && _moviesHomeLoaded && token == _creditsHydrationToken) {
      _schedulePeopleShelfRefresh(MediaContentType.movie);
    }
  }

  // ---- Top Section Switching (TV en directo | Películas | Series) ----

  static bool shouldStopLiveForSection(
    AppSection targetSection, {
    required bool hasPlayingChannel,
  }) =>
      targetSection != AppSection.live && hasPlayingChannel;

  int _moviesHomeDayKey = 0;
  int _seriesHomeDayKey = 0;

  Future<void> setActiveSection(AppSection section) async {
    if (state.activeSection == section && state.isGuideOpen) {
      // Clicking active Movies or Series tab again returns to Cinematic Home if inside Explorer
      if (section == AppSection.movies && state.movieExplorerOpen) {
        closeMovieExplorer();
      } else if (section == AppSection.series && state.seriesExplorerOpen) {
        closeSeriesExplorer();
      }
      return;
    }
    await _persistActiveVodResume();
    final shouldStopLive = shouldStopLiveForSection(
      section,
      hasPlayingChannel: state.playingChannel != null,
    );
    state = state.copyWith(
      activeSection: section,
      isGuideOpen: true,
      isSearchOpen: false,
    );
    if (shouldStopLive) {
      await stopLivePlayback();
    } else {
      _onFullscreenPlaybackExited();
    }
    // Load VOD catalog lazily on demand when switching into Movies or Series,
    // or refresh if the calendar day has rolled over.
    if (section == AppSection.home) {
      unawaited(
        ensureMoviesLoaded(includeExplorerList: false, liteOnly: true),
      );
      unawaited(
        ensureSeriesLoaded(includeExplorerList: false, liteOnly: true),
      );
    } else if (section == AppSection.movies) {
      await ensureMoviesLoaded(
        includeExplorerList: state.movieExplorerOpen,
        liteOnly: false,
      );
    } else if (section == AppSection.series) {
      await ensureSeriesLoaded(
        includeExplorerList: state.seriesExplorerOpen,
        liteOnly: false,
      );
    } else if (section == AppSection.sports) {
      try {
        unawaited(
          ref.read(sportsScheduleProvider.notifier).ensureLoaded(fullWeek: true),
        );
      } catch (e, st) {
        AppLog.swallowed(
          'lib/player/iptv_player_controller.dart: sports section load skipped',
          e,
          st,
        );
      }
    } else if (section == AppSection.live) {
      unawaited(ensureEpgWindowLoaded());
    }
  }

  Future<void> _refreshMoviesList() async {
    await ensureMoviesLoaded(
      includeExplorerList: state.movieExplorerOpen || _moviesExplorerLoaded,
      forceRefresh: true,
      silent: true,
    );
  }

  Future<void> _refreshSeriesList() async {
    await ensureSeriesLoaded(
      includeExplorerList: state.seriesExplorerOpen || _seriesExplorerLoaded,
      forceRefresh: true,
      silent: true,
    );
  }

  Future<void> openMovieExplorer({
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String searchQuery = '',
    VodSortMode? sortMode,
  }) async {
    if (state.playingChannel != null) {
      await stopLivePlayback();
    }
    final mode = sortMode ?? state.movieSortMode;
    final movies = await _repo.queryUnifiedMovies(
      playlistId: state.activePlaylistId,
      platform: platform,
      genre: genre,
      decadeId: decadeId,
      person: person,
      onlyFavorites: onlyFavorites,
      searchQuery: searchQuery,
      sortMode: mode,
    );
    state = state.copyWith(
      activeSection: AppSection.movies,
      movieExplorerOpen: true,
      moviePlatformFilter: platform,
      clearMoviePlatformFilter: platform == null,
      movieGenreFilter: genre,
      clearMovieGenreFilter: genre == null,
      movieDecadeFilter: decadeId,
      clearMovieDecadeFilter: decadeId == null,
      moviePersonFilter: person,
      clearMoviePersonFilter: person == null,
      movieOnlyFavorites: onlyFavorites,
      movieSearchQuery: searchQuery,
      movieSortMode: mode,
      visibleMovies: movies,
    );
    _moviesExplorerLoaded = true;
    _moviesExplorerRequested = true;
    if (!_moviesHomeLoaded) {
      unawaited(ensureMoviesLoaded(includeExplorerList: false, silent: true));
    }
  }

  Future<void> updateMovieExplorerFilters({
    String? platform,
    bool clearPlatform = false,
    String? genre,
    bool clearGenre = false,
    String? decadeId,
    bool clearDecade = false,
    String? person,
    bool clearPerson = false,
    bool? onlyFavorites,
    String? searchQuery,
    VodSortMode? sortMode,
  }) async {
    final nextPlatform = clearPlatform ? null : (platform ?? state.moviePlatformFilter);
    final nextGenre = clearGenre ? null : (genre ?? state.movieGenreFilter);
    final nextDecade = clearDecade ? null : (decadeId ?? state.movieDecadeFilter);
    final nextPerson = clearPerson ? null : (person ?? state.moviePersonFilter);
    final nextFav = onlyFavorites ?? state.movieOnlyFavorites;
    final nextQuery = searchQuery ?? state.movieSearchQuery;
    final nextSort = sortMode ?? state.movieSortMode;

    final movies = await _repo.queryUnifiedMovies(
      playlistId: state.activePlaylistId,
      platform: nextPlatform,
      genre: nextGenre,
      decadeId: nextDecade,
      person: nextPerson,
      onlyFavorites: nextFav,
      searchQuery: nextQuery,
      sortMode: nextSort,
    );
    state = state.copyWith(
      movieExplorerOpen: true,
      moviePlatformFilter: nextPlatform,
      clearMoviePlatformFilter: nextPlatform == null,
      movieGenreFilter: nextGenre,
      clearMovieGenreFilter: nextGenre == null,
      movieDecadeFilter: nextDecade,
      clearMovieDecadeFilter: nextDecade == null,
      moviePersonFilter: nextPerson,
      clearMoviePersonFilter: nextPerson == null,
      movieOnlyFavorites: nextFav,
      movieSearchQuery: nextQuery,
      movieSortMode: nextSort,
      visibleMovies: movies,
    );
    _moviesExplorerLoaded = true;
    _moviesExplorerRequested = true;
  }

  void closeMovieExplorer() {
    if (!_mobileMoviesTabActive) {
      _moviesExplorerRequested = false;
    }
    state = state.copyWith(movieExplorerOpen: false);
  }

  Future<void> openSeriesExplorer({
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String searchQuery = '',
    VodSortMode? sortMode,
  }) async {
    if (state.playingChannel != null) {
      await stopLivePlayback();
    }
    final mode = sortMode ?? state.seriesSortMode;
    final series = await _repo.queryUnifiedSeries(
      playlistId: state.activePlaylistId,
      platform: platform,
      genre: genre,
      decadeId: decadeId,
      person: person,
      onlyFavorites: onlyFavorites,
      searchQuery: searchQuery,
      sortMode: mode,
    );
    state = state.copyWith(
      activeSection: AppSection.series,
      seriesExplorerOpen: true,
      seriesPlatformFilter: platform,
      clearSeriesPlatformFilter: platform == null,
      seriesGenreFilter: genre,
      clearSeriesGenreFilter: genre == null,
      seriesDecadeFilter: decadeId,
      clearSeriesDecadeFilter: decadeId == null,
      seriesPersonFilter: person,
      clearSeriesPersonFilter: person == null,
      seriesOnlyFavorites: onlyFavorites,
      seriesSearchQuery: searchQuery,
      seriesSortMode: mode,
      visibleSeries: series,
    );
    _seriesExplorerLoaded = true;
    _seriesExplorerRequested = true;
    if (!_seriesHomeLoaded) {
      unawaited(ensureSeriesLoaded(includeExplorerList: false, silent: true));
    }
  }

  Future<void> updateSeriesExplorerFilters({
    String? platform,
    bool clearPlatform = false,
    String? genre,
    bool clearGenre = false,
    String? decadeId,
    bool clearDecade = false,
    String? person,
    bool clearPerson = false,
    bool? onlyFavorites,
    String? searchQuery,
    VodSortMode? sortMode,
  }) async {
    final nextPlatform = clearPlatform ? null : (platform ?? state.seriesPlatformFilter);
    final nextGenre = clearGenre ? null : (genre ?? state.seriesGenreFilter);
    final nextDecade = clearDecade ? null : (decadeId ?? state.seriesDecadeFilter);
    final nextPerson = clearPerson ? null : (person ?? state.seriesPersonFilter);
    final nextFav = onlyFavorites ?? state.seriesOnlyFavorites;
    final nextQuery = searchQuery ?? state.seriesSearchQuery;
    final nextSort = sortMode ?? state.seriesSortMode;

    final series = await _repo.queryUnifiedSeries(
      playlistId: state.activePlaylistId,
      platform: nextPlatform,
      genre: nextGenre,
      decadeId: nextDecade,
      person: nextPerson,
      onlyFavorites: nextFav,
      searchQuery: nextQuery,
      sortMode: nextSort,
    );
    state = state.copyWith(
      seriesExplorerOpen: true,
      seriesPlatformFilter: nextPlatform,
      clearSeriesPlatformFilter: nextPlatform == null,
      seriesGenreFilter: nextGenre,
      clearSeriesGenreFilter: nextGenre == null,
      seriesDecadeFilter: nextDecade,
      clearSeriesDecadeFilter: nextDecade == null,
      seriesPersonFilter: nextPerson,
      clearSeriesPersonFilter: nextPerson == null,
      seriesOnlyFavorites: nextFav,
      seriesSearchQuery: nextQuery,
      seriesSortMode: nextSort,
      visibleSeries: series,
    );
    _seriesExplorerLoaded = true;
    _seriesExplorerRequested = true;
  }

  void closeSeriesExplorer() {
    if (!_mobileSeriesTabActive) {
      _seriesExplorerRequested = false;
    }
    state = state.copyWith(seriesExplorerOpen: false);
  }

  Future<void> selectMovieGroup(String groupKey) async {
    final movies = await _repo.getMoviesForGroup(
      groupKey,
      state.movieSortMode,
      playlistId: state.activePlaylistId,
    );
    state = state.copyWith(
      selectedMovieGroupKey: groupKey,
      visibleMovies: movies,
    );
  }

  Future<void> setMovieSortMode(VodSortMode mode) async {
    await updateMovieExplorerFilters(sortMode: mode);
  }

  Future<void> selectSeriesGroup(String groupKey) async {
    final series = await _repo.getSeriesSummariesForGroup(
      groupKey,
      state.seriesSortMode,
      playlistId: state.activePlaylistId,
    );
    state = state.copyWith(
      selectedSeriesGroupKey: groupKey,
      visibleSeries: series,
    );
  }

  Future<void> setSeriesSortMode(VodSortMode mode) async {
    await updateSeriesExplorerFilters(sortMode: mode);
  }

  void _scheduleCloudSync() {
    try {
      ref.read(accountSyncProvider.notifier).scheduleBackgroundPush();
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      // Safe no-op if provider is not active in isolated unit tests.
    }
  }

  /// Toggles the watched flag for a movie (or any single VOD row) using the
  /// existing local progress store. Does not change cloud schema.
  Future<VodItem> toggleVodWatched(VodItem item) async {
    final nextWatched = !item.isWatched;
    await _repo.setEpisodesWatched([item], watched: nextWatched);
    _scheduleCloudSync();
    final updated = item.copyWith(
      isWatched: nextWatched,
      resumePositionSec: 0,
      lastWatchedMs: DateTime.now().millisecondsSinceEpoch,
      clearLastWatchedMs: !nextWatched,
    );
    if (item.contentType == MediaContentType.movie) {
      state = state.copyWith(
        movieHomeData: state.movieHomeData.replaceMovie(updated),
        visibleMovies: state.visibleMovies
            .map((m) => m.id == item.id ? updated : m)
            .toList(),
      );
    }
    return updated;
  }

  Future<void> toggleVodFavorite(VodItem item) async {
    await _repo.toggleVodFavorite(item);
    _scheduleCloudSync();
    final nextFav = !item.isFavorite;
    final toggled = item.copyWith(isFavorite: nextFav);
    final updated = state.visibleMovies.map((m) {
      if (m.id == item.id) return toggled;
      return m;
    }).toList();
    state = state.copyWith(
      movieHomeData: state.movieHomeData.replaceMovie(toggled),
      visibleMovies: state.movieOnlyFavorites
          ? updated.where((m) => m.isFavorite).toList()
          : updated,
    );
    showToast(
      nextFav
          ? 'Película añadida a favoritos'
          : 'Película quitada de favoritos',
    );
  }

  Future<void> toggleSeriesFavorite(SeriesSummary series) async {
    await _repo.toggleSeriesFavorite(series);
    _scheduleCloudSync();
    final nextFav = !series.isFavorite;
    final toggled = series.copyWith(isFavorite: nextFav);
    final updated = state.visibleSeries.map((s) {
      if (s.seriesName == series.seriesName) return toggled;
      return s;
    }).toList();
    state = state.copyWith(
      seriesHomeData: state.seriesHomeData.replaceSeries(toggled),
      visibleSeries: state.seriesOnlyFavorites
          ? updated.where((s) => s.isFavorite).toList()
          : updated,
    );
    showToast(
      nextFav ? 'Serie añadida a favoritos' : 'Serie quitada de favoritos',
    );
  }

  void _schedulePeopleShelfRefresh(MediaContentType type) {
    if (type == MediaContentType.movie) {
      _moviePeopleRefreshTimer?.cancel();
      _moviePeopleRefreshTimer = Timer(
        const Duration(milliseconds: 1800),
        () async {
          final plId = state.activePlaylistId;
          final people = await _repo.queryPeopleShelves(
            MediaContentType.movie,
            playlistId: plId,
          );
          if (state.activePlaylistId != plId) return;
          state = state.copyWith(
            movieHomeData: state.movieHomeData.withPeople(
              directorCards: people.directors,
              actorCards: people.actors,
            ),
          );
        },
      );
    } else {
      _seriesPeopleRefreshTimer?.cancel();
      _seriesPeopleRefreshTimer = Timer(
        const Duration(milliseconds: 1800),
        () async {
          final plId = state.activePlaylistId;
          final people = await _repo.queryPeopleShelves(
            MediaContentType.series,
            playlistId: plId,
          );
          if (state.activePlaylistId != plId) return;
          state = state.copyWith(
            seriesHomeData: state.seriesHomeData.withPeople(
              directorCards: people.directors,
              actorCards: people.actors,
            ),
          );
        },
      );
    }
  }

  void _scheduleEnrichmentFlush() {
    if (_enrichmentFlushTimer?.isActive == true) return;
    _enrichmentFlushTimer = Timer(
      PlatformCapabilities.isAndroid
          ? const Duration(milliseconds: 650)
          : const Duration(milliseconds: 350),
      _flushEnrichedState,
    );
  }

  void _flushEnrichedState() {
    _enrichmentFlushTimer?.cancel();
    if (_pendingEnrichedMovies.isEmpty && _pendingEnrichedSeries.isEmpty) {
      return;
    }

    var nextVisibleMovies = state.visibleMovies;
    var nextMovieHome = state.movieHomeData;
    if (_pendingEnrichedMovies.isNotEmpty) {
      final batch = Map<int, VodItem>.from(_pendingEnrichedMovies);
      _pendingEnrichedMovies.clear();
      var touchedVisible = false;
      for (final m in state.visibleMovies) {
        if (m.id != null && batch.containsKey(m.id)) {
          touchedVisible = true;
          break;
        }
      }
      if (touchedVisible) {
        nextVisibleMovies = state.visibleMovies
            .map((m) => (m.id != null && batch.containsKey(m.id)) ? batch[m.id]! : m)
            .toList();
      }
      for (final enriched in batch.values) {
        nextMovieHome = nextMovieHome.replaceMovie(enriched);
      }
    }

    var nextVisibleSeries = state.visibleSeries;
    var nextSeriesHome = state.seriesHomeData;
    if (_pendingEnrichedSeries.isNotEmpty) {
      final batch = Map<String, SeriesSummary>.from(_pendingEnrichedSeries);
      _pendingEnrichedSeries.clear();
      var touchedVisible = false;
      for (final s in state.visibleSeries) {
        if (batch.containsKey(s.seriesName)) {
          touchedVisible = true;
          break;
        }
      }
      if (touchedVisible) {
        nextVisibleSeries = state.visibleSeries
            .map((s) => batch[s.seriesName] ?? s)
            .toList();
      }
      for (final enriched in batch.values) {
        nextSeriesHome = nextSeriesHome.replaceSeries(enriched);
      }
    }

    state = state.copyWith(
      visibleMovies: nextVisibleMovies,
      movieHomeData: nextMovieHome,
      visibleSeries: nextVisibleSeries,
      seriesHomeData: nextSeriesHome,
    );
  }

  /// Lazily fetches multi-source ratings (IMDb + Letterboxd + TMDB) + backdrop + plot + cast/director.
  Future<VodItem> enrichMovieIfNeeded(
    VodItem item, {
    bool fetchDetailPlot = false,
  }) async {
    if (item.id == null) return item;
    final missingCast = item.castNames == null || item.castNames!.trim().isEmpty;
    final missingDir = item.director == null || item.director!.trim().isEmpty;
    final missingPlot = item.plot == null || item.plot!.trim().isEmpty;
    final needsSpanish = MediaMetadataService.needsSpanishLocalization(
      plot: item.plot,
      genres: item.genres,
    );
    final needsCastBackfill =
        (missingCast || missingDir) && !_castAttemptedMovieIds.contains(item.id);
    if (item.metadataFetched &&
        !needsSpanish &&
        !needsCastBackfill &&
        (!fetchDetailPlot || (!missingPlot && !missingCast && !missingDir))) {
      return item;
    }
    if (!fetchDetailPlot && _enrichingMovieIds.contains(item.id)) return item;
    _enrichingMovieIds.add(item.id!);
    _castAttemptedMovieIds.add(item.id!);
    try {
      final enriched = await _repo.enrichMovie(
        item,
        fetchDetailPlot: fetchDetailPlot || needsCastBackfill,
      );
      if (enriched.id != null) {
        _pendingEnrichedMovies[enriched.id!] = enriched;
      }
      if (enriched.castNames != item.castNames ||
          enriched.director != item.director) {
        _schedulePeopleShelfRefresh(MediaContentType.movie);
      }
      if (fetchDetailPlot) {
        _flushEnrichedState();
      } else {
        _scheduleEnrichmentFlush();
      }
      return enriched;
    } finally {
      _enrichingMovieIds.remove(item.id);
    }
  }

  /// Lazily fetches multi-source IMDb + TMDB/TVMaze rating + poster + backdrop + synopsis + cast.
  Future<SeriesSummary> enrichSeriesIfNeeded(
    SeriesSummary series, {
    bool fetchCastIfMissing = false,
  }) async {
    final missingCast =
        series.castNames == null || series.castNames!.trim().isEmpty;
    final needsSpanish = MediaMetadataService.needsSpanishLocalization(
      plot: series.plot,
      genres: series.genres,
    );
    final needsCastBackfill =
        missingCast && !_castAttemptedSeriesNames.contains(series.seriesName);
    if (series.metadataFetched &&
        !needsSpanish &&
        !needsCastBackfill &&
        !fetchCastIfMissing) {
      return series;
    }
    if (!fetchCastIfMissing && _enrichingSeriesNames.contains(series.seriesName)) {
      return series;
    }
    _enrichingSeriesNames.add(series.seriesName);
    _castAttemptedSeriesNames.add(series.seriesName);
    try {
      final enriched = await _repo.enrichSeries(
        series,
        fetchCastIfMissing: fetchCastIfMissing || needsCastBackfill,
      );
      _pendingEnrichedSeries[enriched.seriesName] = enriched;
      if (enriched.castNames != series.castNames ||
          enriched.director != series.director) {
        _schedulePeopleShelfRefresh(MediaContentType.series);
      }
      if (fetchCastIfMissing) {
        _flushEnrichedState();
      } else {
        _scheduleEnrichmentFlush();
      }
      return enriched;
    } finally {
      _enrichingSeriesNames.remove(series.seriesName);
    }
  }

  /// Lazily ensures a Continue Watching item (movie or series episode) has
  /// hydrated Spanish metadata, backdrop, unified rating, and `imdbId` for its
  /// official artwork logo.
  Future<void> enrichContinueWatchingItemIfNeeded(VodItem item) async {
    if (item.contentType == MediaContentType.series) {
      final summary = await resolveSeriesForVodItem(item);
      final enriched = await enrichSeriesIfNeeded(summary);
      final needsLocalPatch =
          ((item.imdbId == null || item.imdbId!.trim().isEmpty) &&
              (enriched.imdbId?.trim().isNotEmpty ?? false)) ||
          ((item.backdropUrl == null || item.backdropUrl!.trim().isEmpty) &&
              (enriched.backdropUrl?.trim().isNotEmpty ?? false)) ||
          ((item.plot == null || item.plot!.trim().isEmpty) &&
              (enriched.plot?.trim().isNotEmpty ?? false)) ||
          (item.rating == null && enriched.rating != null);
      if (needsLocalPatch) {
        state = state.copyWith(
          seriesHomeData: state.seriesHomeData.replaceSeries(enriched),
        );
      }
      return;
    }
    await enrichMovieIfNeeded(item);
  }

  // ---- VOD Playback (Movies & Series Episodes) ----

  Future<void> playVod(
    VodItem item, {
    bool startFromBeginning = false,
    List<VodItem>? seriesEpisodes,
    bool isSoftwareFallback = false,
    Map<String, String>? extraHeaders,
  }) async {
    final activeVodHeaders = _vodExtraHeaders.resolve(
      item,
      explicit: extraHeaders,
    );
    await _persistActiveVodResume();
    _reconnectTimer?.cancel();
    _codecFallbackTimer?.cancel();
    _cancelLiveStartupWatchdog();
    _resetQualityRuntimeForNewStream();
    final epoch = ++_streamLoadEpoch;
    if (isSoftwareFallback) {
      _swFallbackTriedEpoch = epoch;
    }
    final wasGuideOpen = state.isGuideOpen;

    final episodes = seriesEpisodes ??
        (item.contentType == MediaContentType.series && item.seriesName != null
            ? await _loadEpisodesForPlayback(item)
            : const <VodItem>[]);

    // If this Continue Watching card came from an Xtream series placeholder
    // synced from another device, resolve the real next/in-progress episode now.
    if (item.contentType == MediaContentType.series &&
        item.streamUrl.startsWith(xtreamSeriesUrlPrefix)) {
      final resolved =
          VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(episodes);
      if (resolved == null) {
        showToast('No se pudieron cargar los episodios de esta serie.');
        return;
      }
      item = resolved;
    }

    final shouldResume = !startFromBeginning && item.hasResume;
    final resumeSec = shouldResume ? item.resumePositionSec : 0;
    _pendingResumeVodId = shouldResume ? item.id : null;
    _pendingResumeSec = resumeSec;

    SeriesAudioSubtitlePref? savedSeriesPref;
    if (item.contentType == MediaContentType.series) {
      final sName = (item.seriesName ?? item.cleanTitle).trim();
      if (sName.isNotEmpty) {
        savedSeriesPref = await _repo.getSeriesAudioPref(
          SeriesAudioSubtitlePref.normalizeSeriesKey(sName),
        );
      }
    }

    if (_streamLoadEpoch != epoch) return;
    // Stop the previous media before exposing the new stream's loading surface.
    await player.stop();
    if (_streamLoadEpoch != epoch) return;
    _epgReturnChannel = null;
    _epgReturnGroupKey = null;

    state = state.copyWith(
      clearPlayingChannel: true,
      playingVod: item,
      playingSeriesEpisodes: episodes,
      clearActiveEpisodeSegments: true,
      vodPlaybackCompleted: false,
      activeSeriesAudioPref: savedSeriesPref,
      clearActiveSeriesAudioPref: savedSeriesPref == null,
      playbackPosition: Duration(seconds: resumeSec),
      playbackDuration: Duration(seconds: item.durationSec),
      isGuideOpen: false,
      isSearchOpen: false,
      isBuffering: true,
      clearError: true,
      streamMetrics: const StreamMetrics(),
    );

    if (item.contentType == MediaContentType.series) {
      unawaited(_loadEpisodeSegments(item, epoch));
    }

    String? extraHeaderIgnoreCase(String name) {
      final target = name.toLowerCase();
      for (final entry in activeVodHeaders.entries) {
        if (entry.key.trim().toLowerCase() == target &&
            entry.value.trim().isNotEmpty) {
          return entry.value.trim();
        }
      }
      return null;
    }

    final resolvedUserAgent =
        (item.userAgent != null && item.userAgent!.trim().isNotEmpty)
            ? item.userAgent!.trim()
            : (extraHeaderIgnoreCase('user-agent') ??
                AppConstants.defaultUserAgent);
    final resolvedReferer =
        (item.referrer != null && item.referrer!.trim().isNotEmpty)
            ? item.referrer!.trim()
            : extraHeaderIgnoreCase('referer');

    await _waitForPlayerBaselineReady();
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    await _setPlayerProperty(
      'hwdec',
      isSoftwareFallback ? 'no' : PlatformCapabilities.hwdecValue,
    );
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty('user-agent', resolvedUserAgent);
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty('referrer', resolvedReferer ?? '');
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty(
      'start',
      shouldResume ? '+$resumeSec' : 'none',
    );
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty('sid', 'no');
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    await _applySilentAutoQuality();
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    if (PlatformCapabilities.isAndroid && _hasVideoController) {
      try {
        await videoController.platform.future
            .timeout(const Duration(seconds: 4));
      } catch (e, st) {
        AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      }
      if (_isDisposed || _streamLoadEpoch != epoch) return;
      if (wasGuideOpen && !state.isGuideOpen) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    }
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    final httpHeaders = <String, String>{};
    for (final entry in activeVodHeaders.entries) {
      final key = entry.key.trim();
      final value = entry.value.trim();
      if (key.isEmpty || value.isEmpty) continue;
      final lower = key.toLowerCase();
      if (lower == 'user-agent' || lower == 'referer') continue;
      httpHeaders[key] = value;
    }
    httpHeaders['User-Agent'] = resolvedUserAgent;
    if (resolvedReferer != null && resolvedReferer.isNotEmpty) {
      httpHeaders['Referer'] = resolvedReferer;
    }

    if (_isDisposed || _streamLoadEpoch != epoch) return;

    final tracksBeforeOpen = player.state.tracks;
    await player.open(
      Media(
        item.streamUrl,
        httpHeaders: httpHeaders,
        start: shouldResume ? Duration(seconds: resumeSec) : null,
      ),
      play: true,
    );
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    _scheduleInitialAndroidMetricsPoll(epoch);

    if (_streamLoadEpoch == epoch &&
        !identical(player.state.tracks, tracksBeforeOpen) &&
        (player.state.tracks.audio.isNotEmpty ||
            player.state.tracks.subtitle.isNotEmpty)) {
      unawaited(_applyDefaultLanguageAndSubtitles(player.state.tracks));
    }
  }

  Future<void> retryCurrentVod() async {
    final vod = state.playingVod;
    if (vod == null) return;
    await playVod(
      vod,
      seriesEpisodes: state.playingSeriesEpisodes,
    );
  }

  Future<void> _loadEpisodeSegments(VodItem item, int epoch) async {
    try {
      String? imdbId = item.imdbId;
      if (imdbId == null || !imdbId.startsWith('tt')) {
        for (final ep in state.playingSeriesEpisodes) {
          if (ep.imdbId != null && ep.imdbId!.startsWith('tt')) {
            imdbId = ep.imdbId;
            break;
          }
        }
      }
      if (imdbId == null || !imdbId.startsWith('tt')) {
        final sName = (item.seriesName ?? item.cleanTitle).trim();
        if (sName.isNotEmpty) {
          final meta = await MediaMetadataService.instance
              .fetchMetadata(
                type: MediaContentType.series,
                title: sName,
                year: item.year,
                includeLetterboxd: false,
              )
              .timeout(
                const Duration(seconds: 4),
                onTimeout: () => null,
              );
          if (meta?.imdbId != null && meta!.imdbId!.startsWith('tt')) {
            imdbId = meta.imdbId;
          }
        }
      }
      if (_streamLoadEpoch != epoch || imdbId == null || !imdbId.startsWith('tt')) {
        return;
      }

      final epIdentity = VodSeriesProgressHelper.resolveEpisodeIdentity(item);
      final fetched = await _segmentsService.fetchSegments(
        imdbId: imdbId,
        season: epIdentity.season,
        episode: epIdentity.episode,
      );
      if (_streamLoadEpoch != epoch) return;
      final existing = state.activeEpisodeSegments;
      final merged = existing != null
          ? fetched.mergeWithFallback(existing)
          : fetched;
      state = state.copyWith(activeEpisodeSegments: merged);
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      // Never block or disrupt VOD playback.
    }
  }

  Future<void> _tryMergeEmbeddedChapters(int epoch, Duration totalDuration) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      final raw = await platform.getProperty('chapter-list');
      if (_streamLoadEpoch != epoch || raw.trim().isEmpty) return;
      final chapterSegs = EpisodeSegmentsService.parseEmbeddedChaptersJson(
        raw,
        totalDuration: totalDuration,
      );
      if (!chapterSegs.hasIntro && !chapterSegs.hasOutro) return;
      final existing = state.activeEpisodeSegments;
      final merged = existing != null
          ? existing.mergeWithFallback(chapterSegs)
          : chapterSegs;
      state = state.copyWith(activeEpisodeSegments: merged);
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
    }
  }

  Future<void> _handleVodPlaybackCompleted() async {
    if (state.playingVod == null) return;
    // Always stop/pause cleanly at the end without auto-advancing to the next episode.
    try {
      await player.pause();
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
    }
    state = state.copyWith(
      vodPlaybackCompleted: true,
      isPlaying: false,
    );
    await _persistActiveVodResume(markCompleted: true);
  }

  Future<void> skipIntro() async {
    final intro = state.activeEpisodeSegments?.intro;
    if (intro == null || state.playingVod == null) return;
    await seekTo(intro.end);
  }

  Future<void> playNextEpisode() async {
    final next = state.nextEpisode;
    if (next == null) return;
    await playVod(
      next,
      startFromBeginning: true,
      seriesEpisodes: state.playingSeriesEpisodes,
    );
  }

  Future<void> seekRelative(Duration delta) async {
    if (state.playingVod == null) return;
    final dur = state.playbackDuration;
    var target = state.playbackPosition + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (dur > Duration.zero && target > dur) target = dur;
    await player.seek(target);
    state = state.copyWith(
      playbackPosition: target,
      vodPlaybackCompleted: false,
    );
    final sign = delta.isNegative ? '' : '+';
    showToast('$sign${delta.inSeconds}s (${_formatDuration(target)})');
    await _persistActiveVodResume();
  }

  Future<void> seekTo(Duration target) async {
    if (state.playingVod == null) return;
    await player.seek(target);
    state = state.copyWith(
      playbackPosition: target,
      vodPlaybackCompleted: false,
    );
    await _persistActiveVodResume();
  }

  Future<void> applyVodAudioSubtitlePreset(
    VodAudioSubtitlePreset preset,
  ) async {
    final epoch = _streamLoadEpoch;
    final actionSeq = ++_userTrackActionSeq;
    _userOverrodeAudioEpoch = epoch;
    _userOverrodeSubEpoch = epoch;
    _audioDefaultsAppliedEpoch = epoch;
    _subDefaultsAppliedEpoch = epoch;

    final vod = state.playingVod;
    final selection = VodTrackMatcher.resolveForPreset(
      preset,
      state.availableTracks,
    );
    if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) return;

    if (selection.audio != null) {
      await player.setAudioTrack(selection.audio!);
      if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) {
        return;
      }
    }
    final subtitleMissing = selection.missingSubtitle;
    await player.setSubtitleTrack(selection.subtitle);
    if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) {
      return;
    }

    if (vod != null && vod.contentType == MediaContentType.series) {
      final sName = (vod.seriesName ?? vod.cleanTitle).trim();
      if (sName.isNotEmpty) {
        final pref = SeriesAudioSubtitlePref.fromPreset(
          seriesName: sName,
          preset: preset,
        );
        await _repo.saveSeriesAudioPref(pref);
        if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) {
          return;
        }
        state = state.copyWith(activeSeriesAudioPref: pref);
        _scheduleCloudSync();
      }
    }

    if (selection.missingAudio && subtitleMissing) {
      showToast('${preset.title} (sin pistas coincidentes en este vídeo)');
    } else if (selection.missingAudio) {
      showToast('${preset.title} (audio no disponible en este vídeo)');
    } else if (subtitleMissing) {
      showToast('${preset.title} (subtítulos no disponibles en este vídeo)');
    } else {
      showToast(preset.title);
    }
  }

  Future<void> setAudioTrack(AudioTrack track) async {
    final epoch = _streamLoadEpoch;
    final actionSeq = ++_userTrackActionSeq;
    _userOverrodeAudioEpoch = epoch;
    _audioDefaultsAppliedEpoch = epoch;
    await player.setAudioTrack(track);
    if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) return;
    await _persistManualSeriesAudioPref(audio: track);
    if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) return;
    showToast('Audio: ${VodTrackMatcher.formatAudioTrackLabel(track)}');
  }

  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    final epoch = _streamLoadEpoch;
    final actionSeq = ++_userTrackActionSeq;
    _userOverrodeSubEpoch = epoch;
    _subDefaultsAppliedEpoch = epoch;
    await player.setSubtitleTrack(track);
    if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) return;
    await _persistManualSeriesAudioPref(subtitle: track);
    if (epoch != _streamLoadEpoch || actionSeq != _userTrackActionSeq) return;
    showToast(
      track.id == 'no'
          ? 'Subtítulos desactivados'
          : 'Subtítulos: ${VodTrackMatcher.formatSubtitleTrackLabel(track)}',
    );
  }

  Future<void> _persistManualSeriesAudioPref({
    AudioTrack? audio,
    SubtitleTrack? subtitle,
  }) async {
    final vod = state.playingVod;
    if (vod == null || vod.contentType != MediaContentType.series) return;
    final sName = (vod.seriesName ?? vod.cleanTitle).trim();
    if (sName.isEmpty) return;

    final effAudio = audio ?? state.activeTrack.audio;
    final effSub = subtitle ?? state.activeTrack.subtitle;
    final subDisabled = effSub.id == 'no' || effSub.id.isEmpty;

    final audioLang = VodTrackMatcher.canonicalLanguageForTrack(
      language: effAudio.language,
      title: effAudio.title,
    );
    final subLang = subDisabled
        ? null
        : VodTrackMatcher.canonicalLanguageForTrack(
            language: effSub.language,
            title: effSub.title,
          );

    final matchedPreset = VodTrackMatcher.detectActivePreset(
      Track(audio: effAudio, subtitle: effSub),
    );
    final pref = SeriesAudioSubtitlePref(
      seriesKey: SeriesAudioSubtitlePref.normalizeSeriesKey(sName),
      seriesName: sName,
      preset: matchedPreset,
      audioLang: audioLang,
      audioLabel: effAudio.id != 'auto' && effAudio.id != 'no'
          ? VodTrackMatcher.formatAudioTrackLabel(effAudio)
          : null,
      subtitleLang: subLang,
      subtitleLabel: !subDisabled
          ? VodTrackMatcher.formatSubtitleTrackLabel(effSub)
          : null,
      subtitleDisabled: subDisabled,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _repo.saveSeriesAudioPref(pref);
    state = state.copyWith(activeSeriesAudioPref: pref);
    _scheduleCloudSync();
  }

  /// Updates device-local subtitle size & position for `SubtitleView`,
  /// persists it in `AppDatabase.settings` (never cloud-synced), and lets
  /// `Video` / `SubtitleView` reflect it live.
  Future<void> updateSubtitleSettings(SubtitleSettings settings) async {
    if (state.subtitleSettings == settings) return;
    state = state.copyWith(subtitleSettings: settings);
    await _repo.saveSubtitleSettings(settings);
  }

  Future<void> _persistActiveVodResume({bool markCompleted = false}) async {
    final vod = state.playingVod;
    if (vod == null || vod.id == null) return;

    final livePos = player.state.position.inSeconds;
    final liveDur = player.state.duration.inSeconds;
    final pos = livePos > 0 ? livePos : state.playbackPosition.inSeconds;
    final dur = liveDur > 0
        ? liveDur
        : (state.playbackDuration.inSeconds > 0
            ? state.playbackDuration.inSeconds
            : vod.durationSec);

    final isFinished =
        markCompleted || (dur >= 60 && pos / dur >= 0.94);

    if (!isFinished && pos < 10) return;

    final savedPos = isFinished ? 0 : pos;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await _repo.saveVodResume(
      vod.id!,
      savedPos,
      dur,
      isWatched: isFinished,
    );
    _scheduleCloudSync();
    final updated = vod.copyWith(
      isWatched: isFinished,
      resumePositionSec: savedPos,
      durationSec: dur,
      lastWatchedMs: nowMs,
    );

    if (vod.contentType == MediaContentType.series) {
      final updatedEpisodes = state.playingSeriesEpisodes
          .map((e) => e.id == updated.id ? updated : e)
          .toList();
      final resolvedContinue = VodSeriesProgressHelper.resolveSeriesContinueItem(
        updatedEpisodes.isNotEmpty ? updatedEpisodes : [updated],
      );
      state = state.copyWith(
        playingVod: updated,
        playingSeriesEpisodes: updatedEpisodes,
        seriesHomeData: state.seriesHomeData.upsertSeriesContinueWatching(
          seriesName: vod.seriesName ?? vod.cleanTitle,
          resolvedItem: resolvedContinue,
        ),
      );
    } else {
      state = state.copyWith(
        playingVod: updated,
        movieHomeData: state.movieHomeData
            .replaceMovie(updated)
            .upsertContinueWatching(updated),
        visibleMovies: state.visibleMovies
            .map((m) => m.id == updated.id ? updated : m)
            .toList(),
      );
    }
  }

  Future<void> exitVodToCatalog() async {
    _initialMetricsTimer?.cancel();
    _initialMetricsTimer = null;
    _cancelLiveStartupWatchdog();
    final vod = state.playingVod;
    await _persistActiveVodResume();
    await player.pause();
    state = state.copyWith(isGuideOpen: true);
    _onFullscreenPlaybackExited();
    if (vod?.contentType == MediaContentType.series ||
        state.activeSection == AppSection.series) {
      await _refreshSeriesList();
    }
    if (vod?.contentType == MediaContentType.movie ||
        state.activeSection == AppSection.movies) {
      await _refreshMoviesList();
    }
  }

  /// Marks one or more episodes (single episode or full season) as watched or
  /// unwatched, persists to SQLite, refreshes Continue Watching immediately,
  /// and schedules cloud sync.
  Future<List<VodItem>> setEpisodesWatched(
    List<VodItem> episodes, {
    required bool watched,
    String? seriesName,
    int? playlistId,
    List<VodItem>? allSeriesEpisodes,
  }) async {
    if (episodes.isEmpty) return allSeriesEpisodes ?? const [];
    final targetIds = episodes.map((e) => e.id).whereType<int>().toSet();
    final nowMs = await _repo.setEpisodesWatched(episodes, watched: watched);
    final effectiveTs = watched
        ? (nowMs ?? DateTime.now().millisecondsSinceEpoch)
        : null;

    VodItem applyChange(VodItem ep) {
      final matchById = ep.id != null && targetIds.contains(ep.id);
      final matchByRef = targetIds.isEmpty && episodes.contains(ep);
      if (!matchById && !matchByRef) return ep;
      return ep.copyWith(
        isWatched: watched,
        resumePositionSec: 0,
        lastWatchedMs: effectiveTs,
        clearLastWatchedMs: !watched,
      );
    }

    final resolvedSeriesName = (seriesName ??
            episodes.first.seriesName ??
            episodes.first.cleanTitle)
        .trim();
    final resolvedPlaylistId = playlistId ?? episodes.first.playlistId;

    List<VodItem> updatedSeriesEpisodes;
    if (allSeriesEpisodes != null && allSeriesEpisodes.isNotEmpty) {
      updatedSeriesEpisodes = allSeriesEpisodes.map(applyChange).toList();
    } else if (resolvedSeriesName.isNotEmpty) {
      updatedSeriesEpisodes = await _repo.getEpisodesForSeries(
        resolvedSeriesName,
        playlistId: resolvedPlaylistId,
      );
    } else {
      updatedSeriesEpisodes = episodes.map(applyChange).toList();
    }

    final resolvedContinue = VodSeriesProgressHelper.resolveSeriesContinueItem(
      updatedSeriesEpisodes,
    );

    final updatedPlayingVod =
        state.playingVod != null ? applyChange(state.playingVod!) : null;
    final updatedPlayingSeriesEps = state.playingSeriesEpisodes.isNotEmpty
        ? state.playingSeriesEpisodes.map(applyChange).toList()
        : state.playingSeriesEpisodes;

    state = state.copyWith(
      playingVod: updatedPlayingVod,
      playingSeriesEpisodes: updatedPlayingSeriesEps,
      seriesHomeData: resolvedSeriesName.isNotEmpty
          ? state.seriesHomeData.upsertSeriesContinueWatching(
              seriesName: resolvedSeriesName,
              resolvedItem: resolvedContinue,
            )
          : state.seriesHomeData,
    );

    _scheduleCloudSync();
    return updatedSeriesEpisodes;
  }

  /// Removes a movie or series from Continue Watching immediately and clears DB progress.
  Future<void> removeFromContinueWatching(VodItem item) async {
    await _repo.clearVodResume(item);
    final cleared = item.copyWith(resumePositionSec: 0);
    final isSeries = item.contentType == MediaContentType.series;
    final clearActiveVod = state.playingVod != null &&
        ((item.id != null && state.playingVod!.id == item.id) ||
            (isSeries &&
                item.seriesName != null &&
                state.playingVod!.seriesName == item.seriesName));

    if (isSeries) {
      final sName = item.seriesName;
      final nextCont = state.seriesHomeData.continueWatching.where((e) {
        if (item.id != null && e.id == item.id) return false;
        if (sName != null && e.seriesName == sName) return false;
        return true;
      }).toList();
      final nextHome = VodHomeData(
        heroMovies: state.seriesHomeData.heroMovies,
        heroSeries: state.seriesHomeData.heroSeries,
        continueWatching: nextCont,
        latestQualityMovies: state.seriesHomeData.latestQualityMovies,
        latestQualitySeries: state.seriesHomeData.latestQualitySeries,
        topMovies: state.seriesHomeData.topMovies,
        topSeries: state.seriesHomeData.topSeries,
        platformCounts: state.seriesHomeData.platformCounts,
        genreCards: state.seriesHomeData.genreCards,
        decadeCounts: state.seriesHomeData.decadeCounts,
        directorCards: state.seriesHomeData.directorCards,
        actorCards: state.seriesHomeData.actorCards,
        movieGenreRows: state.seriesHomeData.movieGenreRows,
        seriesGenreRows: state.seriesHomeData.seriesGenreRows,
      );
      state = state.copyWith(
        seriesHomeData: nextHome,
        clearPlayingVod: clearActiveVod,
      );
    } else {
      state = state.copyWith(
        movieHomeData: state.movieHomeData
            .replaceMovie(cleared)
            .upsertContinueWatching(cleared),
        visibleMovies: state.visibleMovies
            .map((m) => m.id == cleared.id ? cleared : m)
            .toList(),
        clearPlayingVod: clearActiveVod,
      );
    }
    if (clearActiveVod) {
      _onFullscreenPlaybackExited();
    }
    showToast('Eliminado de Continuar viendo');
  }

  /// Loads series episodes for playback, resolving a [SeriesSummary] on-demand
  /// when the local cache is empty so the next-episode list is still available.
  Future<List<VodItem>> _loadEpisodesForPlayback(VodItem episode) async {
    final name = (episode.seriesName ?? episode.cleanTitle).trim();
    if (name.isEmpty) return const [];
    SeriesSummary? summary;
    try {
      summary = await resolveSeriesForVodItem(episode);
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      // Fall back to the repository's own DB lookup below.
    }
    try {
      return await _repo.getEpisodesForSeries(
        name,
        playlistId: summary?.playlistId ?? episode.playlistId,
        seriesSummary: summary,
      );
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      return const [];
    }
  }

  /// Resolves a [SeriesSummary] for a series episode (used by Continue Watching "Más información").
  Future<SeriesSummary> resolveSeriesForVodItem(VodItem episode) async {
    final name = (episode.seriesName ?? episode.cleanTitle).trim();
    final lower = name.toLowerCase();
    for (final s in [
      ...state.seriesHomeData.heroSeries,
      ...state.seriesHomeData.topSeries,
      ...state.visibleSeries,
    ]) {
      if (s.seriesName.trim().toLowerCase() == lower) return s;
    }
    final fromDb = await _repo.getSeriesSummaryByName(
      name,
      playlistId: episode.playlistId,
    );
    if (fromDb != null) return fromDb;
    return SeriesSummary(
      playlistId: episode.playlistId,
      seriesName: name,
      normalizedTitle: episode.normalizedTitle,
      groupName: episode.groupName,
      platform: episode.platform,
      canonicalGenre: episode.canonicalGenre,
      posterUrl: episode.posterUrl,
      backdropUrl: episode.backdropUrl,
      year: episode.year,
      rating: episode.rating,
      imdbRating: episode.imdbRating,
      letterboxdRating: episode.letterboxdRating,
      tmdbRating: episode.tmdbRating,
      voteCount: episode.voteCount,
      plot: episode.plot,
      genres: episode.genres,
      imdbId: episode.imdbId,
      xtreamSeriesId: episode.xtreamSeriesId ??
          deriveXtreamSeriesIdFromStreamUrl(episode.streamUrl),
      metadataFetched: episode.metadataFetched,
      seasonCount: episode.seasonNumber ?? 1,
      episodeCount: 1,
      isFavorite: episode.isFavorite,
    );
  }

  /// Immediately jumps back to the currently playing channel (or paused VOD) in
  /// fill-window / Fire TV fullscreen mode (triggered by holding Back / Escape).
  Future<bool> returnToActivePlaybackFullscreen() async {
    final ch = state.playingChannel;
    if (ch != null) {
      final liveProg = AppDatabase.lookupLiveProgram(ch, state.nowPlayingEpg);
      state = state.copyWith(
        activeSection: AppSection.live,
        isGuideOpen: false,
        isSearchOpen: false,
        highlightedChannel: ch,
        selectedProgram: liveProg,
        clearSelectedProgram: liveProg == null,
      );
      return true;
    }
    if (state.playingVod != null) {
      state = state.copyWith(isGuideOpen: false, isSearchOpen: false);
      if (!state.isPlaying) {
        await player.play();
      }
      return true;
    }
    return false;
  }

  // ---- Live TV Selection & Unified Keyboard Navigation ----

  Future<void> selectGroup(
    String groupKey, {
    bool triggeredByKeyboard = false,
  }) async {
    _cancelPendingGroupDebounce();
    final token = ++_selectGroupToken;
    final playlistId = state.activePlaylistId;
    final cacheKey = _groupCacheKey(playlistId, groupKey);
    final cached = _groupChannelsCache[cacheKey];

    // Fast 0ms path: if this category is already cached in memory, switch
    // immediately without waiting on SQLite or any background sync task.
    if (cached != null) {
      final first = cached.isNotEmpty ? cached.first : null;
      final liveProg = first != null
          ? AppDatabase.lookupLiveProgram(first, state.nowPlayingEpg)
          : null;
      state = state.copyWith(
        selectedGroupKey: groupKey,
        visibleChannels: cached,
        highlightedChannel: first,
        clearHighlightedChannel: first == null,
        selectedProgram: liveProg,
        clearSelectedProgram: liveProg == null,
        focusZone: triggeredByKeyboard
            ? GuideFocusZone.categories
            : GuideFocusZone.channels,
        keyboardScrollNonce: state.keyboardScrollNonce + 1,
      );
      return;
    }

    // Immediately reflect the newly selected category (both mouse & keyboard)
    // so rapid category hopping never feels sluggish while SQLite responds.
    state = state.copyWith(
      selectedGroupKey: groupKey,
      focusZone: triggeredByKeyboard
          ? GuideFocusZone.categories
          : state.focusZone,
      keyboardScrollNonce: state.keyboardScrollNonce + 1,
    );

    if (triggeredByKeyboard && debugGroupKeyboardDebounce > Duration.zero) {
      _pendingDebouncedGroupKey = groupKey;
      _pendingDebouncedGroupToken = token;
      _pendingGroupDebounceTimer = Timer(debugGroupKeyboardDebounce, () {
        _pendingGroupDebounceTimer = null;
        if (_isDisposed || token != _selectGroupToken) return;
        final targetGroup = _pendingDebouncedGroupKey;
        _pendingDebouncedGroupKey = null;
        _pendingDebouncedGroupToken = null;
        if (targetGroup == null) return;
        unawaited(
          _loadGroupChannelsIntoState(
            targetGroup,
            playlistId: state.activePlaylistId,
            token: token,
            triggeredByKeyboard: true,
          ),
        );
      });
      return;
    }

    await _loadGroupChannelsIntoState(
      groupKey,
      playlistId: playlistId,
      token: token,
      triggeredByKeyboard: triggeredByKeyboard,
    );
  }

  Future<void> _loadGroupChannelsIntoState(
    String groupKey, {
    required int? playlistId,
    required int token,
    required bool triggeredByKeyboard,
  }) {
    final future = () async {
      final cacheKey = _groupCacheKey(playlistId, groupKey);
      _inFlightGroupQueries++;
      try {
        final raw = await _repo.getChannelsForGroup(
          groupKey,
          playlistId: playlistId,
        );
        if (_isDisposed || token != _selectGroupToken) return;

        final channels = _applySort(raw, state.sortMode);
        _groupChannelsCache[cacheKey] = channels;
        final first = channels.isNotEmpty ? channels.first : null;
        final liveProg = first != null
            ? AppDatabase.lookupLiveProgram(first, state.nowPlayingEpg)
            : null;
        final shouldEnterChannels = !triggeredByKeyboard ||
            (_enterChannelsWhenGroupLoaded && channels.isNotEmpty);
        _enterChannelsWhenGroupLoaded = false;

        final nextFocusZone = shouldEnterChannels
            ? GuideFocusZone.channels
            : (state.focusZone == GuideFocusZone.header
                ? GuideFocusZone.header
                : GuideFocusZone.categories);
        if (nextFocusZone == GuideFocusZone.channels) {
          _lastLiveFocusZone = GuideFocusZone.channels;
        }

        state = state.copyWith(
          selectedGroupKey: groupKey,
          visibleChannels: channels,
          highlightedChannel: first,
          clearHighlightedChannel: first == null,
          selectedProgram: liveProg,
          clearSelectedProgram: liveProg == null,
          focusZone: nextFocusZone,
          keyboardScrollNonce: shouldEnterChannels
              ? state.keyboardScrollNonce + 1
              : state.keyboardScrollNonce,
        );
      } finally {
        _inFlightGroupQueries--;
      }
    }();
    _activeGroupQueryFuture = future;
    _activeGroupQueryToken = token;
    unawaited(
      future.whenComplete(() {
        if (identical(_activeGroupQueryFuture, future)) {
          _activeGroupQueryFuture = null;
          _activeGroupQueryToken = null;
        }
      }),
    );
    return future;
  }

  Future<void> _enterChannelsFromSelectedGroup() async {
    final selectedKey = state.selectedGroupKey;
    if (_pendingGroupDebounceTimer?.isActive == true &&
        _pendingDebouncedGroupKey == selectedKey &&
        _pendingDebouncedGroupToken == _selectGroupToken) {
      final token = _pendingDebouncedGroupToken!;
      _pendingGroupDebounceTimer?.cancel();
      _pendingGroupDebounceTimer = null;
      _pendingDebouncedGroupKey = null;
      _pendingDebouncedGroupToken = null;
      _enterChannelsWhenGroupLoaded = true;
      await _loadGroupChannelsIntoState(
        selectedKey,
        playlistId: state.activePlaylistId,
        token: token,
        triggeredByKeyboard: true,
      );
      return;
    }

    final inFlight = _activeGroupQueryFuture;
    if (_groupQueryInFlight &&
        inFlight != null &&
        _activeGroupQueryToken == _selectGroupToken) {
      _enterChannelsWhenGroupLoaded = true;
      await inFlight;
      return;
    }

    if (state.visibleChannels.isNotEmpty) {
      setFocusZone(GuideFocusZone.channels);
    }
  }

  void setFocusZone(GuideFocusZone zone) {
    if (zone != GuideFocusZone.header) {
      _lastLiveFocusZone = zone;
    }
    if (zone == GuideFocusZone.categories && state.isSidebarCollapsed) {
      state = state.copyWith(
        isSidebarCollapsed: false,
        focusZone: zone,
        keyboardScrollNonce: state.keyboardScrollNonce + 1,
      );
      return;
    }
    if (zone == GuideFocusZone.channels || zone == GuideFocusZone.epg) {
      final ensured = _ensureHighlightedChannelInVisibleList();
      final prog = ensured != null ? _bestProgramForChannelInView(ensured) : null;
      state = state.copyWith(
        focusZone: zone,
        highlightedChannel: ensured,
        clearHighlightedChannel: ensured == null,
        selectedProgram: prog,
        clearSelectedProgram: prog == null,
        keyboardScrollNonce: state.keyboardScrollNonce + 1,
      );
      return;
    }
    state = state.copyWith(
      focusZone: zone,
      keyboardScrollNonce: state.keyboardScrollNonce + 1,
    );
  }

  void enterHeaderFocus() {
    if (state.focusZone != GuideFocusZone.header) {
      _lastLiveFocusZone = state.focusZone;
      state = state.copyWith(focusZone: GuideFocusZone.header);
    }
  }

  void leaveHeaderFocus() {
    if (state.focusZone == GuideFocusZone.header) {
      final target = (_lastLiveFocusZone == GuideFocusZone.channels ||
                  _lastLiveFocusZone == GuideFocusZone.epg) &&
              state.visibleChannels.isEmpty
          ? GuideFocusZone.categories
          : _lastLiveFocusZone;
      setFocusZone(target);
    }
  }

  void cycleLiveFocusColumn() {
    switch (state.focusZone) {
      case GuideFocusZone.header:
        setFocusZone(GuideFocusZone.categories);
      case GuideFocusZone.categories:
        if (_hasPendingGroupLoadForSelected) {
          unawaited(_enterChannelsFromSelectedGroup());
        } else if (state.visibleChannels.isNotEmpty) {
          setFocusZone(GuideFocusZone.channels);
        }
      case GuideFocusZone.channels:
        if (state.visibleChannels.isNotEmpty) {
          setFocusZone(GuideFocusZone.epg);
        } else {
          setFocusZone(GuideFocusZone.categories);
        }
      case GuideFocusZone.epg:
        setFocusZone(GuideFocusZone.categories);
    }
  }

  Channel? _ensureHighlightedChannelInVisibleList() {
    final list = state.visibleChannels;
    if (list.isEmpty) return null;
    final cur = state.highlightedChannel;
    if (cur != null && list.any((c) => c.id == cur.id)) {
      return cur;
    }
    final playing = state.playingChannel;
    if (playing != null && list.any((c) => c.id == playing.id)) {
      return playing;
    }
    return list.first;
  }

  Future<bool> navigateGuideVertical(int delta) async {
    if (state.focusZone == GuideFocusZone.header) return false;
    _lastKeyboardNavAt = DateTime.now();

    if (state.focusZone == GuideFocusZone.categories) {
      final groups = state.groups;
      if (groups.isEmpty) return false;
      final idx = groups.indexWhere((g) => g.key == state.selectedGroupKey);
      if (delta < 0 && idx <= 0) return false;
      final nextIdx =
          idx < 0 ? 0 : (idx + delta).clamp(0, groups.length - 1);
      if (nextIdx != idx) {
        final targetKey = groups[nextIdx].key;
        final cacheKey = _groupCacheKey(state.activePlaylistId, targetKey);
        if (_groupChannelsCache.containsKey(cacheKey) ||
            debugGroupKeyboardDebounce > Duration.zero) {
          await selectGroup(targetKey, triggeredByKeyboard: true);
        } else {
          unawaited(selectGroup(targetKey, triggeredByKeyboard: true));
        }
        return true;
      }
      return false;
    }

    final list = state.visibleChannels;
    if (list.isEmpty) return false;
    final current = _ensureHighlightedChannelInVisibleList();
    final idx =
        current == null ? -1 : list.indexWhere((c) => c.id == current.id);
    if (delta < 0 && idx <= 0) return false;
    final nextIdx = idx < 0 ? 0 : (idx + delta).clamp(0, list.length - 1);
    if (nextIdx == idx && state.highlightedChannel?.id == list[nextIdx].id) {
      return false;
    }
    final target = list[nextIdx];

    final prog = _bestProgramForChannelInView(target);
    state = state.copyWith(
      highlightedChannel: target,
      selectedProgram: prog,
      clearSelectedProgram: prog == null,
      keyboardScrollNonce: state.keyboardScrollNonce + 1,
    );
    return true;
  }

  /// Returns `true` when pressing Left at the leftmost column (`categories`)
  /// should step out into the Top Header Bar (`TV | Películas | Series`).
  bool navigateGuideHorizontal(int delta) {
    if (state.focusZone == GuideFocusZone.header) return false;
    _lastKeyboardNavAt = DateTime.now();

    // 1. CATEGORIES -> CHANNELS (right) or TOP HEADER BAR (left)
    if (state.focusZone == GuideFocusZone.categories) {
      if (delta > 0) {
        if (_hasPendingGroupLoadForSelected) {
          unawaited(_enterChannelsFromSelectedGroup());
        } else if (state.visibleChannels.isNotEmpty) {
          setFocusZone(GuideFocusZone.channels);
        }
        return false;
      }
      if (delta < 0) {
        return true;
      }
      return false;
    }

    // 2. CHANNELS -> CATEGORIES (left) or EPG (right)
    if (state.focusZone == GuideFocusZone.channels) {
      if (delta < 0) {
        setFocusZone(GuideFocusZone.categories);
        return false;
      }
      if (delta > 0) {
        final ch = _ensureHighlightedChannelInVisibleList();
        if (ch == null) return false;
        final prog = _bestProgramForChannelInView(ch);
        _lastLiveFocusZone = GuideFocusZone.epg;
        state = state.copyWith(
          focusZone: GuideFocusZone.epg,
          highlightedChannel: ch,
          selectedProgram: prog,
          clearSelectedProgram: prog == null,
          keyboardScrollNonce: state.keyboardScrollNonce + 1,
        );
      }
      return false;
    }

    // 3. EPG -> navigate programs left/right, returning cleanly to CHANNELS at the start
    final ch = _ensureHighlightedChannelInVisibleList();
    if (ch == null) {
      if (delta < 0) setFocusZone(GuideFocusZone.channels);
      return false;
    }

    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final allProgs = AppDatabase.lookupChannelPrograms(ch, state.epgWindowMap)
        .where((p) => p.endUtcMs > nowMs - 3600000)
        .toList();

    if (allProgs.isEmpty) {
      if (delta < 0) {
        setFocusZone(GuideFocusZone.channels);
      } else {
        shiftTimelineHours(1);
      }
      return false;
    }

    final currProg = state.selectedProgram;
    var curIdx = currProg == null
        ? allProgs.indexWhere((p) => p.isLiveAt(DateTime.now()))
        : allProgs.indexWhere((p) => p.id == currProg.id);
    if (curIdx < 0) curIdx = 0;

    final liveIdx = allProgs.indexWhere((p) => p.isLiveAt(DateTime.now()));
    final baseIdx = liveIdx >= 0 ? liveIdx : 0;

    if (delta < 0 && curIdx <= baseIdx) {
      setFocusZone(GuideFocusZone.channels);
      return false;
    }

    final nextIdx = (curIdx + delta).clamp(0, allProgs.length - 1);
    if (delta > 0 && nextIdx == curIdx) {
      shiftTimelineHours(1);
      return false;
    }
    final nextProg = allProgs[nextIdx];

    var nextStart = state.timelineStartLocal;
    final winStartMs = nextStart.toUtc().millisecondsSinceEpoch;
    final winEndMs = nextStart
        .add(Duration(hours: state.timelineVisibleHours))
        .toUtc()
        .millisecondsSinceEpoch;

    if (nextProg.startUtcMs >= winEndMs || nextProg.endUtcMs <= winStartMs) {
      final pLocal = nextProg.startLocal;
      nextStart = DateTime(pLocal.year, pLocal.month, pLocal.day, pLocal.hour);
    }

    state = state.copyWith(
      selectedProgram: nextProg,
      timelineStartLocal: nextStart,
    );
    return false;
  }

  Future<void> confirmGuideSelection() async {
    if (state.focusZone == GuideFocusZone.categories) {
      await _enterChannelsFromSelectedGroup();
      return;
    }

    final ch = _ensureHighlightedChannelInVisibleList();
    if (ch == null) return;
    await activateChannelTwoStep(ch, program: state.selectedProgram);
  }

  EpgProgram? _bestProgramForChannelInView(Channel ch) {
    final live = AppDatabase.lookupLiveProgram(ch, state.nowPlayingEpg);
    if (live != null) return live;
    final list = AppDatabase.lookupChannelPrograms(ch, state.epgWindowMap);
    return list.isNotEmpty ? list.first : null;
  }

  void setSortMode(ChannelSortMode mode) {
    _invalidateGroupChannelsCache();
    final sorted = _applySort(state.visibleChannels, mode);
    state = state.copyWith(sortMode: mode, visibleChannels: sorted);
  }

  void toggleSidebar() {
    final nextCollapsed = !state.isSidebarCollapsed;
    state = state.copyWith(
      isSidebarCollapsed: nextCollapsed,
      focusZone: nextCollapsed ? GuideFocusZone.channels : state.focusZone,
    );
  }

  void setTimelineWindowHours(int hours) {
    state = state.copyWith(timelineVisibleHours: hours);
  }

  void shiftTimelineHours(int deltaHours) {
    final next = state.timelineStartLocal.add(Duration(hours: deltaHours));
    final minBound = DateTime.now().subtract(const Duration(hours: 2));
    final maxBound = DateTime.now().add(const Duration(hours: 24));
    if (next.isBefore(minBound) || next.isAfter(maxBound)) return;
    state = state.copyWith(timelineStartLocal: next);
  }

  void jumpTimelineToNow() {
    final now = DateTime.now();
    state = state.copyWith(
      timelineStartLocal: DateTime(now.year, now.month, now.day, now.hour),
    );
  }

  void inspectChannelAndProgram(
    Channel channel, [
    EpgProgram? program,
    bool fromHover = false,
  ]) {
    if (fromHover &&
        _lastKeyboardNavAt != null &&
        DateTime.now().difference(_lastKeyboardNavAt!) <
            const Duration(milliseconds: 500)) {
      return;
    }
    final resolvedProg =
        program ?? AppDatabase.lookupLiveProgram(channel, state.nowPlayingEpg);
    if (state.highlightedChannel?.id == channel.id &&
        state.selectedProgram?.id == resolvedProg?.id &&
        state.focusZone == GuideFocusZone.channels) {
      return;
    }
    state = state.copyWith(
      highlightedChannel: channel,
      selectedProgram: resolvedProg,
      clearSelectedProgram: resolvedProg == null,
      focusZone: GuideFocusZone.channels,
    );
  }

  Future<void> activateChannelTwoStep(
    Channel channel, {
    EpgProgram? program,
  }) async {
    if (state.playingChannel?.id == channel.id && state.isGuideOpen) {
      state = state.copyWith(isGuideOpen: false, isSearchOpen: false);
      return;
    }
    await playChannel(channel, keepGuideOpen: true, selectedProgram: program);
  }

  void _cancelLiveStartupWatchdog() {
    _liveStartupWatchdogTimer?.cancel();
    _liveStartupWatchdogTimer = null;
  }

  Future<void> _waitForMountedVideoFrame() async {
    try {
      final binding = WidgetsBinding.instance;
      if (binding.rootElement == null) return;
      binding.scheduleFrame();
      await binding.endOfFrame.timeout(const Duration(milliseconds: 250));
    } catch (_) {}
  }

  void _startLiveStartupWatchdog({
    required int epoch,
    required Channel channel,
    required EpgProgram? program,
    required bool isReconnect,
  }) {
    _cancelLiveStartupWatchdog();
    if (!debugEnableLiveStartupWatchdog) return;
    _liveStartupWatchdogTimer = Timer(liveStartupWatchdogTimeout, () {
      _liveStartupWatchdogTimer = null;
      if (_isDisposed ||
          _streamLoadEpoch != epoch ||
          state.playingChannel?.id != channel.id ||
          state.playingVod != null) {
        return;
      }
      final vp = player.state.videoParams;
      if ((vp.w ?? 0) > 0 && (vp.h ?? 0) > 0) return;
      if (!state.isBuffering &&
          player.state.playing &&
          player.state.position >= const Duration(seconds: 2)) {
        return;
      }
      if (state.errorMessage != null) return;

      if (!isReconnect && _reconnectAttempts == 0) {
        _reconnectAttempts = 1;
        unawaited(
          playChannel(
            channel,
            keepGuideOpen: state.isGuideOpen,
            selectedProgram: program,
            isReconnect: true,
          ),
        );
        return;
      }

      state = state.copyWith(
        isBuffering: false,
        errorMessage:
            'No se pudo cargar la señal del canal. Pulsa Reintentar o elige otra señal.',
      );
    });
  }

  Future<void> playChannel(
    Channel channel, {
    bool keepGuideOpen = false,
    EpgProgram? selectedProgram,
    bool isReconnect = false,
    bool isSoftwareFallback = false,
    bool preserveEpgOrigin = false,
  }) async {
    _vodExtraHeaders.clear();
    if (state.playingVod != null) {
      await _persistActiveVodResume();
    }
    _reconnectTimer?.cancel();
    _codecFallbackTimer?.cancel();
    _cancelLiveStartupWatchdog();
    if (!isReconnect) {
      _reconnectAttempts = 0;
    }
    _resetQualityRuntimeForNewStream();
    final epoch = ++_streamLoadEpoch;
    if (isSoftwareFallback) {
      _swFallbackTriedEpoch = epoch;
    }
    _pendingResumeVodId = null;
    _pendingResumeSec = 0;
    final wasGuideOpen = state.isGuideOpen;
    final wasInOtherSection = state.activeSection != AppSection.live;
    final preserveOrigin =
        preserveEpgOrigin || isReconnect || isSoftwareFallback;
    if (preserveOrigin) {
      _epgReturnChannel ??= state.playingChannel ?? channel;
      if (_epgReturnGroupKey == null &&
          wasGuideOpen &&
          state.activeSection == AppSection.live) {
        _epgReturnGroupKey = state.selectedGroupKey;
      }
    } else {
      _epgReturnChannel = channel;
      _epgReturnGroupKey =
          (wasGuideOpen && state.activeSection == AppSection.live)
              ? state.selectedGroupKey
              : null;
    }

    final prog =
        selectedProgram ?? AppDatabase.lookupLiveProgram(channel, state.nowPlayingEpg);

    final nextRecents = <Channel>[
      channel,
      ...state.recentChannels.where((c) => c.id != channel.id),
    ].take(12).toList();

    final sameFamily = state.playingChannel != null &&
        state.playingChannel!.playlistId == channel.playlistId &&
        state.playingChannel!.normalizedName.isNotEmpty &&
        state.playingChannel!.normalizedName == channel.normalizedName &&
        state.playingChannelVariants.isNotEmpty;

    // Emit loading & fullscreen section state immediately before slow player
    // stop/baseline awaits so UI mounts MODE B (Video) on the very first frame.
    state = state.copyWith(
      activeSection: AppSection.live,
      clearPlayingVod: true,
      playingSeriesEpisodes: const [],
      playingChannel: channel,
      playingChannelVariants:
          sameFamily ? state.playingChannelVariants : [channel],
      recentChannels: nextRecents,
      highlightedChannel: (preserveOrigin && !keepGuideOpen)
          ? (state.highlightedChannel ?? _epgReturnChannel ?? channel)
          : channel,
      selectedProgram: prog,
      clearSelectedProgram: prog == null,
      isGuideOpen: keepGuideOpen ? state.isGuideOpen : false,
      isSearchOpen: false,
      isBuffering: true,
      clearError: true,
      streamMetrics: const StreamMetrics(),
      keyboardScrollNonce: state.keyboardScrollNonce + 1,
    );

    if (!sameFamily) {
      unawaited(
        _repo.getChannelVariants(channel).then((variants) {
          if (_streamLoadEpoch != epoch || state.playingChannel?.id != channel.id) {
            return;
          }
          state = state.copyWith(playingChannelVariants: variants);
        }).catchError((_) {}),
      );
    }

    // Persist recents & refresh group summary counts off the critical zapping
    // path so libmpv starts opening the stream without waiting on SQLite writes.
    _invalidateGroupChannelsCache(AppConstants.groupRecents);
    final activePlForGroups = state.activePlaylistId;
    final includeHiddenForGroups = state.showHiddenGroups;
    unawaited(
      _repo.markWatched(channel).then((_) async {
        if (_isDisposed) return;
        _scheduleCloudSync();
        if (_streamLoadEpoch != epoch) return;
        final groups = await _repo.getGroupSummaries(
          includeHidden: includeHiddenForGroups,
          playlistId: activePlForGroups,
        );
        if (_isDisposed ||
            _streamLoadEpoch != epoch ||
            state.activePlaylistId != activePlForGroups) {
          return;
        }
        state = state.copyWith(groups: groups);
      }).catchError((Object e, StackTrace st) {
        AppLog.swallowed('lib/player/iptv_player_controller.dart: markWatched error', e, st);
      }),
    );

    await player.stop();
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    await _waitForPlayerBaselineReady();
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    final ua = (channel.userAgent != null && channel.userAgent!.isNotEmpty)
        ? channel.userAgent!
        : AppConstants.defaultUserAgent;
    await _setPlayerProperty(
      'hwdec',
      isSoftwareFallback ? 'no' : PlatformCapabilities.hwdecValue,
    );
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty('user-agent', ua);
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty('referrer', channel.referrer ?? '');
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty('start', 'none');
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    await _setPlayerProperty('sid', 'no');
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    await _applySilentAutoQuality();
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    final shouldWaitAndroidSurface =
        debugForceAndroidSurfaceWait ?? PlatformCapabilities.isAndroid;
    final enteringFullscreenFromUi =
        (wasGuideOpen || wasInOtherSection) && !state.isGuideOpen;
    if (shouldWaitAndroidSurface) {
      if (enteringFullscreenFromUi) {
        await _waitForMountedVideoFrame();
        if (_isDisposed || _streamLoadEpoch != epoch) return;
      }
      try {
        final waitOverride = debugWaitVideoPlatformOverride;
        if (waitOverride != null) {
          await waitOverride().timeout(const Duration(seconds: 4));
        } else if (_hasVideoController) {
          await videoController.platform.future
              .timeout(const Duration(seconds: 4));
        }
      } catch (e, st) {
        AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      }
      if (_isDisposed || _streamLoadEpoch != epoch) return;
      if (enteringFullscreenFromUi) {
        await _waitForMountedVideoFrame();
      }
    }
    if (_isDisposed || _streamLoadEpoch != epoch) return;

    final httpHeaders = <String, String>{
      'User-Agent': (channel.userAgent != null && channel.userAgent!.isNotEmpty)
          ? channel.userAgent!
          : AppConstants.defaultUserAgent,
      if (channel.referrer != null && channel.referrer!.isNotEmpty)
        'Referer': channel.referrer!,
    };

    await player.open(
      Media(channel.streamUrl, httpHeaders: httpHeaders),
      play: true,
    );
    if (_isDisposed || _streamLoadEpoch != epoch) return;
    _scheduleInitialAndroidMetricsPoll(epoch);
    _startLiveStartupWatchdog(
      epoch: epoch,
      channel: channel,
      program: prog,
      isReconnect: isReconnect,
    );
  }

  Future<void> zapRelative(int delta) async {
    final list = state.visibleChannels;
    if (list.isEmpty) return;
    final current = state.playingChannel;
    if (current == null) {
      await playChannel(list.first, keepGuideOpen: state.isGuideOpen);
      return;
    }
    var idx = _indexOfChannel(list, current);
    if (idx < 0 && _epgReturnChannel != null) {
      idx = _indexOfChannel(list, _epgReturnChannel!);
    }
    final nextIdx = idx < 0 ? 0 : (idx + delta + list.length) % list.length;
    await playChannel(list[nextIdx], keepGuideOpen: state.isGuideOpen);
  }

  Future<void> toggleFavorite(Channel channel) async {
    await _repo.toggleFavorite(channel);
    _invalidateGroupChannelsCache();
    _scheduleCloudSync();
    final nextFav = !channel.isFavorite;
    final updated = state.visibleChannels.map((c) {
      if (c.id == channel.id) return c.copyWith(isFavorite: nextFav);
      return c;
    }).toList();

    final groups = await _repo.getGroupSummaries(
      includeHidden: state.showHiddenGroups,
      playlistId: state.activePlaylistId,
    );

    Channel? hi = state.highlightedChannel;
    if (hi?.id == channel.id) hi = hi!.copyWith(isFavorite: nextFav);
    Channel? pl = state.playingChannel;
    if (pl?.id == channel.id) pl = pl!.copyWith(isFavorite: nextFav);

    state = state.copyWith(
      visibleChannels: state.selectedGroupKey == AppConstants.groupFavorites
          ? updated.where((c) => c.isFavorite).toList()
          : _applySort(updated, state.sortMode),
      groups: groups,
      highlightedChannel: hi,
      playingChannel: pl,
    );
    showToast(
      nextFav
          ? 'Añadido a favoritos: ${channel.name}'
          : 'Quitado de favoritos: ${channel.name}',
    );
  }

  Future<void> toggleFavoriteActive() async {
    if (state.playingVod != null && !state.isGuideOpen) {
      await toggleVodFavorite(state.playingVod!);
      return;
    }
    final target = state.isGuideOpen
        ? (state.highlightedChannel ?? state.playingChannel)
        : state.playingChannel;
    if (target != null) {
      await toggleFavorite(target);
    }
  }

  Future<void> clearRecents() async {
    await _repo.clearRecents();
    _scheduleCloudSync();
    await reloadLibrary();
    showToast('Historial reciente borrado');
  }

  Future<void> toggleGroupHidden(String groupName) async {
    await _repo.toggleGroupHidden(groupName);
    _scheduleCloudSync();
    await reloadLibrary();
  }

  void toggleShowHiddenGroups() {
    state = state.copyWith(showHiddenGroups: !state.showHiddenGroups);
    reloadLibrary();
  }

  int _indexOfChannel(List<Channel> channels, Channel target) {
    final targetId = target.id;
    if (targetId != null) {
      final byId = channels.indexWhere((c) => c.id == targetId);
      if (byId >= 0) return byId;
    }
    return channels.indexWhere((c) => c.streamUrl == target.streamUrl);
  }

  Channel? _findMatchingChannel(List<Channel> channels, Channel target) {
    final idx = _indexOfChannel(channels, target);
    return idx >= 0 ? channels[idx] : null;
  }

  Future<void> toggleGuide([bool? open]) async {
    final next = open ?? !state.isGuideOpen;
    if (!next && !state.hasActivePlayback) return;
    if (next && state.playingVod != null) {
      await exitVodToCatalog();
      return;
    }
    if (next && state.playingChannel != null) {
      final anchor = _epgReturnChannel ?? state.playingChannel!;
      var targetGroupKey = state.selectedGroupKey;
      var targetChannels = state.visibleChannels;
      var matched = _findMatchingChannel(targetChannels, anchor);

      if (matched == null) {
        _cancelPendingGroupDebounce();
        final candidateGroups = <String>[];
        final preferredGroup = _epgReturnGroupKey;
        if (preferredGroup != null &&
            state.groups.any((g) => g.key == preferredGroup)) {
          candidateGroups.add(preferredGroup);
        }
        if (state.groups.any((g) => g.key == anchor.groupName) &&
            !candidateGroups.contains(anchor.groupName)) {
          candidateGroups.add(anchor.groupName);
        }
        if (!candidateGroups.contains(AppConstants.groupAll)) {
          candidateGroups.add(AppConstants.groupAll);
        }

        final token = ++_selectGroupToken;
        for (var i = 0; i < candidateGroups.length; i++) {
          final groupKey = candidateGroups[i];
          final cacheKey = _groupCacheKey(state.activePlaylistId, groupKey);
          var loaded = _groupChannelsCache[cacheKey];
          if (loaded == null) {
            final raw = await _repo.getChannelsForGroup(
              groupKey,
              playlistId: state.activePlaylistId,
            );
            if (_isDisposed || token != _selectGroupToken) return;
            loaded = _applySort(raw, state.sortMode);
            _groupChannelsCache[cacheKey] = loaded;
          }
          final found = _findMatchingChannel(loaded, anchor);
          if (i == 0 || found != null) {
            targetGroupKey = groupKey;
            targetChannels = loaded;
            matched = found;
          }
          if (found != null) break;
        }
      }

      final highlighted = matched ?? anchor;
      EpgProgram? liveProg =
          AppDatabase.lookupLiveProgram(highlighted, state.nowPlayingEpg);
      if (liveProg == null && state.epgWindowMap.isNotEmpty) {
        final progs = AppDatabase.lookupChannelPrograms(
          highlighted,
          state.epgWindowMap,
        );
        final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        liveProg = progs.where((p) => p.isLiveAtMs(nowMs)).firstOrNull ??
            (progs.isNotEmpty ? progs.first : null);
      }

      state = state.copyWith(
        isGuideOpen: true,
        isSearchOpen: false,
        activeSection: AppSection.live,
        selectedGroupKey: targetGroupKey,
        visibleChannels: targetChannels,
        highlightedChannel: highlighted,
        selectedProgram: liveProg,
        clearSelectedProgram: liveProg == null,
        focusZone: GuideFocusZone.channels,
        keyboardScrollNonce: state.keyboardScrollNonce + 1,
      );
      final flushedDeferredEpg = _flushDeferredEpgRefreshIfEligible();
      _onFullscreenPlaybackExited(allowDeferredEpgRefresh: false);
      if (!flushedDeferredEpg && !_epgWindowLoaded) {
        unawaited(ensureEpgWindowLoaded());
      }
      return;
    }

    state = state.copyWith(
      isGuideOpen: next,
      isSearchOpen: next ? false : state.isSearchOpen,
      focusZone: next ? GuideFocusZone.channels : state.focusZone,
      keyboardScrollNonce: state.keyboardScrollNonce + 1,
    );
    if (next) {
      final flushedDeferredEpg = _flushDeferredEpgRefreshIfEligible();
      _onFullscreenPlaybackExited(allowDeferredEpgRefresh: false);
      if (!flushedDeferredEpg &&
          state.activeSection == AppSection.live &&
          !_epgWindowLoaded) {
        unawaited(ensureEpgWindowLoaded());
      }
    }
  }

  void toggleSearch([bool? open]) {
    final next = open ?? !state.isSearchOpen;
    state = state.copyWith(
      isSearchOpen: next,
      clearPendingSearchQuery: !next,
      pendingSearchLiveOnly: next ? state.pendingSearchLiveOnly : false,
    );
  }

  void openSearchWithQuery(String query, {bool liveOnly = false}) {
    final trimmed = query.trim();
    state = state.copyWith(
      isSearchOpen: true,
      pendingSearchQuery: trimmed.isNotEmpty ? trimmed : null,
      clearPendingSearchQuery: trimmed.isEmpty,
      pendingSearchLiveOnly: liveOnly,
    );
  }

  static String _localDayKey(DateTime local) {
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Silently refreshes XMLTV EPG once per local calendar day when playlists
  /// have EPG URLs configured and today's update has not succeeded yet.
  Future<bool> maybeAutoRefreshDailyEpg({
    DateTime? nowLocal,
    bool forceCheck = false,
  }) async {
    if (_isDisposed ||
        _autoEpgCheckInFlight ||
        state.isSyncingEpg ||
        state.isLoadingData ||
        state.playlists.isEmpty) {
      return false;
    }
    final hasEpgUrls = state.playlists.any(
      (p) => p.epgUrl != null && p.epgUrl!.trim().isNotEmpty,
    );
    if (!hasEpgUrls) return false;

    if (_isFullscreenPlaybackActive) {
      _dailyEpgDeferredDuringPlayback = true;
      _deferredDailyEpgNowLocal = nowLocal;
      _deferredDailyEpgForceCheck = _deferredDailyEpgForceCheck || forceCheck;
      return false;
    }

    final refLocal = (nowLocal ?? DateTime.now()).toLocal();
    final dayKey = _localDayKey(refLocal);
    if (!forceCheck && _lastAutoEpgAttemptDayKey == dayKey) {
      return false;
    }

    _autoEpgCheckInFlight = true;
    try {
      final status = await _repo.getEpgUpdateStatus();
      if (_isDisposed || state.isSyncingEpg) return false;
      if (!status.needsDailyRefresh(nowLocal: refLocal)) {
        _lastAutoEpgAttemptDayKey = dayKey;
        return false;
      }

      _lastAutoEpgAttemptDayKey = dayKey;
      await refreshAllEpg(silent: true);
      return true;
    } finally {
      _autoEpgCheckInFlight = false;
    }
  }

  Future<void> refreshAllEpg({bool silent = false}) async {
    if (state.isSyncingEpg || _isDisposed) return;
    final epgUrls = state.playlists
        .map((p) => p.epgUrl?.trim())
        .whereType<String>()
        .where((u) => u.isNotEmpty)
        .toSet();
    if (epgUrls.isEmpty) {
      if (!silent) {
        showToast('No hay ninguna URL XMLTV configurada en tus listas');
      }
      return;
    }

    state = state.copyWith(isSyncingEpg: true);
    if (!silent) {
      showToast('Actualizando guía EPG en segundo plano...');
    }
    try {
      final total = await _repo.syncEpgUrls(epgUrls.toList());
      if (_isDisposed) return;
      await _refreshEpgMapsFromDb(forceRefresh: true);
      if (!silent && !_isDisposed) {
        showToast('Guía EPG actualizada ($total programas)');
      }
    } catch (e, st) {
      AppLog.swallowed('EPG refresh failed', e, st);
      if (!silent && !_isDisposed) {
        final message = e.toString().replaceFirst('Exception: ', '');
        showToast('Error al actualizar la EPG: $message');
      }
    } finally {
      if (!_isDisposed) {
        state = state.copyWith(isSyncingEpg: false);
      }
    }
  }

  Future<void> setBackgroundQualityMode(VideoQualityPreset preset) async {
    _lastAutoSignature = '';
    _tvFallbackEpoch = -1;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_qualityPresetPrefKey, preset.name);
    if (_isDisposed) return;
    state = state.copyWith(
      activeQualityProfile: VideoQualityProfile.fromPreset(preset),
    );
    await _waitForPlayerBaselineReady();
    if (_isDisposed) return;
    await _applySilentAutoQuality();
    if (PlatformCapabilities.isAndroid &&
        PlatformCapabilities.androidDirectSurfaceMode &&
        preset != VideoQualityPreset.original) {
      showToast(
        'MediaCodec Directo activo: sin filtros. Cambia a Motor hardware directo y reinicia.',
      );
    } else {
      showToast('Mejora de imagen: ${preset.label}');
    }
  }

  Future<void> setAndroidDirectSurfaceMode(bool enabled) async {
    PlatformCapabilities.androidDirectSurfaceMode = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(
      PlatformCapabilities.androidDirectSurfacePrefKey,
      enabled,
    );
    showToast(
      enabled
          ? 'Modo Ultra Fluido (MediaCodec Directo) guardado — reinicia la app para aplicar'
          : 'Modo Hardware Compatible guardado — reinicia la app para aplicar',
    );
  }

  /// Handles OS lifecycle transitions:
  /// - `resumed`: triggers daily EPG auto-refresh check.
  /// - `detached` (all platforms) or `paused`/`hidden` on Android / Android TV:
  ///   stops live playback to cut background audio/reconnects, and saves/pauses
  ///   active VOD playback. Desktop keeps playing across `paused`/`hidden`.
  Future<void> handleAppLifecycleState(
    AppLifecycleState lifecycle, {
    bool? isAndroidOverride,
  }) async {
    if (_isDisposed) return;
    if (lifecycle == AppLifecycleState.resumed) {
      unawaited(maybeAutoRefreshDailyEpg());
      return;
    }

    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    final shouldHaltPlayback = lifecycle == AppLifecycleState.detached ||
        (isAndroid &&
            (lifecycle == AppLifecycleState.paused ||
                lifecycle == AppLifecycleState.hidden));
    if (!shouldHaltPlayback) return;

    if (state.playingChannel != null) {
      await _stopLivePlaybackInternal(
        showFeedback: false,
        resumeDeferredBackground: false,
      );
    }
    if (state.playingVod != null) {
      await _persistActiveVodResume();
      if (state.isPlaying || player.state.playing) {
        try {
          await player.pause();
        } catch (e, st) {
          AppLog.swallowed(
            'lib/player/iptv_player_controller.dart: lifecycle pause failed',
            e,
            st,
          );
        }
        if (!_isDisposed && state.isPlaying) {
          state = state.copyWith(isPlaying: false);
        }
      }
    }
  }

  Future<void> stopLivePlayback({bool showFeedback = false}) =>
      _stopLivePlaybackInternal(showFeedback: showFeedback);

  Future<void> _stopLivePlaybackInternal({
    bool showFeedback = false,
    bool resumeDeferredBackground = true,
  }) async {
    _epgReturnChannel = null;
    _epgReturnGroupKey = null;
    if (state.playingChannel == null) return;
    _reconnectTimer?.cancel();
    _codecFallbackTimer?.cancel();
    _cancelLiveStartupWatchdog();
    _reconnectAttempts = 0;
    _resetQualityRuntimeForNewStream();
    _streamLoadEpoch++;
    state = state.copyWith(
      clearPlayingChannel: true,
      isPlaying: false,
      isBuffering: false,
      clearError: true,
      streamMetrics: const StreamMetrics(),
    );
    if (resumeDeferredBackground) {
      _onFullscreenPlaybackExited();
    }
    try {
      await player.stop();
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
    }
  }

  Future<void> togglePlayPause() async {
    if (!state.hasActivePlayback) return;
    await player.playOrPause();
  }

  Future<void> toggleMute() async {
    final next = !state.isMuted;
    state = state.copyWith(isMuted: next);
    showToast(next ? 'Silenciado' : 'Volumen ${state.volume.round()}%');
    await player.setVolume(next ? 0 : state.volume);
  }

  static ({double volume, bool isMuted}) computeNextVolume({
    required double currentVolume,
    required bool isMuted,
    required double delta,
  }) {
    final base = isMuted ? 0.0 : currentVolume;
    final next = (base + delta).clamp(0.0, 100.0);
    return (volume: next, isMuted: next <= 0.1);
  }

  Future<void> adjustVolume(double delta) async {
    final resolved = computeNextVolume(
      currentVolume: state.volume,
      isMuted: state.isMuted,
      delta: delta,
    );
    state = state.copyWith(volume: resolved.volume, isMuted: resolved.isMuted);
    showToast(
      resolved.isMuted ? 'Silenciado' : 'Volumen ${resolved.volume.round()}%',
    );
    await player.setVolume(resolved.volume);
  }

  void _resetQualityRuntimeForNewStream() {
    _initialMetricsTimer?.cancel();
    _initialMetricsTimer = null;
    _lastAutoSignature = '';
    _activeShaders = const [];
    _autoDecisionSummary = '';
    _activeEnhancementMode = '';
    _tvEnhanceActive = false;
    _tvFallbackEpoch = -1;
  }

  void _scheduleInitialAndroidMetricsPoll(int epoch) {
    _initialMetricsTimer?.cancel();
    if (_isDesktopPlatform || _isDisposed) return;
    _initialMetricsTimer = Timer(
      const Duration(milliseconds: 2500),
      () {
        if (_isDisposed ||
            _streamLoadEpoch != epoch ||
            !state.hasActivePlayback) {
          return;
        }
        unawaited(_pollMetricsAndAutoAdapt(fromInitialProbe: true));
      },
    );
  }

  @visibleForTesting
  Future<void> pollMetricsForTesting({bool fromInitialProbe = false}) =>
      _pollMetricsAndAutoAdapt(fromInitialProbe: fromInitialProbe);

  Future<void> _applySilentAutoQuality({
    VideoQualityProfile? profileOverride,
  }) async {
    final epoch = _streamLoadEpoch;
    final metrics = state.streamMetrics;
    final profile = profileOverride ?? state.activeQualityProfile;
    AppliedPipelineReport report;
    try {
      report = await _qualityEngine.applyProfile(
        player,
        profile,
        metrics,
        isDesktopOverride: _isDesktopPlatform,
        propertySetterOverride: debugQualityPropertySetter,
      );
    } catch (e, st) {
      AppLog.swallowed('lib/player/iptv_player_controller.dart: swallowed error', e, st);
      report = await _qualityEngine.applyProfile(
        player,
        VideoQualityProfile.fromPreset(VideoQualityPreset.original),
        metrics,
        isDesktopOverride: _isDesktopPlatform,
        propertySetterOverride: debugQualityPropertySetter,
      );
    }
    if (_streamLoadEpoch != epoch) return;
    _activeShaders = report.activeShaderNames;
    _autoDecisionSummary = report.autoDecisionSummary;
    _activeEnhancementMode = report.activeEnhancementMode;
    _tvEnhanceActive = report.tvEnhancementActive;
    state = state.copyWith(
      streamMetrics: state.streamMetrics.copyWith(
        activeShaderNames: _activeShaders,
        autoDecisionSummary: _autoDecisionSummary,
        activeEnhancementMode: _activeEnhancementMode,
      ),
    );
  }

  Future<void> _pollMetricsAndAutoAdapt({bool fromInitialProbe = false}) async {
    if (!state.hasActivePlayback) return;
    final isDesktop = _isDesktopPlatform;
    if (!isDesktop &&
        !fromInitialProbe &&
        !state.isGuideOpen &&
        !_tvEnhanceActive &&
        state.streamMetrics.hasVideo) {
      return;
    }

    final previous = state.streamMetrics;
    final metrics = debugPollMetricsOverride != null
        ? await debugPollMetricsOverride!()
        : await _qualityEngine.pollStreamMetrics(
            player,
            activeShaderNames: _activeShaders,
            autoDecisionSummary: _autoDecisionSummary,
            activeEnhancementMode: _activeEnhancementMode,
          );
    if (_isDisposed || !state.hasActivePlayback) return;
    if (metrics != previous) {
      state = state.copyWith(streamMetrics: metrics);
    }

    if (!isDesktop) {
      if (_tvEnhanceActive &&
          _tvFallbackEpoch != _streamLoadEpoch &&
          _qualityEngine.shouldFallbackFromTvEnhancement(
            previous: previous,
            current: metrics,
            enhancementActive: _tvEnhanceActive,
          )) {
        _tvFallbackEpoch = _streamLoadEpoch;
        _lastAutoSignature = '';
        await _applySilentAutoQuality(
          profileOverride:
              VideoQualityProfile.fromPreset(VideoQualityPreset.original),
        );
        return;
      }
      if (_tvFallbackEpoch == _streamLoadEpoch) return;
      final preset = state.activeQualityProfile.preset;
      if (preset == VideoQualityPreset.auto) {
        if (!metrics.hasVideo) return;
        final directSurface = PlatformCapabilities.androidDirectSurfaceMode;
        final (resolved, _) = _qualityEngine.resolveAdaptiveProfile(
          state.activeQualityProfile,
          metrics,
          isDesktopOverride: false,
          directSurfaceOverride: directSurface,
        );
        final plan = _qualityEngine.buildTvPipelinePlan(
          resolved,
          metrics,
          directSurfaceMode: directSurface,
        );
        if (!plan.enhancementActive && !_tvEnhanceActive) {
          return;
        }
        final effectiveFps =
            metrics.fps > 1 ? metrics.fps : metrics.containerFps;
        final signature =
            '${metrics.width}x${metrics.height}_${metrics.isInterlaced}_${metrics.isHdr}_${metrics.isLowBitrate}_${effectiveFps <= 30}';
        if (plan.enhancementActive != _tvEnhanceActive ||
            signature != _lastAutoSignature) {
          _lastAutoSignature = signature;
          await _applySilentAutoQuality();
        }
        return;
      }
      final shouldAdapt = preset == VideoQualityPreset.tvEnhance ||
          preset == VideoQualityPreset.lite;
      if (shouldAdapt && metrics.hasVideo) {
        final signature =
            '${metrics.width}x${metrics.height}_${metrics.isInterlaced}_${metrics.isHdr}';
        if (signature != _lastAutoSignature) {
          _lastAutoSignature = signature;
          await _applySilentAutoQuality();
        }
      }
      return;
    }

    if (state.activeQualityProfile.preset == VideoQualityPreset.auto &&
        metrics.hasVideo) {
      final signature =
          '${metrics.width}x${metrics.height}_${metrics.isInterlaced}_${metrics.isHdr}_${metrics.isLowBitrate}_${metrics.fps >= 48}';
      if (signature != _lastAutoSignature) {
        _lastAutoSignature = signature;
        await _applySilentAutoQuality();
      }
    }
  }

  void _handleTransientCodecError(String rawError) {
    final epoch = _streamLoadEpoch;
    final currentVp = player.state.videoParams;
    if ((currentVp.w ?? 0) > 0 && (currentVp.h ?? 0) > 0) {
      // Video is already rendering (e.g. minor mid-GOP TS corruption) — ignore silently.
      return;
    }

    if (_codecFallbackTimer?.isActive == true) return;

    _codecFallbackTimer = Timer(const Duration(seconds: 3), () async {
      if (_streamLoadEpoch != epoch || !state.hasActivePlayback) return;
      final vp = player.state.videoParams;
      if ((vp.w ?? 0) > 0 && (vp.h ?? 0) > 0) return;

      // On Android / Fire TV, if hardware decode failed to produce any frame after 3s,
      // automatically retry once with software decoding instead of looping forever.
      if (PlatformCapabilities.isAndroid && _swFallbackTriedEpoch != epoch) {
        final ch = state.playingChannel;
        final vod = state.playingVod;
        if (ch != null) {
          await playChannel(
            ch,
            keepGuideOpen: state.isGuideOpen,
            isSoftwareFallback: true,
          );
          return;
        }
        if (vod != null) {
          await playVod(
            vod,
            seriesEpisodes: state.playingSeriesEpisodes,
            isSoftwareFallback: true,
          );
          return;
        }
      }

      state = state.copyWith(errorMessage: rawError);
    });
  }

  void _scheduleAutoReconnect() {
    final channel = state.playingChannel;
    if (channel == null || _reconnectAttempts >= 4) return;
    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySec = _reconnectAttempts * 2;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (state.playingChannel?.id == channel.id) {
        playChannel(
          channel,
          keepGuideOpen: state.isGuideOpen,
          isReconnect: true,
        );
      }
    });
  }

  void showToast(String message) {
    _toastTimer?.cancel();
    state = state.copyWith(statusToast: message);
    _toastTimer = Timer(const Duration(seconds: 2, milliseconds: 500), () {
      state = state.copyWith(clearToast: true);
    });
  }

  static String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  void _disposeResources() {
    _isDisposed = true;
    _reloadToken++;
    _creditsHydrationToken++;
    _metricsTimer?.cancel();
    _initialMetricsTimer?.cancel();
    _epgRefreshTimer?.cancel();
    _reconnectTimer?.cancel();
    _codecFallbackTimer?.cancel();
    _cancelLiveStartupWatchdog();
    _resumeSaveTimer?.cancel();
    _toastTimer?.cancel();
    _moviePeopleRefreshTimer?.cancel();
    _seriesPeopleRefreshTimer?.cancel();
    _enrichmentFlushTimer?.cancel();
    _deferredEpgTimer?.cancel();
    _deferredDailyEpgTimer?.cancel();
    _deferredVodTimer?.cancel();
    _epgRefreshDeferredDuringPlayback = false;
    _dailyEpgDeferredDuringPlayback = false;
    _deferredDailyEpgNowLocal = null;
    _deferredDailyEpgForceCheck = false;
    _epgWindowLoadInFlight = null;
    _epgReturnChannel = null;
    _epgReturnGroupKey = null;
    _cancelHomePrewarm();
    _cancelPendingGroupDebounce();
    for (final s in _subs) {
      s.cancel();
    }
    player.dispose();
  }
}
