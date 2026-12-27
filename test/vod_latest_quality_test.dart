import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/playlist_source.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/vod_taxonomy.dart';
import 'package:kroma_tv/features/mobile/mobile_vod_tabs.dart';
import 'package:kroma_tv/features/vod/widgets/vod_catalog_view.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer()
      : super(configuration: const PlayerConfiguration(title: 'Test'));

  @override
  Future<void> open(Playable playable, {bool play = true}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration duration) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setAudioTrack(AudioTrack track) async {}

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}
}

class _TestVodController extends KromaController {
  final KromaAppState initialState;

  _TestVodController(this.initialState);

  @override
  KromaAppState build() {
    debugPlayerOverride = Player(platformPlayer: _FakePlatformPlayer());
    debugSkipBoot = true;
    super.build();
    return initialState;
  }

  void setTestState(KromaAppState next) {
    state = next;
  }
}

VodItem _movie({
  required int id,
  required String title,
  String? normalizedTitle,
  int? year,
  double? rating,
  double? imdbRating,
  double? tmdbRating,
  double rankScore = 7.0,
  String platform = 'Netflix',
  String genre = 'Drama',
}) {
  return VodItem(
    id: id,
    playlistId: 1,
    contentType: MediaContentType.movie,
    title: title,
    cleanTitle: title,
    normalizedTitle: normalizedTitle ?? title.toLowerCase().replaceAll(' ', ''),
    groupName: '$platform · $genre',
    platform: platform,
    canonicalGenre: genre,
    streamUrl: 'https://iptv.example.com/movie/$id.mp4',
    year: year,
    rating: rating,
    imdbRating: imdbRating,
    tmdbRating: tmdbRating,
    rankScore: rankScore,
  );
}

SeriesSummary _series({
  required String name,
  String? normalizedTitle,
  int? year,
  double? rating,
  double? imdbRating,
  double? tmdbRating,
  double rankScore = 7.2,
  int seasonCount = 2,
  String platform = 'HBO Max',
  String genre = 'Drama',
}) {
  return SeriesSummary(
    playlistId: 1,
    seriesName: name,
    normalizedTitle: normalizedTitle ?? name.toLowerCase().replaceAll(' ', ''),
    groupName: '$platform · $genre',
    platform: platform,
    canonicalGenre: genre,
    year: year,
    rating: rating,
    imdbRating: imdbRating,
    tmdbRating: tmdbRating,
    rankScore: rankScore,
    seasonCount: seasonCount,
    episodeCount: seasonCount * 8,
  );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('VodTaxonomy.effectiveQualityRating & selectLatestQuality', () {
    test('effectiveQualityRating prefers positive finite rating > imdb > tmdb', () {
      expect(VodTaxonomy.effectiveQualityRating(7.4, 8.1, 6.9), 7.4);
      expect(VodTaxonomy.effectiveQualityRating(null, 8.1, 6.9), 8.1);
      expect(VodTaxonomy.effectiveQualityRating(0.0, 7.6, 6.9), 7.6);
      expect(VodTaxonomy.effectiveQualityRating(null, 0.0, 6.8), 6.8);
      expect(VodTaxonomy.effectiveQualityRating(double.nan, -1.0, 7.2), 7.2);
      expect(VodTaxonomy.effectiveQualityRating(null, null, 0.0), isNull);
    });

    test('movies enforce >= 6.5, exclude unrated/future years, deduplicate, and sort by year/rank/rating', () {
      const refYear = 2026;
      final pool = <VodItem>[
        _movie(id: 1, title: 'Bogus Future', year: 2099, rating: 9.2, rankScore: 9.5),
        _movie(id: 2, title: 'Unrated Recent', year: 2026, rating: null, rankScore: 9.0),
        _movie(id: 3, title: 'Zero Rated', year: 2026, rating: 0.0, rankScore: 9.0),
        _movie(id: 4, title: 'Low Trash', year: 2026, rating: 5.9, rankScore: 8.5),
        _movie(id: 5, title: 'No Year', year: null, rating: 8.8, rankScore: 9.0),
        _movie(id: 6, title: 'Next Year Early', year: 2027, rating: 7.4, rankScore: 7.4),
        _movie(id: 7, title: 'Top 2026 A', year: 2026, rating: 7.8, rankScore: 8.2),
        _movie(id: 8, title: 'Top 2026 B', year: 2026, rating: 8.1, rankScore: 7.9),
        _movie(id: 9, title: 'Top 2026 A Dup', normalizedTitle: 'top2026a', year: 2025, rating: 8.5, rankScore: 8.9),
        _movie(id: 10, title: 'Imdb Only 2025', year: 2025, rating: null, imdbRating: 6.9, rankScore: 7.1),
        _movie(id: 11, title: 'Solid 2025', year: 2025, rating: 7.5, rankScore: 7.8),
        _movie(id: 12, title: 'Solid 2024', year: 2024, rating: 6.5, rankScore: 7.0),
        _movie(id: 13, title: 'Older 2023', year: 2023, rating: 8.9, rankScore: 9.1),
      ];

      final selected = VodTaxonomy.selectLatestQuality<VodItem>(
        pool,
        referenceYear: refYear,
        keyOf: (m) => m.normalizedTitle,
        yearOf: (m) => m.year,
        ratingOf: (m) => VodTaxonomy.effectiveQualityRating(
          m.rating,
          m.imdbRating,
          m.tmdbRating,
        ),
        rankScoreOf: (m) => m.rankScore,
        minRating: VodTaxonomy.latestMovieMinRating,
      );

      // Primary window (2024..2027) already yields 6 valid unique movies -> 2023 excluded.
      expect(
        selected.map((m) => m.cleanTitle).toList(),
        [
          'Next Year Early',
          'Top 2026 A',
          'Top 2026 B',
          'Solid 2025',
          'Imdb Only 2025',
          'Solid 2024',
        ],
      );
    });

    test('movies expand softly to referenceYear - 4 when primary window has < 6 items but never dip below 6.5', () {
      const refYear = 2026;
      final pool = <VodItem>[
        _movie(id: 1, title: 'Recent 2026', year: 2026, rating: 7.3, rankScore: 7.5),
        _movie(id: 2, title: 'Recent 2025', year: 2025, rating: 6.8, rankScore: 7.0),
        _movie(id: 3, title: 'Fallback 2023', year: 2023, rating: 7.9, rankScore: 8.0),
        _movie(id: 4, title: 'Fallback 2022', year: 2022, rating: 6.6, rankScore: 6.8),
        _movie(id: 5, title: 'Too Old 2021', year: 2021, rating: 9.0, rankScore: 9.2),
        _movie(id: 6, title: 'Below Floor 2026', year: 2026, rating: 6.4, rankScore: 8.0),
      ];

      final selected = VodTaxonomy.selectLatestQuality<VodItem>(
        pool,
        referenceYear: refYear,
        keyOf: (m) => m.normalizedTitle,
        yearOf: (m) => m.year,
        ratingOf: (m) => VodTaxonomy.effectiveQualityRating(
          m.rating,
          m.imdbRating,
          m.tmdbRating,
        ),
        rankScoreOf: (m) => m.rankScore,
        minRating: VodTaxonomy.latestMovieMinRating,
      );

      expect(
        selected.map((m) => m.cleanTitle).toList(),
        ['Recent 2026', 'Recent 2025', 'Fallback 2023', 'Fallback 2022'],
      );
    });

    test('series prefer >= 7.0 and fall back to >= 6.5 only when < 6 titles qualify across 4 years', () {
      const refYear = 2026;
      final sparsePool = <SeriesSummary>[
        _series(name: 'Prestige 2026', year: 2026, rating: 8.4, rankScore: 8.5),
        _series(name: 'Prestige 2025', year: 2025, rating: 7.5, rankScore: 7.6),
        _series(name: 'Prestige 2023', year: 2023, rating: 7.2, rankScore: 7.4),
        _series(name: 'Good 2026', year: 2026, rating: 6.7, rankScore: 6.9),
        _series(name: 'Good 2024', year: 2024, rating: 6.5, rankScore: 6.7),
        _series(name: 'Low 2026', year: 2026, rating: 6.2, rankScore: 7.0),
        _series(name: 'Unrated 2026', year: 2026, rating: null, rankScore: 8.0),
      ];

      final fallbackSelected = VodTaxonomy.selectLatestQuality<SeriesSummary>(
        sparsePool,
        referenceYear: refYear,
        keyOf: (s) => s.normalizedTitle,
        yearOf: (s) => s.year,
        ratingOf: (s) => VodTaxonomy.effectiveQualityRating(
          s.rating,
          s.imdbRating,
          s.tmdbRating,
        ),
        rankScoreOf: (s) => s.rankScore,
        minRating: VodTaxonomy.latestSeriesMinRating,
        fallbackMinRating: VodTaxonomy.latestSeriesFallbackMinRating,
      );

      expect(
        fallbackSelected.map((s) => s.seriesName).toList(),
        [
          'Prestige 2026',
          'Good 2026',
          'Prestige 2025',
          'Good 2024',
          'Prestige 2023',
        ],
      );

      // When >= 6 series meet 7.0 in the primary window, 6.7 series must NOT be included.
      final richPool = <SeriesSummary>[
        for (var i = 1; i <= 6; i++)
          _series(
            name: 'High $i',
            year: 2026 - (i % 2),
            rating: 7.0 + i * 0.2,
            rankScore: 7.5 + i * 0.1,
          ),
        _series(name: 'Good 6.8', year: 2026, rating: 6.8, rankScore: 7.0),
      ];
      final strictSelected = VodTaxonomy.selectLatestQuality<SeriesSummary>(
        richPool,
        referenceYear: refYear,
        keyOf: (s) => s.normalizedTitle,
        yearOf: (s) => s.year,
        ratingOf: (s) => VodTaxonomy.effectiveQualityRating(
          s.rating,
          s.imdbRating,
          s.tmdbRating,
        ),
        rankScoreOf: (s) => s.rankScore,
        minRating: VodTaxonomy.latestSeriesMinRating,
        fallbackMinRating: VodTaxonomy.latestSeriesFallbackMinRating,
      );

      expect(strictSelected, hasLength(6));
      expect(strictSelected.any((s) => s.seriesName == 'Good 6.8'), isFalse);
    });

    test('prioritizes popular mainstream releases over inflated 9.0 niche and breaks ties daily instead of alphabetically', () {
      const refYear = 2026;
      final pool = <SeriesSummary>[
        _series(
          name: 'Baki-Dou',
          year: 2026,
          rating: 9.0,
          rankScore: 7.8,
          genre: 'Animación',
          platform: 'Netflix',
        ),
        _series(
          name: 'A K-Drama Hit',
          year: 2026,
          rating: 9.0,
          rankScore: 7.8,
          genre: 'Drama',
          platform: 'K-Dramas Corea',
        ),
        _series(
          name: 'Off Campus',
          year: 2026,
          rating: 7.7,
          rankScore: 7.1,
          genre: 'Drama',
          platform: 'Prime Video',
        ),
        _series(
          name: 'Spider-Noir',
          year: 2026,
          rating: 8.0,
          rankScore: 7.3,
          genre: 'Acción',
          platform: 'Prime Video',
        ),
        _series(
          name: 'MobLand',
          year: 2025,
          rating: 8.3,
          rankScore: 7.5,
          genre: 'Thriller',
          platform: 'SkyShowtime',
        ),
        _series(
          name: 'La Odisea',
          year: 2026,
          rating: 8.4,
          rankScore: 7.6,
          genre: 'Acción',
          platform: 'Otros',
        ),
      ];

      final popSignals = <String, LatestPopularitySignal>{
        'offcampus': const LatestPopularitySignal(rank: 2, imdbScore: 7.7, imdbVotes: 28000),
        'spidernoir': const LatestPopularitySignal(rank: 1, imdbScore: 8.0, imdbVotes: 45000),
        'mobland': const LatestPopularitySignal(rank: 3, imdbScore: 8.3, imdbVotes: 55000),
        'laodisea': const LatestPopularitySignal(rank: 4, imdbScore: 8.4, imdbVotes: 70000),
      };

      final selected = VodTaxonomy.selectLatestQuality<SeriesSummary>(
        pool,
        referenceYear: refYear,
        keyOf: (s) => s.normalizedTitle,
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
        imdbRatingOf: (s) => s.imdbRating,
        voteCountOf: (s) => s.voteCount,
        popularityMatchOf: (s) => popSignals[s.normalizedTitle],
        dateSeed: DateTime(2026, 5, 10),
        minRating: VodTaxonomy.latestSeriesMinRating,
      );

      // Top 4 must be exclusively the popular mainstream titles ahead of 9.0 niche entries.
      expect(
        selected.take(4).map((s) => s.seriesName).toSet(),
        {'Spider-Noir', 'Off Campus', 'MobLand', 'La Odisea'},
      );

      // Verify tied local titles do not fall back to alphabetical order and rotate across days.
      final tiedPool = [
        for (final name in ['Alpha', 'Beta', 'Charlie', 'Delta', 'Echo', 'Foxtrot', 'Golf', 'Hotel'])
          _series(name: name, year: 2026, rating: 7.8, rankScore: 7.5),
      ];
      final day1 = VodTaxonomy.selectLatestQuality<SeriesSummary>(
        tiedPool,
        referenceYear: refYear,
        keyOf: (s) => s.normalizedTitle,
        yearOf: (s) => s.year,
        ratingOf: (s) => s.rating,
        rankScoreOf: (s) => s.rankScore,
        titleOf: (s) => s.seriesName,
        dateSeed: DateTime(2026, 5, 10),
        minRating: VodTaxonomy.latestSeriesMinRating,
      ).map((s) => s.seriesName).toList();
      final day2 = VodTaxonomy.selectLatestQuality<SeriesSummary>(
        tiedPool,
        referenceYear: refYear,
        keyOf: (s) => s.normalizedTitle,
        yearOf: (s) => s.year,
        ratingOf: (s) => s.rating,
        rankScoreOf: (s) => s.rankScore,
        titleOf: (s) => s.seriesName,
        dateSeed: DateTime(2026, 5, 11),
        minRating: VodTaxonomy.latestSeriesMinRating,
      ).map((s) => s.seriesName).toList();

      expect(day1, isNot(equals(['Alpha', 'Beta', 'Charlie', 'Delta', 'Echo', 'Foxtrot', 'Golf', 'Hotel'])));
      expect(day1, isNot(equals(day2)));
    });

    test('excludes EN/VOSE/LAT foreign tracks, podcasts, compilations, and kids/reality shows', () {
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(title: 'EN - A Beautiful Obsession'),
        isTrue,
      );
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(title: 'Serie Nueva [VOSE]'),
        isTrue,
      );
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(title: 'Estreno (LAT)'),
        isTrue,
      );
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(
          title: 'Normal Title',
          groupName: 'Series Latino',
        ),
        isTrue,
      );
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(
          title: 'Heartstopper Forever: The Official Podcast',
        ),
        isTrue,
      );
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(
          title: 'Bluey Compilados',
          canonicalGenre: 'Infantil',
        ),
        isTrue,
      );
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(
          title: 'La Isla de las Tentaciones',
          genres: 'Reality-TV',
        ),
        isTrue,
      );
      // Normal Spanish titles containing "en" / "de" as words must NOT be excluded.
      expect(
        VodTaxonomy.isExcludedFromLatestReleases(
          title: 'Atrapado en el tiempo',
          groupName: 'Netflix · Drama',
          canonicalGenre: 'Drama',
        ),
        isFalse,
      );
    });

    test('enforces niche diversity quotas (max 2 Animation, max 2 Documentary, max 4 niche total)', () {
      const refYear = 2026;
      final pool = <SeriesSummary>[
        for (var i = 1; i <= 8; i++)
          _series(
            name: 'Mainstream $i',
            year: 2026,
            rating: 7.6,
            rankScore: 7.4,
            genre: 'Drama',
          ),
        for (var i = 1; i <= 5; i++)
          _series(
            name: 'Anime $i',
            year: 2026,
            rating: 8.2,
            rankScore: 7.9,
            genre: 'Animación',
          ),
        for (var i = 1; i <= 4; i++)
          _series(
            name: 'Docu $i',
            year: 2026,
            rating: 8.1,
            rankScore: 7.8,
            genre: 'Documentales',
          ),
        for (var i = 1; i <= 3; i++)
          _series(
            name: 'KDrama $i',
            year: 2026,
            rating: 8.3,
            rankScore: 7.9,
            genre: 'Drama',
            platform: 'K-Dramas Corea',
          ),
      ];

      final selected = VodTaxonomy.selectLatestQuality<SeriesSummary>(
        pool,
        referenceYear: refYear,
        keyOf: (s) => s.normalizedTitle,
        yearOf: (s) => s.year,
        ratingOf: (s) => s.rating,
        rankScoreOf: (s) => s.rankScore,
        titleOf: (s) => s.seriesName,
        groupOf: (s) => s.groupName,
        genreOf: (s) => s.canonicalGenre,
        dateSeed: DateTime(2026, 5, 10),
        minRating: VodTaxonomy.latestSeriesMinRating,
      );

      final animCount = selected.where((s) => s.canonicalGenre == 'Animación').length;
      final docCount = selected.where((s) => s.canonicalGenre == 'Documentales').length;
      final nicheCount = selected
          .where(
            (s) => VodTaxonomy.isNicheLatestRelease(
              title: s.seriesName,
              groupName: s.groupName,
              canonicalGenre: s.canonicalGenre,
            ),
          )
          .length;

      expect(animCount, lessThanOrEqualTo(2));
      expect(docCount, lessThanOrEqualTo(2));
      expect(nicheCount, lessThanOrEqualTo(4));
      expect(selected.where((s) => s.seriesName.startsWith('Mainstream')).length, 8);
    });

    test('suppresses ambiguous short classic acclaim for >=2024 releases and shrinks inflated 9.0 without votes', () {
      // Documentary "León" (2026) must NOT inherit Léon (1994)'s 8.88 acclaim.
      final leon2026 = VodTaxonomy.computeRankScore(
        cleanTitle: 'León',
        rawGroup: 'Documentales',
        normalizedTitle: 'leon',
        compositeRating: 7.5,
        year: 2026,
      );
      final leon1994 = VodTaxonomy.computeRankScore(
        cleanTitle: 'Léon',
        rawGroup: 'Acción',
        normalizedTitle: 'leon',
        compositeRating: 8.5,
        year: 1994,
      );
      expect(leon2026, lessThan(7.5));
      expect(leon1994, greaterThan(8.5));

      // Modern acclaimed titles >= 2024 retain their acclaim.
      final anora2024 = VodTaxonomy.computeRankScore(
        cleanTitle: 'Anora',
        rawGroup: 'Drama',
        normalizedTitle: 'anora',
        compositeRating: 7.9,
        year: 2024,
      );
      expect(anora2024, greaterThan(8.2));

      // Unverified Xtream 9.0 with 0 votes must rank BELOW a real 8.3 title.
      final inflated90 = VodTaxonomy.computeRankScore(
        cleanTitle: 'Estreno Desconocido',
        rawGroup: 'Series',
        compositeRating: 9.0,
        voteCount: 0,
        year: 2026,
      );
      final real83 = VodTaxonomy.computeRankScore(
        cleanTitle: 'Serie Real Aclamada',
        rawGroup: 'Series',
        compositeRating: 8.3,
        imdbRating: 8.3,
        voteCount: 45000,
        year: 2026,
      );
      expect(inflated90, lessThan(real83));
    });
  });

  group('VodHomeData propagation', () {
    test('preserves and updates latestQualityMovies and latestQualitySeries across copy helpers and prunes items whose enriched rating drops below floor', () {
      final m1 = _movie(id: 10, title: 'Estreno A', year: 2026, rating: 7.8);
      final m2 = _movie(id: 11, title: 'Estreno B', year: 2026, rating: 7.4);
      final s1 = _series(name: 'Serie Nueva', year: 2026, rating: 8.1);
      final s2 = _series(name: 'Proyecto Final', year: 2026, rating: 9.0);

      final movieHome = VodHomeData(latestQualityMovies: [m1, m2]);
      expect(movieHome.isEmpty, isFalse);

      final updatedMovie = m1.copyWith(isFavorite: true);
      expect(
        movieHome.replaceMovie(updatedMovie).latestQualityMovies.first.isFavorite,
        isTrue,
      );
      // Enriched movie dropping to 6.1 is pruned from latestQualityMovies.
      final prunedMovieHome = movieHome.replaceMovie(
        m2.copyWith(rating: 6.1, imdbRating: 6.1, metadataFetched: true),
      );
      expect(
        prunedMovieHome.latestQualityMovies.map((m) => m.cleanTitle).toList(),
        ['Estreno A'],
      );
      expect(
        movieHome.withPeople(directorCards: const []).latestQualityMovies,
        hasLength(2),
      );
      expect(
        movieHome.upsertContinueWatching(m1.copyWith(resumePositionSec: 60, durationSec: 3600)).latestQualityMovies,
        hasLength(2),
      );

      final seriesHome = VodHomeData(latestQualitySeries: [s1, s2]);
      expect(seriesHome.isEmpty, isFalse);
      expect(
        seriesHome.replaceSeries(s1.copyWith(isFavorite: true)).latestQualitySeries.first.isFavorite,
        isTrue,
      );
      // Enriched series dropping from 9.0 Xtream to 6.4 IMDb is pruned from latestQualitySeries.
      final prunedSeriesHome = seriesHome.replaceSeries(
        s2.copyWith(rating: 6.4, imdbRating: 6.4, metadataFetched: true),
      );
      expect(
        prunedSeriesHome.latestQualitySeries.map((s) => s.seriesName).toList(),
        ['Serie Nueva'],
      );
      expect(
        seriesHome.upsertSeriesContinueWatching(seriesName: 'Serie Nueva', resolvedItem: null).latestQualitySeries,
        hasLength(2),
      );
    });
  });

  group('AppDatabase.getVodHomeData SQLite integration', () {
    test('populates latestQualityMovies and latestQualitySeries with quality & recency filters', () async {
      final db = await AppDatabase.openInMemoryForTesting();
      addTearDown(db.closeForTesting);

      final plId = await db.insertPlaylist(
        const PlaylistSource(
          name: 'Test VOD',
          type: PlaylistType.m3uUrl,
          urlOrPath: 'https://iptv.example.com/vod.m3u',
        ),
      );

      final curYear = DateTime.now().year;

      await db.replacePlaylistVodItems(plId, [
        // Movies
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Estreno Top',
          cleanTitle: 'Estreno Top',
          normalizedTitle: 'estrenotop',
          groupName: 'Netflix',
          platform: 'Netflix',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/m1.mp4',
          year: curYear,
          rating: 8.1,
          rankScore: 8.4,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Solo IMDb',
          cleanTitle: 'Solo IMDb',
          normalizedTitle: 'soloimdb',
          groupName: 'Prime Video',
          platform: 'Prime Video',
          canonicalGenre: 'Thriller',
          streamUrl: 'https://iptv.example.com/m2.mp4',
          year: curYear - 1,
          rating: 0.0,
          imdbRating: 7.2,
          rankScore: 7.4,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Fallback Reciente',
          cleanTitle: 'Fallback Reciente',
          normalizedTitle: 'fallbackreciente',
          groupName: 'HBO Max',
          platform: 'HBO Max',
          canonicalGenre: 'Acción',
          streamUrl: 'https://iptv.example.com/m3.mp4',
          year: curYear - 3,
          rating: 7.0,
          rankScore: 7.1,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Morralla Nueva',
          cleanTitle: 'Morralla Nueva',
          normalizedTitle: 'morrallanueva',
          groupName: 'Netflix',
          platform: 'Netflix',
          canonicalGenre: 'Comedia',
          streamUrl: 'https://iptv.example.com/m4.mp4',
          year: curYear,
          rating: 5.4,
          rankScore: 6.0,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Sin Nota Nueva',
          cleanTitle: 'Sin Nota Nueva',
          normalizedTitle: 'sinnotanueva',
          groupName: 'Netflix',
          platform: 'Netflix',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/m5.mp4',
          year: curYear,
          rating: null,
          rankScore: 7.0,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Basura 2099',
          cleanTitle: 'Basura 2099',
          normalizedTitle: 'basura2099',
          groupName: 'Netflix',
          platform: 'Netflix',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/m6.mp4',
          year: 2099,
          rating: 9.0,
          rankScore: 9.0,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.movie,
          title: 'Clásico Antiguo',
          cleanTitle: 'Clásico Antiguo',
          normalizedTitle: 'clasicoantiguo',
          groupName: 'Drama',
          platform: 'Otros',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/m7.mp4',
          year: curYear - 10,
          rating: 8.9,
          rankScore: 9.1,
        ),
        // Series (multiple episodes grouped by normalized_title)
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.series,
          title: 'Serie Aclamada S01E01',
          cleanTitle: 'Serie Aclamada S01E01',
          seriesName: 'Serie Aclamada',
          normalizedTitle: 'serieaclamada',
          groupName: 'HBO Max',
          platform: 'HBO Max',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/s1e1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear,
          rating: 8.3,
          rankScore: 8.6,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.series,
          title: 'Serie Aclamada S01E02',
          cleanTitle: 'Serie Aclamada S01E02',
          seriesName: 'Serie Aclamada',
          normalizedTitle: 'serieaclamada',
          groupName: 'HBO Max',
          platform: 'HBO Max',
          canonicalGenre: 'Drama',
          streamUrl: 'https://iptv.example.com/s1e2.mp4',
          seasonNumber: 1,
          episodeNumber: 2,
          year: curYear,
          rating: 8.3,
          rankScore: 8.6,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.series,
          title: 'Serie Fallback 6.7 S01E01',
          cleanTitle: 'Serie Fallback 6.7 S01E01',
          seriesName: 'Serie Fallback 6.7',
          normalizedTitle: 'seriefallback67',
          groupName: 'Netflix',
          platform: 'Netflix',
          canonicalGenre: 'Thriller',
          streamUrl: 'https://iptv.example.com/s2e1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear - 1,
          rating: null,
          tmdbRating: 6.7,
          rankScore: 6.9,
        ),
        VodItem(
          playlistId: plId,
          contentType: MediaContentType.series,
          title: 'Serie Floja S01E01',
          cleanTitle: 'Serie Floja S01E01',
          seriesName: 'Serie Floja',
          normalizedTitle: 'seriefloja',
          groupName: 'Netflix',
          platform: 'Netflix',
          canonicalGenre: 'Comedia',
          streamUrl: 'https://iptv.example.com/s3e1.mp4',
          seasonNumber: 1,
          episodeNumber: 1,
          year: curYear,
          rating: 5.8,
          rankScore: 6.0,
        ),
      ]);

      final movieHome = await db.getVodHomeData(
        MediaContentType.movie,
        playlistId: plId,
      );
      expect(
        movieHome.latestQualityMovies.map((m) => m.cleanTitle).toList(),
        ['Estreno Top', 'Solo IMDb', 'Fallback Reciente'],
      );

      final seriesHome = await db.getVodHomeData(
        MediaContentType.series,
        playlistId: plId,
      );
      expect(
        seriesHome.latestQualitySeries.map((s) => s.seriesName).toList(),
        ['Serie Aclamada', 'Serie Fallback 6.7'],
      );
      expect(seriesHome.latestQualitySeries.first.episodeCount, 2);
    });
  });

  group('VodCatalogView (TV / Windows) Latest Quality shelf', () {
    testWidgets('shows fixed Últimas novedades in Movies and skips redundant mood_fresh', (tester) async {
      tester.view.physicalSize = const Size(1440, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final curYear = DateTime.now().year;
      final recentMovies = [
        for (var i = 1; i <= 5; i++)
          _movie(
            id: i,
            title: 'Estreno Peli $i',
            year: curYear,
            rating: 7.0 + i * 0.2,
            rankScore: 7.5 + i * 0.1,
          ),
      ];

      final ctrl = _TestVodController(
        KromaAppState(
          isLoadingData: false,
          moviesTotalCount: recentMovies.length,
          visibleMovies: recentMovies,
          movieHomeData: VodHomeData(
            heroMovies: recentMovies.take(2).toList(),
            latestQualityMovies: recentMovies,
            topMovies: recentMovies,
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [kromaControllerProvider.overrideWith(() => ctrl)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: VodCatalogView(
                isSeries: false,
                onOpenPlaylists: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('vod_latest_quality_shelf')), findsOneWidget);
      expect(find.text('Últimas novedades'), findsOneWidget);
      expect(find.text('ESTRENOS DESTACADOS'), findsNothing);
      expect(find.text('Estrenos populares · Nota ≥ 6.5'), findsNothing);
      expect(find.text('Recién salidas del horno'), findsNothing);
    });

    testWidgets('shows fixed Últimas novedades in Series with dynamic 7.0 / 6.5 badge and skips mood_fresh_series', (tester) async {
      tester.view.physicalSize = const Size(1440, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final curYear = DateTime.now().year;
      final highSeries = [
        for (var i = 1; i <= 5; i++)
          _series(
            name: 'Serie Alta $i',
            year: curYear,
            rating: 7.5 + i * 0.2,
            rankScore: 7.8 + i * 0.1,
          ),
      ];

      final ctrl = _TestVodController(
        KromaAppState(
          isLoadingData: false,
          seriesTotalCount: highSeries.length,
          visibleSeries: highSeries,
          seriesHomeData: VodHomeData(
            heroSeries: highSeries.take(2).toList(),
            latestQualitySeries: highSeries,
            topSeries: highSeries,
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [kromaControllerProvider.overrideWith(() => ctrl)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: VodCatalogView(
                isSeries: true,
                onOpenPlaylists: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('vod_latest_quality_shelf')), findsOneWidget);
      expect(find.text('Últimas novedades'), findsOneWidget);
      expect(find.text('Estrenos populares · Nota ≥ 7.0'), findsNothing);
      expect(find.text('Lo más nuevo para empezar hoy'), findsNothing);

      // Update with a 6.7 fallback series -> shelf stays clean without side subtitle.
      ctrl.setTestState(
        ctrl.state.copyWith(
          seriesHomeData: VodHomeData(
            heroSeries: highSeries.take(2).toList(),
            latestQualitySeries: [
              ...highSeries.take(2),
              _series(name: 'Serie Fallback', year: curYear, rating: 6.7),
            ],
            topSeries: highSeries,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Últimas novedades'), findsOneWidget);
      expect(find.text('Estrenos populares · Nota ≥ 6.5'), findsNothing);
    });
  });

  group('MobileMoviesTab & MobileSeriesTab Latest Quality carousel', () {
    testWidgets('MobileMoviesTab shows Últimas novedades without filters and hides it when a filter is active', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final curYear = DateTime.now().year;
      final latest = [
        _movie(id: 1, title: 'Novedad Uno', year: curYear, rating: 7.9),
        _movie(id: 2, title: 'Novedad Dos', year: curYear - 1, rating: 6.8),
      ];
      final catalog = [
        ...latest,
        _movie(id: 3, title: 'Catálogo Tres', year: 2015, rating: 7.4),
      ];
      VodItem? tapped;

      final ctrl = _TestVodController(
        KromaAppState(
          isLoadingData: false,
          moviesTotalCount: catalog.length,
          visibleMovies: catalog,
          movieHomeData: VodHomeData(
            latestQualityMovies: latest,
            platformCounts: const {'Netflix': 3},
            genreCards: const [GenreShelfCard(genre: 'Drama', count: 3)],
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [kromaControllerProvider.overrideWith(() => ctrl)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: 44, bottom: 92),
              ),
              child: Scaffold(
                body: MobileMoviesTab(
                  onOpenSearch: () {},
                  onSelectMovie: (m) => tapped = m,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Últimas novedades'), findsOneWidget);
      expect(find.text('★ 6.5+'), findsOneWidget);
      expect(find.byKey(const Key('mobile_latest_movies_shelf')), findsOneWidget);
      expect(find.text('Todas las películas'), findsOneWidget);

      await tester.tap(
        find
            .descendant(
              of: find.byKey(const Key('mobile_latest_movies_shelf')),
              matching: find.text('Novedad Uno'),
            )
            .first,
      );
      expect(tapped?.cleanTitle, 'Novedad Uno');

      // Activate platform filter -> shelf hides cleanly.
      ctrl.setTestState(ctrl.state.copyWith(moviePlatformFilter: 'Netflix'));
      await tester.pump();

      expect(find.byKey(const Key('mobile_latest_movies_shelf')), findsNothing);
      expect(find.text('Últimas novedades'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MobileSeriesTab shows Últimas novedades without filters and hides it when a genre filter is active', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final curYear = DateTime.now().year;
      final latest = [
        _series(name: 'Serie Nueva Uno', year: curYear, rating: 8.2),
        _series(name: 'Serie Nueva Dos', year: curYear - 1, rating: 7.4),
      ];
      final catalog = [
        ...latest,
        _series(name: 'Serie Clásica', year: 2012, rating: 8.8),
      ];
      SeriesSummary? tapped;

      final ctrl = _TestVodController(
        KromaAppState(
          isLoadingData: false,
          seriesTotalCount: catalog.length,
          visibleSeries: catalog,
          seriesHomeData: VodHomeData(
            latestQualitySeries: latest,
            platformCounts: const {'HBO Max': 3},
            genreCards: const [GenreShelfCard(genre: 'Drama', count: 3)],
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [kromaControllerProvider.overrideWith(() => ctrl)],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: 44, bottom: 92),
              ),
              child: Scaffold(
                body: MobileSeriesTab(
                  onOpenSearch: () {},
                  onSelectSeries: (s) => tapped = s,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Últimas novedades'), findsOneWidget);
      expect(find.text('★ 7.0+'), findsOneWidget);
      expect(find.byKey(const Key('mobile_latest_series_shelf')), findsOneWidget);
      expect(find.text('Todas las series'), findsOneWidget);

      await tester.tap(
        find
            .descendant(
              of: find.byKey(const Key('mobile_latest_series_shelf')),
              matching: find.text('Serie Nueva Uno'),
            )
            .first,
      );
      expect(tapped?.seriesName, 'Serie Nueva Uno');

      // Activate genre filter -> shelf hides cleanly.
      ctrl.setTestState(ctrl.state.copyWith(seriesGenreFilter: 'Drama'));
      await tester.pump();

      expect(find.byKey(const Key('mobile_latest_series_shelf')), findsNothing);
      expect(find.text('Últimas novedades'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
