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
/// the library, Home feeds (VOD lite, Sports, Live Movies + enrichment), and
/// up to 3 Hero artwork images under a strict global cap ([maxWait]).
class KromaStartupGate extends ConsumerStatefulWidget {
  final Widget child;
  final Duration maxWait;
  final bool debugSkipImagePrecache;

  const KromaStartupGate({
    super.key,
    required this.child,
    this.maxWait = const Duration(seconds: 8),
    this.debugSkipImagePrecache = false,
  });

  @override
  ConsumerState<KromaStartupGate> createState() => _KromaStartupGateState();
}

class _KromaStartupGateState extends ConsumerState<KromaStartupGate> {
  static const Duration _heroPrecacheTimeout = Duration(milliseconds: 1500);
  static const int _maxHeroPrecacheUrls = 3;

  bool _unlocked = false;
  bool _preloadStarted = false;
  String _statusLabel = 'Cargando biblioteca...';
  double _phaseProgress = 0.28;
  Timer? _deadlineTimer;
  Completer<void>? _libraryReadyCompleter;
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

    _deadlineTimer = Timer(widget.maxWait, _unlock);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _unlocked || _preloadStarted) return;
      _preloadStarted = true;
      unawaited(_runPreloadSequence());
    });
  }

  @override
  void dispose() {
    _deadlineTimer?.cancel();
    _deadlineTimer = null;
    final pending = _libraryReadyCompleter;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
    super.dispose();
  }

  void _unlock() {
    _deadlineTimer?.cancel();
    _deadlineTimer = null;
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

  Future<void> _safeRun(String taskName, Future<void> Function() action) async {
    try {
      await action();
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/home/startup_splash_gate.dart: $taskName failed',
        e,
        st,
      );
    }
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

    // Phase 2: preload Home rails in parallel (each isolated against errors).
    _setPhase('Preparando Inicio...', 0.65);
    final ctrl = ref.read(kromaControllerProvider.notifier);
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
        () => ref
            .read(sportsScheduleProvider.notifier)
            .ensureLoaded(fullWeek: false),
      ),
      _safeRun(
        'homeLiveMovies.ensureLoaded',
        () => ref
            .read(homeLiveMoviesProvider.notifier)
            .ensureLoaded(awaitEnrichment: true),
      ),
    ]);
    if (!mounted || _unlocked) return;

    // Phase 3: opportunistically precache up to 3 Hero images if budget remains.
    final elapsed = DateTime.now().difference(_startedAt);
    final remaining = widget.maxWait - elapsed;
    if (!widget.debugSkipImagePrecache &&
        remaining > const Duration(milliseconds: 250)) {
      final urls = _collectHeroImageUrls();
      if (urls.isNotEmpty) {
        _setPhase('Precargando portada...', 0.90);
        final budget =
            remaining < _heroPrecacheTimeout ? remaining : _heroPrecacheTimeout;
        await Future.wait(
          urls.map(_safePrecacheImage),
        ).timeout(budget, onTimeout: () => const <void>[]);
      }
    }

    _unlock();
  }

  List<String> _collectHeroImageUrls() {
    final kroma = ref.read(kromaControllerProvider);
    final sportsEvents = ref.read(sportsScheduleProvider).events;
    final liveMovies = ref.read(homeLiveMoviesProvider).movies;

    final continueWatching = <VodItem>[
      ...kroma.movieHomeData.continueWatching,
      ...kroma.seriesHomeData.continueWatching,
    ]..sort((a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0));

    final slides = selectHomeHeroSlides(
      sportsEvents: sportsEvents,
      liveMovies: liveMovies,
      continueWatching: continueWatching,
      topMovies: kroma.movieHomeData.topMovies.take(12).toList(growable: false),
      topSeries:
          kroma.seriesHomeData.topSeries.take(12).toList(growable: false),
      maxSlides: PlatformCapabilities.isAndroidTv ? 4 : 6,
    );

    final urls = <String>[];
    final seen = <String>{};

    void tryAdd(String? raw) {
      if (urls.length >= _maxHeroPrecacheUrls) return;
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) return;
      if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
        return;
      }
      if (seen.add(trimmed)) {
        urls.add(trimmed);
      }
    }

    for (final slide in slides) {
      if (urls.length >= _maxHeroPrecacheUrls) break;
      switch (slide) {
        case LiveTvMovieHeroItem(:final movie):
          tryAdd(movie.backdropUrl ?? movie.posterUrl);
        case ContinueWatchingHeroItem(:final item):
          tryAdd(item.backdropUrl ?? item.posterUrl);
        case FeaturedVodHeroItem(:final movie):
          tryAdd(movie.backdropUrl ?? movie.posterUrl);
        case FeaturedSeriesHeroItem(:final series):
          tryAdd(series.backdropUrl ?? series.posterUrl);
        case LiveSportHeroItem():
          break;
      }
    }
    return urls;
  }

  Future<void> _safePrecacheImage(String url) async {
    if (!mounted || _unlocked) return;
    try {
      await precacheImage(CachedNetworkImageProvider(url), context);
    } catch (e, st) {
      AppLog.swallowed(
        'lib/features/home/startup_splash_gate.dart: hero precache failed',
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
