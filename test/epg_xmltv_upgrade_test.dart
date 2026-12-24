import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/core/utils/epg_channel_matcher.dart';
import 'package:kroma_tv/core/utils/epg_url_utils.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/epg_update_status.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/parsers/m3u_parser.dart';
import 'package:kroma_tv/data/parsers/xmltv_parser.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/epg_http_client.dart';

Uint8List _gzip(String xml) =>
    Uint8List.fromList(GZipCodec().encode(utf8.encode(xml)));

String _xmltvStamp(DateTime utc, {String offset = '+0000'}) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}'
      '${two(utc.month)}${two(utc.day)}'
      '${two(utc.hour)}${two(utc.minute)}${two(utc.second)} $offset';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. url-tvg / x-tvg-url detection', () {
    test('reads a single url-tvg from the #EXTM3U header', () {
      const m3u = '''
#EXTM3U url-tvg="https://epg.example/guide.xml.gz"
#EXTINF:-1 tvg-id="La 1 HD",LA 1 FHD
https://stream.example/la1.m3u8
''';
      final parsed = M3uParser.parseSync(m3u, playlistId: 1);
      expect(parsed.detectedEpgUrls, ['https://epg.example/guide.xml.gz']);
    });

    test('reads x-tvg-url and splits comma-separated URLs', () {
      const header =
          '#EXTM3U x-tvg-url="https://a.example/epg.xml,https://b.example/epg.xml.gz"';
      expect(EpgUrlUtils.extractFromExtM3uLine(header), [
        'https://a.example/epg.xml',
        'https://b.example/epg.xml.gz',
      ]);
    });

    test('splits space-separated url-tvg values', () {
      const header =
          '#EXTM3U url-tvg="https://a.example/one.xml https://b.example/two.xml"';
      expect(EpgUrlUtils.extractFromExtM3uLine(header), [
        'https://a.example/one.xml',
        'https://b.example/two.xml',
      ]);
    });

    test('collects both url-tvg and x-tvg-url without duplicates', () {
      const header =
          '#EXTM3U url-tvg="https://a.example/epg.xml" x-tvg-url="https://a.example/epg.xml, https://c.example/epg.xml"';
      expect(EpgUrlUtils.extractFromExtM3uLine(header), [
        'https://a.example/epg.xml',
        'https://c.example/epg.xml',
      ]);
    });
  });

  group('2. HTTP redirects and GZIP magic-byte detection', () {
    test(
      'follows 301/302/307/308 and detects gzip from magic bytes only',
      () async {
        final gz = _gzip('<tv></tv>');
        final hops = <String>[];
        final client = EpgHttpClient(
          timeout: const Duration(seconds: 60),
          client: MockClient((request) async {
            hops.add('${request.method} ${request.url}');
            final path = request.url.path;
            if (path == '/dropbox/file') {
              return http.Response(
                '',
                301,
                headers: {'location': 'https://dl.example/hop2'},
              );
            }
            if (path == '/hop2') {
              return http.Response('', 302, headers: {'location': '/hop3'});
            }
            if (path == '/hop3') {
              return http.Response('', 307, headers: {'location': '/hop4'});
            }
            if (path == '/hop4') {
              return http.Response(
                '',
                308,
                headers: {'location': '/file?dl=1'},
              );
            }
            return http.Response.bytes(
              gz,
              200,
              headers: {'content-type': 'application/binary'},
            );
          }),
        );
        addTearDown(client.close);

        final result = await client.download(
          'https://www.dropbox.com/dropbox/file?dl=1',
        );

        expect(hops, hasLength(5));
        expect(result.statusCode, 200);
        expect(result.redirectCount, 4);
        expect(result.finalUri.path, '/file');
        expect(result.finalUri.queryParameters['dl'], '1');
        expect(result.gzipDetected, isTrue);
        expect(result.bytes[0], 0x1F);
        expect(result.bytes[1], 0x8B);
        expect(EpgHttpClient.isGzipMagic(result.bytes), isTrue);
      },
    );

    test(
      'does not treat a .gz URL or gzip Content-Type as gzip without magic',
      () async {
        final client = EpgHttpClient(
          client: MockClient((request) async {
            return http.Response(
              '<tv></tv>',
              200,
              headers: {'content-type': 'application/gzip'},
            );
          }),
        );
        addTearDown(client.close);
        final result = await client.download('https://cdn.example/epg.xml.gz');
        expect(result.gzipDetected, isFalse);
        expect(EpgHttpClient.isGzipMagic(result.bytes), isFalse);
      },
    );

    test('rewrites Dropbox share links to dl=1', () {
      final uri = EpgUrlUtils.prepareDownloadUri(
        Uri.parse('https://www.dropbox.com/s/abc/guia.xml.gz?dl=0'),
      );
      expect(uri.queryParameters['dl'], '1');
    });
  });

  group('3. Streaming XMLTV parse, time window, and M3U channel filter', () {
    test(
      'streams gzip XMLTV, keeps -2h..+3d, and drops unmatched channels',
      () async {
        final now = DateTime.utc(2026, 12, 24, 12, 0, 0);
        final xml =
            '''
<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="La 1 HD"><display-name>La 1 HD</display-name></channel>
  <channel id="Other HD"><display-name>Other HD</display-name></channel>
  <programme start="${_xmltvStamp(now.subtract(const Duration(hours: 3)))}" stop="${_xmltvStamp(now.subtract(const Duration(hours: 2, minutes: 5)))}" channel="La 1 HD">
    <title>Too old</title>
  </programme>
  <programme start="${_xmltvStamp(now.subtract(const Duration(minutes: 30)))}" stop="${_xmltvStamp(now.add(const Duration(minutes: 30)))}" channel="La 1 HD">
    <title>Ahora</title>
  </programme>
  <programme start="${_xmltvStamp(now.add(const Duration(days: 2)))}" stop="${_xmltvStamp(now.add(const Duration(days: 2, hours: 1)))}" channel="La 1 HD">
    <title>Dentro de 2 dias</title>
  </programme>
  <programme start="${_xmltvStamp(now.add(const Duration(days: 3, hours: 1)))}" stop="${_xmltvStamp(now.add(const Duration(days: 3, hours: 2)))}" channel="La 1 HD">
    <title>Too far</title>
  </programme>
  <programme start="${_xmltvStamp(now)}" stop="${_xmltvStamp(now.add(const Duration(hours: 1)))}" channel="Other HD">
    <title>Unmatched channel</title>
  </programme>
</tv>
''';
        final parsed = await XmltvParser.parseBytesAsync(
          _gzip(xml),
          playlistChannels: const [
            EpgPlaylistChannelHint(tvgId: 'La 1 HD', displayName: 'LA 1 FHD'),
          ],
          nowUtc: now,
        );

        expect(parsed.programs.map((p) => p.title), [
          'Ahora',
          'Dentro de 2 dias',
        ]);
        expect(
          parsed.programs.every((p) => p.epgChannelId == 'La 1 HD'),
          isTrue,
        );
      },
    );

    test('parseFileAsync streams a gzip file without a .gz suffix', () async {
      final now = DateTime.now().toUtc();
      final xml =
          '''
<tv>
  <channel id="La 1 HD"><display-name>La 1 HD</display-name></channel>
  <programme start="${_xmltvStamp(now)}" stop="${_xmltvStamp(now.add(const Duration(hours: 1)))}" channel="La 1 HD">
    <title>Fichero</title>
  </programme>
</tv>
''';
      final file = File(
        '${Directory.systemTemp.path}/kroma_epg_fixture_${now.microsecondsSinceEpoch}.bin',
      );
      await file.writeAsBytes(_gzip(xml), flush: true);
      addTearDown(() async {
        if (await file.exists()) await file.delete();
      });

      final parsed = await XmltvParser.parseFileAsync(file.path, nowUtc: now);
      expect(parsed.programs.single.title, 'Fichero');
    });
  });

  group('4. SQLite cache persistence and last update status', () {
    test(
      'persists programmes and does not need a second download to read them',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);

        final playlistId = await db.insertPlaylist(
          const PlaylistSource(
            name: 'Lista',
            type: PlaylistType.m3uUrl,
            urlOrPath: 'https://example/lista.m3u',
            epgUrl: 'https://example/epg.xml',
          ),
        );
        await db.replacePlaylistChannels(playlistId, [
          Channel(
            playlistId: playlistId,
            channelNumber: 1,
            name: 'LA 1 FHD',
            normalizedName: 'la1',
            streamUrl: 'https://stream/la1',
            groupName: 'General',
            tvgId: 'La 1 HD',
          ),
        ]);

        final now = DateTime.now().toUtc();
        await db.replaceEpgData(
          [
            EpgProgram(
              epgChannelId: 'La 1 HD',
              normalizedChannelKey: 'la1',
              title: 'Telediario',
              startUtcMs: now.millisecondsSinceEpoch - 60000,
              endUtcMs: now.millisecondsSinceEpoch + 60000,
            ),
          ],
          {'la 1 hd': 'La 1 HD'},
        );
        await db.saveEpgUpdateStatus(
          EpgUpdateStatus(
            lastUpdatedMs: now.millisecondsSinceEpoch,
            success: true,
            summary: '1 programas · 1 canales · 1/1 fuentes',
            programCount: 1,
            urlCount: 1,
          ),
        );

        // Simulated cold start: read cache only.
        expect(await db.getEpgProgramCount(), 1);
        final status = await db.getEpgUpdateStatus();
        expect(status.success, isTrue);
        expect(status.programCount, 1);
        expect(status.displayLine, contains('1 programas'));
      },
    );

    test('stores the exact error message when a refresh fails', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final repo = IptvRepository(
        db: db,
        epgHttpClient: MockClient((request) async {
          return http.Response('nope', 503);
        }),
      );

      await expectLater(
        repo.syncEpgUrl('https://epg.example/missing.xml'),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('HTTP 503'),
          ),
        ),
      );

      final status = await repo.getEpgUpdateStatus();
      expect(status.success, isFalse);
      expect(status.errorMessage, contains('HTTP 503'));
      expect(status.displayLine, contains('HTTP 503'));
    });
  });

  group('5. 3-tier UTF-8 channel matching', () {
    test('matches exact ids with spaces, plus signs, and accents', () {
      expect(
        EpgChannelMatcher.resolve(
          tvgId: 'La 1 HD',
          displayName: 'LA 1 FHD',
          exactIdToChannelId: const {'La 1 HD': 'La 1 HD'},
          normalizedToChannelId: const {},
        ),
        'La 1 HD',
      );
      expect(
        EpgChannelMatcher.resolve(
          tvgId: 'M+ Estrenos HD',
          displayName: 'M+ Estrenos',
          exactIdToChannelId: const {'M+ Estrenos HD': 'M+ Estrenos HD'},
          normalizedToChannelId: const {},
        ),
        'M+ Estrenos HD',
      );
      expect(
        EpgChannelMatcher.resolve(
          tvgId: 'M+ Cine Español',
          displayName: 'M+ Cine Español',
          exactIdToChannelId: const {'M+ Cine Español': 'M+ Cine Español'},
          normalizedToChannelId: const {},
        ),
        'M+ Cine Español',
      );
    });

    test('falls back to normalized tvg-id and display-name', () {
      expect(EpgChannelMatcher.normalize('M+ Cine Español'), 'm+ cine espanol');
      expect(
        EpgChannelMatcher.resolve(
          tvgId: 'm+ cine español',
          displayName: 'Ignored',
          exactIdToChannelId: const {},
          normalizedToChannelId: const {'m+ cine espanol': 'M+ Cine Español'},
        ),
        'M+ Cine Español',
      );
      expect(
        EpgChannelMatcher.resolve(
          tvgId: null,
          displayName: 'LA 1 FHD',
          exactIdToChannelId: const {},
          normalizedToChannelId: const {'la 1 fhd': 'La 1 HD'},
        ),
        'La 1 HD',
      );
    });

    test(
      'lookupLiveProgram uses the 3-tier order against SQLite maps',
      () async {
        final db = await AppDatabase.openInMemoryForTesting();
        addTearDown(db.closeForTesting);
        final now = DateTime.now().toUtc();
        await db.replaceEpgData(
          [
            EpgProgram(
              epgChannelId: 'La 1 HD',
              normalizedChannelKey: 'la1',
              title: 'Ahora La 1',
              startUtcMs: now.millisecondsSinceEpoch - 1000,
              endUtcMs: now.millisecondsSinceEpoch + 60000,
            ),
            EpgProgram(
              epgChannelId: 'M+ Estrenos HD',
              normalizedChannelKey: 'mestrenos',
              title: 'Ahora Estrenos',
              startUtcMs: now.millisecondsSinceEpoch - 1000,
              endUtcMs: now.millisecondsSinceEpoch + 60000,
            ),
            EpgProgram(
              epgChannelId: 'cine-es',
              normalizedChannelKey: 'mcineespanol',
              title: 'Ahora Cine',
              startUtcMs: now.millisecondsSinceEpoch - 1000,
              endUtcMs: now.millisecondsSinceEpoch + 60000,
            ),
          ],
          {
            'la 1 hd': 'La 1 HD',
            'la 1 fhd': 'La 1 HD',
            'm+ estrenos hd': 'M+ Estrenos HD',
            'm+ cine espanol': 'cine-es',
          },
        );

        final nowMap = await db.getNowPlayingMap();
        expect(
          AppDatabase.lookupLiveProgram(
            const Channel(
              playlistId: 1,
              channelNumber: 1,
              name: 'LA 1 FHD',
              normalizedName: 'la1',
              streamUrl: 'http://x',
              groupName: 'General',
              tvgId: 'La 1 HD',
            ),
            nowMap,
          )?.title,
          'Ahora La 1',
        );
        expect(
          AppDatabase.lookupLiveProgram(
            const Channel(
              playlistId: 1,
              channelNumber: 2,
              name: 'M+ Estrenos',
              normalizedName: 'mestrenos',
              streamUrl: 'http://x',
              groupName: 'General',
              tvgId: 'M+ Estrenos HD',
            ),
            nowMap,
          )?.title,
          'Ahora Estrenos',
        );
        expect(
          AppDatabase.lookupLiveProgram(
            const Channel(
              playlistId: 1,
              channelNumber: 3,
              name: 'M+ Cine Español',
              normalizedName: 'mcineespanol',
              streamUrl: 'http://x',
              groupName: 'General',
              tvgId: 'm+ cine español',
            ),
            nowMap,
          )?.title,
          'Ahora Cine',
        );
        expect(
          AppDatabase.lookupLiveProgram(
            const Channel(
              playlistId: 1,
              channelNumber: 4,
              name: 'LA 1 FHD',
              normalizedName: 'la1fhd',
              streamUrl: 'http://x',
              groupName: 'General',
            ),
            nowMap,
          )?.title,
          'Ahora La 1',
        );
      },
    );
  });

  group('6. XMLTV timestamps with timezone offsets', () {
    test('parses YYYYMMDDHHMMSS ±HHMM and converts to local time', () {
      final ms = XmltvParser.parseXmltvTimestamp('20261224124500 +0100');
      expect(ms, DateTime.utc(2026, 12, 24, 11, 45).millisecondsSinceEpoch);

      final local = XmltvParser.parseXmltvTimestampToLocal(
        '20261224124500 +0100',
      );
      expect(local, isNotNull);
      expect(
        local!.millisecondsSinceEpoch,
        DateTime.utc(2026, 12, 24, 11, 45).toLocal().millisecondsSinceEpoch,
      );
    });

    test('treats missing offset and UTC/Z as UTC', () {
      expect(
        XmltvParser.parseXmltvTimestamp('20261224124500'),
        DateTime.utc(2026, 12, 24, 12, 45).millisecondsSinceEpoch,
      );
      expect(
        XmltvParser.parseXmltvTimestamp('20261224124500 UTC'),
        DateTime.utc(2026, 12, 24, 12, 45).millisecondsSinceEpoch,
      );
      expect(
        XmltvParser.parseXmltvTimestamp('20261224124500 +01:00'),
        DateTime.utc(2026, 12, 24, 11, 45).millisecondsSinceEpoch,
      );
    });

    test('currently airing uses local conversion of offset timestamps', () {
      final startMs = XmltvParser.parseXmltvTimestamp('20261224120000 +0100')!;
      final endMs = XmltvParser.parseXmltvTimestamp('20261224130000 +0100')!;
      final program = EpgProgram(
        epgChannelId: 'La 1 HD',
        normalizedChannelKey: 'la1',
        title: 'Telediario',
        startUtcMs: startMs,
        endUtcMs: endMs,
      );
      final duringUtc = DateTime.utc(2026, 12, 24, 11, 30);
      expect(program.isLiveAt(duringUtc.toLocal()), isTrue);
      expect(
        program.startLocal.millisecondsSinceEpoch,
        DateTime.utc(2026, 12, 24, 11, 0).toLocal().millisecondsSinceEpoch,
      );
    });
  });

  group('7. Reviewer hardening: streaming files, cache safety, limits', () {
    String liveXml({String title = 'Ahora'}) {
      final now = DateTime.now().toUtc();
      return '''
<tv>
  <channel id="La 1 HD"><display-name>La 1 HD</display-name></channel>
  <programme start="${_xmltvStamp(now.subtract(const Duration(minutes: 10)))}" stop="${_xmltvStamp(now.add(const Duration(minutes: 50)))}" channel="La 1 HD">
    <title>$title</title>
  </programme>
</tv>
''';
    }

    Future<void> seedCache(AppDatabase db) async {
      final now = DateTime.now().toUtc();
      await db.replaceEpgData(
        [
          EpgProgram(
            epgChannelId: 'La 1 HD',
            normalizedChannelKey: 'la1',
            title: 'Cache previa',
            startUtcMs: now.millisecondsSinceEpoch - 60000,
            endUtcMs: now.millisecondsSinceEpoch + 60000,
          ),
        ],
        {'la 1 hd': 'La 1 HD'},
      );
    }

    List<File> leftoverTempFiles() {
      return Directory.systemTemp
          .listSync()
          .whereType<File>()
          .where((f) => f.uri.pathSegments.last.startsWith('kroma_epg_'))
          .toList();
    }

    test('downloadToTempFile streams to disk and parseFileAsync reads it',
        () async {
      final before = leftoverTempFiles().map((f) => f.path).toSet();
      final client = EpgHttpClient(
        client: MockClient((request) async {
          return http.Response.bytes(
            _gzip(liveXml(title: 'Desde disco')),
            200,
            headers: {'content-type': 'application/binary'},
          );
        }),
      );
      addTearDown(client.close);

      final downloaded = await client.downloadToTempFile(
        'https://www.dropbox.com/s/abc/guia?dl=1',
      );
      addTearDown(() async {
        if (await downloaded.file.exists()) await downloaded.file.delete();
      });

      expect(downloaded.file.existsSync(), isTrue);
      expect(downloaded.gzipDetected, isTrue);
      expect(downloaded.byteCount, greaterThan(2));
      final parsed = await XmltvParser.parseFileAsync(downloaded.file.path);
      expect(parsed.sawTvRoot, isTrue);
      expect(parsed.programs.single.title, 'Desde disco');

      await downloaded.file.delete();
      final after = leftoverTempFiles().map((f) => f.path).toSet();
      expect(after.difference(before), isEmpty);
    });

    test('syncEpgUrl uses temp files and cleans them up', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final before = leftoverTempFiles().map((f) => f.path).toSet();
      final repo = IptvRepository(
        db: db,
        epgHttpClient: MockClient((request) async {
          return http.Response(liveXml(title: 'Sync disco'), 200);
        }),
      );

      final count = await repo.syncEpgUrl('https://epg.example/guide.xml');
      expect(count, 1);
      expect(await db.getEpgProgramCount(), 1);
      final after = leftoverTempFiles().map((f) => f.path).toSet();
      expect(after.difference(before), isEmpty);
    });

    test('partial multi-URL failure preserves cache and exact error', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      await seedCache(db);
      final repo = IptvRepository(
        db: db,
        epgHttpClient: MockClient((request) async {
          if (request.url.path.contains('ok')) {
            return http.Response(liveXml(title: 'Nueva'), 200);
          }
          return http.Response('nope', 503);
        }),
      );

      await expectLater(
        repo.syncEpgUrls(const [
          'https://epg.example/ok.xml',
          'https://epg.example/fail.xml',
        ]),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('HTTP 503'),
          ),
        ),
      );

      expect(await db.getEpgProgramCount(), 1);
      final status = await repo.getEpgUpdateStatus();
      expect(status.success, isFalse);
      expect(status.errorMessage, contains('HTTP 503'));
    });

    test('HTML / non-tv responses keep the existing SQLite cache', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      await seedCache(db);
      final repo = IptvRepository(
        db: db,
        epgHttpClient: MockClient((request) async {
          return http.Response(
            '<html><body>Dropbox preview</body></html>',
            200,
            headers: {'content-type': 'text/html'},
          );
        }),
      );

      await expectLater(
        repo.syncEpgUrl('https://www.dropbox.com/s/abc/guia?dl=1'),
        throwsA(isA<Exception>()),
      );
      expect(await db.getEpgProgramCount(), 1);
      final status = await repo.getEpgUpdateStatus();
      expect(status.success, isFalse);
      expect(status.errorMessage, isNotEmpty);
    });

    test('zero valid programmes keep the existing SQLite cache', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      await seedCache(db);
      final repo = IptvRepository(
        db: db,
        epgHttpClient: MockClient((request) async {
          return http.Response(
            '<tv><channel id="La 1 HD"><display-name>La 1 HD</display-name></channel></tv>',
            200,
          );
        }),
      );

      await expectLater(
        repo.syncEpgUrl('https://epg.example/empty.xml'),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('programas válidos'),
          ),
        ),
      );
      expect(await db.getEpgProgramCount(), 1);
    });

    test('blocks non-HTTP redirect schemes', () async {
      final client = EpgHttpClient(
        client: MockClient((request) async {
          return http.Response(
            '',
            302,
            headers: {'location': 'file:///etc/passwd'},
          );
        }),
      );
      addTearDown(client.close);

      await expectLater(
        client.download('https://epg.example/guide.xml'),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('esquema no permitido'),
          ),
        ),
      );
    });

    test('enforces download and decompressed size limits', () async {
      final client = EpgHttpClient(
        maxDownloadBytes: 16,
        client: MockClient((request) async {
          return http.Response('0123456789abcdefXXXX', 200);
        }),
      );
      addTearDown(client.close);
      await expectLater(
        client.download('https://epg.example/huge.xml'),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('límite'),
          ),
        ),
      );

      final xml = '<tv>${'x' * 200}</tv>';
      final file = File(
        '${Directory.systemTemp.path}/kroma_epg_bomb_${DateTime.now().microsecondsSinceEpoch}.bin',
      );
      await file.writeAsBytes(_gzip(xml), flush: true);
      addTearDown(() async {
        if (await file.exists()) await file.delete();
      });
      await expectLater(
        XmltvParser.parseFileAsync(file.path, maxDecompressedBytes: 32),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('descomprimido supera el límite'),
          ),
        ),
      );
    });

    test(
      'aborts a stalled 200 response with TimeoutException and deletes the temp file',
      () async {
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = _RealHttpOverrides();
        addTearDown(() => HttpOverrides.global = previousOverrides);

        final hang = Completer<void>();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          if (!hang.isCompleted) hang.complete();
          await server.close(force: true);
        });
        server.listen((request) async {
          await request.drain<void>();
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.add(
            utf8.encode(
              'HTTP/1.1 200 OK\r\n'
              'Content-Type: application/binary\r\n'
              'Content-Length: 128\r\n'
              '\r\n',
            ),
          );
          await socket.flush();
          await hang.future;
          socket.destroy();
        });

        final before = leftoverTempFiles().map((f) => f.path).toSet();
        final client = EpgHttpClient(timeout: const Duration(milliseconds: 400));
        addTearDown(client.close);
        final url =
            'http://${server.address.host}:${server.port}/stall.xml';

        final started = DateTime.now();
        await expectLater(
          client.download(url),
          throwsA(isA<TimeoutException>()),
        );
        await expectLater(
          client.downloadToTempFile(url, prefix: 'kroma_epg_stall_'),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          DateTime.now().difference(started),
          lessThan(const Duration(seconds: 5)),
        );

        final after = leftoverTempFiles().map((f) => f.path).toSet();
        expect(after.difference(before), isEmpty);
        final stalled = Directory.systemTemp
            .listSync()
            .whereType<File>()
            .where((f) => f.uri.pathSegments.last.startsWith('kroma_epg_stall_'));
        expect(stalled, isEmpty);
      },
    );
  });
}

class _RealHttpOverrides extends HttpOverrides {}
