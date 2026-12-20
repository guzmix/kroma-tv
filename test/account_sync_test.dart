import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kroma_tv/core/config/supabase_config.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/cloud_sync_payload.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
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

    test(
      'syncs isWatched and seriesAudioPrefs with timestamp merge and stays backward-compatible with legacy payloads',
      () {
        // Legacy payload from an older KromaTV version (no is_watched, no series_audio_prefs)
        final legacyRow = <String, dynamic>{
          'playlists': const [],
          'favorite_channels': const [],
          'hidden_groups': const [],
          'recent_channels': const [],
          'favorite_vods': const [],
          'vod_progress': [
            {
              'content_type': 'series',
              'stream_url': 'https://vod/bb_s01e01.mkv',
              'normalized_title': 'breakingbad',
              'series_name': 'Breaking Bad',
              'season_number': 1,
              'episode_number': 1,
              'resume_position_sec': 1200,
              'duration_sec': 3000,
              'last_watched_ms': 1000,
            },
          ],
          'updated_at': '2026-12-01T10:00:00.000Z',
        };
        final decodedLegacy = CloudSyncPayload.fromSupabaseRow(legacyRow);
        expect(decodedLegacy.vodProgress.length, 1);
        expect(decodedLegacy.vodProgress.first.isWatched, isFalse);
        expect(decodedLegacy.vodProgress.first.resumePositionSec, 1200);
        expect(decodedLegacy.seriesAudioPrefs, isEmpty);

        // Local device finished S01E01 and set English + Spanish subs for Breaking Bad
        const local = CloudSyncPayload(
          vodProgress: [
            CloudVodProgress(
              contentType: 'series',
              streamUrl: 'https://vod/bb_s01e01.mkv',
              normalizedTitle: 'breakingbad',
              seriesName: 'Breaking Bad',
              seasonNumber: 1,
              episodeNumber: 1,
              resumePositionSec: 0,
              durationSec: 3000,
              lastWatchedMs: 5000,
              isWatched: true,
            ),
          ],
          seriesAudioPrefs: [
            CloudSeriesAudioPref(
              seriesKey: 'breakingbad',
              seriesName: 'Breaking Bad',
              preset: 'en_es_sub',
              audioLang: 'en',
              subtitleLang: 'es',
              subtitleDisabled: false,
              updatedAtMs: 6000,
            ),
            CloudSeriesAudioPref(
              seriesKey: 'theoffice',
              seriesName: 'The Office',
              preset: 'es_no_sub',
              audioLang: 'es-es',
              subtitleDisabled: true,
              updatedAtMs: 2000,
            ),
          ],
        );

        // Remote device has older Breaking Bad pref and newer The Office pref
        const remote = CloudSyncPayload(
          vodProgress: [
            CloudVodProgress(
              contentType: 'series',
              streamUrl: 'https://vod/bb_s01e01.mkv',
              normalizedTitle: 'breakingbad',
              seriesName: 'Breaking Bad',
              seasonNumber: 1,
              episodeNumber: 1,
              resumePositionSec: 1200,
              durationSec: 3000,
              lastWatchedMs: 1000,
              isWatched: false,
            ),
          ],
          seriesAudioPrefs: [
            CloudSeriesAudioPref(
              seriesKey: 'breakingbad',
              seriesName: 'Breaking Bad',
              preset: 'es_no_sub',
              audioLang: 'es-es',
              subtitleDisabled: true,
              updatedAtMs: 3000,
            ),
            CloudSeriesAudioPref(
              seriesKey: 'theoffice',
              seriesName: 'The Office',
              preset: 'en_en_sub',
              audioLang: 'en',
              subtitleLang: 'en',
              subtitleDisabled: false,
              updatedAtMs: 9000,
            ),
          ],
        );

        final merged = local.mergeWith(remote);
        expect(merged.vodProgress.single.isWatched, isTrue);
        expect(merged.vodProgress.single.resumePositionSec, 0);
        expect(merged.seriesAudioPrefs.length, 2);

        final bbPref = merged.seriesAudioPrefs
            .firstWhere((p) => p.seriesKey == 'breakingbad');
        final officePref = merged.seriesAudioPrefs
            .firstWhere((p) => p.seriesKey == 'theoffice');
        expect(bbPref.preset, 'en_es_sub');
        expect(bbPref.updatedAtMs, 6000);
        expect(officePref.preset, 'en_en_sub');
        expect(officePref.updatedAtMs, 9000);

        // Roundtrip through Supabase JSON row (no new SQL columns required)
        final row = merged.toSupabaseRow('user-123');
        expect(row.containsKey('series_audio_prefs'), isFalse);
        final roundtripped = CloudSyncPayload.fromSupabaseRow(
          jsonDecode(jsonEncode(row)) as Map<String, dynamic>,
        );
        expect(roundtripped.vodProgress.single.isWatched, isTrue);
        expect(roundtripped.seriesAudioPrefs.length, 2);
        expect(
          roundtripped.seriesAudioPrefs
              .firstWhere((p) => p.seriesKey == 'breakingbad')
              .preset,
          'en_es_sub',
        );
        expect(
          roundtripped.seriesAudioPrefs
              .firstWhere((p) => p.seriesKey == 'theoffice')
              .preset,
          'en_en_sub',
        );
      },
    );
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
        syncEpoch: 'ep_1700000000000',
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
      expect(fetched.syncEpoch, 'ep_1700000000000');
    });

    test('fetchAuthUserId validates access token and rejects 401/403', () async {
      final mock = MockClient((req) async {
        expect(req.url.path, '/auth/v1/user');
        if (req.headers['Authorization'] == 'Bearer good-token') {
          return http.Response(jsonEncode({'id': 'uid-42'}), 200);
        }
        return http.Response(
          jsonEncode({
            'code': 'PGRST301',
            'msg': 'JWT expired',
          }),
          401,
        );
      });

      final client = SupabaseAccountClient(httpClient: mock);
      expect(await client.fetchAuthUserId(config, 'good-token'), 'uid-42');

      await expectLater(
        client.fetchAuthUserId(config, 'expired-token'),
        throwsA(
          isA<AccountSessionExpiredException>().having(
            (e) => e.message,
            'message',
            AccountSessionExpiredException.defaultMessage,
          ),
        ),
      );
    });

    test('upsertState translates FK 23503 orphan session error', () async {
      final mock = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'code': '23503',
            'details':
                'Key (user_id)=(00000000-0000-0000-0000-000000000000) is not present in table "users".',
            'hint': null,
            'message':
                'insert or update on table "user_account_state" violates foreign key constraint "user_account_state_user_id_fkey"',
          }),
          409,
        );
      });

      final client = SupabaseAccountClient(httpClient: mock);
      final session = AccountSession(
        userId: 'uid-orphan',
        email: 'usuario@ejemplo.com',
        accessToken: 'jwt-access',
        refreshToken: 'jwt-refresh',
        expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );

      await expectLater(
        client.upsertState(config, session, const CloudSyncPayload()),
        throwsA(
          isA<AccountSessionExpiredException>().having(
            (e) => e.message,
            'message',
            AccountSessionExpiredException.defaultMessage,
          ),
        ),
      );
    });
  });

  group('AccountSyncNotifier orphan session recovery', () {
    const verifyBody = {
      'access_token': 'jwt-access',
      'refresh_token': 'jwt-refresh',
      'expires_in': 3600,
      'user': {'id': 'uid-orphan', 'email': 'usuario@ejemplo.com'},
    };

    test('FK error during sync clears local session and surfaces actionable message',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      SharedPreferences.setMockInitialValues({
        'local_user_data': 'keep-me',
      });
      final mock = MockClient((req) async {
        if (req.url.path == '/auth/v1/verify') {
          return http.Response(jsonEncode(verifyBody), 200);
        }
        if (req.url.path == '/auth/v1/user') {
          return http.Response(jsonEncode({'id': 'uid-orphan'}), 200);
        }
        if (req.url.path == '/rest/v1/user_account_state') {
          return http.Response(
            jsonEncode({
              'code': '23503',
              'details':
                  'Key (user_id)=(uid-orphan) is not present in table "users".',
              'message':
                  'insert or update on table "user_account_state" violates foreign key constraint "user_account_state_user_id_fkey"',
            }),
            409,
          );
        }
        return http.Response('unexpected', 500);
      });
      final client = SupabaseAccountClient(httpClient: mock);
      final container = ProviderContainer.test(
        overrides: [
          accountSyncProvider.overrideWith(
            () => AccountSyncNotifier(client: client, db: db),
          ),
        ],
      );
      final notifier = container.read(accountSyncProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      Object? thrown;
      try {
        await notifier.verifyOtpAndSync(
          email: 'usuario@ejemplo.com',
          code: '123456',
        );
      } catch (e) {
        thrown = e;
      }

      expect(thrown, isA<AccountSessionExpiredException>());
      expect(
        thrown.toString(),
        AccountSessionExpiredException.defaultMessage,
      );
      expect(thrown.toString(), isNot(contains('foreign key')));
      final snap = container.read(accountSyncProvider);
      expect(snap.session, isNull);
      expect(snap.lastSyncAt, isNull);
      expect(snap.lastError, AccountSessionExpiredException.defaultMessage);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('kroma_account_session_v1'), isNull);
      expect(prefs.getInt('kroma_account_last_sync_ms'), isNull);
      expect(prefs.getString('kroma_account_sync_epoch_v1'), isNull);
      expect(prefs.getString('local_user_data'), 'keep-me');
    });

    test('401 from auth user validation clears orphan session', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      SharedPreferences.setMockInitialValues({});
      final mock = MockClient((req) async {
        if (req.url.path == '/auth/v1/verify') {
          return http.Response(jsonEncode(verifyBody), 200);
        }
        if (req.url.path == '/auth/v1/user') {
          return http.Response(
            jsonEncode({'code': 'PGRST301', 'msg': 'JWT expired'}),
            401,
          );
        }
        return http.Response('unexpected', 500);
      });
      final client = SupabaseAccountClient(httpClient: mock);
      final container = ProviderContainer.test(
        overrides: [
          accountSyncProvider.overrideWith(
            () => AccountSyncNotifier(client: client, db: db),
          ),
        ],
      );
      final notifier = container.read(accountSyncProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      await expectLater(
        notifier.verifyOtpAndSync(
          email: 'usuario@ejemplo.com',
          code: '123456',
        ),
        throwsA(isA<AccountSessionExpiredException>()),
      );
      expect(container.read(accountSyncProvider).session, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('kroma_account_session_v1'), isNull);
    });

    test('saveServerConfig invalidates persisted session when server changes',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      SharedPreferences.setMockInitialValues({
        'kroma_account_session_v1': jsonEncode({
          'user_id': 'uid-old',
          'email': 'usuario@ejemplo.com',
          'access_token': 'old-token',
          'refresh_token': '',
          'expires_at_utc': '2030-01-01T00:00:00.000Z',
        }),
        'kroma_account_last_sync_ms': 1700000000000,
        'kroma_account_sync_epoch_v1': 'ep_old',
      });
      final mock = MockClient(
        (req) async => http.Response('unexpected', 500),
      );
      final client = SupabaseAccountClient(httpClient: mock);
      final container = ProviderContainer.test(
        overrides: [
          accountSyncProvider.overrideWith(
            () => AccountSyncNotifier(client: client, db: db),
          ),
        ],
      );
      final notifier = container.read(accountSyncProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      await notifier.saveServerConfig(
        url: 'https://otro-proyecto.supabase.co',
        anonKey: 'otra-anon-key',
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('kroma_account_session_v1'), isNull);
      expect(prefs.getInt('kroma_account_last_sync_ms'), isNull);
      expect(prefs.getString('kroma_account_sync_epoch_v1'), isNull);
      expect(container.read(accountSyncProvider).session, isNull);
      expect(container.read(accountSyncProvider).lastSyncAt, isNull);
    });
  });

  group('AppDatabase.applyCloudSyncPayload(replaceLocal: true)', () {
    test('wipes stale local favorites/progress/watched and mirrors cloud state', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final rawDb = await db.database;
      final plId = await rawDb.insert('playlists', {
        'name': 'Lista',
        'type': 'm3uUrl',
        'url_or_path': 'https://iptv.test/main.m3u',
        'user_agent': 'VLC/3.0',
      });

      // Local stale watched episode + favorite that should be wiped
      await rawDb.insert('vod_items', {
        'playlist_id': plId,
        'content_type': 'series',
        'title': 'Old Show S01E01',
        'clean_title': 'Old Show',
        'normalized_title': 'oldshow',
        'group_name': 'Series',
        'stream_url': 'https://vod/old_s1e1.mkv',
        'series_name': 'Old Show',
        'season_number': 1,
        'episode_number': 1,
        'is_favorite': 1,
        'resume_position_sec': 300,
        'duration_sec': 2400,
        'last_watched_ms': 999999999,
        'is_watched': 1,
      });

      // Target episode that cloud marks as watched
      await rawDb.insert('vod_items', {
        'playlist_id': plId,
        'content_type': 'series',
        'title': 'El Mentalista S06E04',
        'clean_title': 'El Mentalista',
        'normalized_title': 'elmentalista',
        'group_name': 'Series',
        'stream_url': 'https://vod/mentalista_s6e4.mkv',
        'series_name': 'El Mentalista',
        'season_number': 6,
        'episode_number': 4,
        'is_favorite': 0,
        'resume_position_sec': 0,
        'duration_sec': 2500,
        'last_watched_ms': null,
        'is_watched': 0,
      });

      await rawDb.insert('hidden_groups', {'group_name': 'OldHidden'});

      const cloudPayload = CloudSyncPayload(
        syncEpoch: 'ep_master_1',
        hiddenGroups: ['CloudHidden'],
        favoriteVods: [
          CloudVodRef(
            contentType: 'series',
            streamUrl: 'https://vod/mentalista_s6e4.mkv',
            normalizedTitle: 'elmentalista',
            seriesName: 'El Mentalista',
            seasonNumber: 6,
            episodeNumber: 4,
          ),
        ],
        vodProgress: [
          CloudVodProgress(
            contentType: 'series',
            streamUrl: 'https://vod/mentalista_s6e4.mkv',
            normalizedTitle: 'elmentalista',
            seriesName: 'El Mentalista',
            seasonNumber: 6,
            episodeNumber: 4,
            resumePositionSec: 0,
            durationSec: 2500,
            lastWatchedMs: 5000,
            isWatched: true,
          ),
        ],
      );

      await db.applyCloudSyncPayload(cloudPayload, replaceLocal: true);

      final exported = await db.exportCloudSyncPayload();
      expect(exported.hiddenGroups, ['CloudHidden']);
      expect(exported.favoriteVods.length, 1);
      expect(exported.favoriteVods.single.streamUrl, 'https://vod/mentalista_s6e4.mkv');
      expect(exported.vodProgress.length, 1);
      expect(exported.vodProgress.single.streamUrl, 'https://vod/mentalista_s6e4.mkv');
      expect(exported.vodProgress.single.isWatched, isTrue);
    });
  });

  group('VOD progress sync across stale epochs, unwatch tombstones and fallback matching', () {
    Map<String, dynamic> verifyResponse() => {
          'access_token': 'jwt-access',
          'refresh_token': 'jwt-refresh',
          'expires_in': 3600,
          'user': {'id': 'uid-sync', 'email': 'usuario@ejemplo.com'},
        };

    Future<int> insertPlaylistAndEpisode(
      AppDatabase db, {
      String streamUrl = 'https://vod/show_s1e1.mkv',
      String seriesName = 'Show',
      String normalizedTitle = 'show',
      int lastWatchedMs = 2000,
      int isWatched = 1,
      int resumeSec = 0,
    }) async {
      final raw = await db.database;
      final plId = await raw.insert('playlists', {
        'name': 'Lista',
        'type': 'm3uUrl',
        'url_or_path': 'https://iptv.test/main.m3u',
        'user_agent': 'VLC/3.0',
      });
      return raw.insert('vod_items', {
        'playlist_id': plId,
        'content_type': 'series',
        'title': '$seriesName S01E01',
        'clean_title': seriesName,
        'normalized_title': normalizedTitle,
        'group_name': 'Series',
        'stream_url': streamUrl,
        'series_name': seriesName,
        'season_number': 1,
        'episode_number': 1,
        'resume_position_sec': resumeSec,
        'duration_sec': 2400,
        'last_watched_ms': lastWatchedMs,
        'is_watched': isWatched,
      });
    }

    test('syncNow preserves and uploads newer local vodProgress on stale epoch',
        () async {
      SharedPreferences.setMockInitialValues({});
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      await insertPlaylistAndEpisode(db, lastWatchedMs: 2000, isWatched: 1);

      Map<String, Object?>? remoteRow;
      final upserts = <Map<String, dynamic>>[];
      final mock = MockClient((req) async {
        if (req.url.path == '/auth/v1/verify') {
          return http.Response(jsonEncode(verifyResponse()), 200);
        }
        if (req.url.path == '/auth/v1/user') {
          return http.Response(jsonEncode({'id': 'uid-sync'}), 200);
        }
        if (req.method == 'GET' &&
            req.url.path == '/rest/v1/user_account_state') {
          return http.Response(
            jsonEncode(remoteRow == null ? [] : [remoteRow]),
            200,
          );
        }
        if (req.method == 'POST' &&
            req.url.path == '/rest/v1/user_account_state') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          upserts.add(body);
          remoteRow = body;
          return http.Response('', 201);
        }
        return http.Response('unexpected', 500);
      });
      final container = ProviderContainer.test(
        overrides: [
          accountSyncProvider.overrideWith(
            () => AccountSyncNotifier(
              client: SupabaseAccountClient(httpClient: mock),
              db: db,
              reloadLibrary: (_) async {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(accountSyncProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      // Seed session + local data via empty-cloud first login.
      await notifier.verifyOtpAndSync(
        email: 'usuario@ejemplo.com',
        code: '123456',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('kroma_account_sync_epoch_v1', 'ep_old');

      // Remote has a newer epoch and an older unwatched value for the same item.
      remoteRow = {
        'playlists': const [],
        'favorite_channels': const [],
        'hidden_groups': ['CloudHidden'],
        'recent_channels': const [],
        'favorite_vods': const [],
        'vod_progress': [
          {
            'content_type': 'series',
            'stream_url': 'https://vod/show_s1e1.mkv',
            'normalized_title': 'show',
            'series_name': 'Show',
            'season_number': 1,
            'episode_number': 1,
            'resume_position_sec': 0,
            'duration_sec': 2400,
            'last_watched_ms': 1000,
            'is_watched': false,
          },
        ],
        'sync_epoch': 'ep_remote_new',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      upserts.clear();

      await notifier.syncNow();

      expect(upserts, hasLength(1));
      final pushedProgress = (upserts.last['vod_progress'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((p) => p['content_type'] == 'series');
      expect(pushedProgress['last_watched_ms'], 2000);
      expect(pushedProgress['is_watched'], isTrue);
      expect(upserts.last['sync_epoch'], 'ep_remote_new');
      expect(
        (upserts.last['hidden_groups'] as List).cast<String>(),
        ['CloudHidden'],
      );

      final exported = await db.exportCloudSyncPayload();
      expect(exported.hiddenGroups, ['CloudHidden']);
      final localProgress = exported.vodProgress
          .firstWhere((p) => p.streamUrl == 'https://vod/show_s1e1.mkv');
      expect(localProgress.lastWatchedMs, 2000);
      expect(localProgress.isWatched, isTrue);
      expect(prefs.getString('kroma_account_sync_epoch_v1'), 'ep_remote_new');
    });

    test('silent push on stale epoch uploads local progress and reloads UI',
        () async {
      SharedPreferences.setMockInitialValues({});
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      await insertPlaylistAndEpisode(db, lastWatchedMs: 2000, isWatched: 1);

      Map<String, Object?>? remoteRow;
      final upserts = <Map<String, dynamic>>[];
      final mock = MockClient((req) async {
        if (req.url.path == '/auth/v1/verify') {
          return http.Response(jsonEncode(verifyResponse()), 200);
        }
        if (req.url.path == '/auth/v1/user') {
          return http.Response(jsonEncode({'id': 'uid-sync'}), 200);
        }
        if (req.method == 'GET' &&
            req.url.path == '/rest/v1/user_account_state') {
          return http.Response(
            jsonEncode(remoteRow == null ? [] : [remoteRow]),
            200,
          );
        }
        if (req.method == 'POST' &&
            req.url.path == '/rest/v1/user_account_state') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          upserts.add(body);
          remoteRow = body;
          return http.Response('', 201);
        }
        return http.Response('unexpected', 500);
      });
      final reloads = <bool>[];
      final container = ProviderContainer.test(
        overrides: [
          accountSyncProvider.overrideWith(
            () => AccountSyncNotifier(
              client: SupabaseAccountClient(httpClient: mock),
              db: db,
              reloadLibrary: (autoSelect) async => reloads.add(autoSelect),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(accountSyncProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      await notifier.verifyOtpAndSync(
        email: 'usuario@ejemplo.com',
        code: '123456',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('kroma_account_sync_epoch_v1', 'ep_old');
      reloads.clear();

      remoteRow = {
        'playlists': const [],
        'favorite_channels': const [],
        'hidden_groups': ['CloudHidden'],
        'recent_channels': const [],
        'favorite_vods': const [],
        'vod_progress': [
          {
            'content_type': 'series',
            'stream_url': 'https://vod/show_s1e1.mkv',
            'normalized_title': 'show',
            'series_name': 'Show',
            'season_number': 1,
            'episode_number': 1,
            'resume_position_sec': 0,
            'duration_sec': 2400,
            'last_watched_ms': 1000,
            'is_watched': false,
          },
        ],
        'sync_epoch': 'ep_remote_new',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      upserts.clear();

      await notifier.pushLocalStateNowForTesting();

      expect(upserts, hasLength(1));
      final pushedProgress = (upserts.last['vod_progress'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((p) => p['content_type'] == 'series');
      expect(pushedProgress['last_watched_ms'], 2000);
      expect(pushedProgress['is_watched'], isTrue);
      expect(upserts.last['sync_epoch'], 'ep_remote_new');
      expect(reloads, isNotEmpty);
      expect(reloads.last, isFalse);

      final exported = await db.exportCloudSyncPayload();
      expect(exported.hiddenGroups, ['CloudHidden']);
      final localProgress = exported.vodProgress
          .firstWhere((p) => p.streamUrl == 'https://vod/show_s1e1.mkv');
      expect(localProgress.lastWatchedMs, 2000);
      expect(localProgress.isWatched, isTrue);
    });

    test('initial login still fully replaces local progress from cloud',
        () async {
      SharedPreferences.setMockInitialValues({});
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      await insertPlaylistAndEpisode(
        db,
        streamUrl: 'https://vod/local_only.mkv',
        lastWatchedMs: 5000,
        isWatched: 1,
      );

      final upserts = <Map<String, dynamic>>[];
      final remoteRow = {
        'playlists': const [],
        'favorite_channels': const [],
        'hidden_groups': ['CloudHidden'],
        'recent_channels': const [],
        'favorite_vods': const [],
        'vod_progress': const [],
        'sync_epoch': 'ep_cloud',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      final mock = MockClient((req) async {
        if (req.url.path == '/auth/v1/verify') {
          return http.Response(jsonEncode(verifyResponse()), 200);
        }
        if (req.url.path == '/auth/v1/user') {
          return http.Response(jsonEncode({'id': 'uid-sync'}), 200);
        }
        if (req.method == 'GET' &&
            req.url.path == '/rest/v1/user_account_state') {
          return http.Response(jsonEncode([remoteRow]), 200);
        }
        if (req.method == 'POST' &&
            req.url.path == '/rest/v1/user_account_state') {
          upserts.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response('', 201);
        }
        return http.Response('unexpected', 500);
      });
      final container = ProviderContainer.test(
        overrides: [
          accountSyncProvider.overrideWith(
            () => AccountSyncNotifier(
              client: SupabaseAccountClient(httpClient: mock),
              db: db,
              reloadLibrary: (_) async {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(accountSyncProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      await notifier.verifyOtpAndSync(
        email: 'usuario@ejemplo.com',
        code: '123456',
      );

      expect(upserts, isEmpty);
      final raw = await db.database;
      final rows = await raw.query('vod_items');
      expect(rows.single['is_watched'], 0);
      expect(rows.single['last_watched_ms'], isNull);
      expect(rows.single['resume_position_sec'], 0);
    });

    test('unwatching writes newer tombstone that travels and clears remote watched',
        () async {
      final dbA = await AppDatabase.openInMemoryForTesting();
      final dbB = await AppDatabase.openInMemoryForTesting();
      addTearDown(() async {
        await dbA.closeForTesting();
        await dbB.closeForTesting();
      });
      final idA = await insertPlaylistAndEpisode(
        dbA,
        lastWatchedMs: 1000,
        isWatched: 1,
        resumeSec: 500,
      );
      await insertPlaylistAndEpisode(
        dbB,
        lastWatchedMs: 1000,
        isWatched: 1,
        resumeSec: 500,
      );

      final unmarkTs = await dbA.setVodEpisodesWatched([idA], watched: false);
      expect(unmarkTs, greaterThan(1000));

      final localExport = await dbA.exportCloudSyncPayload();
      final localProgress = localExport.vodProgress.single;
      expect(localProgress.isWatched, isFalse);
      expect(localProgress.resumePositionSec, 0);
      expect(localProgress.lastWatchedMs, unmarkTs);

      const remote = CloudSyncPayload(
        syncEpoch: 'ep_remote',
        vodProgress: [
          CloudVodProgress(
            contentType: 'series',
            streamUrl: 'https://vod/show_s1e1.mkv',
            normalizedTitle: 'show',
            seriesName: 'Show',
            seasonNumber: 1,
            episodeNumber: 1,
            resumePositionSec: 500,
            durationSec: 2400,
            lastWatchedMs: 1000,
            isWatched: true,
          ),
        ],
      );
      final merged = localExport.mergeWith(remote);
      final mergedProgress = merged.vodProgress.single;
      expect(mergedProgress.isWatched, isFalse);
      expect(mergedProgress.lastWatchedMs, unmarkTs);

      await dbB.applyCloudSyncPayload(merged);
      final rawB = await dbB.database;
      final rowB = (await rawB.query('vod_items')).single;
      expect(rowB['is_watched'], 0);
      expect(rowB['resume_position_sec'], 0);
      expect(rowB['last_watched_ms'], unmarkTs);
    });

    test('clearVodResume writes cleared tombstone and apply matches normalized series fallback',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final id = await insertPlaylistAndEpisode(
        db,
        lastWatchedMs: 1000,
        isWatched: 1,
        resumeSec: 500,
      );
      final before = await db.getEpisodesForSeries('Show');
      await db.clearVodResume(before.single);
      final exported = await db.exportCloudSyncPayload();
      final cleared = exported.vodProgress.single;
      expect(cleared.isWatched, isFalse);
      expect(cleared.resumePositionSec, 0);
      expect(cleared.lastWatchedMs, greaterThan(1000));

      final raw = await db.database;
      await raw.delete('vod_items', where: 'id = ?', whereArgs: [id]);

      // Different stream URL/title, same normalized series + season + episode.
      final fallbackRow = await insertPlaylistAndEpisode(
        db,
        streamUrl: 'https://another-cdn.test/show_alt.mkv',
        seriesName: 'Show (1080p)',
        normalizedTitle: 'other_title',
        lastWatchedMs: 1000,
        isWatched: 0,
        resumeSec: 120,
      );
      await db.applyCloudSyncPayload(
        CloudSyncPayload(
          vodProgress: [
            const CloudVodProgress(
              contentType: 'series',
              streamUrl: 'https://vod/show_s1e1.mkv',
              normalizedTitle: 'show',
              seriesName: 'Show',
              seasonNumber: 1,
              episodeNumber: 1,
              resumePositionSec: 0,
              durationSec: 2400,
              lastWatchedMs: 9999999999999,
              isWatched: true,
            ),
          ],
        ),
      );
      final rows = await raw.query(
        'vod_items',
        where: 'id = ?',
        whereArgs: [fallbackRow],
      );
      // The fallback row had a different stream URL and normalized title, so it
      // must be matched by normalized series name + season + episode.
      expect(rows.single['is_watched'], 1);
    });

    test(
        'syncs Xtream series favorites and progress onto placeholder before episodes are fetched, and hydrates automatically on open',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final raw = await db.database;
      final plId = await raw.insert('playlists', {
        'name': 'Mi Lista IPTV',
        'type': 'm3uUrl',
        'url_or_path': 'https://iptv.test/main.m3u',
        'user_agent': 'VLC/3.0',
      });

      // Fresh second device (e.g. mobile): only has the Xtream series placeholder row.
      await raw.insert('vod_items', {
        'playlist_id': plId,
        'content_type': 'series',
        'title': 'El mentalista',
        'clean_title': 'El mentalista',
        'normalized_title': 'elmentalista',
        'group_name': 'Series',
        'stream_url': 'xtream-series://5881',
        'series_name': 'El mentalista',
        'xtream_series_id': '5881',
        'season_number': 1,
        'episode_number': 0,
        'is_favorite': 0,
        'is_watched': 0,
      });

      const cloudPayload = CloudSyncPayload(
        favoriteVods: [
          CloudVodRef(
            contentType: 'series',
            streamUrl: 'http://provider/series/u/p/1001.mkv',
            normalizedTitle: 'elmentalista',
            seriesName: 'El mentalista',
            seasonNumber: 1,
            episodeNumber: 1,
          ),
        ],
        vodProgress: [
          CloudVodProgress(
            contentType: 'series',
            streamUrl: 'http://provider/series/u/p/1001.mkv',
            normalizedTitle: 'elmentalista',
            seriesName: 'El mentalista',
            seasonNumber: 1,
            episodeNumber: 1,
            resumePositionSec: 0,
            durationSec: 2500,
            lastWatchedMs: 50000,
            isWatched: true,
          ),
          CloudVodProgress(
            contentType: 'series',
            streamUrl: 'http://provider/series/u/p/1002.mkv',
            normalizedTitle: 'elmentalista',
            seriesName: 'El mentalista',
            seasonNumber: 1,
            episodeNumber: 2,
            resumePositionSec: 600,
            durationSec: 2500,
            lastWatchedMs: 60000,
            isWatched: false,
          ),
        ],
      );

      await db.applyCloudSyncPayload(cloudPayload, replaceLocal: true);

      // 1. Immediately visible in Favorites & Continue Watching before opening the series!
      final home = await db.getVodHomeData(MediaContentType.series);
      expect(home.continueWatching.length, 1);
      expect(home.continueWatching.single.seriesName, 'El mentalista');
      expect(home.continueWatching.single.seasonNumber, 1);
      expect(home.continueWatching.single.episodeNumber, 2);

      final favSeries = await db.queryUnifiedSeries(onlyFavorites: true);
      expect(favSeries.length, 1);
      expect(favSeries.single.seriesName, 'El mentalista');

      // 2. Re-exporting before opening the series preserves pending progress (zero data loss).
      final exportedBeforeOpen = await db.exportCloudSyncPayload();
      expect(exportedBeforeOpen.vodProgress.length, 2);

      // 3. Opening the series fetches episodes -> pending progress & favorite auto-applied!
      await db.replaceSeriesEpisodes(plId, 'El mentalista', [
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.series,
          title: 'S01E01',
          cleanTitle: 'S01E01',
          normalizedTitle: 'elmentalista',
          groupName: 'Series',
          streamUrl: 'http://provider/series/u/p/1001.mkv',
          seriesName: 'El mentalista',
          xtreamSeriesId: '5881',
          seasonNumber: 1,
          episodeNumber: 1,
          durationSec: 2500,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.series,
          title: 'S01E02',
          cleanTitle: 'S01E02',
          normalizedTitle: 'elmentalista',
          groupName: 'Series',
          streamUrl: 'http://provider/series/u/p/1002.mkv',
          seriesName: 'El mentalista',
          xtreamSeriesId: '5881',
          seasonNumber: 1,
          episodeNumber: 2,
          durationSec: 2500,
        ),
      ]);

      final eps = await db.getEpisodesForSeries('El mentalista', playlistId: plId);
      expect(eps.length, 2);
      expect(eps[0].isFavorite, isTrue);
      expect(eps[0].isWatched, isTrue);
      expect(eps[1].isFavorite, isTrue);
      expect(eps[1].isWatched, isFalse);
      expect(eps[1].resumePositionSec, 600);
    });
  });
}
