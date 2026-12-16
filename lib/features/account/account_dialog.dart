import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/supabase_config.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/account_sync_service.dart';
import '../../player/iptv_player_controller.dart';

/// Optional passwordless Email OTP account & cross-device sync dialog.
class AccountDialog extends ConsumerStatefulWidget {
  const AccountDialog({super.key});

  static Future<bool?> show(BuildContext context) {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (_) => const AccountDialog(),
    );
  }

  @override
  ConsumerState<AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends ConsumerState<AccountDialog> {
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _anonKeyCtrl = TextEditingController();

  bool _otpSent = false;
  bool _showServerSetup = false;
  String? _localMessage;
  String? _localError;

  @override
  void initState() {
    super.initState();
    final snap = ref.read(accountSyncProvider);
    _urlCtrl.text = snap.config.url;
    _anonKeyCtrl.text = snap.config.anonKey;
    _showServerSetup = !snap.isConfigured && !SupabaseConfig.hasCompileTimeConfig;
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    _urlCtrl.dispose();
    _anonKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveServerConfig() async {
    final url = _urlCtrl.text.trim();
    final key = _anonKeyCtrl.text.trim();
    if (!url.startsWith('https://') || key.isEmpty) {
      setState(() {
        _localError =
            'Introduce una URL válida de Supabase (https://...) y tu clave anon.';
      });
      return;
    }
    await ref
        .read(accountSyncProvider.notifier)
        .saveServerConfig(url: url, anonKey: key);
    if (!mounted) return;
    setState(() {
      _showServerSetup = false;
      _localError = null;
      _localMessage = 'Servidor Supabase guardado. Ya puedes iniciar sesión.';
    });
  }

  Future<void> _sendOtp() async {
    setState(() {
      _localError = null;
      _localMessage = null;
    });
    try {
      await ref
          .read(accountSyncProvider.notifier)
          .sendOtpCode(_emailCtrl.text.trim());
      if (!mounted) return;
      setState(() {
        _otpSent = true;
        _localMessage =
            'Hemos enviado un código de verificación a ${_emailCtrl.text.trim()}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _localError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _verifyOtp() async {
    setState(() {
      _localError = null;
      _localMessage = null;
    });
    try {
      final result = await ref
          .read(accountSyncProvider.notifier)
          .verifyOtpAndSync(
            email: _emailCtrl.text.trim(),
            code: _codeCtrl.text.trim(),
          );
      if (!mounted) return;
      final ctrl = ref.read(kromaControllerProvider.notifier);
      if (result.importedPlaylists > 0) {
        ctrl.showToast(
          'Cuenta conectada · ${result.importedPlaylists} lista(s) restaurada(s)',
        );
      } else {
        ctrl.showToast('Cuenta conectada y sincronizada');
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _localError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _syncNow() async {
    setState(() {
      _localError = null;
      _localMessage = null;
    });
    try {
      final result = await ref.read(accountSyncProvider.notifier).syncNow();
      await ref
          .read(kromaControllerProvider.notifier)
          .reloadLibrary(autoSelectFirstGroup: false);
      if (!mounted) return;
      setState(() {
        _localMessage = result.importedPlaylists > 0
            ? 'Sincronizado · ${result.importedPlaylists} lista(s) nueva(s) importada(s).'
            : 'Todo sincronizado con la nube (${result.totalCloudPlaylists} lista(s)).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _localError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _signOut() async {
    await ref.read(accountSyncProvider.notifier).signOut();
    if (!mounted) return;
    setState(() {
      _otpSent = false;
      _codeCtrl.clear();
      _localError = null;
      _localMessage =
          'Sesión cerrada. Tus listas locales siguen guardadas en este dispositivo.';
    });
  }

  String _formatLastSync(DateTime? dt) {
    if (dt == null) return 'Pendiente';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final mo = local.month.toString().padLeft(2, '0');
    return '$dd/$mo a las $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(accountSyncProvider);
    final busy = snap.isBusy || snap.isSyncing;
    final statusColor = snap.isSignedIn
        ? AppColors.playingGreen
        : (snap.isConfigured ? AppColors.signalAmber : AppColors.inkMuted);

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.hairlineStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 510, maxHeight: 620),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      snap.isSignedIn
                          ? Icons.verified_user_rounded
                          : Icons.account_circle_outlined,
                      color: statusColor,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Cuenta y sincronización',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          snap.isSignedIn
                              ? snap.session!.email
                              : 'Opcional · Acceso sin contraseña con código al correo',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: AppColors.inkSecondary,
                    onPressed: busy ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // Signed-in view vs Login view
              if (snap.isSignedIn)
                _buildSignedInBody(snap, busy)
              else
                _buildLoginBody(snap, busy),

              // Live sync progress indicator
              if (busy && snap.syncProgress != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.hairline),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.signalAmber,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          snap.syncProgress!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Info or Error feedback
              if (_localMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.playingGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.playingGreen.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _localMessage!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],

              if (_localError != null ||
                  (snap.lastError != null && !busy)) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.onAirRed.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.onAirRed.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _localError ?? snap.lastError!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],

              // Optional Supabase server config (hidden when compile-time env is baked in)
              if (!SupabaseConfig.hasCompileTimeConfig) ...[
                const SizedBox(height: 16),
                const Divider(color: AppColors.hairline, height: 1),
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () =>
                      setState(() => _showServerSetup = !_showServerSetup),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          _showServerSetup
                              ? Icons.expand_less_rounded
                              : Icons.tune_rounded,
                          size: 16,
                          color: AppColors.inkMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          snap.isConfigured
                              ? 'Configuración del servidor Supabase (conectado)'
                              : 'Configurar servidor Supabase (requerido la primera vez)',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showServerSetup) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Pega la Project URL y la clave anon de tu proyecto Supabase (ver supabase/schema.sql).',
                    style: TextStyle(fontSize: 11.5, color: AppColors.inkMuted),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _urlCtrl,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Supabase Project URL',
                      hintText: 'https://tu-proyecto.supabase.co',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _anonKeyCtrl,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Supabase Anon Key',
                      hintText: 'eyJhbGciOi...',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(
                      onPressed: busy ? null : _saveServerConfig,
                      child: const Text('Guardar servidor'),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSignedInBody(AccountSyncSnapshot snap, bool busy) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.playingGreen,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      snap.session!.email,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Última sincronización: ${_formatLastSync(snap.lastSyncAt)}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.inkMuted,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Se sincronizan automáticamente entre Windows y Android: listas M3U/Xtream, favoritos, grupos ocultos, canales recientes y progreso de películas/series.',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.inkSecondary,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            FilledButton.icon(
              onPressed: busy ? null : _syncNow,
              icon: const Icon(Icons.cloud_sync_rounded, size: 18),
              label: const Text('Sincronizar ahora'),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: busy ? null : _signOut,
              icon: const Icon(
                Icons.logout_rounded,
                size: 17,
                color: AppColors.inkSecondary,
              ),
              label: const Text(
                'Cerrar sesión',
                style: TextStyle(color: AppColors.inkSecondary),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLoginBody(AccountSyncSnapshot snap, bool busy) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Inicia sesión solo con tu correo electrónico. Te enviaremos un código de verificación para restaurar y sincronizar tus listas IPTV, favoritos e historial entre todos tus dispositivos.',
          style: TextStyle(
            fontSize: 12.5,
            color: AppColors.inkSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _emailCtrl,
          enabled: !busy && !_otpSent,
          keyboardType: TextInputType.emailAddress,
          autofocus: !_otpSent && snap.isConfigured,
          onSubmitted: (_) {
            if (!_otpSent && snap.isConfigured && !busy) _sendOtp();
          },
          decoration: const InputDecoration(
            labelText: 'Correo electrónico',
            hintText: 'tu@correo.com',
            prefixIcon: Icon(Icons.email_outlined, size: 19),
            isDense: true,
          ),
        ),
        if (_otpSent) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _codeCtrl,
            enabled: !busy,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(10),
            ],
            onSubmitted: (_) {
              if (!busy) _verifyOtp();
            },
            style: const TextStyle(
              fontSize: 18,
              letterSpacing: 4,
              fontWeight: FontWeight.w700,
            ),
            decoration: const InputDecoration(
              labelText: 'Código de verificación',
              hintText: '12345678',
              prefixIcon: Icon(Icons.pin_outlined, size: 19),
              isDense: true,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            if (!_otpSent)
              FilledButton.icon(
                onPressed: (!snap.isConfigured || busy) ? null : _sendOtp,
                icon: const Icon(Icons.mark_email_read_outlined, size: 18),
                label: const Text('Enviar código'),
              )
            else ...[
              FilledButton.icon(
                onPressed: busy ? null : _verifyOtp,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Verificar y sincronizar'),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: busy ? null : _sendOtp,
                child: const Text('Reenviar'),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                          _otpSent = false;
                          _codeCtrl.clear();
                          _localError = null;
                          _localMessage = null;
                        }),
                child: const Text('Cambiar correo'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
