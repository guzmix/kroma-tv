import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/models/stremio_addon.dart';
import '../../data/services/stremio_addon_service.dart';
import '../../core/utils/app_log.dart';

/// Local management of user-supplied Stremio-compatible stream addons.
class StremioAddonsDialog extends StatefulWidget {
  final StremioAddonService? service;
  final http.Client? httpClient;
  final Duration validationTimeout;

  const StremioAddonsDialog({
    super.key,
    this.service,
    this.httpClient,
    this.validationTimeout = const Duration(seconds: 10),
  });

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (_) => const StremioAddonsDialog(),
    );
  }

  @override
  State<StremioAddonsDialog> createState() => _StremioAddonsDialogState();
}

class _StremioAddonsDialogState extends State<StremioAddonsDialog> {
  final TextEditingController _urlCtrl = TextEditingController();
  List<StremioAddon> _addons = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _status;

  StremioAddonService get _service =>
      widget.service ?? StremioAddonService.instance;

  @override
  void initState() {
    super.initState();
    Future.microtask(_reload);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final addons = await _service.loadAddons();
    if (!mounted) return;
    setState(() {
      _addons = addons;
      _loading = false;
    });
  }

  Future<void> _add() async {
    if (_busy) return;
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _error = 'Pega la URL del manifest del addon.';
        _status = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final addon = await _service.addAddon(
        raw,
        httpClient: widget.httpClient,
        timeout: widget.validationTimeout,
      );
      final addons = await _service.loadAddons();
      if (!mounted) return;
      _urlCtrl.clear();
      setState(() {
        _addons = addons;
        _busy = false;
        _status = 'Addon "${addon.name}" añadido.';
      });
    } on StremioAddonException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e, st) {
      AppLog.swallowed('lib/features/addons/stremio_addons_dialog.dart: swallowed error', e, st);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'No se pudo validar el addon. Inténtalo de nuevo.';
      });
    }
  }

  Future<void> _remove(StremioAddon addon) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      await _service.removeAddon(addon.manifestUrl);
      final addons = await _service.loadAddons();
      if (!mounted) return;
      setState(() {
        _addons = addons;
        _busy = false;
        _status = 'Addon eliminado.';
      });
    } catch (e, st) {
      AppLog.swallowed('lib/features/addons/stremio_addons_dialog.dart: swallowed error', e, st);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'No se pudo eliminar el addon.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.height < 620;
    final inset = compact ? 12.0 : 24.0;
    final maxH = (screen.height - inset * 2).clamp(300.0, 640.0);

    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: EdgeInsets.all(inset),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.hairline),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 640, maxHeight: maxH),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(compact ? 16 : 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.signalAmber.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: AppColors.signalAmber.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Icon(
                      Icons.extension_outlined,
                      size: 19,
                      color: AppColors.signalAmber,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Addons externos (Stremio)',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    icon: const Icon(Icons.close_rounded, size: 19),
                    color: AppColors.inkMuted,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              SizedBox(height: compact ? 10 : 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.canvas,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.hairline),
                ),
                child: const Text(
                  'Fuentes de terceros aportadas por el usuario. Solo se usan enlaces https directos y subtítulos de addons; no se guardan en la nube ni en tu biblioteca IPTV. La URL del manifest puede contener tu clave de debrid: se oculta en la lista y no se muestra completa.',
                  style: TextStyle(
                    fontSize: 11.8,
                    height: 1.4,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ),
              SizedBox(height: compact ? 10 : 14),
              FocusTraversalGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TvTextField(
                      controller: _urlCtrl,
                      labelText: 'URL del manifest',
                      hintText: 'https://.../manifest.json',
                      obscureText: true,
                      enabled: !_busy,
                      onSubmitted: (_) => _add(),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        TvFocusable(
                          onTap: _busy ? null : _add,
                          builder: (context, highlighted, focused) =>
                              AnimatedContainer(
                            duration: const Duration(milliseconds: 110),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: _busy
                                  ? AppColors.inkMuted
                                  : (focused
                                      ? Colors.white
                                      : AppColors.ink),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: focused
                                    ? AppColors.focusRing
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_busy)
                                  const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppColors.canvas,
                                    ),
                                  )
                                else
                                  const Icon(
                                    Icons.add_rounded,
                                    size: 17,
                                    color: AppColors.canvas,
                                  ),
                                const SizedBox(width: 6),
                                Text(
                                  _busy ? 'Validando...' : 'Añadir addon',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.canvas,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppColors.onAirRed.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: AppColors.onAirRed.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],
              if (_status != null) ...[
                const SizedBox(height: 10),
                Text(
                  _status!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.playingGreen,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              const Divider(height: 1, color: AppColors.hairline),
              const SizedBox(height: 10),
              Text(
                'Instalados (${_addons.length})',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.inkSecondary,
                ),
              ),
              const SizedBox(height: 8),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                )
              else if (_addons.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No hay addons instalados. Pega arriba la URL del manifest de tu addon (por ejemplo Torrentio con debrid).',
                    style: TextStyle(
                      fontSize: 12.2,
                      height: 1.4,
                      color: AppColors.inkMuted,
                    ),
                  ),
                )
              else
                FocusTraversalGroup(
                  child: Column(
                    children: [
                      for (final addon in _addons) ...[
                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: AppColors.canvas,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: AppColors.hairline),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            addon.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.ink,
                                            ),
                                          ),
                                        ),
                                        if (addon.version.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            'v${addon.version}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppColors.inkMuted,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (addon.description != null &&
                                        addon.description!.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        addon.description!,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppColors.inkSecondary,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 4),
                                    Text(
                                      [
                                        if (addon.supportsStream) 'Streams',
                                        if (addon.supportsSubtitles)
                                          'Subtítulos',
                                      ].join(' · '),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.inkSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      addon.maskedManifestUrl,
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
                              const SizedBox(width: 10),
                              TvFocusable(
                                onTap: _busy
                                    ? null
                                    : () => _remove(addon),
                                builder: (context, highlighted, focused) =>
                                    AnimatedContainer(
                                  duration: const Duration(milliseconds: 110),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: focused
                                        ? AppColors.surfaceLift
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(7),
                                    border: Border.all(
                                      color: focused
                                          ? AppColors.focusRing
                                          : AppColors.hairlineStrong,
                                    ),
                                  ),
                                  child: const Text(
                                    'Eliminar',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
