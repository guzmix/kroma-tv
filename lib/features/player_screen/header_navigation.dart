import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

KeyEventResult handleHeaderSectionTabKeyEvent(
  KeyEvent event, {
  required FocusNode? primaryFocus,
  required FocusNode liveTabNode,
  required FocusNode moviesTabNode,
  required FocusNode seriesTabNode,
  FocusNode? sportsTabNode,
}) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }

  if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
    if (primaryFocus == moviesTabNode) {
      liveTabNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (primaryFocus == seriesTabNode) {
      moviesTabNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (sportsTabNode != null && primaryFocus == sportsTabNode) {
      seriesTabNode.requestFocus();
      return KeyEventResult.handled;
    }
  }

  if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
    if (primaryFocus == liveTabNode) {
      moviesTabNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (primaryFocus == moviesTabNode) {
      seriesTabNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (sportsTabNode != null && primaryFocus == seriesTabNode) {
      sportsTabNode.requestFocus();
      return KeyEventResult.handled;
    }
  }

  return KeyEventResult.ignored;
}

/// Handles ←/→ navigation across all focusable controls inside [headerNode]
/// (section tabs, WARP switch, playlist selector, action buttons, and Ajustes)
/// so directional keys never escape the top bar into the underlying VOD/EPG body.
KeyEventResult handleHeaderHorizontalKeyEvent(
  KeyEvent event, {
  required FocusNode headerNode,
  required FocusNode? primaryFocus,
}) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }

  final key = event.logicalKey;
  if (key != LogicalKeyboardKey.arrowLeft &&
      key != LogicalKeyboardKey.arrowRight) {
    return KeyEventResult.ignored;
  }

  final items = headerNode.descendants
      .where(
        (n) =>
            n.canRequestFocus &&
            !n.skipTraversal &&
            n.rect.width > 0 &&
            n.rect.height > 0,
      )
      .toList()
    ..sort((a, b) {
      final leftCmp = a.rect.left.compareTo(b.rect.left);
      if (leftCmp != 0) return leftCmp;
      return a.rect.top.compareTo(b.rect.top);
    });

  if (items.isEmpty) {
    return KeyEventResult.ignored;
  }

  final currentIndex = items.indexWhere(
    (n) => n == primaryFocus || n.hasFocus,
  );
  if (currentIndex == -1) {
    return KeyEventResult.ignored;
  }

  final targetIndex = key == LogicalKeyboardKey.arrowRight
      ? currentIndex + 1
      : currentIndex - 1;
  if (targetIndex >= 0 && targetIndex < items.length) {
    items[targetIndex].requestFocus();
  }
  return KeyEventResult.handled;
}
