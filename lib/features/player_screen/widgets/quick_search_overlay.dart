import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/stremio_addon.dart';
import '../../../data/models/vod_item.dart';
import '../../../data/services/media_metadata_service.dart';
import '../../../data/services/stremio_addon_service.dart';
import '../../../data/services/vod_taxonomy.dart';
import '../../../player/iptv_player_controller.dart';
import '../../addons/stremio_streams_dialog.dart';
import '../../vod/widgets/vod_detail_dialogs.dart';
import '../../vod/widgets/vod_poster_card.dart';
import '../../../core/utils/app_log.dart';

enum _SearchFilterTab { all, movies, series, live, people, addons }

class _UnifiedSearchItem {
  final SearchHit? liveHit;
  final VodItem? movie;
  final SeriesSummary? series;
  final PersonShelfCard? person;

  const _UnifiedSearchItem.live(this.liveHit)
      : movie = null,
        series = null,
        person = null;
  const _UnifiedSearchItem.movie(this.movie)
      : liveHit = null,
        series = null,
        person = null;
  const _UnifiedSearchItem.series(this.series)
      : liveHit = null,
        movie = null,
        person = null;
  const _UnifiedSearchItem.person(this.person)
      : liveHit = null,
        movie = null,
        series = null;
}

class QuickSearchOverlay extends ConsumerStatefulWidget {
  final ValueChanged<VodItem>? onOpenMovieDetail;
  final ValueChanged<SeriesSummary>? onOpenSeriesDetail;
  final ValueChanged<SearchHit>? onPlayChannel;
  final ValueChanged<PersonShelfCard>? onOpenPerson;
  final VoidCallback? onClose;
  final Future<UnifiedSearchResults> Function(String query)? searchOverride;
  final Future<List<CinemetaMovie>> Function(String query)?
      cinemetaSearchOverride;
  final StremioAddonService? stremioAddonService;
  final http.Client? stremioHttpClient;
  final Future<void> Function(StremioStreamSource source, CinemetaMovie movie)?
      onPlayStremioStream;
  final String? initialQuery;
  final bool initialLiveTab;

  const QuickSearchOverlay({
    super.key,
    this.onOpenMovieDetail,
    this.onOpenSeriesDetail,
    this.onPlayChannel,
    this.onOpenPerson,
    this.onClose,
    this.searchOverride,
    this.cinemetaSearchOverride,
    this.stremioAddonService,
    this.stremioHttpClient,
    this.onPlayStremioStream,
    this.initialQuery,
    this.initialLiveTab = false,
  });

  @override
  ConsumerState<QuickSearchOverlay> createState() => _QuickSearchOverlayState();
}

class _QuickSearchOverlayState extends ConsumerState<QuickSearchOverlay> {
  final _ctrl = TextEditingController();
  final _focusNode = FocusNode(debugLabel: 'QuickSearchInput');
  final _resultsFocusNode = FocusNode(debugLabel: 'QuickSearchResults');
  final _externalFirstFocusNode =
      FocusNode(debugLabel: 'QuickSearchExternalFirst');
  final _tabFocusNodes = {
    for (final tab in _SearchFilterTab.values)
      tab: FocusNode(debugLabel: 'QuickSearchTab_${tab.name}'),
  };
  final _scrollCtrl = ScrollController();
  Timer? _debounce;
  UnifiedSearchResults _results = const UnifiedSearchResults();
  _SearchFilterTab _activeTab = _SearchFilterTab.all;
  int _selectedIdx = 0;
  int _searchToken = 0;
  bool _searching = false;
  bool _resultsFocused = false;
  bool _pendingFocusResults = false;
  bool _pendingFocusExternal = false;
  List<CinemetaMovie> _externalResults = const [];
  bool _externalLoading = false;
  bool _externalSearched = false;
  String? _externalError;
  bool _hasAddons = false;
  bool _addonsLoaded = false;
  Future<void>? _addonsLoadFuture;
  int _externalSearchSeq = 0;

  void _requestInputFocus() {
    if (!mounted || _focusNode.hasFocus) return;
    _focusNode.requestFocus();
  }

  @override
  void initState() {
    super.initState();
    _resultsFocusNode.addListener(_onResultsFocusChange);
    if (widget.initialLiveTab) {
      _activeTab = _SearchFilterTab.live;
    }
    final prefill = widget.initialQuery?.trim();
    if (prefill != null && prefill.isNotEmpty) {
      _ctrl.text = prefill;
      _ctrl.selection = TextSelection.collapsed(offset: prefill.length);
      _searching = true;
      final token = ++_searchToken;
      Future.microtask(() {
        if (mounted) {
          unawaited(_executeSearch(prefill, token));
        }
      });
    }
    _loadAddonsState();
    Future.microtask(_requestInputFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestInputFocus());
  }

  Future<void> _loadAddonsState() {
    if (_addonsLoaded) return Future.value();
    final existing = _addonsLoadFuture;
    if (existing != null) return existing;
    final future = () async {
      final service =
          widget.stremioAddonService ?? StremioAddonService.instance;
      bool hasAddons = false;
      try {
        hasAddons = (await service.loadAddons()).isNotEmpty;
      } catch (e, st) {
        AppLog.swallowed('lib/features/player_screen/widgets/quick_search_overlay.dart: swallowed error', e, st);
        hasAddons = false;
      }
      _addonsLoaded = true;
      if (!mounted) return;
      if (hasAddons != _hasAddons) {
        setState(() {
          _hasAddons = hasAddons;
          if (!hasAddons && _activeTab == _SearchFilterTab.addons) {
            _activeTab = _SearchFilterTab.all;
          }
        });
        final q = _ctrl.text.trim();
        if (hasAddons &&
            q.length >= 2 &&
            !_searching &&
            !_externalLoading &&
            !_externalSearched) {
          setState(() {
            _externalLoading = true;
            _externalError = null;
            _externalSearched = false;
            _externalResults = const [];
          });
          unawaited(_runExternalSearch(q, _searchToken));
        }
      }
    }();
    _addonsLoadFuture = future;
    return future;
  }

  void _onResultsFocusChange() {
    if (!mounted) return;
    final has = _resultsFocusNode.hasFocus;
    if (has != _resultsFocused) {
      setState(() => _resultsFocused = has);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _resultsFocusNode.removeListener(_onResultsFocusChange);
    _ctrl.dispose();
    _focusNode.dispose();
    _resultsFocusNode.dispose();
    _externalFirstFocusNode.dispose();
    for (final node in _tabFocusNodes.values) {
      node.dispose();
    }
    _scrollCtrl.dispose();
    super.dispose();
  }

  UnifiedSearchResults? _cachedFilteredResults;
  _SearchFilterTab? _cachedFilteredTab;
  List<_UnifiedSearchItem> _cachedFilteredItems = const [];

  List<_UnifiedSearchItem> get _filteredItems {
    if (identical(_cachedFilteredResults, _results) &&
        _cachedFilteredTab == _activeTab) {
      return _cachedFilteredItems;
    }
    final List<_UnifiedSearchItem> items;
    switch (_activeTab) {
      case _SearchFilterTab.all:
        items = [
          ..._results.people.take(3).map(_UnifiedSearchItem.person),
          ..._results.movies.map(_UnifiedSearchItem.movie),
          ..._results.series.map(_UnifiedSearchItem.series),
          ..._results.liveHits.map(_UnifiedSearchItem.live),
        ];
      case _SearchFilterTab.movies:
        items = _results.movies.map(_UnifiedSearchItem.movie).toList();
      case _SearchFilterTab.series:
        items = _results.series.map(_UnifiedSearchItem.series).toList();
      case _SearchFilterTab.live:
        items = _results.liveHits.map(_UnifiedSearchItem.live).toList();
      case _SearchFilterTab.people:
        items = _results.people.map(_UnifiedSearchItem.person).toList();
      case _SearchFilterTab.addons:
        items = const [];
    }
    _cachedFilteredResults = _results;
    _cachedFilteredTab = _activeTab;
    _cachedFilteredItems = items;
    return items;
  }

  List<_SearchFilterTab> get _availableTabs => [
        _SearchFilterTab.all,
        _SearchFilterTab.movies,
        _SearchFilterTab.series,
        _SearchFilterTab.live,
        if (_results.people.isNotEmpty) _SearchFilterTab.people,
        if (_hasAddons) _SearchFilterTab.addons,
      ];

  void _closeOverlay() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      ref.read(kromaControllerProvider.notifier).toggleSearch(false);
    }
  }

  Future<void> _executeSearch(String q, int token) async {
    final query = q.trim();
    final addonsInstalled = _hasAddons;
    final startExternalEarly = addonsInstalled && query.length >= 2;
    if (startExternalEarly) {
      if (!mounted || token != _searchToken) return;
      setState(() {
        _externalLoading = true;
        _externalError = null;
        _externalSearched = false;
        _externalResults = const [];
      });
      unawaited(_runExternalSearch(q, token));
    }
    final UnifiedSearchResults res;
    if (widget.searchOverride != null) {
      res = await widget.searchOverride!(q);
    } else {
      final repo = ref.read(iptvRepositoryProvider);
      final plId = ref.read(kromaControllerProvider).activePlaylistId;
      res = await repo.searchUnified(q, playlistId: plId);
    }
    if (!mounted || token != _searchToken) return;
    final shouldFocusResults = _pendingFocusResults;
    _pendingFocusResults = false;
    final catalogEmpty = res.movies.isEmpty &&
        res.series.isEmpty &&
        res.liveHits.isEmpty &&
        res.people.isEmpty;
    final addonsInstalledNow = _hasAddons;
    final shouldSearchExternalAfter =
        !addonsInstalledNow && catalogEmpty && query.length >= 2;
    final shouldStartExternalLate =
        !startExternalEarly && addonsInstalledNow && query.length >= 2;
    setState(() {
      _results = res;
      _selectedIdx = 0;
      _searching = false;
      if (!startExternalEarly) {
        _externalResults = const [];
        _externalError = null;
        _externalSearched = false;
        _externalLoading =
            shouldStartExternalLate || shouldSearchExternalAfter;
      }
      if (_activeTab == _SearchFilterTab.people && res.people.isEmpty) {
        _activeTab = _SearchFilterTab.all;
      }
      if (_activeTab == _SearchFilterTab.addons && !_hasAddons) {
        _activeTab = _SearchFilterTab.all;
      }
      if (addonsInstalled &&
          catalogEmpty &&
          _activeTab == _SearchFilterTab.all &&
          query.length >= 2) {
        _activeTab = _SearchFilterTab.addons;
      }
    });
    if (shouldStartExternalLate || shouldSearchExternalAfter) {
      unawaited(_runExternalSearch(q, token));
    }
    if (shouldFocusResults) {
      if (_activeTab == _SearchFilterTab.addons && _hasAddons) {
        if (!_externalLoading && _externalResults.isNotEmpty) {
          _pendingFocusExternal = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _focusExternalList();
          });
        } else {
          _pendingFocusExternal = true;
        }
      } else if (_filteredItems.isNotEmpty) {
        _pendingFocusExternal = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _resultsFocusNode.requestFocus();
        });
      } else if (shouldStartExternalLate || shouldSearchExternalAfter) {
        _pendingFocusExternal = true;
      }
    }
  }

  Future<void> _runExternalSearch(String q, int token) async {
    final launchedQuery = q.trim();
    final seq = ++_externalSearchSeq;
    if (mounted && token == _searchToken) {
      setState(() {
        _externalLoading = true;
        _externalError = null;
        _externalSearched = false;
        _externalResults = const [];
      });
    }
    try {
      final rows = await (widget.cinemetaSearchOverride != null
          ? widget.cinemetaSearchOverride!(launchedQuery)
          : MediaMetadataService.instance.searchCinemetaMovies(launchedQuery));
      if (!mounted ||
          token != _searchToken ||
          seq != _externalSearchSeq ||
          launchedQuery != _ctrl.text.trim()) {
        return;
      }
      final shouldFocus = _pendingFocusExternal &&
          (_activeTab == _SearchFilterTab.addons ||
              (!_hasAddons && _filteredItems.isEmpty));
      if (shouldFocus) _pendingFocusExternal = false;
      setState(() {
        _externalResults = rows;
        _externalLoading = false;
        _externalSearched = true;
        _externalError = null;
      });
      if (shouldFocus && rows.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusExternalList();
        });
      }
    } catch (e, st) {
      AppLog.swallowed('lib/features/player_screen/widgets/quick_search_overlay.dart: swallowed error', e, st);
      if (!mounted ||
          token != _searchToken ||
          seq != _externalSearchSeq ||
          launchedQuery != _ctrl.text.trim()) {
        return;
      }
      _pendingFocusExternal = false;
      setState(() {
        _externalResults = const [];
        _externalLoading = false;
        _externalSearched = true;
        _externalError =
            'No se pudo buscar en Cinemeta. Comprueba tu conexión e inténtalo de nuevo.';
      });
    }
  }

  void _retryExternalSearch() {
    final q = _ctrl.text.trim();
    if (q.length < 2 || _externalLoading) return;
    setState(() {
      _externalLoading = true;
      _externalError = null;
      _externalSearched = false;
      _externalResults = const [];
    });
    _runExternalSearch(q, _searchToken);
  }

  void _focusExternalList() {
    if (_externalFirstFocusNode.canRequestFocus) {
      _externalFirstFocusNode.requestFocus();
    }
  }

  Future<void> _activateExternalMovie(CinemetaMovie movie) async {
    final navContext = Navigator.of(context, rootNavigator: true).context;
    final controller = ref.read(kromaControllerProvider.notifier);
    final playOverride = widget.onPlayStremioStream;
    _closeOverlay();
    await showDialog<void>(
      context: navContext,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (_) => StremioStreamsDialog(
        movie: movie,
        service: widget.stremioAddonService,
        httpClient: widget.stremioHttpClient,
        onPlay: (source) async {
          if (playOverride != null) {
            await playOverride(source, movie);
          } else {
            await controller.playExternalStream(
              title: movie.name,
              url: source.url,
              headers: source.headers,
              imdbId: movie.imdbId,
              year: movie.year,
              posterUrl: movie.posterUrl,
              description: movie.description,
              imdbRating: movie.imdbRating,
            );
          }
        },
      ),
    );
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _pendingFocusResults = false;
    _pendingFocusExternal = false;
    final q = value.trim();
    if (q.isEmpty) {
      _searchToken++;
      _externalSearchSeq++;
      setState(() {
        _results = const UnifiedSearchResults();
        _selectedIdx = 0;
        _searching = false;
        _externalResults = const [];
        _externalLoading = false;
        _externalSearched = false;
        _externalError = null;
      });
      return;
    }
    setState(() {
      _searching = true;
      _externalResults = const [];
      _externalLoading = _hasAddons && q.length >= 2;
      _externalSearched = false;
      _externalError = null;
    });
    final token = ++_searchToken;
    _externalSearchSeq++;
    _debounce = Timer(const Duration(milliseconds: 140), () {
      _executeSearch(q, token);
    });
  }

  /// Called when the user presses Enter / "Siguiente" / "Buscar" in the text field.
  /// Never auto-opens the first result: closes the on-screen keyboard and moves
  /// focus to the results list so the user can browse and choose freely.
  void _handleInputSubmitted(String value) {
    final q = value.trim();
    if (q.isEmpty) return;

    if (_debounce?.isActive ?? false) {
      _debounce?.cancel();
      final token = ++_searchToken;
      _pendingFocusResults = true;
      _pendingFocusExternal = true;
      setState(() => _searching = true);
      _focusNode.unfocus();
      _executeSearch(q, token);
      return;
    }

    if (_searching) {
      _pendingFocusResults = true;
      _pendingFocusExternal = true;
      _focusNode.unfocus();
      return;
    }

    if (_activeTab == _SearchFilterTab.addons && _hasAddons) {
      if (_externalLoading) {
        _pendingFocusExternal = true;
        _focusNode.unfocus();
      } else if (_externalResults.isNotEmpty) {
        _focusNode.unfocus();
        _focusExternalList();
      }
      return;
    }

    if (_filteredItems.isNotEmpty) {
      _pendingFocusExternal = false;
      _focusResultsList();
    } else if (_externalLoading) {
      _pendingFocusExternal = true;
      _focusNode.unfocus();
    } else if (_externalResults.isNotEmpty) {
      _focusNode.unfocus();
      _focusExternalList();
    }
  }

  void _focusResultsList() {
    _focusNode.unfocus();
    setState(() => _selectedIdx = 0);
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resultsFocusNode.requestFocus();
    });
  }

  void _selectTab(_SearchFilterTab tab, {bool moveFocus = false}) {
    if (_activeTab == tab && !moveFocus) return;
    setState(() {
      _activeTab = tab;
      _selectedIdx = 0;
    });
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
    if (moveFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusActiveTab();
      });
    }
  }

  void _cycleTab(int delta) {
    final tabs = _availableTabs;
    if (tabs.length <= 1) return;
    var idx = tabs.indexOf(_activeTab);
    if (idx < 0) idx = 0;
    final next = (idx + delta + tabs.length) % tabs.length;
    _selectTab(tabs[next], moveFocus: true);
  }

  void _focusActiveTab() {
    final node = _tabFocusNodes[_activeTab];
    if (node != null && node.canRequestFocus) {
      node.requestFocus();
    }
  }

  void _focusCurrentContent() {
    if (_activeTab == _SearchFilterTab.addons && _hasAddons) {
      if (_externalResults.isNotEmpty) _focusExternalList();
      return;
    }
    if (_filteredItems.isNotEmpty) {
      _focusResultsList();
    }
  }

  void _moveSelection(int delta) {
    final items = _filteredItems;
    if (items.isEmpty) return;
    final next = (_selectedIdx + delta).clamp(0, items.length - 1);
    setState(() => _selectedIdx = next);
    if (_scrollCtrl.hasClients) {
      const rowH = 62.0;
      final top = next * rowH;
      final viewport = _scrollCtrl.position.viewportDimension;
      final maxScroll = _scrollCtrl.position.maxScrollExtent;
      if (top < _scrollCtrl.offset) {
        _scrollCtrl.jumpTo(top.clamp(0.0, maxScroll));
      } else if (top + rowH > _scrollCtrl.offset + viewport) {
        _scrollCtrl.jumpTo((top + rowH - viewport).clamp(0.0, maxScroll));
      }
    }
  }

  void _activateItem(_UnifiedSearchItem item) {
    if (item.movie != null) {
      final movie = item.movie!;
      if (widget.onOpenMovieDetail != null) {
        _closeOverlay();
        widget.onOpenMovieDetail!(movie);
      } else {
        final navContext = Navigator.of(context, rootNavigator: true).context;
        _closeOverlay();
        showDialog<void>(
          context: navContext,
          barrierColor: AppColors.canvas,
          builder: (_) => MovieDetailDialog(movie: movie),
        );
      }
      return;
    }

    if (item.series != null) {
      final series = item.series!;
      if (widget.onOpenSeriesDetail != null) {
        _closeOverlay();
        widget.onOpenSeriesDetail!(series);
      } else {
        final navContext = Navigator.of(context, rootNavigator: true).context;
        _closeOverlay();
        showDialog<void>(
          context: navContext,
          barrierColor: AppColors.canvas,
          builder: (_) => SeriesDetailDialog(series: series),
        );
      }
      return;
    }

    if (item.person != null) {
      final person = item.person!;
      _closeOverlay();
      if (widget.onOpenPerson != null) {
        widget.onOpenPerson!(person);
      } else {
        final state = ref.read(kromaControllerProvider);
        final ctrl = ref.read(kromaControllerProvider.notifier);
        if (state.activeSection == AppSection.series) {
          ctrl.openSeriesExplorer(person: person.name);
        } else {
          ctrl.openMovieExplorer(person: person.name);
        }
      }
      return;
    }

    if (item.liveHit != null) {
      final hit = item.liveHit!;
      if (widget.onPlayChannel != null) {
        _closeOverlay();
        widget.onPlayChannel!(hit);
      } else {
        ref.read(kromaControllerProvider.notifier).playChannel(
              hit.channel,
              keepGuideOpen: false,
              selectedProgram: hit.matchedProgram,
            );
      }
    }
  }

  void _activateSelected() {
    final items = _filteredItems;
    if (items.isEmpty) return;
    _activateItem(items[_selectedIdx.clamp(0, items.length - 1)]);
  }

  String? _matchedCreditHint(String? director, String? castNames, String q) {
    if (q.trim().isEmpty) return null;
    for (final d in VodTaxonomy.parsePeopleList(director)) {
      if (VodTaxonomy.matchesSearchQuery(d, q)) return 'Dir. $d';
    }
    for (final c in VodTaxonomy.parsePeopleList(castNames)) {
      if (VodTaxonomy.matchesSearchQuery(c, q)) return 'Reparto: $c';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final modalW = (screen.width - 40).clamp(340.0, 720.0);
    final modalMaxH = (screen.height - 56).clamp(280.0, 580.0);
    final topPad = screen.height < 620 ? 18.0 : 54.0;
    final items = _filteredItems;
    final queryText = _ctrl.text.trim();
    final isAddonsTab = _hasAddons && _activeTab == _SearchFilterTab.addons;
    final totalCount = _results.movies.length +
        _results.series.length +
        _results.liveHits.length +
        _results.people.length;

    return GestureDetector(
      onTap: _closeOverlay,
      child: Container(
        color: Colors.black.withValues(alpha: 0.70),
        alignment: Alignment.topCenter,
        padding: EdgeInsets.only(top: topPad),
        child: GestureDetector(
          onTap: () {},
          child: Container(
            width: modalW,
            constraints: BoxConstraints(maxHeight: modalMaxH),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.hairlineStrong),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.68),
                  blurRadius: 28,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                  child: Focus(
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                        if (!isAddonsTab && items.isNotEmpty) {
                          _focusResultsList();
                        } else if (_externalResults.isNotEmpty) {
                          _focusExternalList();
                        } else if (queryText.isNotEmpty && _hasAddons) {
                          _focusActiveTab();
                        }
                        return KeyEventResult.handled;
                      }
                      if ((event.logicalKey == LogicalKeyboardKey.select ||
                              event.logicalKey ==
                                  LogicalKeyboardKey.gameButtonA) &&
                          event is KeyDownEvent) {
                        SystemChannels.textInput
                            .invokeMethod<void>('TextInput.show');
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.tab &&
                          event is KeyDownEvent) {
                        _cycleTab(
                          HardwareKeyboard.instance.isShiftPressed ? -1 : 1,
                        );
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.escape ||
                          event.logicalKey == LogicalKeyboardKey.goBack) {
                        _closeOverlay();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      controller: _ctrl,
                      focusNode: _focusNode,
                      textInputAction: TextInputAction.search,
                      onChanged: _onChanged,
                      onSubmitted: _handleInputSubmitted,
                      style: const TextStyle(
                        fontSize: 15,
                        color: AppColors.ink,
                      ),
                      decoration: InputDecoration(
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText:
                            'Buscar películas, series, canales, actores o directores',
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: AppColors.inkSecondary,
                        ),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (queryText.isNotEmpty)
                              IconButton(
                                tooltip: 'Limpiar búsqueda',
                                icon: const Icon(
                                  Icons.backspace_outlined,
                                  size: 17,
                                ),
                                color: AppColors.inkMuted,
                                onPressed: () {
                                  _ctrl.clear();
                                  _onChanged('');
                                  _focusNode.requestFocus();
                                },
                              ),
                            IconButton(
                              tooltip: 'Cerrar (Esc)',
                              icon: const Icon(Icons.close_rounded, size: 19),
                              color: AppColors.inkMuted,
                              onPressed: _closeOverlay,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Filter tabs bar when a query is entered
                if (queryText.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _FilterTabChip(
                            key: const ValueKey('quick_search_tab_all'),
                            focusNode: _tabFocusNodes[_SearchFilterTab.all],
                            label: 'Todo',
                            count: totalCount,
                            active: _activeTab == _SearchFilterTab.all,
                            onTap: () => _selectTab(_SearchFilterTab.all),
                            onArrowDown: _focusCurrentContent,
                            onArrowUp: _focusNode.requestFocus,
                            onArrowLeft: () => _cycleTab(-1),
                            onArrowRight: () => _cycleTab(1),
                          ),
                          const SizedBox(width: 6),
                          _FilterTabChip(
                            key: const ValueKey('quick_search_tab_movies'),
                            focusNode: _tabFocusNodes[_SearchFilterTab.movies],
                            label: 'Películas',
                            count: _results.movies.length,
                            active: _activeTab == _SearchFilterTab.movies,
                            onTap: () => _selectTab(_SearchFilterTab.movies),
                            onArrowDown: _focusCurrentContent,
                            onArrowUp: _focusNode.requestFocus,
                            onArrowLeft: () => _cycleTab(-1),
                            onArrowRight: () => _cycleTab(1),
                          ),
                          const SizedBox(width: 6),
                          _FilterTabChip(
                            key: const ValueKey('quick_search_tab_series'),
                            focusNode: _tabFocusNodes[_SearchFilterTab.series],
                            label: 'Series',
                            count: _results.series.length,
                            active: _activeTab == _SearchFilterTab.series,
                            onTap: () => _selectTab(_SearchFilterTab.series),
                            onArrowDown: _focusCurrentContent,
                            onArrowUp: _focusNode.requestFocus,
                            onArrowLeft: () => _cycleTab(-1),
                            onArrowRight: () => _cycleTab(1),
                          ),
                          const SizedBox(width: 6),
                          _FilterTabChip(
                            key: const ValueKey('quick_search_tab_live'),
                            focusNode: _tabFocusNodes[_SearchFilterTab.live],
                            label: 'TV',
                            count: _results.liveHits.length,
                            active: _activeTab == _SearchFilterTab.live,
                            onTap: () => _selectTab(_SearchFilterTab.live),
                            onArrowDown: _focusCurrentContent,
                            onArrowUp: _focusNode.requestFocus,
                            onArrowLeft: () => _cycleTab(-1),
                            onArrowRight: () => _cycleTab(1),
                          ),
                          if (_results.people.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            _FilterTabChip(
                              key: const ValueKey('quick_search_tab_people'),
                              focusNode: _tabFocusNodes[_SearchFilterTab.people],
                              label: 'Reparto',
                              count: _results.people.length,
                              active: _activeTab == _SearchFilterTab.people,
                              onTap: () => _selectTab(_SearchFilterTab.people),
                              onArrowDown: _focusCurrentContent,
                              onArrowUp: _focusNode.requestFocus,
                              onArrowLeft: () => _cycleTab(-1),
                              onArrowRight: () => _cycleTab(1),
                            ),
                          ],
                          if (_hasAddons) ...[
                            const SizedBox(width: 6),
                            _FilterTabChip(
                              key: const ValueKey('quick_search_tab_addons'),
                              focusNode: _tabFocusNodes[_SearchFilterTab.addons],
                              label: 'Addons',
                              count: _externalResults.length,
                              countLabel:
                                  _externalLoading ? '…' : '${_externalResults.length}',
                              active: _activeTab == _SearchFilterTab.addons,
                              onTap: () => _selectTab(_SearchFilterTab.addons),
                              onArrowDown: _focusCurrentContent,
                              onArrowUp: _focusNode.requestFocus,
                              onArrowLeft: () => _cycleTab(-1),
                              onArrowRight: () => _cycleTab(1),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],

                const Divider(height: 1, color: AppColors.hairline),

                if (isAddonsTab)
                  Flexible(child: _buildAddonsTabPanel(queryText))
                else if (_searching)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.ink,
                      ),
                    ),
                  )
                else if (queryText.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(22),
                    child: Text(
                      'Busca por título, canal, programa EPG, actor o director. Al pulsar una película o serie se abrirá su ficha de detalles.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.inkMuted, fontSize: 12.8),
                    ),
                  )
                else if (items.isEmpty)
                  Flexible(child: _buildEmptyCatalogWithExternal(queryText))
                else
                  Flexible(
                    child: Focus(
                      focusNode: _resultsFocusNode,
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        final key = event.logicalKey;
                        if (key == LogicalKeyboardKey.arrowDown) {
                          _moveSelection(1);
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.arrowUp) {
                          if (_selectedIdx <= 0) {
                            if (_hasAddons && queryText.isNotEmpty) {
                              _focusActiveTab();
                            } else {
                              _focusNode.requestFocus();
                            }
                          } else {
                            _moveSelection(-1);
                          }
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.arrowRight) {
                          _cycleTab(1);
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.arrowLeft) {
                          _cycleTab(-1);
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.tab &&
                            event is KeyDownEvent) {
                          _cycleTab(
                            HardwareKeyboard.instance.isShiftPressed ? -1 : 1,
                          );
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.escape ||
                            key == LogicalKeyboardKey.goBack) {
                          _closeOverlay();
                          return KeyEventResult.handled;
                        }
                        if (event is KeyDownEvent &&
                            (key == LogicalKeyboardKey.enter ||
                                key == LogicalKeyboardKey.numpadEnter ||
                                key == LogicalKeyboardKey.select ||
                                key == LogicalKeyboardKey.gameButtonA) &&
                            items.isNotEmpty) {
                          _activateSelected();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: ListView.separated(
                        controller: _scrollCtrl,
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(8),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(
                          height: 1,
                          indent: 12,
                          endIndent: 12,
                          color: AppColors.hairline,
                        ),
                        itemBuilder: (context, idx) {
                          final item = items[idx];
                          final selected = idx == _selectedIdx;
                          return MouseRegion(
                            onEnter: (_) {
                              if (_selectedIdx != idx) {
                                setState(() => _selectedIdx = idx);
                              }
                            },
                            child: _buildResultTile(
                              item,
                              selected,
                              queryText,
                              showFocusRing: selected && _resultsFocused,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyCatalogWithExternal(String queryText) {
    final hasAddonsHint = queryText.trim().length >= 2;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Sin resultados en tu catálogo IPTV.',
            style: TextStyle(color: AppColors.inkMuted, fontSize: 12.8),
          ),
          if (hasAddonsHint) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppColors.hairline),
            const SizedBox(height: 12),
            _buildExternalHeader(),
            const SizedBox(height: 10),
            _buildExternalStatusContent(),
          ],
        ],
      ),
    );
  }

  Widget _buildAddonsTabPanel(String queryText) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildExternalHeader(),
          const SizedBox(height: 10),
          if (queryText.trim().length < 2)
            const Text(
              'Escribe al menos 2 caracteres para buscar películas en addons.',
              style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
            )
          else
            _buildExternalStatusContent(),
        ],
      ),
    );
  }

  Widget _buildExternalHeader() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.extension_outlined,
              size: 17,
              color: AppColors.signalAmber,
            ),
            SizedBox(width: 7),
            Expanded(
              child: Text(
                'En addons',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: 3),
        Text(
          'Resultados externos de Cinemeta (solo películas). No se guardan en tu biblioteca.',
          style: TextStyle(fontSize: 11.3, color: AppColors.inkMuted),
        ),
      ],
    );
  }

  Widget _buildExternalStatusContent() {
    if (_externalLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.ink,
              ),
            ),
            SizedBox(width: 10),
            Text(
              'Buscando películas en addons...',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.inkSecondary,
              ),
            ),
          ],
        ),
      );
    }
    if (_externalError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _externalError!,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: AppColors.inkSecondary,
            ),
          ),
          const SizedBox(height: 10),
          TvFocusable(
            onTap: _retryExternalSearch,
            builder: (context, highlighted, focused) => AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 7,
              ),
              decoration: BoxDecoration(
                color: focused ? Colors.white : AppColors.ink,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: focused ? AppColors.focusRing : Colors.transparent,
                  width: 2,
                ),
              ),
              child: const Text(
                'Reintentar',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.canvas,
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (_externalSearched && _externalResults.isEmpty) {
      return const Text(
        'Sin resultados de películas en addons para esta búsqueda.',
        style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
      );
    }
    if (_externalResults.isNotEmpty) {
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowLeft) {
            _cycleTab(-1);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowRight) {
            _cycleTab(1);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowUp) {
            if (_hasAddons) {
              _focusActiveTab();
            } else {
              _focusNode.requestFocus();
            }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.escape ||
              key == LogicalKeyboardKey.goBack) {
            _closeOverlay();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: FocusTraversalGroup(
          child: Column(
            children: [
              for (var i = 0; i < _externalResults.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: AppColors.hairline),
                _buildExternalMovieTile(
                  _externalResults[i],
                  focusNode: i == 0 ? _externalFirstFocusNode : null,
                ),
              ],
            ],
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildExternalMovieTile(
    CinemetaMovie movie, {
    FocusNode? focusNode,
  }) {
    final meta = [
      'Película',
      if (movie.year != null) '${movie.year}',
      if (movie.imdbRating != null) 'IMDb ${movie.imdbRating}',
    ].join('   ');
    return TvFocusable(
      focusNode: focusNode,
      onTap: () => _activateExternalMovie(movie),
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        margin: const EdgeInsets.symmetric(vertical: 2),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.surfaceLift
              : (highlighted
                  ? AppColors.surfaceLift.withValues(alpha: 0.5)
                  : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: focused ? AppColors.focusRing : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: ListTile(
          dense: true,
          leading: _SearchPosterThumb(
            url: movie.posterUrl,
            fallbackIcon: Icons.local_movies_outlined,
          ),
          title: Text(
            movie.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          subtitle: Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
          ),
          trailing: const Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: AppColors.inkMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildResultTile(
    _UnifiedSearchItem item,
    bool selected,
    String queryText, {
    required bool showFocusRing,
  }) {
    Widget wrapRow(Widget tile) => Material(
          color: showFocusRing
              ? AppColors.surfaceLift
              : (selected
                  ? AppColors.surfaceLift.withValues(alpha: 0.45)
                  : Colors.transparent),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: showFocusRing ? AppColors.focusRing : Colors.transparent,
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: tile,
        );

    if (item.person != null) {
      final p = item.person!;
      final countLabel = p.count == 1 ? '1 título' : '${p.count} títulos';
      return wrapRow(
        ListTile(
          dense: true,
          leading: CircleAvatar(
            radius: 17,
            backgroundColor: AppColors.surfaceElevated,
            child: Icon(
              p.isDirector
                  ? Icons.movie_filter_outlined
                  : Icons.person_outline_rounded,
              size: 18,
              color: p.isDirector
                  ? AppColors.signalAmber
                  : AppColors.inkSecondary,
            ),
          ),
          title: Text(
            p.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          subtitle: Text(
            '${p.isDirector ? "Dirección" : "Reparto"}   $countLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: selected ? AppColors.ink : AppColors.inkMuted,
          ),
          onTap: () => _activateItem(item),
        ),
      );
    }

    if (item.movie != null) {
      final m = item.movie!;
      final creditHint = !VodTaxonomy.matchesSearchQuery(m.cleanTitle, queryText)
          ? _matchedCreditHint(m.director, m.castNames, queryText)
          : null;
      return wrapRow(
        ListTile(
          dense: true,
          leading: _SearchPosterThumb(
            url: m.posterUrl,
            fallbackIcon: Icons.local_movies_outlined,
          ),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  m.cleanTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
              if (m.rating != null) ...[
                const SizedBox(width: 10),
                RatingBadge(rating: m.rating),
              ],
            ],
          ),
          subtitle: Text(
            [
              'Película',
              if (m.year != null) '${m.year}',
              if (m.platform != 'Otros') m.platform,
              if (creditHint != null)
                creditHint
              else if (m.canonicalGenre != 'Otros')
                m.canonicalGenre
              else
                m.groupName,
            ].join('   '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: selected ? AppColors.ink : AppColors.inkMuted,
          ),
          onTap: () => _activateItem(item),
        ),
      );
    }

    if (item.series != null) {
      final s = item.series!;
      final creditHint = !VodTaxonomy.matchesSearchQuery(s.seriesName, queryText)
          ? _matchedCreditHint(s.director, s.castNames, queryText)
          : null;
      return wrapRow(
        ListTile(
          dense: true,
          leading: _SearchPosterThumb(
            url: s.posterUrl,
            fallbackIcon: Icons.video_library_outlined,
          ),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  s.seriesName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
              if (s.rating != null) ...[
                const SizedBox(width: 10),
                RatingBadge(rating: s.rating),
              ],
            ],
          ),
          subtitle: Text(
            [
              'Serie',
              if (s.year != null) '${s.year}',
              if (s.seasonCount > 1) '${s.seasonCount} temp.',
              if (s.platform != 'Otros') s.platform,
              if (creditHint != null)
                creditHint
              else if (s.canonicalGenre != 'Otros')
                s.canonicalGenre
              else
                s.groupName,
            ].join('   '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: selected ? AppColors.ink : AppColors.inkMuted,
          ),
          onTap: () => _activateItem(item),
        ),
      );
    }

    final hit = item.liveHit!;
    return wrapRow(
      ListTile(
        dense: true,
        leading: _SearchChannelThumb(url: hit.channel.logoUrl),
        title: Text(
          hit.channel.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
        subtitle: Text(
          hit.matchedProgram != null
              ? '${hit.matchedProgram!.title}  ${hit.matchedProgram!.timeRangeLabel}   ${hit.channel.groupName}'
              : 'TV en directo   ${hit.channel.groupName}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
        ),
        trailing: Icon(
          Icons.play_arrow_rounded,
          size: 20,
          color: selected ? AppColors.ink : AppColors.inkMuted,
        ),
        onTap: () => _activateItem(item),
      ),
    );
  }
}

class _FilterTabChip extends StatelessWidget {
  final String label;
  final int count;
  final String? countLabel;
  final bool active;
  final FocusNode? focusNode;
  final VoidCallback onTap;
  final VoidCallback? onArrowDown;
  final VoidCallback? onArrowUp;
  final VoidCallback? onArrowLeft;
  final VoidCallback? onArrowRight;

  const _FilterTabChip({
    super.key,
    required this.label,
    required this.count,
    this.countLabel,
    required this.active,
    this.focusNode,
    required this.onTap,
    this.onArrowDown,
    this.onArrowUp,
    this.onArrowLeft,
    this.onArrowRight,
  });

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowDown && onArrowDown != null) {
          onArrowDown!();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp && onArrowUp != null) {
          onArrowUp!();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft && onArrowLeft != null) {
          onArrowLeft!();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight && onArrowRight != null) {
          onArrowRight!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TvFocusable(
        focusNode: focusNode,
        onTap: onTap,
        builder: (context, highlighted, focused) => MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: active
                  ? AppColors.signalAmber.withValues(alpha: 0.16)
                  : (focused
                      ? AppColors.surfaceLift
                      : AppColors.canvas),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: focused
                    ? AppColors.focusRing
                    : (active
                        ? AppColors.signalAmber.withValues(alpha: 0.55)
                        : AppColors.hairline),
                width: focused ? 2 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color:
                        active ? AppColors.signalAmber : AppColors.inkSecondary,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  countLabel ?? '$count',
                  style: TextStyle(
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: active
                        ? AppColors.signalAmber.withValues(alpha: 0.85)
                        : AppColors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchPosterThumb extends StatelessWidget {
  final String? url;
  final IconData fallbackIcon;

  const _SearchPosterThumb({required this.url, required this.fallbackIcon});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: Container(
        width: 32,
        height: 46,
        color: AppColors.surfaceElevated,
        child: (url != null && url!.startsWith('http'))
            ? CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.cover,
                memCacheWidth: 96,
                memCacheHeight: 138,
                maxWidthDiskCache: 120,
                maxHeightDiskCache: 180,
                filterQuality: FilterQuality.low,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                errorWidget: (_, _, _) => Icon(
                  fallbackIcon,
                  size: 17,
                  color: AppColors.signalAmber,
                ),
              )
            : Icon(fallbackIcon, size: 17, color: AppColors.signalAmber),
      ),
    );
  }
}

class _SearchChannelThumb extends StatelessWidget {
  final String? url;
  const _SearchChannelThumb({required this.url});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 34,
      height: 26,
      child: (url != null && url!.startsWith('http'))
          ? CachedNetworkImage(
              imageUrl: url!,
              fit: BoxFit.contain,
              memCacheWidth: 96,
              memCacheHeight: 72,
              maxWidthDiskCache: 120,
              maxHeightDiskCache: 90,
              filterQuality: FilterQuality.low,
              fadeInDuration: Duration.zero,
              fadeOutDuration: Duration.zero,
              errorWidget: (_, _, _) => const Icon(
                Icons.tv_rounded,
                size: 18,
                color: AppColors.inkSecondary,
              ),
            )
          : const Icon(
              Icons.tv_rounded,
              size: 18,
              color: AppColors.inkSecondary,
            ),
    );
  }
}
