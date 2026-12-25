import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../data/db/app_database.dart';
import '../../data/models/channel.dart';
import '../../data/models/epg_update_status.dart';
import '../../data/models/vod_item.dart';
import '../../data/services/account_sync_service.dart';
import '../../data/services/app_update_service.dart';
import '../../player/iptv_player_controller.dart';
import '../account/account_dialog.dart';
import '../onboarding/playlist_setup_dialog.dart';
import '../updates/update_dialog.dart';
import '../vpn/vpn_control_dialog.dart';
import 'mobile_theme.dart';

// ============================================================================
// MOBILE UNIFIED SEARCH SHEET
// ============================================================================

class MobileSearchSheet extends ConsumerStatefulWidget {
  final ValueChanged<Channel> onSelectChannel;
  final ValueChanged<VodItem> onSelectMovie;
  final ValueChanged<SeriesSummary> onSelectSeries;
  final String? initialQuery;

  const MobileSearchSheet({
    super.key,
    required this.onSelectChannel,
    required this.onSelectMovie,
    required this.onSelectSeries,
    this.initialQuery,
  });

  static Future<void> show(
    BuildContext context, {
    required ValueChanged<Channel> onSelectChannel,
    required ValueChanged<VodItem> onSelectMovie,
    required ValueChanged<SeriesSummary> onSelectSeries,
    String? initialQuery,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => MobileSearchSheet(
          onSelectChannel: onSelectChannel,
          onSelectMovie: onSelectMovie,
          onSelectSeries: onSelectSeries,
          initialQuery: initialQuery,
        ),
      ),
    );
  }

  @override
  ConsumerState<MobileSearchSheet> createState() => _MobileSearchSheetState();
}

class _MobileSearchSheetState extends ConsumerState<MobileSearchSheet> {
  final TextEditingController _queryCtrl = TextEditingController();
  Timer? _debounce;
  bool _searching = false;
  UnifiedSearchResults _results = const UnifiedSearchResults();

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim();
    if (initial != null && initial.isNotEmpty) {
      _queryCtrl.text = initial;
      _queryCtrl.selection = TextSelection.collapsed(offset: initial.length);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onQueryChanged(initial);
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queryCtrl.dispose();
    super.dispose();
  }

  int _searchSeq = 0;

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      _searchSeq++;
      if (_searching ||
          _results.liveHits.isNotEmpty ||
          _results.movies.isNotEmpty ||
          _results.series.isNotEmpty) {
        setState(() {
          _searching = false;
          _results = const UnifiedSearchResults();
        });
      }
      return;
    }
    if (!_searching) {
      setState(() => _searching = true);
    }
    final seq = ++_searchSeq;
    _debounce = Timer(const Duration(milliseconds: 220), () async {
      final repo = ref.read(iptvRepositoryProvider);
      final plId = ref.read(kromaControllerProvider).activePlaylistId;
      final res = await repo.searchUnified(trimmed, playlistId: plId);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = res;
        _searching = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final query = _queryCtrl.text.trim();
    final hasAny = _results.liveHits.isNotEmpty ||
        _results.movies.isNotEmpty ||
        _results.series.isNotEmpty;

    return Scaffold(
      backgroundColor: MobileColors.canvas,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: MobileColors.ink,
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _queryCtrl,
                      autofocus: true,
                      onChanged: _onQueryChanged,
                      style: const TextStyle(
                        fontFamily: AppFonts.sans,
                        fontSize: 15,
                        color: MobileColors.ink,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Buscar canales, películas o series...',
                        suffixIcon: query.isNotEmpty
                            ? IconButton(
                                onPressed: () {
                                  _queryCtrl.clear();
                                  _onQueryChanged('');
                                },
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: MobileColors.inkSecondary,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: query.length < 2
                  ? const MobileEmptyState(
                      icon: Icons.search_rounded,
                      title: 'Busca en toda tu biblioteca',
                      message:
                          'Escribe al menos 2 letras para encontrar canales en vivo, películas o series.',
                    )
                  : _searching
                      ? const Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: MobileColors.accent,
                          ),
                        )
                      : !hasAny
                          ? MobileEmptyState(
                              icon: Icons.search_off_rounded,
                              title: 'Sin resultados para "$query"',
                              message:
                                  'Prueba con otro título, canal o nombre de actor.',
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                              children: [
                                if (_results.liveHits.isNotEmpty) ...[
                                  _SearchGroupTitle(
                                    label:
                                        'Canales (${_results.liveHits.length})',
                                  ),
                                  for (final hit
                                      in _results.liveHits.take(15))
                                    ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        vertical: 2,
                                      ),
                                      leading: ChannelLogoTile(
                                        logoUrl: hit.channel.logoUrl,
                                        channelName: hit.channel.name,
                                        width: 56,
                                        height: 38,
                                      ),
                                      title: Text(
                                        hit.channel.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 14.5,
                                          color: MobileColors.ink,
                                        ),
                                      ),
                                      subtitle: Text(
                                        hit.matchedProgram?.title ??
                                            hit.channel.groupName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 12,
                                          color: MobileColors.inkSecondary,
                                        ),
                                      ),
                                      onTap: () {
                                        Navigator.pop(context);
                                        widget.onSelectChannel(hit.channel);
                                      },
                                    ),
                                  const SizedBox(height: 14),
                                ],
                                if (_results.movies.isNotEmpty) ...[
                                  _SearchGroupTitle(
                                    label:
                                        'Películas (${_results.movies.length})',
                                  ),
                                  for (final m in _results.movies.take(15))
                                    ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        vertical: 3,
                                      ),
                                      leading: MobileMediaImage(
                                        imageUrl: m.posterUrl,
                                        fallbackTitle: m.cleanTitle,
                                        width: 40,
                                        height: 58,
                                        borderRadius: 6,
                                      ),
                                      title: Text(
                                        m.cleanTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 14.5,
                                          color: MobileColors.ink,
                                        ),
                                      ),
                                      subtitle: Text(
                                        [
                                          if (m.year != null) '${m.year}',
                                          if (m.canonicalGenre.isNotEmpty)
                                            m.canonicalGenre,
                                        ].join(' · '),
                                        maxLines: 1,
                                        style: const TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 12,
                                          color: MobileColors.inkSecondary,
                                        ),
                                      ),
                                      onTap: () {
                                        Navigator.pop(context);
                                        widget.onSelectMovie(m);
                                      },
                                    ),
                                  const SizedBox(height: 14),
                                ],
                                if (_results.series.isNotEmpty) ...[
                                  _SearchGroupTitle(
                                    label: 'Series (${_results.series.length})',
                                  ),
                                  for (final s in _results.series.take(15))
                                    ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        vertical: 3,
                                      ),
                                      leading: MobileMediaImage(
                                        imageUrl: s.posterUrl,
                                        fallbackTitle: s.seriesName,
                                        width: 40,
                                        height: 58,
                                        borderRadius: 6,
                                      ),
                                      title: Text(
                                        s.seriesName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 14.5,
                                          color: MobileColors.ink,
                                        ),
                                      ),
                                      subtitle: Text(
                                        [
                                          if (s.year != null) '${s.year}',
                                          '${s.seasonCount} temp.',
                                        ].join(' · '),
                                        maxLines: 1,
                                        style: const TextStyle(
                                          fontFamily: AppFonts.sans,
                                          fontSize: 12,
                                          color: MobileColors.inkSecondary,
                                        ),
                                      ),
                                      onTap: () {
                                        Navigator.pop(context);
                                        widget.onSelectSeries(s);
                                      },
                                    ),
                                ],
                              ],
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchGroupTitle extends StatelessWidget {
  final String label;
  const _SearchGroupTitle({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: MobileColors.accent,
        ),
      ),
    );
  }
}

// ============================================================================
// MOBILE SETTINGS SHEET
// ============================================================================

class MobileSettingsSheet extends ConsumerStatefulWidget {
  final BuildContext hostContext;

  const MobileSettingsSheet({super.key, required this.hostContext});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => MobileSettingsSheet(hostContext: context),
    );
  }

  @override
  ConsumerState<MobileSettingsSheet> createState() =>
      _MobileSettingsSheetState();
}

class _MobileSettingsSheetState extends ConsumerState<MobileSettingsSheet> {
  bool _checkingUpdates = false;
  bool _directSurface = PlatformCapabilities.androidDirectSurfaceMode;
  late Future<EpgUpdateStatus> _epgStatusFuture;
  bool _wasSyncingEpg = false;

  @override
  void initState() {
    super.initState();
    _epgStatusFuture = ref.read(iptvRepositoryProvider).getEpgUpdateStatus();
  }

  Future<void> _checkUpdates() async {
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    final ctrl = ref.read(kromaControllerProvider.notifier);
    try {
      final result = await AppUpdateService.instance.checkForUpdate(
        force: true,
        includeIgnored: true,
      );
      if (!mounted) return;
      if (result.status == UpdateCheckStatus.updateAvailable &&
          result.release != null) {
        final host = widget.hostContext;
        Navigator.pop(context);
        if (host.mounted) {
          await AppUpdateDialog.show(
            host,
            release: result.release!,
            isManualCheck: true,
          );
        }
      } else {
        ctrl.showToast('KromaTV v${AppConstants.appVersion} está actualizado');
      }
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsSlice = ref.watch(
      kromaControllerProvider.select(
        (s) => (
          playlistCount: s.playlists.length,
          isSyncingEpg: s.isSyncingEpg,
        ),
      ),
    );
    if (_wasSyncingEpg && !settingsSlice.isSyncingEpg) {
      _epgStatusFuture = ref.read(iptvRepositoryProvider).getEpgUpdateStatus();
    }
    _wasSyncingEpg = settingsSlice.isSyncingEpg;
    final accountSnap = ref.watch(accountSyncProvider);
    final ctrl = ref.read(kromaControllerProvider.notifier);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: MobileColors.inkMuted,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Text(
              'Ajustes',
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 19,
                fontWeight: FontWeight.w600,
                color: MobileColors.ink,
              ),
            ),
            const SizedBox(height: 12),
            _SettingsRow(
              icon: Icons.cloud_sync_outlined,
              title: 'Cuenta y sincronización',
              subtitle: accountSnap.isSignedIn
                  ? 'Conectado: ${accountSnap.session!.email}'
                  : 'Iniciar sesión para sincronizar listas y favoritos',
              onTap: () {
                final host = widget.hostContext;
                Navigator.pop(context);
                if (host.mounted) {
                  AccountDialog.show(host);
                }
              },
            ),
            _SettingsRow(
              icon: Icons.playlist_play_rounded,
              title: 'Listas M3U / Xtream',
              subtitle: settingsSlice.playlistCount == 0
                  ? 'Sin listas configuradas'
                  : '${settingsSlice.playlistCount} lista(s) activa(s)',
              onTap: () {
                final host = widget.hostContext;
                Navigator.pop(context);
                if (host.mounted) {
                  showDialog<void>(
                    context: host,
                    builder: (_) => const Dialog(
                      backgroundColor: Colors.transparent,
                      insetPadding: EdgeInsets.all(14),
                      child: PlaylistSetupDialog(isFirstRun: false),
                    ),
                  );
                }
              },
            ),
            FutureBuilder<EpgUpdateStatus>(
              future: _epgStatusFuture,
              builder: (context, snap) {
                final status = snap.data;
                final subtitle = settingsSlice.isSyncingEpg
                    ? 'Actualizando en segundo plano...'
                    : (status?.displayLine ??
                        'Descargar programación actualizada');
                return _SettingsRow(
                  icon: Icons.refresh_rounded,
                  title: 'Actualizar guía EPG',
                  subtitle: subtitle,
                  onTap: () {
                    Navigator.pop(context);
                    ctrl.refreshAllEpg();
                  },
                );
              },
            ),
            _SettingsRow(
              icon: Icons.vpn_lock_rounded,
              title: 'VPN Cloudflare WARP',
              subtitle: 'Evitar bloqueos de operador en directo',
              onTap: () {
                final host = widget.hostContext;
                Navigator.pop(context);
                if (host.mounted) {
                  VpnControlDialog.show(host);
                }
              },
            ),
            if (PlatformCapabilities.isAndroid)
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                activeThumbColor: MobileColors.accent,
                title: const Text(
                  'Modo MediaCodec directo',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: MobileColors.ink,
                  ),
                ),
                subtitle: const Text(
                  'Ultra fluido en hardware (requiere reiniciar)',
                  style: TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 12,
                    color: MobileColors.inkSecondary,
                  ),
                ),
                value: _directSurface,
                onChanged: (v) {
                  setState(() => _directSurface = v);
                  ctrl.setAndroidDirectSurfaceMode(v);
                },
              ),
            _SettingsRow(
              icon: Icons.system_update_outlined,
              title: 'Buscar actualizaciones',
              subtitle: _checkingUpdates
                  ? 'Comprobando...'
                  : 'KromaTV v${AppConstants.appVersion}',
              onTap: _checkUpdates,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SettingsRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: MobileColors.surfaceRaised,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 20, color: MobileColors.ink),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
          color: MobileColors.ink,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontFamily: AppFonts.sans,
          fontSize: 12,
          color: MobileColors.inkSecondary,
        ),
      ),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        size: 20,
        color: MobileColors.inkMuted,
      ),
      onTap: onTap,
    );
  }
}
