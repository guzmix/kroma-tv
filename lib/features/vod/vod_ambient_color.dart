import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// Handle returned by [VodAmbientColorExtractor] that detaches any active
/// [ImageStreamListener] immediately upon [dispose].
class VodAmbientColorSubscription {
  VoidCallback? _onDispose;
  bool _disposed = false;

  VodAmbientColorSubscription._([this._onDispose]);

  static final VodAmbientColorSubscription noop =
      VodAmbientColorSubscription._().._disposed = true;

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final cb = _onDispose;
    _onDispose = null;
    cb?.call();
  }
}

/// Lightweight in-memory artwork ambient color extractor with bounded LRU cache.
///
/// Decodes the hero image at a tiny 24x24 footprint, discards near-black,
/// near-white and desaturated pixels, picks the dominant chromatic hue bucket,
/// and calibrates it into a dark WCAG-AA-safe canvas tone.
class VodAmbientColorExtractor {
  static const int maxCacheEntries = 64;
  static const int _sampleSize = 24;
  static const int _hueBuckets = 24;
  static const double _maxSafeLuminance = 0.012;

  static final LinkedHashMap<String, Color> _cache =
      LinkedHashMap<String, Color>();

  static String _cacheKey(String url, Color fallbackCanvas) =>
      '${url.trim()}|${fallbackCanvas.toARGB32()}';

  /// Returns a cached ambient color for [url] + [fallbackCanvas], updating LRU
  /// recency on hit.
  static Color? cached(String? url, Color fallbackCanvas) {
    final trimmed = url?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final key = _cacheKey(trimmed, fallbackCanvas);
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit;
    }
    return hit;
  }

  static void _putCache(String key, Color color) {
    _cache.remove(key);
    if (_cache.length >= maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = color;
  }

  @visibleForTesting
  static int get cacheLength => _cache.length;

  @visibleForTesting
  static void clearCache() => _cache.clear();

  @visibleForTesting
  static void seedCacheForTest(
    String url,
    Color fallbackCanvas,
    Color value,
  ) =>
      _putCache(_cacheKey(url, fallbackCanvas), value);

  /// Calibrates [raw] into a calm dark ambient tone blended with [canvas]
  /// (HSL saturation in `0.16..0.38`, lightness in `0.11..0.17`) while
  /// guaranteeing dark luminance safe for WCAG AA legibility with primary,
  /// secondary, and muted inks.
  static Color calibrateAmbientColor(Color raw, {required Color canvas}) {
    final hsl = HSLColor.fromColor(raw);
    final s = hsl.saturation.clamp(0.16, 0.38).toDouble();
    final l = hsl.lightness.clamp(0.11, 0.17).toDouble();
    final tinted = HSLColor.fromAHSL(1.0, hsl.hue, s, l).toColor();
    var blended = Color.lerp(canvas, tinted, 0.68) ?? canvas;
    if (blended.computeLuminance() <= _maxSafeLuminance) {
      return blended;
    }
    // High-luminance hues (e.g. yellow/lime) step gently toward canvas until
    // luminance is guaranteed WCAG AA safe against inkMuted.
    var factor = 0.56;
    while (factor >= 0.18 && blended.computeLuminance() > _maxSafeLuminance) {
      blended = Color.lerp(canvas, tinted, factor) ?? canvas;
      factor -= 0.10;
    }
    if (blended.computeLuminance() > _maxSafeLuminance) {
      final darker = HSLColor.fromAHSL(1.0, hsl.hue, s, 0.08).toColor();
      blended = Color.lerp(canvas, darker, 0.55) ?? canvas;
    }
    return blended;
  }

  /// Extracts and calibrates the dominant chromatic tone from a raw RGBA
  /// pixel buffer. Returns `null` when no chromatic pixels survive filtering.
  static Color? extractDominantColorFromRgba(
    Uint8List rgba, {
    required Color fallbackCanvas,
  }) {
    if (rgba.length < 4) return null;
    final bucketWeight = Float64List(_hueBuckets);
    final bucketR = Float64List(_hueBuckets);
    final bucketG = Float64List(_hueBuckets);
    final bucketB = Float64List(_hueBuckets);

    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final a = rgba[i + 3];
      if (a < 128) continue;
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
      if (hsl.lightness < 0.08 || hsl.lightness > 0.92) continue;
      if (hsl.saturation < 0.14) continue;

      final midToneBonus = (1.0 - (hsl.lightness - 0.5).abs() * 1.4).clamp(
        0.15,
        1.0,
      );
      final weight = hsl.saturation * midToneBonus;
      final idx = ((hsl.hue / 360.0) * _hueBuckets).floor() % _hueBuckets;
      bucketWeight[idx] += weight;
      bucketR[idx] += r * weight;
      bucketG[idx] += g * weight;
      bucketB[idx] += b * weight;
    }

    var bestIdx = -1;
    var bestWeight = 0.0;
    for (var i = 0; i < _hueBuckets; i++) {
      if (bucketWeight[i] > bestWeight) {
        bestWeight = bucketWeight[i];
        bestIdx = i;
      }
    }
    if (bestIdx < 0 || bestWeight <= 0) return null;

    final avgR = (bucketR[bestIdx] / bestWeight).round().clamp(0, 255);
    final avgG = (bucketG[bestIdx] / bestWeight).round().clamp(0, 255);
    final avgB = (bucketB[bestIdx] / bestWeight).round().clamp(0, 255);
    return calibrateAmbientColor(
      Color.fromARGB(255, avgR, avgG, avgB),
      canvas: fallbackCanvas,
    );
  }

  /// Resolves an ambient color from a hero [url] (`http(s)` or `file://`).
  ///
  /// Returns a [VodAmbientColorSubscription] whose [dispose] guarantees no
  /// leaked [ImageStreamListener]. Never throws if the image fails or network
  /// is unavailable.
  static VodAmbientColorSubscription resolveUrl(
    String? url, {
    required Color fallbackCanvas,
    required ValueChanged<Color> onResolved,
  }) {
    final trimmed = url?.trim() ?? '';
    if (trimmed.isEmpty) {
      return VodAmbientColorSubscription.noop;
    }
    final hit = cached(trimmed, fallbackCanvas);
    if (hit != null) {
      onResolved(hit);
      return VodAmbientColorSubscription.noop;
    }

    ImageProvider? baseProvider;
    if (trimmed.startsWith('file://')) {
      final file = File(trimmed.substring(7));
      if (!file.existsSync()) return VodAmbientColorSubscription.noop;
      baseProvider = FileImage(file);
    } else if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://')) {
      baseProvider = CachedNetworkImageProvider(trimmed);
    } else {
      return VodAmbientColorSubscription.noop;
    }

    return resolveProvider(
      baseProvider,
      fallbackCanvas: fallbackCanvas,
      cacheKey: _cacheKey(trimmed, fallbackCanvas),
      onResolved: onResolved,
    );
  }

  /// Resolves an ambient color from any [ImageProvider] (resized to 24x24).
  static VodAmbientColorSubscription resolveProvider(
    ImageProvider provider, {
    required Color fallbackCanvas,
    String? cacheKey,
    required ValueChanged<Color> onResolved,
  }) {
    if (cacheKey != null) {
      final hit = _cache.remove(cacheKey);
      if (hit != null) {
        _cache[cacheKey] = hit;
        onResolved(hit);
        return VodAmbientColorSubscription.noop;
      }
    }

    ImageStream? stream;
    ImageStreamListener? listener;
    var removed = false;
    var cancelled = false;

    void detach() {
      if (removed) return;
      removed = true;
      if (stream != null && listener != null) {
        stream.removeListener(listener);
      }
    }

    final subscription = VodAmbientColorSubscription._(() {
      cancelled = true;
      detach();
    });

    try {
      final resized = ResizeImage(
        provider,
        width: _sampleSize,
        height: _sampleSize,
        policy: ResizeImagePolicy.fit,
      );
      stream = resized.resolve(ImageConfiguration.empty);
      listener = ImageStreamListener(
        (ImageInfo info, bool _) {
          detach();
          if (cancelled) return;
          final cloned = info.clone();
          unawaited(() async {
            try {
              final byteData = await cloned.image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              );
              if (cancelled) return;
              final extracted = byteData == null
                  ? null
                  : extractDominantColorFromRgba(
                      byteData.buffer.asUint8List(),
                      fallbackCanvas: fallbackCanvas,
                    );
              final resolved = extracted ?? fallbackCanvas;
              if (cacheKey != null) {
                _putCache(cacheKey, resolved);
              }
              if (!cancelled) {
                onResolved(resolved);
              }
            } catch (_) {
              // Keep fallback canvas cleanly when decoding fails.
            } finally {
              cloned.dispose();
            }
          }());
        },
        onError: (_, _) {
          detach();
        },
      );
      stream.addListener(listener);
    } catch (_) {
      detach();
      return VodAmbientColorSubscription.noop;
    }

    return subscription;
  }
}
