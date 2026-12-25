import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/channel.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/account_sync_service.dart';
import '../../player/iptv_player_controller.dart';
import '../home/unified_home_view.dart';
import 'mobile_theme.dart';

class MobileHomeTab extends ConsumerWidget {
  final VoidCallback onOpenSearch;
  final ValueChanged<String>? onSearchChannel;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenSettings;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final ValueChanged<Channel> onSelectRecentChannel;
  final ValueChanged<VodItem> onResumeVod;
  final VoidCallback? onSeeAllSports;
  final VoidCallback onSeeAllMovies;
  final VoidCallback onSeeAllSeries;
  final VoidCallback onSeeAllTv;
  final bool autoLoad;

  const MobileHomeTab({
    super.key,
    required this.onOpenSearch,
    this.onSearchChannel,
    required this.onOpenAccount,
    required this.onOpenSettings,
    required this.onSelectMovie,
    required this.onSelectSeries,
    required this.onSelectRecentChannel,
    required this.onResumeVod,
    this.onSeeAllSports,
    required this.onSeeAllMovies,
    required this.onSeeAllSeries,
    required this.onSeeAllTv,
    this.autoLoad = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSignedIn = ref.watch(
      accountSyncProvider.select((s) => s.isSignedIn),
    );

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _HomeTopBar(
            isSignedIn: isSignedIn,
            onOpenSearch: onOpenSearch,
            onOpenAccount: onOpenAccount,
            onOpenSettings: onOpenSettings,
          ),
          Expanded(
            child: UnifiedHomeView(
              isMobile: true,
              autoLoad: autoLoad,
              onPlayChannel: onSelectRecentChannel,
              onSearchChannel: (query) {
                if (onSearchChannel != null) {
                  onSearchChannel!(query);
                } else {
                  onOpenSearch();
                }
              },
              onSelectMovie: onSelectMovie,
              onSelectSeries: onSelectSeries,
              onResumeVod: onResumeVod,
              onSeeAllSports: onSeeAllSports ?? onSeeAllTv,
              onSeeAllTv: onSeeAllTv,
              onSeeAllMovies: onSeeAllMovies,
              onSeeAllSeries: onSeeAllSeries,
              onRefresh: () =>
                  ref.read(kromaControllerProvider.notifier).reloadLibrary(),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeTopBar extends StatelessWidget {
  final bool isSignedIn;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenSettings;

  const _HomeTopBar({
    required this.isSignedIn,
    required this.onOpenSearch,
    required this.onOpenAccount,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
      child: Row(
        children: [
          const KromaWordmark(),
          const Spacer(),
          IconButton(
            onPressed: onOpenSearch,
            tooltip: 'Buscar',
            icon: const Icon(
              Icons.search_rounded,
              color: MobileColors.ink,
              size: 24,
            ),
          ),
          IconButton(
            onPressed: onOpenAccount,
            tooltip: isSignedIn ? 'Cuenta sincronizada' : 'Iniciar sesión',
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  isSignedIn
                      ? Icons.account_circle_rounded
                      : Icons.account_circle_outlined,
                  color: isSignedIn ? MobileColors.accent : MobileColors.ink,
                  size: 24,
                ),
                if (isSignedIn)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: MobileColors.playingGreen,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: MobileColors.canvas,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            onPressed: onOpenSettings,
            tooltip: 'Ajustes',
            icon: const Icon(
              Icons.settings_outlined,
              color: MobileColors.ink,
              size: 23,
            ),
          ),
        ],
      ),
    );
  }
}
