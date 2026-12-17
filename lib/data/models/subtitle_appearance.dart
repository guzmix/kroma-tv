import 'dart:convert';

enum SubtitleStylePreset {
  classic,
  boxed,
  cinemaYellow,
}

extension SubtitleStylePresetInfo on SubtitleStylePreset {
  String get label {
    switch (this) {
      case SubtitleStylePreset.classic:
        return 'Borde clásico';
      case SubtitleStylePreset.boxed:
        return 'Caja oscura';
      case SubtitleStylePreset.cinemaYellow:
        return 'Amarillo cine';
    }
  }
}

enum SubtitleSizePreset {
  small,
  normal,
  large,
  xlarge,
}

extension SubtitleSizePresetInfo on SubtitleSizePreset {
  String get label {
    switch (this) {
      case SubtitleSizePreset.small:
        return 'Pequeño';
      case SubtitleSizePreset.normal:
        return 'Normal';
      case SubtitleSizePreset.large:
        return 'Grande';
      case SubtitleSizePreset.xlarge:
        return 'Muy grande';
    }
  }

  /// Scale factor applied via mpv `sub-scale` (applies proportionally to both
  /// plain-text `.srt`/WebVTT and native `.ass` when `sub-ass-override=scale`).
  double get mpvScale {
    switch (this) {
      case SubtitleSizePreset.small:
        return 0.82;
      case SubtitleSizePreset.normal:
        return 1.0;
      case SubtitleSizePreset.large:
        return 1.18;
      case SubtitleSizePreset.xlarge:
        return 1.36;
    }
  }
}

enum SubtitlePositionPreset {
  low,
  raised,
  high,
}

extension SubtitlePositionPresetInfo on SubtitlePositionPreset {
  String get label {
    switch (this) {
      case SubtitlePositionPreset.low:
        return 'Baja';
      case SubtitlePositionPreset.raised:
        return 'Elevada';
      case SubtitlePositionPreset.high:
        return 'Alta';
    }
  }

  /// Vertical position percentage for mpv `sub-pos` (100 = bottom edge, lower = higher).
  int get mpvSubPos {
    switch (this) {
      case SubtitlePositionPreset.low:
        return 96;
      case SubtitlePositionPreset.raised:
        return 89;
      case SubtitlePositionPreset.high:
        return 82;
    }
  }

  /// Vertical safe margin in scaled pixels (`sub-margin-y`).
  int get mpvMarginY {
    switch (this) {
      case SubtitlePositionPreset.low:
        return 24;
      case SubtitlePositionPreset.raised:
        return 44;
      case SubtitlePositionPreset.high:
        return 60;
    }
  }
}

/// Device-local subtitle appearance configuration for libass / mpv rendering.
/// Intentionally NOT synced to cloud because optimal size/position depends on
/// each device's screen size and viewing distance (TV vs desktop monitor).
class SubtitleAppearance {
  static const String settingsStorageKey = 'subtitle_appearance_v1';
  static const String androidLibassFontAsset =
      'assets/fonts/IBMPlexSans-Regular.ttf';
  static const String androidLibassFontName = 'IBM Plex Sans';
  static const int baseFontSize = 52;

  final SubtitleStylePreset style;
  final SubtitleSizePreset size;
  final SubtitlePositionPreset position;

  const SubtitleAppearance({
    this.style = SubtitleStylePreset.classic,
    this.size = SubtitleSizePreset.normal,
    this.position = SubtitlePositionPreset.raised,
  });

  SubtitleAppearance copyWith({
    SubtitleStylePreset? style,
    SubtitleSizePreset? size,
    SubtitlePositionPreset? position,
  }) {
    return SubtitleAppearance(
      style: style ?? this.style,
      size: size ?? this.size,
      position: position ?? this.position,
    );
  }

  /// Builds the ordered map of mpv properties to apply live on `NativePlayer`.
  /// Uses `sub-ass-override=scale` (never `force` or `strip`) so inline tags
  /// like `{\an8}` / `\pos` and native `.ass` styles remain respected while
  /// plain `.srt`/WebVTT subtitles adopt the chosen style, size and position.
  Map<String, String> toMpvProperties() {
    final props = <String, String>{
      'sub-ass': 'yes',
      'sub-ass-override': 'scale',
      'sub-use-margins': 'yes',
      'sub-font-size': '$baseFontSize',
      'sub-scale': size.mpvScale.toStringAsFixed(2),
      'sub-pos': '${position.mpvSubPos}',
      'sub-margin-y': '${position.mpvMarginY}',
      'sub-bold': 'no',
    };

    switch (style) {
      case SubtitleStylePreset.classic:
        // Order matters across mpv < 0.38 and >= 0.38 (where sub-shadow-color aliases sub-back-color).
        props['sub-border-style'] = 'outline-and-shadow';
        props['sub-color'] = '#FFFFFFFF';
        props['sub-border-color'] = '#F0000000';
        props['sub-border-size'] = '2.8';
        props['sub-shadow-offset'] = '1.5';
        props['sub-back-color'] = '#00000000';
        props['sub-shadow-color'] = '#88000000';
      case SubtitleStylePreset.boxed:
        props['sub-border-style'] = 'background-box';
        props['sub-color'] = '#FFFFFFFF';
        props['sub-border-color'] = '#00000000';
        props['sub-border-size'] = '2.0';
        props['sub-shadow-offset'] = '0';
        props['sub-shadow-color'] = '#00000000';
        props['sub-back-color'] = '#B8000000';
      case SubtitleStylePreset.cinemaYellow:
        props['sub-border-style'] = 'outline-and-shadow';
        props['sub-color'] = '#FFFFE875';
        props['sub-border-color'] = '#F0000000';
        props['sub-border-size'] = '2.8';
        props['sub-shadow-offset'] = '1.5';
        props['sub-back-color'] = '#00000000';
        props['sub-shadow-color'] = '#88000000';
    }

    return props;
  }

  Map<String, Object?> toJson() => {
        'style': style.name,
        'size': size.name,
        'position': position.name,
      };

  String toJsonString() => jsonEncode(toJson());

  factory SubtitleAppearance.fromJson(Map<String, dynamic> json) {
    final styleName = json['style'] as String?;
    final sizeName = json['size'] as String?;
    final posName = json['position'] as String?;

    return SubtitleAppearance(
      style: SubtitleStylePreset.values.firstWhere(
        (e) => e.name == styleName,
        orElse: () => SubtitleStylePreset.classic,
      ),
      size: SubtitleSizePreset.values.firstWhere(
        (e) => e.name == sizeName,
        orElse: () => SubtitleSizePreset.normal,
      ),
      position: SubtitlePositionPreset.values.firstWhere(
        (e) => e.name == posName,
        orElse: () => SubtitlePositionPreset.raised,
      ),
    );
  }

  factory SubtitleAppearance.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const SubtitleAppearance();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return SubtitleAppearance.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const SubtitleAppearance();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SubtitleAppearance &&
          runtimeType == other.runtimeType &&
          style == other.style &&
          size == other.size &&
          position == other.position;

  @override
  int get hashCode => Object.hash(style, size, position);
}
