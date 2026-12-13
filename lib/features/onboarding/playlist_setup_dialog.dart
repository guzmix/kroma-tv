import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/models/playlist_source.dart';
import '../../player/iptv_player_controller.dart';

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
        await ref.read(kromaControllerProvider.notifier).selectPlaylist(saved!.id);
      } else {
        await ref
            .read(kromaControllerProvider.notifier)
            .reloadLibrary(autoSelectFirstGroup: true);
      }
      if (mounted && !widget.isFirstRun) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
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
      setState(() => _errorText = 'Introduce la URL de la lista M3U / M3U8.');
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
        epgUrl: _m3uEpgCtrl.text.trim().isEmpty ? null : _m3uEpgCtrl.text.trim(),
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
      setState(() => _errorText = 'Selecciona primero un archivo .m3u o .m3u8.');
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
    final maxW = (screen.width - 32).clamp(320.0, 680.0);
    final maxH = (screen.height - 28).clamp(320.0, 620.0);

    return Container(
      constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.65),
            blurRadius: 36,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.accentCyan, AppColors.accentEmerald],
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.live_tv_rounded, color: AppColors.bgVoid),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.isFirstRun
                            ? 'Bienvenido a ${AppConstants.appName}'
                            : 'Listas IPTV y Guía EPG',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const Text(
                        'Añade tus listas M3U / Xtream o carga canales públicos legales para probar el motor GPU',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!widget.isFirstRun)
                  IconButton(
                    icon: const Icon(Icons.close, color: AppColors.textSecondary),
                    onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
                  ),
              ],
            ),
          ),

          // Quick 1-click legal public Spanish test playlist banner
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    AppColors.accentCyan.withValues(alpha: 0.14),
                    AppColors.accentEmerald.withValues(alpha: 0.08),
                  ],
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.accentCyan.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.auto_awesome,
                    color: AppColors.accentCyan,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Prueba rápida en 1 clic — TV Pública España + Guía EPG',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Canales legales abiertos (RTVE 24h, autonómicas, etc.) + XMLTV para validar shaders y A/B',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _isBusy ? null : _importPublicTest,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.accentCyan,
                      foregroundColor: AppColors.bgVoid,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                    icon: const Icon(Icons.bolt_rounded, size: 18),
                    label: const Text(
                      'Cargar prueba',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Trap-free keyboard & Fire TV remote Tab Bar (focus switches tab immediately)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: FocusTraversalGroup(
              child: Row(
                children: [
                  Expanded(
                    child: _DialogTabPill(
                      label: 'URL M3U',
                      icon: Icons.link_rounded,
                      active: _activeTab == 0,
                      autofocus: true,
                      onActivate: () => setState(() => _activeTab = 0),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DialogTabPill(
                      label: 'Archivo M3U',
                      icon: Icons.folder_open_rounded,
                      active: _activeTab == 1,
                      onActivate: () => setState(() => _activeTab = 1),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DialogTabPill(
                      label: 'Xtream Codes',
                      icon: Icons.dns_rounded,
                      active: _activeTab == 2,
                      onActivate: () => setState(() => _activeTab = 2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DialogTabPill(
                      label: 'Mis listas (${playlists.length})',
                      icon: Icons.playlist_play_rounded,
                      active: _activeTab == 3,
                      onActivate: () => setState(() => _activeTab = 3),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 8),
          const Divider(height: 1, color: AppColors.borderSubtle),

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
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: const BoxDecoration(
                color: AppColors.bgElevated,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(18)),
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: _isBusy
                  ? Row(
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: AppColors.accentCyan,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _progressText ?? 'Procesando...',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: AppColors.accentLive,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorText!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.accentLive,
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
      padding: const EdgeInsets.all(20),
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
            labelText:
                'URL EPG XMLTV (opcional — detecta url-tvg automáticamente)',
            hintText: 'https://ejemplo.com/epg.xml.gz',
          ),
          const SizedBox(height: 10),
          TvTextField(
            controller: _m3uUaCtrl,
            enabled: !_isBusy,
            labelText: 'User-Agent personalizado (opcional)',
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _isBusy ? null : _importM3uUrl,
              icon: const Icon(Icons.download_rounded),
              label: const Text('Importar lista M3U'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalFileTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.bgElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Text(
                    _pickedFilePath ??
                        'Ningún archivo seleccionado (.m3u / .m3u8)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: _pickedFilePath != null
                          ? AppColors.textPrimary
                          : AppColors.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _isBusy ? null : _pickM3uFile,
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('Elegir archivo'),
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
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _isBusy ? null : _importLocalFile,
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('Cargar archivo M3U'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildXtreamTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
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
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _isBusy ? null : _importXtream,
              icon: const Icon(Icons.cloud_download_rounded),
              label: const Text('Conectar Xtream (Live + EPG)'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaylistsTab(List<PlaylistSource> playlists) {
    final activeId = ref.watch(kromaControllerProvider).activePlaylistId;
    if (playlists.isEmpty) {
      return const Center(
        child: Text(
          'Todavía no has añadido ninguna lista.',
          style: TextStyle(color: AppColors.textMuted),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: playlists.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final pl = playlists[index];
        final isActive = pl.id != null && activeId == pl.id;
        return TvFocusable(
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
          builder: (context, highlighted, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: focused
                  ? const Color(0xFF153654)
                  : (isActive ? AppColors.accentBluePill : AppColors.bgElevated),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused
                    ? AppColors.accentCyan
                    : (isActive ? AppColors.accentCyan : AppColors.borderSubtle),
                width: focused ? 1.6 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isActive
                      ? Icons.check_circle_rounded
                      : (pl.type == PlaylistType.xtream
                          ? Icons.dns_rounded
                          : pl.type == PlaylistType.m3uFile
                              ? Icons.description_rounded
                              : Icons.link_rounded),
                  color: AppColors.accentCyan,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pl.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        pl.urlOrPath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Actualizar canales, Pelis/Series y EPG',
                  icon: const Icon(Icons.refresh_rounded, size: 20),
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
                    color: AppColors.accentLive,
                    size: 20,
                  ),
                  onPressed: _isBusy || pl.id == null
                      ? null
                      : () async {
                          await ref
                              .read(iptvRepositoryProvider)
                              .deletePlaylist(pl.id!);
                          await ref
                              .read(kromaControllerProvider.notifier)
                              .reloadLibrary(autoSelectFirstGroup: true);
                        },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DialogTabPill extends StatefulWidget {
  final String label;
  final IconData icon;
  final bool active;
  final bool autofocus;
  final VoidCallback onActivate;

  const _DialogTabPill({
    required this.label,
    required this.icon,
    required this.active,
    this.autofocus = false,
    required this.onActivate,
  });

  @override
  State<_DialogTabPill> createState() => _DialogTabPillState();
}

class _DialogTabPillState extends State<_DialogTabPill> {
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
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _focused
                  ? const Color(0xFF153654)
                  : (active
                      ? AppColors.accentBluePill
                      : (_hovered ? AppColors.bgElevated : AppColors.bgPanel)),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: _focused
                    ? AppColors.accentCyan
                    : (active
                        ? AppColors.accentCyan.withValues(alpha: 0.55)
                        : AppColors.borderSubtle),
                width: _focused ? 1.6 : 1,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  widget.icon,
                  size: 14,
                  color: (_focused || active)
                      ? AppColors.accentCyan
                      : AppColors.textMuted,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: (_focused || active)
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: (_focused || active)
                          ? Colors.white
                          : AppColors.textSecondary,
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
}
