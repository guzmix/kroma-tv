import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/core/config/supabase_config.dart';
import 'package:kroma_tv/data/models/cloud_sync_payload.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';

void main() {
  group('CloudSyncPayload', () {
    test('mergeWith deduplicates playlists, unions favorites, keeps newest progress', () {
      const local = CloudSyncPayload(
        playlists: [
          CloudPlaylistEntry(
            name: 'Mi Lista',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://example.com/list.m3u',
            userAgent: 'VLC/3.0',
          ),
        ],
        favoriteChannels: [
          CloudChannelRef(
            streamUrl: 'https://stream/1.m3u8',
            normalizedName: 'la1',
            name: 'La 1',
          ),
        ],
        hiddenGroups: ['Adultos'],
        vodProgress: [
          CloudVodProgress(
            contentType: 'movie',
            streamUrl: 'https://vod/dune.mkv',
            normalizedTitle: 'dune',
            resumePositionSec: 600,
            durationSec: 7200,
            lastWatchedMs: 1000,
          ),
        ],
      );

      const remote = CloudSyncPayload(
        playlists: [
          CloudPlaylistEntry(
            name: 'Mi Lista',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://example.com/list.m3u',
            userAgent: 'VLC/3.0',
          ),
          CloudPlaylistEntry(
            name: 'Xtream Casa',
            type: PlaylistType.xtream,
            urlOrPath: 'http://xt.example:8080',
            xtreamServerUrl: 'http://xt.example:8080',
            xtreamUsername: 'alice',
            xtreamPassword: 'secret',
            userAgent: 'VLC/3.0',
          ),
        ],
        favoriteChannels: [
          CloudChannelRef(
            streamUrl: 'https://stream/2.m3u8',
            normalizedName: 'antena3',
            name: 'Antena 3',
          ),
        ],
        hiddenGroups: ['Deportes Extra'],
        vodProgress: [
          CloudVodProgress(
            contentType: 'movie',
            streamUrl: 'https://vod/dune.mkv',
            normalizedTitle: 'dune',
            resumePositionSec: 1850,
            durationSec: 7200,
            lastWatchedMs: 2500,
          ),
        ],
      );

      final merged = local.mergeWith(remote);
      expect(merged.playlists.length, 2);
      expect(merged.favoriteChannels.length, 2);
      expect(merged.hiddenGroups, ['Adultos', 'Deportes Extra']);
      expect(merged.vodProgress.length, 1);
      expect(merged.vodProgress.first.resumePositionSec, 1850);

      final row = merged.toSupabaseRow('user-123');
      final decoded = CloudSyncPayload.fromSupabaseRow(
        jsonDecode(jsonEncode(row)) as Map<String, dynamic>,
      );
      expect(decoded.playlists.length, 2);
      expect(decoded.favoriteChannels.length, 2);
      expect(decoded.hiddenGroups, ['Adultos', 'Deportes Extra']);
      expect(decoded.vodProgress.first.resumePositionSec, 1850);
    });
  });

  group('SupabaseAccountClient', () {
    const config = SupabaseConfig(
      url: 'https://demo.supabase.co/',
      anonKey: 'anon-test-key',
    );

    test('sendEmailOtp and verifyEmailOtp follow GoTrue OTP contract', () async {
      final calls = <String>[];
      final mock = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        expect(req.headers['apikey'], 'anon-test-key');

        if (req.url.path == '/auth/v1/otp') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['email'], 'usuario@ejemplo.com');
          expect(body['create_user'], true);
          return http.Response('{}', 200);
        }

        if (req.url.path == '/auth/v1/verify') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['email'], 'usuario@ejemplo.com');
          expect(body['token'], '654321');
          expect(body['type'], 'email');
          return http.Response(
            jsonEncode({
              'access_token': 'jwt-access',
              'refresh_token': 'jwt-refresh',
              'expires_in': 3600,
              'user': {'id': 'uid-42', 'email': 'usuario@ejemplo.com'},
            }),
            200,
          );
        }

        return http.Response('not found', 404);
      });

      final client = SupabaseAccountClient(httpClient: mock);
      await client.sendEmailOtp(config, 'Usuario@Ejemplo.com');
      final session = await client.verifyEmailOtp(
        config,
        email: 'Usuario@Ejemplo.com',
        code: '654321',
      );

      expect(calls, ['POST /auth/v1/otp', 'POST /auth/v1/verify']);
      expect(session.userId, 'uid-42');
      expect(session.email, 'usuario@ejemplo.com');
      expect(session.accessToken, 'jwt-access');
    });

    test('fetchState and upsertState roundtrip user_account_state', () async {
      Map<String, dynamic>? storedRow;
      final mock = MockClient((req) async {
        expect(req.headers['Authorization'], 'Bearer jwt-access');
        if (req.method == 'POST' &&
            req.url.path == '/rest/v1/user_account_state') {
          storedRow = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response('', 201);
        }
        if (req.method == 'GET' &&
            req.url.path == '/rest/v1/user_account_state') {
          return http.Response(
            jsonEncode(storedRow == null ? [] : [storedRow]),
            200,
          );
        }
        return http.Response('unexpected', 500);
      });

      final client = SupabaseAccountClient(httpClient: mock);
      final session = AccountSession(
        userId: 'uid-42',
        email: 'usuario@ejemplo.com',
        accessToken: 'jwt-access',
        refreshToken: 'jwt-refresh',
        expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );

      expect(await client.fetchState(config, session), isNull);

      const payload = CloudSyncPayload(
        hiddenGroups: ['Oculto'],
        playlists: [
          CloudPlaylistEntry(
            name: 'Principal',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://iptv.test/main.m3u',
            userAgent: 'VLC/3.0',
          ),
        ],
      );
      await client.upsertState(config, session, payload);
      final fetched = await client.fetchState(config, session);
      expect(fetched, isNotNull);
      expect(fetched!.playlists.single.name, 'Principal');
      expect(fetched.hiddenGroups, ['Oculto']);
    });
  });
}
