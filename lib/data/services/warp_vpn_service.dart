import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/utils/app_log.dart';

enum WarpVpnState {
  disconnected,
  connecting,
  connected,
  unavailable,
}

class WarpVpnSnapshot {
  final WarpVpnState state;
  final String mode;
  final String detail;
  final String? endpoint;
  final bool autoConnectOnLaunch;
  final bool splitTunnelAppOnly;
  final bool hasCustomConfig;
  final String? lastError;

  const WarpVpnSnapshot({
    this.state = WarpVpnState.disconnected,
    this.mode = 'none',
    this.detail = 'Desconectada',
    this.endpoint,
    this.autoConnectOnLaunch = false,
    this.splitTunnelAppOnly = true,
    this.hasCustomConfig = false,
    this.lastError,
  });

  bool get isConnected => state == WarpVpnState.connected;
  bool get isConnecting => state == WarpVpnState.connecting;
  bool get isUnavailable => state == WarpVpnState.unavailable;

  WarpVpnSnapshot copyWith({
    WarpVpnState? state,
    String? mode,
    String? detail,
    String? endpoint,
    bool clearEndpoint = false,
    bool? autoConnectOnLaunch,
    bool? splitTunnelAppOnly,
    bool? hasCustomConfig,
    String? lastError,
    bool clearError = false,
  }) {
    return WarpVpnSnapshot(
      state: state ?? this.state,
      mode: mode ?? this.mode,
      detail: detail ?? this.detail,
      endpoint: clearEndpoint ? null : (endpoint ?? this.endpoint),
      autoConnectOnLaunch: autoConnectOnLaunch ?? this.autoConnectOnLaunch,
      splitTunnelAppOnly: splitTunnelAppOnly ?? this.splitTunnelAppOnly,
      hasCustomConfig: hasCustomConfig ?? this.hasCustomConfig,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Cross-platform Cloudflare WARP / WireGuard VPN service:
/// - **Android TV / Fire TV**: drives KromaTV's embedded WireGuard `GoBackend`
///   via `com.kromatv.kroma_tv/vpn` (auto-registers free Cloudflare WARP profile,
///   supports per-app split tunneling and optional custom WireGuard `.conf`).
/// - **Windows**: drives the official Cloudflare WARP service via `warp-cli.exe`
///   for instant 1-click connect/disconnect without UAC prompts.
class WarpVpnService {
  WarpVpnService._();
  static final WarpVpnService instance = WarpVpnService._();

  static const MethodChannel _channel = MethodChannel('com.kromatv.kroma_tv/vpn');
  static const String warpDownloadUrl = 'https://one.one.one.one/';

  static const String _prefAutoConnect = 'kroma_vpn_auto_connect_v1';
  static const String _prefSplitAppOnly = 'kroma_vpn_split_app_only_v1';
  static const String _prefCustomWgConf = 'kroma_vpn_custom_wg_conf_v1';

  String? _cachedWarpCliPath;

  /// Parses `warp-cli status` stdout across old & 2025/2026 Cloudflare One versions.
  static ({WarpVpnState state, bool needsRegistration, String detail})
      parseWarpCliStatus(String rawOutput) {
    final normalized = rawOutput.trim();
    final lower = normalized.toLowerCase();

    if (lower.contains('registration missing') ||
        lower.contains('no registration') ||
        lower.contains('not registered')) {
      return (
        state: WarpVpnState.disconnected,
        needsRegistration: true,
        detail: 'Cloudflare WARP listo para registrar',
      );
    }
    if (lower.contains('connecting')) {
      return (
        state: WarpVpnState.connecting,
        needsRegistration: false,
        detail: 'Conectando Cloudflare WARP...',
      );
    }
    if (RegExp(r'\bconnected\b').hasMatch(lower) &&
        !lower.contains('disconnected')) {
      return (
        state: WarpVpnState.connected,
        needsRegistration: false,
        detail: 'Cloudflare WARP conectado (Windows)',
      );
    }
    if (lower.contains('disconnected')) {
      return (
        state: WarpVpnState.disconnected,
        needsRegistration: false,
        detail: 'Cloudflare WARP desconectado',
      );
    }
    if (lower.contains('unable to connect') ||
        lower.contains('daemon') && lower.contains('not running')) {
      return (
        state: WarpVpnState.unavailable,
        needsRegistration: false,
        detail: 'El servicio Cloudflare WARP no está activo',
      );
    }
    return (
      state: WarpVpnState.disconnected,
      needsRegistration: false,
      detail: normalized.isEmpty ? 'Desconectada' : normalized.split('\n').first,
    );
  }

  /// Basic validation for user-supplied WireGuard `.conf` profiles.
  static bool isValidWireGuardConfig(String raw) {
    final lower = raw.toLowerCase();
    return lower.contains('[interface]') &&
        lower.contains('privatekey') &&
        lower.contains('[peer]') &&
        lower.contains('publickey') &&
        lower.contains('endpoint');
  }

  Future<({bool autoConnect, bool splitAppOnly, String? customConfig})>
      loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      autoConnect: prefs.getBool(_prefAutoConnect) ?? false,
      splitAppOnly: prefs.getBool(_prefSplitAppOnly) ?? true,
      customConfig: prefs.getString(_prefCustomWgConf),
    );
  }

  Future<void> saveAutoConnect(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefAutoConnect, value);
  }

  Future<void> saveSplitAppOnly(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSplitAppOnly, value);
  }

  Future<void> saveCustomConfig(String? config) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = config?.trim() ?? '';
    if (trimmed.isEmpty) {
      await prefs.remove(_prefCustomWgConf);
    } else {
      await prefs.setString(_prefCustomWgConf, trimmed);
    }
  }

  Future<String?> _findWindowsWarpCli() async {
    if (!Platform.isWindows) return null;
    if (_cachedWarpCliPath != null && await File(_cachedWarpCliPath!).exists()) {
      return _cachedWarpCliPath;
    }

    const candidates = [
      r'C:\Program Files\Cloudflare\Cloudflare WARP\warp-cli.exe',
      r'C:\Program Files (x86)\Cloudflare\Cloudflare WARP\warp-cli.exe',
    ];
    for (final path in candidates) {
      if (await File(path).exists()) {
        _cachedWarpCliPath = path;
        return path;
      }
    }

    try {
      final probe = await Process.run('where', ['warp-cli.exe']).timeout(
        const Duration(seconds: 3),
      );
      if (probe.exitCode == 0) {
        final first = probe.stdout.toString().trim().split(RegExp(r'\r?\n')).first.trim();
        if (first.isNotEmpty) {
          _cachedWarpCliPath = first;
          return first;
        }
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/warp_vpn_service.dart: swallowed error', e, st);
    }
    return null;
  }

  Future<WarpVpnSnapshot> getStatus({
    required bool autoConnect,
    required bool splitAppOnly,
    String? customConfig,
  }) async {
    final hasCustom = customConfig != null && customConfig.trim().isNotEmpty;

    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>('getStatus');
        return _fromAndroidMap(
          raw,
          autoConnect: autoConnect,
          splitAppOnly: splitAppOnly,
          hasCustomConfig: hasCustom,
        );
      } catch (e) {
        return WarpVpnSnapshot(
          state: WarpVpnState.disconnected,
          detail: 'VPN lista',
          autoConnectOnLaunch: autoConnect,
          splitTunnelAppOnly: splitAppOnly,
          hasCustomConfig: hasCustom,
          lastError: '$e',
        );
      }
    }

    if (Platform.isWindows) {
      final cli = await _findWindowsWarpCli();
      if (cli == null) {
        return WarpVpnSnapshot(
          state: WarpVpnState.unavailable,
          mode: 'windows_warp_missing',
          detail: 'Instala Cloudflare WARP (gratis) para activar el switch en Windows',
          autoConnectOnLaunch: autoConnect,
          splitTunnelAppOnly: false,
          hasCustomConfig: false,
        );
      }
      try {
        final res = await Process.run(cli, ['status']).timeout(
          const Duration(seconds: 5),
        );
        final out = '${res.stdout}\n${res.stderr}';
        final parsed = parseWarpCliStatus(out);
        return WarpVpnSnapshot(
          state: parsed.state,
          mode: parsed.state == WarpVpnState.connected ? 'windows_warp' : 'none',
          detail: parsed.detail,
          endpoint: parsed.state == WarpVpnState.connected ? 'Cloudflare WARP' : null,
          autoConnectOnLaunch: autoConnect,
          splitTunnelAppOnly: false,
          hasCustomConfig: false,
        );
      } catch (e) {
        return WarpVpnSnapshot(
          state: WarpVpnState.unavailable,
          mode: 'windows_warp_error',
          detail: 'No se pudo consultar Cloudflare WARP',
          autoConnectOnLaunch: autoConnect,
          splitTunnelAppOnly: false,
          lastError: '$e',
        );
      }
    }

    return WarpVpnSnapshot(
      state: WarpVpnState.unavailable,
      mode: 'unsupported',
      detail: 'Control VPN disponible en Fire TV / Android TV y Windows',
      autoConnectOnLaunch: autoConnect,
      splitTunnelAppOnly: splitAppOnly,
      hasCustomConfig: hasCustom,
    );
  }

  Future<WarpVpnSnapshot> connect({
    required bool autoConnect,
    required bool splitAppOnly,
    String? customConfig,
  }) async {
    final hasCustom = customConfig != null && customConfig.trim().isNotEmpty;

    if (Platform.isAndroid) {
      final raw = await _channel.invokeMapMethod<String, dynamic>('connect', {
        'splitTunnelAppOnly': splitAppOnly,
        'customConfig': hasCustom ? customConfig : null,
      });
      return _fromAndroidMap(
        raw,
        autoConnect: autoConnect,
        splitAppOnly: splitAppOnly,
        hasCustomConfig: hasCustom,
      );
    }

    if (Platform.isWindows) {
      final cli = await _findWindowsWarpCli();
      if (cli == null) {
        return WarpVpnSnapshot(
          state: WarpVpnState.unavailable,
          mode: 'windows_warp_missing',
          detail: 'Instala Cloudflare WARP (gratis) para usar el switch en Windows',
          autoConnectOnLaunch: autoConnect,
          splitTunnelAppOnly: false,
        );
      }

      // Auto-register free WARP device if user installed WARP but never clicked Get Started
      final pre = await Process.run(cli, ['status']).timeout(const Duration(seconds: 5));
      final preParsed = parseWarpCliStatus('${pre.stdout}\n${pre.stderr}');
      if (preParsed.needsRegistration) {
        await Process.run(cli, ['registration', 'new']).timeout(
          const Duration(seconds: 12),
        );
      }

      final res = await Process.run(cli, ['connect']).timeout(
        const Duration(seconds: 10),
      );
      if (res.exitCode != 0) {
        final err = '${res.stderr}\n${res.stdout}'.trim();
        throw StateError(err.isEmpty ? 'warp-cli connect falló' : err);
      }

      // Poll up to ~6 seconds until WARP reports Connected
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final st = await getStatus(
          autoConnect: autoConnect,
          splitAppOnly: false,
        );
        if (st.state == WarpVpnState.connected) return st;
      }
      return getStatus(autoConnect: autoConnect, splitAppOnly: false);
    }

    return getStatus(
      autoConnect: autoConnect,
      splitAppOnly: splitAppOnly,
      customConfig: customConfig,
    );
  }

  Future<WarpVpnSnapshot> disconnect({
    required bool autoConnect,
    required bool splitAppOnly,
    String? customConfig,
  }) async {
    final hasCustom = customConfig != null && customConfig.trim().isNotEmpty;

    if (Platform.isAndroid) {
      final raw = await _channel.invokeMapMethod<String, dynamic>('disconnect');
      return _fromAndroidMap(
        raw,
        autoConnect: autoConnect,
        splitAppOnly: splitAppOnly,
        hasCustomConfig: hasCustom,
      );
    }

    if (Platform.isWindows) {
      final cli = await _findWindowsWarpCli();
      if (cli != null) {
        await Process.run(cli, ['disconnect']).timeout(
          const Duration(seconds: 8),
        );
      }
      return getStatus(autoConnect: autoConnect, splitAppOnly: false);
    }

    return getStatus(
      autoConnect: autoConnect,
      splitAppOnly: splitAppOnly,
      customConfig: customConfig,
    );
  }

  Future<void> resetAndroidRegistration() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<bool>('resetRegistration');
  }

  Future<bool> openExternalWarpOrDownload() async {
    if (Platform.isAndroid) {
      try {
        final ok = await _channel.invokeMethod<bool>('openExternalWarpOrSettings');
        return ok ?? false;
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/warp_vpn_service.dart: swallowed error', e, st);
        return false;
      }
    }
    if (Platform.isWindows) {
      try {
        await Process.start(
          'cmd',
          ['/c', 'start', '', warpDownloadUrl],
          mode: ProcessStartMode.detached,
        );
        return true;
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/warp_vpn_service.dart: swallowed error', e, st);
        return false;
      }
    }
    return false;
  }

  WarpVpnSnapshot _fromAndroidMap(
    Map<String, dynamic>? raw, {
    required bool autoConnect,
    required bool splitAppOnly,
    required bool hasCustomConfig,
  }) {
    final s = (raw?['state'] as String?) ?? 'disconnected';
    final state = switch (s) {
      'connected' => WarpVpnState.connected,
      'connecting' => WarpVpnState.connecting,
      _ => WarpVpnState.disconnected,
    };
    return WarpVpnSnapshot(
      state: state,
      mode: (raw?['mode'] as String?) ?? 'none',
      detail: (raw?['detail'] as String?) ?? 'Desconectada',
      endpoint: raw?['endpoint'] as String?,
      autoConnectOnLaunch: autoConnect,
      splitTunnelAppOnly: splitAppOnly,
      hasCustomConfig: hasCustomConfig,
    );
  }
}

class WarpVpnController extends Notifier<WarpVpnSnapshot> {
  String? _customConfig;
  bool _initialized = false;

  String? get customConfig => _customConfig;

  @override
  WarpVpnSnapshot build() {
    if (!_initialized) {
      _initialized = true;
      Future.microtask(_init);
    }
    return const WarpVpnSnapshot();
  }

  Future<void> _init() async {
    final prefs = await WarpVpnService.instance.loadPreferences();
    _customConfig = prefs.customConfig;
    final current = await WarpVpnService.instance.getStatus(
      autoConnect: prefs.autoConnect,
      splitAppOnly: prefs.splitAppOnly,
      customConfig: _customConfig,
    );
    state = current;

    if (prefs.autoConnect && current.state == WarpVpnState.disconnected) {
      await connect();
    }
  }

  Future<void> refresh() async {
    final current = await WarpVpnService.instance.getStatus(
      autoConnect: state.autoConnectOnLaunch,
      splitAppOnly: state.splitTunnelAppOnly,
      customConfig: _customConfig,
    );
    state = current;
  }

  /// Toggles VPN on/off. Returns `true` if the action ran, or `false` if the UI
  /// should open the VPN setup dialog (e.g. Cloudflare WARP not installed on Windows).
  Future<bool> toggle() async {
    if (state.isConnecting) return true;
    if (state.isUnavailable) {
      await refresh();
      if (state.isUnavailable) return false;
    }
    if (state.isConnected) {
      if (state.mode == 'external_vpn') {
        return false;
      }
      await disconnect();
      return true;
    }
    await connect();
    return true;
  }

  Future<void> connect() async {
    if (state.isConnecting) return;
    state = state.copyWith(
      state: WarpVpnState.connecting,
      detail: 'Conectando Cloudflare WARP...',
      clearError: true,
    );
    try {
      final next = await WarpVpnService.instance.connect(
        autoConnect: state.autoConnectOnLaunch,
        splitAppOnly: state.splitTunnelAppOnly,
        customConfig: _customConfig,
      );
      state = next;
    } on PlatformException catch (e) {
      state = state.copyWith(
        state: WarpVpnState.disconnected,
        detail: e.code == 'VPN_PERMISSION_DENIED'
            ? 'Permiso VPN cancelado'
            : 'Error al conectar VPN',
        lastError: e.message ?? e.code,
      );
    } catch (e) {
      state = state.copyWith(
        state: WarpVpnState.disconnected,
        detail: 'Error al conectar VPN',
        lastError: '$e',
      );
    }
  }

  Future<void> disconnect() async {
    state = state.copyWith(clearError: true);
    try {
      final next = await WarpVpnService.instance.disconnect(
        autoConnect: state.autoConnectOnLaunch,
        splitAppOnly: state.splitTunnelAppOnly,
        customConfig: _customConfig,
      );
      state = next;
    } catch (e) {
      state = state.copyWith(lastError: '$e');
    }
  }

  Future<void> setAutoConnectOnLaunch(bool enabled) async {
    await WarpVpnService.instance.saveAutoConnect(enabled);
    state = state.copyWith(autoConnectOnLaunch: enabled);
  }

  Future<void> setSplitTunnelAppOnly(bool appOnly) async {
    await WarpVpnService.instance.saveSplitAppOnly(appOnly);
    final wasOwnConnected = state.isConnected && state.mode != 'external_vpn';
    state = state.copyWith(splitTunnelAppOnly: appOnly);
    if (wasOwnConnected) {
      await disconnect();
      await connect();
    }
  }

  Future<String?> saveCustomConfig(String? raw) async {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isNotEmpty && !WarpVpnService.isValidWireGuardConfig(trimmed)) {
      return 'El perfil debe incluir [Interface] (PrivateKey) y [Peer] (PublicKey, Endpoint).';
    }
    _customConfig = trimmed.isEmpty ? null : trimmed;
    await WarpVpnService.instance.saveCustomConfig(_customConfig);
    state = state.copyWith(
      hasCustomConfig: _customConfig != null,
      clearError: true,
    );
    return null;
  }

  Future<void> resetWarpRegistration() async {
    if (state.isConnected && state.mode == 'builtin_warp') {
      await disconnect();
    }
    await WarpVpnService.instance.resetAndroidRegistration();
    state = state.copyWith(
      clearEndpoint: true,
      detail: 'Registro WARP reiniciado (se creará uno nuevo al conectar)',
      clearError: true,
    );
  }

  Future<bool> openExternalWarpOrDownload() =>
      WarpVpnService.instance.openExternalWarpOrDownload();
}

final warpVpnProvider = NotifierProvider<WarpVpnController, WarpVpnSnapshot>(
  WarpVpnController.new,
);
