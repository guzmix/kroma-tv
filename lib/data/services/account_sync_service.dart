import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/supabase_config.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/platform_capabilities.dart';
import '../../player/iptv_player_controller.dart';
import '../db/app_database.dart';
import '../models/cloud_sync_payload.dart';
import '../models/playlist_source.dart';
import '../repositories/iptv_repository.dart';

class AccountSession {
  final String userId;
  final String email;
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAtUtc;

  const AccountSession({
    required this.userId,
    required this.email,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAtUtc,
  });

  bool get isExpiringSoon =>
      DateTime.now().toUtc().isAfter(
            expiresAtUtc.subtract(const Duration(minutes: 2)),
          );

  Map<String, Object?> toJson() => {
        'user_id': userId,
        'email': email,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at_utc': expiresAtUtc.toIso8601String(),
      };

  factory AccountSession.fromJson(Map<String, dynamic> json) {
    return AccountSession(
      userId: (json['user_id'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      accessToken: (json['access_token'] as String?) ?? '',
      refreshToken: (json['refresh_token'] as String?) ?? '',
      expiresAtUtc: DateTime.tryParse((json['expires_at_utc'] as String?) ?? '')
              ?.toUtc() ??
          DateTime.now().toUtc(),
    );
  }
}

class AccountSyncException implements Exception {
  final String message;
  const AccountSyncException(this.message);

  @override
  String toString() => message;
}

/// Thrown when the persisted Supabase session no longer maps to a valid auth
/// user (expired/invalid token, deleted user or orphan FK in user_account_state).
class AccountSessionExpiredException extends AccountSyncException {
  static const String defaultMessage =
      'Tu sesión ha caducado. Vuelve a entrar con tu correo y el código de verificación.';

  const AccountSessionExpiredException([super.message = defaultMessage]);
}

class CloudSyncResult {
  final int importedPlaylists;
  final int totalCloudPlaylists;
  final DateTime syncedAt;
  final bool appliedRemote;
  final bool replacedLocalFromCloud;

  const CloudSyncResult({
    required this.importedPlaylists,
    required this.totalCloudPlaylists,
    required this.syncedAt,
    this.appliedRemote = false,
    this.replacedLocalFromCloud = false,
  });
}

/// Pure-HTTP Supabase Auth (Email OTP) + PostgREST client.
/// Uses `package:http` directly so Windows and Android TV builds need zero
/// extra native plugins.
class SupabaseAccountClient {
  final http.Client _http;

  SupabaseAccountClient({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  Map<String, String> _headers(
    SupabaseConfig config, {
    String? bearerToken,
    Map<String, String>? extra,
  }) {
    return {
      'apikey': config.anonKey.trim(),
      'Content-Type': 'application/json',
      if (bearerToken != null && bearerToken.isNotEmpty)
        'Authorization': 'Bearer $bearerToken',
      ...?extra,
    };
  }

  bool _looksLikeOrphanSessionError(
    String raw, {
    String code = '',
    String details = '',
  }) {
    final cleanCode = code.trim().toUpperCase();
    final combined = '$code $raw $details'.toLowerCase();
    if (cleanCode == '23503') return true;
    if (combined.contains('user_account_state_user_id_fkey')) return true;
    if (combined.contains('foreign key constraint') &&
        (combined.contains('user_account_state') ||
            combined.contains('auth.users'))) {
      return true;
    }
    return false;
  }

  bool _looksLikeExpiredTokenError(String raw, {String code = ''}) {
    final cleanCode = code.trim().toUpperCase();
    final lower = raw.toLowerCase();
    if (cleanCode == 'PGRST301' ||
        cleanCode == 'PGRST302' ||
        cleanCode == 'PGRST303') {
      return true;
    }
    return lower.contains('jwt expired') ||
        lower.contains('invalid jwt') ||
        lower.contains('user from sub claim in jwt does not exist') ||
        lower.contains('invalid refresh token');
  }

  String _extractErrorMessage(http.Response resp, String fallback) {
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) {
        final code = (decoded['code'] ?? '').toString();
        final details = (decoded['details'] ?? '').toString();
        final hint = (decoded['hint'] ?? '').toString();
        if (_looksLikeOrphanSessionError(
          '',
          code: code,
          details: '$details $hint',
        )) {
          return AccountSessionExpiredException.defaultMessage;
        }
        final msg = (decoded['msg'] ??
                decoded['error_description'] ??
                decoded['message'] ??
                decoded['error'])
            ?.toString();
        if (msg != null && msg.trim().isNotEmpty) {
          return _localizeSupabaseError(
            msg.trim(),
            code: code,
            details: '$details $hint',
          );
        }
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
    }
    return '$fallback (HTTP ${resp.statusCode})';
  }

  String _localizeSupabaseError(
    String raw, {
    String code = '',
    String details = '',
  }) {
    if (_looksLikeOrphanSessionError(raw, code: code, details: details)) {
      return AccountSessionExpiredException.defaultMessage;
    }
    if (_looksLikeExpiredTokenError('$raw $details', code: code)) {
      return AccountSessionExpiredException.defaultMessage;
    }
    final lower = raw.toLowerCase();
    if (lower.contains('rate limit') || lower.contains('too many requests')) {
      return 'Demasiados intentos de correo. Espera unos minutos o configura un SMTP gratuito en Supabase.';
    }
    if (lower.contains('token has expired') ||
        lower.contains('invalid') && lower.contains('otp')) {
      return 'El código es incorrecto o ha caducado. Solicita uno nuevo.';
    }
    if (lower.contains('invalid email') || lower.contains('unable to validate')) {
      return 'Introduce un correo electrónico válido.';
    }
    if (lower.contains('user_account_state') && lower.contains('not find')) {
      return 'Falta crear la tabla en Supabase. Ejecuta supabase/schema.sql en el SQL Editor.';
    }
    return raw;
  }

  Never _throwResponseError(http.Response resp, String fallback) {
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw const AccountSessionExpiredException();
    }
    final message = _extractErrorMessage(resp, fallback);
    if (message == AccountSessionExpiredException.defaultMessage) {
      throw const AccountSessionExpiredException();
    }
    throw AccountSyncException(message);
  }

  /// Sends a passwordless 6-digit OTP email via Supabase GoTrue.
  Future<void> sendEmailOtp(SupabaseConfig config, String email) async {
    final uri = Uri.parse('${config.normalizedUrl}/auth/v1/otp');
    final resp = await _http
        .post(
          uri,
          headers: _headers(config),
          body: jsonEncode({
            'email': email.trim().toLowerCase(),
            'create_user': true,
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw AccountSyncException(
        _extractErrorMessage(resp, 'No se pudo enviar el código al correo'),
      );
    }
  }

  /// Verifies the 6-digit email OTP code and returns an authenticated session.
  Future<AccountSession> verifyEmailOtp(
    SupabaseConfig config, {
    required String email,
    required String code,
  }) async {
    final uri = Uri.parse('${config.normalizedUrl}/auth/v1/verify');
    final resp = await _http
        .post(
          uri,
          headers: _headers(config),
          body: jsonEncode({
            'email': email.trim().toLowerCase(),
            'token': code.trim(),
            'type': 'email',
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw AccountSyncException(
        _extractErrorMessage(resp, 'No se pudo verificar el código'),
      );
    }
    return _parseSessionResponse(resp.body, fallbackEmail: email.trim());
  }

  /// Refreshes an expired or expiring access token using `refresh_token`.
  Future<AccountSession> refreshSession(
    SupabaseConfig config,
    AccountSession current,
  ) async {
    final uri = Uri.parse(
      '${config.normalizedUrl}/auth/v1/token?grant_type=refresh_token',
    );
    final resp = await _http
        .post(
          uri,
          headers: _headers(config),
          body: jsonEncode({'refresh_token': current.refreshToken}),
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwResponseError(resp, 'La sesión ha caducado. Vuelve a entrar');
    }
    return _parseSessionResponse(resp.body, fallbackEmail: current.email);
  }

  /// Validates the access token against GoTrue and returns the real auth user id.
  Future<String> fetchAuthUserId(
    SupabaseConfig config,
    String accessToken,
  ) async {
    final uri = Uri.parse('${config.normalizedUrl}/auth/v1/user');
    final resp = await _http
        .get(
          uri,
          headers: _headers(config, bearerToken: accessToken),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwResponseError(resp, 'No se pudo validar la sesión');
    }
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) {
        final id = (decoded['id'] as String?)?.trim() ?? '';
        if (id.isNotEmpty) return id;
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
    }
    throw const AccountSessionExpiredException();
  }

  /// Best-effort logout on Supabase Auth.
  Future<void> signOut(SupabaseConfig config, AccountSession session) async {
    try {
      final uri = Uri.parse('${config.normalizedUrl}/auth/v1/logout');
      await _http
          .post(
            uri,
            headers: _headers(config, bearerToken: session.accessToken),
          )
          .timeout(const Duration(seconds: 8));
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
      // Always allow local sign-out even offline.
    }
  }

  /// Reads the user's cloud sync row from `public.user_account_state`.
  Future<CloudSyncPayload?> fetchState(
    SupabaseConfig config,
    AccountSession session,
  ) async {
    final uri = Uri.parse(
      '${config.normalizedUrl}/rest/v1/user_account_state'
      '?user_id=eq.${Uri.encodeQueryComponent(session.userId)}&select=*',
    );
    final resp = await _http
        .get(
          uri,
          headers: _headers(config, bearerToken: session.accessToken),
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwResponseError(resp, 'No se pudo descargar la copia en la nube');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
      return CloudSyncPayload.fromSupabaseRow(
        Map<String, dynamic>.from(decoded.first as Map),
      );
    }
    return null;
  }

  /// Upserts the user's cloud sync row in `public.user_account_state`.
  Future<void> upsertState(
    SupabaseConfig config,
    AccountSession session,
    CloudSyncPayload payload,
  ) async {
    final uri = Uri.parse(
      '${config.normalizedUrl}/rest/v1/user_account_state?on_conflict=user_id',
    );
    final resp = await _http
        .post(
          uri,
          headers: _headers(
            config,
            bearerToken: session.accessToken,
            extra: const {'Prefer': 'resolution=merge-duplicates,return=minimal'},
          ),
          body: jsonEncode(payload.toSupabaseRow(session.userId)),
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _throwResponseError(resp, 'No se pudo guardar en la nube');
    }
  }

  AccountSession _parseSessionResponse(
    String body, {
    required String fallbackEmail,
  }) {
    final map = jsonDecode(body) as Map<String, dynamic>;
    final accessToken = (map['access_token'] as String?) ?? '';
    final refreshToken = (map['refresh_token'] as String?) ?? '';
    final expiresIn = (map['expires_in'] as num?)?.toInt() ?? 3600;
    final userMap = map['user'] is Map
        ? Map<String, dynamic>.from(map['user'] as Map)
        : const <String, dynamic>{};
    final userId = (userMap['id'] as String?) ?? '';
    final email = (userMap['email'] as String?) ?? fallbackEmail;

    if (accessToken.isEmpty || userId.isEmpty) {
      throw const AccountSyncException(
        'Respuesta de sesión inválida desde Supabase.',
      );
    }
    return AccountSession(
      userId: userId,
      email: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtUtc: DateTime.now().toUtc().add(Duration(seconds: expiresIn)),
    );
  }
}

class AccountSyncSnapshot {
  final SupabaseConfig config;
  final AccountSession? session;
  final bool isInitialized;
  final bool isBusy;
  final bool isSyncing;
  final String? syncProgress;
  final DateTime? lastSyncAt;
  final String? lastError;

  const AccountSyncSnapshot({
    this.config = const SupabaseConfig(url: '', anonKey: ''),
    this.session,
    this.isInitialized = false,
    this.isBusy = false,
    this.isSyncing = false,
    this.syncProgress,
    this.lastSyncAt,
    this.lastError,
  });

  bool get isConfigured => config.isConfigured;
  bool get isSignedIn => session != null;

  AccountSyncSnapshot copyWith({
    SupabaseConfig? config,
    AccountSession? session,
    bool clearSession = false,
    bool? isInitialized,
    bool? isBusy,
    bool? isSyncing,
    String? syncProgress,
    bool clearSyncProgress = false,
    DateTime? lastSyncAt,
    bool clearLastSync = false,
    String? lastError,
    bool clearError = false,
  }) {
    return AccountSyncSnapshot(
      config: config ?? this.config,
      session: clearSession ? null : (session ?? this.session),
      isInitialized: isInitialized ?? this.isInitialized,
      isBusy: isBusy ?? this.isBusy,
      isSyncing: isSyncing ?? this.isSyncing,
      syncProgress:
          clearSyncProgress ? null : (syncProgress ?? this.syncProgress),
      lastSyncAt: clearLastSync ? null : (lastSyncAt ?? this.lastSyncAt),
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

final accountSyncProvider =
    NotifierProvider<AccountSyncNotifier, AccountSyncSnapshot>(
  AccountSyncNotifier.new,
);

class AccountSyncNotifier extends Notifier<AccountSyncSnapshot> {
  static const _prefSessionKey = 'kroma_account_session_v1';
  static const _prefLastSyncKey = 'kroma_account_last_sync_ms';
  static const _prefSyncEpochKey = 'kroma_account_sync_epoch_v1';

  final SupabaseAccountClient _client;
  final AppDatabase? _dbOverride;
  final Future<void> Function(bool autoSelectFirstGroup)? reloadLibrary;
  final Future<void> Function({
    required bool autoSelectFirstGroup,
    required bool silent,
  })? reloadLibraryWithOptions;
  Timer? _pushDebounce;
  bool _syncInFlight = false;

  AccountSyncNotifier({
    SupabaseAccountClient? client,
    AppDatabase? db,
    this.reloadLibrary,
    this.reloadLibraryWithOptions,
  })  : _client = client ?? SupabaseAccountClient(),
        _dbOverride = db;

  AppDatabase get _db => _dbOverride ?? AppDatabase.instance;

  String _generateSyncEpoch() =>
      'ep_${DateTime.now().toUtc().millisecondsSinceEpoch}';

  Future<void> _reloadLibraryAfterRemoteApply({
    required bool autoSelectFirstGroup,
    bool silent = false,
  }) async {
    final withOptions = reloadLibraryWithOptions;
    if (withOptions != null) {
      await withOptions(
        autoSelectFirstGroup: autoSelectFirstGroup,
        silent: silent,
      );
      return;
    }
    final override = reloadLibrary;
    if (override != null) {
      await override(autoSelectFirstGroup);
      return;
    }
    await ref.read(kromaControllerProvider.notifier).reloadLibrary(
          autoSelectFirstGroup: autoSelectFirstGroup,
          silent: silent,
        );
  }

  @override
  AccountSyncSnapshot build() {
    ref.onDispose(() {
      _pushDebounce?.cancel();
    });
    Future.microtask(_restore);
    return const AccountSyncSnapshot();
  }

  Future<void> _restore() async {
    final config = await SupabaseConfig.load();
    final prefs = await SharedPreferences.getInstance();
    AccountSession? session;
    final raw = prefs.getString(_prefSessionKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final parsed = AccountSession.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (parsed.userId.isNotEmpty && parsed.refreshToken.isNotEmpty) {
          session = parsed;
        }
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
      }
    }
    final lastSyncMs = prefs.getInt(_prefLastSyncKey);
    state = state.copyWith(
      config: config,
      session: session,
      isInitialized: true,
      lastSyncAt: lastSyncMs != null
          ? DateTime.fromMillisecondsSinceEpoch(lastSyncMs)
          : null,
    );

    if (config.isConfigured && session != null) {
      // In real app startup, yield briefly so local DB boot & immediate IPTV
      // category browsing get uncontested SQLite access before cloud sync runs.
      if (reloadLibraryWithOptions == null && reloadLibrary == null) {
        final startupDelay = PlatformCapabilities.isAndroid
            ? const Duration(milliseconds: 3500)
            : const Duration(milliseconds: 900);
        unawaited(
          Future<void>.delayed(startupDelay, _silentStartupSync),
        );
      } else {
        unawaited(_silentStartupSync());
      }
    }
  }

  Future<void> _silentStartupSync() async {
    try {
      final hadLocalPlaylistsBefore = (await _db.getPlaylists()).isNotEmpty;
      final result = await syncNow(allowSeedEmptyCloud: false);
      if (result.importedPlaylists > 0 || result.appliedRemote) {
        final requiresFullReset =
            !hadLocalPlaylistsBefore || result.replacedLocalFromCloud;
        await _reloadLibraryAfterRemoteApply(
          autoSelectFirstGroup: requiresFullReset,
          silent: !requiresFullReset,
        );
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
      // Silent on startup (e.g. offline); user can manually sync in Account dialog.
    }
  }

  Future<void> runSilentStartupSyncForTesting() => _silentStartupSync();

  Future<void> saveServerConfig({
    required String url,
    required String anonKey,
  }) async {
    final previous = state.config;
    final cleanUrl = url.trim();
    final normalizedInputUrl = cleanUrl.endsWith('/')
        ? cleanUrl.substring(0, cleanUrl.length - 1)
        : cleanUrl;
    final inputKey = anonKey.trim();
    await SupabaseConfig.saveOverride(url: url, anonKey: anonKey);
    final updated = await SupabaseConfig.load();
    final serverChanged =
        normalizedInputUrl != previous.normalizedUrl ||
            inputKey != previous.anonKey.trim() ||
            updated.normalizedUrl != previous.normalizedUrl ||
            updated.anonKey.trim() != previous.anonKey.trim();
    if (serverChanged) {
      _pushDebounce?.cancel();
      await _clearPersistedSession();
      state = state.copyWith(
        config: updated,
        clearSession: true,
        clearLastSync: true,
        clearSyncProgress: true,
        clearError: true,
      );
    } else {
      state = state.copyWith(config: updated, clearError: true);
    }
  }

  Future<void> sendOtpCode(String email) async {
    final trimmed = email.trim();
    if (trimmed.isEmpty || !trimmed.contains('@') || !trimmed.contains('.')) {
      throw const AccountSyncException('Introduce un correo electrónico válido.');
    }
    if (!state.isConfigured) {
      throw const AccountSyncException(
        'Falta configurar la URL y clave de Supabase.',
      );
    }

    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await _client.sendEmailOtp(state.config, trimmed);
      state = state.copyWith(isBusy: false);
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      state = state.copyWith(isBusy: false, lastError: msg);
      rethrow;
    }
  }

  /// Verifies the 6-digit OTP code, saves the session, and runs full cloud sync
  /// (restoring remote playlists & merging favorites/hidden groups/history).
  Future<CloudSyncResult> verifyOtpAndSync({
    required String email,
    required String code,
    void Function(String status)? onProgress,
  }) async {
    final cleanCode = code.replaceAll(RegExp(r'\s+'), '');
    if (cleanCode.length < 6) {
      throw const AccountSyncException(
        'Introduce el código de verificación recibido en tu correo.',
      );
    }
    if (!state.isConfigured) {
      throw const AccountSyncException(
        'Falta configurar la URL y clave de Supabase.',
      );
    }

    state = state.copyWith(
      isBusy: true,
      clearError: true,
      syncProgress: 'Verificando código...',
    );
    onProgress?.call('Verificando código...');

    try {
      final session = await _client.verifyEmailOtp(
        state.config,
        email: email,
        code: cleanCode,
      );
      await _persistSession(session);
      state = state.copyWith(session: session, isBusy: false);

      final result = await syncNow(
        onProgress: onProgress,
        isInitialLogin: true,
        allowSeedEmptyCloud: true,
      );
      await _reloadLibraryAfterRemoteApply(autoSelectFirstGroup: true);
      return result;
    } on AccountSessionExpiredException catch (e) {
      await _invalidateOrphanSession(e.message);
      rethrow;
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      state = state.copyWith(
        isBusy: false,
        isSyncing: false,
        clearSyncProgress: true,
        lastError: msg,
      );
      rethrow;
    }
  }

  Future<int> _syncPlaylistsFromTarget({
    required AppDatabase db,
    required IptvRepository repo,
    required CloudSyncPayload targetPayload,
    required CloudSyncPayload localBefore,
    required bool replaceLocal,
    void Function(String message)? onStatus,
  }) async {
    if (replaceLocal && targetPayload.playlists.isNotEmpty) {
      final remoteKeys = targetPayload.playlists.map((p) => p.naturalKey).toSet();
      final existingPlaylists = await db.getPlaylists();
      for (final pl in existingPlaylists) {
        if (pl.type == PlaylistType.m3uFile || pl.id == null) continue;
        final key = CloudPlaylistEntry.fromSource(pl).naturalKey;
        if (!remoteKeys.contains(key)) {
          await db.deletePlaylist(pl.id!);
        }
      }
    }

    final currentLocalPlaylists = replaceLocal
        ? (await db.getPlaylists())
            .where((p) => p.type != PlaylistType.m3uFile)
            .map((p) => CloudPlaylistEntry.fromSource(p).naturalKey)
            .toSet()
        : localBefore.playlists.map((p) => p.naturalKey).toSet();

    var importedCount = 0;
    for (final entry in targetPayload.playlists) {
      if (currentLocalPlaylists.contains(entry.naturalKey)) continue;
      onStatus?.call('Descargando lista "${entry.name}"...');
      try {
        await repo.addAndSyncPlaylist(
          entry.toPlaylistSource(),
          onProgress: (p) {
            onStatus?.call('${entry.name}: ${p.message}');
          },
        );
        importedCount++;
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
        // Keep syncing remaining playlists even if one remote URL fails.
      }
    }
    return importedCount;
  }

  /// Synchronizes local state with Supabase.
  ///
  /// Authority rules:
  /// - If the cloud is empty and [allowSeedEmptyCloud] is true (first login or
  ///   explicit manual sync after a cloud reset), this device uploads its local
  ///   state as the new authoritative epoch.
  /// - If [isInitialLogin] is true, this device adopts the cloud state verbatim.
  /// - If the cloud has data and its `syncEpoch` differs from this device's
  ///   last known epoch (not initial login), cloud stays authoritative for
  ///   playlists, favorites, hidden groups and audio preferences, while
  ///   `vodProgress` is merged (newest timestamp wins) and pushed back with the
  ///   remote epoch.
  /// - Otherwise (same epoch on an already-synced device), merges changes
  ///   bidirectionally and pushes the merged state back to Supabase.
  Future<CloudSyncResult> syncNow({
    void Function(String status)? onProgress,
    bool isInitialLogin = false,
    bool allowSeedEmptyCloud = true,
  }) async {
    if (_syncInFlight) {
      return CloudSyncResult(
        importedPlaylists: 0,
        totalCloudPlaylists: 0,
        syncedAt: state.lastSyncAt ?? DateTime.now(),
      );
    }
    if (!state.isConfigured || state.session == null) {
      throw const AccountSyncException('No hay ninguna cuenta conectada.');
    }

    _syncInFlight = true;
    state = state.copyWith(
      isSyncing: true,
      clearError: true,
      syncProgress: 'Sincronizando con la nube...',
    );
    onProgress?.call('Sincronizando con la nube...');

    try {
      final session = await _ensureValidatedSession();
      final db = _db;
      final repo = IptvRepository(db: db);
      final prefs = await SharedPreferences.getInstance();
      final localEpoch = prefs.getString(_prefSyncEpochKey) ?? '';

      final remote = await _client.fetchState(state.config, session);
      final localBefore = await db.exportCloudSyncPayload();

      // Case 1: Cloud is empty (first login or post-reset).
      if (remote == null || remote.isEmpty) {
        if (!allowSeedEmptyCloud && localEpoch.isEmpty) {
          state = state.copyWith(
            isSyncing: false,
            clearSyncProgress: true,
            clearError: true,
          );
          return CloudSyncResult(
            importedPlaylists: 0,
            totalCloudPlaylists: 0,
            syncedAt: state.lastSyncAt ?? DateTime.now(),
          );
        }

        final newEpoch =
            localEpoch.isNotEmpty ? localEpoch : _generateSyncEpoch();
        final seeded = localBefore.copyWith(
          syncEpoch: newEpoch,
          updatedAtUtc: DateTime.now().toUtc(),
        );
        state = state.copyWith(syncProgress: 'Subiendo datos de este dispositivo...');
        onProgress?.call('Subiendo datos de este dispositivo...');
        await _client.upsertState(state.config, session, seeded);

        final now = DateTime.now();
        await prefs.setString(_prefSyncEpochKey, newEpoch);
        await prefs.setInt(_prefLastSyncKey, now.millisecondsSinceEpoch);

        state = state.copyWith(
          isSyncing: false,
          clearSyncProgress: true,
          lastSyncAt: now,
          clearError: true,
        );
        return CloudSyncResult(
          importedPlaylists: 0,
          totalCloudPlaylists: seeded.playlists.length,
          syncedAt: now,
          appliedRemote: false,
        );
      }

      // Case 2: Cloud has data. Full replacement is reserved for the initial
      // login. On a stale epoch (not initial login), cloud stays authoritative
      // for playlists/favorites/hidden/audioPrefs while vodProgress is merged so
      // newer local watch/unwatch progress survives and is uploaded.
      final epochChanged =
          remote.syncEpoch.isNotEmpty && remote.syncEpoch != localEpoch;
      final replaceLocal = isInitialLogin || epochChanged;
      final shouldPushToCloud = !isInitialLogin;

      final CloudSyncPayload targetPayload;
      if (isInitialLogin) {
        targetPayload = remote;
      } else if (epochChanged) {
        targetPayload = remote.mergeAuthoritativeWithLocalProgress(localBefore);
      } else {
        targetPayload = localBefore.mergeWith(remote);
      }

      // 1. Sync playlists: on replaceLocal, remove stale local non-file
      // playlists not present in the cloud snapshot, then import missing ones.
      final importedCount = await _syncPlaylistsFromTarget(
        db: db,
        repo: repo,
        targetPayload: targetPayload,
        localBefore: localBefore,
        replaceLocal: replaceLocal,
        onStatus: (msg) {
          state = state.copyWith(syncProgress: msg);
          onProgress?.call(msg);
        },
      );

      // 2. Apply cloud preferences/progress locally ONLY when there is an
      //    actual diff (or full replacement), avoiding unnecessary SQLite write
      //    transactions and UI reloads on startup when already in sync.
      final needsLocalApply = replaceLocal ||
          importedCount > 0 ||
          _hasLocalChangesToApply(localBefore, targetPayload);
      var localChanged = false;
      if (needsLocalApply) {
        state = state.copyWith(
          syncProgress: 'Aplicando favoritos e historial...',
        );
        onProgress?.call('Aplicando favoritos e historial...');
        localChanged = await db.applyCloudSyncPayload(
          targetPayload,
          replaceLocal: replaceLocal,
        );
      }

      // 3. Push the merged state back unless this is the initial login pull or
      //    remote already matches targetPayload identically.
      final effectiveEpoch = remote.syncEpoch.isNotEmpty
          ? remote.syncEpoch
          : (localEpoch.isNotEmpty ? localEpoch : _generateSyncEpoch());

      final needsCloudPush = shouldPushToCloud &&
          (epochChanged ||
              remote.syncEpoch.isEmpty ||
              !_payloadsEquivalent(targetPayload, remote));

      if (needsCloudPush) {
        state = state.copyWith(syncProgress: 'Guardando copia en la nube...');
        onProgress?.call('Guardando copia en la nube...');
        await _client.upsertState(
          state.config,
          session,
          targetPayload.copyWith(
            syncEpoch: effectiveEpoch,
            updatedAtUtc: DateTime.now().toUtc(),
          ),
        );
      }

      final now = DateTime.now();
      await prefs.setString(_prefSyncEpochKey, effectiveEpoch);
      await prefs.setInt(_prefLastSyncKey, now.millisecondsSinceEpoch);

      state = state.copyWith(
        isSyncing: false,
        clearSyncProgress: true,
        lastSyncAt: now,
        clearError: true,
      );
      return CloudSyncResult(
        importedPlaylists: importedCount,
        totalCloudPlaylists: targetPayload.playlists.length,
        syncedAt: now,
        appliedRemote: replaceLocal || importedCount > 0 || localChanged,
        replacedLocalFromCloud: replaceLocal,
      );
    } on AccountSessionExpiredException catch (e) {
      await _invalidateOrphanSession(e.message);
      rethrow;
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      state = state.copyWith(
        isSyncing: false,
        clearSyncProgress: true,
        lastError: msg,
      );
      rethrow;
    } finally {
      _syncInFlight = false;
    }
  }

  static bool _hasLocalChangesToApply(
    CloudSyncPayload local,
    CloudSyncPayload target,
  ) {
    final localHidden = local.hiddenGroups.toSet();
    if (target.hiddenGroups.any((g) => g.trim().isNotEmpty && !localHidden.contains(g))) {
      return true;
    }

    final localFavCh = local.favoriteChannels.map((c) => c.naturalKey).toSet();
    if (target.favoriteChannels.any((c) => !localFavCh.contains(c.naturalKey))) {
      return true;
    }

    final localRecentTs = <String, int>{
      for (final c in local.recentChannels)
        c.naturalKey: c.lastWatchedMs ?? 0,
    };
    for (final c in target.recentChannels) {
      final ts = c.lastWatchedMs ?? 0;
      if (ts > (localRecentTs[c.naturalKey] ?? 0)) return true;
    }

    final localFavVod = local.favoriteVods.map((v) => v.naturalKey).toSet();
    if (target.favoriteVods.any((v) => !localFavVod.contains(v.naturalKey))) {
      return true;
    }

    final localProg = <String, CloudVodProgress>{
      for (final p in local.vodProgress) p.naturalKey: p,
    };
    for (final p in target.vodProgress) {
      if (p.lastWatchedMs <= 0) continue;
      final cur = localProg[p.naturalKey];
      if (cur == null ||
          p.lastWatchedMs > cur.lastWatchedMs ||
          (p.lastWatchedMs == cur.lastWatchedMs && p.isWatched && !cur.isWatched)) {
        return true;
      }
    }

    final localAudioTs = <String, int>{
      for (final p in local.seriesAudioPrefs)
        p.seriesKey.trim().toLowerCase(): p.updatedAtMs,
    };
    for (final p in target.seriesAudioPrefs) {
      final k = p.seriesKey.trim().toLowerCase();
      if (k.isEmpty) continue;
      if (!localAudioTs.containsKey(k) || p.updatedAtMs > localAudioTs[k]!) {
        return true;
      }
    }
    return false;
  }

  static bool _payloadsEquivalent(CloudSyncPayload a, CloudSyncPayload b) {
    return !_hasLocalChangesToApply(a, b) &&
        !_hasLocalChangesToApply(b, a) &&
        a.playlists.map((p) => p.naturalKey).toSet().length ==
            b.playlists.map((p) => p.naturalKey).toSet().length &&
        a.playlists
            .map((p) => p.naturalKey)
            .every(b.playlists.map((p) => p.naturalKey).toSet().contains);
  }

  /// Debounced background upload triggered after local changes (favorites,
  /// playlists, hidden groups, VOD progress). Completely silent and non-blocking.
  void scheduleBackgroundPush() {
    if (!state.isConfigured || state.session == null) return;
    _pushDebounce?.cancel();
    _pushDebounce = Timer(const Duration(seconds: 3), () {
      unawaited(_pushLocalStateQuietly());
    });
  }

  Future<void> _pushLocalStateQuietly() async {
    if (_syncInFlight || !state.isConfigured || state.session == null) return;
    _syncInFlight = true;
    var appliedRemote = false;
    try {
      final session = await _ensureValidatedSession();
      final prefs = await SharedPreferences.getInstance();
      final localEpoch = prefs.getString(_prefSyncEpochKey) ?? '';
      final remote = await _client.fetchState(state.config, session);
      final db = _db;
      final repo = IptvRepository(db: db);

      // Never overwrite an externally reset/empty cloud from a background push
      // on an old device that has no matching epoch.
      if (remote == null || remote.isEmpty) {
        if (localEpoch.isEmpty) return;
        final payload = (await db.exportCloudSyncPayload())
            .copyWith(syncEpoch: localEpoch, updatedAtUtc: DateTime.now().toUtc());
        await _client.upsertState(state.config, session, payload);
      } else {
        final local = await db.exportCloudSyncPayload();
        final effectiveEpoch =
            remote.syncEpoch.isNotEmpty ? remote.syncEpoch : localEpoch;
        final epochChanged =
            remote.syncEpoch.isNotEmpty && remote.syncEpoch != localEpoch;
        final lastSyncUtc = state.lastSyncAt?.toUtc();
        final remoteIsNewer = remote.updatedAtUtc != null &&
            (lastSyncUtc == null ||
                remote.updatedAtUtc!
                    .isAfter(lastSyncUtc.add(const Duration(seconds: 2))));

        final CloudSyncPayload toPush;
        if (epochChanged) {
          // Cloud stays authoritative for prefs/playlists, but keep and upload
          // the merged VOD progress instead of dropping local changes.
          toPush = remote
              .mergeAuthoritativeWithLocalProgress(local)
              .copyWith(
                syncEpoch: effectiveEpoch,
                updatedAtUtc: DateTime.now().toUtc(),
              );
          await _syncPlaylistsFromTarget(
            db: db,
            repo: repo,
            targetPayload: toPush,
            localBefore: local,
            replaceLocal: true,
          );
          await db.applyCloudSyncPayload(toPush, replaceLocal: true);
          appliedRemote = true;
        } else if (remoteIsNewer) {
          toPush = local.mergeWith(remote).copyWith(syncEpoch: effectiveEpoch);
          await db.applyCloudSyncPayload(toPush);
          appliedRemote = true;
        } else {
          toPush = local.copyWith(
            syncEpoch: effectiveEpoch,
            updatedAtUtc: DateTime.now().toUtc(),
          );
        }

        await _client.upsertState(state.config, session, toPush);
        if (effectiveEpoch.isNotEmpty) {
          await prefs.setString(_prefSyncEpochKey, effectiveEpoch);
        }
      }

      final now = DateTime.now();
      await prefs.setInt(_prefLastSyncKey, now.millisecondsSinceEpoch);
      state = state.copyWith(lastSyncAt: now, clearError: true);
    } on AccountSessionExpiredException catch (e) {
      await _invalidateOrphanSession(e.message);
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
      // Non-blocking: local SQLite remains source of truth until next online sync.
    } finally {
      _syncInFlight = false;
    }

    if (appliedRemote) {
      try {
        await _reloadLibraryAfterRemoteApply(
          autoSelectFirstGroup: false,
          silent: true,
        );
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/account_sync_service.dart: swallowed error', e, st);
        // UI refresh is best-effort during background sync.
      }
    }
  }

  Future<void> pushLocalStateNowForTesting() => _pushLocalStateQuietly();

  Future<void> signOut() async {
    _pushDebounce?.cancel();
    final session = state.session;
    if (session != null && state.isConfigured) {
      await _client.signOut(state.config, session);
    }
    await _clearPersistedSession();
    state = state.copyWith(
      clearSession: true,
      clearLastSync: true,
      clearSyncProgress: true,
      clearError: true,
      isBusy: false,
      isSyncing: false,
    );
  }

  Future<void> _clearPersistedSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefSessionKey);
    await prefs.remove(_prefLastSyncKey);
    await prefs.remove(_prefSyncEpochKey);
  }

  Future<void> _invalidateOrphanSession(String message) async {
    _pushDebounce?.cancel();
    await _clearPersistedSession();
    state = state.copyWith(
      clearSession: true,
      clearLastSync: true,
      clearSyncProgress: true,
      isBusy: false,
      isSyncing: false,
      lastError: message,
    );
  }

  Future<AccountSession> _ensureFreshSession() async {
    final current = state.session;
    if (current == null) {
      throw const AccountSyncException('No hay sesión activa.');
    }
    if (!current.isExpiringSoon) return current;
    final refreshed = await _client.refreshSession(state.config, current);
    await _persistSession(refreshed);
    state = state.copyWith(session: refreshed);
    return refreshed;
  }

  Future<AccountSession> _ensureValidatedSession() async {
    final session = await _ensureFreshSession();
    final actualUserId = await _client.fetchAuthUserId(
      state.config,
      session.accessToken,
    );
    if (actualUserId != session.userId) {
      throw const AccountSessionExpiredException();
    }
    return session;
  }

  Future<void> _persistSession(AccountSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefSessionKey, jsonEncode(session.toJson()));
  }
}
