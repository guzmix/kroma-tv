import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../core/widgets/tv_focusable.dart';
import '../../data/services/warp_vpn_service.dart';

/// Quick configuration & status dialog for KromaTV's Cloudflare WARP / WireGuard VPN switch.
class VpnControlDialog extends ConsumerStatefulWidget {
  const VpnControlDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (_) => const VpnControlDialog(),
    );
  }

  @override
  ConsumerState<VpnControlDialog> createState() => _VpnControlDialogState();
}

class _VpnControlDialogState extends ConsumerState<VpnControlDialog> {
  late final TextEditingController _customConfCtrl;
  bool _showAdvanced = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final ctrl = ref.read(warpVpnProvider.notifier);
    _customConfCtrl = TextEditingController(text: ctrl.customConfig ?? '');
    Future.microtask(ctrl.refresh);
  }

  @override
  void dispose() {
    _customConfCtrl.dispose();
    super.dispose();
  }

  Color _statusColor(WarpVpnState s) => switch (s) {
        WarpVpnState.connected => const Color(0xFF22C55E),
        WarpVpnState.connecting => AppColors.signalAmber,
        WarpVpnState.unavailable => AppColors.onAirRed,
        WarpVpnState.disconnected => AppColors.inkMuted,
      };

  String _statusLabel(WarpVpnSnapshot snap) => switch (snap.state) {
        WarpVpnState.connected => 'VPN conectada',
        WarpVpnState.connecting => 'Conectando...',
        WarpVpnState.unavailable => PlatformCapabilities.isWindows
            ? 'Cloudflare WARP no detectado'
            : 'VPN no disponible',
        WarpVpnState.disconnected => 'VPN desconectada',
      };

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(warpVpnProvider);
    final ctrl = ref.read(warpVpnProvider.notifier);
    final isAndroid = PlatformCapabilities.isAndroid;
    final isWindows = PlatformCapabilities.isWindows;
    final dotColor = _statusColor(snap.state);

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.hairline),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 620),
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
                      color: dotColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: dotColor.withValues(alpha: 0.4)),
                    ),
                    child: Icon(
                      snap.isConnected
                          ? Icons.verified_user_rounded
                          : Icons.shield_outlined,
                      size: 20,
                      color: dotColor,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'VPN rápida · Cloudflare WARP',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: dotColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                '${_statusLabel(snap)} · ${snap.detail}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.inkSecondary,
                                ),
                              ),
                            ),
                          ],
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

              if (snap.endpoint != null && snap.endpoint!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Servidor: ${snap.endpoint}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: AppColors.inkMuted,
                  ),
                ),
              ],

              if (snap.lastError != null && snap.lastError!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.onAirRed.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.onAirRed.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    snap.lastError!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 18),

              // Primary Connect / Disconnect or Windows Install guidance
              if (snap.isUnavailable && isWindows) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.canvas,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.hairline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'En Windows, KromaTV controla directamente el cliente oficial gratuito Cloudflare WARP.',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: ctrl.openExternalWarpOrDownload,
                            icon: const Icon(Icons.download_rounded, size: 17),
                            label: const Text('Descargar Cloudflare WARP'),
                          ),
                          OutlinedButton.icon(
                            onPressed: ctrl.refresh,
                            icon: const Icon(Icons.refresh_rounded, size: 17),
                            label: const Text('Ya lo instalé, comprobar'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: snap.isConnecting
                            ? null
                            : () async {
                                if (snap.isConnected &&
                                    snap.mode == 'external_vpn') {
                                  await ctrl.openExternalWarpOrDownload();
                                } else {
                                  await ctrl.toggle();
                                }
                              },
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          backgroundColor: snap.isConnected
                              ? AppColors.surfaceLift
                              : AppColors.ink,
                          foregroundColor: snap.isConnected
                              ? AppColors.ink
                              : AppColors.canvas,
                        ),
                        icon: snap.isConnecting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.signalAmber,
                                ),
                              )
                            : Icon(
                                snap.isConnected
                                    ? Icons.power_settings_new_rounded
                                    : Icons.shield_rounded,
                                size: 18,
                              ),
                        label: Text(
                          snap.isConnecting
                              ? 'Conectando...'
                              : (snap.isConnected
                                  ? (snap.mode == 'external_vpn'
                                      ? 'Abrir app VPN externa'
                                      : 'Desconectar VPN WARP')
                                  : 'Conectar VPN WARP ahora'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 16),
              const Divider(color: AppColors.hairline, height: 1),
              const SizedBox(height: 8),

              // Auto-connect on app launch
              _VpnToggleRow(
                title: 'Conectar siempre al abrir KromaTV',
                subtitle:
                    'Activa automáticamente la VPN WARP cada vez que inicies la aplicación.',
                value: snap.autoConnectOnLaunch,
                onChanged: ctrl.setAutoConnectOnLaunch,
              ),

              if (isAndroid) ...[
                _VpnToggleRow(
                  title: 'Solo proteger KromaTV (recomendado)',
                  subtitle:
                      'Aplica WARP únicamente a KromaTV para no interferir con Prime Video, Netflix u otras apps del Fire TV.',
                  value: snap.splitTunnelAppOnly,
                  onChanged: ctrl.setSplitTunnelAppOnly,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _showAdvanced = !_showAdvanced),
                      icon: Icon(
                        _showAdvanced
                            ? Icons.expand_less_rounded
                            : Icons.tune_rounded,
                        size: 16,
                      ),
                      label: Text(
                        snap.hasCustomConfig
                            ? 'Perfil WireGuard personalizado (activo)'
                            : 'Opciones avanzadas / WireGuard .conf',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: ctrl.openExternalWarpOrDownload,
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('App 1.1.1.1 / Ajustes VPN'),
                    ),
                  ],
                ),
                if (_showAdvanced) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.canvas,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Perfil WireGuard opcional (deja vacío para usar Cloudflare WARP automático):',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TvTextField(
                          controller: _customConfCtrl,
                          labelText: 'Contenido .conf de WireGuard',
                          hintText: '[Interface]\nPrivateKey = ...\n[Peer]...',
                        ),
                        if (_validationError != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            _validationError!,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.onAirRed,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton(
                              onPressed: () async {
                                final err = await ctrl.saveCustomConfig(
                                  _customConfCtrl.text,
                                );
                                if (mounted) {
                                  setState(() => _validationError = err);
                                }
                              },
                              child: const Text('Guardar perfil'),
                            ),
                            OutlinedButton(
                              onPressed: () async {
                                _customConfCtrl.clear();
                                await ctrl.saveCustomConfig(null);
                                await ctrl.resetWarpRegistration();
                                if (mounted) {
                                  setState(() => _validationError = null);
                                }
                              },
                              child: const Text('Restablecer WARP'),
                            ),
                          ],
                        ),
                      ],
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
}

class _VpnToggleRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _VpnToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: TvFocusable(
        onTap: () => onChanged(!value),
        builder: (context, highlighted, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: focused
                ? AppColors.surfaceLift
                : (highlighted
                    ? AppColors.ink.withValues(alpha: 0.05)
                    : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: focused ? AppColors.focusRing : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: const Color(0xFF22C55E),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
