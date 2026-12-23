import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/platform_capabilities.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/vod_item.dart';
import '../../core/utils/app_log.dart';

class CastDevice {
  final String id;
  final String name;
  final String description;
  final bool isSelected;

  const CastDevice({
    required this.id,
    required this.name,
    this.description = '',
    this.isSelected = false,
  });

  factory CastDevice.fromMap(Map<Object?, Object?> map) {
    return CastDevice(
      id: (map['id'] as String?) ?? '',
      name: (map['name'] as String?) ?? 'Dispositivo Cast',
      description: (map['description'] as String?) ?? '',
      isSelected: (map['isSelected'] as bool?) ?? false,
    );
  }
}

class CastMediaRequest {
  final String url;
  final String title;
  final String? subtitle;
  final String? imageUrl;
  final bool isLive;
  final int startPositionSec;
  final String? userAgent;
  final String? referrer;

  const CastMediaRequest({
    required this.url,
    required this.title,
    this.subtitle,
    this.imageUrl,
    required this.isLive,
    this.startPositionSec = 0,
    this.userAgent,
    this.referrer,
  });
}

class CastState {
  final bool available;
  final bool isDiscovering;
  final bool isConnecting;
  final bool isConnected;
  final String? connectedDeviceName;
  final bool isPlaying;
  final bool isBuffering;
  final int positionSec;
  final int durationSec;
  final double volume;
  final String? title;
  final String? subtitle;
  final List<CastDevice> devices;
  final bool useLocalProxy;

  const CastState({
    this.available = false,
    this.isDiscovering = false,
    this.isConnecting = false,
    this.isConnected = false,
    this.connectedDeviceName,
    this.isPlaying = false,
    this.isBuffering = false,
    this.positionSec = 0,
    this.durationSec = 0,
    this.volume = 0.7,
    this.title,
    this.subtitle,
    this.devices = const [],
    this.useLocalProxy = false,
  });

  CastState copyWith({
    bool? available,
    bool? isDiscovering,
    bool? isConnecting,
    bool? isConnected,
    String? connectedDeviceName,
    bool clearConnectedDeviceName = false,
    bool? isPlaying,
    bool? isBuffering,
    int? positionSec,
    int? durationSec,
    double? volume,
    String? title,
    bool clearTitle = false,
    String? subtitle,
    bool clearSubtitle = false,
    List<CastDevice>? devices,
    bool? useLocalProxy,
  }) {
    return CastState(
      available: available ?? this.available,
      isDiscovering: isDiscovering ?? this.isDiscovering,
      isConnecting: isConnecting ?? this.isConnecting,
      isConnected: isConnected ?? this.isConnected,
      connectedDeviceName: clearConnectedDeviceName
          ? null
          : (connectedDeviceName ?? this.connectedDeviceName),
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      positionSec: positionSec ?? this.positionSec,
      durationSec: durationSec ?? this.durationSec,
      volume: volume ?? this.volume,
      title: clearTitle ? null : (title ?? this.title),
      subtitle: clearSubtitle ? null : (subtitle ?? this.subtitle),
      devices: devices ?? this.devices,
      useLocalProxy: useLocalProxy ?? this.useLocalProxy,
    );
  }
}

final castControllerProvider =
    NotifierProvider<CastController, CastState>(CastController.new);

class CastController extends Notifier<CastState> {
  static const MethodChannel _channel =
      MethodChannel('com.kromatv.kroma_tv/cast');

  CastMediaRequest? _pendingMedia;
  bool _channelInitialized = false;

  /// Adapts IPTV live stream URLs for Chromecast Default Media Receiver:
  /// Xtream `.ts` URLs are converted to `.m3u8` (HLS) because Chromecast
  /// natively supports HLS but rejects raw MPEG-TS streams.
  static String resolveCastUrl(String rawUrl, {required bool isLive}) {
    final trimmed = rawUrl.trim();
    if (!isLive) return trimmed;
    final lower = trimmed.toLowerCase();
    if (lower.endsWith('.m3u8')) return trimmed;
    if (lower.endsWith('.ts')) {
      return '${trimmed.substring(0, trimmed.length - 3)}.m3u8';
    }
    // Common Xtream pattern without extension: http://host:port/user/pass/12345
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.pathSegments.length == 3 &&
        int.tryParse(uri.pathSegments[2]) != null) {
      return uri.replace(
        pathSegments: ['live', uri.pathSegments[0], uri.pathSegments[1], '${uri.pathSegments[2]}.m3u8'],
      ).toString();
    }
    return trimmed;
  }

  @override
  CastState build() {
    if (PlatformCapabilities.isAndroid && !_channelInitialized) {
      _channelInitialized = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onCastStateChanged' && call.arguments is Map) {
          _applyNativeState(call.arguments as Map<Object?, Object?>);
        }
      });
      unawaited(refreshState());
    }
    return const CastState();
  }

  void _applyNativeState(Map<Object?, Object?> map) {
    final wasConnected = state.isConnected;
    final rawDevices = (map['devices'] as List?) ?? const [];
    final devices = rawDevices
        .whereType<Map<Object?, Object?>>()
        .map(CastDevice.fromMap)
        .toList();

    final isConnected = (map['isConnected'] as bool?) ?? false;
    state = state.copyWith(
      available: (map['available'] as bool?) ?? false,
      isDiscovering: (map['isDiscovering'] as bool?) ?? false,
      isConnecting: (map['isConnecting'] as bool?) ?? false,
      isConnected: isConnected,
      connectedDeviceName: map['connectedDeviceName'] as String?,
      clearConnectedDeviceName: map['connectedDeviceName'] == null,
      isPlaying: (map['isPlaying'] as bool?) ?? false,
      isBuffering: (map['isBuffering'] as bool?) ?? false,
      positionSec: (map['positionSec'] as int?) ?? 0,
      durationSec: (map['durationSec'] as int?) ?? 0,
      volume: ((map['volume'] as num?) ?? 0.7).toDouble(),
      title: map['title'] as String?,
      clearTitle: map['title'] == null,
      subtitle: map['subtitle'] as String?,
      clearSubtitle: map['subtitle'] == null,
      devices: devices,
    );

    // If a session just connected and we have pending media, send it immediately!
    if (!wasConnected && isConnected && _pendingMedia != null) {
      final pending = _pendingMedia!;
      _pendingMedia = null;
      unawaited(loadMedia(pending));
    }
  }

  Future<void> refreshState() async {
    if (!PlatformCapabilities.isAndroid) return;
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('getState');
      if (res != null) _applyNativeState(res);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  Future<void> startDiscovery() async {
    if (!PlatformCapabilities.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('startDiscovery');
      await refreshState();
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  Future<void> stopDiscovery() async {
    if (!PlatformCapabilities.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stopDiscovery');
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  void setUseLocalProxy(bool enabled) {
    state = state.copyWith(useLocalProxy: enabled);
  }

  Future<void> connectToDevice(
    String deviceId, {
    CastMediaRequest? autoCastMedia,
  }) async {
    if (!PlatformCapabilities.isAndroid) return;
    _pendingMedia = autoCastMedia;
    try {
      await _channel.invokeMethod<bool>('connect', {'id': deviceId});
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  Future<void> disconnect() async {
    _pendingMedia = null;
    if (!PlatformCapabilities.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('disconnect');
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  Future<bool> loadMedia(CastMediaRequest req) async {
    if (!PlatformCapabilities.isAndroid) return false;
    final resolvedUrl = resolveCastUrl(req.url, isLive: req.isLive);
    try {
      final ok = await _channel.invokeMethod<bool>('loadMedia', {
        'url': resolvedUrl,
        'title': req.title,
        'subtitle': req.subtitle,
        'imageUrl': req.imageUrl,
        'isLive': req.isLive,
        'startPositionSec': req.startPositionSec,
        'userAgent': (req.userAgent != null && req.userAgent!.isNotEmpty)
            ? req.userAgent
            : AppConstants.defaultUserAgent,
        'referrer': req.referrer,
        'useLocalProxy': state.useLocalProxy,
      });
      return ok ?? false;
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
      return false;
    }
  }

  Future<void> playOrPause() async {
    if (!PlatformCapabilities.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('playOrPause');
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  Future<void> seekTo(int positionSec) async {
    if (!PlatformCapabilities.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('seekTo', {'positionSec': positionSec});
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  Future<void> setVolume(double volume) async {
    if (!PlatformCapabilities.isAndroid) return;
    state = state.copyWith(volume: volume.clamp(0.0, 1.0));
    try {
      await _channel.invokeMethod<bool>('setVolume', {
        'volume': volume.clamp(0.0, 1.0),
      });
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/cast_service.dart: swallowed error', e, st);
    }
  }

  static CastMediaRequest fromChannel(Channel channel, {EpgProgram? program}) {
    return CastMediaRequest(
      url: channel.streamUrl,
      title: channel.name,
      subtitle: program?.title ?? channel.groupName,
      imageUrl: channel.logoUrl,
      isLive: true,
      userAgent: channel.userAgent,
      referrer: channel.referrer,
    );
  }

  static CastMediaRequest fromVod(VodItem item, {Duration? position}) {
    final title = item.contentType == MediaContentType.series
        ? '${item.seriesName ?? item.cleanTitle} · ${item.episodeCode}'
        : item.cleanTitle;
    return CastMediaRequest(
      url: item.streamUrl,
      title: title,
      subtitle: item.contentType == MediaContentType.series
          ? item.cleanTitle
          : item.genres,
      imageUrl: item.posterUrl ?? item.backdropUrl,
      isLive: false,
      startPositionSec: (position?.inSeconds ?? item.resumePositionSec).clamp(0, 86400),
      userAgent: item.userAgent,
      referrer: item.referrer,
    );
  }
}
