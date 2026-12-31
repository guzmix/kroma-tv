import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/channel.dart';
import '../../../player/iptv_player_controller.dart';

class GroupsSidebar extends ConsumerStatefulWidget {
  const GroupsSidebar({super.key});

  @override
  ConsumerState<GroupsSidebar> createState() => _GroupsSidebarState();
}

class _GroupsSidebarState extends ConsumerState<GroupsSidebar> {
  static const double _itemHeight = 40;
  final _catSearchCtrl = TextEditingController();
  final _catSearchFocus = FocusNode(skipTraversal: true);
  final _scrollCtrl = ScrollController();
  String _catQuery = '';

  List<ChannelGroupSummary> _filteredRealGroups(
    List<ChannelGroupSummary> groups,
  ) {
    final realGroups = groups.where((g) => !g.isVirtual).toList();
    final lowerCatQuery = _catQuery.toLowerCase();
    if (lowerCatQuery.isEmpty) return realGroups;
    return realGroups
        .where((g) => g.title.toLowerCase().contains(lowerCatQuery))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = ref.read(kromaControllerProvider);
      _ensureSelectedCategoryVisible(
        _filteredRealGroups(s.groups),
        s.selectedGroupKey,
        jump: true,
      );
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _catSearchCtrl.dispose();
    _catSearchFocus.dispose();
    super.dispose();
  }

  void _ensureSelectedCategoryVisible(
    List<ChannelGroupSummary> filteredGroups,
    String selectedKey, {
    bool jump = false,
  }) {
    if (!_scrollCtrl.hasClients) return;
    final idx = filteredGroups.indexWhere((g) => g.key == selectedKey);
    if (idx < 0) return;

    final itemTop = idx * _itemHeight;
    final itemBottom = itemTop + _itemHeight;
    final current = _scrollCtrl.offset;
    final viewport = _scrollCtrl.position.viewportDimension;
    final maxScroll = _scrollCtrl.position.maxScrollExtent;

    if (jump) {
      final centered =
          (itemTop - (viewport - _itemHeight) * 0.5).clamp(0.0, maxScroll);
      if ((centered - current).abs() > 0.5) {
        _scrollCtrl.jumpTo(centered);
      }
      return;
    }

    final disableAnim = mounted && MediaQuery.disableAnimationsOf(context);
    if (itemTop < current + _itemHeight) {
      final target = (itemTop - _itemHeight).clamp(0.0, maxScroll);
      if (disableAnim) {
        _scrollCtrl.jumpTo(target);
      } else {
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
        );
      }
    } else if (itemBottom > current + viewport - _itemHeight) {
      final target =
          (itemBottom - viewport + _itemHeight).clamp(0.0, maxScroll);
      if (disableAnim) {
        _scrollCtrl.jumpTo(target);
      } else {
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sidebar = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          isSidebarCollapsed: s.isSidebarCollapsed,
          groups: s.groups,
          selectedGroupKey: s.selectedGroupKey,
          zoneFocused: s.focusZone == GuideFocusZone.categories,
        ),
      ),
    );
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (sidebar.isSidebarCollapsed) {
      return const SizedBox.shrink();
    }

    final favGroup = sidebar.groups
        .where((g) => g.key == AppConstants.groupFavorites)
        .firstOrNull;
    final recentsGroup = sidebar.groups
        .where((g) => g.key == AppConstants.groupRecents)
        .firstOrNull;
    final allGroup = sidebar.groups
        .where((g) => g.key == AppConstants.groupAll)
        .firstOrNull;

    final filteredGroups = _filteredRealGroups(sidebar.groups);

    final zoneFocused = sidebar.zoneFocused;

    ref.listen<({String selectedGroupKey, List<ChannelGroupSummary> groups})>(
      kromaControllerProvider.select(
        (s) => (selectedGroupKey: s.selectedGroupKey, groups: s.groups),
      ),
      (prev, next) {
        final groupsChanged = prev?.groups != next.groups;
        final keyChanged = prev?.selectedGroupKey != next.selectedGroupKey;
        if (!groupsChanged && !keyChanged) return;
        final focusZone = ref.read(kromaControllerProvider).focusZone;
        if (!groupsChanged && focusZone == GuideFocusZone.categories) {
          return;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _ensureSelectedCategoryVisible(
              _filteredRealGroups(next.groups),
              next.selectedGroupKey,
              jump: true,
            );
          }
        });
      },
    );

    ref.listen<int>(
      kromaControllerProvider.select((s) => s.keyboardScrollNonce),
      (_, _) {
        final s = ref.read(kromaControllerProvider);
        if (s.focusZone == GuideFocusZone.categories) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _ensureSelectedCategoryVisible(
                _filteredRealGroups(s.groups),
                s.selectedGroupKey,
              );
            }
          });
        }
      },
    );

    return Container(
      width: MediaQuery.sizeOf(context).width < 1100 ? 210 : 254,
      decoration: BoxDecoration(
        color: AppColors.sidebarBg,
        border: Border(
          right: BorderSide(
            color: zoneFocused ? AppColors.hairlineStrong : AppColors.hairline,
          ),
        ),
      ),
      child: Column(
        children: [
          // Minimal header with collapse action
          ExcludeFocus(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Biblioteca',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: zoneFocused
                            ? AppColors.ink
                            : AppColors.inkMuted,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Ocultar barra lateral',
                    icon: const Icon(Icons.first_page_rounded, size: 17),
                    color: AppColors.inkMuted,
                    visualDensity: VisualDensity.compact,
                    onPressed: ctrl.toggleSidebar,
                  ),
                ],
              ),
            ),
          ),

          // Quick-access 2-column cards for Favorites & Recents
          if (favGroup != null || recentsGroup != null)
            ExcludeFocus(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                child: Row(
                  children: [
                    if (favGroup != null)
                      Expanded(
                        child: _QuickAccessTile(
                          icon: Icons.star_rounded,
                          accent: AppColors.signalAmber,
                          title: 'Favoritos',
                          count: favGroup.channelCount,
                          isSelected: sidebar.selectedGroupKey ==
                              AppConstants.groupFavorites,
                          hasKeyboardFocus: zoneFocused &&
                              sidebar.selectedGroupKey ==
                                  AppConstants.groupFavorites,
                          onTap: () =>
                              ctrl.selectGroup(AppConstants.groupFavorites),
                        ),
                      ),
                    if (favGroup != null && recentsGroup != null)
                      const SizedBox(width: 8),
                    if (recentsGroup != null)
                      Expanded(
                        child: _QuickAccessTile(
                          icon: Icons.history_rounded,
                          accent: AppColors.inkSecondary,
                          title: 'Recientes',
                          count: recentsGroup.channelCount,
                          isSelected: sidebar.selectedGroupKey ==
                              AppConstants.groupRecents,
                          hasKeyboardFocus: zoneFocused &&
                              sidebar.selectedGroupKey ==
                                  AppConstants.groupRecents,
                          onTap: () =>
                              ctrl.selectGroup(AppConstants.groupRecents),
                          onClear: recentsGroup.channelCount > 0
                              ? ctrl.clearRecents
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),

          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Divider(height: 1, color: AppColors.hairline),
          ),

          // Recessed borderless category search
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              height: 34,
              child: TextField(
                controller: _catSearchCtrl,
                focusNode: _catSearchFocus,
                onChanged: (v) => setState(() => _catQuery = v.trim()),
                style: const TextStyle(fontSize: 12.5, color: AppColors.ink),
                decoration: InputDecoration(
                  hintText: 'Filtrar categorías',
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 15,
                    color: AppColors.inkMuted,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  suffixIcon: _catQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 14),
                          onPressed: () {
                            _catSearchCtrl.clear();
                            setState(() => _catQuery = '');
                          },
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 0,
                  ),
                ),
              ),
            ),
          ),

          // "Todos los canales" Pinned Row
          if (allGroup != null)
            ExcludeFocus(
              child: _SidebarRow(
                title: 'Todos los canales',
                count: allGroup.channelCount,
                bold: true,
                isSelected: sidebar.selectedGroupKey == AppConstants.groupAll,
                hasKeyboardFocus: zoneFocused &&
                    sidebar.selectedGroupKey == AppConstants.groupAll,
                onTap: () => ctrl.selectGroup(AppConstants.groupAll),
              ),
            ),

          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Divider(height: 1, color: AppColors.hairline),
          ),

          // Quiet section label with visible category count
          ExcludeFocus(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: Row(
                children: [
                  const Text(
                    'CATEGORÍAS',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.9,
                      color: AppColors.inkMuted,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${filteredGroups.length}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: AppColors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Scrollable Real Categories
          Expanded(
            child: ExcludeFocus(
              child: filteredGroups.isEmpty && _catQuery.isNotEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.search_off_rounded,
                              size: 22,
                              color: AppColors.inkMuted,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Sin categorías para "$_catQuery"',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.inkSecondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextButton(
                              onPressed: () {
                                _catSearchCtrl.clear();
                                setState(() => _catQuery = '');
                              },
                              child: const Text('Limpiar filtro'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: filteredGroups.length,
                      itemExtent: _itemHeight,
                      itemBuilder: (context, index) {
                        final g = filteredGroups[index];
                        final isSel = sidebar.selectedGroupKey == g.key;
                        return _CategoryItem(
                          group: g,
                          isSelected: isSel,
                          hasKeyboardFocus: zoneFocused && isSel,
                          onTap: () => ctrl.selectGroup(g.key),
                          onToggleHidden: () => ctrl.toggleGroupHidden(g.key),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarRow extends StatefulWidget {
  final String title;
  final int count;
  final bool isSelected;
  final bool hasKeyboardFocus;
  final bool bold;
  final VoidCallback onTap;

  const _SidebarRow({
    required this.title,
    required this.count,
    required this.isSelected,
    this.hasKeyboardFocus = false,
    this.bold = false,
    required this.onTap,
  });

  @override
  State<_SidebarRow> createState() => _SidebarRowState();
}

class _SidebarRowState extends State<_SidebarRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final kb = widget.hasKeyboardFocus;
    final active = widget.isSelected;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        canRequestFocus: false,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          padding: const EdgeInsets.only(left: 10, right: 10),
          decoration: BoxDecoration(
            color: kb
                ? AppColors.surfaceLift
                : (active
                    ? AppColors.ink.withValues(alpha: 0.09)
                    : (_hovered
                        ? AppColors.ink.withValues(alpha: 0.05)
                        : Colors.transparent)),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: kb
                  ? AppColors.focusRing
                  : (active
                      ? AppColors.hairlineStrong
                      : Colors.transparent),
              width: kb ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                width: 3,
                height: (kb || active) ? 16 : 0,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: kb
                      ? AppColors.focusRing
                      : AppColors.inkSecondary.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: (kb || active || widget.bold)
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: (kb || active)
                        ? AppColors.ink
                        : AppColors.inkSecondary,
                  ),
                ),
              ),
              Text(
                '${widget.count}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: kb ? FontWeight.w600 : FontWeight.w400,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: kb ? AppColors.ink : AppColors.inkMuted,
                ),
              ),
              if (kb) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 15,
                  color: AppColors.ink,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryItem extends StatefulWidget {
  final ChannelGroupSummary group;
  final bool isSelected;
  final bool hasKeyboardFocus;
  final VoidCallback onTap;
  final VoidCallback onToggleHidden;

  const _CategoryItem({
    required this.group,
    required this.isSelected,
    required this.hasKeyboardFocus,
    required this.onTap,
    required this.onToggleHidden,
  });

  @override
  State<_CategoryItem> createState() => _CategoryItemState();
}

class _CategoryItemState extends State<_CategoryItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.isSelected;
    final kb = widget.hasKeyboardFocus;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        canRequestFocus: false,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1.5),
          padding: const EdgeInsets.only(left: 10, right: 8),
          decoration: BoxDecoration(
            color: kb
                ? AppColors.surfaceLift
                : (active
                    ? AppColors.ink.withValues(alpha: 0.09)
                    : (_hovered
                        ? AppColors.ink.withValues(alpha: 0.05)
                        : Colors.transparent)),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: kb
                  ? AppColors.focusRing
                  : (active
                      ? AppColors.hairlineStrong
                      : Colors.transparent),
              width: kb ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                width: 3,
                height: (kb || active) ? 16 : 0,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: kb
                      ? AppColors.focusRing
                      : AppColors.inkSecondary.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: Text(
                  widget.group.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.8,
                    fontWeight:
                        (kb || active) ? FontWeight.w600 : FontWeight.w400,
                    color: widget.group.isHidden
                        ? AppColors.inkMuted
                        : ((kb || active)
                            ? AppColors.ink
                            : AppColors.inkSecondary),
                    decoration: widget.group.isHidden
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
              if (_hovered)
                Tooltip(
                  message: widget.group.isHidden
                      ? 'Mostrar categoría'
                      : 'Ocultar categoría',
                  child: GestureDetector(
                    onTap: widget.onToggleHidden,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(
                        widget.group.isHidden
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_outlined,
                        size: 14,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: active
                      ? AppColors.ink.withValues(alpha: 0.12)
                      : AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${widget.group.channelCount}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight:
                        (kb || active) ? FontWeight.w600 : FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: (active || kb) ? AppColors.ink : AppColors.inkMuted,
                  ),
                ),
              ),
              if (kb) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 15,
                  color: AppColors.ink,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAccessTile extends StatefulWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final int count;
  final bool isSelected;
  final bool hasKeyboardFocus;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  const _QuickAccessTile({
    required this.icon,
    required this.accent,
    required this.title,
    required this.count,
    required this.isSelected,
    required this.hasKeyboardFocus,
    required this.onTap,
    this.onClear,
  });

  @override
  State<_QuickAccessTile> createState() => _QuickAccessTileState();
}

class _QuickAccessTileState extends State<_QuickAccessTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.isSelected;
    final kb = widget.hasKeyboardFocus;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: kb
                ? AppColors.surfaceLift
                : (active
                    ? AppColors.ink.withValues(alpha: 0.10)
                    : (_hovered
                        ? AppColors.surfaceLift
                        : AppColors.surfaceElevated)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: kb
                  ? AppColors.focusRing
                  : (active
                      ? AppColors.hairlineStrong
                      : AppColors.hairline),
              width: kb ? 1.6 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(4.5),
                    decoration: BoxDecoration(
                      color: widget.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(widget.icon, size: 13.5, color: widget.accent),
                  ),
                  const Spacer(),
                  if (_hovered && widget.onClear != null)
                    Tooltip(
                      message: 'Vaciar recientes',
                      child: GestureDetector(
                        onTap: widget.onClear,
                        child: const Icon(
                          Icons.delete_outline_rounded,
                          size: 14,
                          color: AppColors.inkMuted,
                        ),
                      ),
                    )
                  else
                    Text(
                      '${widget.count}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: AppColors.ink,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: active || kb ? AppColors.ink : AppColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
