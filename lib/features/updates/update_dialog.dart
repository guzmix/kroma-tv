import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/services/app_update_service.dart';

/// Clean Fire TV / Desktop D-Pad-friendly OTA update dialog.
class AppUpdateDialog extends StatefulWidget {
  final AppReleaseInfo release;
  final bool isManualCheck;

  const AppUpdateDialog({
    super.key,
    required this.release,
    this.isManualCheck = false,
  });

  static Future<void> show(
    BuildContext context, {
    required AppReleaseInfo release,
    bool isManualCheck = false,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => AppUpdateDialog(
        release: release,
        isManualCheck: isManualCheck,
      ),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _isDownloading = false;
  bool _isCancelled = false;
  bool _isInstalling = false;
  UpdateDownloadProgress? _progress;
  File? _downloadedFile;
  String? _statusMessage;
  String? _errorMessage;

  Future<void> _startDownloadAndInstall() async {
    if (_isDownloading || _isInstalling) return;

    if (_downloadedFile != null && await _downloadedFile!.exists()) {
      await _triggerInstall(_downloadedFile!);
      return;
    }

    setState(() {
      _isDownloading = true;
      _isCancelled = false;
      _errorMessage = null;
      _statusMessage = 'Conectando con GitHub Releases...';
      _progress = null;
    });

    try {
      final file = await AppUpdateService.instance.downloadReleaseAsset(
        widget.release,
        isCancelled: () => _isCancelled,
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            final mbDown = (p.receivedBytes / (1024 * 1024)).toStringAsFixed(1);
            if (p.totalBytes > 0) {
              final mbTot = (p.totalBytes / (1024 * 1024)).toStringAsFixed(1);
              _statusMessage = 'Descargando $mbDown / $mbTot MB...';
            } else {
              _statusMessage = 'Descargando $mbDown MB...';
            }
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadedFile = file;
      });
      await _triggerInstall(file);
    } on UpdateCancelledException {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _statusMessage = 'Descarga cancelada.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _errorMessage = 'No se pudo descargar la actualización: $e';
      });
    }
  }

  Future<void> _triggerInstall(File file) async {
    setState(() {
      _isInstalling = true;
      _errorMessage = null;
      _statusMessage = Platform.isAndroid
          ? 'Abriendo instalador del sistema...'
          : 'Aplicando actualización y reiniciando...';
    });

    try {
      final guidance =
          await AppUpdateService.instance.installDownloadedUpdate(file);
      if (!mounted) return;
      setState(() {
        _isInstalling = false;
        if (guidance != null) {
          _statusMessage = guidance;
        } else {
          _statusMessage = Platform.isAndroid
              ? 'Confirma la instalación en pantalla para actualizar KromaTV.'
              : 'Reiniciando KromaTV...';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isInstalling = false;
        _errorMessage = 'No se pudo iniciar la instalación: $e';
      });
    }
  }

  Future<void> _ignoreAndClose() async {
    await AppUpdateService.instance.ignoreVersion(widget.release.latestVersion);
    if (mounted) Navigator.of(context).pop();
  }

  void _closeOrCancel() {
    if (_isDownloading) {
      _isCancelled = true;
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final maxW = (screen.width * 0.78).clamp(360.0, 520.0);
    final maxH = (screen.height * 0.84).clamp(280.0, 460.0);
    final release = widget.release;
    final notes = release.releaseNotes.isNotEmpty
        ? release.releaseNotes
        : 'Mejoras de rendimiento, estabilidad y corrección de errores.';

    final primaryLabel = _isDownloading
        ? 'Descargando...'
        : (_downloadedFile != null
            ? 'Instalar ahora'
            : (release.hasInstallableAsset
                ? 'Descargar e instalar'
                : 'Sin binario compatible'));

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.hairlineStrong),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Nueva versión disponible',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.25,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'v${release.currentVersion} a v${release.latestVersion}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: AppColors.signalAmber,
                    ),
                  ),
                  if (release.formattedSize.isNotEmpty)
                    Text(
                      release.formattedSize,
                      style: const TextStyle(
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: AppColors.inkMuted,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.hairline),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: SingleChildScrollView(
                    child: Text(
                      notes,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1, color: AppColors.hairline),
              if (_isDownloading || _statusMessage != null) ...[
                const SizedBox(height: 12),
                if (_isDownloading) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: _progress?.fraction,
                      minHeight: 3.5,
                      backgroundColor: AppColors.hairline,
                      color: AppColors.signalAmber,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                if (_statusMessage != null)
                  Text(
                    _statusMessage!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.signalAmber,
                    ),
                  ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppColors.onAirRed,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (!widget.isManualCheck && !_isDownloading)
                    TvFocusable(
                      onTap: _ignoreAndClose,
                      builder: (_, isHighlighted, isFocused) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: isFocused
                              ? AppColors.surfaceLift
                              : (isHighlighted
                                  ? AppColors.ink.withValues(alpha: 0.06)
                                  : Colors.transparent),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isFocused
                                ? AppColors.focusRing
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Text(
                          'Omitir versión',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: isFocused
                                ? AppColors.ink
                                : AppColors.inkMuted,
                          ),
                        ),
                      ),
                    ),
                  TvFocusable(
                    onTap: _closeOrCancel,
                    builder: (_, isHighlighted, isFocused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: isFocused
                            ? AppColors.surfaceLift
                            : (isHighlighted
                                ? AppColors.ink.withValues(alpha: 0.08)
                                : AppColors.ink.withValues(alpha: 0.05)),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isFocused
                              ? AppColors.focusRing
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        _isDownloading ? 'Cancelar' : 'Más tarde',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ),
                  TvFocusable(
                    autofocus: true,
                    onTap: (!_isDownloading &&
                            !_isInstalling &&
                            release.hasInstallableAsset)
                        ? _startDownloadAndInstall
                        : null,
                    builder: (_, isHighlighted, isFocused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: release.hasInstallableAsset
                            ? (isHighlighted ? Colors.white : AppColors.ink)
                            : AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isFocused
                              ? AppColors.signalAmber
                              : Colors.transparent,
                          width: 1.8,
                        ),
                      ),
                      child: Text(
                        primaryLabel,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: release.hasInstallableAsset
                              ? AppColors.canvas
                              : AppColors.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
