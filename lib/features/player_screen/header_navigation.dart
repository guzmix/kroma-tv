import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

KeyEventResult handleHeaderSectionTabKeyEvent(
  KeyEvent event, {
  required FocusNode? primaryFocus,
  required FocusNode liveTabNode,
  required FocusNode moviesTabNode,
  required FocusNode seriesTabNode,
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
  }

  return KeyEventResult.ignored;
}
