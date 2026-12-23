import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/models/stremio_addon.dart';
import '../../data/services/stremio_addon_service.dart';
import '../../core/utils/app_log.dart';

/// Lists direct https streams from installed Stremio addons for one movie.
class StremioStreamsDialog extends StatefulWidget {
  final CinemetaMovie movie;
  final Future<void> Function(StremioStreamSource source) onPlay;
  final StremioAddonService? service;
  final http.Client? httpClient;
  final Duration requestTimeout;

  const StremioStreamsDialog({
    super.key,
    required this.movie,
    required this.onPlay,
    this.service,
    this.httpClient,
    this.requestTimeout = const Duration(seconds: 12),
  });

  @override
  State<StremioStreamsDialog> createState() => _StremioStreamsDialogState();
}

class _StremioStreamsDialogState extends State<StremioStreamsDialog> {
  List<StremioStreamSource> _sources = const [];
  List<String> _failedAddons = const [];
  bool _loading = true;
  bool _playing = false;
  bool _noAddons = false;
  String? _error;
  String? _emptyMessage;

  StremioAddonService get _service =>
      widget.service ?? StremioAddonService.instance;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _emptyMessage = null;
      _noAddons = false;
      _playing = false;
    });
    final addons = await _service.loadAddons();
    if (!mounted) return;
    if (addons.isEmpty) {
      setState(() {
        _loading = false;
        _noAddons = true;
        _sources = const [];
        _failedAddons = const [];
      });
      return;
    }
    final result = await _service.fetchStreamsForAddons(
      addons: addons,
      imdbId: widget.movie.imdbId,
      httpClient: widget.httpClient,
      timeout: widget.requestTimeout,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _sources = result.sources;
      _failedAddons = result.failedAddons;
      if (result.sources.isEmpty) {
        if (result.failedAddons.isNotEmpty) {
          _error =
              'No se pudieron consultar los addons (${result.failedAddons.join(', ')}). Comprueba tu conexión e inténtalo de nuevo.';
        } else {
          _emptyMessage =
              'No hay enlaces https directos disponibles para esta película.';
        }
      }
    });
  }

  Future<void> _select(StremioStreamSource source) async {
    if (_playing) return;
    setState(() {
      _playing = true;
      _error = null;
    });
    try {
      await widget.onPlay(source);
      if (mounted) Navigator.of(context).pop();
    } catch (e, st) {
      AppLog.swallowed('lib/features/addons/stremio_streams_dialog.dart: swallowed error', e, st);
      if (!mounted) return;
      setState(() {
        _playing = false;
        _error =
            'No se pudo iniciar la reproducción del enlace. Prueba con otro enlace.';
      });
    }
  }

  Widget _actionButton(
    String label, {
    required VoidCallback onTap,
    bool primary = false,
  }) {
    return TvFocusable(
      onTap: onTap,
      builder: (context, highlighted, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: primary
              ? (focused ? Colors.white : AppColors.ink)
              : (focused ? AppColors.surfaceLift : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: focused
                ? AppColors.focusRing
                : (primary ? Colors.transparent : AppColors.hairlineStrong),
            width: primary && focused ? 2 : 1.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: primary ? FontWeight.w700 : FontWeight.w600,
            color: primary ? AppColors.canvas : AppColors.ink,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.height < 620;
    final inset = compact ? 12.0 : 24.0;
    final maxH = (screen.height - inset * 2).clamp(300.0, 620.0);
    final movie = widget.movie;
    final meta = [
      'Película',
      if (movie.year != null) '${movie.year}',
      if (movie.imdbRating != null) 'IMDb ${movie.imdbRating}',
    ].join(' · ');

    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: EdgeInsets.all(inset),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.hairline),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 680, maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 16 : 22,
                compact ? 12 : 18,
                compact ? 8 : 12,
                compact ? 10 : 14,
              ),
              child: Row(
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
                      Icons.play_circle_outline_rounded,
                      size: 20,
                      color: AppColors.signalAmber,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          movie.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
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
            ),
            const Divider(height: 1, color: AppColors.hairline),
            Expanded(
              child: _loading
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.ink,
                            ),
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Buscando enlaces en addons...',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  : _noAddons
                      ? _buildMessage(
                          icon: Icons.extension_off_outlined,
                          message:
                              'No hay addons instalados. Añade uno en Ajustes > Addons externos (Stremio).',
                        )
                      : _error != null && _sources.isEmpty
                          ? _buildMessage(
                              icon: Icons.error_outline_rounded,
                              message: _error!,
                              showRetry: true,
                            )
                          : _emptyMessage != null
                              ? _buildMessage(
                                  icon: Icons.link_off_rounded,
                                  message: _emptyMessage!,
                                  showRetry: true,
                                )
                              : FocusTraversalGroup(
                                  child: ListView.separated(
                                    padding: EdgeInsets.all(compact ? 10 : 14),
                                    itemCount:
                                        _sources.length + (_error != null || _failedAddons.isNotEmpty ? 1 : 0),
                                    separatorBuilder: (_, _) => const Divider(
                                      height: 1,
                                      color: AppColors.hairline,
                                    ),
                                    itemBuilder: (context, index) {
                                      final hasNotice = _error != null ||
                                          _failedAddons.isNotEmpty;
                                      if (hasNotice && index == 0) {
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 8,
                                          ),
                                          child: Text(
                                            _error ??
                                                'Algunos addons fallaron: ${_failedAddons.join(', ')}.',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: AppColors.signalAmber,
                                            ),
                                          ),
                                        );
                                      }
                                      final sourceIndex =
                                          hasNotice ? index - 1 : index;
                                      final source = _sources[sourceIndex];
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 5,
                                        ),
                                        child: TvFocusable(
                                          autofocus: sourceIndex == 0,
                                          onTap: _playing
                                              ? null
                                              : () => _select(source),
                                          builder: (
                                            context,
                                            highlighted,
                                            focused,
                                          ) =>
                                              AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 110,
                                            ),
                                            padding: const EdgeInsets.all(11),
                                            decoration: BoxDecoration(
                                              color: focused
                                                  ? AppColors.surfaceLift
                                                  : AppColors.canvas,
                                              borderRadius:
                                                  BorderRadius.circular(9),
                                              border: Border.all(
                                                color: focused
                                                    ? AppColors.focusRing
                                                    : AppColors.hairline,
                                                width: focused ? 1.5 : 1,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        source.displayTitle,
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: AppColors.ink,
                                                        ),
                                                      ),
                                                      if (source
                                                          .displaySubtitle
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 3,
                                                        ),
                                                        Text(
                                                          source
                                                              .displaySubtitle,
                                                          maxLines: 2,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: const TextStyle(
                                                            fontSize: 11.5,
                                                            color: AppColors
                                                                .inkSecondary,
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                const Icon(
                                                  Icons.play_arrow_rounded,
                                                  size: 21,
                                                  color: AppColors.ink,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
            ),
            const Divider(height: 1, color: AppColors.hairline),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 14 : 20,
                vertical: compact ? 8 : 10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _loading
                          ? 'Consultando addons...'
                          : _sources.isNotEmpty
                              ? '${_sources.length} enlace${_sources.length == 1 ? '' : 's'} https directo${_sources.length == 1 ? '' : 's'}'
                              : 'Solo enlaces https directos, sin torrents',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ),
                  if (!_loading && _sources.isNotEmpty)
                    _actionButton(
                      'Reintentar',
                      onTap: _playing ? () {} : _load,
                    ),
                  const SizedBox(width: 8),
                  _actionButton(
                    'Cerrar',
                    primary: true,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessage({
    required IconData icon,
    required String message,
    bool showRetry = false,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: FocusTraversalGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 32, color: AppColors.signalAmber),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.inkSecondary,
                ),
              ),
              if (showRetry) ...[
                const SizedBox(height: 14),
                _actionButton(
                  'Reintentar',
                  primary: true,
                  onTap: _load,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
