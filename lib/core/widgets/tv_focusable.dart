import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Unified Desktop (mouse hover + click) and Android TV / Fire TV (D-Pad focus + OK/Select)
/// interactive wrapper. Auto-scrolls into view when focused via keyboard or remote.
class TvFocusable extends StatefulWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool autofocus;
  final bool ensureVisibleOnFocus;
  final FocusNode? focusNode;
  final Widget Function(BuildContext context, bool isHighlighted, bool isFocused)
      builder;

  const TvFocusable({
    super.key,
    required this.builder,
    this.onTap,
    this.onLongPress,
    this.autofocus = false,
    this.ensureVisibleOnFocus = true,
    this.focusNode,
  });

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _hovered = false;
  bool _focused = false;

  static bool isSelectKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA;
  }

  void _handleFocusChange(bool focused) {
    if (_focused != focused) {
      setState(() => _focused = focused);
    }
    if (focused && widget.ensureVisibleOnFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          alignment: 0.35,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: _handleFocusChange,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && isSelectKey(event.logicalKey)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        cursor: widget.onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: widget.builder(context, _hovered || _focused, _focused),
        ),
      ),
    );
  }
}

/// Two-mode keyboard & Fire TV remote friendly text field:
/// - **Navigation mode (focused):** Arrow keys move freely to adjacent fields/buttons/tabs
///   WITHOUT getting trapped or popping up the on-screen keyboard. Press Enter/OK (or click
///   with mouse) to enter Edit mode.
/// - **Edit mode:** Full text editing/pasting. Pressing ↑/↓ exits edit mode and moves
///   immediately to the previous/next field; Escape exits edit mode without closing dialogs.
class TvTextField extends StatefulWidget {
  final TextEditingController controller;
  final String labelText;
  final String? hintText;
  final bool obscureText;
  final bool enabled;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? prefixIcon;
  final Widget? suffixIcon;

  const TvTextField({
    super.key,
    required this.controller,
    required this.labelText,
    this.hintText,
    this.obscureText = false,
    this.enabled = true,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.prefixIcon,
    this.suffixIcon,
  });

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField> {
  final FocusNode _navFocus = FocusNode(debugLabel: 'TvTextFieldNav');
  final FocusNode _inputFocus = FocusNode(debugLabel: 'TvTextFieldInput');
  bool _navFocused = false;
  bool _editing = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _inputFocus.addListener(_onInputFocusChanged);
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant TvTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    _inputFocus.removeListener(_onInputFocusChanged);
    _navFocus.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted && !_editing) {
      setState(() {});
    }
  }

  void _onInputFocusChanged() {
    if (!_inputFocus.hasFocus && _editing && mounted) {
      setState(() => _editing = false);
    }
  }

  void _enterEditing() {
    if (!widget.enabled) return;
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _inputFocus.requestFocus();
      final len = widget.controller.text.length;
      widget.controller.selection = TextSelection.collapsed(offset: len);
    });
  }

  void _exitEditing({TraversalDirection? moveDirection}) {
    if (_editing) {
      setState(() => _editing = false);
    }
    _inputFocus.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navFocus.requestFocus();
      if (moveDirection != null) {
        _moveInDirection(moveDirection);
      }
    });
  }

  bool _moveInDirection(TraversalDirection direction) {
    if (_navFocus.focusInDirection(direction)) return true;
    if (direction == TraversalDirection.down ||
        direction == TraversalDirection.right) {
      return _navFocus.nextFocus();
    }
    return _navFocus.previousFocus();
  }

  @override
  Widget build(BuildContext context) {
    final activeBorder = _editing
        ? AppColors.accentEmerald
        : (_navFocused
            ? AppColors.accentCyan
            : (_hovered ? AppColors.borderStrong : AppColors.borderSubtle));
    final borderWidth = (_editing || _navFocused) ? 1.6 : 1.0;

    return Focus(
      focusNode: _navFocus,
      autofocus: widget.autofocus,
      canRequestFocus: widget.enabled && !_editing,
      onFocusChange: (focused) {
        if (_navFocused != focused) {
          setState(() => _navFocused = focused);
        }
        if (focused) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            Scrollable.ensureVisible(
              context,
              alignment: 0.35,
              duration: const Duration(milliseconds: 130),
            );
          });
        }
      },
      onKeyEvent: (_, event) {
        if (_editing || event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (_TvFocusableState.isSelectKey(key) ||
            key == LogicalKeyboardKey.space) {
          _enterEditing();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown) {
          _moveInDirection(TraversalDirection.down);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          _moveInDirection(TraversalDirection.up);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft) {
          _moveInDirection(TraversalDirection.left);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight) {
          _moveInDirection(TraversalDirection.right);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        cursor: widget.enabled
            ? SystemMouseCursors.text
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: _editing ? null : _enterEditing,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              color: _editing
                  ? const Color(0xFF102436)
                  : (_navFocused
                      ? const Color(0xFF142B42)
                      : AppColors.bgElevated),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: activeBorder, width: borderWidth),
            ),
            child: _editing ? _buildLiveInput() : _buildNavigationPreview(),
          ),
        ),
      ),
    );
  }

  Widget _buildLiveInput() {
    return Focus(
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.escape) {
          _exitEditing();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown) {
          _exitEditing(moveDirection: TraversalDirection.down);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          _exitEditing(moveDirection: TraversalDirection.up);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        controller: widget.controller,
        focusNode: _inputFocus,
        enabled: widget.enabled,
        obscureText: widget.obscureText,
        maxLines: 1,
        textInputAction: TextInputAction.next,
        onChanged: widget.onChanged,
        onSubmitted: (val) {
          if (widget.onSubmitted != null) {
            widget.onSubmitted!(val);
            _exitEditing();
          } else {
            _exitEditing(moveDirection: TraversalDirection.down);
          }
        },
        style: const TextStyle(fontSize: 13.5, color: AppColors.textPrimary),
        decoration: InputDecoration(
          labelText: widget.labelText,
          labelStyle: const TextStyle(
            color: AppColors.accentEmerald,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
          hintText: widget.hintText,
          prefixIcon: widget.prefixIcon,
          suffixIcon: widget.suffixIcon ??
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.accentEmerald.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: AppColors.accentEmerald.withValues(alpha: 0.5),
                        ),
                      ),
                      child: const Text(
                        'ESCRIBIENDO · ↓ / Esc',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.accentEmerald,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 13,
            vertical: 11,
          ),
        ),
      ),
    );
  }

  Widget _buildNavigationPreview() {
    final raw = widget.controller.text;
    final hasValue = raw.isNotEmpty;
    final displayText = !hasValue
        ? (widget.hintText ?? 'Pulsa Enter / OK para escribir...')
        : (widget.obscureText ? '•' * raw.length : raw);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      child: Row(
        children: [
          if (widget.prefixIcon != null) ...[
            widget.prefixIcon!,
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.labelText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: _navFocused ? FontWeight.w700 : FontWeight.w600,
                    color: _navFocused
                        ? AppColors.accentCyan
                        : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2.5),
                Text(
                  displayText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: hasValue ? FontWeight.w600 : FontWeight.w400,
                    color: hasValue ? AppColors.textPrimary : AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (_navFocused) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.accentCyan.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: AppColors.accentCyan.withValues(alpha: 0.75),
                ),
              ),
              child: const Text(
                'OK / Enter para editar',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: AppColors.accentCyan,
                ),
              ),
            ),
          ],
          if (widget.suffixIcon != null) widget.suffixIcon!,
        ],
      ),
    );
  }
}
