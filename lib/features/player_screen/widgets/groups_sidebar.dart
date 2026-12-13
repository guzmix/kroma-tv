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
  static const double _itemHeight = 42;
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
      final target = (itemBottom - viewport + _itemHeight).clamp(0.0, maxScroll);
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

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: MediaQuery.sizeOf(context).width < 1100 ? 205 : 248,
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        border: Border(
          right: BorderSide(
            color: zoneFocused
                ? AppColors.accentCyan.withValues(alpha: 0.4)
                : AppColors.borderSubtle,
          ),
        ),
      ),
      child: Column(
        children: [
          // Top sidebar collapse bar
          ExcludeFocus(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
              child: Row(
                children: [
                  Icon(
                    Icons.push_pin_outlined,
                    size: 14,
                    color: zoneFocused
                        ? AppColors.accentCyan
                        : AppColors.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Accesos rápidos',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            zoneFocused ? FontWeight.w700 : FontWeight.w600,
                        color: zoneFocused
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Contraer barra lateral',
                    icon: const Icon(Icons.keyboard_tab_rounded, size: 17),
                    color: AppColors.textSecondary,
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
                iconColor: AppColors.accentAmber,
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
                iconColor: AppColors.accentCyan,
                title: 'Visto recientemente',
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
                          size: 15,
                          color: AppColors.textMuted,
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
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Divider(height: 1, color: AppColors.borderSubtle),
          ),

          // Categories Header + Count
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Row(
              children: [
                const Text(
                  'Categorías',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                const Spacer(),
                Text(
                  '${realGroups.length}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),

          // Search Categories Input (mouse clickable, skipped during keyboard/D-Pad traversal)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              height: 34,
              child: TextField(
                controller: _catSearchCtrl,
                focusNode: _catSearchFocus,
                onChanged: (v) => setState(() => _catQuery = v.trim()),
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  hintText: 'Buscar categorías',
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
                    horizontal: 12,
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

          const SizedBox(height: 4),
          const Divider(height: 1, color: AppColors.borderSubtle),

          // Scrollable Real Categories
          Expanded(
            child: ExcludeFocus(
              child: ListView.builder(
                controller: _scrollCtrl,
                padding: const EdgeInsets.symmetric(vertical: 6),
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
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        canRequestFocus: false,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          height: 38,
          margin: widget.hasKeyboardFocus
              ? const EdgeInsets.symmetric(horizontal: 6, vertical: 1)
              : EdgeInsets.zero,
          padding: EdgeInsets.symmetric(
            horizontal: widget.hasKeyboardFocus ? 10 : 14,
          ),
          decoration: BoxDecoration(
            color: widget.hasKeyboardFocus
                ? const Color(0xFF153654)
                : (widget.isSelected
                    ? AppColors.bgElevated
                    : (_hovered
                        ? AppColors.bgPanel.withValues(alpha: 0.7)
                        : Colors.transparent)),
            borderRadius: widget.hasKeyboardFocus
                ? BorderRadius.circular(7)
                : BorderRadius.zero,
            border: widget.hasKeyboardFocus
                ? Border.all(color: AppColors.accentCyan, width: 1.5)
                : Border(
                    left: BorderSide(
                      color: widget.isSelected
                          ? AppColors.accentCyan.withValues(alpha: 0.35)
                          : Colors.transparent,
                      width: 2.5,
                    ),
                  ),
          ),
          child: Row(
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 16, color: widget.iconColor),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: (widget.hasKeyboardFocus ||
                            widget.isSelected ||
                            widget.bold)
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: widget.hasKeyboardFocus
                        ? Colors.white
                        : (widget.isSelected
                            ? AppColors.textPrimary
                            : AppColors.textSecondary),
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
                  fontWeight:
                      widget.hasKeyboardFocus ? FontWeight.w800 : FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: (widget.hasKeyboardFocus || widget.isSelected)
                      ? AppColors.accentCyan
                      : AppColors.textMuted,
                ),
              ),
              if (widget.hasKeyboardFocus) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: AppColors.accentCyan,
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
          margin: kb
              ? const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5)
              : EdgeInsets.zero,
          padding: EdgeInsets.symmetric(horizontal: kb ? 10 : 14),
          decoration: BoxDecoration(
            color: kb
                ? const Color(0xFF153654)
                : (active
                    ? AppColors.bgElevated
                    : (_hovered
                        ? AppColors.bgPanel.withValues(alpha: 0.7)
                        : Colors.transparent)),
            borderRadius: kb ? BorderRadius.circular(7) : BorderRadius.zero,
            border: kb
                ? Border.all(color: AppColors.accentCyan, width: 1.5)
                : Border(
                    left: BorderSide(
                      color: active
                          ? AppColors.accentCyan.withValues(alpha: 0.35)
                          : Colors.transparent,
                      width: 2.5,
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
                    fontSize: 12.5,
                    fontWeight: (kb || active) ? FontWeight.w700 : FontWeight.w500,
                    color: widget.group.isHidden
                        ? AppColors.textMuted
                        : (kb
                            ? Colors.white
                            : (active
                                ? AppColors.textPrimary
                                : AppColors.textSecondary)),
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
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              Text(
                '${widget.group.channelCount}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: kb ? FontWeight.w800 : FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: (kb || active) ? AppColors.accentCyan : AppColors.textMuted,
                ),
              ),
              if (kb) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 15,
                  color: AppColors.accentCyan,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
