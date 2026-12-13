import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/vod_item.dart';
import '../../../player/iptv_player_controller.dart';
import '../../vod/widgets/vod_poster_card.dart';

class _UnifiedSearchItem {
  final SearchHit? liveHit;
  final VodItem? vodItem;

  const _UnifiedSearchItem.live(this.liveHit) : vodItem = null;
  const _UnifiedSearchItem.vod(this.vodItem) : liveHit = null;
}

class QuickSearchOverlay extends ConsumerStatefulWidget {
  const QuickSearchOverlay({super.key});

  @override
  ConsumerState<QuickSearchOverlay> createState() => _QuickSearchOverlayState();
}

class _QuickSearchOverlayState extends ConsumerState<QuickSearchOverlay> {
  final _ctrl = TextEditingController();
  final _focusNode = FocusNode();
  final _scrollCtrl = ScrollController();
  Timer? _debounce;
  List<_UnifiedSearchItem> _items = const [];
  int _selectedIdx = 0;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _focusNode.requestFocus());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focusNode.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() {
        _items = const [];
        _selectedIdx = 0;
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 140), () async {
      final repo = ref.read(iptvRepositoryProvider);
      final results = await Future.wait([
        repo.searchChannelsAndEpg(value),
        repo.searchVodItems(value),
      ]);
      final liveHits = results[0] as List<SearchHit>;
      final vodHits = results[1] as List<VodItem>;
      final combined = <_UnifiedSearchItem>[
        ...liveHits.map(_UnifiedSearchItem.live),
        ...vodHits.map(_UnifiedSearchItem.vod),
      ];
      if (mounted) {
        setState(() {
          _items = combined;
          _selectedIdx = 0;
          _searching = false;
        });
      }
    });
  }

  void _moveSelection(int delta) {
    if (_items.isEmpty) return;
    final next = (_selectedIdx + delta).clamp(0, _items.length - 1);
    setState(() => _selectedIdx = next);
    if (_scrollCtrl.hasClients) {
      const rowH = 58.0;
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
    final kroma = ref.read(kromaControllerProvider.notifier);
    if (item.liveHit != null) {
      kroma.playChannel(
        item.liveHit!.channel,
        keepGuideOpen: false,
        selectedProgram: item.liveHit!.matchedProgram,
      );
    } else if (item.vodItem != null) {
      kroma.playVod(item.vodItem!);
    }
  }

  void _playSelected() {
    if (_items.isEmpty) return;
    _activateItem(_items[_selectedIdx.clamp(0, _items.length - 1)]);
  }

  @override
  Widget build(BuildContext context) {
    final kroma = ref.read(kromaControllerProvider.notifier);
    final screen = MediaQuery.sizeOf(context);
    final modalW = (screen.width - 40).clamp(320.0, 660.0);
    final modalMaxH = (screen.height - 64).clamp(260.0, 540.0);
    final topPad = screen.height < 620 ? 24.0 : 70.0;

    return GestureDetector(
      onTap: () => kroma.toggleSearch(false),
      child: Container(
        color: Colors.black.withValues(alpha: 0.65),
        alignment: Alignment.topCenter,
        padding: EdgeInsets.only(top: topPad),
        child: GestureDetector(
          onTap: () {},
          child: Container(
            width: modalW,
            constraints: BoxConstraints(maxHeight: modalMaxH),
            decoration: BoxDecoration(
              color: AppColors.bgSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppColors.accentCyan.withValues(alpha: 0.5),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.7),
                  blurRadius: 32,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Focus(
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                        _moveSelection(1);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                        _moveSelection(-1);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.escape ||
                          event.logicalKey == LogicalKeyboardKey.goBack) {
                        kroma.toggleSearch(false);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.select &&
                          _items.isNotEmpty) {
                        _playSelected();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      controller: _ctrl,
                      focusNode: _focusNode,
                      onChanged: _onChanged,
                      onSubmitted: (_) => _playSelected(),
                      style: const TextStyle(fontSize: 15),
                      decoration: InputDecoration(
                        hintText:
                            'Buscar canales TV, programas EPG, películas o series...',
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          color: AppColors.accentCyan,
                        ),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => kroma.toggleSearch(false),
                        ),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1, color: AppColors.borderSubtle),
                if (_searching)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.accentCyan,
                    ),
                  )
                else if (_ctrl.text.trim().isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Busca cualquier canal en directo, película, serie o programa en emisión.',
                      style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                    ),
                  )
                else if (_items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Sin resultados para esa búsqueda.',
                      style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      controller: _scrollCtrl,
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(8),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const Divider(
                        height: 1,
                        color: AppColors.borderSubtle,
                      ),
                      itemBuilder: (context, idx) {
                        final item = _items[idx];
                        final selected = idx == _selectedIdx;

                        if (item.vodItem != null) {
                          final v = item.vodItem!;
                          final isSeries = v.contentType == MediaContentType.series;
                          return Container(
                            decoration: BoxDecoration(
                              color: selected
                                  ? AppColors.accentBluePill
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: selected
                                    ? AppColors.accentCyan.withValues(alpha: 0.7)
                                    : Colors.transparent,
                              ),
                            ),
                            child: ListTile(
                              dense: true,
                              leading: Container(
                                width: 38,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: AppColors.bgElevated,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Icon(
                                  isSeries
                                      ? Icons.video_library_outlined
                                      : Icons.local_movies_outlined,
                                  size: 17,
                                  color: AppColors.accentAmber,
                                ),
                              ),
                              title: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      isSeries
                                          ? '${v.seriesName ?? v.cleanTitle} (${v.episodeCode})'
                                          : v.cleanTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (v.rating != null) ...[
                                    const SizedBox(width: 8),
                                    RatingBadge(rating: v.rating),
                                  ],
                                ],
                              ),
                              subtitle: Text(
                                '${isSeries ? "SERIE" : "PELÍCULA"}${v.year != null ? " · ${v.year}" : ""} · ${v.groupName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              trailing: const Icon(
                                Icons.play_circle_outline_rounded,
                                color: AppColors.accentCyan,
                              ),
                              onTap: () => _activateItem(item),
                            ),
                          );
                        }

                        final hit = item.liveHit!;
                        return Container(
                          decoration: BoxDecoration(
                            color: selected
                                ? AppColors.accentBluePill
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: selected
                                  ? AppColors.accentCyan.withValues(alpha: 0.7)
                                  : Colors.transparent,
                            ),
                          ),
                          child: ListTile(
                            dense: true,
                            leading: Container(
                              width: 38,
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.bgElevated,
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: const Text(
                                'TV',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.accentCyan,
                                ),
                              ),
                            ),
                            title: Text(
                              hit.channel.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            subtitle: Text(
                              hit.matchedProgram != null
                                  ? '${hit.matchedProgram!.title} (${hit.matchedProgram!.timeRangeLabel}) · ${hit.channel.groupName}'
                                  : hit.channel.groupName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            trailing: const Icon(
                              Icons.play_circle_outline_rounded,
                              color: AppColors.accentCyan,
                            ),
                            onTap: () => _activateItem(item),
                          ),
                        );
                      },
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
