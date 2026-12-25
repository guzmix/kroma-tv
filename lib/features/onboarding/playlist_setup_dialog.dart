import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/epg_url_utils.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/models/epg_update_status.dart';
import '../../data/models/playlist_source.dart';
import '../../data/services/account_sync_service.dart';
import '../../player/iptv_player_controller.dart';
import '../account/account_dialog.dart';

class PlaylistSetupDialog extends ConsumerStatefulWidget {
  final bool isFirstRun;

  const PlaylistSetupDialog({super.key, this.isFirstRun = false});

  @override
  ConsumerState<PlaylistSetupDialog> createState() =>
      _PlaylistSetupDialogState();
}

class _PlaylistSetupDialogState extends ConsumerState<PlaylistSetupDialog> {
  int _activeTab = 0;

  // M3U URL controllers
  final _m3uNameCtrl = TextEditingController(text: 'Mi Lista IPTV');
  final _m3uUrlCtrl = TextEditingController();
  final _m3uEpgCtrl = TextEditingController();
  final _m3uUaCtrl = TextEditingController(text: AppConstants.defaultUserAgent);

  // Local file controllers
  final _fileNameCtrl = TextEditingController(text: 'Lista Local');
  String? _pickedFilePath;
  final _fileEpgCtrl = TextEditingController();

  // Xtream controllers
  final _xtNameCtrl = TextEditingController(text: 'Mi Xtream IPTV');
  final _xtHostCtrl = TextEditingController();
  final _xtUserCtrl = TextEditingController();
  final _xtPassCtrl = TextEditingController();

  bool _isBusy = false;
  String? _progressText;
  String? _errorText;
  EpgUpdateStatus _epgStatus = const EpgUpdateStatus.never();

  @override
  void initState() {
    super.initState();
    _loadEpgStatus();
  }

  Future<void> _loadEpgStatus() async {
    try {
      final status = await ref.read(iptvRepositoryProvider).getEpgUpdateStatus();
      if (mounted) setState(() => _epgStatus = status);
    } catch (e, st) {
      AppLog.swallowed('Failed to load EPG update status', e, st);
    }
  }

  @override
  void dispose() {
    _m3uNameCtrl.dispose();
    _m3uUrlCtrl.dispose();
    _m3uEpgCtrl.dispose();
    _m3uUaCtrl.dispose();
    _fileNameCtrl.dispose();
    _fileEpgCtrl.dispose();
    _xtNameCtrl.dispose();
    _xtHostCtrl.dispose();
    _xtUserCtrl.dispose();
    _xtPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _runImport(Future<PlaylistSource?> Function() task) async {
    setState(() {
      _isBusy = true;
      _errorText = null;
      _progressText = 'Iniciando...';
    });
    try {
      final saved = await task();
      if (saved?.id != null) {
        await ref
            .read(kromaControllerProvider.notifier)
            .selectPlaylist(saved!.id);
      } else {
        await ref
            .read(kromaControllerProvider.notifier)
            .reloadLibrary(autoSelectFirstGroup: true);
      }
      ref.read(accountSyncProvider.notifier).scheduleBackgroundPush();
      await _loadEpgStatus();
      if (mounted && !widget.isFirstRun) {
        Navigator.of(context).pop(true);
      }
    } catch (e, st) {
      AppLog.swallowed('Playlist import failed', e, st);
      if (mounted) {
        setState(() {
          _errorText = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _importPublicTest() async {
    await _runImport(() async {
      final repo = ref.read(iptvRepositoryProvider);
      return repo.installPublicSpanishTestPlaylist(
        onProgress: (p) {
          if (mounted) setState(() => _progressText = p.message);
        },
      );
    });
  }

  Future<void> _importM3uUrl() async {
    final url = _m3uUrlCtrl.text.trim();
    if (url.isEmpty) {
      setState(() => _errorText = 'Introduce la URL de la lista M3U o M3U8.');
      return;
    }
    await _runImport(() async {
      final repo = ref.read(iptvRepositoryProvider);
      final src = PlaylistSource(
        name: _m3uNameCtrl.text.trim().isEmpty
            ? 'Lista M3U'
            : _m3uNameCtrl.text.trim(),
        type: PlaylistType.m3uUrl,
        urlOrPath: url,
        epgUrl:
            _m3uEpgCtrl.text.trim().isEmpty ? null : _m3uEpgCtrl.text.trim(),
        userAgent: _m3uUaCtrl.text.trim().isEmpty
            ? AppConstants.defaultUserAgent
            : _m3uUaCtrl.text.trim(),
      );
      return repo.addAndSyncPlaylist(
        src,
        onProgress: (p) {
          if (mounted) setState(() => _progressText = p.message);
        },
      );
    });
  }

  Future<void> _pickM3uFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['m3u', 'm3u8', 'txt'],
    );
    if (files.isNotEmpty && files.first.path != null) {
      setState(() {
        _pickedFilePath = files.first.path;
        if (_fileNameCtrl.text == 'Lista Local') {
          _fileNameCtrl.text =
              files.first.name.replaceAll(RegExp(r'\.(m3u8?|txt)$'), '');
        }
      });
    }
  }

  Future<void> _importLocalFile() async {
    if (_pickedFilePath == null || _pickedFilePath!.isEmpty) {
      setState(
        () => _errorText = 'Selecciona primero un archivo .m3u o .m3u8.',
      );
      return;
    }
    await _runImport(() async {
      final repo = ref.read(iptvRepositoryProvider);
      final src = PlaylistSource(
        name: _fileNameCtrl.text.trim().isEmpty
            ? 'Lista Local'
            : _fileNameCtrl.text.trim(),
        type: PlaylistType.m3uFile,
        urlOrPath: _pickedFilePath!,
        epgUrl:
            _fileEpgCtrl.text.trim().isEmpty ? null : _fileEpgCtrl.text.trim(),
      );
      return repo.addAndSyncPlaylist(
        src,
        onProgress: (p) {
          if (mounted) setState(() => _progressText = p.message);
        },
      );
    });
  }

  Future<void> _importXtream() async {
    final host = _xtHostCtrl.text.trim();
    final user = _xtUserCtrl.text.trim();
    final pass = _xtPassCtrl.text.trim();
    if (host.isEmpty || user.isEmpty || pass.isEmpty) {
      setState(() => _errorText = 'Completa servidor, usuario y contraseña.');
      return;
    }
    await _runImport(() async {
      final repo = ref.read(iptvRepositoryProvider);
      final src = PlaylistSource(
        name: _xtNameCtrl.text.trim().isEmpty
            ? 'Xtream Codes'
            : _xtNameCtrl.text.trim(),
        type: PlaylistType.xtream,
        urlOrPath: host,
        xtreamServerUrl: host,
        xtreamUsername: user,
        xtreamPassword: pass,
      );
      return repo.addAndSyncPlaylist(
        src,
        onProgress: (p) {
          if (mounted) setState(() => _progressText = p.message);
        },
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(kromaControllerProvider).playlists;
    final screen = MediaQuery.sizeOf(context);
    final maxW = (screen.width - 32).clamp(320.0, 660.0);
    final maxH = (screen.height - 28).clamp(320.0, 610.0);

    return Container(
      constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.hairlineStrong),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.68),
            blurRadius: 36,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Clean typographic header (no gradient icon box)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 16, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.isFirstRun
                            ? 'Bienvenido a ${AppConstants.appName}'
                            : 'Listas IPTV y guía EPG',
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.25,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Añade una lista M3U o credenciales Xtream, o carga canales públicos para empezar.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!widget.isFirstRun)
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: AppColors.inkSecondary,
                    onPressed:
                        _isBusy ? null : () => Navigator.of(context).pop(),
                  ),
              ],
            ),
          ),

          // Optional cloud account restore strip on first run
          if (widget.isFirstRun) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.hairline),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.cloud_sync_rounded,
                      size: 19,
                      color: AppColors.signalAmber,
                    ),
                    const SizedBox(width: 11),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '¿Ya tienes cuenta en KromaTV?',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: AppColors.ink,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Entra con tu correo y un código de verificación para cargar tus listas automáticamente.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton(
                      onPressed: _isBusy
                          ? null
                          : () => AccountDialog.show(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      child: const Text('Entrar con correo'),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Quiet inset quick-test strip (no cyan/emerald gradient border)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Probar con TV pública de España',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: AppColors.ink,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Canales legales abiertos (RTVE 24h, autonómicas) con guía EPG.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: _isBusy ? null : _importPublicTest,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                    child: const Text('Cargar prueba'),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          // Trap-free underline tabs (zero boxes at rest)
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.hairline)),
            ),
            child: FocusTraversalGroup(
              child: Row(
                children: [
                  _DialogUnderlineTab(
                    label: 'URL M3U',
                    active: _activeTab == 0,
                    autofocus: true,
                    onActivate: () => setState(() => _activeTab = 0),
                  ),
                  const SizedBox(width: 6),
                  _DialogUnderlineTab(
                    label: 'Archivo',
                    active: _activeTab == 1,
                    onActivate: () => setState(() => _activeTab = 1),
                  ),
                  const SizedBox(width: 6),
                  _DialogUnderlineTab(
                    label: 'Xtream Codes',
                    active: _activeTab == 2,
                    onActivate: () => setState(() => _activeTab = 2),
                  ),
                  const SizedBox(width: 6),
                  _DialogUnderlineTab(
                    label: 'Mis listas (${playlists.length})',
                    active: _activeTab == 3,
                    onActivate: () => setState(() => _activeTab = 3),
                  ),
                ],
              ),
            ),
          ),

          Expanded(
            child: switch (_activeTab) {
              0 => _buildM3uUrlTab(),
              1 => _buildLocalFileTab(),
              2 => _buildXtreamTab(),
              _ => _buildPlaylistsTab(playlists),
            },
          ),

          // Progress / Error Footer
          if (_isBusy || _errorText != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: const BoxDecoration(
                color: AppColors.canvas,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(14)),
                border: Border(top: BorderSide(color: AppColors.hairline)),
              ),
              child: _isBusy
                  ? Row(
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.signalAmber,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _progressText ?? 'Procesando...',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: AppColors.onAirRed,
                          size: 17,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorText!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.onAirRed,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _buildM3uUrlTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TvTextField(
            controller: _m3uUrlCtrl,
            enabled: !_isBusy,
            labelText: 'URL de la lista (.m3u / .m3u8)',
            hintText: 'https://ejemplo.com/lista.m3u8',
          ),
          const SizedBox(height: 10),
          TvTextField(
            controller: _m3uNameCtrl,
            enabled: !_isBusy,
            labelText: 'Nombre de la lista',
          ),
          const SizedBox(height: 10),
          TvTextField(
            controller: _m3uEpgCtrl,
            enabled: !_isBusy,
            labelText: 'URL EPG XMLTV (opcional, varias separadas por coma)',
            hintText: 'https://ejemplo.com/epg.xml.gz',
          ),
          const SizedBox(height: 10),
          TvTextField(
            controller: _m3uUaCtrl,
            enabled: !_isBusy,
            labelText: 'User-Agent personalizado (opcional)',
          ),
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _isBusy ? null : _importM3uUrl,
              child: const Text('Importar lista'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalFileTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _pickedFilePath ??
                        'Ningún archivo seleccionado (.m3u / .m3u8)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: _pickedFilePath != null
                          ? AppColors.ink
                          : AppColors.inkMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: _isBusy ? null : _pickM3uFile,
                child: const Text('Elegir archivo'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TvTextField(
            controller: _fileNameCtrl,
            enabled: !_isBusy,
            labelText: 'Nombre de la lista',
          ),
          const SizedBox(height: 10),
          TvTextField(
            controller: _fileEpgCtrl,
            enabled: !_isBusy,
            labelText: 'URL EPG XMLTV (opcional)',
            hintText: 'https://ejemplo.com/epg.xml.gz',
          ),
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _isBusy ? null : _importLocalFile,
              child: const Text('Cargar archivo'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildXtreamTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TvTextField(
            controller: _xtHostCtrl,
            enabled: !_isBusy,
            labelText: 'URL del servidor Xtream',
            hintText: 'http://servidor.ejemplo.com:8080',
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TvTextField(
                  controller: _xtUserCtrl,
                  enabled: !_isBusy,
                  labelText: 'Usuario',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TvTextField(
                  controller: _xtPassCtrl,
                  enabled: !_isBusy,
                  obscureText: true,
                  labelText: 'Contraseña',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TvTextField(
            controller: _xtNameCtrl,
            enabled: !_isBusy,
            labelText: 'Nombre de la conexión',
          ),
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _isBusy ? null : _importXtream,
              child: const Text('Conectar Xtream'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editPlaylistEpg(PlaylistSource playlist) async {
    final ctrl = TextEditingController(text: playlist.epgUrl ?? '');
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text(
            'URL de la guía EPG',
            style: TextStyle(color: AppColors.ink, fontSize: 16),
          ),
          content: SizedBox(
            width: 420,
            child: TvTextField(
              controller: ctrl,
              labelText: 'XMLTV (varias URLs separadas por coma o espacio)',
              hintText: 'https://www.dropbox.com/s/.../epg.xml?dl=1',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: const Text('Guardar'),
            ),
          ],
        );
      },
    );
    ctrl.dispose();
    if (next == null || playlist.id == null) return;
    try {
      await ref.read(iptvRepositoryProvider).updatePlaylistEpgUrl(
            playlist,
            next.isEmpty ? '' : next,
          );
      await ref.read(kromaControllerProvider.notifier).reloadLibrary();
      if (next.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _isBusy = true;
          _errorText = null;
          _progressText = 'Actualizando guía EPG...';
        });
        try {
          final playlists =
              await ref.read(iptvRepositoryProvider).getPlaylists();
          final urls = <String>[];
          for (final pl in playlists) {
            final raw = pl.id == playlist.id ? next : (pl.epgUrl ?? '');
            EpgUrlUtils.addAll(urls, EpgUrlUtils.splitUrls(raw));
          }
          if (urls.isEmpty) {
            EpgUrlUtils.addAll(urls, EpgUrlUtils.splitUrls(next));
          }
          await ref.read(iptvRepositoryProvider).syncEpgUrls(
                urls,
                userAgent: playlist.userAgent,
                offsetMinutes: playlist.epgOffsetMinutes,
                playlistId: playlist.id,
                onProgress: (p) {
                  if (mounted) setState(() => _progressText = p.message);
                },
              );
          await ref.read(kromaControllerProvider.notifier).reloadLibrary();
        } finally {
          if (mounted) setState(() => _isBusy = false);
        }
      }
      await _loadEpgStatus();
    } catch (e, st) {
      AppLog.swallowed('Failed to update playlist EPG URL', e, st);
      if (mounted) {
        setState(() {
          _errorText = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Widget _buildPlaylistsTab(List<PlaylistSource> playlists) {
    final activeId = ref.watch(kromaControllerProvider).activePlaylistId;
    if (playlists.isEmpty) {
      return const Center(
        child: Text(
          'Todavía no has añadido ninguna lista.',
          style: TextStyle(color: AppColors.inkMuted, fontSize: 13),
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Última actualización EPG',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _epgStatus.displayLine,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: _epgStatus.success || _epgStatus.lastUpdatedMs == null
                        ? AppColors.inkSecondary
                        : AppColors.onAirRed,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      itemCount: playlists.length,
      separatorBuilder: (_, _) => const Divider(
        height: 1,
        indent: 10,
        endIndent: 10,
        color: AppColors.hairline,
      ),
      itemBuilder: (context, index) {
        final pl = playlists[index];
        final isActive = pl.id != null && activeId == pl.id;
        return Row(
          children: [
            Expanded(
              child: TvFocusable(
                onTap: _isBusy || pl.id == null
                    ? null
                    : () async {
                        await ref
                            .read(kromaControllerProvider.notifier)
                            .selectPlaylist(pl.id);
                        if (context.mounted && !widget.isFirstRun) {
                          Navigator.of(context).pop(true);
                        }
                      },
                builder: (context, highlighted, focused) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: focused
                        ? AppColors.surfaceLift
                        : (highlighted
                            ? AppColors.ink.withValues(alpha: 0.04)
                            : Colors.transparent),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: focused ? AppColors.focusRing : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isActive
                            ? Icons.check_rounded
                            : (pl.type == PlaylistType.xtream
                                ? Icons.dns_outlined
                                : pl.type == PlaylistType.m3uFile
                                    ? Icons.description_outlined
                                    : Icons.link_rounded),
                        color: isActive
                            ? AppColors.signalAmber
                            : AppColors.inkMuted,
                        size: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              pl.name,
                              style: TextStyle(
                                fontWeight: isActive
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: AppColors.ink,
                              ),
                            ),
                            Text(
                              pl.urlOrPath,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.inkMuted,
                              ),
                            ),
                            Text(
                              (pl.epgUrl != null && pl.epgUrl!.isNotEmpty)
                                  ? 'EPG: ${pl.epgUrl}'
                                  : 'EPG: se detectará desde url-tvg / x-tvg-url',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Editar URL EPG',
              icon: const Icon(Icons.live_tv_outlined, size: 19),
              color: AppColors.inkSecondary,
              onPressed: _isBusy ? null : () => _editPlaylistEpg(pl),
            ),
            IconButton(
              tooltip: 'Actualizar lista y EPG',
              icon: const Icon(Icons.refresh_rounded, size: 19),
              color: AppColors.inkSecondary,
              onPressed: _isBusy
                  ? null
                  : () => _runImport(() async {
                        return ref
                            .read(iptvRepositoryProvider)
                            .addAndSyncPlaylist(
                              pl,
                              onProgress: (p) {
                                if (mounted) {
                                  setState(() => _progressText = p.message);
                                }
                              },
                            );
                      }),
            ),
            IconButton(
              tooltip: 'Eliminar lista',
              icon: const Icon(
                Icons.delete_outline_rounded,
                color: AppColors.onAirRed,
                size: 19,
              ),
              onPressed: _isBusy || pl.id == null
                  ? null
                  : () async {
                      await ref
                          .read(iptvRepositoryProvider)
                          .deletePlaylist(pl.id!);
                      ref
                          .read(accountSyncProvider.notifier)
                          .scheduleBackgroundPush();
                      await ref
                          .read(kromaControllerProvider.notifier)
                          .reloadLibrary(autoSelectFirstGroup: true);
                    },
            ),
          ],
        );
      },
          ),
        ),
      ],
    );
  }
}

class _DialogUnderlineTab extends StatefulWidget {
  final String label;
  final bool active;
  final bool autofocus;
  final VoidCallback onActivate;

  const _DialogUnderlineTab({
    required this.label,
    required this.active,
    this.autofocus = false,
    required this.onActivate,
  });

  @override
  State<_DialogUnderlineTab> createState() => _DialogUnderlineTabState();
}

class _DialogUnderlineTabState extends State<_DialogUnderlineTab> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
        if (focused && !widget.active) {
          widget.onActivate();
        }
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onActivate,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: _focused
                      ? AppColors.surfaceLift
                      : (_hovered
                          ? AppColors.ink.withValues(alpha: 0.05)
                          : Colors.transparent),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: _focused ? AppColors.focusRing : Colors.transparent,
                    width: 1.5,
                  ),
                ),
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight:
                        (_focused || active) ? FontWeight.w600 : FontWeight.w500,
                    color: (_focused || active || _hovered)
                        ? AppColors.ink
                        : AppColors.inkMuted,
                  ),
                ),
              ),
              if (active)
                Positioned(
                  left: 11,
                  right: 11,
                  bottom: 0,
                  child: Container(
                    height: 2,
                    color: AppColors.ink,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
