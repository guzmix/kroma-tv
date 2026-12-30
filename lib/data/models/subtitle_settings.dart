import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/utils/app_log.dart';

/// Subtitle text size presets built on top of `media_kit_video`'s default
/// `SubtitleViewConfiguration` (`fontSize: 32.0`, responsive `textScaler: null`).
enum SubtitleSize {
  small('small', 'Pequeño', 26.0),
  normal('normal', 'Normal', 32.0),
  large('large', 'Grande', 40.0),
  xlarge('xlarge', 'Muy grande', 48.0);

  final String key;
  final String label;
  final double fontSize;

  const SubtitleSize(this.key, this.label, this.fontSize);

  static SubtitleSize fromKey(String? raw) {
    if (raw == null || raw.isEmpty) return SubtitleSize.normal;
    for (final value in SubtitleSize.values) {
      if (value.key == raw) return value;
    }
    return SubtitleSize.normal;
  }
}

/// Subtitle vertical position presets controlled via bottom padding on
/// `media_kit_video`'s native Flutter `SubtitleView`.
///
/// `low` matches `media_kit_video`'s original `24.0` bottom padding;
/// `standard` (default) raises subtitles slightly above the bottom edge.
enum SubtitlePosition {
  low('low', 'Baja', 24.0),
  standard('standard', 'Estándar', 48.0),
  high('high', 'Alta', 76.0),
  veryHigh('very_high', 'Muy alta', 108.0);

  final String key;
  final String label;
  final double bottomPadding;

  const SubtitlePosition(this.key, this.label, this.bottomPadding);

  static SubtitlePosition fromKey(String? raw) {
    if (raw == null || raw.isEmpty) return SubtitlePosition.standard;
    for (final value in SubtitlePosition.values) {
      if (value.key == raw) return value;
    }
    return SubtitlePosition.standard;
  }
}

/// Device-local subtitle size & position settings for `media_kit_video`'s
/// native Flutter `SubtitleView` (never synced to cloud).
///
/// Clones 1:1 the default `SubtitleViewConfiguration` visual styling
/// (`height: 1.4`, `letterSpacing: 0.0`, `wordSpacing: 0.0`,
/// `color: 0xffffffff`, `fontWeight: normal`, `backgroundColor: 0xaa000000`,
/// `textAlign: center`, horizontal padding `16.0`, `textScaler: null`).
class SubtitleSettings {
  static const String settingsStorageKey = 'subtitle_settings_v1';

  // Exact defaults from media_kit_video 2.0.1 SubtitleViewConfiguration.
  static const double mediaKitDefaultHeight = 1.4;
  static const double mediaKitDefaultFontSize = 32.0;
  static const double mediaKitDefaultLetterSpacing = 0.0;
  static const double mediaKitDefaultWordSpacing = 0.0;
  static const Color mediaKitDefaultColor = Color(0xffffffff);
  static const FontWeight mediaKitDefaultFontWeight = FontWeight.normal;
  static const Color mediaKitDefaultBackgroundColor = Color(0xaa000000);
  static const TextAlign mediaKitDefaultTextAlign = TextAlign.center;
  static const double mediaKitDefaultHorizontalPadding = 16.0;
  static const double mediaKitDefaultBottomPadding = 24.0;
  static const double desktopOsdBottomClearance = 172.0;
  static const double mobileOsdBottomClearance = 132.0;

  final SubtitleSize size;
  final SubtitlePosition position;

  const SubtitleSettings({
    this.size = SubtitleSize.normal,
    this.position = SubtitlePosition.standard,
  });

  EdgeInsets get padding => EdgeInsets.fromLTRB(
        mediaKitDefaultHorizontalPadding,
        0.0,
        mediaKitDefaultHorizontalPadding,
        position.bottomPadding,
      );

  /// Computes the active subtitle viewport padding. When playing VOD with the
  /// bottom OSD controls visible, lifts the bottom margin above
  /// [osdBottomClearance] so subtitles never hide behind the player bar.
  EdgeInsets effectivePadding({
    required bool isVod,
    required bool osdVisible,
    double osdBottomClearance = desktopOsdBottomClearance,
  }) {
    if (!isVod || !osdVisible) return padding;
    final bottom = padding.bottom >= osdBottomClearance
        ? padding.bottom
        : osdBottomClearance;
    return EdgeInsets.fromLTRB(
      padding.left,
      padding.top,
      padding.right,
      bottom,
    );
  }

  TextStyle get textStyle => TextStyle(
        height: mediaKitDefaultHeight,
        fontSize: size.fontSize,
        letterSpacing: mediaKitDefaultLetterSpacing,
        wordSpacing: mediaKitDefaultWordSpacing,
        color: mediaKitDefaultColor,
        fontWeight: mediaKitDefaultFontWeight,
        backgroundColor: mediaKitDefaultBackgroundColor,
      );

  SubtitleViewConfiguration toSubtitleViewConfiguration({
    bool isVod = false,
    bool osdVisible = false,
    double osdBottomClearance = desktopOsdBottomClearance,
  }) {
    return SubtitleViewConfiguration(
      visible: true,
      style: textStyle,
      textAlign: mediaKitDefaultTextAlign,
      padding: effectivePadding(
        isVod: isVod,
        osdVisible: osdVisible,
        osdBottomClearance: osdBottomClearance,
      ),
    );
  }

  SubtitleSettings copyWith({
    SubtitleSize? size,
    SubtitlePosition? position,
  }) {
    return SubtitleSettings(
      size: size ?? this.size,
      position: position ?? this.position,
    );
  }

  Map<String, dynamic> toJson() => {
        'size': size.key,
        'position': position.key,
      };

  String toJsonString() => jsonEncode(toJson());

  factory SubtitleSettings.fromJson(Map<String, dynamic> json) {
    return SubtitleSettings(
      size: SubtitleSize.fromKey(json['size'] as String?),
      position: SubtitlePosition.fromKey(json['position'] as String?),
    );
  }

  factory SubtitleSettings.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const SubtitleSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return SubtitleSettings.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/models/subtitle_settings.dart: swallowed error', e, st);
    }
    return const SubtitleSettings();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SubtitleSettings &&
          size == other.size &&
          position == other.position;

  @override
  int get hashCode => Object.hash(size, position);
}
