import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/epg_channel_matcher.dart';
import '../../core/utils/secret_box.dart';
import '../../core/utils/xtream_credential_codec.dart';
import '../models/channel.dart';
import '../models/cloud_sync_payload.dart';
import '../models/epg_program.dart';
import '../models/epg_update_status.dart';
import '../models/playlist_source.dart';
import '../models/subtitle_settings.dart';
import '../models/vod_audio_subtitle_pref.dart';
import '../models/vod_item.dart';
import '../parsers/m3u_parser.dart';
import '../services/episode_segments_service.dart';
import '../services/latest_releases_popularity_service.dart';
import '../services/vod_taxonomy.dart';

class SearchHit {
  final Channel channel;
  final EpgProgram? matchedProgram;

  const SearchHit({required this.channel, this.matchedProgram});
}

class UnifiedSearchResults {
  final List<SearchHit> liveHits;
  final List<VodItem> movies;
  final List<SeriesSummary> series;
  final List<PersonShelfCard> people;

  const UnifiedSearchResults({
    this.liveHits = const [],
    this.movies = const [],
    this.series = const [],
    this.people = const [],
  });

  bool get isEmpty =>
      liveHits.isEmpty && movies.isEmpty && series.isEmpty && people.isEmpty;
}

class AppDatabase {
  AppDatabase._([this._db]);
  static final AppDatabase instance = AppDatabase._();

  Database? _db;
  Future<Database>? _openFuture;
  bool _memoryForTesting = false;
  List<({String norm, String cid})>? _epgAliasesCache;
  int _epgAliasesEpoch = 0;

  /// Test hook that pauses an in-flight alias cache fill so a concurrent
  /// [replaceEpgData] can land first.
  @visibleForTesting
  Future<void> Function()? debugBeforeEpgAliasCacheWrite;

  @visibleForTesting
  void debugClearEpgAliasesCache() {
    _epgAliasesCache = null;
  }

  @visibleForTesting
  List<({String norm, String cid})>? get debugEpgAliasesCache =>
      _epgAliasesCache;

  /// Creates an isolated in-memory database with the full production schema
  /// for deterministic unit tests (never touches the user's local DB file).
  static Future<AppDatabase> openInMemoryForTesting() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 9,
        singleInstance: false,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, version) async {
          final temp = AppDatabase._(db);
          await temp._createBaseSchema(db);
        },
        onOpen: (db) async {
          final temp = AppDatabase._(db);
          await temp._ensureSupplementaryIndexesIfMissing(db);
          await temp._backfillXtreamSeriesIds(db);
          await temp._migratePlaylistSecrets(db);
        },
      ),
    );
    return AppDatabase._(db);
  }

  /// Lazy in-memory opener used to assert concurrent [database] callers share
  /// a single [_openFuture].
  static Future<AppDatabase> openLazyInMemoryForTesting() async {
    sqfliteFfiInit();
    final instance = AppDatabase._();
    instance._memoryForTesting = true;
    return instance;
  }

  Future<void> closeForTesting() async {
    await _db?.close();
    _db = null;
    _openFuture = null;
    _epgAliasesCache = null;
    _epgAliasesEpoch = 0;
    debugBeforeEpgAliasCacheWrite = null;
  }

  Future<Database> get database {
    final existing = _db;
    if (existing != null) return Future<Database>.value(existing);
    return _openFuture ??= _openAndMemoize();
  }

  Future<Database> _openAndMemoize() async {
    try {
      final opened = await _open();
      _db = opened;
      return opened;
    } catch (e, st) {
      _openFuture = null;
      AppLog.swallowed('AppDatabase open failed', e, st);
      rethrow;
    }
  }

  Future<Database> _open() async {
    if (_memoryForTesting) {
      return databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onConfigure: (db) async {
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (db, version) async {
            final temp = AppDatabase._(db);
            await temp._createBaseSchema(db);
          },
          onOpen: (db) async {
            final temp = AppDatabase._(db);
            await temp._ensureSupplementaryIndexesIfMissing(db);
            await temp._backfillXtreamSeriesIds(db);
            await temp._migratePlaylistSecrets(db);
          },
        ),
      );
    }

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final supportDir = await getApplicationSupportDirectory();
    await Directory(supportDir.path).create(recursive: true);
    final dbPath = p.join(supportDir.path, 'kroma_tv_v1.db');

    return openDatabase(
      dbPath,
      version: 9,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA journal_mode = WAL');
        await db.execute('PRAGMA synchronous = NORMAL');
        await db.execute('PRAGMA temp_store = MEMORY');
        await db.execute('PRAGMA cache_size = -16000');
        await db.execute('PRAGMA busy_timeout = 5000');
        final mmapBytes = Platform.isAndroid ? 16777216 : 67108864;
        await db.rawQuery('PRAGMA mmap_size = $mmapBytes');
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createBaseSchema(db);
      },
      onOpen: (db) async {
        await _ensureSupplementaryIndexesIfMissing(db);
        await _backfillXtreamSeriesIds(db);
        await _migratePlaylistSecrets(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        await _upgradeSchema(db, oldVersion, newVersion);
      },
    );
  }

  /// Test hook for exercising schema upgrades without a production file DB.
  Future<void> upgradeSchemaForTesting(
    Database db,
    int oldVersion,
    int newVersion,
  ) {
    return _upgradeSchema(db, oldVersion, newVersion);
  }

  Future<void> _upgradeSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (newVersion < oldVersion) return;
        if (oldVersion < 2) {
          await _createVodSchema(db);
          await _migrateExistingChannelsToVod(db);
        }
        if (oldVersion < 3) {
          await _safeAddColumn(db, 'playlists', 'xtream_server_url TEXT');
          await _safeAddColumn(db, 'vod_items', 'xtream_vod_id TEXT');
          await _safeAddColumn(db, 'vod_items', 'xtream_series_id TEXT');
        }
        if (oldVersion < 4) {
          await _safeAddColumn(
            db,
            'vod_items',
            "platform TEXT NOT NULL DEFAULT 'Otros'",
          );
          await _safeAddColumn(
            db,
            'vod_items',
            "canonical_genre TEXT NOT NULL DEFAULT 'Otros'",
          );
          await _safeAddColumn(db, 'vod_items', 'imdb_rating REAL');
          await _safeAddColumn(db, 'vod_items', 'letterboxd_rating REAL');
          await _safeAddColumn(db, 'vod_items', 'tmdb_rating REAL');
          await _safeAddColumn(
            db,
            'vod_items',
            'vote_count INTEGER NOT NULL DEFAULT 0',
          );
          await _safeAddColumn(
            db,
            'vod_items',
            'rank_score REAL NOT NULL DEFAULT 5.5',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_vod_rank ON vod_items(content_type, rank_score DESC)',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_vod_platform ON vod_items(content_type, platform)',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_vod_genre ON vod_items(content_type, canonical_genre)',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_vod_year ON vod_items(content_type, year)',
          );
          await _backfillVodTaxonomy(db);
        }
        if (oldVersion < 5) {
          await _safeAddColumn(db, 'vod_items', 'cast_names TEXT');
          await _safeAddColumn(db, 'vod_items', 'director TEXT');
        }
        if (oldVersion < 6) {
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_vod_type_norm ON vod_items(content_type, normalized_title)',
          );
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_vod_type_pl_rank ON vod_items(content_type, playlist_id, rank_score DESC)',
          );
        }
        if (oldVersion < 7) {
          await _safeAddColumn(
            db,
            'vod_items',
            'is_watched INTEGER NOT NULL DEFAULT 0',
          );
          await _createSeriesAudioPrefsTable(db);
          await _createEpisodeSegmentsCacheTable(db);
        }
        if (oldVersion < 8) {
          await _createSettingsTable(db);
        }
        if (oldVersion < 9) {
          await _ensurePerformanceIndexes(db);
        }
  }

  Future<void> _createBaseSchema(Database db) async {
    await db.execute('''
      CREATE TABLE playlists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        url_or_path TEXT NOT NULL,
        epg_url TEXT,
        xtream_server_url TEXT,
        xtream_username TEXT,
        xtream_password TEXT,
        user_agent TEXT NOT NULL,
        epg_offset_minutes INTEGER NOT NULL DEFAULT 0,
        last_updated_ms INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE channels (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        playlist_id INTEGER NOT NULL,
        channel_number INTEGER NOT NULL,
        name TEXT NOT NULL,
        normalized_name TEXT NOT NULL,
        stream_url TEXT NOT NULL,
        logo_url TEXT,
        group_name TEXT NOT NULL,
        tvg_id TEXT,
        tvg_name TEXT,
        user_agent TEXT,
        referrer TEXT,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        is_hidden INTEGER NOT NULL DEFAULT 0,
        last_watched_ms INTEGER,
        quality_preset_override TEXT,
        FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE hidden_groups (
        group_name TEXT PRIMARY KEY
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
      CREATE TABLE epg_channel_aliases (
        normalized_name TEXT PRIMARY KEY,
        epg_channel_id TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_ch_group ON channels(group_name, channel_number)',
    );
    await db.execute('CREATE INDEX idx_ch_playlist ON channels(playlist_id)');
    await db.execute('CREATE INDEX idx_ch_fav ON channels(is_favorite)');
    await db.execute(
      'CREATE INDEX idx_ch_recent ON channels(last_watched_ms DESC)',
    );
    await db.execute('CREATE INDEX idx_ch_norm ON channels(normalized_name)');
    await db.execute(
      'CREATE INDEX idx_epg_id_time ON epg_programs(epg_channel_id, start_utc_ms, end_utc_ms)',
    );
    await db.execute(
      'CREATE INDEX idx_epg_norm_time ON epg_programs(normalized_channel_key, start_utc_ms, end_utc_ms)',
    );
    await db.execute(
      'CREATE INDEX idx_epg_time_window ON epg_programs(start_utc_ms, end_utc_ms)',
    );

    await _createVodSchema(db);
    await _ensurePerformanceIndexes(db);
  }

  /// Idempotent composite indexes created in [onCreate] and schema v9 upgrades.
  Future<void> _ensurePerformanceIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ch_pl_hidden_group ON channels(playlist_id, is_hidden, group_name, channel_number)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ch_pl_hidden_num ON channels(playlist_id, is_hidden, channel_number, name COLLATE NOCASE)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ch_pl_norm ON channels(playlist_id, normalized_name, is_hidden)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ch_stream_url ON channels(stream_url)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_epg_end_start ON epg_programs(end_utc_ms, start_utc_ms)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_stream_url ON vod_items(stream_url)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_norm ON vod_items(content_type, normalized_title)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_se ON vod_items(content_type, season_number, episode_number)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_fav_partial ON vod_items(is_favorite) WHERE is_favorite = 1',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_watched_partial ON vod_items(last_watched_ms DESC) WHERE last_watched_ms IS NOT NULL',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_genre_rank ON vod_items(content_type, canonical_genre, rank_score DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_pl_genre_rank ON vod_items(content_type, playlist_id, canonical_genre, rank_score DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_pl_platform_rank ON vod_items(content_type, playlist_id, platform, rank_score DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_resume ON vod_items(content_type, is_watched, resume_position_sec, last_watched_ms DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_platform_rank ON vod_items(content_type, platform, rank_score DESC)',
    );
    if (await _tableHasColumn(db, 'channels', 'tvg_id')) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_ch_tvg_id ON channels(tvg_id) WHERE tvg_id IS NOT NULL',
      );
    }
  }

  Future<bool> _tableHasColumn(
    Database db,
    String table,
    String column,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    return cols.any((r) => r['name'] == column);
  }

  /// Installs supplementary non-breaking indexes on existing v9 databases
  /// without bumping `user_version` or acquiring a write lock on normal launches.
  Future<void> _ensureSupplementaryIndexesIfMissing(Database db) async {
    final existing = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index' AND name IN ('idx_ch_tvg_id', 'idx_vod_type_platform_rank')",
    );
    if (existing.length >= 2) return;
    final names = existing.map((r) => r['name'] as String).toSet();
    if (!names.contains('idx_ch_tvg_id') &&
        await _tableHasColumn(db, 'channels', 'tvg_id')) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_ch_tvg_id ON channels(tvg_id) WHERE tvg_id IS NOT NULL',
      );
    }
    if (!names.contains('idx_vod_type_platform_rank')) {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_vod_type_platform_rank ON vod_items(content_type, platform, rank_score DESC)',
      );
    }
  }

  Future<void> _backfillVodTaxonomy(Database db) async {
    final rows = await db.query(
      'vod_items',
      columns: [
        'id',
        'clean_title',
        'series_name',
        'group_name',
        'genres',
        'rating',
        'year',
        'poster_url',
      ],
    );
    if (rows.isEmpty) return;

    await db.transaction((txn) async {
      const chunk = 1500;
      for (var i = 0; i < rows.length; i += chunk) {
        final end = (i + chunk < rows.length) ? i + chunk : rows.length;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          final r = rows[j];
          final id = r['id'] as int?;
          if (id == null) continue;
          final rawGroup = (r['group_name'] as String?) ?? 'VOD';
          final fixedGroup = VodTaxonomy.repairMojibake(rawGroup);
          final apiGenres = r['genres'] as String?;
          final titleForRank =
              (r['series_name'] as String?) ??
              (r['clean_title'] as String?) ??
              '';
          final tmdb = (r['rating'] as num?)?.toDouble();
          final year = r['year'] as int?;
          final poster = r['poster_url'] as String?;

          final platform = VodTaxonomy.extractPlatform(fixedGroup);
          final genre = VodTaxonomy.extractCanonicalGenre(
            fixedGroup,
            apiGenres: apiGenres,
          );
          final rank = VodTaxonomy.computeRankScore(
            cleanTitle: titleForRank,
            rawGroup: fixedGroup,
            tmdbRating: tmdb,
            year: year,
            hasPoster: poster != null && poster.startsWith('http'),
          );

          batch.update(
            'vod_items',
            {
              'group_name': fixedGroup,
              'platform': platform,
              'canonical_genre': genre,
              'tmdb_rating': tmdb,
              'rank_score': rank,
              'metadata_fetched': 0,
            },
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        await batch.commit(noResult: true);
      }
    });
  }

  /// Backfills legacy Xtream series rows whose `xtream_series_id` is NULL/empty
  /// by deriving it from the `xtream-series://<id>` placeholder stream URL.
  Future<int> backfillXtreamSeriesIds() async {
    final db = await database;
    return _backfillXtreamSeriesIds(db);
  }

  Future<int> _backfillXtreamSeriesIds(Database db) async {
    // Fast indexed read-only probe via idx_vod_stream_url range scan so normal
    // app launches never scan the entire series table or acquire a write lock.
    final probe = await db.rawQuery('''
      SELECT 1 FROM vod_items
      WHERE stream_url >= 'xtream-series://' AND stream_url < 'xtream-series:/0'
        AND content_type = 'series'
        AND (xtream_series_id IS NULL OR xtream_series_id = '')
      LIMIT 1
      ''');
    if (probe.isEmpty) return 0;

    return db.rawUpdate(
      '''
      UPDATE vod_items
      SET xtream_series_id = TRIM(SUBSTR(stream_url, ?))
      WHERE stream_url >= 'xtream-series://' AND stream_url < 'xtream-series:/0'
        AND content_type = 'series'
        AND (xtream_series_id IS NULL OR TRIM(xtream_series_id) = '')
        AND LENGTH(TRIM(SUBSTR(stream_url, ?))) > 0
      ''',
      [xtreamSeriesUrlPrefix.length + 1, xtreamSeriesUrlPrefix.length + 1],
    );
  }

  Future<void> _safeAddColumn(Database db, String table, String colDef) async {
    try {
      await db.execute('ALTER TABLE $table ADD COLUMN $colDef');
    } catch (e) {
      // Expected when re-running additive migrations on an already-upgraded DB.
      AppLog.debug(
        'lib/data/db/app_database.dart: column already present ($e)',
      );
    }
  }

  Future<void> _createVodSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vod_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        playlist_id INTEGER NOT NULL,
        content_type TEXT NOT NULL,
        title TEXT NOT NULL,
        clean_title TEXT NOT NULL,
        normalized_title TEXT NOT NULL,
        group_name TEXT NOT NULL,
        platform TEXT NOT NULL DEFAULT 'Otros',
        canonical_genre TEXT NOT NULL DEFAULT 'Otros',
        stream_url TEXT NOT NULL,
        poster_url TEXT,
        backdrop_url TEXT,
        year INTEGER,
        rating REAL,
        rating_source TEXT,
        imdb_rating REAL,
        letterboxd_rating REAL,
        tmdb_rating REAL,
        vote_count INTEGER NOT NULL DEFAULT 0,
        rank_score REAL NOT NULL DEFAULT 5.5,
        plot TEXT,
        genres TEXT,
        cast_names TEXT,
        director TEXT,
        runtime TEXT,
        imdb_id TEXT,
        xtream_vod_id TEXT,
        xtream_series_id TEXT,
        series_name TEXT,
        season_number INTEGER,
        episode_number INTEGER,
        user_agent TEXT,
        referrer TEXT,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        is_watched INTEGER NOT NULL DEFAULT 0,
        resume_position_sec INTEGER NOT NULL DEFAULT 0,
        duration_sec INTEGER NOT NULL DEFAULT 0,
        last_watched_ms INTEGER,
        metadata_fetched INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_group ON vod_items(content_type, group_name)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_series ON vod_items(content_type, series_name, season_number, episode_number)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_rating ON vod_items(content_type, rating DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_fav ON vod_items(content_type, is_favorite)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_recent ON vod_items(content_type, last_watched_ms DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_playlist ON vod_items(playlist_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_rank ON vod_items(content_type, rank_score DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_platform ON vod_items(content_type, platform)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_genre ON vod_items(content_type, canonical_genre)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_year ON vod_items(content_type, year)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_norm ON vod_items(content_type, normalized_title)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vod_type_pl_rank ON vod_items(content_type, playlist_id, rank_score DESC)',
    );
    await _createSeriesAudioPrefsTable(db);
    await _createEpisodeSegmentsCacheTable(db);
    await _createSettingsTable(db);
  }

  Future<void> _createSeriesAudioPrefsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS series_audio_prefs (
        series_key TEXT PRIMARY KEY,
        series_name TEXT NOT NULL,
        preset TEXT,
        audio_lang TEXT,
        audio_label TEXT,
        subtitle_lang TEXT,
        subtitle_label TEXT,
        subtitle_disabled INTEGER NOT NULL DEFAULT 0,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _createEpisodeSegmentsCacheTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS episode_segments_cache (
        cache_key TEXT PRIMARY KEY,
        intro_start_ms INTEGER,
        intro_end_ms INTEGER,
        outro_start_ms INTEGER,
        outro_end_ms INTEGER,
        source TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      )
    ''');
  }

  static const String _pendingCloudVodProgressKey =
      'cloud_pending_vod_progress_v1';

  static String _normalizedSeriesKeyOfProgress(CloudVodProgress p) {
    final norm = p.normalizedTitle.trim();
    if (norm.isNotEmpty) return norm;
    return ChannelNameNormalizer.normalize(p.seriesName ?? '');
  }

  static bool _pendingProgressMatchesSeries(
    CloudVodProgress p,
    String targetSeriesNorm,
  ) {
    if (targetSeriesNorm.isEmpty) return false;
    if (p.normalizedTitle.trim() == targetSeriesNorm) return true;
    final sn = ChannelNameNormalizer.normalize(p.seriesName ?? '');
    return sn.isNotEmpty && sn == targetSeriesNorm;
  }

  Future<List<CloudVodProgress>> _readPendingCloudVodProgress(
    DatabaseExecutor db,
  ) async {
    try {
      final rows = await db.query(
        'settings',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: [_pendingCloudVodProgressKey],
        limit: 1,
      );
      if (rows.isEmpty) return const [];
      final raw = rows.first['value'] as String?;
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => CloudVodProgress.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (e, st) {
      AppLog.swallowed('lib/data/db/app_database.dart: swallowed error', e, st);
      return const [];
    }
  }

  Future<void> _writePendingCloudVodProgress(
    DatabaseExecutor db,
    List<CloudVodProgress> items,
  ) async {
    if (items.isEmpty) {
      await db.delete(
        'settings',
        where: 'key = ?',
        whereArgs: [_pendingCloudVodProgressKey],
      );
      return;
    }
    final capped = items.length > 2000 ? items.sublist(0, 2000) : items;
    await db.insert('settings', {
      'key': _pendingCloudVodProgressKey,
      'value': jsonEncode(capped.map((e) => e.toJson()).toList()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _createSettingsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  /// Automatically separates previously imported M3U movies/series from `channels` into `vod_items`.
  Future<void> _migrateExistingChannelsToVod(Database db) async {
    final rows = await db.query('channels');
    if (rows.isEmpty) return;

    final toDeleteIds = <int>[];
    final toInsertVod = <VodItem>[];

    for (final row in rows) {
      final ch = Channel.fromMap(row);
      final cls = M3uParser.classifyEntry(
        name: ch.name,
        group: ch.groupName,
        streamUrl: ch.streamUrl,
        tvgId: ch.tvgId,
      );
      if (cls.contentType != MediaContentType.live) {
        if (ch.id != null) toDeleteIds.add(ch.id!);
        final normKey = ChannelNameNormalizer.normalize(
          cls.seriesName ?? cls.cleanTitle,
        );
        toInsertVod.add(
          VodItem(
            playlistId: ch.playlistId,
            contentType: cls.contentType,
            title: ch.name,
            cleanTitle: cls.cleanTitle,
            normalizedTitle: normKey.isNotEmpty
                ? normKey
                : cls.cleanTitle.toLowerCase(),
            groupName: ch.groupName,
            streamUrl: ch.streamUrl,
            posterUrl: ch.logoUrl,
            year: cls.year,
            rating: cls.inlineRating,
            ratingSource: cls.inlineRating != null ? 'M3U' : null,
            seriesName: cls.seriesName,
            seasonNumber: cls.seasonNumber,
            episodeNumber: cls.episodeNumber,
            userAgent: ch.userAgent,
            referrer: ch.referrer,
            isFavorite: ch.isFavorite,
            lastWatchedMs: ch.lastWatchedMs,
          ),
        );
      }
    }

    if (toInsertVod.isEmpty) return;
    await db.transaction((txn) async {
      const chunk = 1500;
      for (var i = 0; i < toInsertVod.length; i += chunk) {
        final end = (i + chunk < toInsertVod.length)
            ? i + chunk
            : toInsertVod.length;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          batch.insert('vod_items', toInsertVod[j].toMap());
        }
        await batch.commit(noResult: true);
      }
      for (var i = 0; i < toDeleteIds.length; i += 500) {
        final end = (i + 500 < toDeleteIds.length)
            ? i + 500
            : toDeleteIds.length;
        final slice = toDeleteIds.sublist(i, end);
        final placeholders = List.filled(slice.length, '?').join(',');
        await txn.delete(
          'channels',
          where: 'id IN ($placeholders)',
          whereArgs: slice,
        );
      }
    });
  }

  // ---- Playlists ----

  Future<List<PlaylistSource>> getPlaylists() async {
    final db = await database;
    final rows = await db.query('playlists', orderBy: 'id ASC');
    final playlists = <PlaylistSource>[];
    for (final row in rows) {
      playlists.add(PlaylistSource.fromMap(await _decryptPlaylistRow(row)));
    }
    return playlists;
  }

  Future<int> insertPlaylist(PlaylistSource source) async {
    final db = await database;
    return db.insert('playlists', await _encryptPlaylistMap(source));
  }

  Future<void> updatePlaylist(PlaylistSource source) async {
    if (source.id == null) return;
    final db = await database;
    await db.update(
      'playlists',
      await _encryptPlaylistMap(source),
      where: 'id = ?',
      whereArgs: [source.id],
    );
  }

  Future<Map<String, Object?>> _encryptPlaylistMap(
    PlaylistSource source,
  ) async {
    final map = Map<String, Object?>.from(source.toMap());
    map['xtream_password'] = await SecretBox.encryptNullable(
      source.xtreamPassword,
    );
    map['url_or_path'] =
        await XtreamCredentialCodec.protectLocal(source.urlOrPath) ??
        source.urlOrPath;
    map['epg_url'] = await XtreamCredentialCodec.protectLocal(source.epgUrl);
    return map;
  }

  Future<Map<String, Object?>> _decryptPlaylistRow(
    Map<String, Object?> row,
  ) async {
    final map = Map<String, Object?>.from(row);
    try {
      map['xtream_password'] = await SecretBox.decryptNullable(
        map['xtream_password'] as String?,
      );
      map['url_or_path'] =
          await XtreamCredentialCodec.revealLocal(
            map['url_or_path'] as String?,
          ) ??
          '';
      map['epg_url'] = await XtreamCredentialCodec.revealLocal(
        map['epg_url'] as String?,
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/db/app_database.dart: swallowed error', e, st);
      AppLog.swallowed('Failed to decrypt playlist secrets', e, st);
    }
    return map;
  }

  /// Test hook for legacy plaintext playlist secret migration.
  Future<void> migratePlaylistSecretsForTesting() async {
    await _migratePlaylistSecrets(await database);
  }

  /// Rewrites legacy plaintext Xtream passwords / credential URLs in SQLite.
  Future<void> _migratePlaylistSecrets(Database db) async {
    try {
      final rows = await db.query('playlists');
      for (final row in rows) {
        final id = row['id'];
        if (id == null) continue;
        final password = row['xtream_password'] as String?;
        final url = (row['url_or_path'] as String?) ?? '';
        final epg = row['epg_url'] as String?;
        final needsPassword =
            password != null &&
            password.isNotEmpty &&
            !SecretBox.isEncrypted(password);
        final needsUrl =
            url.isNotEmpty && XtreamCredentialCodec.containsCredentials(url);
        final needsEpg =
            epg != null &&
            epg.isNotEmpty &&
            XtreamCredentialCodec.containsCredentials(epg);
        if (!needsPassword && !needsUrl && !needsEpg) continue;
        await db.update(
          'playlists',
          {
            if (needsPassword)
              'xtream_password': await SecretBox.encryptNullable(password),
            if (needsUrl)
              'url_or_path': await XtreamCredentialCodec.protectLocal(url),
            if (needsEpg)
              'epg_url': await XtreamCredentialCodec.protectLocal(epg),
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/db/app_database.dart: swallowed error', e, st);
      AppLog.swallowed('Playlist secret migration skipped', e, st);
    }
  }

  Future<void> deletePlaylist(int playlistId) async {
    final db = await database;
    await db.delete('playlists', where: 'id = ?', whereArgs: [playlistId]);
  }

  // ---- Channels ----

  /// Replaces channels for a playlist while preserving favorites, recents, and per-channel presets by stream_url.
  Future<void> replacePlaylistChannels(
    int playlistId,
    List<Channel> channels,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final existing = await txn.query(
        'channels',
        columns: [
          'stream_url',
          'is_favorite',
          'is_hidden',
          'last_watched_ms',
          'quality_preset_override',
        ],
        where:
            'playlist_id = ? AND (is_favorite = 1 OR is_hidden = 1 OR last_watched_ms IS NOT NULL OR quality_preset_override IS NOT NULL)',
        whereArgs: [playlistId],
      );
      final preserved = <String, Map<String, Object?>>{};
      for (final r in existing) {
        final u = r['stream_url'] as String?;
        if (u != null) preserved[u] = r;
      }

      await txn.delete(
        'channels',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );

      const chunkSize = 2000;
      for (var i = 0; i < channels.length; i += chunkSize) {
        final end = (i + chunkSize < channels.length)
            ? i + chunkSize
            : channels.length;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          final c = channels[j];
          final old = preserved[c.streamUrl];
          final map = c.toMap();
          if (old != null) {
            map['is_favorite'] = old['is_favorite'];
            map['is_hidden'] = old['is_hidden'];
            map['last_watched_ms'] = old['last_watched_ms'];
            map['quality_preset_override'] = old['quality_preset_override'];
          }
          batch.insert('channels', map);
        }
        await batch.commit(noResult: true);
      }
    });
  }

  Future<List<ChannelGroupSummary>> getGroupSummaries({
    bool includeHidden = false,
    int? playlistId,
  }) async {
    final db = await database;
    final plWhere = playlistId != null ? ' AND playlist_id = ?' : '';
    final plArgs = playlistId != null
        ? <Object?>[playlistId]
        : const <Object?>[];

    // Combine hidden-group lookup and a single grouped scan of `channels`
    // (replaces 4 separate table scans for favorites, recents, total, and groups).
    final results = await Future.wait<List<Map<String, Object?>>>([
      db.query('hidden_groups'),
      db.rawQuery('''
        SELECT
          group_name,
          COUNT(*) AS cnt,
          SUM(CASE WHEN is_favorite = 1 THEN 1 ELSE 0 END) AS fav_cnt,
          SUM(CASE WHEN last_watched_ms IS NOT NULL THEN 1 ELSE 0 END) AS rec_cnt
        FROM channels
        WHERE is_hidden = 0$plWhere
        GROUP BY group_name
        ORDER BY group_name COLLATE NOCASE ASC
        ''', plArgs),
    ]);

    final hiddenSet = results[0].map((r) => r['group_name'] as String).toSet();
    final rows = results[1];

    var favCount = 0;
    var recentsCount = 0;
    var totalCount = 0;
    final realGroups = <ChannelGroupSummary>[];

    for (final row in rows) {
      final name = (row['group_name'] as String?) ?? 'General';
      final cnt = (row['cnt'] as int?) ?? 0;
      favCount += (row['fav_cnt'] as int?) ?? 0;
      recentsCount += (row['rec_cnt'] as int?) ?? 0;
      totalCount += cnt;
      final isHidden = hiddenSet.contains(name);
      if (!includeHidden && isHidden) continue;
      realGroups.add(
        ChannelGroupSummary(
          key: name,
          title: name,
          channelCount: cnt,
          isHidden: isHidden,
        ),
      );
    }

    return <ChannelGroupSummary>[
      ChannelGroupSummary(
        key: AppConstants.groupFavorites,
        title: 'Favoritos',
        channelCount: favCount,
        isVirtual: true,
      ),
      ChannelGroupSummary(
        key: AppConstants.groupRecents,
        title: 'Recientes',
        channelCount: recentsCount,
        isVirtual: true,
      ),
      ChannelGroupSummary(
        key: AppConstants.groupAll,
        title: 'Todos los canales',
        channelCount: totalCount,
        isVirtual: true,
      ),
      ...realGroups,
    ];
  }

  Future<List<String>> getSampleChannelUrlsForPlaylist(int playlistId) async {
    final db = await database;
    final rows = await db.query(
      'channels',
      columns: ['stream_url'],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      limit: 60,
    );
    return rows.map((r) => (r['stream_url'] as String?) ?? '').toList();
  }

  Future<void> toggleGroupHidden(String groupName) async {
    final db = await database;
    final existing = await db.query(
      'hidden_groups',
      where: 'group_name = ?',
      whereArgs: [groupName],
    );
    if (existing.isEmpty) {
      await db.insert('hidden_groups', {'group_name': groupName});
    } else {
      await db.delete(
        'hidden_groups',
        where: 'group_name = ?',
        whereArgs: [groupName],
      );
    }
  }

  Future<List<Channel>> getAllLiveChannels({int? playlistId}) async {
    final db = await database;
    final rows = playlistId == null
        ? await db.query('channels', orderBy: 'channel_number ASC')
        : await db.query(
            'channels',
            where: 'playlist_id = ?',
            whereArgs: [playlistId],
            orderBy: 'channel_number ASC',
          );
    return rows.map(Channel.fromMap).toList();
  }

  Future<EpgUpdateStatus> getEpgUpdateStatus() async {
    final raw = await getSetting(EpgUpdateStatus.storageKey);
    return EpgUpdateStatus.fromJsonString(raw);
  }

  Future<void> saveEpgUpdateStatus(EpgUpdateStatus status) {
    return setSetting(EpgUpdateStatus.storageKey, status.toJsonString());
  }

  Future<List<Channel>> getChannelsForGroup(
    String groupKey, {
    int? playlistId,
  }) async {
    final db = await database;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final plClauseAliased = playlistId != null ? ' AND c.playlist_id = ?' : '';
    final plArgs = playlistId != null
        ? <Object?>[playlistId]
        : const <Object?>[];

    if (groupKey == AppConstants.groupFavorites) {
      final rows = await db.query(
        'channels',
        where: 'is_favorite = 1 AND is_hidden = 0$plClause',
        whereArgs: plArgs,
        orderBy: 'channel_number ASC, name COLLATE NOCASE ASC',
      );
      return rows.map(Channel.fromMap).toList();
    }
    if (groupKey == AppConstants.groupRecents) {
      final rows = await db.query(
        'channels',
        where: 'last_watched_ms IS NOT NULL AND is_hidden = 0$plClause',
        whereArgs: plArgs,
        orderBy: 'last_watched_ms DESC',
        limit: 40,
      );
      return rows.map(Channel.fromMap).toList();
    }
    if (groupKey == AppConstants.groupAll) {
      final rows = await db.rawQuery('''
        SELECT c.* FROM channels c
        LEFT JOIN hidden_groups hg ON hg.group_name = c.group_name
        WHERE c.is_hidden = 0 AND hg.group_name IS NULL$plClauseAliased
        ORDER BY c.channel_number ASC, c.name COLLATE NOCASE ASC
        ''', plArgs);
      return rows.map(Channel.fromMap).toList();
    }

    final rows = await db.query(
      'channels',
      where: 'group_name = ? AND is_hidden = 0$plClause',
      whereArgs: [groupKey, ...plArgs],
      orderBy: 'channel_number ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(Channel.fromMap).toList();
  }

  /// Extracts targeted `tvg_id` and `normalized_name` lookup sets from EPG map
  /// keys (both exact `epgChannelId` and `norm:...` aliases) so SQLite can load
  /// only matching channels instead of scanning all 20k+ channels.
  static ({Set<String> exactTvgIds, Set<String> normalizedKeys})
      extractEpgLookupKeys(Iterable<String> mapKeys) {
    final exactTvgIds = <String>{};
    final normalizedKeys = <String>{};
    for (final key in mapKeys) {
      if (key.startsWith('norm:')) {
        final raw = key.substring(5).trim();
        if (raw.isEmpty) continue;
        normalizedKeys.add(raw);
        final canon = ChannelNameNormalizer.normalize(raw);
        if (canon.isNotEmpty) normalizedKeys.add(canon);
      } else {
        final trimmed = key.trim();
        if (trimmed.isEmpty) continue;
        exactTvgIds.add(trimmed);
        final canon = ChannelNameNormalizer.normalize(trimmed);
        if (canon.isNotEmpty) normalizedKeys.add(canon);
      }
    }
    return (exactTvgIds: exactTvgIds, normalizedKeys: normalizedKeys);
  }

  /// Loads only visible, non-hidden-group channels matching [exactTvgIds] or
  /// [normalizedKeys], chunking `IN (...)` clauses to <= 400 items to stay
  /// well under SQLite's variable limit and avoid transferring 20k+ rows over JNI.
  Future<List<Channel>> getChannelsMatchingEpgKeys({
    required Set<String> exactTvgIds,
    required Set<String> normalizedKeys,
    int? playlistId,
  }) async {
    final cleanExact = exactTvgIds
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    final cleanNorm = normalizedKeys
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (cleanExact.isEmpty && cleanNorm.isEmpty) return const [];

    final db = await database;
    final plClause = playlistId != null ? ' AND c.playlist_id = ?' : '';
    const chunkSize = 400;
    final byId = <int, Channel>{};
    final extraWithoutId = <Channel>[];

    void addRows(List<Map<String, Object?>> rows) {
      for (final r in rows) {
        final ch = Channel.fromMap(r);
        final id = ch.id;
        if (id != null) {
          byId.putIfAbsent(id, () => ch);
        } else {
          extraWithoutId.add(ch);
        }
      }
    }

    for (var i = 0; i < cleanExact.length; i += chunkSize) {
      final slice = cleanExact.sublist(
        i,
        (i + chunkSize).clamp(0, cleanExact.length),
      );
      final placeholders = List.filled(slice.length, '?').join(',');
      final rows = await db.rawQuery('''
        SELECT c.* FROM channels c
        LEFT JOIN hidden_groups hg ON hg.group_name = c.group_name
        WHERE c.is_hidden = 0 AND hg.group_name IS NULL$plClause
          AND c.tvg_id IN ($placeholders)
        ''', [?playlistId, ...slice]);
      addRows(rows);
    }

    for (var i = 0; i < cleanNorm.length; i += chunkSize) {
      final slice = cleanNorm.sublist(
        i,
        (i + chunkSize).clamp(0, cleanNorm.length),
      );
      final placeholders = List.filled(slice.length, '?').join(',');
      final rows = await db.rawQuery('''
        SELECT c.* FROM channels c
        LEFT JOIN hidden_groups hg ON hg.group_name = c.group_name
        WHERE c.is_hidden = 0 AND hg.group_name IS NULL$plClause
          AND c.normalized_name IN ($placeholders)
        ''', [?playlistId, ...slice]);
      addRows(rows);
    }

    final result = <Channel>[...byId.values, ...extraWithoutId];
    result.sort((a, b) {
      final numCmp = a.channelNumber.compareTo(b.channelNumber);
      if (numCmp != 0) return numCmp;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return result;
  }

  Future<void> setChannelFavorite(int channelId, bool isFavorite) async {
    final db = await database;
    await db.update(
      'channels',
      {'is_favorite': isFavorite ? 1 : 0},
      where: 'id = ?',
      whereArgs: [channelId],
    );
  }

  Future<void> markChannelWatched(int channelId) async {
    final db = await database;
    await db.update(
      'channels',
      {'last_watched_ms': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [channelId],
    );
  }

  Future<void> clearRecents() async {
    final db = await database;
    await db.update('channels', {'last_watched_ms': null});
  }

  Future<void> setChannelQualityOverride(
    int channelId,
    String? presetName,
  ) async {
    final db = await database;
    await db.update(
      'channels',
      {'quality_preset_override': presetName},
      where: 'id = ?',
      whereArgs: [channelId],
    );
  }

  // ---- EPG ----

  Future<void> replaceEpgData(
    List<EpgProgram> programs,
    Map<String, String> aliases,
  ) async {
    _epgAliasesEpoch++;
    _epgAliasesCache = null;
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('epg_programs');
      await txn.delete('epg_channel_aliases');

      const chunkSize = 2500;
      for (var i = 0; i < programs.length; i += chunkSize) {
        final end = (i + chunkSize < programs.length)
            ? i + chunkSize
            : programs.length;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          batch.insert('epg_programs', programs[j].toMap());
        }
        await batch.commit(noResult: true);
      }

      final aliasEntries = aliases.entries.toList();
      for (var i = 0; i < aliasEntries.length; i += chunkSize) {
        final end = (i + chunkSize < aliasEntries.length)
            ? i + chunkSize
            : aliasEntries.length;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          batch.insert('epg_channel_aliases', {
            'normalized_name': aliasEntries[j].key,
            'epg_channel_id': aliasEntries[j].value,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      }
    });
    _epgAliasesCache = [
      for (final e in aliases.entries) (norm: e.key, cid: e.value),
    ];
  }

  Future<List<({String norm, String cid})>> _getEpgAliasesCached(
    Database db,
  ) async {
    final cached = _epgAliasesCache;
    if (cached != null) return cached;
    final epoch = _epgAliasesEpoch;
    final aliasRows = await db.query('epg_channel_aliases');
    final list = [
      for (final a in aliasRows)
        (
          norm: a['normalized_name'] as String,
          cid: a['epg_channel_id'] as String,
        ),
    ];
    final beforeWrite = debugBeforeEpgAliasCacheWrite;
    if (beforeWrite != null) {
      await beforeWrite();
    }
    if (epoch != _epgAliasesEpoch) {
      return _epgAliasesCache ?? list;
    }
    _epgAliasesCache = list;
    return list;
  }

  Future<int> getEpgProgramCount() async {
    final db = await database;
    return Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM epg_programs'),
        ) ??
        0;
  }

  /// Resolves the best matching XMLTV channel ID for a Channel (exact tvg-id -> alias -> normalized name).
  Future<String?> _resolveEpgChannelId(Database db, Channel channel) async {
    Future<String?> aliasFor(String key) async {
      if (key.isEmpty) return null;
      final alias = await db.query(
        'epg_channel_aliases',
        where: 'normalized_name = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (alias.isEmpty) return null;
      return alias.first['epg_channel_id'] as String;
    }

    if (channel.tvgId != null && channel.tvgId!.isNotEmpty) {
      final exact = await db.rawQuery(
        'SELECT epg_channel_id FROM epg_programs WHERE epg_channel_id = ? LIMIT 1',
        [channel.tvgId],
      );
      if (exact.isNotEmpty) return exact.first['epg_channel_id'] as String;

      final lightTvg = EpgChannelMatcher.normalize(channel.tvgId!);
      final byLight = await aliasFor(lightTvg);
      if (byLight != null) return byLight;

      final normTvg = ChannelNameNormalizer.normalize(channel.tvgId!);
      final byLegacy = await aliasFor(normTvg);
      if (byLegacy != null) return byLegacy;
    }

    final lightName = EpgChannelMatcher.normalize(channel.name);
    final byDisplay = await aliasFor(lightName);
    if (byDisplay != null) return byDisplay;

    if (channel.normalizedName.isNotEmpty) {
      final byLegacyName = await aliasFor(channel.normalizedName);
      if (byLegacyName != null) return byLegacyName;

      final byNorm = await db.rawQuery(
        'SELECT epg_channel_id FROM epg_programs WHERE normalized_channel_key = ? LIMIT 1',
        [channel.normalizedName],
      );
      if (byNorm.isNotEmpty) return byNorm.first['epg_channel_id'] as String;
    }

    return null;
  }

  /// Returns full vertical EPG schedule for one channel (from 1h ago to +48h).
  Future<List<EpgProgram>> getVerticalEpgForChannel(Channel channel) async {
    final db = await database;
    final resolvedId = await _resolveEpgChannelId(db, channel);
    if (resolvedId == null) return const [];

    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final fromMs = nowMs - const Duration(hours: 1).inMilliseconds;
    final toMs = nowMs + const Duration(hours: 48).inMilliseconds;

    final rows = await db.query(
      'epg_programs',
      where: 'epg_channel_id = ? AND end_utc_ms >= ? AND start_utc_ms <= ?',
      whereArgs: [resolvedId, fromMs, toMs],
      orderBy: 'start_utc_ms ASC',
      limit: 80,
    );
    return rows.map(EpgProgram.fromMap).toList();
  }

  /// Loads ALL currently airing EPG programs in ONE indexed query for instant channel-list binding.
  Future<Map<String, EpgProgram>> getNowPlayingMap() async {
    final db = await database;
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;

    final rows = await db.query(
      'epg_programs',
      where: 'start_utc_ms <= ? AND end_utc_ms > ?',
      whereArgs: [nowMs, nowMs],
    );

    final result = <String, EpgProgram>{};
    for (final r in rows) {
      final prog = EpgProgram.fromMap(r);
      result[prog.epgChannelId] = prog;
      if (prog.normalizedChannelKey.isNotEmpty) {
        result.putIfAbsent('norm:${prog.normalizedChannelKey}', () => prog);
      }
      final lightId = EpgChannelMatcher.normalize(prog.epgChannelId);
      if (lightId.isNotEmpty) {
        result.putIfAbsent('norm:$lightId', () => prog);
      }
    }

    // Also attach aliases so channels matched via normalized display names find their live show in O(1)
    if (result.isNotEmpty) {
      final aliases = await _getEpgAliasesCached(db);
      for (final a in aliases) {
        final prog = result[a.cid];
        if (prog != null) {
          result.putIfAbsent('norm:${a.norm}', () => prog);
        }
      }
    }

    return result;
  }

  /// Loads ALL EPG programs intersecting `[fromUtc, toUtc]` in ONE indexed query
  /// so the synchronized horizontal EPG timeline renders thousands of channels at 60fps.
  Future<Map<String, List<EpgProgram>>> getEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) async {
    final db = await database;
    final fromMs = fromUtc.millisecondsSinceEpoch;
    final toMs = toUtc.millisecondsSinceEpoch;

    final rows = await db.query(
      'epg_programs',
      where: 'end_utc_ms > ? AND start_utc_ms < ?',
      whereArgs: [fromMs, toMs],
      orderBy: 'start_utc_ms ASC',
    );
    if (rows.isEmpty) return const {};

    final aliases = await _getEpgAliasesCached(db);
    if (rows.length >= 200) {
      return Isolate.run(() => _buildEpgWindowMap(rows, aliases));
    }
    return _buildEpgWindowMap(rows, aliases);
  }

  static const List<String> _sportsEpgNeedles = [
    'sport',
    'deport',
    'futbol',
    'baloncesto',
    'basket',
    'motor',
    'tenis',
    'tennis',
    'mma',
    'lucha',
    'dazn',
    'laliga',
    'la liga',
    'campeones',
    'vamos',
    'eurosport',
    'espn',
    'gol',
    'teledeporte',
    'tdp',
    'f1',
    'motogp',
    'nba',
    'nfl',
    'acb',
    'champions',
    'europa league',
    'copa del rey',
    'premier',
    'serie a',
    'bundesliga',
    'euroliga',
    'euroleague',
    'liga endesa',
    'formula 1',
    'ufc',
    'atp',
    'wta',
    ' vs ',
    'directo',
    'padel',
    'atletico',
  ];

  // SQL LIKE prefilter patterns pushed into SQLite so JNI never marshals
  // hundreds of thousands of non-sport EPG rows into Dart. Includes both
  // lowercase and uppercase Spanish accented variants because SQLite LIKE is
  // ASCII-only case-insensitive.
  static const List<String> _sportsEpgSqlLikePatterns = [
    '%fútbol%',
    '%FÚTBOL%',
    '%fórmula%',
    '%FÓRMULA%',
    '%pádel%',
    '%PÁDEL%',
    '%atlético%',
    '%ATLÉTICO%',
    '%atletico%',
    '%baloncesto%',
    '%deport%',
    '%sport%',
    '%futbol%',
    '%basket%',
    '%motor%',
    '%tenis%',
    '%tennis%',
    '%mma%',
    '%lucha%',
    '%dazn%',
    '%laliga%',
    '%la liga%',
    '%campeones%',
    '%vamos%',
    '%eurosport%',
    '%espn%',
    '%gol%',
    '%teledeporte%',
    '%tdp%',
    '%f1%',
    '%motogp%',
    '%nba%',
    '%nfl%',
    '%acb%',
    '%champions%',
    '%europa%',
    '%copa%',
    '%premier%',
    '%serie a%',
    '%bundesliga%',
    '%euroliga%',
    '%euroleague%',
    '%endesa%',
    '%formula%',
    '%ufc%',
    '%atp%',
    '%wta%',
    '% vs %',
    '%directo%',
    '%padel%',
  ];

  static final String _sportsEpgSqlFilterClause = _sportsEpgSqlLikePatterns
      .map(
        (pattern) =>
            "(COALESCE(category, '') || ' ' || COALESCE(normalized_channel_key, '') || ' ' || COALESCE(title, '')) LIKE '$pattern'",
      )
      .join(' OR ');

  static bool _isSportsEpgRow(Map<String, Object?> row) {
    final haystack = ChannelNameNormalizer.foldForSearch(
      '${row['category'] ?? ''} ${row['normalized_channel_key'] ?? ''} ${row['title'] ?? ''}',
    );
    for (final needle in _sportsEpgNeedles) {
      if (haystack.contains(needle)) return true;
    }
    return false;
  }

  /// Lightweight read-only query loading sports-related EPG programs within
  /// `[fromUtc, toUtc]`, keyed identically to [getEpgWindowMap] for O(1) lookup.
  Future<Map<String, List<EpgProgram>>> getSportsEpgWindowMap(
    DateTime fromUtc,
    DateTime toUtc,
  ) async {
    final db = await database;
    final fromMs = fromUtc.millisecondsSinceEpoch;
    final toMs = toUtc.millisecondsSinceEpoch;

    final windowRows = await db.query(
      'epg_programs',
      where: 'end_utc_ms > ? AND start_utc_ms < ? AND ($_sportsEpgSqlFilterClause)',
      whereArgs: [fromMs, toMs],
      orderBy: 'start_utc_ms ASC',
    );
    final rows = windowRows.where(_isSportsEpgRow).toList(growable: false);

    final byId = <String, List<EpgProgram>>{};
    final result = <String, List<EpgProgram>>{};

    for (final r in rows) {
      final prog = EpgProgram.fromMap(r);
      byId.putIfAbsent(prog.epgChannelId, () => <EpgProgram>[]).add(prog);
      if (prog.normalizedChannelKey.isNotEmpty) {
        result
            .putIfAbsent(
              'norm:${prog.normalizedChannelKey}',
              () => <EpgProgram>[],
            )
            .add(prog);
      }
      final lightId = EpgChannelMatcher.normalize(prog.epgChannelId);
      if (lightId.isNotEmpty && lightId != prog.normalizedChannelKey) {
        result.putIfAbsent('norm:$lightId', () => <EpgProgram>[]).add(prog);
      }
    }

    byId.forEach((cid, list) {
      result[cid] = list;
    });

    if (byId.isNotEmpty) {
      final aliases = await _getEpgAliasesCached(db);
      for (final a in aliases) {
        final list = byId[a.cid];
        if (list != null) {
          result.putIfAbsent('norm:${a.norm}', () => list);
        }
      }
    }

    return result;
  }

  static List<EpgProgram> lookupChannelPrograms(
    Channel channel,
    Map<String, List<EpgProgram>> windowMap,
  ) {
    if (channel.tvgId != null && channel.tvgId!.isNotEmpty) {
      final exact = windowMap[channel.tvgId];
      if (exact != null && exact.isNotEmpty) return exact;
      final lightTvg = EpgChannelMatcher.normalize(channel.tvgId!);
      final byLightTvg = windowMap['norm:$lightTvg'];
      if (byLightTvg != null && byLightTvg.isNotEmpty) return byLightTvg;
      final normTvg = ChannelNameNormalizer.normalize(channel.tvgId!);
      final byTvgNorm = windowMap['norm:$normTvg'];
      if (byTvgNorm != null && byTvgNorm.isNotEmpty) return byTvgNorm;
    }
    final lightName = EpgChannelMatcher.normalize(channel.name);
    final byLightName = windowMap['norm:$lightName'];
    if (byLightName != null && byLightName.isNotEmpty) return byLightName;
    if (channel.normalizedName.isNotEmpty) {
      final byNorm = windowMap['norm:${channel.normalizedName}'];
      if (byNorm != null && byNorm.isNotEmpty) return byNorm;
    }
    return const [];
  }

  /// Instant search across channels AND currently live / upcoming EPG program titles.
  Future<List<SearchHit>> searchChannelsAndEpg(
    String query, {
    int? playlistId,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final db = await database;
    final likePattern = '%$q%';
    final normQ = ChannelNameNormalizer.normalize(q);
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';

    final whereParts = <String>['name LIKE ?', 'group_name LIKE ?'];
    final whereArgs = <Object?>[likePattern, likePattern];
    if (normQ.isNotEmpty) {
      whereParts.add('normalized_name LIKE ?');
      whereArgs.add('%$normQ%');
    }
    if (playlistId != null) {
      whereArgs.add(playlistId);
    }

    final channelRows = await db.query(
      'channels',
      where: 'is_hidden = 0 AND (${whereParts.join(' OR ')})$plClause',
      whereArgs: whereArgs,
      orderBy: 'is_favorite DESC, channel_number ASC',
      limit: 60,
    );

    final nowMap = await getNowPlayingMap();
    final foldedQ = VodTaxonomy.foldDiacritics(q);
    final scoredHits = <(int score, SearchHit hit)>[];
    final seenChannelIds = <int>{};

    for (final r in channelRows) {
      final ch = Channel.fromMap(r);
      if (ch.id != null) seenChannelIds.add(ch.id!);
      final prog = lookupLiveProgram(ch, nowMap);
      final foldedName = VodTaxonomy.foldDiacritics(ch.name);
      int score = 10;
      if (foldedName == foldedQ ||
          (normQ.isNotEmpty && ch.normalizedName == normQ)) {
        score = 100;
      } else if (foldedName.startsWith(foldedQ) ||
          (normQ.isNotEmpty && ch.normalizedName.startsWith(normQ))) {
        score = 80;
      } else if (foldedName.contains(foldedQ) ||
          (normQ.isNotEmpty && ch.normalizedName.contains(normQ))) {
        score = 60;
      }
      if (ch.isFavorite) score += 8;
      scoredHits.add((score, SearchHit(channel: ch, matchedProgram: prog)));
    }

    // Also search live/upcoming EPG program titles
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final maxMs = nowMs + const Duration(hours: 24).inMilliseconds;
    final epgRows = await db.query(
      'epg_programs',
      where: 'title LIKE ? AND end_utc_ms > ? AND start_utc_ms < ?',
      whereArgs: [likePattern, nowMs, maxMs],
      orderBy: 'start_utc_ms ASC',
      limit: 35,
    );

    if (epgRows.isNotEmpty) {
      final progs = epgRows.map(EpgProgram.fromMap).toList(growable: false);
      final tvgIds = <String>{};
      final normKeys = <String>{};
      for (final prog in progs) {
        if (prog.epgChannelId.isNotEmpty) tvgIds.add(prog.epgChannelId);
        if (prog.normalizedChannelKey.isNotEmpty) {
          normKeys.add(prog.normalizedChannelKey);
        }
      }
      final byTvgId = <String, List<Channel>>{};
      final byNormKey = <String, List<Channel>>{};
      if (tvgIds.isNotEmpty || normKeys.isNotEmpty) {
        final matchClauses = <String>[];
        final matchArgs = <Object?>[];
        if (tvgIds.isNotEmpty) {
          final ph = List.filled(tvgIds.length, '?').join(',');
          matchClauses.add('tvg_id IN ($ph)');
          matchArgs.addAll(tvgIds);
        }
        if (normKeys.isNotEmpty) {
          final ph = List.filled(normKeys.length, '?').join(',');
          matchClauses.add('normalized_name IN ($ph)');
          matchArgs.addAll(normKeys);
        }
        if (playlistId != null) matchArgs.add(playlistId);
        final matchedChRows = await db.query(
          'channels',
          where: 'is_hidden = 0 AND (${matchClauses.join(' OR ')})$plClause',
          whereArgs: matchArgs,
        );
        for (final cr in matchedChRows) {
          final ch = Channel.fromMap(cr);
          if (ch.tvgId != null && ch.tvgId!.isNotEmpty) {
            byTvgId.putIfAbsent(ch.tvgId!, () => <Channel>[]).add(ch);
          }
          if (ch.normalizedName.isNotEmpty) {
            byNormKey.putIfAbsent(ch.normalizedName, () => <Channel>[]).add(ch);
          }
        }
      }

      for (final prog in progs) {
        final matched = <Channel>[
          ...?byTvgId[prog.epgChannelId],
          ...?byNormKey[prog.normalizedChannelKey],
        ];
        var addedForProg = 0;
        for (final ch in matched) {
          if (addedForProg >= 2) break;
          if (ch.id != null && !seenChannelIds.contains(ch.id)) {
            seenChannelIds.add(ch.id!);
            addedForProg++;
            final isLive = prog.startUtcMs <= nowMs && prog.endUtcMs > nowMs;
            scoredHits.add((
              isLive ? 45 : 25,
              SearchHit(channel: ch, matchedProgram: prog),
            ));
          }
        }
      }
    }

    scoredHits.sort((a, b) => b.$1.compareTo(a.$1));
    return scoredHits.take(40).map((e) => e.$2).toList();
  }

  /// Returns all alternate versions/streams of the same logical channel
  /// (e.g., La 1 4K, La 1 Full HD, La 1 HD, La 1 SD) within the same playlist,
  /// sorted from highest to lowest quality.
  Future<List<Channel>> getChannelVariants(Channel channel) async {
    final norm = channel.normalizedName.isNotEmpty
        ? channel.normalizedName
        : ChannelNameNormalizer.normalize(channel.name);
    if (norm.isEmpty) return [channel];

    final db = await database;
    final rows = await db.query(
      'channels',
      where: 'is_hidden = 0 AND playlist_id = ? AND normalized_name = ?',
      whereArgs: [channel.playlistId, norm],
      orderBy: 'channel_number ASC',
      limit: 40,
    );
    final variants = rows.map(Channel.fromMap).toList();
    if (variants.isEmpty) return [channel];
    if (channel.id != null && !variants.any((c) => c.id == channel.id)) {
      variants.insert(0, channel);
    }
    return sortChannelVariants(variants);
  }

  /// Sorts channel variants by resolution quality (4K -> FHD -> HD -> other -> SD),
  /// then by channel number, deduplicating identical stream URLs.
  static List<Channel> sortChannelVariants(List<Channel> channels) {
    int rankFor(Channel c) {
      final badge = ChannelNameNormalizer.extractBadgeFromName(c.name);
      return switch (badge) {
        '4K' => 0,
        'FHD' => 1,
        'HD' => 2,
        null => 3,
        'SD' => 4,
        _ => 3,
      };
    }

    final seenUrls = <String>{};
    final deduped = <({Channel channel, int rank, String lowerName})>[];
    for (final c in channels) {
      final key = c.streamUrl.trim();
      if (key.isEmpty || seenUrls.add(key)) {
        deduped.add((
          channel: c,
          rank: rankFor(c),
          lowerName: c.name.toLowerCase(),
        ));
      }
    }
    deduped.sort((a, b) {
      final r = a.rank.compareTo(b.rank);
      if (r != 0) return r;
      final n = a.channel.channelNumber.compareTo(b.channel.channelNumber);
      if (n != 0) return n;
      return a.lowerName.compareTo(b.lowerName);
    });
    return [for (final d in deduped) d.channel];
  }

  static EpgProgram? lookupLiveProgram(
    Channel channel,
    Map<String, EpgProgram> nowMap,
  ) {
    if (channel.tvgId != null && channel.tvgId!.isNotEmpty) {
      final exact = nowMap[channel.tvgId];
      if (exact != null) return exact;
      final lightTvg = EpgChannelMatcher.normalize(channel.tvgId!);
      final byLightTvg = nowMap['norm:$lightTvg'];
      if (byLightTvg != null) return byLightTvg;
      final normTvg = ChannelNameNormalizer.normalize(channel.tvgId!);
      final byTvgNorm = nowMap['norm:$normTvg'];
      if (byTvgNorm != null) return byTvgNorm;
    }
    final lightName = EpgChannelMatcher.normalize(channel.name);
    final byLightName = nowMap['norm:$lightName'];
    if (byLightName != null) return byLightName;
    if (channel.normalizedName.isNotEmpty) {
      return nowMap['norm:${channel.normalizedName}'];
    }
    return null;
  }

  // ---- VOD: Movies & Series ----

  Future<void> replacePlaylistVodItems(
    int playlistId,
    List<VodItem> items,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final existing = await txn.query(
        'vod_items',
        columns: [
          'stream_url',
          'is_favorite',
          'is_watched',
          'resume_position_sec',
          'duration_sec',
          'last_watched_ms',
          'rating',
          'rating_source',
          'imdb_rating',
          'letterboxd_rating',
          'tmdb_rating',
          'vote_count',
          'rank_score',
          'plot',
          'genres',
          'cast_names',
          'director',
          'runtime',
          'imdb_id',
          'backdrop_url',
          'poster_url',
          'year',
          'metadata_fetched',
        ],
        where:
            'playlist_id = ? AND (is_favorite = 1 OR is_watched = 1 OR resume_position_sec > 0 OR last_watched_ms IS NOT NULL OR metadata_fetched = 1)',
        whereArgs: [playlistId],
      );
      final preserved = <String, Map<String, Object?>>{};
      for (final r in existing) {
        final u = r['stream_url'] as String?;
        if (u != null) preserved[u] = r;
      }

      await txn.delete(
        'vod_items',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );

      const chunkSize = 2000;
      for (var i = 0; i < items.length; i += chunkSize) {
        final end = (i + chunkSize < items.length)
            ? i + chunkSize
            : items.length;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          final map = items[j].toMap();
          final old = preserved[items[j].streamUrl];
          if (old != null) {
            map['is_favorite'] = old['is_favorite'];
            map['is_watched'] = old['is_watched'];
            map['resume_position_sec'] = old['resume_position_sec'];
            map['duration_sec'] = old['duration_sec'];
            map['last_watched_ms'] = old['last_watched_ms'];
            if (old['metadata_fetched'] == 1) {
              map['rating'] = old['rating'] ?? map['rating'];
              map['rating_source'] =
                  old['rating_source'] ?? map['rating_source'];
              map['imdb_rating'] = old['imdb_rating'] ?? map['imdb_rating'];
              map['letterboxd_rating'] =
                  old['letterboxd_rating'] ?? map['letterboxd_rating'];
              map['tmdb_rating'] = old['tmdb_rating'] ?? map['tmdb_rating'];
              map['vote_count'] = old['vote_count'] ?? map['vote_count'];
              map['rank_score'] = old['rank_score'] ?? map['rank_score'];
              map['plot'] = old['plot'] ?? map['plot'];
              map['genres'] = old['genres'] ?? map['genres'];
              map['cast_names'] = old['cast_names'] ?? map['cast_names'];
              map['director'] = old['director'] ?? map['director'];
              map['runtime'] = old['runtime'] ?? map['runtime'];
              map['imdb_id'] = old['imdb_id'] ?? map['imdb_id'];
              map['backdrop_url'] = old['backdrop_url'] ?? map['backdrop_url'];
              map['poster_url'] = old['poster_url'] ?? map['poster_url'];
              map['year'] = old['year'] ?? map['year'];
              map['metadata_fetched'] = 1;
            }
          }
          batch.insert('vod_items', map);
        }
        await batch.commit(noResult: true);
      }
    });
  }

  Future<(int moviesCount, int seriesCount)> getVodCounts({
    int? playlistId,
  }) async {
    final db = await database;
    final plWhere = playlistId != null ? ' AND playlist_id = ?' : '';
    final plArgs = playlistId != null
        ? <Object?>[playlistId]
        : const <Object?>[];

    final movies =
        Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM vod_items WHERE content_type = 'movie'$plWhere",
            plArgs,
          ),
        ) ??
        0;
    final series =
        Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(DISTINCT COALESCE(series_name, clean_title)) FROM vod_items WHERE content_type = 'series'$plWhere",
            plArgs,
          ),
        ) ??
        0;
    return (movies, series);
  }

  Future<List<ChannelGroupSummary>> getVodGroupSummaries(
    MediaContentType type, {
    int? playlistId,
  }) async {
    final db = await database;
    final t = type.name;
    final isSeries = type == MediaContentType.series;
    final countExpr = isSeries
        ? 'COUNT(DISTINCT COALESCE(series_name, clean_title))'
        : 'COUNT(*)';
    final plWhere = playlistId != null ? ' AND playlist_id = ?' : '';
    final plArgs = playlistId != null ? <Object?>[t, playlistId] : <Object?>[t];

    final favCount =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT $countExpr FROM vod_items WHERE content_type = ? AND is_favorite = 1$plWhere',
            plArgs,
          ),
        ) ??
        0;
    final contCount = isSeries
        ? (await _loadSeriesContinueWatching(db, playlistId: playlistId)).length
        : (Sqflite.firstIntValue(
                await db.rawQuery(
                  'SELECT $countExpr FROM vod_items WHERE content_type = ? AND is_watched = 0 AND resume_position_sec >= 10 AND (duration_sec <= 0 OR CAST(resume_position_sec AS REAL) / duration_sec < 0.94)$plWhere',
                  plArgs,
                ),
              ) ??
              0);
    final topCount =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT $countExpr FROM vod_items WHERE content_type = ? AND rating IS NOT NULL AND rating >= 7.0$plWhere',
            plArgs,
          ),
        ) ??
        0;
    final totalCount =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT $countExpr FROM vod_items WHERE content_type = ?$plWhere',
            plArgs,
          ),
        ) ??
        0;

    final groups = <ChannelGroupSummary>[
      ChannelGroupSummary(
        key: AppConstants.vodGroupFavorites,
        title: 'Favoritos',
        channelCount: favCount,
        isVirtual: true,
      ),
      ChannelGroupSummary(
        key: AppConstants.vodGroupContinue,
        title: 'Continuar viendo',
        channelCount: contCount,
        isVirtual: true,
      ),
      ChannelGroupSummary(
        key: AppConstants.vodGroupTopRated,
        title: 'Mejor valoradas (★ 7+)',
        channelCount: topCount,
        isVirtual: true,
      ),
      ChannelGroupSummary(
        key: AppConstants.vodGroupAll,
        title: isSeries ? 'Todas las series' : 'Todas las películas',
        channelCount: totalCount,
        isVirtual: true,
      ),
    ];

    final rows = await db.rawQuery('''
      SELECT group_name, $countExpr AS cnt
      FROM vod_items
      WHERE content_type = ?$plWhere
      GROUP BY group_name
      ORDER BY group_name COLLATE NOCASE ASC
      ''', plArgs);
    for (final row in rows) {
      final name = (row['group_name'] as String?) ?? 'VOD';
      final cnt = (row['cnt'] as int?) ?? 0;
      groups.add(
        ChannelGroupSummary(key: name, title: name, channelCount: cnt),
      );
    }
    return groups;
  }

  Future<List<VodItem>> getMoviesForGroup(
    String groupKey,
    VodSortMode sortMode, {
    int? playlistId,
  }) async {
    final db = await database;
    final orderBy = switch (sortMode) {
      VodSortMode.acclaimed => 'rank_score DESC, CASE WHEN rating IS NULL THEN 1 ELSE 0 END ASC, rating DESC, year DESC',
      VodSortMode.ratingDesc => 'CASE WHEN rating IS NULL THEN 1 ELSE 0 END ASC, rating DESC, rank_score DESC, year DESC',
      VodSortMode.yearDesc => 'CASE WHEN year IS NULL THEN 1 ELSE 0 END ASC, year DESC, rank_score DESC',
      VodSortMode.titleAsc => 'clean_title COLLATE NOCASE ASC',
    };

    String where = "content_type = 'movie'";
    final args = <Object?>[];

    if (playlistId != null) {
      where += ' AND playlist_id = ?';
      args.add(playlistId);
    }

    if (groupKey == AppConstants.vodGroupFavorites) {
      where += ' AND is_favorite = 1';
    } else if (groupKey == AppConstants.vodGroupContinue) {
      where += ' AND is_watched = 0 AND resume_position_sec >= 10 AND (duration_sec <= 0 OR CAST(resume_position_sec AS REAL) / duration_sec < 0.94)';
    } else if (groupKey == AppConstants.vodGroupTopRated) {
      where += ' AND rating IS NOT NULL AND rating >= 7.0';
    } else if (groupKey != AppConstants.vodGroupAll) {
      where += ' AND group_name = ?';
      args.add(groupKey);
    }

    final rows = await db.query(
      'vod_items',
      where: where,
      whereArgs: args,
      orderBy: groupKey == AppConstants.vodGroupContinue
          ? 'last_watched_ms DESC'
          : orderBy,
      limit: 3000,
    );
    return rows.map(VodItem.fromMap).toList();
  }

  Future<List<SeriesSummary>> getSeriesSummariesForGroup(
    String groupKey,
    VodSortMode sortMode, {
    int? playlistId,
  }) async {
    final db = await database;
    String where = "content_type = 'series'";
    final args = <Object?>[];

    if (playlistId != null) {
      where += ' AND playlist_id = ?';
      args.add(playlistId);
    }

    if (groupKey == AppConstants.vodGroupFavorites) {
      where += ' AND is_favorite = 1';
    } else if (groupKey == AppConstants.vodGroupContinue) {
      where += ' AND is_watched = 0 AND resume_position_sec >= 10 AND (duration_sec <= 0 OR CAST(resume_position_sec AS REAL) / duration_sec < 0.94)';
    } else if (groupKey == AppConstants.vodGroupTopRated) {
      where += ' AND rating IS NOT NULL AND rating >= 7.0';
    } else if (groupKey != AppConstants.vodGroupAll) {
      where += ' AND group_name = ?';
      args.add(groupKey);
    }

    final orderBy = switch (sortMode) {
      VodSortMode.acclaimed => 'max_rank DESC, CASE WHEN max_rating IS NULL THEN 1 ELSE 0 END ASC, max_rating DESC',
      VodSortMode.ratingDesc => 'CASE WHEN max_rating IS NULL THEN 1 ELSE 0 END ASC, max_rating DESC, max_rank DESC',
      VodSortMode.yearDesc => 'CASE WHEN max_year IS NULL THEN 1 ELSE 0 END ASC, max_year DESC, max_rank DESC',
      VodSortMode.titleAsc => 's_name COLLATE NOCASE ASC',
    };

    final rows = await db.rawQuery('''
      SELECT
        MIN(playlist_id) AS pl_id,
        COALESCE(series_name, clean_title) AS s_name,
        MIN(normalized_title) AS norm_title,
        MIN(group_name) AS grp,
        MIN(platform) AS plat,
        MIN(canonical_genre) AS c_genre,
        MAX(poster_url) AS poster,
        MAX(backdrop_url) AS backdrop,
        MAX(year) AS max_year,
        MAX(rating) AS max_rating,
        MAX(rating_source) AS r_src,
        MAX(imdb_rating) AS max_imdb,
        MAX(letterboxd_rating) AS max_lb,
        MAX(tmdb_rating) AS max_tmdb,
        MAX(vote_count) AS max_votes,
        MAX(rank_score) AS max_rank,
        MAX(plot) AS plot_txt,
        MAX(genres) AS genres_txt,
        MAX(cast_names) AS cast_txt,
        MAX(director) AS dir_txt,
        MAX(imdb_id) AS imdb,
        MAX(xtream_series_id) AS xt_sid,
        MAX(CASE WHEN stream_url LIKE 'xtream-series://%' THEN SUBSTR(stream_url, 17) END) AS xt_sid_url,
        COUNT(DISTINCT COALESCE(season_number, 1)) AS seasons_cnt,
        SUM(CASE WHEN stream_url LIKE 'xtream-series://%' THEN 0 ELSE 1 END) AS real_ep_cnt,
        MAX(is_favorite) AS fav,
        MAX(last_watched_ms) AS last_w,
        MAX(metadata_fetched) AS meta_ok
      FROM vod_items
      WHERE $where
      GROUP BY COALESCE(series_name, clean_title)
      ORDER BY ${groupKey == AppConstants.vodGroupContinue ? 'last_w DESC' : orderBy}
      LIMIT 2000
      ''', args);

    return rows.map(_seriesFromAggRow).toList();
  }

  SeriesSummary _seriesFromAggRow(Map<String, Object?> r) {
    final rawXtSid = (r['xt_sid'] as String?)?.trim() ?? '';
    final urlXtSid = (r['xt_sid_url'] as String?)?.trim() ?? '';
    final xtSid = rawXtSid.isNotEmpty ? rawXtSid : urlXtSid;
    return SeriesSummary(
      playlistId: (r['pl_id'] as int?) ?? 0,
      seriesName: (r['s_name'] as String?) ?? 'Serie',
      normalizedTitle: (r['norm_title'] as String?) ?? '',
      groupName: (r['grp'] as String?) ?? 'Series',
      platform: (r['plat'] as String?) ?? 'Otros',
      canonicalGenre: (r['c_genre'] as String?) ?? 'Otros',
      posterUrl: r['poster'] as String?,
      backdropUrl: r['backdrop'] as String?,
      year: r['max_year'] as int?,
      rating: (r['max_rating'] as num?)?.toDouble(),
      ratingSource: r['r_src'] as String?,
      imdbRating: (r['max_imdb'] as num?)?.toDouble(),
      letterboxdRating: (r['max_lb'] as num?)?.toDouble(),
      tmdbRating: (r['max_tmdb'] as num?)?.toDouble(),
      voteCount: (r['max_votes'] as int?) ?? 0,
      rankScore: (r['max_rank'] as num?)?.toDouble() ?? 5.5,
      plot: r['plot_txt'] as String?,
      genres: r['genres_txt'] as String?,
      castNames: r['cast_txt'] as String?,
      director: r['dir_txt'] as String?,
      imdbId: r['imdb'] as String?,
      xtreamSeriesId: xtSid.isEmpty ? null : xtSid,
      seasonCount: (r['seasons_cnt'] as int?) ?? 1,
      episodeCount: (r['real_ep_cnt'] as int?) ?? 0,
      isFavorite: ((r['fav'] as int?) ?? 0) == 1,
      lastWatchedMs: r['last_w'] as int?,
      metadataFetched: ((r['meta_ok'] as int?) ?? 0) == 1,
    );
  }

  /// Builds the Nuvio/Netflix cinematic home payload for Movies OR Series.
  Future<VodHomeData> getVodHomeData(
    MediaContentType type, {
    int? playlistId,
  }) async {
    final db = await database;
    final t = type.name;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final plArgs = playlistId != null ? <Object?>[t, playlistId] : <Object?>[t];

    final countExpr = type == MediaContentType.series
        ? 'COUNT(DISTINCT COALESCE(series_name, clean_title))'
        : 'COUNT(DISTINCT normalized_title)';

    final today = DateTime.now();
    final curYear = today.year;
    final latestMinYear = curYear - VodTaxonomy.latestFallbackLookbackYears;
    final latestMaxYear = curYear + 1;

    final Future<List<VodItem>> continueFuture = type == MediaContentType.series
        ? _loadSeriesContinueWatching(db, playlistId: playlistId)
        : db
              .query(
                'vod_items',
                where:
                    'content_type = ? AND is_watched = 0 AND resume_position_sec >= 10 AND (duration_sec <= 0 OR CAST(resume_position_sec AS REAL) / duration_sec < 0.94)$plClause',
                whereArgs: plArgs,
                orderBy: 'last_watched_ms DESC',
                limit: 12,
              )
              .then((rows) => rows.map(VodItem.fromMap).toList());

    final Future<dynamic> latestCandidatesFuture = type == MediaContentType.movie
        ? db.rawQuery('''
            SELECT *
            FROM vod_items
            WHERE content_type = 'movie'
              AND year IS NOT NULL
              AND year >= ?
              AND year <= ?
              AND COALESCE(
                CASE WHEN rating > 0 THEN rating END,
                CASE WHEN imdb_rating > 0 THEN imdb_rating END,
                CASE WHEN tmdb_rating > 0 THEN tmdb_rating END
              ) >= ?$plClause
            ORDER BY
              year DESC,
              rank_score DESC,
              COALESCE(
                CASE WHEN rating > 0 THEN rating END,
                CASE WHEN imdb_rating > 0 THEN imdb_rating END,
                CASE WHEN tmdb_rating > 0 THEN tmdb_rating END
              ) DESC
            LIMIT 300
            ''', [
              latestMinYear,
              latestMaxYear,
              VodTaxonomy.latestMovieMinRating,
              ?playlistId,
            ]).then((rows) => rows.map(VodItem.fromMap).toList())
        : db.rawQuery('''
            SELECT
              MIN(playlist_id) AS pl_id,
              COALESCE(series_name, clean_title) AS s_name,
              MIN(normalized_title) AS norm_title,
              MIN(group_name) AS grp,
              MIN(platform) AS plat,
              MIN(canonical_genre) AS c_genre,
              MAX(poster_url) AS poster,
              MAX(backdrop_url) AS backdrop,
              MAX(year) AS max_year,
              MAX(CASE WHEN rating > 0 THEN rating END) AS max_rating,
              MAX(rating_source) AS r_src,
              MAX(CASE WHEN imdb_rating > 0 THEN imdb_rating END) AS max_imdb,
              MAX(letterboxd_rating) AS max_lb,
              MAX(CASE WHEN tmdb_rating > 0 THEN tmdb_rating END) AS max_tmdb,
              MAX(vote_count) AS max_votes,
              MAX(rank_score) AS max_rank,
              MAX(plot) AS plot_txt,
              MAX(genres) AS genres_txt,
              MAX(cast_names) AS cast_txt,
              MAX(director) AS dir_txt,
              MAX(imdb_id) AS imdb,
              MAX(xtream_series_id) AS xt_sid,
              MAX(CASE WHEN stream_url LIKE 'xtream-series://%' THEN SUBSTR(stream_url, 17) END) AS xt_sid_url,
              COUNT(DISTINCT COALESCE(season_number, 1)) AS seasons_cnt,
              SUM(CASE WHEN stream_url LIKE 'xtream-series://%' THEN 0 ELSE 1 END) AS real_ep_cnt,
              MAX(is_favorite) AS fav,
              MAX(last_watched_ms) AS last_w,
              MAX(metadata_fetched) AS meta_ok
            FROM vod_items
            WHERE content_type = 'series'$plClause
            GROUP BY CASE
              WHEN normalized_title IS NOT NULL AND normalized_title != '' THEN normalized_title
              ELSE COALESCE(series_name, clean_title)
            END
            HAVING max_year IS NOT NULL
              AND max_year >= ?
              AND max_year <= ?
              AND COALESCE(max_rating, max_imdb, max_tmdb) >= ?
            ORDER BY
              max_year DESC,
              max_rank DESC,
              COALESCE(max_rating, max_imdb, max_tmdb) DESC
            LIMIT 300
            ''', [
              ?playlistId,
              latestMinYear,
              latestMaxYear,
              VodTaxonomy.latestSeriesFallbackMinRating,
            ]).then((rows) => rows.map(_seriesFromAggRow).toList());

    final baseResults = await Future.wait<dynamic>([
      continueFuture,
      db.rawQuery('''
        SELECT platform, $countExpr AS cnt
        FROM vod_items
        WHERE content_type = ?$plClause
        GROUP BY platform
        ''', plArgs),
      db.rawQuery('''
        SELECT canonical_genre, $countExpr AS cnt,
               MAX(CASE WHEN backdrop_url IS NOT NULL THEN backdrop_url ELSE poster_url END) AS preview_img
        FROM vod_items
        WHERE content_type = ? AND canonical_genre != 'Otros'$plClause
        GROUP BY canonical_genre
        ORDER BY cnt DESC
        ''', plArgs),
      db.rawQuery('''
        SELECT
          CASE
            WHEN year >= 2020 AND year <= 2029 THEN '20s'
            WHEN year >= 2010 AND year <= 2019 THEN '10s'
            WHEN year >= 2000 AND year <= 2009 THEN '00s'
            WHEN year >= 1990 AND year <= 1999 THEN '90s'
            WHEN year >= 1980 AND year <= 1989 THEN '80s'
            WHEN year >= 1900 AND year <= 1979 THEN 'classic'
            ELSE NULL
          END AS dec_id,
          $countExpr AS cnt
        FROM vod_items
        WHERE content_type = ? AND year IS NOT NULL$plClause
        GROUP BY dec_id
        ''', plArgs),
      queryPeopleShelves(type, playlistId: playlistId),
      type == MediaContentType.movie
          ? queryUnifiedMovies(
              playlistId: playlistId,
              sortMode: VodSortMode.acclaimed,
              limit: dailyTopMoviesPoolLimit,
            )
          : queryUnifiedSeries(
              playlistId: playlistId,
              sortMode: VodSortMode.acclaimed,
              limit: dailyTopSeriesPoolLimit,
            ),
      latestCandidatesFuture,
    ]);

    final continueWatching = baseResults[0] as List<VodItem>;
    final platRows = baseResults[1] as List<Map<String, Object?>>;
    final genreRowsRaw = baseResults[2] as List<Map<String, Object?>>;
    final decadeRows = baseResults[3] as List<Map<String, Object?>>;
    final people =
        baseResults[4]
            as ({
              List<PersonShelfCard> directors,
              List<PersonShelfCard> actors,
            });

    final platformCounts = <String, int>{};
    for (final r in platRows) {
      final pName = (r['platform'] as String?) ?? 'Otros';
      platformCounts[pName] = (r['cnt'] as int?) ?? 0;
    }

    final genreCards = <GenreShelfCard>[];
    final availableGenres = <String>{};
    for (final r in genreRowsRaw) {
      final g = (r['canonical_genre'] as String?) ?? 'Otros';
      final cnt = (r['cnt'] as int?) ?? 0;
      if (cnt <= 0) continue;
      availableGenres.add(g);
      genreCards.add(
        GenreShelfCard(
          genre: g,
          count: cnt,
          previewImageUrl: r['preview_img'] as String?,
        ),
      );
    }

    final decadeCounts = <String, int>{};
    for (final r in decadeRows) {
      final id = r['dec_id'] as String?;
      final cnt = (r['cnt'] as int?) ?? 0;
      if (id != null && cnt > 0) decadeCounts[id] = cnt;
    }

    if (type == MediaContentType.movie) {
      final acclaimedPool = VodTaxonomy.dedupeMoviesBestQuality(
        baseResults[5] as List<VodItem>,
      );
      final latestCandidates = VodTaxonomy.dedupeMoviesBestQuality(
        baseResults[6] as List<VodItem>,
      );
      final latestQualityMovies = VodTaxonomy.selectLatestQuality<VodItem>(
        latestCandidates,
        referenceYear: curYear,
        keyOf: VodTaxonomy.canonicalMovieDedupeKey,
        yearOf: (m) => m.year,
        ratingOf: (m) => VodTaxonomy.effectiveQualityRating(
          m.rating,
          m.imdbRating,
          m.tmdbRating,
        ),
        rankScoreOf: (m) => m.rankScore,
        titleOf: (m) => m.cleanTitle.isNotEmpty ? m.cleanTitle : m.title,
        groupOf: (m) => m.groupName,
        genreOf: (m) => m.canonicalGenre,
        genresTextOf: (m) => m.genres,
        imdbRatingOf: (m) => m.imdbRating,
        voteCountOf: (m) => m.voteCount,
        dateSeed: today,
        minRating: VodTaxonomy.latestMovieMinRating,
        count: 25,
      );
      final top25 = VodTaxonomy.selectDailyTop<VodItem>(
        acclaimedPool,
        count: 25,
        heroVarietySlots: 7,
        date: today,
        salt: 'movies',
        keyOf: VodTaxonomy.canonicalMovieDedupeKey,
        scoreOf: (m) => m.rankScore,
        genreOf: (m) => m.canonicalGenre,
      );
      final hero = top25
          .where(
            (m) =>
                (m.backdropUrl != null && m.backdropUrl!.startsWith('http')) ||
                (m.posterUrl != null && m.posterUrl!.startsWith('http')),
          )
          .take(7)
          .toList();
      const shelfGenres = [
        'Acción',
        'Thriller',
        'Ciencia Ficción',
        'Drama',
        'Comedia',
        'Animación',
      ];
      final activeShelfGenres = shelfGenres
          .where(availableGenres.contains)
          .toList();
      final genreResults = await Future.wait(
        activeShelfGenres.map(
          (g) => queryUnifiedMovies(
            playlistId: playlistId,
            genre: g,
            sortMode: VodSortMode.acclaimed,
            limit: 60,
          ),
        ),
      );
      final movieGenreRows = <String, List<VodItem>>{};
      for (var i = 0; i < activeShelfGenres.length; i++) {
        final genre = activeShelfGenres[i];
        final pool = VodTaxonomy.dedupeMoviesBestQuality(genreResults[i]);
        if (pool.isNotEmpty) {
          movieGenreRows[genre] = VodTaxonomy.selectDailyTop<VodItem>(
            pool,
            count: 18,
            heroVarietySlots: 0,
            date: today,
            salt: 'movie_genre_$genre',
            keyOf: VodTaxonomy.canonicalMovieDedupeKey,
            scoreOf: (m) => m.rankScore,
          );
        }
      }

      final polishedGenreCards = genreCards.map((card) {
        final row = movieGenreRows[card.genre];
        if (row != null && row.isNotEmpty) {
          final best = row.first;
          final img =
              (best.backdropUrl != null && best.backdropUrl!.startsWith('http'))
              ? best.backdropUrl
              : best.posterUrl;
          if (img != null && img.startsWith('http')) {
            return GenreShelfCard(
              genre: card.genre,
              count: card.count,
              previewImageUrl: img,
            );
          }
        }
        return card;
      }).toList();

      return VodHomeData(
        heroMovies: hero,
        continueWatching: continueWatching,
        latestQualityMovies: latestQualityMovies,
        topMovies: top25,
        platformCounts: platformCounts,
        genreCards: polishedGenreCards,
        decadeCounts: decadeCounts,
        directorCards: people.directors,
        actorCards: people.actors,
        movieGenreRows: movieGenreRows,
      );
    } else {
      final acclaimedPool = baseResults[5] as List<SeriesSummary>;
      final latestCandidates = baseResults[6] as List<SeriesSummary>;
      final latestQualitySeries =
          VodTaxonomy.selectLatestQuality<SeriesSummary>(
            latestCandidates,
            referenceYear: curYear,
            keyOf: (s) => s.normalizedTitle.isNotEmpty
                ? s.normalizedTitle
                : s.seriesName,
            yearOf: (s) => s.year,
            ratingOf: (s) => VodTaxonomy.effectiveQualityRating(
              s.rating,
              s.imdbRating,
              s.tmdbRating,
            ),
            rankScoreOf: (s) => s.rankScore,
            titleOf: (s) => s.seriesName,
            groupOf: (s) => s.groupName,
            genreOf: (s) => s.canonicalGenre,
            genresTextOf: (s) => s.genres,
            imdbRatingOf: (s) => s.imdbRating,
            voteCountOf: (s) => s.voteCount,
            dateSeed: today,
            minRating: VodTaxonomy.latestSeriesMinRating,
            fallbackMinRating: VodTaxonomy.latestSeriesFallbackMinRating,
            count: 25,
          );
      final top25 = VodTaxonomy.selectDailyTop<SeriesSummary>(
        acclaimedPool,
        count: 25,
        heroVarietySlots: 7,
        date: today,
        salt: 'series',
        keyOf: (s) => s.normalizedTitle,
        scoreOf: (s) => s.rankScore,
        genreOf: (s) => s.canonicalGenre,
      );
      final hero = top25
          .where(
            (s) =>
                (s.backdropUrl != null && s.backdropUrl!.startsWith('http')) ||
                (s.posterUrl != null && s.posterUrl!.startsWith('http')),
          )
          .take(7)
          .toList();
      const shelfGenres = [
        'Drama',
        'Thriller',
        'Acción',
        'Ciencia Ficción',
        'Comedia',
        'Animación',
      ];
      final activeShelfGenres = shelfGenres
          .where(availableGenres.contains)
          .toList();
      final genreResults = await Future.wait(
        activeShelfGenres.map(
          (g) => queryUnifiedSeries(
            playlistId: playlistId,
            genre: g,
            sortMode: VodSortMode.acclaimed,
            limit: 60,
          ),
        ),
      );
      final seriesGenreRows = <String, List<SeriesSummary>>{};
      for (var i = 0; i < activeShelfGenres.length; i++) {
        final genre = activeShelfGenres[i];
        final pool = genreResults[i];
        if (pool.isNotEmpty) {
          seriesGenreRows[genre] = VodTaxonomy.selectDailyTop<SeriesSummary>(
            pool,
            count: 18,
            heroVarietySlots: 0,
            date: today,
            salt: 'series_genre_$genre',
            keyOf: (s) => s.normalizedTitle,
            scoreOf: (s) => s.rankScore,
          );
        }
      }

      final polishedGenreCards = genreCards.map((card) {
        final row = seriesGenreRows[card.genre];
        if (row != null && row.isNotEmpty) {
          final best = row.first;
          final img =
              (best.backdropUrl != null && best.backdropUrl!.startsWith('http'))
              ? best.backdropUrl
              : best.posterUrl;
          if (img != null && img.startsWith('http')) {
            return GenreShelfCard(
              genre: card.genre,
              count: card.count,
              previewImageUrl: img,
            );
          }
        }
        return card;
      }).toList();

      return VodHomeData(
        heroSeries: hero,
        continueWatching: continueWatching,
        latestQualitySeries: latestQualitySeries,
        topSeries: top25,
        platformCounts: platformCounts,
        genreCards: polishedGenreCards,
        decadeCounts: decadeCounts,
        directorCards: people.directors,
        actorCards: people.actors,
        seriesGenreRows: seriesGenreRows,
      );
    }
  }

  /// Shared acclaimed pool limits between [getVodHomeDataLite] and
  /// [getVodHomeData] so upgrading from lite to full on the same day never
  /// changes the daily Top 25 / Hero selection or reloads Home posters.
  static const int dailyTopMoviesPoolLimit = 300;
  static const int dailyTopSeriesPoolLimit = 220;

  /// Lightweight Home-only VOD summary executing only 2 indexed queries
  /// (`continueWatching` + daily Top pool) without platform/genre/decade
  /// GROUP BY scans, people shelves, or genre rows.
  Future<VodHomeData> getVodHomeDataLite(
    MediaContentType type, {
    int? playlistId,
  }) async {
    final db = await database;
    final t = type.name;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final plArgs =
        playlistId != null ? <Object?>[t, playlistId] : <Object?>[t];

    final Future<List<VodItem>> continueFuture = type == MediaContentType.series
        ? _loadSeriesContinueWatching(db, playlistId: playlistId)
        : db
              .query(
                'vod_items',
                where:
                    'content_type = ? AND is_watched = 0 AND resume_position_sec >= 10 AND (duration_sec <= 0 OR CAST(resume_position_sec AS REAL) / duration_sec < 0.94)$plClause',
                whereArgs: plArgs,
                orderBy: 'last_watched_ms DESC',
                limit: 12,
              )
              .then((rows) => rows.map(VodItem.fromMap).toList());

    final today = DateTime.now();

    if (type == MediaContentType.movie) {
      final results = await Future.wait<dynamic>([
        continueFuture,
        queryUnifiedMovies(
          playlistId: playlistId,
          sortMode: VodSortMode.acclaimed,
          limit: dailyTopMoviesPoolLimit,
        ),
      ]);
      final continueWatching = results[0] as List<VodItem>;
      final acclaimedPool = VodTaxonomy.dedupeMoviesBestQuality(
        results[1] as List<VodItem>,
      );
      final top25 = VodTaxonomy.selectDailyTop<VodItem>(
        acclaimedPool,
        count: 25,
        heroVarietySlots: 7,
        date: today,
        salt: 'movies',
        keyOf: VodTaxonomy.canonicalMovieDedupeKey,
        scoreOf: (m) => m.rankScore,
        genreOf: (m) => m.canonicalGenre,
      );
      final hero = top25
          .where(
            (m) =>
                (m.backdropUrl != null && m.backdropUrl!.startsWith('http')) ||
                (m.posterUrl != null && m.posterUrl!.startsWith('http')),
          )
          .take(7)
          .toList();
      return VodHomeData(
        heroMovies: hero,
        continueWatching: continueWatching,
        topMovies: top25,
      );
    } else {
      final results = await Future.wait<dynamic>([
        continueFuture,
        queryUnifiedSeries(
          playlistId: playlistId,
          sortMode: VodSortMode.acclaimed,
          limit: dailyTopSeriesPoolLimit,
        ),
      ]);
      final continueWatching = results[0] as List<VodItem>;
      final acclaimedPool = results[1] as List<SeriesSummary>;
      final top25 = VodTaxonomy.selectDailyTop<SeriesSummary>(
        acclaimedPool,
        count: 25,
        heroVarietySlots: 7,
        date: today,
        salt: 'series',
        keyOf: (s) => s.normalizedTitle,
        scoreOf: (s) => s.rankScore,
        genreOf: (s) => s.canonicalGenre,
      );
      final hero = top25
          .where(
            (s) =>
                (s.backdropUrl != null && s.backdropUrl!.startsWith('http')) ||
                (s.posterUrl != null && s.posterUrl!.startsWith('http')),
          )
          .take(7)
          .toList();
      return VodHomeData(
        heroSeries: hero,
        continueWatching: continueWatching,
        topSeries: top25,
      );
    }
  }

  /// Aggregates the most frequent directors and actors across top enriched movies
  /// or series, unifying diacritic/punctuation variants (`Penélope Cruz` ==
  /// `Penelope Cruz`) and offloading heavy aggregation off the UI isolate.
  Future<({List<PersonShelfCard> directors, List<PersonShelfCard> actors})>
  queryPeopleShelves(MediaContentType type, {int? playlistId}) async {
    final db = await database;
    final t = type.name;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final args = playlistId != null ? <Object?>[t, playlistId] : <Object?>[t];

    final rows = await db.rawQuery('''
      SELECT
        COALESCE(series_name, clean_title) AS title_key,
        MAX(cast_names) AS cast_txt,
        MAX(director) AS dir_txt,
        MAX(rank_score) AS top_rank,
        MAX(CASE WHEN backdrop_url IS NOT NULL THEN backdrop_url ELSE poster_url END) AS preview_img
      FROM vod_items
      WHERE content_type = ?
        AND ((cast_names IS NOT NULL AND cast_names != '')
          OR (director IS NOT NULL AND director != ''))$plClause
      GROUP BY normalized_title
      ORDER BY top_rank DESC
      LIMIT 1500
      ''', args);

    if (rows.isEmpty) {
      return (
        directors: const <PersonShelfCard>[],
        actors: const <PersonShelfCard>[],
      );
    }

    if (rows.length >= 100) {
      return Isolate.run(() => _aggregatePeopleShelves(rows));
    }
    return _aggregatePeopleShelves(rows);
  }

  /// Returns top-ranked movies still missing cast or director metadata so background
  /// credits hydration can populate Director/Actor shelves across the catalog.
  Future<List<VodItem>> getMoviesPendingCredits({
    int? playlistId,
    int limit = 160,
  }) async {
    final db = await database;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final args = playlistId != null ? <Object?>[playlistId] : const <Object?>[];
    final rows = await db.query(
      'vod_items',
      where:
          "content_type = 'movie' AND ((cast_names IS NULL OR cast_names = '') OR (director IS NULL OR director = ''))$plClause",
      whereArgs: args,
      orderBy: 'rank_score DESC, CASE WHEN rating IS NULL THEN 1 ELSE 0 END ASC, rating DESC',
      limit: limit * 2,
    );
    final seen = <String>{};
    final out = <VodItem>[];
    for (final r in rows) {
      final item = VodItem.fromMap(r);
      final key = item.normalizedTitle.isNotEmpty
          ? '${item.normalizedTitle}_${item.year ?? ""}'
          : '${item.id}';
      if (seen.add(key)) {
        out.add(item);
        if (out.length >= limit) break;
      }
    }
    return out;
  }

  /// Picks the longest pure-ASCII word from [person] for fast SQL pre-filtering
  /// before exact accent-insensitive verification in Dart.
  static String? _asciiPrefilterToken(String person) {
    final cleaned = VodTaxonomy.cleanPersonDisplayName(person) ?? person.trim();
    final parts =
        cleaned
            .split(RegExp(r'\s+'))
            .where((p) => p.length >= 3 && p.codeUnits.every((c) => c < 128))
            .toList()
          ..sort((a, b) => b.length.compareTo(a.length));
    return parts.isNotEmpty ? parts.first : null;
  }

  /// Unified cross-platform Movie explorer combining Platform × Genre × Decade × Favorites × Search.
  Future<List<VodItem>> queryUnifiedMovies({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) async {
    final db = await database;
    final whereParts = <String>["content_type = 'movie'"];
    final args = <Object?>[];

    if (playlistId != null) {
      whereParts.add('playlist_id = ?');
      args.add(playlistId);
    }
    if (platform != null && platform.isNotEmpty) {
      whereParts.add('platform = ?');
      args.add(platform);
    }
    if (genre != null && genre.isNotEmpty) {
      whereParts.add('canonical_genre = ?');
      args.add(genre);
    }
    if (decadeId != null && decadeId.isNotEmpty) {
      final d = VodTaxonomy.decades.where((x) => x.$1 == decadeId).firstOrNull;
      if (d != null) {
        whereParts.add('year >= ? AND year <= ?');
        args.add(d.$3);
        args.add(d.$4);
      }
    }
    final hasPersonFilter = person != null && person.trim().isNotEmpty;
    if (hasPersonFilter) {
      final token = _asciiPrefilterToken(person);
      if (token != null) {
        final like = '%$token%';
        whereParts.add('(cast_names LIKE ? OR director LIKE ?)');
        args.add(like);
        args.add(like);
      } else {
        whereParts.add(
          "((cast_names IS NOT NULL AND cast_names != '') OR (director IS NOT NULL AND director != ''))",
        );
      }
    }
    if (onlyFavorites) {
      whereParts.add('is_favorite = 1');
    }
    final hasSearchQuery = searchQuery != null && searchQuery.trim().isNotEmpty;
    if (hasSearchQuery) {
      final trimmed = searchQuery.trim();
      final like = '%$trimmed%';
      final normQ = ChannelNameNormalizer.normalize(trimmed);
      if (normQ.isNotEmpty) {
        whereParts.add(
          '(clean_title LIKE ? OR title LIKE ? OR normalized_title LIKE ? OR cast_names LIKE ? OR director LIKE ?)',
        );
        args.add(like);
        args.add(like);
        args.add('%$normQ%');
        args.add(like);
        args.add(like);
      } else {
        whereParts.add(
          '(clean_title LIKE ? OR title LIKE ? OR cast_names LIKE ? OR director LIKE ?)',
        );
        args.add(like);
        args.add(like);
        args.add(like);
        args.add(like);
      }
    }

    final orderBy = switch (sortMode) {
      VodSortMode.acclaimed => 'rank_score DESC, CASE WHEN rating IS NULL THEN 1 ELSE 0 END ASC, rating DESC, year DESC',
      VodSortMode.ratingDesc => 'CASE WHEN rating IS NULL THEN 1 ELSE 0 END ASC, rating DESC, rank_score DESC, year DESC',
      VodSortMode.yearDesc => 'CASE WHEN year IS NULL THEN 1 ELSE 0 END ASC, year DESC, rank_score DESC',
      VodSortMode.titleAsc => 'clean_title COLLATE NOCASE ASC',
    };

    final rows = await db.query(
      'vod_items',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: orderBy,
      limit: hasPersonFilter ? limit * 6 : limit * 2,
    );

    final rawItems = <VodItem>[];
    for (final r in rows) {
      final item = VodItem.fromMap(r);
      if (hasPersonFilter &&
          !VodTaxonomy.matchesPerson(item.castNames, person) &&
          !VodTaxonomy.matchesPerson(item.director, person)) {
        continue;
      }
      rawItems.add(item);
    }
    final deduped = VodTaxonomy.dedupeMoviesBestQuality(rawItems);
    return deduped.length > limit ? deduped.sublist(0, limit) : deduped;
  }

  /// Unified cross-platform Series explorer combining Platform × Genre × Decade × Favorites × Search.
  Future<List<SeriesSummary>> queryUnifiedSeries({
    int? playlistId,
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String? searchQuery,
    VodSortMode sortMode = VodSortMode.acclaimed,
    int limit = 250,
  }) async {
    final db = await database;
    final whereParts = <String>["content_type = 'series'"];
    final args = <Object?>[];

    if (playlistId != null) {
      whereParts.add('playlist_id = ?');
      args.add(playlistId);
    }
    if (platform != null && platform.isNotEmpty) {
      whereParts.add('platform = ?');
      args.add(platform);
    }
    if (genre != null && genre.isNotEmpty) {
      whereParts.add('canonical_genre = ?');
      args.add(genre);
    }
    if (decadeId != null && decadeId.isNotEmpty) {
      final d = VodTaxonomy.decades.where((x) => x.$1 == decadeId).firstOrNull;
      if (d != null) {
        whereParts.add('year >= ? AND year <= ?');
        args.add(d.$3);
        args.add(d.$4);
      }
    }
    final hasPersonFilter = person != null && person.trim().isNotEmpty;
    if (hasPersonFilter) {
      final token = _asciiPrefilterToken(person);
      if (token != null) {
        final like = '%$token%';
        whereParts.add('(cast_names LIKE ? OR director LIKE ?)');
        args.add(like);
        args.add(like);
      } else {
        whereParts.add(
          "((cast_names IS NOT NULL AND cast_names != '') OR (director IS NOT NULL AND director != ''))",
        );
      }
    }
    if (onlyFavorites) {
      whereParts.add('is_favorite = 1');
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final trimmed = searchQuery.trim();
      final like = '%$trimmed%';
      final normQ = ChannelNameNormalizer.normalize(trimmed);
      if (normQ.isNotEmpty) {
        whereParts.add(
          '(series_name LIKE ? OR clean_title LIKE ? OR normalized_title LIKE ? OR cast_names LIKE ? OR director LIKE ?)',
        );
        args.add(like);
        args.add(like);
        args.add('%$normQ%');
        args.add(like);
        args.add(like);
      } else {
        whereParts.add(
          '(series_name LIKE ? OR clean_title LIKE ? OR cast_names LIKE ? OR director LIKE ?)',
        );
        args.add(like);
        args.add(like);
        args.add(like);
        args.add(like);
      }
    }

    final orderBy = switch (sortMode) {
      VodSortMode.acclaimed => 'max_rank DESC, CASE WHEN max_rating IS NULL THEN 1 ELSE 0 END ASC, max_rating DESC',
      VodSortMode.ratingDesc => 'CASE WHEN max_rating IS NULL THEN 1 ELSE 0 END ASC, max_rating DESC, max_rank DESC',
      VodSortMode.yearDesc => 'CASE WHEN max_year IS NULL THEN 1 ELSE 0 END ASC, max_year DESC, max_rank DESC',
      VodSortMode.titleAsc => 's_name COLLATE NOCASE ASC',
    };

    final queryLimit = hasPersonFilter ? limit * 4 : limit;
    final rows = await db.rawQuery('''
      SELECT
        MIN(playlist_id) AS pl_id,
        COALESCE(series_name, clean_title) AS s_name,
        MIN(normalized_title) AS norm_title,
        MIN(group_name) AS grp,
        MIN(platform) AS plat,
        MIN(canonical_genre) AS c_genre,
        MAX(poster_url) AS poster,
        MAX(backdrop_url) AS backdrop,
        MAX(year) AS max_year,
        MAX(rating) AS max_rating,
        MAX(rating_source) AS r_src,
        MAX(imdb_rating) AS max_imdb,
        MAX(letterboxd_rating) AS max_lb,
        MAX(tmdb_rating) AS max_tmdb,
        MAX(vote_count) AS max_votes,
        MAX(rank_score) AS max_rank,
        MAX(plot) AS plot_txt,
        MAX(genres) AS genres_txt,
        MAX(cast_names) AS cast_txt,
        MAX(director) AS dir_txt,
        MAX(imdb_id) AS imdb,
        MAX(xtream_series_id) AS xt_sid,
        MAX(CASE WHEN stream_url LIKE 'xtream-series://%' THEN SUBSTR(stream_url, 17) END) AS xt_sid_url,
        COUNT(DISTINCT COALESCE(season_number, 1)) AS seasons_cnt,
        SUM(CASE WHEN stream_url LIKE 'xtream-series://%' THEN 0 ELSE 1 END) AS real_ep_cnt,
        MAX(is_favorite) AS fav,
        MAX(last_watched_ms) AS last_w,
        MAX(metadata_fetched) AS meta_ok
      FROM vod_items
      WHERE ${whereParts.join(' AND ')}
      GROUP BY normalized_title
      ORDER BY $orderBy
      LIMIT $queryLimit
      ''', args);

    final mapped = rows.map(_seriesFromAggRow);
    if (!hasPersonFilter) {
      return mapped.toList();
    }
    return mapped
        .where(
          (s) =>
              VodTaxonomy.matchesPerson(s.castNames, person) ||
              VodTaxonomy.matchesPerson(s.director, person),
        )
        .take(limit)
        .toList();
  }

  Future<List<VodItem>> getEpisodesForSeries(
    String seriesName, {
    int? playlistId,
  }) async {
    final db = await database;
    const nonStubClause =
        "NOT (stream_url >= 'xtream-series://' AND stream_url < 'xtream-series:/0')";
    final where = playlistId != null
        ? "content_type = 'series' AND playlist_id = ? AND (series_name = ? OR (series_name IS NULL AND clean_title = ?)) AND $nonStubClause"
        : "content_type = 'series' AND (series_name = ? OR (series_name IS NULL AND clean_title = ?)) AND $nonStubClause";
    final args = playlistId != null
        ? [playlistId, seriesName, seriesName]
        : [seriesName, seriesName];
    var rows = await db.query(
      'vod_items',
      where: where,
      whereArgs: args,
      orderBy: 'COALESCE(season_number, 1) ASC, COALESCE(episode_number, 1) ASC, id ASC',
    );
    if (rows.isEmpty) {
      final normalized = ChannelNameNormalizer.normalize(seriesName);
      if (normalized.isNotEmpty) {
        final normWhere = playlistId != null
            ? "content_type = 'series' AND playlist_id = ? AND normalized_title = ? AND $nonStubClause"
            : "content_type = 'series' AND normalized_title = ? AND $nonStubClause";
        final normArgs = playlistId != null
            ? [playlistId, normalized]
            : [normalized];
        rows = await db.query(
          'vod_items',
          where: normWhere,
          whereArgs: normArgs,
          orderBy: 'COALESCE(season_number, 1) ASC, COALESCE(episode_number, 1) ASC, id ASC',
        );
      }
    }
    return rows.map(VodItem.fromMap).toList();
  }

  /// Finds the playlist owning the Xtream series id for [seriesName].
  /// Needed when aggregated summaries mix playlists or the caller only has an
  /// episode/item without a [SeriesSummary].
  Future<({int playlistId, String xtreamSeriesId})?> findXtreamSeriesReference(
    String seriesName, {
    String? normalizedTitle,
    int? preferredPlaylistId,
  }) async {
    final all = await findAllXtreamSeriesReferences(
      seriesName,
      normalizedTitle: normalizedTitle,
      preferredPlaylistId: preferredPlaylistId,
    );
    return all.isEmpty ? null : all.first;
  }

  /// Finds all playlists that own an Xtream series id for [seriesName],
  /// ordered with [preferredPlaylistId] first and newest playlists next so
  /// episode fetches can fall back if one Xtream server rejects `get_series_info`.
  Future<List<({int playlistId, String xtreamSeriesId})>>
  findAllXtreamSeriesReferences(
    String seriesName, {
    String? normalizedTitle,
    int? preferredPlaylistId,
  }) async {
    final db = await database;
    final cleanName = seriesName.trim();
    final normalized = (normalizedTitle ?? '').trim().isNotEmpty
        ? normalizedTitle!.trim()
        : ChannelNameNormalizer.normalize(cleanName);
    final rows = await db.query(
      'vod_items',
      columns: ['playlist_id', 'xtream_series_id', 'stream_url'],
      where: "content_type = 'series' AND ((xtream_series_id IS NOT NULL AND TRIM(xtream_series_id) != '') OR stream_url LIKE 'xtream-series://%') AND (COALESCE(series_name, clean_title) = ? OR (normalized_title = ? AND ? != ''))",
      whereArgs: [cleanName, normalized, normalized],
      orderBy: 'playlist_id DESC',
    );
    if (rows.isEmpty) return const [];

    final refs = <({int playlistId, String xtreamSeriesId})>[];
    final seenPlaylists = <int>{};
    void addRow(Map<String, Object?> row) {
      final playlistId = row['playlist_id'] as int?;
      if (playlistId == null || !seenPlaylists.add(playlistId)) return;
      var xtreamId = (row['xtream_series_id'] as String?)?.trim() ?? '';
      if (xtreamId.isEmpty) {
        xtreamId =
            deriveXtreamSeriesIdFromStreamUrl(row['stream_url'] as String?) ??
            '';
      }
      if (xtreamId.isEmpty) return;
      refs.add((playlistId: playlistId, xtreamSeriesId: xtreamId));
    }

    if (preferredPlaylistId != null) {
      for (final row in rows) {
        if ((row['playlist_id'] as int?) == preferredPlaylistId) {
          addRow(row);
        }
      }
    }
    for (final row in rows) {
      addRow(row);
    }
    return refs;
  }

  Future<void> replaceSeriesEpisodes(
    int playlistId,
    String seriesName,
    List<VodItem> episodes,
  ) async {
    if (episodes.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      final existing = await txn.query(
        'vod_items',
        columns: [
          'stream_url',
          'is_watched',
          'resume_position_sec',
          'duration_sec',
          'last_watched_ms',
          'cast_names',
          'director',
          'plot',
          'genres',
          'backdrop_url',
          'poster_url',
          'imdb_id',
          'imdb_rating',
          'letterboxd_rating',
          'tmdb_rating',
          'vote_count',
          'rank_score',
          'is_favorite',
          'metadata_fetched',
        ],
        where: "content_type = 'series' AND playlist_id = ? AND COALESCE(series_name, clean_title) = ?",
        whereArgs: [playlistId, seriesName],
      );
      final preserved = <String, Map<String, Object?>>{};
      String? sharedCast;
      String? sharedDirector;
      String? sharedImdbId;
      double? sharedImdbRating;
      double? sharedLbRating;
      double? sharedTmdbRating;
      int sharedVotes = 0;
      bool sharedFav = false;
      bool sharedMetaFetched = false;

      for (final r in existing) {
        final u = r['stream_url'] as String?;
        if (u != null) preserved[u] = r;
        final c = r['cast_names'] as String?;
        if (c != null &&
            c.trim().isNotEmpty &&
            (sharedCast == null || c.length > sharedCast.length)) {
          sharedCast = c;
        }
        final d = r['director'] as String?;
        if (d != null &&
            d.trim().isNotEmpty &&
            (sharedDirector == null || d.length > sharedDirector.length)) {
          sharedDirector = d;
        }
        sharedImdbId ??= r['imdb_id'] as String?;
        sharedImdbRating ??= (r['imdb_rating'] as num?)?.toDouble();
        sharedLbRating ??= (r['letterboxd_rating'] as num?)?.toDouble();
        sharedTmdbRating ??= (r['tmdb_rating'] as num?)?.toDouble();
        final v = (r['vote_count'] as int?) ?? 0;
        if (v > sharedVotes) sharedVotes = v;
        if (((r['is_favorite'] as int?) ?? 0) == 1) sharedFav = true;
        if (((r['metadata_fetched'] as int?) ?? 0) == 1) {
          sharedMetaFetched = true;
        }
      }

      await txn.delete(
        'vod_items',
        where: "content_type = 'series' AND playlist_id = ? AND COALESCE(series_name, clean_title) = ?",
        whereArgs: [playlistId, seriesName],
      );

      final pendingAll = await _readPendingCloudVodProgress(txn);
      final targetNorm = ChannelNameNormalizer.normalize(seriesName);
      final matchingPending = <CloudVodProgress>[];
      final remainingPending = <CloudVodProgress>[];
      for (final p in pendingAll) {
        if (p.contentType == 'series' &&
            _pendingProgressMatchesSeries(p, targetNorm)) {
          matchingPending.add(p);
        } else {
          remainingPending.add(p);
        }
      }

      final batch = txn.batch();
      for (final ep in episodes) {
        final m = ep.toMap();
        final old = preserved[ep.streamUrl];
        if (old != null) {
          m['is_watched'] = old['is_watched'];
          m['resume_position_sec'] = old['resume_position_sec'];
          m['duration_sec'] = old['duration_sec'];
          m['last_watched_ms'] = old['last_watched_ms'];
        }
        if (matchingPending.isNotEmpty) {
          CloudVodProgress? matched;
          for (final p in matchingPending) {
            final urlMatch =
                p.streamUrl.isNotEmpty && p.streamUrl == ep.streamUrl;
            final seMatch =
                p.seasonNumber != null &&
                p.episodeNumber != null &&
                ep.seasonNumber == p.seasonNumber &&
                ep.episodeNumber == p.episodeNumber;
            if (!urlMatch && !seMatch) continue;
            if (matched == null || p.lastWatchedMs > matched.lastWatchedMs) {
              matched = p;
            }
          }
          if (matched != null && matched.lastWatchedMs > 0) {
            final curTs = (m['last_watched_ms'] as num?)?.toInt() ?? 0;
            final curWatched = ((m['is_watched'] as num?)?.toInt() ?? 0) == 1;
            if (matched.lastWatchedMs > curTs ||
                (matched.lastWatchedMs == curTs &&
                    !curWatched &&
                    matched.isWatched)) {
              m['is_watched'] = matched.isWatched ? 1 : 0;
              m['resume_position_sec'] = matched.isWatched
                  ? 0
                  : matched.resumePositionSec;
              if (matched.durationSec > 0) {
                m['duration_sec'] = matched.durationSec;
              }
              m['last_watched_ms'] = matched.lastWatchedMs;
            }
          }
        }
        if ((m['cast_names'] as String?)?.trim().isEmpty ?? true) {
          if (sharedCast != null) m['cast_names'] = sharedCast;
        }
        if ((m['director'] as String?)?.trim().isEmpty ?? true) {
          if (sharedDirector != null) m['director'] = sharedDirector;
        }
        m['imdb_id'] ??= sharedImdbId;
        m['imdb_rating'] ??= sharedImdbRating;
        m['letterboxd_rating'] ??= sharedLbRating;
        m['tmdb_rating'] ??= sharedTmdbRating;
        if (((m['vote_count'] as int?) ?? 0) == 0 && sharedVotes > 0) {
          m['vote_count'] = sharedVotes;
        }
        if (sharedFav) m['is_favorite'] = 1;
        if (sharedMetaFetched) m['metadata_fetched'] = 1;
        batch.insert('vod_items', m);
      }
      await batch.commit(noResult: true);
      if (matchingPending.isNotEmpty) {
        await _writePendingCloudVodProgress(txn, remainingPending);
      }
    });
  }

  Future<void> updateVodMetadata({
    required int vodId,
    double? rating,
    String? ratingSource,
    double? imdbRating,
    double? letterboxdRating,
    double? tmdbRating,
    int? voteCount,
    double? rankScore,
    String? posterUrl,
    String? backdropUrl,
    int? year,
    String? plot,
    String? genres,
    String? canonicalGenre,
    String? castNames,
    String? director,
    String? runtime,
    String? imdbId,
  }) async {
    final db = await database;
    final values = <String, Object?>{'metadata_fetched': 1};
    if (rating != null) values['rating'] = rating;
    if (ratingSource != null) values['rating_source'] = ratingSource;
    if (imdbRating != null) values['imdb_rating'] = imdbRating;
    if (letterboxdRating != null) {
      values['letterboxd_rating'] = letterboxdRating;
    }
    if (tmdbRating != null) values['tmdb_rating'] = tmdbRating;
    if (voteCount != null && voteCount > 0) values['vote_count'] = voteCount;
    if (rankScore != null) values['rank_score'] = rankScore;
    if (posterUrl != null && posterUrl.isNotEmpty) {
      values['poster_url'] = posterUrl;
    }
    if (backdropUrl != null && backdropUrl.isNotEmpty) {
      values['backdrop_url'] = backdropUrl;
    }
    if (year != null) values['year'] = year;
    if (plot != null && plot.isNotEmpty) values['plot'] = plot;
    if (genres != null && genres.isNotEmpty) values['genres'] = genres;
    if (canonicalGenre != null && canonicalGenre != 'Otros') {
      values['canonical_genre'] = canonicalGenre;
    }
    if (castNames != null && castNames.isNotEmpty) {
      values['cast_names'] = castNames;
    }
    if (director != null && director.isNotEmpty) {
      values['director'] = director;
    }
    if (runtime != null && runtime.isNotEmpty) values['runtime'] = runtime;
    if (imdbId != null && imdbId.isNotEmpty) values['imdb_id'] = imdbId;

    await db.update('vod_items', values, where: 'id = ?', whereArgs: [vodId]);
  }

  Future<void> updateSeriesMetadata({
    required String seriesName,
    double? rating,
    String? ratingSource,
    double? imdbRating,
    double? letterboxdRating,
    double? tmdbRating,
    int? voteCount,
    double? rankScore,
    String? posterUrl,
    String? backdropUrl,
    int? year,
    String? plot,
    String? genres,
    String? canonicalGenre,
    String? castNames,
    String? director,
    String? imdbId,
  }) async {
    final db = await database;
    final values = <String, Object?>{'metadata_fetched': 1};
    if (rating != null) values['rating'] = rating;
    if (ratingSource != null) values['rating_source'] = ratingSource;
    if (imdbRating != null) values['imdb_rating'] = imdbRating;
    if (letterboxdRating != null) {
      values['letterboxd_rating'] = letterboxdRating;
    }
    if (tmdbRating != null) values['tmdb_rating'] = tmdbRating;
    if (voteCount != null && voteCount > 0) values['vote_count'] = voteCount;
    if (rankScore != null) values['rank_score'] = rankScore;
    if (posterUrl != null && posterUrl.isNotEmpty) {
      values['poster_url'] = posterUrl;
    }
    if (backdropUrl != null && backdropUrl.isNotEmpty) {
      values['backdrop_url'] = backdropUrl;
    }
    if (year != null) values['year'] = year;
    if (plot != null && plot.isNotEmpty) values['plot'] = plot;
    if (genres != null && genres.isNotEmpty) values['genres'] = genres;
    if (canonicalGenre != null && canonicalGenre != 'Otros') {
      values['canonical_genre'] = canonicalGenre;
    }
    if (castNames != null && castNames.isNotEmpty) {
      values['cast_names'] = castNames;
    }
    if (director != null && director.isNotEmpty) {
      values['director'] = director;
    }
    if (imdbId != null && imdbId.isNotEmpty) values['imdb_id'] = imdbId;

    await db.update(
      'vod_items',
      values,
      where:
          "content_type = 'series' AND (series_name = ? OR (series_name IS NULL AND clean_title = ?))",
      whereArgs: [seriesName, seriesName],
    );
  }

  Future<void> setVodFavorite(int vodId, bool fav) async {
    final db = await database;
    await db.update(
      'vod_items',
      {'is_favorite': fav ? 1 : 0},
      where: 'id = ?',
      whereArgs: [vodId],
    );
  }

  Future<void> setSeriesFavorite(String seriesName, bool fav) async {
    final db = await database;
    await db.update(
      'vod_items',
      {'is_favorite': fav ? 1 : 0},
      where:
          "content_type = 'series' AND (series_name = ? OR (series_name IS NULL AND clean_title = ?))",
      whereArgs: [seriesName, seriesName],
    );
  }

  Future<List<VodItem>> _loadSeriesContinueWatching(
    Database db, {
    int? playlistId,
  }) async {
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final plArgs = playlistId != null
        ? <Object?>[playlistId]
        : const <Object?>[];

    final seriesRows = await db.rawQuery('''
      SELECT COALESCE(series_name, clean_title) AS s_name,
             MAX(last_watched_ms) AS max_ts
      FROM vod_items
      WHERE content_type = 'series'
        AND last_watched_ms IS NOT NULL
        AND (is_watched = 1 OR resume_position_sec >= 10)$plClause
      GROUP BY s_name
      ORDER BY max_ts DESC
      LIMIT 24
      ''', plArgs);

    final resolved = <VodItem>[];
    final orderedSeriesNames = <String>[];
    for (final row in seriesRows) {
      final sName = (row['s_name'] as String?)?.trim() ?? '';
      if (sName.isNotEmpty) orderedSeriesNames.add(sName);
    }

    if (orderedSeriesNames.isNotEmpty) {
      // Single batched indexed query replaces up to 24 sequential full-table scans.
      final ph = List.filled(orderedSeriesNames.length, '?').join(',');
      final allEpRows = await db.query(
        'vod_items',
        where:
            "content_type = 'series' AND (series_name IN ($ph) OR (series_name IS NULL AND clean_title IN ($ph)))$plClause",
        whereArgs: [...orderedSeriesNames, ...orderedSeriesNames, ...plArgs],
        orderBy:
            'COALESCE(season_number, 1) ASC, COALESCE(episode_number, 1) ASC, id ASC',
      );
      final epsBySeries = <String, List<VodItem>>{};
      for (final r in allEpRows) {
        final ep = VodItem.fromMap(r);
        final key = (ep.seriesName ?? ep.cleanTitle).trim();
        if (key.isEmpty) continue;
        epsBySeries.putIfAbsent(key, () => <VodItem>[]).add(ep);
      }
      for (final sName in orderedSeriesNames) {
        final eps = epsBySeries[sName];
        if (eps == null || eps.isEmpty) continue;
        final item = VodSeriesProgressHelper.resolveSeriesContinueItem(eps);
        if (item != null) {
          resolved.add(item);
        }
        if (resolved.length >= 12) break;
      }
    }

    // Also include Xtream series that have synced cloud progress pending
    // (episodes not yet downloaded on this device) so Continue Watching
    // appears immediately across devices after signing in / syncing.
    final resolvedNorms = resolved
        .map(
          (e) => ChannelNameNormalizer.normalize(
            (e.seriesName ?? e.cleanTitle).trim(),
          ),
        )
        .where((k) => k.isNotEmpty)
        .toSet();
    final pendingCloud = await _readPendingCloudVodProgress(db);
    if (pendingCloud.isNotEmpty && resolved.length < 12) {
      final latestBySeriesNorm = <String, CloudVodProgress>{};
      for (final p in pendingCloud) {
        if (p.contentType != 'series') continue;
        if (p.lastWatchedMs <= 0) continue;
        if (!p.isWatched && p.resumePositionSec < 10) continue;
        final key = _normalizedSeriesKeyOfProgress(p);
        if (key.isEmpty || resolvedNorms.contains(key)) continue;
        final prev = latestBySeriesNorm[key];
        if (prev == null || p.lastWatchedMs > prev.lastWatchedMs) {
          latestBySeriesNorm[key] = p;
        }
      }
      if (latestBySeriesNorm.isNotEmpty) {
        final normKeys = latestBySeriesNorm.keys.toList(growable: false);
        final ph = List.filled(normKeys.length, '?').join(',');
        final placeholderRows = await db.query(
          'vod_items',
          where:
              "content_type = 'series' AND normalized_title IN ($ph)$plClause",
          whereArgs: [...normKeys, ...plArgs],
          orderBy: 'playlist_id DESC, id ASC',
        );
        final placeholderByNorm = <String, VodItem>{};
        for (final r in placeholderRows) {
          final item = VodItem.fromMap(r);
          placeholderByNorm.putIfAbsent(item.normalizedTitle, () => item);
        }

        for (final entry in latestBySeriesNorm.entries) {
          final p = entry.value;
          var placeholder = placeholderByNorm[entry.key];
          if (placeholder == null) {
            final lowerName = (p.seriesName ?? '').trim().toLowerCase();
            if (lowerName.isNotEmpty) {
              final fallbackRows = await db.query(
                'vod_items',
                where:
                    "content_type = 'series' AND LOWER(COALESCE(series_name, clean_title)) = ?$plClause",
                whereArgs: [lowerName, ...plArgs],
                orderBy: 'playlist_id DESC, id ASC',
                limit: 1,
              );
              if (fallbackRows.isNotEmpty) {
                placeholder = VodItem.fromMap(fallbackRows.first);
              }
            }
          }
          if (placeholder == null) continue;
          resolved.add(
            placeholder.copyWith(
              seasonNumber: p.seasonNumber ?? placeholder.seasonNumber,
              episodeNumber: p.episodeNumber ?? placeholder.episodeNumber,
              resumePositionSec: p.isWatched ? 0 : p.resumePositionSec,
              durationSec: p.durationSec > 0
                  ? p.durationSec
                  : placeholder.durationSec,
              lastWatchedMs: p.lastWatchedMs,
              isWatched: false,
            ),
          );
          resolvedNorms.add(entry.key);
          if (resolved.length >= 12) break;
        }
      }
    }

    resolved.sort(
      (a, b) => (b.lastWatchedMs ?? 0).compareTo(a.lastWatchedMs ?? 0),
    );
    return resolved.take(12).toList();
  }

  Future<void> updateVodResume({
    required int vodId,
    required int positionSec,
    required int durationSec,
    bool isWatched = false,
  }) async {
    final db = await database;
    await db.update(
      'vod_items',
      {
        'is_watched': isWatched ? 1 : 0,
        'resume_position_sec': isWatched ? 0 : positionSec,
        'duration_sec': durationSec,
        'last_watched_ms': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [vodId],
    );
  }

  /// Marks one or more VOD items (single episode or full season) as watched or unwatched.
  /// Returns the timestamp written. Unmarking writes a newer timestamp with
  /// `is_watched = 0` so the tombstone syncs across devices.
  Future<int?> setVodEpisodesWatched(
    List<int> vodIds, {
    required bool watched,
  }) async {
    final ids = vodIds.toSet().toList();
    if (ids.isEmpty) return null;
    final db = await database;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final id in ids) {
        batch.update(
          'vod_items',
          {
            'is_watched': watched ? 1 : 0,
            'resume_position_sec': 0,
            'last_watched_ms': nowMs,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
    });
    return nowMs;
  }

  // ---- Series Audio / Subtitle Preferences ----

  Future<SeriesAudioSubtitlePref?> getSeriesAudioPref(String seriesKey) async {
    final cleanKey = seriesKey.trim().toLowerCase();
    if (cleanKey.isEmpty) return null;
    final db = await database;
    final rows = await db.query(
      'series_audio_prefs',
      where: 'series_key = ?',
      whereArgs: [cleanKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SeriesAudioSubtitlePref.fromDbMap(rows.first);
  }

  Future<void> saveSeriesAudioPref(SeriesAudioSubtitlePref pref) async {
    if (pref.seriesKey.trim().isEmpty) return;
    final db = await database;
    await db.insert(
      'series_audio_prefs',
      pref.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<SeriesAudioSubtitlePref>> getAllSeriesAudioPrefs() async {
    final db = await database;
    final rows = await db.query(
      'series_audio_prefs',
      orderBy: 'updated_at_ms DESC',
      limit: 200,
    );
    return rows.map(SeriesAudioSubtitlePref.fromDbMap).toList();
  }

  // ---- Device-local Settings (never cloud-synced) ----

  Future<String?> getSetting(String key) async {
    final cleanKey = key.trim();
    if (cleanKey.isEmpty) return null;
    final db = await database;
    final rows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [cleanKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String value) async {
    final cleanKey = key.trim();
    if (cleanKey.isEmpty) return;
    final db = await database;
    await db.insert('settings', {
      'key': cleanKey,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<SubtitleSettings> getSubtitleSettings() async {
    final raw = await getSetting(SubtitleSettings.settingsStorageKey);
    return SubtitleSettings.fromJsonString(raw);
  }

  Future<void> saveSubtitleSettings(SubtitleSettings settings) async {
    await setSetting(
      SubtitleSettings.settingsStorageKey,
      settings.toJsonString(),
    );
  }

  // ---- Episode Segments Cache (IntroDB / Chapters) ----

  Future<EpisodeSegments?> getCachedEpisodeSegments(String cacheKey) async {
    final db = await database;
    final rows = await db.query(
      'episode_segments_cache',
      where: 'cache_key = ?',
      whereArgs: [cacheKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final fetchedAt = (r['fetched_at_ms'] as num?)?.toInt() ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final source = (r['source'] as String?) ?? 'none';
    final ttlMs = source == 'none'
        ? const Duration(hours: 24).inMilliseconds
        : const Duration(days: 14).inMilliseconds;
    if (now - fetchedAt > ttlMs) return null;

    final iStart = (r['intro_start_ms'] as num?)?.toInt();
    final iEnd = (r['intro_end_ms'] as num?)?.toInt();
    final oStart = (r['outro_start_ms'] as num?)?.toInt();
    final oEnd = (r['outro_end_ms'] as num?)?.toInt();

    return EpisodeSegments(
      intro: (iStart != null && iEnd != null && iEnd > iStart)
          ? SegmentInterval(
              start: Duration(milliseconds: iStart),
              end: Duration(milliseconds: iEnd),
            )
          : null,
      outro: (oStart != null && oEnd != null && oEnd > oStart)
          ? SegmentInterval(
              start: Duration(milliseconds: oStart),
              end: Duration(milliseconds: oEnd),
            )
          : null,
      source: source,
    );
  }

  Future<void> saveCachedEpisodeSegments(
    String cacheKey,
    EpisodeSegments segments,
  ) async {
    final db = await database;
    await db.insert('episode_segments_cache', {
      'cache_key': cacheKey,
      'intro_start_ms': segments.intro?.start.inMilliseconds,
      'intro_end_ms': segments.intro?.end.inMilliseconds,
      'outro_start_ms': segments.outro?.start.inMilliseconds,
      'outro_end_ms': segments.outro?.end.inMilliseconds,
      'source': segments.source,
      'fetched_at_ms': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Removes a movie or an entire series from the Continue Watching shelf.
  /// Writes a newer cleared tombstone so the removal also propagates in sync.
  Future<void> clearVodResume(VodItem item) async {
    final db = await database;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cleared = <String, Object?>{
      'resume_position_sec': 0,
      'is_watched': 0,
      'last_watched_ms': nowMs,
    };
    if (item.contentType == MediaContentType.series &&
        item.seriesName != null &&
        item.seriesName!.trim().isNotEmpty) {
      await db.update(
        'vod_items',
        cleared,
        where: "content_type = 'series' AND series_name = ?",
        whereArgs: [item.seriesName!.trim()],
      );
      return;
    }
    if (item.id == null) return;
    await db.update(
      'vod_items',
      cleared,
      where: 'id = ?',
      whereArgs: [item.id],
    );
  }

  Future<SeriesSummary?> getSeriesSummaryByName(
    String seriesName, {
    int? playlistId,
  }) async {
    final target = seriesName.trim().toLowerCase();
    if (target.isEmpty) return null;
    final norm = ChannelNameNormalizer.normalize(seriesName);
    if (norm.isNotEmpty) {
      final db = await database;
      final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
      final args = playlistId != null
          ? <Object?>[norm, playlistId]
          : <Object?>[norm];
      final rows = await db.rawQuery('''
        SELECT
          MIN(playlist_id) AS pl_id,
          COALESCE(series_name, clean_title) AS s_name,
          MIN(normalized_title) AS norm_title,
          MIN(group_name) AS grp,
          MIN(platform) AS plat,
          MIN(canonical_genre) AS c_genre,
          MAX(poster_url) AS poster,
          MAX(backdrop_url) AS backdrop,
          MAX(year) AS max_year,
          MAX(rating) AS max_rating,
          MAX(rating_source) AS r_src,
          MAX(imdb_rating) AS max_imdb,
          MAX(letterboxd_rating) AS max_lb,
          MAX(tmdb_rating) AS max_tmdb,
          MAX(vote_count) AS max_votes,
          MAX(rank_score) AS max_rank,
          MAX(plot) AS plot_txt,
          MAX(genres) AS genres_txt,
          MAX(cast_names) AS cast_txt,
          MAX(director) AS dir_txt,
          MAX(imdb_id) AS imdb,
          MAX(xtream_series_id) AS xt_sid,
          MAX(CASE WHEN stream_url >= 'xtream-series://' AND stream_url < 'xtream-series:/0' THEN SUBSTR(stream_url, 17) END) AS xt_sid_url,
          COUNT(DISTINCT COALESCE(season_number, 1)) AS seasons_cnt,
          SUM(CASE WHEN stream_url >= 'xtream-series://' AND stream_url < 'xtream-series:/0' THEN 0 ELSE 1 END) AS real_ep_cnt,
          MAX(is_favorite) AS fav,
          MAX(last_watched_ms) AS last_w,
          MAX(metadata_fetched) AS meta_ok
        FROM vod_items
        WHERE content_type = 'series' AND normalized_title = ?$plClause
        GROUP BY COALESCE(series_name, clean_title)
        ''', args);
      if (rows.isNotEmpty) {
        Map<String, Object?>? exact;
        for (final row in rows) {
          final name =
              ((row['s_name'] as String?) ?? '').trim().toLowerCase();
          if (name == target) {
            exact = row;
            break;
          }
        }
        if (exact != null) {
          return _seriesFromAggRow(exact);
        }
        if (rows.length == 1) {
          return _seriesFromAggRow(rows.first);
        }
      }
    }
    final candidates = await queryUnifiedSeries(
      playlistId: playlistId,
      searchQuery: seriesName,
      limit: 25,
    );
    for (final c in candidates) {
      if (c.seriesName.trim().toLowerCase() == target) return c;
    }
    return candidates.isNotEmpty ? candidates.first : null;
  }

  Future<List<VodItem>> searchVodItems(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final db = await database;
    final like = '%$q%';
    final norm = '%${ChannelNameNormalizer.normalize(q)}%';
    final rows = await db.query(
      'vod_items',
      where: 'clean_title LIKE ? OR series_name LIKE ? OR normalized_title LIKE ? OR group_name LIKE ?',
      whereArgs: [like, like, norm, like],
      orderBy: 'rating DESC, year DESC',
      limit: 40,
    );
    return rows.map(VodItem.fromMap).toList();
  }

  /// Indexed batch lookup of movies by exact [normalizedTitles] hitting
  /// `idx_vod_type_norm` (`content_type, normalized_title`) instead of running
  /// per-title `LIKE '%...%'` full-table scans.
  Future<List<VodItem>> findMoviesByNormalizedTitles(
    List<String> normalizedTitles, {
    int? playlistId,
  }) async {
    final clean = normalizedTitles
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (clean.isEmpty) return const [];

    final db = await database;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    const chunkSize = 400;
    final byId = <int, VodItem>{};
    final extraWithoutId = <VodItem>[];

    for (var i = 0; i < clean.length; i += chunkSize) {
      final slice = clean.sublist(i, (i + chunkSize).clamp(0, clean.length));
      final placeholders = List.filled(slice.length, '?').join(',');
      final rows = await db.rawQuery('''
        SELECT * FROM vod_items
        WHERE content_type = 'movie'
          AND normalized_title IN ($placeholders)$plClause
        ORDER BY rank_score DESC, rating DESC, year DESC
        ''', [...slice, ?playlistId]);
      for (final r in rows) {
        final item = VodItem.fromMap(r);
        final id = item.id;
        if (id != null) {
          byId.putIfAbsent(id, () => item);
        } else {
          extraWithoutId.add(item);
        }
      }
    }

    return <VodItem>[...byId.values, ...extraWithoutId];
  }

  /// Indexed batch lookup of series summaries by exact [normalizedTitles]
  /// hitting `idx_vod_type_norm` (`content_type, normalized_title`).
  Future<List<SeriesSummary>> findSeriesByNormalizedTitles(
    List<String> normalizedTitles, {
    int? playlistId,
  }) async {
    final clean = normalizedTitles
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (clean.isEmpty) return const [];

    final db = await database;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    const chunkSize = 400;
    final byKey = <String, SeriesSummary>{};

    for (var i = 0; i < clean.length; i += chunkSize) {
      final slice = clean.sublist(i, (i + chunkSize).clamp(0, clean.length));
      final placeholders = List.filled(slice.length, '?').join(',');
      final rows = await db.rawQuery('''
        SELECT
          MIN(playlist_id) AS pl_id,
          COALESCE(series_name, clean_title) AS s_name,
          MIN(normalized_title) AS norm_title,
          MIN(group_name) AS grp,
          MIN(platform) AS plat,
          MIN(canonical_genre) AS c_genre,
          MAX(poster_url) AS poster,
          MAX(backdrop_url) AS backdrop,
          MAX(year) AS max_year,
          MAX(CASE WHEN rating > 0 THEN rating END) AS max_rating,
          MAX(rating_source) AS r_src,
          MAX(CASE WHEN imdb_rating > 0 THEN imdb_rating END) AS max_imdb,
          MAX(letterboxd_rating) AS max_lb,
          MAX(CASE WHEN tmdb_rating > 0 THEN tmdb_rating END) AS max_tmdb,
          MAX(vote_count) AS max_votes,
          MAX(rank_score) AS max_rank,
          MAX(plot) AS plot_txt,
          MAX(genres) AS genres_txt,
          MAX(cast_names) AS cast_txt,
          MAX(director) AS dir_txt,
          MAX(imdb_id) AS imdb,
          MAX(xtream_series_id) AS xt_sid,
          MAX(CASE WHEN stream_url LIKE 'xtream-series://%' THEN SUBSTR(stream_url, 17) END) AS xt_sid_url,
          COUNT(DISTINCT COALESCE(season_number, 1)) AS seasons_cnt,
          SUM(CASE WHEN stream_url LIKE 'xtream-series://%' THEN 0 ELSE 1 END) AS real_ep_cnt,
          MAX(is_favorite) AS fav,
          MAX(last_watched_ms) AS last_w,
          MAX(metadata_fetched) AS meta_ok
        FROM vod_items
        WHERE content_type = 'series'
          AND normalized_title IN ($placeholders)$plClause
        GROUP BY CASE
          WHEN normalized_title IS NOT NULL AND normalized_title != '' THEN normalized_title
          ELSE COALESCE(series_name, clean_title)
        END
        ORDER BY max_rank DESC, COALESCE(max_rating, max_imdb, max_tmdb) DESC, max_year DESC
        ''', [...slice, ?playlistId]);
      for (final r in rows) {
        final s = _seriesFromAggRow(r);
        final key = (s.normalizedTitle.isNotEmpty
                ? s.normalizedTitle
                : s.seriesName)
            .trim()
            .toLowerCase();
        byKey.putIfAbsent(key, () => s);
      }
    }

    return byKey.values.toList(growable: false);
  }

  Future<void> updateVodPlot({
    required int vodId,
    required String plot,
  }) async {
    final db = await database;
    await db.update(
      'vod_items',
      {'plot': plot},
      where: 'id = ?',
      whereArgs: [vodId],
    );
  }

  Future<List<VodItem>> findMoviesByImdbIds(
    List<String> imdbIds, {
    int? playlistId,
  }) =>
      _findMoviesByImdbIds(imdbIds, playlistId: playlistId);

  Future<List<SeriesSummary>> findSeriesByImdbIds(
    List<String> imdbIds, {
    int? playlistId,
  }) =>
      _findSeriesByImdbIds(imdbIds, playlistId: playlistId);

  Future<List<VodItem>> findMoviesByAliasTokens(
    List<String> normalizedAliases, {
    int? playlistId,
    int limit = 40,
  }) async {
    final clean = normalizedAliases
        .map((a) => a.trim())
        .where((a) => a.length >= 2)
        .toSet()
        .take(8)
        .toList(growable: false);
    if (clean.isEmpty) return const [];
    final db = await database;
    final orClause = clean.map((_) => 'normalized_title LIKE ?').join(' OR ');
    final args = <Object?>[
      for (final a in clean) '%$a%',
      ?playlistId,
    ];
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final rows = await db.query(
      'vod_items',
      where: "content_type = 'movie' AND ($orClause)$plClause",
      whereArgs: args,
      orderBy: 'rank_score DESC, rating DESC, year DESC',
      limit: limit,
    );
    return VodTaxonomy.dedupeMoviesBestQuality(
      rows.map(VodItem.fromMap).toList(growable: false),
    );
  }

  Future<List<SeriesSummary>> findSeriesByAliasTokens(
    List<String> normalizedAliases, {
    int? playlistId,
    int limit = 40,
  }) async {
    final clean = normalizedAliases
        .map((a) => a.trim())
        .where((a) => a.length >= 2)
        .toSet()
        .take(8)
        .toList(growable: false);
    if (clean.isEmpty) return const [];
    final results = <SeriesSummary>[];
    final seen = <String>{};
    for (final alias in clean) {
      final matches = await queryUnifiedSeries(
        playlistId: playlistId,
        searchQuery: alias,
        limit: 12,
      );
      for (final s in matches) {
        final k = s.normalizedTitle.isNotEmpty
            ? s.normalizedTitle
            : s.seriesName.toLowerCase();
        if (seen.add(k)) {
          results.add(s);
          if (results.length >= limit) return results;
        }
      }
    }
    return results;
  }

  Future<List<VodItem>> _findMoviesByImdbIds(
    List<String> imdbIds, {
    int? playlistId,
  }) async {
    final clean = imdbIds
        .map((id) => id.trim().toLowerCase())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (clean.isEmpty) return const [];

    final db = await database;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final placeholders = List.filled(clean.length, '?').join(',');
    final rows = await db.rawQuery('''
      SELECT * FROM vod_items
      WHERE content_type = 'movie'
        AND imdb_id IS NOT NULL
        AND LOWER(imdb_id) IN ($placeholders)$plClause
      ORDER BY rank_score DESC, rating DESC, year DESC
      ''', [...clean, ?playlistId]);
    return rows.map(VodItem.fromMap).toList(growable: false);
  }

  Future<List<SeriesSummary>> _findSeriesByImdbIds(
    List<String> imdbIds, {
    int? playlistId,
  }) async {
    final clean = imdbIds
        .map((id) => id.trim().toLowerCase())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (clean.isEmpty) return const [];

    final db = await database;
    final plClause = playlistId != null ? ' AND playlist_id = ?' : '';
    final placeholders = List.filled(clean.length, '?').join(',');
    final rows = await db.rawQuery('''
      SELECT
        MIN(playlist_id) AS pl_id,
        COALESCE(series_name, clean_title) AS s_name,
        MIN(normalized_title) AS norm_title,
        MIN(group_name) AS grp,
        MIN(platform) AS plat,
        MIN(canonical_genre) AS c_genre,
        MAX(poster_url) AS poster,
        MAX(backdrop_url) AS backdrop,
        MAX(year) AS max_year,
        MAX(CASE WHEN rating > 0 THEN rating END) AS max_rating,
        MAX(rating_source) AS r_src,
        MAX(CASE WHEN imdb_rating > 0 THEN imdb_rating END) AS max_imdb,
        MAX(letterboxd_rating) AS max_lb,
        MAX(CASE WHEN tmdb_rating > 0 THEN tmdb_rating END) AS max_tmdb,
        MAX(vote_count) AS max_votes,
        MAX(rank_score) AS max_rank,
        MAX(plot) AS plot_txt,
        MAX(genres) AS genres_txt,
        MAX(cast_names) AS cast_txt,
        MAX(director) AS dir_txt,
        MAX(imdb_id) AS imdb,
        MAX(xtream_series_id) AS xt_sid,
        MAX(CASE WHEN stream_url LIKE 'xtream-series://%' THEN SUBSTR(stream_url, 17) END) AS xt_sid_url,
        COUNT(DISTINCT COALESCE(season_number, 1)) AS seasons_cnt,
        SUM(CASE WHEN stream_url LIKE 'xtream-series://%' THEN 0 ELSE 1 END) AS real_ep_cnt,
        MAX(is_favorite) AS fav,
        MAX(last_watched_ms) AS last_w,
        MAX(metadata_fetched) AS meta_ok
      FROM vod_items
      WHERE content_type = 'series'
        AND imdb_id IS NOT NULL
        AND LOWER(imdb_id) IN ($placeholders)$plClause
      GROUP BY CASE
        WHEN normalized_title IS NOT NULL AND normalized_title != '' THEN normalized_title
        ELSE COALESCE(series_name, clean_title)
      END
      ORDER BY max_rank DESC, COALESCE(max_rating, max_imdb, max_tmdb) DESC, max_year DESC
      ''', [...clean, ?playlistId]);
    return rows.map(_seriesFromAggRow).toList(growable: false);
  }

  static ({
    Map<String, List<PopularReleaseEntry>> byImdb,
    Map<String, List<PopularReleaseEntry>> byNorm,
  }) _indexPopularEntries(List<PopularReleaseEntry> popular) {
    final byImdb = <String, List<PopularReleaseEntry>>{};
    final byNorm = <String, List<PopularReleaseEntry>>{};
    for (final entry in popular) {
      final imdb = entry.imdbId?.trim().toLowerCase();
      if (imdb != null && imdb.isNotEmpty) {
        (byImdb[imdb] ??= <PopularReleaseEntry>[]).add(entry);
      }
      for (final norm in entry.normalizedTitles) {
        if (norm.isNotEmpty) {
          (byNorm[norm] ??= <PopularReleaseEntry>[]).add(entry);
        }
      }
    }
    return (byImdb: byImdb, byNorm: byNorm);
  }

  static PopularReleaseEntry? _matchPopularRelease({
    required String normalizedTitle,
    required String? imdbId,
    required int? year,
    required Map<String, List<PopularReleaseEntry>> byImdb,
    required Map<String, List<PopularReleaseEntry>> byNorm,
  }) {
    PopularReleaseEntry? best;
    void consider(List<PopularReleaseEntry>? list, {required bool requireYearMatch}) {
      if (list == null) return;
      for (final entry in list) {
        if (requireYearMatch && !entry.isYearCompatible(year)) continue;
        if (best == null || entry.rank < best!.rank) {
          best = entry;
        }
      }
    }

    final cleanImdb = imdbId?.trim().toLowerCase();
    if (cleanImdb != null && cleanImdb.isNotEmpty) {
      consider(byImdb[cleanImdb], requireYearMatch: false);
    }
    if (best == null && normalizedTitle.isNotEmpty) {
      consider(byNorm[normalizedTitle], requireYearMatch: true);
    }
    return best;
  }

  /// Cross-references [popular] real-world releases against the local movie
  /// catalog (using indexed `normalized_title` and `imdb_id` lookups), injects
  /// missing IMDb ratings/votes/ids in memory, merges with [fallbackPool], and
  /// runs [VodTaxonomy.selectLatestQuality].
  Future<List<VodItem>> resolvePopularLatestMovies(
    List<PopularReleaseEntry> popular, {
    int? playlistId,
    List<VodItem> fallbackPool = const [],
    DateTime? now,
  }) async {
    final today = now ?? DateTime.now();
    final curYear = today.year;
    if (popular.isEmpty) return fallbackPool;

    final allNorms = <String>{};
    final allImdbIds = <String>{};
    for (final entry in popular) {
      allNorms.addAll(entry.normalizedTitles);
      if (entry.imdbId != null && entry.imdbId!.isNotEmpty) {
        allImdbIds.add(entry.imdbId!);
      }
    }

    final lookups = await Future.wait<List<VodItem>>([
      findMoviesByNormalizedTitles(allNorms.toList(), playlistId: playlistId),
      _findMoviesByImdbIds(allImdbIds.toList(), playlistId: playlistId),
    ]);

    final index = _indexPopularEntries(popular);
    final matchByKey = <String, PopularReleaseEntry>{};
    final mergedByKey = <String, VodItem>{};

    void ingest(VodItem item) {
      final norm = item.normalizedTitle.isNotEmpty
          ? item.normalizedTitle
          : ChannelNameNormalizer.normalize(item.cleanTitle);
      final match = _matchPopularRelease(
        normalizedTitle: norm,
        imdbId: item.imdbId,
        year: item.year,
        byImdb: index.byImdb,
        byNorm: index.byNorm,
      );

      var hydrated = item;
      if (match != null) {
        final nextImdb = item.imdbRating ?? match.imdbScore;
        final shouldOverrideUnverified =
            item.imdbRating == null &&
            item.letterboxdRating == null &&
            match.imdbScore != null;
        final nextRating = shouldOverrideUnverified
            ? match.imdbScore
            : (VodTaxonomy.effectiveQualityRating(
                  item.rating,
                  item.imdbRating,
                  item.tmdbRating,
                ) ??
                match.imdbScore);
        final nextVotes =
            item.voteCount > 0 ? item.voteCount : match.imdbVotes;
        final nextImdbId = (item.imdbId != null && item.imdbId!.isNotEmpty)
            ? item.imdbId
            : match.imdbId;
        final nextYear = item.year ?? match.year;
        final nextRank = VodTaxonomy.computeRankScore(
          cleanTitle: item.cleanTitle,
          rawGroup: item.groupName,
          normalizedTitle: norm,
          compositeRating: nextRating,
          imdbRating: nextImdb,
          letterboxdRating5: item.letterboxdRating,
          tmdbRating: item.tmdbRating,
          voteCount: nextVotes,
          year: nextYear,
          hasPoster: item.posterUrl != null && item.posterUrl!.isNotEmpty,
        );
        hydrated = item.copyWith(
          year: nextYear,
          rating: nextRating,
          imdbRating: nextImdb,
          voteCount: nextVotes,
          imdbId: nextImdbId,
          rankScore: nextRank,
        );
      }

      final dedupeKey = VodTaxonomy.canonicalMovieDedupeKey(hydrated);
      final existing = mergedByKey[dedupeKey];
      if (existing == null) {
        mergedByKey[dedupeKey] = hydrated;
        if (match != null) {
          matchByKey[dedupeKey] = match;
        }
      } else {
        final nextQ = VodTaxonomy.movieQualityPriority(hydrated);
        final prevQ = VodTaxonomy.movieQualityPriority(existing);
        final prefersNext = nextQ > prevQ ||
            (nextQ == prevQ && match != null && matchByKey[dedupeKey] == null);
        if (prefersNext) {
          mergedByKey[dedupeKey] = hydrated.copyWith(
            imdbId: (hydrated.imdbId != null && hydrated.imdbId!.isNotEmpty)
                ? hydrated.imdbId
                : existing.imdbId,
            posterUrl:
                (hydrated.posterUrl != null && hydrated.posterUrl!.isNotEmpty)
                    ? hydrated.posterUrl
                    : existing.posterUrl,
            backdropUrl: (hydrated.backdropUrl != null &&
                    hydrated.backdropUrl!.isNotEmpty)
                ? hydrated.backdropUrl
                : existing.backdropUrl,
            rating: hydrated.rating ?? existing.rating,
            imdbRating: hydrated.imdbRating ?? existing.imdbRating,
            tmdbRating: hydrated.tmdbRating ?? existing.tmdbRating,
            plot: (hydrated.plot != null && hydrated.plot!.isNotEmpty)
                ? hydrated.plot
                : existing.plot,
          );
          if (match != null) {
            matchByKey[dedupeKey] = match;
          }
        }
      }
    }

    for (final item in lookups[0]) {
      ingest(item);
    }
    for (final item in lookups[1]) {
      ingest(item);
    }
    for (final item in fallbackPool) {
      ingest(item);
    }

    final candidates = mergedByKey.values.toList(growable: false);
    if (candidates.isEmpty) return fallbackPool;

    final selected = VodTaxonomy.selectLatestQuality<VodItem>(
      candidates,
      referenceYear: curYear,
      keyOf: VodTaxonomy.canonicalMovieDedupeKey,
      yearOf: (m) => m.year,
      ratingOf: (m) => VodTaxonomy.effectiveQualityRating(
        m.rating,
        m.imdbRating,
        m.tmdbRating,
      ),
      rankScoreOf: (m) => m.rankScore,
      titleOf: (m) => m.cleanTitle.isNotEmpty ? m.cleanTitle : m.title,
      groupOf: (m) => m.groupName,
      genreOf: (m) => m.canonicalGenre,
      genresTextOf: (m) => m.genres,
      imdbRatingOf: (m) => m.imdbRating,
      voteCountOf: (m) => m.voteCount,
      popularityMatchOf: (m) {
        final norm = m.normalizedTitle.isNotEmpty
            ? m.normalizedTitle
            : ChannelNameNormalizer.normalize(m.cleanTitle);
        final key = m.id != null ? 'id:${m.id}' : 'norm:$norm';
        return matchByKey[key];
      },
      dateSeed: today,
      minRating: VodTaxonomy.latestMovieMinRating,
      count: 25,
    );

    return selected.isNotEmpty ? selected : fallbackPool;
  }

  /// Cross-references [popular] real-world series releases against the local
  /// catalog (using indexed `normalized_title` and `imdb_id` lookups), injects
  /// missing IMDb ratings/votes/ids in memory, merges with [fallbackPool], and
  /// runs [VodTaxonomy.selectLatestQuality].
  Future<List<SeriesSummary>> resolvePopularLatestSeries(
    List<PopularReleaseEntry> popular, {
    int? playlistId,
    List<SeriesSummary> fallbackPool = const [],
    DateTime? now,
  }) async {
    final today = now ?? DateTime.now();
    final curYear = today.year;
    if (popular.isEmpty) return fallbackPool;

    final allNorms = <String>{};
    final allImdbIds = <String>{};
    for (final entry in popular) {
      allNorms.addAll(entry.normalizedTitles);
      if (entry.imdbId != null && entry.imdbId!.isNotEmpty) {
        allImdbIds.add(entry.imdbId!);
      }
    }

    final lookups = await Future.wait<List<SeriesSummary>>([
      findSeriesByNormalizedTitles(allNorms.toList(), playlistId: playlistId),
      _findSeriesByImdbIds(allImdbIds.toList(), playlistId: playlistId),
    ]);

    final index = _indexPopularEntries(popular);
    final matchByKey = <String, PopularReleaseEntry>{};
    final mergedByKey = <String, SeriesSummary>{};

    void ingest(SeriesSummary item) {
      final norm = item.normalizedTitle.isNotEmpty
          ? item.normalizedTitle
          : ChannelNameNormalizer.normalize(item.seriesName);
      final match = _matchPopularRelease(
        normalizedTitle: norm,
        imdbId: item.imdbId,
        year: item.year,
        byImdb: index.byImdb,
        byNorm: index.byNorm,
      );

      var hydrated = item;
      if (match != null) {
        final nextImdb = item.imdbRating ?? match.imdbScore;
        final shouldOverrideUnverified =
            item.imdbRating == null &&
            item.letterboxdRating == null &&
            match.imdbScore != null;
        final nextRating = shouldOverrideUnverified
            ? match.imdbScore
            : (VodTaxonomy.effectiveQualityRating(
                  item.rating,
                  item.imdbRating,
                  item.tmdbRating,
                ) ??
                match.imdbScore);
        final nextVotes =
            item.voteCount > 0 ? item.voteCount : match.imdbVotes;
        final nextImdbId = (item.imdbId != null && item.imdbId!.isNotEmpty)
            ? item.imdbId
            : match.imdbId;
        final nextYear = item.year ?? match.year;
        final nextRank = VodTaxonomy.computeRankScore(
          cleanTitle: item.seriesName,
          rawGroup: item.groupName,
          normalizedTitle: norm,
          compositeRating: nextRating,
          imdbRating: nextImdb,
          letterboxdRating5: item.letterboxdRating,
          tmdbRating: item.tmdbRating,
          voteCount: nextVotes,
          year: nextYear,
          hasPoster: item.posterUrl != null && item.posterUrl!.isNotEmpty,
        );
        hydrated = item.copyWith(
          year: nextYear,
          rating: nextRating,
          imdbRating: nextImdb,
          voteCount: nextVotes,
          imdbId: nextImdbId,
          rankScore: nextRank,
        );
      }

      final dedupeKey = norm.isNotEmpty
          ? norm
          : item.seriesName.trim().toLowerCase();
      final existing = mergedByKey[dedupeKey];
      if (existing == null ||
          (match != null && matchByKey[dedupeKey] == null)) {
        mergedByKey[dedupeKey] = hydrated;
        if (match != null) {
          matchByKey[dedupeKey] = match;
        }
      }
    }

    for (final item in lookups[0]) {
      ingest(item);
    }
    for (final item in lookups[1]) {
      ingest(item);
    }
    for (final item in fallbackPool) {
      ingest(item);
    }

    final candidates = mergedByKey.values.toList(growable: false);
    if (candidates.isEmpty) return fallbackPool;

    final selected = VodTaxonomy.selectLatestQuality<SeriesSummary>(
      candidates,
      referenceYear: curYear,
      keyOf: (s) => s.normalizedTitle.isNotEmpty
          ? s.normalizedTitle
          : s.seriesName,
      yearOf: (s) => s.year,
      ratingOf: (s) => VodTaxonomy.effectiveQualityRating(
        s.rating,
        s.imdbRating,
        s.tmdbRating,
      ),
      rankScoreOf: (s) => s.rankScore,
      titleOf: (s) => s.seriesName,
      groupOf: (s) => s.groupName,
      genreOf: (s) => s.canonicalGenre,
      genresTextOf: (s) => s.genres,
      imdbRatingOf: (s) => s.imdbRating,
      voteCountOf: (s) => s.voteCount,
      popularityMatchOf: (s) {
        final norm = s.normalizedTitle.isNotEmpty
            ? s.normalizedTitle
            : ChannelNameNormalizer.normalize(s.seriesName);
        final key = norm.isNotEmpty
            ? norm
            : s.seriesName.trim().toLowerCase();
        return matchByKey[key];
      },
      dateSeed: today,
      minRating: VodTaxonomy.latestSeriesMinRating,
      fallbackMinRating: VodTaxonomy.latestSeriesFallbackMinRating,
      count: 25,
    );

    return selected.isNotEmpty ? selected : fallbackPool;
  }

  /// Relevance score for search ranking: exact title > prefix > contains > cast/director > genre/group.
  static double scoreSearchMatch({
    required String title,
    required String normalizedTitle,
    required String query,
    String? castNames,
    String? director,
    String? genres,
    String? groupName,
    double rankScore = 5.5,
  }) {
    final foldedQ = VodTaxonomy.foldDiacritics(query);
    if (foldedQ.isEmpty) return 0;
    final normQ = ChannelNameNormalizer.normalize(query);
    final foldedTitle = VodTaxonomy.foldDiacritics(title);

    double base = 0;
    if (foldedTitle == foldedQ ||
        (normQ.isNotEmpty && normalizedTitle == normQ)) {
      base = 120;
    } else if (foldedTitle.startsWith(foldedQ) ||
        (normQ.isNotEmpty && normalizedTitle.startsWith(normQ))) {
      base = 95;
    } else if (VodTaxonomy.matchesSearchQuery(title, query) ||
        (normQ.isNotEmpty && normalizedTitle.contains(normQ))) {
      base = 75;
    } else if ((director != null &&
            VodTaxonomy.matchesSearchQuery(director, query)) ||
        (castNames != null &&
            VodTaxonomy.matchesSearchQuery(castNames, query))) {
      base = 55;
    } else if ((genres != null &&
            VodTaxonomy.matchesSearchQuery(genres, query)) ||
        (groupName != null &&
            VodTaxonomy.matchesSearchQuery(groupName, query))) {
      base = 30;
    }
    return base > 0 ? base + (rankScore.clamp(0.0, 10.0) * 1.2) : 0;
  }

  /// Unified global search returning relevance-ranked Live TV/EPG hits,
  /// deduplicated Movies, grouped Series summaries (zero episode spam), and matching People.
  Future<UnifiedSearchResults> searchUnified(
    String query, {
    int? playlistId,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const UnifiedSearchResults();

    final results = await Future.wait([
      searchChannelsAndEpg(q, playlistId: playlistId),
      _searchMoviesRanked(q, playlistId: playlistId),
      _searchSeriesRanked(q, playlistId: playlistId),
      _searchPeople(q, playlistId: playlistId),
    ]);

    return UnifiedSearchResults(
      liveHits: results[0] as List<SearchHit>,
      movies: results[1] as List<VodItem>,
      series: results[2] as List<SeriesSummary>,
      people: results[3] as List<PersonShelfCard>,
    );
  }

  Future<List<VodItem>> _searchMoviesRanked(
    String query, {
    int? playlistId,
  }) async {
    final db = await database;
    final like = '%$query%';
    final normQ = ChannelNameNormalizer.normalize(query);
    final asciiToken = _asciiPrefilterToken(query);

    final matchParts = <String>[
      'clean_title LIKE ?',
      'title LIKE ?',
      'cast_names LIKE ?',
      'director LIKE ?',
      'genres LIKE ?',
      'group_name LIKE ?',
    ];
    final args = <Object?>[like, like, like, like, like, like];
    if (normQ.isNotEmpty) {
      matchParts.add('normalized_title LIKE ?');
      args.add('%$normQ%');
    }
    if (asciiToken != null && asciiToken.toLowerCase() != query.toLowerCase()) {
      final tokenLike = '%$asciiToken%';
      matchParts.add('clean_title LIKE ?');
      matchParts.add('cast_names LIKE ?');
      matchParts.add('director LIKE ?');
      args.add(tokenLike);
      args.add(tokenLike);
      args.add(tokenLike);
    }

    final whereParts = <String>[
      "content_type = 'movie'",
      '(${matchParts.join(' OR ')})',
    ];
    if (playlistId != null) {
      whereParts.add('playlist_id = ?');
      args.add(playlistId);
    }

    final rows = await db.query(
      'vod_items',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'rank_score DESC, rating DESC',
      limit: 120,
    );

    final seen = <String>{};
    final scored = <(double score, VodItem item)>[];
    for (final r in rows) {
      final item = VodItem.fromMap(r);
      final key = item.normalizedTitle.isNotEmpty
          ? '${item.normalizedTitle}_${item.year ?? ""}'
          : '${item.id}';
      if (!seen.add(key)) continue;
      final score = scoreSearchMatch(
        title: item.cleanTitle,
        normalizedTitle: item.normalizedTitle,
        query: query,
        castNames: item.castNames,
        director: item.director,
        genres: item.genres,
        groupName: item.groupName,
        rankScore: item.rankScore,
      );
      if (score > 0) {
        scored.add((score, item));
      }
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return scored.take(30).map((e) => e.$2).toList();
  }

  Future<List<SeriesSummary>> _searchSeriesRanked(
    String query, {
    int? playlistId,
  }) async {
    final db = await database;
    final like = '%$query%';
    final normQ = ChannelNameNormalizer.normalize(query);
    final asciiToken = _asciiPrefilterToken(query);

    final matchParts = <String>[
      'series_name LIKE ?',
      'clean_title LIKE ?',
      'cast_names LIKE ?',
      'director LIKE ?',
      'genres LIKE ?',
      'group_name LIKE ?',
    ];
    final args = <Object?>[like, like, like, like, like, like];
    if (normQ.isNotEmpty) {
      matchParts.add('normalized_title LIKE ?');
      args.add('%$normQ%');
    }
    if (asciiToken != null && asciiToken.toLowerCase() != query.toLowerCase()) {
      final tokenLike = '%$asciiToken%';
      matchParts.add('series_name LIKE ?');
      matchParts.add('cast_names LIKE ?');
      matchParts.add('director LIKE ?');
      args.add(tokenLike);
      args.add(tokenLike);
      args.add(tokenLike);
    }

    final whereParts = <String>[
      "content_type = 'series'",
      '(${matchParts.join(' OR ')})',
    ];
    if (playlistId != null) {
      whereParts.add('playlist_id = ?');
      args.add(playlistId);
    }

    final rows = await db.rawQuery('''
      SELECT
        MIN(playlist_id) AS pl_id,
        COALESCE(series_name, clean_title) AS s_name,
        MIN(normalized_title) AS norm_title,
        MIN(group_name) AS grp,
        MIN(platform) AS plat,
        MIN(canonical_genre) AS c_genre,
        MAX(poster_url) AS poster,
        MAX(backdrop_url) AS backdrop,
        MAX(year) AS max_year,
        MAX(rating) AS max_rating,
        MAX(rating_source) AS r_src,
        MAX(imdb_rating) AS max_imdb,
        MAX(letterboxd_rating) AS max_lb,
        MAX(tmdb_rating) AS max_tmdb,
        MAX(vote_count) AS max_votes,
        MAX(rank_score) AS max_rank,
        MAX(plot) AS plot_txt,
        MAX(genres) AS genres_txt,
        MAX(cast_names) AS cast_txt,
        MAX(director) AS dir_txt,
        MAX(imdb_id) AS imdb,
        MAX(xtream_series_id) AS xt_sid,
        MAX(CASE WHEN stream_url LIKE 'xtream-series://%' THEN SUBSTR(stream_url, 17) END) AS xt_sid_url,
        COUNT(DISTINCT COALESCE(season_number, 1)) AS seasons_cnt,
        SUM(CASE WHEN stream_url LIKE 'xtream-series://%' THEN 0 ELSE 1 END) AS real_ep_cnt,
        MAX(is_favorite) AS fav,
        MAX(last_watched_ms) AS last_w,
        MAX(metadata_fetched) AS meta_ok
      FROM vod_items
      WHERE ${whereParts.join(' AND ')}
      GROUP BY normalized_title
      ORDER BY max_rank DESC
      LIMIT 80
      ''', args);

    final scored = <(double score, SeriesSummary series)>[];
    for (final r in rows) {
      final s = _seriesFromAggRow(r);
      final score = scoreSearchMatch(
        title: s.seriesName,
        normalizedTitle: s.normalizedTitle,
        query: query,
        castNames: s.castNames,
        director: s.director,
        genres: s.genres,
        groupName: s.groupName,
        rankScore: s.rankScore,
      );
      if (score > 0) {
        scored.add((score, s));
      }
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return scored.take(30).map((e) => e.$2).toList();
  }

  Future<List<PersonShelfCard>> _searchPeople(
    String query, {
    int? playlistId,
  }) async {
    final foldedQ = VodTaxonomy.foldDiacritics(query);
    if (foldedQ.length < 2) return const [];
    final db = await database;
    final token = _asciiPrefilterToken(query);
    final whereParts = <String>[
      "((cast_names IS NOT NULL AND cast_names != '') OR (director IS NOT NULL AND director != ''))",
    ];
    final args = <Object?>[];
    if (playlistId != null) {
      whereParts.add('playlist_id = ?');
      args.add(playlistId);
    }
    if (token != null) {
      final like = '%$token%';
      whereParts.add('(cast_names LIKE ? OR director LIKE ?)');
      args.add(like);
      args.add(like);
    }

    final rows = await db.rawQuery('''
      SELECT
        content_type,
        MAX(cast_names) AS cast_txt,
        MAX(director) AS dir_txt,
        MAX(CASE WHEN backdrop_url IS NOT NULL THEN backdrop_url ELSE poster_url END) AS preview_img
      FROM vod_items
      WHERE ${whereParts.join(' AND ')}
      GROUP BY content_type, normalized_title
      LIMIT 400
      ''', args);

    final counts = <String, int>{};
    final labels = <String, String>{};
    final images = <String, String?>{};
    final isDirMap = <String, bool>{};

    void scan(String? raw, bool isDirector, String? img) {
      for (final name in VodTaxonomy.parsePeopleList(raw)) {
        if (!VodTaxonomy.matchesSearchQuery(name, query)) continue;
        final key =
            '${isDirector ? "d" : "a"}:${VodTaxonomy.normalizePersonKey(name)}';
        counts[key] = (counts[key] ?? 0) + 1;
        labels.putIfAbsent(key, () => name);
        isDirMap[key] = isDirector;
        if (img != null && img.startsWith('http') && images[key] == null) {
          images[key] = img;
        }
      }
    }

    for (final r in rows) {
      final img = r['preview_img'] as String?;
      scan(r['dir_txt'] as String?, true, img);
      scan(r['cast_txt'] as String?, false, img);
    }

    final keys = counts.keys.toList()
      ..sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));

    return keys
        .take(8)
        .map(
          (k) => PersonShelfCard(
            name: labels[k]!,
            isDirector: isDirMap[k] ?? false,
            count: counts[k] ?? 1,
            previewImageUrl: images[k],
          ),
        )
        .toList();
  }

  // ---- Cloud Account Sync Export / Apply ----

  Future<CloudSyncPayload> exportCloudSyncPayload() async {
    final db = await database;
    final allPlaylists = await getPlaylists();
    final cloudPlaylists = allPlaylists
        .where((p) => p.type != PlaylistType.m3uFile)
        .map(CloudPlaylistEntry.fromSource)
        .toList();

    final favChRows = await db.query(
      'channels',
      columns: ['stream_url', 'normalized_name', 'name'],
      where: 'is_favorite = 1',
      limit: 500,
    );
    final favoriteChannels = favChRows
        .map(
          (r) => CloudChannelRef(
            streamUrl: (r['stream_url'] as String?) ?? '',
            normalizedName: (r['normalized_name'] as String?) ?? '',
            name: (r['name'] as String?) ?? '',
          ),
        )
        .toList();

    final hiddenRows = await db.query('hidden_groups', columns: ['group_name']);
    final hiddenGroups = hiddenRows
        .map((r) => (r['group_name'] as String?) ?? '')
        .where((g) => g.isNotEmpty)
        .toList();

    final recentChRows = await db.query(
      'channels',
      columns: ['stream_url', 'normalized_name', 'name', 'last_watched_ms'],
      where: 'last_watched_ms IS NOT NULL',
      orderBy: 'last_watched_ms DESC',
      limit: 40,
    );
    final recentChannels = recentChRows
        .map(
          (r) => CloudChannelRef(
            streamUrl: (r['stream_url'] as String?) ?? '',
            normalizedName: (r['normalized_name'] as String?) ?? '',
            name: (r['name'] as String?) ?? '',
            lastWatchedMs: (r['last_watched_ms'] as num?)?.toInt(),
          ),
        )
        .toList();

    final favVodRows = await db.query(
      'vod_items',
      columns: [
        'content_type',
        'stream_url',
        'normalized_title',
        'series_name',
        'season_number',
        'episode_number',
      ],
      where: 'is_favorite = 1',
      limit: 2000,
    );
    final favoriteVods = favVodRows
        .map(
          (r) => CloudVodRef(
            contentType: (r['content_type'] as String?) ?? 'movie',
            streamUrl: (r['stream_url'] as String?) ?? '',
            normalizedTitle: (r['normalized_title'] as String?) ?? '',
            seriesName: r['series_name'] as String?,
            seasonNumber: (r['season_number'] as num?)?.toInt(),
            episodeNumber: (r['episode_number'] as num?)?.toInt(),
          ),
        )
        .toList();

    final vodProgRows = await db.query(
      'vod_items',
      columns: [
        'content_type',
        'stream_url',
        'normalized_title',
        'series_name',
        'season_number',
        'episode_number',
        'resume_position_sec',
        'duration_sec',
        'last_watched_ms',
        'is_watched',
      ],
      where: 'last_watched_ms IS NOT NULL',
      orderBy: 'last_watched_ms DESC',
      limit: 2000,
    );
    final vodProgressByKey = <String, CloudVodProgress>{};
    for (final r in vodProgRows) {
      final entry = CloudVodProgress(
        contentType: (r['content_type'] as String?) ?? 'movie',
        streamUrl: (r['stream_url'] as String?) ?? '',
        normalizedTitle: (r['normalized_title'] as String?) ?? '',
        seriesName: r['series_name'] as String?,
        seasonNumber: (r['season_number'] as num?)?.toInt(),
        episodeNumber: (r['episode_number'] as num?)?.toInt(),
        resumePositionSec: (r['resume_position_sec'] as num?)?.toInt() ?? 0,
        durationSec: (r['duration_sec'] as num?)?.toInt() ?? 0,
        lastWatchedMs: (r['last_watched_ms'] as num?)?.toInt() ?? 0,
        isWatched: ((r['is_watched'] as num?)?.toInt() ?? 0) == 1,
      );
      vodProgressByKey[entry.naturalKey] = entry;
    }
    // Preserve pending cloud VOD progress for Xtream series whose episodes
    // have not been opened yet on this device so pushing never wipes them.
    final pendingCloudProg = await _readPendingCloudVodProgress(db);
    for (final p in pendingCloudProg) {
      final existing = vodProgressByKey[p.naturalKey];
      if (existing == null || p.lastWatchedMs > existing.lastWatchedMs) {
        vodProgressByKey[p.naturalKey] = p;
      }
    }
    final vodProgress = vodProgressByKey.values.toList()
      ..sort((a, b) => b.lastWatchedMs.compareTo(a.lastWatchedMs));

    final audioPrefRows = await db.query(
      'series_audio_prefs',
      orderBy: 'updated_at_ms DESC',
      limit: 500,
    );
    final seriesAudioPrefs = audioPrefRows
        .map(
          (r) => CloudSeriesAudioPref(
            seriesKey: (r['series_key'] as String?) ?? '',
            seriesName: (r['series_name'] as String?) ?? '',
            preset: r['preset'] as String?,
            audioLang: r['audio_lang'] as String?,
            audioLabel: r['audio_label'] as String?,
            subtitleLang: r['subtitle_lang'] as String?,
            subtitleLabel: r['subtitle_label'] as String?,
            subtitleDisabled:
                ((r['subtitle_disabled'] as num?)?.toInt() ?? 0) == 1,
            updatedAtMs: (r['updated_at_ms'] as num?)?.toInt() ?? 0,
          ),
        )
        .where((p) => p.seriesKey.isNotEmpty)
        .toList();

    return CloudSyncPayload(
      playlists: cloudPlaylists,
      favoriteChannels: favoriteChannels,
      hiddenGroups: hiddenGroups,
      recentChannels: recentChannels,
      favoriteVods: favoriteVods,
      vodProgress: vodProgress,
      seriesAudioPrefs: seriesAudioPrefs,
      updatedAtUtc: DateTime.now().toUtc(),
    );
  }

  /// Applies cloud preferences (hidden groups, favorites, recents, VOD
  /// resume progress, watched flags, series audio prefs) onto existing local
  /// channels & VOD rows.
  ///
  /// Returns `true` when at least one local row was modified, allowing startup
  /// sync to skip redundant library reloads when the device is already in sync.
  ///
  /// When [replaceLocal] is true, all local preferences/progress/watched flags
  /// are wiped first so the device becomes an exact mirror of [payload].
  Future<bool> applyCloudSyncPayload(
    CloudSyncPayload payload, {
    bool replaceLocal = false,
  }) async {
    final db = await database;
    var totalChanged = 0;
    await db.transaction((txn) async {
      if (replaceLocal) {
        totalChanged += await txn.delete('hidden_groups');
        totalChanged += await txn.update('channels', {
          'is_favorite': 0,
          'last_watched_ms': null,
        }, where: 'is_favorite != 0 OR last_watched_ms IS NOT NULL');
        totalChanged += await txn.update(
          'vod_items',
          {
            'is_favorite': 0,
            'resume_position_sec': 0,
            'last_watched_ms': null,
            'is_watched': 0,
          },
          where: 'is_favorite != 0 OR resume_position_sec != 0 OR last_watched_ms IS NOT NULL OR is_watched != 0',
        );
        totalChanged += await txn.delete('series_audio_prefs');
      }
      for (final group in payload.hiddenGroups) {
        if (group.trim().isEmpty) continue;
        final inserted = await txn.insert('hidden_groups', {
          'group_name': group,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (inserted > 0) totalChanged++;
      }

      for (final ch in payload.favoriteChannels) {
        int updated = 0;
        if (ch.streamUrl.isNotEmpty) {
          updated = await txn.update(
            'channels',
            {'is_favorite': 1},
            where: 'stream_url = ? AND is_favorite = 0',
            whereArgs: [ch.streamUrl],
          );
          if (updated == 0) {
            final alreadyFav = await txn.rawQuery(
              'SELECT 1 FROM channels WHERE stream_url = ? AND is_favorite = 1 LIMIT 1',
              [ch.streamUrl],
            );
            if (alreadyFav.isNotEmpty) continue;
          }
        }
        if (updated == 0 && ch.normalizedName.isNotEmpty) {
          updated = await txn.update(
            'channels',
            {'is_favorite': 1},
            where: 'normalized_name = ? AND is_favorite = 0',
            whereArgs: [ch.normalizedName],
          );
        }
        totalChanged += updated;
      }

      for (final ch in payload.recentChannels) {
        final ts = ch.lastWatchedMs;
        if (ts == null || ts <= 0) continue;
        int updated = 0;
        if (ch.streamUrl.isNotEmpty) {
          updated = await txn.rawUpdate(
            '''
            UPDATE channels
            SET last_watched_ms = ?
            WHERE stream_url = ?
              AND (last_watched_ms IS NULL OR last_watched_ms < ?)
            ''',
            [ts, ch.streamUrl, ts],
          );
          if (updated == 0) {
            final exists = await txn.rawQuery(
              'SELECT 1 FROM channels WHERE stream_url = ? LIMIT 1',
              [ch.streamUrl],
            );
            if (exists.isNotEmpty) continue;
          }
        }
        if (updated == 0 && ch.normalizedName.isNotEmpty) {
          updated = await txn.rawUpdate(
            '''
            UPDATE channels
            SET last_watched_ms = ?
            WHERE normalized_name = ?
              AND (last_watched_ms IS NULL OR last_watched_ms < ?)
            ''',
            [ts, ch.normalizedName, ts],
          );
        }
        totalChanged += updated;
      }

      for (final vod in payload.favoriteVods) {
        int updated = 0;
        if (vod.streamUrl.isNotEmpty) {
          updated = await txn.update(
            'vod_items',
            {'is_favorite': 1},
            where: 'stream_url = ? AND is_favorite = 0',
            whereArgs: [vod.streamUrl],
          );
          if (updated == 0) {
            final alreadyFav = await txn.rawQuery(
              'SELECT 1 FROM vod_items WHERE stream_url = ? AND is_favorite = 1 LIMIT 1',
              [vod.streamUrl],
            );
            if (alreadyFav.isNotEmpty) continue;
          }
        }
        if (updated == 0 && vod.normalizedTitle.isNotEmpty) {
          if (vod.seasonNumber != null && vod.episodeNumber != null) {
            updated = await txn.update(
              'vod_items',
              {'is_favorite': 1},
              where: 'content_type = ? AND normalized_title = ? AND season_number = ? AND episode_number = ? AND is_favorite = 0',
              whereArgs: [
                vod.contentType,
                vod.normalizedTitle,
                vod.seasonNumber,
                vod.episodeNumber,
              ],
            );
          } else {
            updated = await txn.update(
              'vod_items',
              {'is_favorite': 1},
              where: 'content_type = ? AND normalized_title = ? AND is_favorite = 0',
              whereArgs: [vod.contentType, vod.normalizedTitle],
            );
          }
        }
        if (updated == 0 && vod.contentType == 'series') {
          final seriesNorm = vod.normalizedTitle.trim().isNotEmpty
              ? vod.normalizedTitle.trim()
              : ChannelNameNormalizer.normalize(vod.seriesName ?? '');
          if (seriesNorm.isNotEmpty) {
            updated = await txn.update(
              'vod_items',
              {'is_favorite': 1},
              where: "content_type = 'series' AND normalized_title = ? AND is_favorite = 0",
              whereArgs: [seriesNorm],
            );
          }
          if (updated == 0 &&
              vod.seriesName != null &&
              vod.seriesName!.trim().isNotEmpty) {
            updated = await txn.update(
              'vod_items',
              {'is_favorite': 1},
              where: "content_type = 'series' AND LOWER(COALESCE(series_name, clean_title)) = ? AND is_favorite = 0",
              whereArgs: [vod.seriesName!.trim().toLowerCase()],
            );
          }
        }
        totalChanged += updated;
      }

      final unmatchedProgress = <CloudVodProgress>[];

      for (final prog in payload.vodProgress) {
        if (prog.lastWatchedMs <= 0) continue;
        final watchedInt = prog.isWatched ? 1 : 0;
        final resumeSec = prog.isWatched ? 0 : prog.resumePositionSec;
        Future<int> updateProgress(String where, List<Object?> whereArgs) {
          return txn.rawUpdate(
            '''
            UPDATE vod_items
            SET is_watched = ?, resume_position_sec = ?, duration_sec = ?, last_watched_ms = ?
            WHERE $where
              AND (last_watched_ms IS NULL OR last_watched_ms < ? OR (last_watched_ms = ? AND is_watched = 0 AND ? = 1))
            ''',
            [
              watchedInt,
              resumeSec,
              prog.durationSec,
              prog.lastWatchedMs,
              ...whereArgs,
              prog.lastWatchedMs,
              prog.lastWatchedMs,
              watchedInt,
            ],
          );
        }

        int updated = 0;
        if (prog.streamUrl.isNotEmpty) {
          updated = await updateProgress('stream_url = ?', [prog.streamUrl]);
          if (updated == 0) {
            final alreadyUpToDate = await txn.rawQuery(
              'SELECT 1 FROM vod_items WHERE stream_url = ? AND last_watched_ms >= ? LIMIT 1',
              [prog.streamUrl, prog.lastWatchedMs],
            );
            if (alreadyUpToDate.isNotEmpty) continue;
          }
        }
        if (updated == 0 && prog.normalizedTitle.isNotEmpty) {
          if (prog.seasonNumber != null && prog.episodeNumber != null) {
            updated = await updateProgress(
              'content_type = ? AND normalized_title = ? AND season_number = ? AND episode_number = ?',
              [
                prog.contentType,
                prog.normalizedTitle,
                prog.seasonNumber,
                prog.episodeNumber,
              ],
            );
          } else {
            updated = await updateProgress(
              'content_type = ? AND normalized_title = ?',
              [prog.contentType, prog.normalizedTitle],
            );
          }
        }
        if (updated == 0 &&
            prog.contentType == 'series' &&
            prog.seasonNumber != null &&
            prog.episodeNumber != null &&
            prog.seriesName != null &&
            prog.seriesName!.trim().isNotEmpty) {
          final targetSeriesNorm = ChannelNameNormalizer.normalize(
            prog.seriesName!,
          );
          if (targetSeriesNorm.isNotEmpty) {
            final candidates = await txn.query(
              'vod_items',
              columns: ['id', 'series_name', 'clean_title'],
              where: "content_type = 'series' AND season_number = ? AND episode_number = ?",
              whereArgs: [prog.seasonNumber, prog.episodeNumber],
            );
            for (final row in candidates) {
              final rawSeries = (row['series_name'] as String?)?.trim() ?? '';
              final candidateNorm = ChannelNameNormalizer.normalize(
                rawSeries.isNotEmpty
                    ? rawSeries
                    : ((row['clean_title'] as String?) ?? ''),
              );
              if (candidateNorm != targetSeriesNorm) continue;
              updated += await updateProgress('id = ?', [row['id']]);
              if (updated > 0) break;
            }
          }
        }
        totalChanged += updated;
        if (updated == 0 && prog.contentType == 'series') {
          unmatchedProgress.add(prog);
        }
      }

      if (replaceLocal) {
        await _writePendingCloudVodProgress(txn, unmatchedProgress);
        if (unmatchedProgress.isNotEmpty) totalChanged++;
      } else if (unmatchedProgress.isNotEmpty) {
        final existingPending = await _readPendingCloudVodProgress(txn);
        final merged = <String, CloudVodProgress>{
          for (final p in existingPending) p.naturalKey: p,
        };
        var pendingChanged = false;
        for (final p in unmatchedProgress) {
          final prev = merged[p.naturalKey];
          if (prev == null || p.lastWatchedMs > prev.lastWatchedMs) {
            merged[p.naturalKey] = p;
            pendingChanged = true;
          }
        }
        if (pendingChanged) {
          await _writePendingCloudVodProgress(txn, merged.values.toList());
          totalChanged++;
        }
      }

      for (final pref in payload.seriesAudioPrefs) {
        final key = pref.seriesKey.trim().toLowerCase();
        if (key.isEmpty) continue;
        final existing = await txn.query(
          'series_audio_prefs',
          columns: ['updated_at_ms'],
          where: 'series_key = ?',
          whereArgs: [key],
          limit: 1,
        );
        final localTs = existing.isNotEmpty
            ? ((existing.first['updated_at_ms'] as num?)?.toInt() ?? 0)
            : -1;
        if (existing.isEmpty || pref.updatedAtMs > localTs) {
          await txn.insert('series_audio_prefs', {
            'series_key': key,
            'series_name': pref.seriesName.isNotEmpty ? pref.seriesName : key,
            'preset': pref.preset,
            'audio_lang': pref.audioLang,
            'audio_label': pref.audioLabel,
            'subtitle_lang': pref.subtitleLang,
            'subtitle_label': pref.subtitleLabel,
            'subtitle_disabled': pref.subtitleDisabled ? 1 : 0,
            'updated_at_ms': pref.updatedAtMs,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          totalChanged++;
        }
      }
    });
    return totalChanged > 0;
  }
}

Map<String, List<EpgProgram>> _buildEpgWindowMap(
  List<Map<String, Object?>> rows,
  List<({String norm, String cid})> aliases,
) {
  final byId = <String, List<EpgProgram>>{};
  final result = <String, List<EpgProgram>>{};

  for (final r in rows) {
    final prog = EpgProgram.fromMap(r);
    byId.putIfAbsent(prog.epgChannelId, () => <EpgProgram>[]).add(prog);
    if (prog.normalizedChannelKey.isNotEmpty) {
      result
          .putIfAbsent(
            'norm:${prog.normalizedChannelKey}',
            () => <EpgProgram>[],
          )
          .add(prog);
    }
    final lightId = EpgChannelMatcher.normalize(prog.epgChannelId);
    if (lightId.isNotEmpty && lightId != prog.normalizedChannelKey) {
      result.putIfAbsent('norm:$lightId', () => <EpgProgram>[]).add(prog);
    }
  }

  byId.forEach((cid, list) {
    result[cid] = list;
  });

  if (byId.isNotEmpty && aliases.isNotEmpty) {
    for (final a in aliases) {
      final list = byId[a.cid];
      if (list != null) {
        result.putIfAbsent('norm:${a.norm}', () => list);
      }
    }
  }

  return result;
}

({List<PersonShelfCard> directors, List<PersonShelfCard> actors})
_aggregatePeopleShelves(List<Map<String, Object?>> rows) {
  final dirCounts = <String, int>{};
  final dirLabels = <String, String>{};
  final dirImages = <String, String?>{};
  final dirScore = <String, double>{};

  final actCounts = <String, int>{};
  final actLabels = <String, String>{};
  final actImages = <String, String?>{};
  final actScore = <String, double>{};

  bool hasNonAscii(String s) => s.codeUnits.any((c) => c > 127);

  void accumulate(
    String? raw,
    Map<String, int> counts,
    Map<String, String> labels,
    Map<String, String?> images,
    Map<String, double> scores,
    double rank,
    String? img,
  ) {
    final people = VodTaxonomy.parsePeopleWithKeys(raw);
    if (people.isEmpty) return;
    for (final p in people) {
      final key = p.key;
      final name = p.display;
      counts[key] = (counts[key] ?? 0) + 1;
      final existingLabel = labels[key];
      if (existingLabel == null ||
          (!hasNonAscii(existingLabel) && hasNonAscii(name))) {
        labels[key] = name;
      }
      if (img != null && img.startsWith('http') && images[key] == null) {
        images[key] = img;
      }
      scores[key] = (scores[key] ?? 0) + rank;
    }
  }

  for (final r in rows) {
    final rank = (r['top_rank'] as num?)?.toDouble() ?? 5.0;
    final img = r['preview_img'] as String?;
    accumulate(
      r['dir_txt'] as String?,
      dirCounts,
      dirLabels,
      dirImages,
      dirScore,
      rank,
      img,
    );
    accumulate(
      r['cast_txt'] as String?,
      actCounts,
      actLabels,
      actImages,
      actScore,
      rank,
      img,
    );
  }

  List<PersonShelfCard> buildSorted(
    Map<String, int> counts,
    Map<String, String> labels,
    Map<String, String?> images,
    Map<String, double> scores,
    bool isDirector,
    int limit,
  ) {
    final keys = counts.keys.toList()
      ..sort((a, b) {
        final cmp = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
        if (cmp != 0) return cmp;
        return (scores[b] ?? 0).compareTo(scores[a] ?? 0);
      });
    return keys
        .take(limit)
        .map(
          (k) => PersonShelfCard(
            name: labels[k]!,
            isDirector: isDirector,
            count: counts[k] ?? 1,
            previewImageUrl: images[k],
          ),
        )
        .toList();
  }

  return (
    directors: buildSorted(
      dirCounts,
      dirLabels,
      dirImages,
      dirScore,
      true,
      30,
    ),
    actors: buildSorted(actCounts, actLabels, actImages, actScore, false, 40),
  );
}
