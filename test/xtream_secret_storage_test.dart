import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kroma_tv/core/utils/secret_box.dart';
import 'package:kroma_tv/core/utils/xtream_credential_codec.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/cloud_sync_payload.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SecretBox', () {
    test(
      'roundtrips plaintext and never returns the original secret',
      () async {
        const secret = 'super-secret-xtream';
        final encrypted = await SecretBox.encrypt(secret);
        expect(encrypted, isNot(contains(secret)));
        expect(SecretBox.isEncrypted(encrypted), isTrue);
        expect(await SecretBox.decrypt(encrypted), secret);
      },
    );

    test('leaves legacy plaintext unchanged on decrypt', () async {
      expect(await SecretBox.decryptNullable('legacy-pass'), 'legacy-pass');
    });
  });

  group('Xtream credentials at rest', () {
    test('SQLite stores encrypted Xtream passwords, not plaintext', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      const password = 'xtream-plain-password';
      final id = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Xtream Casa',
          type: PlaylistType.xtream,
          urlOrPath: 'http://xt.example:8080',
          xtreamServerUrl: 'http://xt.example:8080',
          xtreamUsername: 'alice',
          xtreamPassword: password,
          epgUrl: 'http://xt.example:8080/xmltv.php?username=alice&password=xtream-plain-password',
        ),
      );

      final raw = await db.database;
      final rows = await raw.query(
        'playlists',
        where: 'id = ?',
        whereArgs: [id],
      );
      final storedPassword = rows.single['xtream_password'] as String?;
      final storedEpg = rows.single['epg_url'] as String?;
      expect(storedPassword, isNotNull);
      expect(storedPassword, isNot(contains(password)));
      expect(SecretBox.isEncrypted(storedPassword), isTrue);
      expect(storedEpg, isNot(contains(password)));
      expect(SecretBox.isEncrypted(storedEpg), isTrue);

      final loaded = (await db.getPlaylists()).single;
      expect(loaded.xtreamPassword, password);
      expect(loaded.epgUrl, contains(password));
    });

    test('migrates legacy plaintext playlist passwords on open', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final raw = await db.database;
      await raw.insert('playlists', {
        'name': 'Legacy',
        'type': 'xtream',
        'url_or_path': 'http://xt.example:8080/get.php?username=alice&password=legacy-secret',
        'xtream_server_url': 'http://xt.example:8080',
        'xtream_username': 'alice',
        'xtream_password': 'legacy-secret',
        'user_agent': 'VLC/3.0',
      });

      final rowsBefore = await raw.query('playlists');
      expect(rowsBefore.single['xtream_password'], 'legacy-secret');

      await db.migratePlaylistSecretsForTesting();
      final rowsAfter = await raw.query('playlists');
      expect(
        rowsAfter.single['xtream_password'],
        isNot(contains('legacy-secret')),
      );
      expect(
        SecretBox.isEncrypted(rowsAfter.single['xtream_password'] as String?),
        isTrue,
      );
      expect(
        (rowsAfter.single['url_or_path'] as String).contains('legacy-secret'),
        isFalse,
      );

      final playlists = await db.getPlaylists();
      expect(playlists.single.xtreamPassword, 'legacy-secret');
      expect(playlists.single.urlOrPath, contains('legacy-secret'));
    });
  });

  group('Cloud sync payload secrets', () {
    test('toSupabaseRow never serializes Xtream passwords or credential URLs in plaintext', () {
      const password = 'cloud-plain-password';
      const payload = CloudSyncPayload(
        playlists: [
          CloudPlaylistEntry(
            name: 'Xtream Casa',
            type: PlaylistType.xtream,
            urlOrPath: 'http://xt.example:8080/get.php?username=alice&password=cloud-plain-password',
            epgUrl: 'http://xt.example:8080/xmltv.php?username=alice&password=cloud-plain-password',
            xtreamServerUrl: 'http://xt.example:8080',
            xtreamUsername: 'alice',
            xtreamPassword: password,
            userAgent: 'VLC/3.0',
          ),
        ],
        favoriteChannels: [
          CloudChannelRef(
            streamUrl:
                'http://xt.example:8080/live/alice/cloud-plain-password/101.ts',
            normalizedName: 'la1',
            name: 'La 1',
          ),
        ],
        vodProgress: [
          CloudVodProgress(
            contentType: 'movie',
            streamUrl: 'http://xt.example:8080/movie/alice/cloud-plain-password/55.mkv',
            normalizedTitle: 'dune',
            resumePositionSec: 10,
            durationSec: 100,
            lastWatchedMs: 1,
          ),
        ],
      );

      expect(
        payload.playlists.single.toJson().containsKey('xtream_password'),
        isFalse,
      );
      expect(
        payload.playlists.single.toJson().values.contains(password),
        isFalse,
      );

      final row = payload.toSupabaseRow('user-abc');
      final encoded = jsonEncode(row);
      expect(encoded.contains(password), isFalse);
      expect(encoded.contains('xtream_password'), isTrue);

      final decoded = CloudSyncPayload.fromSupabaseRow(
        jsonDecode(encoded) as Map<String, dynamic>,
      );
      expect(decoded.playlists.single.xtreamPassword, password);
      expect(decoded.playlists.single.urlOrPath, contains(password));
      expect(decoded.favoriteChannels.single.streamUrl, contains(password));
      expect(decoded.vodProgress.single.streamUrl, contains(password));
    });

    test('fromSupabaseRow still accepts legacy plaintext password rows', () {
      final decoded = CloudSyncPayload.fromSupabaseRow({
        'user_id': 'user-abc',
        'playlists': [
          {
            'name': 'Legacy',
            'type': 'xtream',
            'url_or_path': 'http://xt.example:8080',
            'xtream_server_url': 'http://xt.example:8080',
            'xtream_username': 'alice',
            'xtream_password': 'legacy-cloud-secret',
            'user_agent': 'VLC/3.0',
          },
        ],
      });
      expect(decoded.playlists.single.xtreamPassword, 'legacy-cloud-secret');
    });

    test('credential codec detects Xtream password query and path secrets', () {
      expect(
        XtreamCredentialCodec.containsCredentials(
          'http://host/get.php?username=u&password=p',
        ),
        isTrue,
      );
      expect(
        XtreamCredentialCodec.containsCredentials('http://host/live/u/p/12.ts'),
        isTrue,
      );
      expect(
        XtreamCredentialCodec.containsCredentials('https://cdn.example/a.m3u8'),
        isFalse,
      );
    });
  });
}
