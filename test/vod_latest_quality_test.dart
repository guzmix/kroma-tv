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
  });

  group('VodHomeData propagation', () {
    test('preserves and updates latestQualityMovies and latestQualitySeries across copy helpers', () {
      final m1 = _movie(id: 10, title: 'Estreno A', year: 2026, rating: 7.8);
      final s1 = _series(name: 'Serie Nueva', year: 2026, rating: 8.1);

      final movieHome = VodHomeData(latestQualityMovies: [m1]);
      expect(movieHome.isEmpty, isFalse);

      final updatedMovie = m1.copyWith(isFavorite: true);
      expect(
        movieHome.replaceMovie(updatedMovie).latestQualityMovies.first.isFavorite,
        isTrue,
      );
      expect(
        movieHome.withPeople(directorCards: const []).latestQualityMovies,
        hasLength(1),
      );
      expect(
        movieHome.upsertContinueWatching(m1.copyWith(resumePositionSec: 60, durationSec: 3600)).latestQualityMovies,
        hasLength(1),
      );

      final seriesHome = VodHomeData(latestQualitySeries: [s1]);
      expect(seriesHome.isEmpty, isFalse);
      expect(
        seriesHome.replaceSeries(s1.copyWith(isFavorite: true)).latestQualitySeries.first.isFavorite,
        isTrue,
      );
      expect(
        seriesHome.upsertSeriesContinueWatching(seriesName: 'Serie Nueva', resolvedItem: null).latestQualitySeries,
        hasLength(1),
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
      expect(find.text('ESTRENOS DESTACADOS'), findsOneWidget);
      expect(find.text('Lo más reciente · Nota ≥ 6.5'), findsOneWidget);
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
      expect(find.text('Lo más reciente · Nota ≥ 7.0'), findsOneWidget);
      expect(find.text('Lo más nuevo para empezar hoy'), findsNothing);

      // Update with a 6.7 fallback series -> badge adjusts to ≥ 6.5.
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

      expect(find.text('Lo más reciente · Nota ≥ 6.5'), findsOneWidget);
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
