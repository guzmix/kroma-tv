import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

KeyEventResult handleHeaderSectionTabKeyEvent(
  KeyEvent event, {
  required FocusNode? primaryFocus,
  FocusNode? homeTabNode,
  required FocusNode liveTabNode,
  required FocusNode moviesTabNode,
  required FocusNode seriesTabNode,
  FocusNode? sportsTabNode,
  List<FocusNode>? orderedTabs,
}) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }

  final key = event.logicalKey;
  if (key != LogicalKeyboardKey.arrowLeft &&
      key != LogicalKeyboardKey.arrowRight) {
    return KeyEventResult.ignored;
  }

  final tabs = orderedTabs ??
      <FocusNode>[
        ?homeTabNode,
        liveTabNode,
        moviesTabNode,
        seriesTabNode,
        ?sportsTabNode,
      ];

  final idx = tabs.indexWhere((n) => n == primaryFocus);
  if (idx == -1) return KeyEventResult.ignored;

  if (key == LogicalKeyboardKey.arrowLeft && idx > 0) {
    tabs[idx - 1].requestFocus();
    return KeyEventResult.handled;
  }
  if (key == LogicalKeyboardKey.arrowRight && idx < tabs.length - 1) {
    tabs[idx + 1].requestFocus();
    return KeyEventResult.handled;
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

  final candidates = headerNode.descendants
      .where(
        (n) =>
            n is! FocusScopeNode &&
            n.canRequestFocus &&
            !n.skipTraversal &&
            n.context != null &&
            n.rect.width > 0 &&
            n.rect.height > 0,
      )
      .toList();

  // Keep only leaf focusable controls so wrapper/container Focus nodes never
  // create duplicate or dead stops during horizontal traversal.
  final candidateSet = candidates.toSet();
  final items = candidates
      .where((n) => !n.descendants.any(candidateSet.contains))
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
    if (!headerNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    final fallback = key == LogicalKeyboardKey.arrowRight
        ? items.first
        : items.last;
    fallback.requestFocus();
    return KeyEventResult.handled;
  }

  final targetIndex = key == LogicalKeyboardKey.arrowRight
      ? currentIndex + 1
      : currentIndex - 1;
  if (targetIndex >= 0 && targetIndex < items.length) {
    items[targetIndex].requestFocus();
  }
  return KeyEventResult.handled;
}
