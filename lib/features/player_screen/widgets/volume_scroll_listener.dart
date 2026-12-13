import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/platform_capabilities.dart';

/// Captures vertical mouse wheel scrolling on desktop (Windows/macOS/Linux)
/// to adjust playback volume whenever the pointer is over a video surface.
class VolumeScrollListener extends StatelessWidget {
  final bool enabled;
  final double step;
  final ValueChanged<double> onVolumeDelta;
  final Widget child;
  final bool? isDesktopOverride;

  const VolumeScrollListener({
    super.key,
    required this.enabled,
    required this.onVolumeDelta,
    required this.child,
    this.step = 5.0,
    this.isDesktopOverride,
  });

  /// Converts a mouse wheel scroll delta into a signed volume step.
  /// Scrolling up (`scrollDelta.dy < 0`) increases volume; scrolling down decreases it.
  static double deltaForScrollOffset(Offset scrollDelta, {double step = 5.0}) {
    if (scrollDelta.dy == 0) return 0.0;
    return scrollDelta.dy < 0 ? step : -step;
  }

  @override
  Widget build(BuildContext context) {
    final allowDesktop = isDesktopOverride ?? PlatformCapabilities.isDesktop;
    if (!allowDesktop || !enabled) {
      return child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent) return;
        final delta = deltaForScrollOffset(event.scrollDelta, step: step);
        if (delta == 0.0) return;
        GestureBinding.instance.pointerSignalResolver.register(
          event,
          (_) => onVolumeDelta(delta),
        );
      },
      child: child,
    );
  }
}
