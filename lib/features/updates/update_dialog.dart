import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/services/app_update_service.dart';

/// Fire TV / Desktop D-Pad-friendly OTA update dialog backed by GitHub Releases.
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

    // If APK was already downloaded and user just came back from Fire TV permissions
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
        _errorMessage = 'Error al descargar la actualización: $e';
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
    final maxW = (screen.width * 0.78).clamp(360.0, 560.0);
    final maxH = (screen.height * 0.84).clamp(300.0, 480.0);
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
      backgroundColor: AppColors.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.borderSubtle),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.accentCyan.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: AppColors.accentCyan.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Icon(
                      Icons.system_update_alt_rounded,
                      color: AppColors.accentCyan,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Nueva versión disponible',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'v${release.currentVersion} → v${release.latestVersion}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.accentCyan,
                              ),
                            ),
                            if (release.formattedSize.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.bgElevated,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: AppColors.borderSubtle,
                                  ),
                                ),
                                child: Text(
                                  release.formattedSize,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.bgElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      notes,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
              if (_isDownloading || _statusMessage != null) ...[
                const SizedBox(height: 12),
                if (_isDownloading) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: _progress?.fraction,
                      minHeight: 7,
                      backgroundColor: AppColors.bgElevated,
                      color: AppColors.accentCyan,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                if (_statusMessage != null)
                  Text(
                    _statusMessage!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.accentCyan,
                    ),
                  ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFFF6B6B),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (!widget.isManualCheck && !_isDownloading)
                    TvFocusable(
                      onTap: _ignoreAndClose,
                      builder: (_, isHighlighted, isFocused) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: isHighlighted
                              ? AppColors.bgElevated
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isFocused
                                ? AppColors.accentCyan
                                : AppColors.borderSubtle,
                            width: isFocused ? 1.6 : 1,
                          ),
                        ),
                        child: const Text(
                          'Omitir versión',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  TvFocusable(
                    onTap: _closeOrCancel,
                    builder: (_, isHighlighted, isFocused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: isHighlighted
                            ? AppColors.bgSurface
                            : AppColors.bgElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isFocused
                              ? AppColors.accentCyan
                              : AppColors.borderSubtle,
                          width: isFocused ? 1.6 : 1,
                        ),
                      ),
                      child: Text(
                        _isDownloading ? 'Cancelar' : 'Más tarde',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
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
                            ? (isHighlighted
                                ? AppColors.accentCyan.withValues(alpha: 0.9)
                                : AppColors.accentCyan)
                            : AppColors.bgElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isFocused
                              ? Colors.white
                              : Colors.transparent,
                          width: 1.6,
                        ),
                      ),
                      child: Text(
                        primaryLabel,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: release.hasInstallableAsset
                              ? AppColors.bgVoid
                              : AppColors.textMuted,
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
