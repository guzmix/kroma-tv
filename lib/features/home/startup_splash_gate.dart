import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/live_movies_epg_service.dart';
import '../../player/iptv_player_controller.dart';
import '../sports/sports_provider.dart';
import 'home_live_movies_provider.dart';

/// Startup gate that displays a lightweight KromaTV splash while preloading
/// the library, Home/Sports feeds (VOD lite, EPG window, full-week Sports +
/// News, Live Movies with bounded enrichment), the native player engine
/// baseline, and Hero + initial Home rail cover artwork under a strict global
/// cap ([maxWait]).
typedef StartupPrecacheTarget = ({
  String url,
  int? memCacheWidth,
  int? memCacheHeight,
  int? maxWidthDiskCache,
});

class KromaStartupGate extends ConsumerStatefulWidget {
  final Widget child;
  final Duration? maxWait;
  final bool debugSkipImagePrecache;
  @visibleForTesting
  final Duration? debugExternalFeedTimeout;
  @visibleForTesting
  final bool? debugIsAndroidTvOverride;
  @visibleForTesting
  final Future<void> Function(String url, {int? maxWidth})?
      debugPrecacheImageOverride;
  @visibleForTesting
  final Future<void> Function(
    ImageProvider<Object> provider,
    StartupPrecacheTarget target,
  )? debugPrecacheTargetOverride;

  const KromaStartupGate({
    super.key,
    required this.child,
    this.maxWait,
    this.debugSkipImagePrecache = false,
    this.debugExternalFeedTimeout,
    this.debugIsAndroidTvOverride,
    this.debugPrecacheImageOverride,
    this.debugPrecacheTargetOverride,
  });

  static Duration defaultMaxWaitForPlatform({bool? isAndroidTvOverride}) {
    final isTv = isAndroidTvOverride ?? PlatformCapabilities.isAndroidTv;
    return isTv ? const Duration(seconds: 20) : const Duration(seconds: 12);
  }

  /// Builds the exact [ImageProvider] key that [CachedNetworkImage] registers
  /// in [PaintingBinding.instance.imageCache] so startup precaching produces
  /// 100% RAM cache hits on first Home paint.
  @visibleForTesting
  static ImageProvider<Object> buildPrecacheImageProvider(
    StartupPrecacheTarget target,
  ) {
    final baseProvider = CachedNetworkImageProvider(
      target.url,
      maxWidth: target.maxWidthDiskCache,
    );
    return ResizeImage.resizeIfNeeded(
      target.memCacheWidth,
      target.memCacheHeight,
      baseProvider,
    );
  }

  @override
  ConsumerState<KromaStartupGate> createState() => _KromaStartupGateState();
}

class _KromaStartupGateState extends ConsumerState<KromaStartupGate> {
  static const Duration _heroPrecacheTimeout = Duration(milliseconds: 6000);
  static const Duration _defaultExternalFeedTimeout =
      Duration(milliseconds: 5500);

  Duration get _effectiveMaxWait =>
      widget.maxWait ?? KromaStartupGate.defaultMaxWaitForPlatform();

  Duration get _effectiveExternalFeedTimeout =>
      widget.debugExternalFeedTimeout ?? _defaultExternalFeedTimeout;

  bool get _isAndroidTv =>
      widget.debugIsAndroidTvOverride ?? PlatformCapabilities.isAndroidTv;

  bool get _isAndroid => _isAndroidTv || PlatformCapabilities.isAndroid;

  bool get _isMobileUi => !_isAndroidTv && PlatformCapabilities.useMobileUi;

  bool _unlocked = false;
  bool _preloadStarted = false;
  String _statusLabel = 'Cargando biblioteca...';
  double _phaseProgress = 0.28;
  Timer? _deadlineTimer;
  Completer<void>? _libraryReadyCompleter;
  KromaController? _activeGateController;
  final List<Timer> _phaseTimers = [];
  final List<Completer<void>> _phaseCompleters = [];
  late final DateTime _startedAt;

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();

    final initial = ref.read(kromaControllerProvider);
    if (!initial.isLoadingData && !initial.hasPlaylists) {
      // First-run / onboarding: enter immediately without extra delay.
      _unlocked = true;
      return;
    }

    _deadlineTimer = Timer(_effectiveMaxWait, _unlock);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _unlocked || _preloadStarted) return;
      _preloadStarted = true;
      unawaited(_runPreloadSequence());
    });
  }

  void _releaseStartupGateActive() {
    final ctrl = _activeGateController;
    if (ctrl == null) return;
    _activeGateController = null;
    ctrl.setStartupGateActive(false);
  }

  void _cancelPhaseTimers() {
    for (final t in _phaseTimers) {
      t.cancel();
    }
    _phaseTimers.clear();
    for (final c in _phaseCompleters) {
      if (!c.isCompleted) c.complete();
    }
    _phaseCompleters.clear();
  }

  @override
  void dispose() {
    _releaseStartupGateActive();
    _deadlineTimer?.cancel();
    _deadlineTimer = null;
    _cancelPhaseTimers();
    final pending = _libraryReadyCompleter;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
    super.dispose();
  }

  void _unlock() {
    _releaseStartupGateActive();
    _deadlineTimer?.cancel();
    _deadlineTimer = null;
    _cancelPhaseTimers();
    final pending = _libraryReadyCompleter;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
    if (!mounted || _unlocked) return;
    setState(() => _unlocked = true);
  }

  void _setPhase(String label, double progress) {
    if (!mounted || _unlocked) return;
    if (_statusLabel == label && _phaseProgress == progress) return;
    setState(() {
      _statusLabel = label;
      _phaseProgress = progress;
    });
  }

  Future<void> _awaitWithCancellableBudget(
    Future<void> future,
    Duration budget,
  ) async {
    if (!mounted || _unlocked) return;
    final done = Completer<void>();
    _phaseCompleters.add(done);
    late final Timer timer;
    timer = Timer(budget, () {
      _phaseTimers.remove(timer);
      _phaseCompleters.remove(done);
      if (!done.isCompleted) done.complete();
    });
    _phaseTimers.add(timer);
    unawaited(
      future.whenComplete(() {
        timer.cancel();
        _phaseTimers.remove(timer);
        _phaseCompleters.remove(done);
        if (!done.isCompleted) done.complete();
      }),
    );
    await done.future;
  }

  Future<void> _safeRun(
    String taskName,
    Future<void> Function() action, {
    Duration? timeout,
  }) async {
    final guarded = () async {
      try {
        await action();
      } catch (e, st) {
        AppLog.swallowed(
          'lib/features/home/startup_splash_gate.dart: $taskName failed',
          e,
          st,
        );
      }
    }();
    if (timeout == null) {
      await guarded;
      return;
    }
    await _awaitWithCancellableBudget(guarded, timeout);
  }

  Future<void> _runPreloadSequence() async {
    final ctrl = ref.read(kromaControllerProvider.notifier);
    _activeGateController = ctrl;
    ctrl.setStartupGateActive(true);

    // Phase 1: wait for initial SQLite library load.
    var kroma = ref.read(kromaControllerProvider);
    if (kroma.isLoadingData) {
      _setPhase('Cargando biblioteca...', 0.28);
      final completer = Completer<void>();
      _libraryReadyCompleter = completer;
      // Re-check immediately in case state flipped between read and listener setup.
      if (!ref.read(kromaControllerProvider).isLoadingData) {
        if (!completer.isCompleted) completer.complete();
      } else {
        await completer.future;
      }
      if (!mounted || _unlocked) return;
      kroma = ref.read(kromaControllerProvider);
    }

    // No playlists configured yet -> go straight to onboarding.
    if (!kroma.hasPlaylists) {
      _unlock();
      return;
    }

    // Phase 2: preload local SQLite rails first on one branch (VOD lite + EPG
    // window on non-mobile) before extracting Live Movies so movieHomeData and
    // epgWindowMap are already populated. In parallel, fetch fresh Sports,
    // Sports News, and warm the native player engine under bounded timeouts.
    _setPhase('Preparando Inicio...', 0.65);
    final feedTimeout = _effectiveExternalFeedTimeout;
    final isMobileUi = _isMobileUi;
    await Future.wait([
      () async {
        await Future.wait([
          _safeRun(
            'ensureMoviesLoaded',
            () => ctrl.ensureMoviesLoaded(
              includeExplorerList: false,
              silent: true,
              liteOnly: true,
            ),
          ),
          _safeRun(
            'ensureSeriesLoaded',
            () => ctrl.ensureSeriesLoaded(
              includeExplorerList: false,
              silent: true,
              liteOnly: true,
            ),
          ),
          if (!isMobileUi)
            _safeRun(
              'ensureEpgWindowLoaded',
              () => ctrl.ensureEpgWindowLoaded(),
            ),
        ]);
        if (!mounted || _unlocked) return;
        await _safeRun(
          'homeLiveMovies.ensureLoaded',
          () => ref
              .read(homeLiveMoviesProvider.notifier)
              .ensureLoaded(awaitEnrichment: true),
          timeout: feedTimeout,
        );
      }(),
      _safeRun(
        'sportsSchedule.ensureLoaded',
        () => ref.read(sportsScheduleProvider.notifier).ensureLoaded(
              fullWeek: true,
              awaitFresh: true,
            ),
        timeout: feedTimeout,
      ),
      _safeRun(
        'sportsNews.ensureLoaded',
        () => ref.read(sportsNewsProvider.notifier).ensureLoaded(),
        timeout: feedTimeout,
      ),
      _safeRun(
        'ensurePlayerEngineReady',
        () => ctrl.ensurePlayerEngineReady(),
      ),
    ]);
    if (!mounted || _unlocked) return;

    // Phase 3: opportunistically precache Home Hero + first visible rail covers
    // with exact ResizeImage / disk cache keys so Home paints with 100% RAM hits.
    final elapsed = DateTime.now().difference(_startedAt);
    final remaining = _effectiveMaxWait - elapsed;
    if (!widget.debugSkipImagePrecache &&
        remaining > const Duration(milliseconds: 250)) {
      final targets = _collectStartupImageTargets();
      if (targets.isNotEmpty) {
        _setPhase('Precargando portada...', 0.90);
        final budget =
            remaining < _heroPrecacheTimeout ? remaining : _heroPrecacheTimeout;
        await _awaitWithCancellableBudget(
          Future.wait(targets.map(_safePrecacheImage)),
          budget,
        );
      }
    }

    _unlock();
  }

  List<StartupPrecacheTarget> _collectStartupImageTargets() {
    final kroma = ref.read(kromaControllerProvider);
    final sportsEvents = ref.read(sportsScheduleProvider).events;
    final sportsNews = ref.read(sportsNewsProvider).items;
    final liveMoviesState = ref.read(homeLiveMoviesProvider);
    final liveMovies = liveMoviesState.movies;
    final isTv = _isAndroidTv;
    final isAndroid = _isAndroid;
    final isMobile = _isMobileUi;

    final screenW = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);

    final maxTotal = isTv ? 18 : 24;
    final maxHeroSlides = isTv ? 4 : 6;
    final initialHeroQuota = isTv ? 3 : 4;
    final heroMemW = isTv
        ? (screenW * dpr).round().clamp(720, 1280)
        : (screenW * dpr).round().clamp(960, 1920);
    final continueMemW = isMobile
        ? (236.0 * dpr).round().clamp(240, 520)
        : (isAndroid ? 480 : 680);
    final liveMovieCardW = isMobile ? 260.0 : (isAndroid ? 308.0 : 364.0);
    final liveMovieMemW = isTv
        ? (liveMovieCardW * dpr).round().clamp(360, 520)
        : (liveMovieCardW * dpr).round().clamp(400, 640);
    final posterCacheW = isMobile
        ? (134.0 * dpr).round().clamp(180, 340)
        : (isAndroid ? 220 : 320);
    final newsMemW = isTv ? 480 : null;

    final slides = selectHomeHeroSlides(
      sportsEvents: sportsEvents,
      liveMovies: liveMovies,
      topMovies: kroma.movieHomeData.topMovies.take(12).toList(growable: false),
      topSeries:
          kroma.seriesHomeData.topSeries.take(12).toList(growable: false),
      maxSlides: maxHeroSlides,
    );

    final continueWatching = <VodItem>[
      ...kroma.movieHomeData.continueWatching,
      ...kroma.seriesHomeData.continueWatching,
    ]..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));

    final primaryChannels = kroma.recentChannels.isNotEmpty
        ? kroma.recentChannels
        : kroma.visibleChannels;
    final catalogChannels = liveMoviesState.preferredChannelsByKey.isNotEmpty
        ? liveMoviesState.preferredChannelsByKey.values.toList(growable: false)
        : kroma.visibleChannels.take(40).toList(growable: false);
    final liveChannels = deduplicateHomeChannels(
      primaryChannels: primaryChannels,
      catalogChannels: catalogChannels,
      groups: kroma.groups,
      limit: isTv ? 12 : 15,
    );

    final targets = <StartupPrecacheTarget>[];
    final seen = <String>{};

    bool tryAdd(
      String? raw, {
      required int? memCacheWidth,
      int? memCacheHeight,
      int? maxWidthDiskCache,
      int? cap,
    }) {
      if (targets.length >= (cap ?? maxTotal)) return false;
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) return false;
      if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
        return false;
      }
      final dedupKey =
          '$trimmed|${memCacheWidth ?? ''}|${memCacheHeight ?? ''}|${maxWidthDiskCache ?? ''}';
      if (seen.add(dedupKey)) {
        targets.add((
          url: trimmed,
          memCacheWidth: memCacheWidth,
          memCacheHeight: memCacheHeight,
          maxWidthDiskCache: maxWidthDiskCache,
        ));
        return true;
      }
      return false;
    }

    String? slideArtUrl(HomeHeroItem slide) {
      return switch (slide) {
        LiveTvMovieHeroItem(:final movie) => movie.preferredLandscapeArt,
        ContinueWatchingHeroItem(:final item) =>
          (item.backdropUrl?.trim().isNotEmpty ?? false)
              ? item.backdropUrl
              : item.posterUrl,
        FeaturedVodHeroItem(:final movie) =>
          (movie.backdropUrl?.trim().isNotEmpty ?? false)
              ? movie.backdropUrl
              : movie.posterUrl,
        FeaturedSeriesHeroItem(:final series) =>
          (series.backdropUrl?.trim().isNotEmpty ?? false)
              ? series.backdropUrl
              : series.posterUrl,
        LiveSportHeroItem() => null,
      };
    }

    void addUpTo<T>(
      Iterable<T> items,
      String? Function(T item) urlOf, {
      required int maxAdd,
      required int? memCacheWidth,
      int? memCacheHeight,
      int? maxWidthDiskCache,
    }) {
      var added = 0;
      for (final item in items) {
        if (added >= maxAdd || targets.length >= maxTotal) break;
        if (tryAdd(
          urlOf(item),
          memCacheWidth: memCacheWidth,
          memCacheHeight: memCacheHeight,
          maxWidthDiskCache: maxWidthDiskCache,
        )) {
          added++;
        }
      }
    }

    // 1. Primary Hero slides first.
    addUpTo(
      slides,
      slideArtUrl,
      maxAdd: initialHeroQuota,
      memCacheWidth: heroMemW,
    );

    // 2. First visible covers of each above-the-fold Home rail so shelves paint
    // immediately on entry with exact cache keys.
    addUpTo(
      continueWatching,
      (v) => (v.backdropUrl?.trim().isNotEmpty ?? false)
          ? v.backdropUrl
          : v.posterUrl,
      maxAdd: isTv ? 2 : 3,
      memCacheWidth: continueMemW,
    );
    addUpTo(
      liveMovies,
      (m) => m.preferredLandscapeArt,
      maxAdd: isTv ? 3 : 4,
      memCacheWidth: liveMovieMemW,
    );
    addUpTo(
      liveChannels,
      (ch) => ch.logoUrl,
      maxAdd: isTv ? 3 : 4,
      memCacheWidth: 160,
      memCacheHeight: 120,
      maxWidthDiskCache: 160,
    );
    addUpTo(
      kroma.movieHomeData.topMovies,
      (m) => isMobile ? (m.posterUrl ?? m.backdropUrl) : m.posterUrl,
      maxAdd: isTv ? 3 : 4,
      memCacheWidth: posterCacheW,
      maxWidthDiskCache: posterCacheW,
    );
    addUpTo(
      kroma.seriesHomeData.topSeries,
      (s) => isMobile ? (s.posterUrl ?? s.backdropUrl) : s.posterUrl,
      maxAdd: isTv ? 3 : 4,
      memCacheWidth: posterCacheW,
      maxWidthDiskCache: posterCacheW,
    );

    // 3. Lead Sports News banner so opening Deportes renders without flash.
    if (sportsNews.isNotEmpty) {
      tryAdd(sportsNews.first.imageUrl, memCacheWidth: newsMemW);
    }

    // 4. Fill remaining budget up to maxTotal with extra visible rail covers
    // and any remaining Hero slides.
    if (targets.length < maxTotal) {
      addUpTo(
        continueWatching,
        (v) => (v.backdropUrl?.trim().isNotEmpty ?? false)
            ? v.backdropUrl
            : v.posterUrl,
        maxAdd: 1,
        memCacheWidth: continueMemW,
      );
      addUpTo(
        liveChannels,
        (ch) => ch.logoUrl,
        maxAdd: 1,
        memCacheWidth: 160,
        memCacheHeight: 120,
        maxWidthDiskCache: 160,
      );
      addUpTo(
        liveMovies,
        (m) => m.preferredLandscapeArt,
        maxAdd: 2,
        memCacheWidth: liveMovieMemW,
      );
      addUpTo(
        kroma.movieHomeData.topMovies,
        (m) => isMobile ? (m.posterUrl ?? m.backdropUrl) : m.posterUrl,
        maxAdd: 3,
        memCacheWidth: posterCacheW,
        maxWidthDiskCache: posterCacheW,
      );
      addUpTo(
        kroma.seriesHomeData.topSeries,
        (s) => isMobile ? (s.posterUrl ?? s.backdropUrl) : s.posterUrl,
        maxAdd: 3,
        memCacheWidth: posterCacheW,
        maxWidthDiskCache: posterCacheW,
      );
      addUpTo(
        slides,
        slideArtUrl,
        maxAdd: maxHeroSlides,
        memCacheWidth: heroMemW,
      );
    }

    return targets;
  }

  Future<void> _safePrecacheImage(StartupPrecacheTarget target) async {
    if (!mounted || _unlocked) return;
    try {
      final provider = KromaStartupGate.buildPrecacheImageProvider(target);
      final targetOverride = widget.debugPrecacheTargetOverride;
      if (targetOverride != null) {
        await targetOverride(provider, target);
        return;
      }
      final override = widget.debugPrecacheImageOverride;
      if (override != null) {
        await override(target.url, maxWidth: target.memCacheWidth);
        return;
      }
      await precacheImage(provider, context);
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/home/startup_splash_gate.dart: startup precache failed',
        e,
        st,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<({bool isLoadingData, bool hasPlaylists})>(
      kromaControllerProvider.select(
        (s) => (isLoadingData: s.isLoadingData, hasPlaylists: s.hasPlaylists),
      ),
      (prev, next) {
        if (_unlocked) return;
        if (!next.isLoadingData) {
          final pending = _libraryReadyCompleter;
          if (pending != null && !pending.isCompleted) {
            pending.complete();
          }
          if (!next.hasPlaylists) {
            _unlock();
          }
        }
      },
    );

    return AnimatedSwitcher(
      duration: AppMotion.duration(
        context,
        const Duration(milliseconds: 260),
      ),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: _unlocked
          ? KeyedSubtree(
              key: const ValueKey('kroma_startup_content'),
              child: widget.child,
            )
          : _KromaStartupSplashView(
              key: const ValueKey('kroma_startup_splash'),
              statusLabel: _statusLabel,
              progress: _phaseProgress,
            ),
    );
  }
}

class _KromaStartupSplashView extends StatelessWidget {
  final String statusLabel;
  final double progress;

  const _KromaStartupSplashView({
    super.key,
    required this.statusLabel,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Text(
                    'KROMA',
                    style: TextStyle(
                      fontFamily: AppFonts.display,
                      fontSize: 38,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 3.2,
                      color: AppColors.ink,
                      height: 1.0,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(top: 4),
                    decoration: const BoxDecoration(
                      color: AppColors.signalAmber,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: 180,
                height: 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  child: LinearProgressIndicator(
                    value: disableAnimations ? progress : null,
                    minHeight: 3,
                    backgroundColor: AppColors.hairline,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppColors.signalAmber,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                statusLabel,
                key: const Key('kroma_startup_status_label'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
