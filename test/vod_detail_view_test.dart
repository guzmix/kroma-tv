import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/repositories/iptv_repository.dart';
import 'package:kroma_tv/data/services/person_photo_resolver.dart';
import 'package:kroma_tv/features/vod/widgets/vod_detail_widgets.dart';
import 'package:kroma_tv/features/mobile/mobile_vod_detail.dart';
import 'package:kroma_tv/features/vod/vod_detail_logic.dart';
import 'package:kroma_tv/features/vod/widgets/vod_detail_dialogs.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

VodItem _movie({
  int id = 10,
  bool favorite = false,
  bool watched = false,
  int resumeSec = 0,
  int durationSec = 7200,
  String plot =
      'Una sinopsis suficientemente larga para comprobar que el texto queda recortado por defecto y se puede expandir al pulsar Leer más en la ficha cinematográfica de la película.',
}) {
  return VodItem(
    id: id,
    playlistId: 1,
    contentType: MediaContentType.movie,
    title: 'Dune 4K HEVC',
    cleanTitle: 'Dune',
    normalizedTitle: 'dune',
    groupName: 'Películas',
    platform: 'HBO',
    canonicalGenre: 'Ciencia ficción',
    streamUrl: 'https://vod.test/dune.mkv',
    year: 2021,
    rating: 8.4,
    runtime: '155 min',
    plot: plot,
    genres: 'Ciencia ficción · Aventura',
    castNames: 'Timothée Chalamet, Zendaya',
    director: 'Denis Villeneuve',
    imdbId: 'tt1160419',
    isFavorite: favorite,
    isWatched: watched,
    resumePositionSec: resumeSec,
    durationSec: durationSec,
    metadataFetched: true,
  );
}

VodItem _episode({
  required int id,
  int season = 1,
  int episode = 1,
  bool watched = false,
  int resumeSec = 0,
  String plot = 'El piloto presenta el imperio de la metanfetamina.',
}) {
  return VodItem(
    id: id,
    playlistId: 1,
    contentType: MediaContentType.series,
    title: 'Breaking Bad S0${season}E0$episode',
    cleanTitle: 'Breaking Bad',
    normalizedTitle: 'breakingbad',
    groupName: 'Series',
    streamUrl: 'https://vod.test/bb/s${season}e$episode.mkv',
    seriesName: 'Breaking Bad',
    seasonNumber: season,
    episodeNumber: episode,
    plot: plot,
    isWatched: watched,
    resumePositionSec: resumeSec,
    durationSec: 2800,
    lastWatchedMs: watched || resumeSec > 0 ? 4000 : null,
    metadataFetched: true,
  );
}

const _series = SeriesSummary(
  playlistId: 1,
  seriesName: 'Breaking Bad',
  normalizedTitle: 'breakingbad',
  groupName: 'Series',
  platform: 'Netflix',
  canonicalGenre: 'Drama',
  year: 2008,
  rating: 9.5,
  plot:
      'Un profesor de química se asocia con un antiguo alumno para fabricar y vender metanfetamina y asegurar el futuro de su familia. Esta sinopsis es lo bastante larga como para recortarse.',
  genres: 'Drama · Crimen',
  castNames: 'Bryan Cranston, Aaron Paul',
  director: 'Vince Gilligan',
  imdbId: 'tt0903747',
  seasonCount: 2,
  episodeCount: 4,
  metadataFetched: true,
);

class _DetailRepo extends IptvRepository {
  List<VodItem> episodes;
  List<VodItem> movies;
  List<SeriesSummary> seriesList;
  final List<String> favoriteMovies = [];
  final List<String> favoriteSeries = [];

  _DetailRepo({
    this.episodes = const [],
    this.movies = const [],
    this.seriesList = const [],
  });

  @override
  Future<List<VodItem>> getEpisodesForSeries(
    String seriesName, {
    int? playlistId,
    SeriesSummary? seriesSummary,
  }) async =>
      [...episodes];

  @override
  Future<int?> setEpisodesWatched(
    List<VodItem> targets, {
    required bool watched,
  }) async {
    final ids = targets.map((e) => e.id).whereType<int>().toSet();
    episodes = episodes
        .map(
          (e) => ids.contains(e.id)
              ? e.copyWith(
                  isWatched: watched,
                  resumePositionSec: 0,
                  lastWatchedMs: watched ? 9000 : null,
                  clearLastWatchedMs: !watched,
                )
              : e,
        )
        .toList();
    movies = movies
        .map(
          (m) => ids.contains(m.id)
              ? m.copyWith(
                  isWatched: watched,
                  resumePositionSec: 0,
                  lastWatchedMs: watched ? 9000 : null,
                  clearLastWatchedMs: !watched,
                )
              : m,
        )
        .toList();
    return watched ? 9000 : null;
  }

  @override
  Future<void> toggleVodFavorite(VodItem item) async {
    favoriteMovies.add(item.cleanTitle);
  }

  @override
  Future<void> toggleSeriesFavorite(SeriesSummary series) async {
    favoriteSeries.add(series.seriesName);
  }

  @override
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
  }) async =>
      movies;

  @override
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
  }) async =>
      seriesList;
}

class _DetailController extends KromaController {
  final List<VodItem> played = [];
  String? openedMoviePerson;
  String? openedSeriesPerson;

  @override
  KromaAppState build() => KromaAppState(isLoadingData: false);

  @override
  Future<void> playVod(
    VodItem item, {
    bool isSoftwareFallback = false,
    bool startFromBeginning = false,
    List<VodItem>? seriesEpisodes,
    Map<String, String>? extraHeaders,
  }) async {
    played.add(item);
  }

  @override
  Future<void> openMovieExplorer({
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String searchQuery = '',
    VodSortMode? sortMode,
  }) async {
    openedMoviePerson = person;
  }

  @override
  Future<void> openSeriesExplorer({
    String? platform,
    String? genre,
    String? decadeId,
    String? person,
    bool onlyFavorites = false,
    String searchQuery = '',
    VodSortMode? sortMode,
  }) async {
    openedSeriesPerson = person;
  }

  @override
  Future<VodItem> enrichMovieIfNeeded(
    VodItem item, {
    bool fetchDetailPlot = false,
  }) async =>
      item;

  @override
  Future<SeriesSummary> enrichSeriesIfNeeded(
    SeriesSummary series, {
    bool fetchCastIfMissing = false,
  }) async =>
      series;
}

Future<void> _setSurface(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('VodDetailLogic', () {
    test('movie and series CTAs reflect resume and next-episode progress', () {
      expect(VodDetailLogic.moviePrimaryCta(_movie()), 'Reproducir');
      expect(
        VodDetailLogic.moviePrimaryCta(_movie(resumeSec: 400, durationSec: 7200)),
        'Continuar',
      );

      final fresh = [_episode(id: 1), _episode(id: 2, episode: 2)];
      expect(
        VodDetailLogic.seriesPrimaryCta(
          VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(fresh),
          hasWatchProgress: false,
        ),
        'Reproducir',
      );

      final next = [
        _episode(id: 1, watched: true),
        _episode(id: 2, episode: 2),
      ];
      expect(
        VodDetailLogic.seriesPrimaryCta(
          VodSeriesProgressHelper.resolveSeriesPrimaryPlayEpisode(next),
          hasWatchProgress: true,
        ),
        'Continuar T01 · E02',
      );
    });

    test('anti-spoiler hides only unwatched episode details', () {
      expect(
        VodDetailLogic.hideEpisodeSpoilers(_episode(id: 1), true),
        isTrue,
      );
      expect(
        VodDetailLogic.hideEpisodeSpoilers(
          _episode(id: 1, watched: true),
          true,
        ),
        isFalse,
      );
    });

    test('cleanEpisodeTitle strips redundant series and episode-code prefixes with safe fallbacks', () {
      expect(
        VodDetailLogic.cleanEpisodeTitle(
          _episode(id: 1).copyWith(
            seriesName: 'Ragnarok',
            title: 'Ragnarok - S01E01 - El chico nuevo',
            cleanTitle: 'Ragnarok',
          ),
        ),
        'El chico nuevo',
      );
      expect(
        VodDetailLogic.cleanEpisodeTitle(
          _episode(id: 2).copyWith(
            seriesName: 'Ragnarok',
            title: 'S01E02 - 541 metros',
            cleanTitle: 'Ragnarok',
          ),
        ),
        '541 metros',
      );
      expect(
        VodDetailLogic.cleanEpisodeTitle(
          _episode(id: 3).copyWith(
            seriesName: 'Ragnarok',
            title: '1x03 · Jutulheim',
            cleanTitle: 'Ragnarok',
          ),
        ),
        'Jutulheim',
      );
      // Only series + code with no episode title -> falls back cleanly to Episodio N
      expect(
        VodDetailLogic.cleanEpisodeTitle(_episode(id: 4, episode: 4)),
        'Episodio 4',
      );
      // Duration helper omits zero / missing values
      expect(
        VodDetailLogic.episodeDurationLabel(_episode(id: 1)),
        '47 min',
      );
      expect(
        VodDetailLogic.episodeDurationLabel(
          _episode(id: 1).copyWith(durationSec: 0, runtime: ''),
        ),
        isNull,
      );
    });
  });

  testWidgets('movie detail shows smart CTA, expandable synopsis and resume actions',
      (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final movie = _movie(resumeSec: 900, durationSec: 7200);
    late _DetailController ctrl;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(
            _DetailRepo(movies: [movie, _movie(id: 11)]),
          ),
          kromaControllerProvider.overrideWith(() {
            ctrl = _DetailController();
            return ctrl;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: MovieDetailDialog(movie: movie)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Continuar'), findsOneWidget);
    expect(find.text('Empezar de cero'), findsOneWidget);
    expect(find.text('Leer más'), findsOneWidget);
    expect(find.textContaining('Una sinopsis suficientemente larga'), findsOneWidget);

    await tester.tap(find.text('Leer más'));
    await tester.pumpAndSettle();
    expect(find.text('Mostrar menos'), findsOneWidget);

    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(ctrl.played, isNotEmpty);
    expect(ctrl.played.first.cleanTitle, 'Dune');
  });

  testWidgets('movie detail without progress uses Reproducir and can mark watched',
      (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final movie = _movie();
    final repo = _DetailRepo(movies: [movie]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: MovieDetailDialog(movie: movie)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reproducir'), findsOneWidget);
    expect(find.text('Empezar de cero'), findsNothing);
    expect(find.text('Marcar visto'), findsOneWidget);

    await tester.tap(find.text('Marcar visto'));
    await tester.pumpAndSettle();
    expect(find.text('Visto'), findsOneWidget);
  });

  testWidgets('cast rail opens the existing person filter flow', (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    late _DetailController ctrl;
    final movie = _movie();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(_DetailRepo(movies: [movie])),
          kromaControllerProvider.overrideWith(() {
            ctrl = _DetailController();
            return ctrl;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => MovieDetailDialog(movie: movie),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Timothée Chalamet'));
    await tester.tap(find.text('Timothée Chalamet'));
    await tester.pumpAndSettle();
    expect(ctrl.openedMoviePerson, 'Timothée Chalamet');
  });

  testWidgets('series detail switches seasons, toggles anti-spoiler and marks watched',
      (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final repo = _DetailRepo(
      episodes: [
        _episode(id: 1, season: 1, episode: 1),
        _episode(id: 2, season: 1, episode: 2),
        _episode(
          id: 3,
          season: 2,
          episode: 1,
          plot: 'La temporada 2 abre con un secreto peligroso.',
        ),
      ],
      seriesList: [
        _series,
        const SeriesSummary(
          playlistId: 1,
          seriesName: 'Better Call Saul',
          normalizedTitle: 'bettercallsaul',
          groupName: 'Series',
          seasonCount: 1,
          episodeCount: 1,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: SeriesDetailDialog(series: _series)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reproducir'), findsOneWidget);
    expect(find.text('Temporada 1'), findsOneWidget);
    expect(find.text('Temporada 2'), findsOneWidget);
    expect(find.text('T01 · E01'), findsOneWidget);
    expect(find.text('Episodio 1'), findsOneWidget);

    await tester.tap(find.text('Temporada 2'));
    await tester.pumpAndSettle();
    expect(find.text('T02 · E01'), findsOneWidget);
    expect(find.text('T01 · E01'), findsNothing);

    await tester.tap(find.text('Anti-spoiler off'));
    await tester.pumpAndSettle();
    expect(find.text('Anti-spoiler'), findsOneWidget);
    expect(find.text('Sinopsis oculta'), findsWidgets);

    await tester.tap(find.text('Marcar temporada'));
    await tester.pumpAndSettle();
    expect(find.text('Visto'), findsWidgets);
    expect(
      repo.episodes.where((e) => e.seasonNumber == 2).every((e) => e.isWatched),
      isTrue,
    );
  });

  testWidgets('series episode can be marked watched from the card menu',
      (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final repo = _DetailRepo(
      episodes: [
        _episode(id: 1, episode: 1),
        _episode(id: 2, episode: 2),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: SeriesDetailDialog(series: _series)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.text('T01 · E01'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marcar como visto'));
    await tester.pumpAndSettle();

    expect(repo.episodes.first.isWatched, isTrue);
    expect(find.text('Continuar T01 · E02'), findsOneWidget);
  });

  testWidgets(
    'SeriesDetailDialog shares a single vertical CustomScrollView so episodes scroll off cleanly above Cast and Similar without overlapping',
    (tester) async {
      await _setSurface(tester, const Size(1280, 720));
      final similarSeries = const SeriesSummary(
        playlistId: 1,
        seriesName: 'Better Call Saul',
        normalizedTitle: 'better call saul',
        groupName: 'Drama',
        genres: 'Drama',
        rating: 8.9,
        seasonCount: 6,
        episodeCount: 63,
        metadataFetched: true,
      );
      final repo = _DetailRepo(
        episodes: [
          _episode(id: 1, episode: 1),
          _episode(id: 2, episode: 2),
        ],
        seriesList: [_series, similarSeries],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            iptvRepositoryProvider.overrideWithValue(repo),
            kromaControllerProvider.overrideWith(_DetailController.new),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: SeriesDetailDialog(series: _series)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scrollFinder = find.byKey(const ValueKey('series_detail_scroll'));
      expect(scrollFinder, findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SeriesDetailDialog),
          matching: find.byType(CustomScrollView),
        ),
        findsOneWidget,
      );

      final episodesFinder = find.byKey(const ValueKey('series_episodes_list'));
      expect(episodesFinder, findsOneWidget);
      final initialEpisodesTop = tester.getTopLeft(episodesFinder).dy;

      // Scroll down to Cast and Similar series
      await tester.scrollUntilVisible(
        find.text('Series similares'),
        220,
        scrollable: find
            .descendant(
              of: scrollFinder,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('vod_cast_rail')), findsOneWidget);
      expect(find.text('Series similares'), findsOneWidget);

      final castRect = tester.getRect(find.byKey(const ValueKey('vod_cast_rail')));
      final similarRect =
          tester.getRect(find.byKey(const ValueKey('vod_similar_rail')));
      expect(castRect.bottom, lessThanOrEqualTo(similarRect.top + 1.0));

      // Episodes rail either scrolled completely off-screen or sits strictly above Cast
      final remainingEpisodes = episodesFinder.evaluate();
      if (remainingEpisodes.isNotEmpty) {
        final episodesRect = tester.getRect(episodesFinder);
        expect(episodesRect.top, lessThan(initialEpisodesTop));
        expect(episodesRect.bottom, lessThanOrEqualTo(castRect.top + 1.0));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Escape and Back dismiss the TV movie detail view', (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final movie = _movie();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(_DetailRepo(movies: [movie])),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => MovieDetailDialog(movie: movie),
                  );
                },
                child: const Text('Abrir ficha'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Abrir ficha'));
    await tester.pumpAndSettle();
    expect(find.byType(MovieDetailDialog), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(MovieDetailDialog), findsNothing);

    await tester.tap(find.text('Abrir ficha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(MovieDetailDialog), findsNothing);
  });

  testWidgets('mobile movie and series detail pages render cinematic actions',
      (tester) async {
    await _setSurface(tester, const Size(412, 915));
    final movie = _movie(resumeSec: 600, durationSec: 7200);
    final repo = _DetailRepo(
      movies: [movie],
      episodes: [
        _episode(id: 1, episode: 1, resumeSec: 120),
        _episode(id: 2, episode: 2),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: MobileMovieDetailSheet(
            movie: movie,
            onPlay: (_, {bool resume = true}) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Continuar'), findsOneWidget);
    expect(find.text('Empezar de cero'), findsOneWidget);
    expect(find.text('Dune'), findsWidgets);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(repo),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: MobileSeriesDetailSheet(
            series: _series,
            onPlayEpisode: (_, _) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Continuar T01 · E01'), findsOneWidget);
    expect(find.text('Temporada 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile_series_episodes_list')), findsOneWidget);
  });

  testWidgets('expanding a long movie synopsis at 1280x720 does not clip or overflow',
      (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final movie = _movie(
      plot:
          'Paul Atreides llega a Arrakis con su familia y descubre una conspiración que amenaza el futuro de su casa. '
          'La sinopsis continúa con suficientes detalles sobre el desierto, las especias, los Fremen y el destino del protagonista '
          'como para superar el recorte inicial y obligar a expandir el texto completo dentro de la ficha cinematográfica. '
          'Además se añaden más frases para que el bloque expandido ocupe varias líneas y pueda comprobarse que no queda cortado '
          'por el contenedor de altura fija del hero ni provoca un overflow de layout en una pantalla 1280 por 720.',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(_DetailRepo(movies: [movie])),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: MovieDetailDialog(movie: movie)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Leer más'));
    await tester.tap(find.text('Leer más'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Mostrar menos'), findsOneWidget);
    expect(find.text('Mostrar menos').hitTestable(), findsOneWidget);
    final synopsis = tester.getRect(find.textContaining('Paul Atreides llega'));
    expect(synopsis.top, greaterThanOrEqualTo(0));
    expect(synopsis.bottom, lessThanOrEqualTo(720));
  });

  testWidgets('moving focus back to the movie hero brings the CTA into view',
      (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final movie = _movie();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iptvRepositoryProvider.overrideWithValue(_DetailRepo(movies: [movie])),
          kromaControllerProvider.overrideWith(_DetailController.new),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: MovieDetailDialog(movie: movie)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Timothée Chalamet'));
    await tester.pumpAndSettle();
    final castFocus = Focus.of(tester.element(find.text('Timothée Chalamet')));
    castFocus.requestFocus();
    await tester.pumpAndSettle();

    final playFocus = Focus.of(tester.element(find.text('Reproducir')));
    playFocus.requestFocus();
    await tester.pumpAndSettle();

    expect(find.text('Reproducir').hitTestable(), findsOneWidget);
    final playRect = tester.getRect(find.text('Reproducir'));
    expect(playRect.top, greaterThanOrEqualTo(0));
    expect(playRect.bottom, lessThanOrEqualTo(720));
  });

  testWidgets('cast rail renders resolved photos and falls back to initials',
      (tester) async {
    await _setSurface(tester, const Size(1280, 720));
    final resolver = _FakePhotoResolver({
      'Zendaya': 'https://images.test/zendaya.jpg',
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: VodCastRail(
            directors: const ['Denis Villeneuve'],
            cast: const ['Zendaya', 'Timothée Chalamet'],
            palette: VodDetailPalette.tv,
            photoResolver: resolver,
            onSelectPerson: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.byType(VodPersonAvatar), findsNWidgets(3));
    expect(find.text('DV'), findsOneWidget);
    expect(find.text('TC'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CachedNetworkImage &&
            widget.imageUrl == 'https://images.test/zendaya.jpg',
      ),
      findsOneWidget,
    );
  });

  testWidgets('mobile cast rail keeps initials when no photo is available',
      (tester) async {
    await _setSurface(tester, const Size(412, 915));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: VodCastRail(
            directors: const [],
            cast: const ['Bryan Cranston'],
            palette: VodDetailPalette.mobile,
            photoResolver: _FakePhotoResolver(const {}),
            onSelectPerson: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('BC'), findsOneWidget);
    expect(find.byType(CachedNetworkImage), findsNothing);
    // Anti-slop: generic "Reparto" label must NOT appear when character is unknown.
    expect(find.text('Reparto'), findsNothing);
  });

  testWidgets(
    'VodEpisodeCard (Opción 1) renders compact editorial card without VodDetailArtwork, shows clean title, duration, Visto, antiSpoiler and D-pad focus',
    (tester) async {
      await _setSurface(tester, const Size(1280, 720));
      var played = 0;
      final watchedEp = _episode(
        id: 101,
        season: 1,
        episode: 1,
        watched: true,
        plot: 'Un adolescente descubre sus poderes.',
      ).copyWith(
        seriesName: 'Ragnarok',
        title: 'Ragnarok - S01E01 - El chico nuevo',
        cleanTitle: 'Ragnarok',
        durationSec: 2880,
      );
      final activeEp = _episode(
        id: 102,
        season: 1,
        episode: 2,
        resumeSec: 600,
        plot: 'Magne busca respuestas tras una pérdida.',
      ).copyWith(
        seriesName: 'Ragnarok',
        title: 'S01E02 - 541 metros',
        cleanTitle: 'Ragnarok',
        durationSec: 2700,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SizedBox(
              height: 152,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(8),
                children: [
                  VodEpisodeCard(
                    key: const Key('ep_card_1'),
                    episode: watchedEp,
                    palette: VodDetailPalette.tv,
                    antiSpoiler: true,
                    onPlay: () => played++,
                    onToggleWatched: () {},
                  ),
                  const SizedBox(width: 10),
                  VodEpisodeCard(
                    key: const Key('ep_card_2'),
                    episode: activeEp,
                    palette: VodDetailPalette.tv,
                    antiSpoiler: true,
                    onPlay: () => played++,
                    onToggleWatched: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero repeated banner artwork inside compact episode cards.
      expect(find.byType(VodDetailArtwork), findsNothing);
      expect(find.text('El chico nuevo'), findsOneWidget);
      expect(find.text('541 metros'), findsOneWidget);
      expect(find.text('48 min'), findsOneWidget);
      expect(find.text('45 min'), findsOneWidget);
      expect(find.text('Visto'), findsOneWidget);
      // Anti-spoiler hides unwatched synopsis but keeps watched synopsis visible.
      expect(find.text('Un adolescente descubre sus poderes.'), findsOneWidget);
      expect(find.text('Sinopsis oculta'), findsOneWidget);

      // D-pad focus + Enter triggers onPlay.
      final ep2Focus = Focus.of(tester.element(find.text('541 metros')));
      ep2Focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(played, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'VodCastRail (Opción A) renders clean circles without grey enclosing box, 2-line names, Dirección label, resolved character and omits generic Reparto',
    (tester) async {
      await _setSurface(tester, const Size(1280, 720));
      final resolver = _FakePhotoResolver(
        const {'Zendaya': 'https://images.test/zendaya.jpg'},
        charactersByWork: const {
          'tt1160419': {'zendaya': 'Chani'},
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: VodCastRail(
              directors: const ['Denis Villeneuve'],
              cast: const ['Zendaya', 'David Alexander Sjøholt'],
              palette: VodDetailPalette.tv,
              photoResolver: resolver,
              mediaKey: 'tt1160419',
              imdbId: 'tt1160419',
              onSelectPerson: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(find.text('Dirección'), findsOneWidget);
      expect(find.text('Chani'), findsOneWidget);
      // Unknown character omits generic "Reparto".
      expect(find.text('Reparto'), findsNothing);
      // Names allow up to 2 lines without single-line clipping.
      final longNameText = tester.widget<Text>(
        find.text('David Alexander Sjøholt'),
      );
      expect(longNameText.maxLines, 2);
      // Option A has no enclosing rounded box card around each person; only circular avatars.
      final roundedCardBoxes = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byKey(const ValueKey('vod_cast_rail')),
              matching: find.byType(Container),
            ),
          )
          .where((c) {
            final dec = c.decoration;
            return dec is BoxDecoration && dec.borderRadius != null;
          });
      expect(roundedCardBoxes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'VodPersonAvatar configures HD memCacheWidth without square height/disk clamp and uses FilterQuality.medium',
    (tester) async {
      await _setSurface(tester, const Size(1280, 720));
      final resolver = _FakePhotoResolver({
        'Bryan Cranston': 'https://static.tvmaze.com/bryan-original.jpg',
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: VodPersonAvatar(
              name: 'Bryan Cranston',
              palette: VodDetailPalette.tv,
              resolver: resolver,
              radius: 34,
            ),
          ),
        ),
      );
      await tester.pump();

      final img = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(img.imageUrl, 'https://static.tvmaze.com/bryan-original.jpg');
      expect(img.memCacheWidth, inInclusiveRange(220, 360));
      expect(img.memCacheHeight, isNull);
      expect(img.maxWidthDiskCache, isNull);
      expect(img.maxHeightDiskCache, isNull);
      expect(img.filterQuality, FilterQuality.medium);
    },
  );
}

class _FakePhotoResolver extends PersonPhotoResolver {
  final Map<String, String> photos;
  final Map<String, Map<String, String>> charactersByWork;

  _FakePhotoResolver(
    this.photos, {
    this.charactersByWork = const {},
  }) : super(httpClient: MockClient((_) async => http.Response('[]', 200)));

  @override
  Future<String?> resolve(String name) async => photos[name];

  @override
  String? cachedUrl(String name) => photos[name];

  @override
  String? cachedCharacter(String mediaKey, String personName) =>
      charactersByWork[PersonPhotoResolver.cacheKey(mediaKey)]
          ?[PersonPhotoResolver.cacheKey(personName)];

  @override
  Future<Map<String, String>> resolveWorkCharacters({
    required String mediaKey,
    String? imdbId,
    String? seriesTitle,
  }) async =>
      charactersByWork[PersonPhotoResolver.cacheKey(mediaKey)] ?? const {};
}
