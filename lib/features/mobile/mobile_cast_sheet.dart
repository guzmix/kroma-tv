import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../data/services/cast_service.dart';
import '../../player/iptv_player_controller.dart';
import 'mobile_theme.dart';

/// Native-feeling OLED bottom sheet for discovering Google Cast / Chromecast /
/// Android TV devices and controlling active Cast playback.
class MobileCastSheet extends ConsumerStatefulWidget {
  final CastMediaRequest? currentMedia;

  const MobileCastSheet({super.key, this.currentMedia});

  static Future<void> show(
    BuildContext context, {
    CastMediaRequest? currentMedia,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => MobileCastSheet(currentMedia: currentMedia),
    );
  }

  @override
  ConsumerState<MobileCastSheet> createState() => _MobileCastSheetState();
}

class _MobileCastSheetState extends ConsumerState<MobileCastSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(castControllerProvider.notifier).startDiscovery();
    });
  }

  @override
  void dispose() {
    ref.read(castControllerProvider.notifier).stopDiscovery();
    super.dispose();
  }

  Future<void> _connectAndCast(CastDevice device) async {
    final castCtrl = ref.read(castControllerProvider.notifier);
    final kromaCtrl = ref.read(kromaControllerProvider.notifier);
    final kromaState = ref.read(kromaControllerProvider);

    // Pause local playback so audio does not double on phone + TV
    if (kromaState.isPlaying) {
      unawaited(kromaCtrl.player.pause());
    }

    await castCtrl.connectToDevice(
      device.id,
      autoCastMedia: widget.currentMedia,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cast = ref.watch(castControllerProvider);
    final castCtrl = ref.read(castControllerProvider.notifier);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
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
            Row(
              children: [
                Icon(
                  cast.isConnected
                      ? Icons.cast_connected_rounded
                      : Icons.cast_rounded,
                  size: 22,
                  color: cast.isConnected
                      ? MobileColors.accent
                      : MobileColors.ink,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    cast.isConnected
                        ? 'Enviando a ${cast.connectedDeviceName ?? "TV"}'
                        : 'Enviar a pantalla (Google Cast)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: MobileColors.ink,
                    ),
                  ),
                ),
                if (cast.isDiscovering && !cast.isConnected)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileColors.accent,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),

            if (!PlatformCapabilities.isAndroid)
              _InfoBanner(
                icon: Icons.info_outline_rounded,
                text:
                    'Google Cast está disponible en Android. En la vista previa de Windows solo se muestra la interfaz.',
              )
            else if (!cast.available)
              _InfoBanner(
                icon: Icons.warning_amber_rounded,
                text:
                    'Este dispositivo no tiene Google Play Services disponibles para Google Cast.',
              )
            else if (cast.isConnected)
              _buildConnectedControls(cast, castCtrl)
            else
              _buildDeviceDiscoveryList(cast),

            const SizedBox(height: 10),
            const Divider(color: MobileColors.hairline, height: 1),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: MobileColors.accent,
              title: const Text(
                'Proxy local para headers IPTV',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: MobileColors.ink,
                ),
              ),
              subtitle: const Text(
                'Actívalo si tu proveedor bloquea la reproducción directa en Chromecast',
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 11.5,
                  color: MobileColors.inkSecondary,
                ),
              ),
              value: cast.useLocalProxy,
              onChanged: castCtrl.setUseLocalProxy,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceDiscoveryList(CastState cast) {
    if (cast.isConnecting) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: MobileColors.accent,
              ),
            ),
            SizedBox(width: 12),
            Text(
              'Conectando con el dispositivo...',
              style: TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 14,
                color: MobileColors.ink,
              ),
            ),
          ],
        ),
      );
    }

    if (cast.devices.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: Column(
            children: [
              Icon(
                Icons.tv_rounded,
                size: 34,
                color: MobileColors.inkMuted,
              ),
              SizedBox(height: 10),
              Text(
                'Buscando dispositivos Chromecast / Google TV...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 13.5,
                  color: MobileColors.ink,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'Asegúrate de que el móvil y la TV estén en la misma red Wi-Fi.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppFonts.sans,
                  fontSize: 12,
                  color: MobileColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: cast.devices.length,
        separatorBuilder: (_, _) =>
            const Divider(height: 1, color: MobileColors.hairline),
        itemBuilder: (_, index) {
          final device = cast.devices[index];
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 2,
            ),
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: MobileColors.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.tv_rounded,
                color: MobileColors.ink,
                size: 20,
              ),
            ),
            title: Text(
              device.name,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
                color: MobileColors.ink,
              ),
            ),
            subtitle: device.description.isNotEmpty
                ? Text(
                    device.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFonts.sans,
                      fontSize: 12,
                      color: MobileColors.inkSecondary,
                    ),
                  )
                : null,
            trailing: const Icon(
              Icons.chevron_right_rounded,
              color: MobileColors.inkMuted,
            ),
            onTap: () => _connectAndCast(device),
          );
        },
      ),
    );
  }

  Widget _buildConnectedControls(CastState cast, CastController castCtrl) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (cast.title != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: MobileColors.surfaceRaised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: MobileColors.hairline),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cast.title!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: AppFonts.sans,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: MobileColors.ink,
                        ),
                      ),
                      if (cast.subtitle != null &&
                          cast.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          cast.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AppFonts.sans,
                            fontSize: 12,
                            color: MobileColors.inkSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  onPressed: castCtrl.playOrPause,
                  icon: Icon(
                    cast.isPlaying
                        ? Icons.pause_circle_filled_rounded
                        : Icons.play_circle_filled_rounded,
                    size: 36,
                    color: MobileColors.ink,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Volume slider (isolated + throttled IPC during drag)
        _CastVolumeSlider(
          volume: cast.volume,
          onCommit: castCtrl.setVolume,
        ),

        const SizedBox(height: 8),
        Row(
          children: [
            if (widget.currentMedia != null) ...[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    final kromaCtrl =
                        ref.read(kromaControllerProvider.notifier);
                    if (ref.read(kromaControllerProvider).isPlaying) {
                      unawaited(kromaCtrl.player.pause());
                    }
                    castCtrl.loadMedia(widget.currentMedia!);
                  },
                  icon: const Icon(Icons.send_to_mobile_rounded, size: 18),
                  label: const Text('Enviar vídeo actual'),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: FilledButton.icon(
                onPressed: () {
                  castCtrl.disconnect();
                  Navigator.pop(context);
                },
                style: FilledButton.styleFrom(
                  backgroundColor: MobileColors.liveRed,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.cast_rounded, size: 18),
                label: const Text('Desconectar'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _InfoBanner extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoBanner({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MobileColors.surfaceRaised,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MobileColors.hairline),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: MobileColors.accent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: AppFonts.sans,
                fontSize: 13,
                color: MobileColors.inkSecondary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CastVolumeSlider extends StatefulWidget {
  final double volume;
  final ValueChanged<double> onCommit;

  const _CastVolumeSlider({
    required this.volume,
    required this.onCommit,
  });

  @override
  State<_CastVolumeSlider> createState() => _CastVolumeSliderState();
}

class _CastVolumeSliderState extends State<_CastVolumeSlider> {
  double? _dragValue;
  DateTime? _lastSentAt;

  void _onChanged(double v) {
    setState(() => _dragValue = v);
    final now = DateTime.now();
    if (_lastSentAt == null ||
        now.difference(_lastSentAt!) >= const Duration(milliseconds: 90)) {
      _lastSentAt = now;
      widget.onCommit(v);
    }
  }

  void _onChangeEnd(double v) {
    setState(() => _dragValue = null);
    _lastSentAt = DateTime.now();
    widget.onCommit(v);
  }

  @override
  Widget build(BuildContext context) {
    final value = (_dragValue ?? widget.volume).clamp(0.0, 1.0);
    return Row(
      children: [
        const Icon(
          Icons.volume_down_rounded,
          size: 20,
          color: MobileColors.inkSecondary,
        ),
        Expanded(
          child: Slider(
            value: value,
            activeColor: MobileColors.accent,
            inactiveColor: MobileColors.surfaceRaised,
            onChanged: _onChanged,
            onChangeEnd: _onChangeEnd,
          ),
        ),
        const Icon(
          Icons.volume_up_rounded,
          size: 20,
          color: MobileColors.inkSecondary,
        ),
      ],
    );
  }
}
