import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/sport_event.dart';
import 'package:kroma_tv/data/services/sports_events_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppDatabase open memoization and schema v9', () {
    test('concurrent database getters share one open future', () async {
      final db = await AppDatabase.openLazyInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final opened = await Future.wait([
        db.database,
        db.database,
        db.database,
        db.database,
      ]);
      expect(identical(opened[0], opened[1]), isTrue);
      expect(identical(opened[1], opened[2]), isTrue);
      expect(identical(opened[2], opened[3]), isTrue);

      final version = (await opened.first.rawQuery('PRAGMA user_version'))
          .first['user_version'];
      expect(version, 9);
    });

    test('fresh databases install composite indexes in onCreate', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final raw = await db.database;
      final indexRows = await raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      final names = indexRows.map((r) => r['name'] as String).toSet();
      expect(
        names,
        containsAll([
          'idx_ch_pl_hidden_group',
          'idx_ch_stream_url',
          'idx_vod_stream_url',
          'idx_vod_type_resume',
        ]),
      );
    });

    test('upgrade from v8 creates performance indexes', () async {
      sqfliteFfiInit();
      final raw = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 8,
          singleInstance: false,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE channels (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                playlist_id INTEGER NOT NULL,
                channel_number INTEGER NOT NULL,
                name TEXT NOT NULL,
                normalized_name TEXT NOT NULL,
                stream_url TEXT NOT NULL,
                group_name TEXT NOT NULL,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                is_hidden INTEGER NOT NULL DEFAULT 0,
                last_watched_ms INTEGER
              )
            ''');
            await db.execute('''
              CREATE TABLE epg_programs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                epg_channel_id TEXT NOT NULL,
                normalized_channel_key TEXT NOT NULL,
                title TEXT NOT NULL,
                description TEXT,
                category TEXT,
                start_utc_ms INTEGER NOT NULL,
                end_utc_ms INTEGER NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE vod_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                playlist_id INTEGER NOT NULL,
                content_type TEXT NOT NULL,
                title TEXT NOT NULL,
                clean_title TEXT NOT NULL,
                normalized_title TEXT NOT NULL,
                group_name TEXT NOT NULL,
                stream_url TEXT NOT NULL,
                canonical_genre TEXT NOT NULL DEFAULT 'Otros',
                platform TEXT NOT NULL DEFAULT 'Otros',
                rank_score REAL NOT NULL DEFAULT 5.5,
                season_number INTEGER,
                episode_number INTEGER,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                is_watched INTEGER NOT NULL DEFAULT 0,
                resume_position_sec INTEGER NOT NULL DEFAULT 0,
                last_watched_ms INTEGER
              )
            ''');
          },
        ),
      );
      addTearDown(raw.close);

      final holder = AppDatabase.openLazyInMemoryForTesting();
      final db = await holder;
      addTearDown(db.closeForTesting);
      await db.upgradeSchemaForTesting(raw, 8, 9);
      final indexes = await raw.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'idx_ch_pl_hidden_group'",
      );
      expect(indexes, hasLength(1));
    });
  });

  group('Accent-folded sports EPG search', () {
    test('foldForSearch strips accents used by SQLite ASCII LOWER()', () {
      expect(ChannelNameNormalizer.foldForSearch('FÚTBOL'), 'futbol');
      expect(ChannelNameNormalizer.foldForSearch('Fórmula 1'), 'formula 1');
    });

    test('getSportsEpgWindowMap matches accented football and F1 titles',
        () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);
      final nowUtc = DateTime.now().toUtc();
      await db.replaceEpgData(
        [
          EpgProgram(
            epgChannelId: 'teledeporte.es',
            normalizedChannelKey: 'teledeporte',
            title: 'Liga FÚTBOL femenina',
            category: 'FÚTBOL',
            startUtcMs: nowUtc.millisecondsSinceEpoch,
            endUtcMs:
                nowUtc.add(const Duration(hours: 2)).millisecondsSinceEpoch,
          ),
          EpgProgram(
            epgChannelId: 'daznf1.es',
            normalizedChannelKey: 'daznf1',
            title: 'FÓRMULA 1 GP de España',
            category: 'Motor',
            startUtcMs: nowUtc.millisecondsSinceEpoch,
            endUtcMs:
                nowUtc.add(const Duration(hours: 2)).millisecondsSinceEpoch,
          ),
          EpgProgram(
            epgChannelId: 'la1.es',
            normalizedChannelKey: 'la1',
            title: 'Telediario 2',
            category: 'News',
            startUtcMs: nowUtc.millisecondsSinceEpoch,
            endUtcMs:
                nowUtc.add(const Duration(hours: 1)).millisecondsSinceEpoch,
          ),
        ],
        const {
          'teledeporte': 'teledeporte.es',
          'daznf1': 'daznf1.es',
          'la1': 'la1.es',
        },
      );

      final map = await db.getSportsEpgWindowMap(
        nowUtc.subtract(const Duration(hours: 1)),
        nowUtc.add(const Duration(hours: 24)),
      );
      expect(map.containsKey('teledeporte.es'), isTrue);
      expect(map.containsKey('daznf1.es'), isTrue);
      expect(map.containsKey('la1.es'), isFalse);
    });
  });

  group('Sports logo enrichment cache', () {
    test('does not permanently cache null after a network failure', () async {
      var calls = 0;
      final mock = MockClient((req) async {
        calls++;
        if (calls == 1) {
          throw http.ClientException('offline');
        }
        return http.Response(
          '{"teams":[{"strSport":"Soccer","strBadge":"https://cdn.example/rm.png","strColour1":"#FFFFFF"}]}',
          200,
        );
      });
      final service = SportsEventsService(
        httpClient: mock,
        enableDynamicLogoLookup: true,
      );
      final events = [
        SportEvent(
          id: 'e1',
          sport: SportKind.football,
          source: SportEventSource.espn,
          competition: 'LaLiga',
          title: 'Real Madrid - Sevilla',
          homeTeam: 'Real Madrid',
          awayTeam: 'Sevilla',
          startTimeUtc: DateTime.now().toUtc(),
          status: SportEventStatus.upcoming,
          searchQuery: 'Real Madrid',
        ),
      ];

      final first = await service.enrichMissingLogosDynamically(events);
      expect(first.single.homeLogoUrl, isNull);

      final second = await service.enrichMissingLogosDynamically(events);
      expect(second.single.homeLogoUrl, 'https://cdn.example/rm.png');
      expect(calls, greaterThan(1));
    });
  });
}
