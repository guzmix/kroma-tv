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
/// the library, Home/Sports feeds (VOD lite, cached full-week Sports + News,
/// Live Movies with bounded enrichment), the native player engine baseline,
/// and Hero + initial Home rail cover artwork under a strict global cap
/// ([maxWait]).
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

  const KromaStartupGate({
    super.key,
    required this.child,
    this.maxWait,
    this.debugSkipImagePrecache = false,
    this.debugExternalFeedTimeout,
    this.debugIsAndroidTvOverride,
    this.debugPrecacheImageOverride,
  });

  static Duration defaultMaxWaitForPlatform({bool? isAndroidTvOverride}) {
    final isTv = isAndroidTvOverride ?? PlatformCapabilities.isAndroidTv;
    return isTv ? const Duration(seconds: 20) : const Duration(seconds: 12);
  }

  @override
  ConsumerState<KromaStartupGate> createState() => _KromaStartupGateState();
}

typedef _StartupPrecacheTarget = ({String url, int? maxWidth});

class _KromaStartupGateState extends ConsumerState<KromaStartupGate> {
  static const Duration _heroPrecacheTimeout = Duration(milliseconds: 3500);
  static const Duration _defaultExternalFeedTimeout =
      Duration(milliseconds: 2500);

  Duration get _effectiveMaxWait =>
      widget.maxWait ?? KromaStartupGate.defaultMaxWaitForPlatform();

  Duration get _effectiveExternalFeedTimeout =>
      widget.debugExternalFeedTimeout ?? _defaultExternalFeedTimeout;

  bool get _isAndroidTv =>
      widget.debugIsAndroidTvOverride ?? PlatformCapabilities.isAndroidTv;

  bool _unlocked = false;
  bool _preloadStarted = false;
  String _statusLabel = 'Cargando biblioteca...';
  double _phaseProgress = 0.28;
  Timer? _deadlineTimer;
  Completer<void>? _libraryReadyCompleter;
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

    // Phase 2: preload Home & Sports rails + player engine baseline in parallel.
    // External network feeds use stale-while-revalidate / bounded timeouts so
    // slow remote APIs never starve Phase 3 image precaching.
    _setPhase('Preparando Inicio...', 0.65);
    final ctrl = ref.read(kromaControllerProvider.notifier);
    final feedTimeout = _effectiveExternalFeedTimeout;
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
      _safeRun(
        'sportsSchedule.ensureLoaded',
        () => ref.read(sportsScheduleProvider.notifier).ensureLoaded(
              fullWeek: true,
              awaitFresh: false,
            ),
        timeout: feedTimeout,
      ),
      _safeRun(
        'sportsNews.ensureLoaded',
        () => ref.read(sportsNewsProvider.notifier).ensureLoaded(),
        timeout: feedTimeout,
      ),
      _safeRun(
        'homeLiveMovies.ensureLoaded',
        () => ref
            .read(homeLiveMoviesProvider.notifier)
            .ensureLoaded(awaitEnrichment: true),
        timeout: feedTimeout,
      ),
      _safeRun(
        'ensurePlayerEngineReady',
        () => ctrl.ensurePlayerEngineReady(),
      ),
    ]);
    if (!mounted || _unlocked) return;

    // Phase 3: opportunistically precache Home Hero + first visible rail covers
    // if budget remains.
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

  List<_StartupPrecacheTarget> _collectStartupImageTargets() {
    final kroma = ref.read(kromaControllerProvider);
    final sportsEvents = ref.read(sportsScheduleProvider).events;
    final sportsNews = ref.read(sportsNewsProvider).items;
    final liveMovies = ref.read(homeLiveMoviesProvider).movies;
    final isTv = _isAndroidTv;

    final maxTotal = isTv ? 10 : 14;
    final maxHeroSlides = isTv ? 4 : 6;
    final initialHeroQuota = isTv ? 3 : 4;
    final heroMaxW = isTv ? 960 : null;
    final continueMaxW = isTv ? 480 : 640;
    final posterMaxW = isTv ? 260 : 360;
    final newsMaxW = isTv ? 480 : null;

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

    final targets = <_StartupPrecacheTarget>[];
    final seen = <String>{};

    bool tryAdd(String? raw, {required int? maxWidth, int? cap}) {
      if (targets.length >= (cap ?? maxTotal)) return false;
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) return false;
      if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
        return false;
      }
      if (seen.add(trimmed)) {
        targets.add((url: trimmed, maxWidth: maxWidth));
        return true;
      }
      return false;
    }

    String? slideArtUrl(HomeHeroItem slide) {
      return switch (slide) {
        LiveTvMovieHeroItem(:final movie) =>
          movie.backdropUrl ?? movie.posterUrl,
        ContinueWatchingHeroItem(:final item) =>
          item.backdropUrl ?? item.posterUrl,
        FeaturedVodHeroItem(:final movie) =>
          movie.backdropUrl ?? movie.posterUrl,
        FeaturedSeriesHeroItem(:final series) =>
          series.backdropUrl ?? series.posterUrl,
        LiveSportHeroItem() => null,
      };
    }

    void addUpTo<T>(
      Iterable<T> items,
      String? Function(T item) urlOf, {
      required int maxAdd,
      required int? maxWidth,
    }) {
      var added = 0;
      for (final item in items) {
        if (added >= maxAdd || targets.length >= maxTotal) break;
        if (tryAdd(urlOf(item), maxWidth: maxWidth)) {
          added++;
        }
      }
    }

    // 1. Primary Hero slides first.
    addUpTo(
      slides,
      slideArtUrl,
      maxAdd: initialHeroQuota,
      maxWidth: heroMaxW,
    );

    // 2. First visible covers of each above-the-fold Home rail so shelves paint
    // immediately on entry instead of showing blank placeholders.
    addUpTo(
      continueWatching,
      (v) => v.backdropUrl ?? v.posterUrl,
      maxAdd: 2,
      maxWidth: continueMaxW,
    );
    addUpTo(
      liveMovies,
      (m) => m.posterUrl ?? m.backdropUrl,
      maxAdd: isTv ? 2 : 3,
      maxWidth: posterMaxW,
    );
    addUpTo(
      kroma.movieHomeData.topMovies,
      (m) => m.posterUrl ?? m.backdropUrl,
      maxAdd: isTv ? 2 : 3,
      maxWidth: posterMaxW,
    );
    addUpTo(
      kroma.seriesHomeData.topSeries,
      (s) => s.posterUrl ?? s.backdropUrl,
      maxAdd: isTv ? 2 : 3,
      maxWidth: posterMaxW,
    );

    // 3. Lead Sports News banner so opening Deportes renders without flash.
    if (sportsNews.isNotEmpty) {
      tryAdd(sportsNews.first.imageUrl, maxWidth: newsMaxW);
    }

    // 4. Fill remaining budget up to maxTotal with extra visible rail covers
    // and any remaining Hero slides (up to ~4-6 per rail).
    if (targets.length < maxTotal) {
      addUpTo(
        continueWatching,
        (v) => v.backdropUrl ?? v.posterUrl,
        maxAdd: 2,
        maxWidth: continueMaxW,
      );
      addUpTo(
        liveMovies,
        (m) => m.posterUrl ?? m.backdropUrl,
        maxAdd: 2,
        maxWidth: posterMaxW,
      );
      addUpTo(
        kroma.movieHomeData.topMovies,
        (m) => m.posterUrl ?? m.backdropUrl,
        maxAdd: 3,
        maxWidth: posterMaxW,
      );
      addUpTo(
        kroma.seriesHomeData.topSeries,
        (s) => s.posterUrl ?? s.backdropUrl,
        maxAdd: 3,
        maxWidth: posterMaxW,
      );
      addUpTo(
        slides,
        slideArtUrl,
        maxAdd: maxHeroSlides,
        maxWidth: heroMaxW,
      );
    }

    return targets;
  }

  Future<void> _safePrecacheImage(_StartupPrecacheTarget target) async {
    if (!mounted || _unlocked) return;
    try {
      final override = widget.debugPrecacheImageOverride;
      if (override != null) {
        await override(target.url, maxWidth: target.maxWidth);
        return;
      }
      final provider = CachedNetworkImageProvider(
        target.url,
        maxWidth: target.maxWidth,
      );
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
