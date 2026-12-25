import 'dart:async';

import 'package:flutter/foundation.dart';

/// Shared OSD auto-hide timer used by the desktop/TV and mobile players.
///
/// Hover and pointer throttles skip heavier work, but they must still keep
/// the hide timer alive. Scrubbing pauses auto-hide until the drag ends.
class OsdAutoHideController {
  OsdAutoHideController({
    this.defaultHideAfter = const Duration(seconds: 4),
    this.throttle = const Duration(milliseconds: 400),
    this.onBeforeHide,
  });

  final Duration defaultHideAfter;
  final Duration throttle;

  /// Return false to keep the OSD visible (for example when the route is
  /// no longer current and the caller re-arms a longer timer).
  final bool Function()? onBeforeHide;

  final ValueNotifier<bool> visible = ValueNotifier<bool>(true);

  Timer? _timer;
  DateTime? _lastKickAt;
  DateTime? _lastHoverKickAt;
  bool _scrubbing = false;
  bool _disposed = false;

  bool get isScrubbing => _scrubbing;

  void kick({
    Duration? duration,
    bool force = false,
    bool fromHover = false,
  }) {
    if (_disposed) return;
    final hideAfter = duration ?? defaultHideAfter;
    if (_scrubbing) {
      _timer?.cancel();
      if (!visible.value) visible.value = true;
      return;
    }

    if (fromHover && visible.value) {
      final now = DateTime.now();
      if (_lastHoverKickAt != null &&
          now.difference(_lastHoverKickAt!) < throttle) {
        _scheduleHide(hideAfter);
        return;
      }
      _lastHoverKickAt = now;
    } else if (!force &&
        visible.value &&
        _lastKickAt != null &&
        DateTime.now().difference(_lastKickAt!) < throttle) {
      return;
    }

    _lastKickAt = DateTime.now();
    if (!visible.value) visible.value = true;
    _scheduleHide(hideAfter);
  }

  void beginScrub() {
    if (_disposed) return;
    _scrubbing = true;
    _timer?.cancel();
    if (!visible.value) visible.value = true;
  }

  void endScrub() {
    if (_disposed) return;
    _scrubbing = false;
    kick(force: true);
  }

  void hide() {
    if (_disposed) return;
    _timer?.cancel();
    if (visible.value) visible.value = false;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    visible.dispose();
  }

  void _scheduleHide(Duration duration) {
    _timer?.cancel();
    _timer = Timer(duration, () {
      if (_disposed || _scrubbing) return;
      final allowHide = onBeforeHide?.call() ?? true;
      if (!allowHide) return;
      visible.value = false;
    });
  }
}
