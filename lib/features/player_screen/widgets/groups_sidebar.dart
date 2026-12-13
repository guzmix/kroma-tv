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

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _catSearchCtrl.dispose();
    _catSearchFocus.dispose();
    super.dispose();
  }

  void _ensureSelectedCategoryVisible(
    List<ChannelGroupSummary> filteredGroups,
    String selectedKey,
  ) {
    if (!_scrollCtrl.hasClients) return;
    final idx = filteredGroups.indexWhere((g) => g.key == selectedKey);
    if (idx < 0) return;

    final itemTop = idx * _itemHeight;
    final itemBottom = itemTop + _itemHeight;
    final current = _scrollCtrl.offset;
    final viewport = _scrollCtrl.position.viewportDimension;
    final maxScroll = _scrollCtrl.position.maxScrollExtent;

    if (itemTop < current + _itemHeight) {
      final target = (itemTop - _itemHeight).clamp(0.0, maxScroll);
      _scrollCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
      );
    } else if (itemBottom > current + viewport - _itemHeight) {
      final target =
          (itemBottom - viewport + _itemHeight).clamp(0.0, maxScroll);
      _scrollCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(kromaControllerProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    if (state.isSidebarCollapsed) {
      return const SizedBox.shrink();
    }

    final favGroup = state.groups
        .where((g) => g.key == AppConstants.groupFavorites)
        .firstOrNull;
    final recentsGroup = state.groups
        .where((g) => g.key == AppConstants.groupRecents)
        .firstOrNull;
    final allGroup = state.groups
        .where((g) => g.key == AppConstants.groupAll)
        .firstOrNull;

    final realGroups = state.groups.where((g) => !g.isVirtual).toList();
    final filteredGroups = _catQuery.isEmpty
        ? realGroups
        : realGroups
            .where(
              (g) => g.title.toLowerCase().contains(_catQuery.toLowerCase()),
            )
            .toList();

    final zoneFocused = state.focusZone == GuideFocusZone.categories;

    ref.listen<int>(
      kromaControllerProvider.select((s) => s.keyboardScrollNonce),
      (_, _) {
        final s = ref.read(kromaControllerProvider);
        if (s.focusZone == GuideFocusZone.categories) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _ensureSelectedCategoryVisible(filteredGroups, s.selectedGroupKey);
            }
          });
        }
      },
    );

    return Container(
      width: MediaQuery.sizeOf(context).width < 1100 ? 200 : 236,
      decoration: BoxDecoration(
        color: AppColors.surface,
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

          // Pinned Favorites & Recents
          if (favGroup != null)
            ExcludeFocus(
              child: _SidebarRow(
                icon: Icons.star_rounded,
                iconColor: AppColors.signalAmber,
                title: 'Favoritos',
                count: favGroup.channelCount,
                isSelected: state.selectedGroupKey == AppConstants.groupFavorites,
                hasKeyboardFocus: zoneFocused &&
                    state.selectedGroupKey == AppConstants.groupFavorites,
                onTap: () => ctrl.selectGroup(AppConstants.groupFavorites),
              ),
            ),

          if (recentsGroup != null)
            ExcludeFocus(
              child: _SidebarRow(
                icon: Icons.history_rounded,
                iconColor: AppColors.inkSecondary,
                title: 'Recientes',
                count: recentsGroup.channelCount,
                isSelected: state.selectedGroupKey == AppConstants.groupRecents,
                hasKeyboardFocus: zoneFocused &&
                    state.selectedGroupKey == AppConstants.groupRecents,
                onTap: () => ctrl.selectGroup(AppConstants.groupRecents),
                trailingAction: recentsGroup.channelCount > 0
                    ? IconButton(
                        tooltip: 'Vaciar recientes',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 14,
                          color: AppColors.inkMuted,
                        ),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 24,
                          minHeight: 24,
                        ),
                        onPressed: ctrl.clearRecents,
                      )
                    : null,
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
                isSelected: state.selectedGroupKey == AppConstants.groupAll,
                hasKeyboardFocus: zoneFocused &&
                    state.selectedGroupKey == AppConstants.groupAll,
                onTap: () => ctrl.selectGroup(AppConstants.groupAll),
              ),
            ),

          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 2),
            child: Divider(height: 1, color: AppColors.hairline),
          ),

          // Scrollable Real Categories
          Expanded(
            child: ExcludeFocus(
              child: ListView.builder(
                controller: _scrollCtrl,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: filteredGroups.length,
                itemExtent: _itemHeight,
                itemBuilder: (context, index) {
                  final g = filteredGroups[index];
                  final isSel = state.selectedGroupKey == g.key;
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
  final IconData? icon;
  final Color? iconColor;
  final String title;
  final int count;
  final bool isSelected;
  final bool hasKeyboardFocus;
  final bool bold;
  final VoidCallback onTap;
  final Widget? trailingAction;

  const _SidebarRow({
    this.icon,
    this.iconColor,
    required this.title,
    required this.count,
    required this.isSelected,
    this.hasKeyboardFocus = false,
    this.bold = false,
    required this.onTap,
    this.trailingAction,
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
        child: Container(
          height: 38,
          padding: const EdgeInsets.only(left: 14, right: 14),
          decoration: BoxDecoration(
            color: kb
                ? AppColors.surfaceLift
                : (active
                    ? AppColors.ink.withValues(alpha: 0.06)
                    : (_hovered
                        ? AppColors.ink.withValues(alpha: 0.035)
                        : Colors.transparent)),
            border: Border(
              left: BorderSide(
                color: kb
                    ? AppColors.focusRing
                    : (active
                        ? AppColors.inkSecondary.withValues(alpha: 0.6)
                        : Colors.transparent),
                width: kb ? 3.0 : 2.0,
              ),
            ),
          ),
          child: Row(
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 15, color: widget.iconColor),
                const SizedBox(width: 9),
              ],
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
              if (widget.trailingAction != null) ...[
                widget.trailingAction!,
                const SizedBox(width: 4),
              ],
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
        child: Container(
          padding: const EdgeInsets.only(left: 14, right: 14),
          decoration: BoxDecoration(
            color: kb
                ? AppColors.surfaceLift
                : (active
                    ? AppColors.ink.withValues(alpha: 0.06)
                    : (_hovered
                        ? AppColors.ink.withValues(alpha: 0.035)
                        : Colors.transparent)),
            border: Border(
              left: BorderSide(
                color: kb
                    ? AppColors.focusRing
                    : (active
                        ? AppColors.inkSecondary.withValues(alpha: 0.6)
                        : Colors.transparent),
                width: kb ? 3.0 : 2.0,
              ),
            ),
          ),
          child: Row(
            children: [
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
                GestureDetector(
                  onTap: widget.onToggleHidden,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(
                      widget.group.isHidden
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_outlined,
                      size: 14,
                      color: AppColors.inkMuted,
                    ),
                  ),
                ),
              Text(
                '${widget.group.channelCount}',
                style: TextStyle(
                  fontSize: 11.5,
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
