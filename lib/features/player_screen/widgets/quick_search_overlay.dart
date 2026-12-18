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

enum _SearchFilterTab { all, movies, series, live, people }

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

  @override
  void initState() {
    super.initState();
    _resultsFocusNode.addListener(_onResultsFocusChange);
    Future.microtask(() {
      if (mounted) _focusNode.requestFocus();
    });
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
    _scrollCtrl.dispose();
    super.dispose();
  }

  List<_UnifiedSearchItem> get _filteredItems {
    switch (_activeTab) {
      case _SearchFilterTab.all:
        return [
          ..._results.people.take(3).map(_UnifiedSearchItem.person),
          ..._results.movies.map(_UnifiedSearchItem.movie),
          ..._results.series.map(_UnifiedSearchItem.series),
          ..._results.liveHits.map(_UnifiedSearchItem.live),
        ];
      case _SearchFilterTab.movies:
        return _results.movies.map(_UnifiedSearchItem.movie).toList();
      case _SearchFilterTab.series:
        return _results.series.map(_UnifiedSearchItem.series).toList();
      case _SearchFilterTab.live:
        return _results.liveHits.map(_UnifiedSearchItem.live).toList();
      case _SearchFilterTab.people:
        return _results.people.map(_UnifiedSearchItem.person).toList();
    }
  }

  void _closeOverlay() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      ref.read(kromaControllerProvider.notifier).toggleSearch(false);
    }
  }

  Future<void> _executeSearch(String q, int token) async {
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
    final shouldSearchExternal = catalogEmpty && q.trim().length >= 2;
    setState(() {
      _results = res;
      _selectedIdx = 0;
      _searching = false;
      _externalResults = const [];
      _externalError = null;
      _externalSearched = false;
      _externalLoading = shouldSearchExternal;
    });
    if (shouldSearchExternal) {
      await _runExternalSearch(q, token);
      return;
    }
    _pendingFocusExternal = false;
    if (shouldFocusResults && _filteredItems.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _resultsFocusNode.requestFocus();
      });
    }
  }

  Future<void> _runExternalSearch(String q, int token) async {
    try {
      final rows = await (widget.cinemetaSearchOverride != null
          ? widget.cinemetaSearchOverride!(q)
          : MediaMetadataService.instance.searchCinemetaMovies(q));
      if (!mounted || token != _searchToken) return;
      final shouldFocus = _pendingFocusExternal;
      _pendingFocusExternal = false;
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
    } catch (_) {
      if (!mounted || token != _searchToken) return;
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
      _externalLoading = false;
      _externalSearched = false;
      _externalError = null;
    });
    final token = ++_searchToken;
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

    if (_searching || _externalLoading) {
      _pendingFocusResults = true;
      _pendingFocusExternal = true;
      _focusNode.unfocus();
      return;
    }

    if (_filteredItems.isNotEmpty) {
      _focusResultsList();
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

  void _selectTab(_SearchFilterTab tab) {
    if (_activeTab == tab) return;
    setState(() {
      _activeTab = tab;
      _selectedIdx = 0;
    });
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  void _cycleTab(int delta) {
    const tabs = _SearchFilterTab.values;
    final idx = tabs.indexOf(_activeTab);
    final next = (idx + delta + tabs.length) % tabs.length;
    _selectTab(tabs[next]);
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
          barrierColor: Colors.black.withValues(alpha: 0.78),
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
          barrierColor: Colors.black.withValues(alpha: 0.78),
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
                        if (items.isNotEmpty) {
                          _focusResultsList();
                        } else if (_externalResults.isNotEmpty) {
                          _focusExternalList();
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
                            label: 'Todo',
                            count: totalCount,
                            active: _activeTab == _SearchFilterTab.all,
                            onTap: () => _selectTab(_SearchFilterTab.all),
                          ),
                          const SizedBox(width: 6),
                          _FilterTabChip(
                            label: 'Películas',
                            count: _results.movies.length,
                            active: _activeTab == _SearchFilterTab.movies,
                            onTap: () => _selectTab(_SearchFilterTab.movies),
                          ),
                          const SizedBox(width: 6),
                          _FilterTabChip(
                            label: 'Series',
                            count: _results.series.length,
                            active: _activeTab == _SearchFilterTab.series,
                            onTap: () => _selectTab(_SearchFilterTab.series),
                          ),
                          const SizedBox(width: 6),
                          _FilterTabChip(
                            label: 'TV',
                            count: _results.liveHits.length,
                            active: _activeTab == _SearchFilterTab.live,
                            onTap: () => _selectTab(_SearchFilterTab.live),
                          ),
                          if (_results.people.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            _FilterTabChip(
                              label: 'Reparto',
                              count: _results.people.length,
                              active: _activeTab == _SearchFilterTab.people,
                              onTap: () => _selectTab(_SearchFilterTab.people),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],

                const Divider(height: 1, color: AppColors.hairline),

                if (_searching)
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
                            _focusNode.requestFocus();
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
            const Row(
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
            const SizedBox(height: 3),
            const Text(
              'Resultados externos de Cinemeta (solo películas). No se guardan en tu biblioteca.',
              style: TextStyle(fontSize: 11.3, color: AppColors.inkMuted),
            ),
            const SizedBox(height: 10),
            if (_externalLoading)
              const Padding(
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
              )
            else if (_externalError != null)
              Column(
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
                    builder: (context, highlighted, focused) =>
                        AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: focused ? Colors.white : AppColors.ink,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: focused
                              ? AppColors.focusRing
                              : Colors.transparent,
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
              )
            else if (_externalSearched && _externalResults.isEmpty)
              const Text(
                'Sin resultados de películas en addons para esta búsqueda.',
                style: TextStyle(fontSize: 12.5, color: AppColors.inkMuted),
              )
            else if (_externalResults.isNotEmpty)
              FocusTraversalGroup(
                child: Column(
                  children: [
                    for (var i = 0; i < _externalResults.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, color: AppColors.hairline),
                      _buildExternalMovieTile(
                        _externalResults[i],
                        focusNode:
                            i == 0 ? _externalFirstFocusNode : null,
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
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
  final bool active;
  final VoidCallback onTap;

  const _FilterTabChip({
    required this.label,
    required this.count,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active
                ? AppColors.signalAmber.withValues(alpha: 0.16)
                : AppColors.canvas,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: active
                  ? AppColors.signalAmber.withValues(alpha: 0.55)
                  : AppColors.hairline,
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
                  color: active ? AppColors.signalAmber : AppColors.inkSecondary,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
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
