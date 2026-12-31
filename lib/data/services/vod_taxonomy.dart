import 'dart:math' as math;

import '../../core/utils/channel_name_normalizer.dart';
import '../models/vod_item.dart';

/// Minimal popularity signal contract consumed by [VodTaxonomy.selectLatestQuality].
/// Implemented by `PopularReleaseEntry` so callers can pass entries directly.
class LatestPopularitySignal {
  final int rank;
  final double? imdbScore;
  final int imdbVotes;
  final bool isNiche;

  const LatestPopularitySignal({
    required this.rank,
    this.imdbScore,
    this.imdbVotes = 0,
    this.isNiche = false,
  });
}

/// Unified taxonomy & Bayesian multi-source acclaim scoring for Movies and Series.
/// Extracts clean Platforms, unified Genres, Decades, fixes UTF-8 mojibake from IPTV servers,
/// and prevents obscure 1-vote 10/10 titles from outranking acclaimed classics.
class VodTaxonomy {
  static const List<String> majorPlatforms = [
    'Netflix',
    'Prime Video',
    'Disney+',
    'HBO Max',
    'Apple TV+',
    'Hulu',
  ];

  static const List<String> majorGenres = [
    'Acción',
    'Comedia',
    'Drama',
    'Ciencia Ficción',
    'Thriller',
    'Terror',
    'Animación',
    'Documentales',
    'Romance',
    'Infantil',
  ];

  static const List<(String id, String label, int minYear, int maxYear)> decades = [
    ('20s', '2020s', 2020, 2029),
    ('10s', '2010s', 2010, 2019),
    ('00s', '2000s', 2000, 2009),
    ('90s', '1990s', 1990, 1999),
    ('80s', '1980s', 1980, 1989),
    ('classic', '< 80s', 1900, 1979),
  ];

  // Quality & recency thresholds for the "Últimas novedades" shelf.
  static const double latestMovieMinRating = 6.5;
  static const double latestSeriesMinRating = 7.0;
  static const double latestSeriesFallbackMinRating = 6.5;
  static const int latestPrimaryLookbackYears = 2;

  static final RegExp _imdbIdValidRe = RegExp(r'^tt\d+$', caseSensitive: false);
  static final RegExp _movieVariantNoiseRe = RegExp(
    r'(?:^|[\s\[\(\|\-–—_:/·•])(?:'
    r'4k|uhd|2160p?|fhd|1080[pi]?|full\s*hd|hd|720p?|sd|480p?|'
    r'hdr10\+?|hdr|dolby\s*vision|dv|hevc|h\.?265|x265|h\.?264|x264|av1|'
    r'remux|bluray|blu[\s\-]?ray|bdrip|brrip|web[\s\-]?dl|webrip|dvdrip|'
    r'cam|hdcam|ts|hdts|telesync|tc|screener|scr|r5|'
    r'dual|multi|castellano|cast|esp|es|latino|lat|vose|sub|subtitulada|vo|ing|eng|fr|it|de|'
    r'3d|imax|extended|extendida|unrated|directors?\s*cut|atmos|dts'
    r')(?=$|[\s\]\)\|\-–—_:/·•])',
    caseSensitive: false,
  );
  static final RegExp _movieYearTokenRe = RegExp(
    r'[\(\[\s]*(?:19|20)\d{2}[\)\]\s]*$',
  );
  static final RegExp _tier4kRe = RegExp(
    r'(?<![a-z0-9])(4k|uhd|2160p?|remux)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _tierHdrRe = RegExp(
    r'(?<![a-z0-9])(hdr|hdr10|dolby\s*vision|dv)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _tierFhdRe = RegExp(
    r'(?<![a-z0-9])(fhd|1080[pi]?|full\s*hd|bluray|blu[\s\-]?ray|bdrip|brrip)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _tierHevcRe = RegExp(
    r'(?<![a-z0-9])(hevc|h\.?265|x265)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _tierHdRe = RegExp(
    r'(?<![a-z0-9])(hd|720p?|web[\s\-]?dl|webrip)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _tierSdRe = RegExp(
    r'(?<![a-z0-9])(sd|480p?|dvdrip)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _tierCamRe = RegExp(
    r'(?<![a-z0-9])(cam|hdcam|ts|hdts|telesync|tc|screener|scr)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _langCastRe = RegExp(
    r'(?<![a-z0-9])(dual|castellano|cast|esp|es)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _langVoseRe = RegExp(
    r'(?<![a-z0-9])(vose|sub|subtitulada)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _langLatRe = RegExp(
    r'(?<![a-z0-9])(latino|lat)(?![a-z0-9])',
    caseSensitive: false,
  );

  /// Canonical deduplication key for a movie that collapses duplicate Xtream
  /// quality/language copies (e.g. `4K`, `FHD`, `VOSE`, `ES | ...`) into one
  /// logical film entry.
  static String canonicalMovieDedupeKey(VodItem item) {
    final imdb = item.imdbId?.trim().toLowerCase() ?? '';
    if (imdb.isNotEmpty && _imdbIdValidRe.hasMatch(imdb)) {
      return 'imdb:$imdb';
    }
    var base = item.cleanTitle.isNotEmpty ? item.cleanTitle : item.title;
    base = base
        .replaceAll(_movieVariantNoiseRe, ' ')
        .replaceAll(_movieYearTokenRe, ' ')
        .trim();
    final norm = ChannelNameNormalizer.normalize(base);
    if (norm.isNotEmpty) {
      return 'title:$norm|${item.year ?? ""}';
    }
    if (item.normalizedTitle.isNotEmpty) {
      return 'norm:${item.normalizedTitle}|${item.year ?? ""}';
    }
    return 'id:${item.id ?? item.streamUrl}';
  }

  /// Scores an Xtream movie variant by stream quality so deduplication always
  /// picks the best available copy (`4K/UHD > FHD/1080p > HD/720p > SD > CAM`).
  static int movieQualityPriority(VodItem item) {
    final text = '${item.title} ${item.groupName}';
    var score = 0;

    if (_tierCamRe.hasMatch(text)) {
      score -= 320;
    } else if (_tier4kRe.hasMatch(text)) {
      score += 420;
    } else if (_tierFhdRe.hasMatch(text)) {
      score += 310;
    } else if (_tierSdRe.hasMatch(text)) {
      score += 110;
    } else if (_tierHdRe.hasMatch(text)) {
      score += 210;
    } else {
      // Untagged Xtream entries are usually standard 1080p/720p releases.
      score += 230;
    }

    if (_tierHdrRe.hasMatch(text)) score += 30;
    if (_tierHevcRe.hasMatch(text)) score += 25;

    if (_langCastRe.hasMatch(text)) {
      score += 20;
    } else if (_langVoseRe.hasMatch(text)) {
      score -= 25;
    } else if (_langLatRe.hasMatch(text)) {
      score -= 15;
    }

    if (item.streamUrl.toLowerCase().endsWith('.mkv')) score += 10;

    if (item.watchProgress > 0 || item.isFavorite) score += 12;
    if (item.posterUrl != null && item.posterUrl!.startsWith('http')) {
      score += 6;
    }
    if (item.backdropUrl != null && item.backdropUrl!.startsWith('http')) {
      score += 6;
    }
    if (item.rating != null && item.rating! > 0) score += 4;
    return score;
  }

  /// Deduplicates [items] by [canonicalMovieDedupeKey], keeping the highest
  /// quality variant for each movie while preserving the first-seen ordering
  /// of logical movies.
  static List<VodItem> dedupeMoviesBestQuality(List<VodItem> items) {
    if (items.length <= 1) return items;
    final bestByKey = <String, ({int index, int quality, VodItem item})>{};
    final order = <String>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final key = canonicalMovieDedupeKey(item);
      final quality = movieQualityPriority(item);
      final existing = bestByKey[key];
      if (existing == null) {
        order.add(key);
        bestByKey[key] = (index: i, quality: quality, item: item);
      } else {
        final replace = quality > existing.quality ||
            (quality == existing.quality &&
                item.rankScore > existing.item.rankScore);
        if (replace) {
          // Preserve rich metadata/resume/favorite if the lower-quality copy had it.
          final merged = item.copyWith(
            imdbId: (item.imdbId != null && item.imdbId!.isNotEmpty)
                ? item.imdbId
                : existing.item.imdbId,
            posterUrl: (item.posterUrl != null && item.posterUrl!.isNotEmpty)
                ? item.posterUrl
                : existing.item.posterUrl,
            backdropUrl:
                (item.backdropUrl != null && item.backdropUrl!.isNotEmpty)
                    ? item.backdropUrl
                    : existing.item.backdropUrl,
            rating: item.rating ?? existing.item.rating,
            imdbRating: item.imdbRating ?? existing.item.imdbRating,
            tmdbRating: item.tmdbRating ?? existing.item.tmdbRating,
            plot: (item.plot != null && item.plot!.isNotEmpty)
                ? item.plot
                : existing.item.plot,
          );
          bestByKey[key] = (index: existing.index, quality: quality, item: merged);
        }
      }
    }

    return [for (final key in order) bestByKey[key]!.item];
  }
  static const int latestFallbackLookbackYears = 4;
  static const int latestMinDesiredCount = 6;
  static const int latestMaxAnimationCount = 2;
  static const int latestMaxDocumentaryCount = 2;
  static const int latestMaxTotalNicheCount = 4;
  static const int latestNichePhenomenonMinVotes = 35000;

  /// Short or generic classic titles that collide with unrelated recent titles
  /// (e.g. documentary "León" 2026 vs "Léon" 1994). Suppressed in
  /// [_iconicAcclaimScores] when `year >= 2024`.
  static const Set<String> _ambiguousShortClassicKeys = {
    'leon',
    'her',
    'up',
    'coco',
    'flow',
    'from',
    'dark',
    'lost',
    'heat',
    'roma',
    'rome',
    'caza',
    'barry',
    'house',
    'alien',
    'drive',
    'fargo',
    'silo',
    'rush',
    'matrix',
    'origen',
  };

  static final RegExp _excludedLangPrefixRegex = RegExp(
    r'^(?:en|eng|fr|fre|de|ger|it|ita|pt|por|tr|tur|ru|rus|ar|ara|pl|pol|nl|lat|latino)\s*[-:|/]\s*',
    caseSensitive: false,
  );
  static final RegExp _excludedBracketLangRegex = RegExp(
    r'[\[\(]\s*(?:en|eng|fr|fre|de|ger|it|ita|pt|por|tr|tur|lat|latino|vose|sub|sub\s*esp)\s*[\]\)]',
    caseSensitive: false,
  );
  static final RegExp _excludedLangTokenRegex = RegExp(
    r'\b(?:vose|latino|lat|audio\s+latino|espanol\s+latino|subtitulad[oa]s?|sub\s*esp|only\s*sub)\b',
  );
  static final RegExp _excludedGroupForeignLangRegex = RegExp(
    r'\b(?:english|french|german|italian|portuguese|turkish)\b',
  );
  static final RegExp _excludedTrailingShortLangRegex = RegExp(
    r'(?:^|\s|\||-)(?:EN|ENG|FR|DE|IT|PT|TR)(?:\s*$|\s*\||\s*-)',
  );
  static final RegExp _excludedNoiseShowRegex = RegExp(
    r'\b(?:podcasts?|compilados?|compilacion(?:es)?|compilations?|behind\s+the\s+scenes|making\s+of|after\s*show|recaps?|bloopers?)\b',
  );
  static final RegExp _excludedGenreRegex = RegExp(
    r'\b(?:infantil|infantiles|kids|children|preescolar|preschool|reality|reality-tv|rly|talk[\s-]?show|game[\s-]?show)\b',
  );
  static final RegExp _nicheAnimationGroupOrGenreRegex = RegExp(
    r'\b(?:animacion|animation|anime|animes|ani)\b',
  );
  static final RegExp _nicheAnimationTitleRegex = RegExp(
    r'\b(?:anime|animes)\b',
  );
  static final RegExp _nicheDocumentaryGroupOrGenreRegex = RegExp(
    r'\b(?:documental|documentales|documentary|docuserie|docuseries|doc)\b',
  );
  static final RegExp _nicheDocumentaryTitleRegex = RegExp(
    r'\b(?:documental|documentales|documentary|docuserie|docuseries)\b',
  );
  static final RegExp _nicheRegionalRegex = RegExp(
    r'\b(?:k-?drama|k-?dramas|doramas?|corea|corean[oa]s?|korean|asiatic[oa]s?|asian|turc[oa]s?|turkish|telenovelas?|c-?drama|j-?drama|bollywood|hindi)\b',
  );

  /// Returns true when a title belongs to foreign-language/VOSE/Latin-American
  /// dub tracks, podcasts/compilations/extras, or Kids/Reality/Talk/Game shows
  /// that should never appear in the mainstream "Últimas novedades" shelf.
  static bool isExcludedFromLatestReleases({
    required String title,
    String? groupName,
    String? canonicalGenre,
    String? genres,
  }) {
    final cleanTitle = repairMojibake(title).trim();
    final cleanGroup = repairMojibake(groupName ?? '').trim();
    final cleanCanonical = repairMojibake(canonicalGenre ?? '').trim();
    final cleanGenres = repairMojibake(genres ?? '').trim();

    if (_excludedLangPrefixRegex.hasMatch(cleanTitle) ||
        _excludedLangPrefixRegex.hasMatch(cleanGroup) ||
        _excludedBracketLangRegex.hasMatch(cleanTitle) ||
        _excludedBracketLangRegex.hasMatch(cleanGroup) ||
        _excludedTrailingShortLangRegex.hasMatch(cleanTitle) ||
        _excludedTrailingShortLangRegex.hasMatch(cleanGroup)) {
      return true;
    }

    final foldedTitle = foldDiacritics(cleanTitle);
    final foldedGroup = foldDiacritics(cleanGroup);
    final foldedGenres = foldDiacritics('$cleanCanonical $cleanGenres');

    if (_excludedLangTokenRegex.hasMatch(foldedTitle) ||
        _excludedLangTokenRegex.hasMatch(foldedGroup) ||
        _excludedGroupForeignLangRegex.hasMatch(foldedGroup)) {
      return true;
    }

    if (_excludedNoiseShowRegex.hasMatch(foldedTitle) ||
        _excludedNoiseShowRegex.hasMatch(foldedGroup) ||
        _excludedNoiseShowRegex.hasMatch(foldedGenres)) {
      return true;
    }

    if (cleanCanonical == 'Infantil' ||
        _excludedGenreRegex.hasMatch(foldedGenres) ||
        _excludedGenreRegex.hasMatch(foldedGroup)) {
      return true;
    }

    return false;
  }

  /// Classifies a release into its niche diversity bucket (`animation`,
  /// `documentary`, `regional_niche`) or `null` for mainstream fiction.
  static String? _classifyNicheKind({
    required String title,
    String? groupName,
    String? canonicalGenre,
    String? genres,
  }) {
    final cleanCanonical = repairMojibake(canonicalGenre ?? '').trim();
    final foldedTitle = foldDiacritics(title);
    final foldedGroup = foldDiacritics(groupName ?? '');
    final foldedGenres = foldDiacritics(genres ?? '');
    final groupAndGenres = '$foldedGroup $foldedGenres';

    if (cleanCanonical == 'Animación' ||
        _nicheAnimationGroupOrGenreRegex.hasMatch(groupAndGenres) ||
        _nicheAnimationTitleRegex.hasMatch(foldedTitle)) {
      return 'animation';
    }
    if (cleanCanonical == 'Documentales' ||
        _nicheDocumentaryGroupOrGenreRegex.hasMatch(groupAndGenres) ||
        _nicheDocumentaryTitleRegex.hasMatch(foldedTitle)) {
      return 'documentary';
    }
    if (_nicheRegionalRegex.hasMatch(groupAndGenres) ||
        _nicheRegionalRegex.hasMatch(foldedTitle)) {
      return 'regional_niche';
    }
    return null;
  }

  /// Returns true for niche categories (Animation/Anime, Documentaries,
  /// K-Dramas/Doramas/Asian/Turkish/Telenovelas) subject to diversity quotas
  /// in "Últimas novedades".
  static bool isNicheLatestRelease({
    required String title,
    String? groupName,
    String? canonicalGenre,
    String? genres,
  }) {
    return _classifyNicheKind(
          title: title,
          groupName: groupName,
          canonicalGenre: canonicalGenre,
          genres: genres,
        ) !=
        null;
  }

  /// Returns the first positive finite rating across composite, IMDb, and TMDB.
  static double? effectiveQualityRating(
    double? rating, [
    double? imdbRating,
    double? tmdbRating,
  ]) {
    if (rating != null && rating.isFinite && rating > 0) return rating;
    if (imdbRating != null && imdbRating.isFinite && imdbRating > 0) {
      return imdbRating;
    }
    if (tmdbRating != null && tmdbRating.isFinite && tmdbRating > 0) {
      return tmdbRating;
    }
    return null;
  }

  /// Selects the most recent quality releases from [pool], excluding unrated
  /// titles, invalid future years (`> referenceYear + 1`), and excluded
  /// foreign/podcast/kids/reality noise.
  ///
  /// Prioritizes real-world popular mainstream releases ([popularityMatchOf]),
  /// defends against unverified inflated Xtream ratings (`>= 8.9` with 0 votes),
  /// breaks ties deterministically per calendar day (never alphabetically),
  /// and enforces niche diversity quotas (max 2 Animation/Anime, max 2
  /// Documentaries, max 4 niche total, relaxed only if needed to reach
  /// [minDesiredCount]).
  static List<T> selectLatestQuality<T>(
    List<T> pool, {
    required int referenceYear,
    required String Function(T item) keyOf,
    required int? Function(T item) yearOf,
    required double? Function(T item) ratingOf,
    required double Function(T item) rankScoreOf,
    String Function(T item)? titleOf,
    String? Function(T item)? groupOf,
    String? Function(T item)? genreOf,
    String? Function(T item)? genresTextOf,
    double? Function(T item)? imdbRatingOf,
    int Function(T item)? voteCountOf,
    LatestPopularitySignal? Function(T item)? popularityMatchOf,
    DateTime? dateSeed,
    double minRating = latestMovieMinRating,
    double? fallbackMinRating,
    int primaryLookbackYears = latestPrimaryLookbackYears,
    int fallbackLookbackYears = latestFallbackLookbackYears,
    int minDesiredCount = latestMinDesiredCount,
    int count = 25,
  }) {
    if (pool.isEmpty || count <= 0) return const [];
    final maxValidYear = referenceYear + 1;
    final dayKey = dailyDateKey(dateSeed ?? DateTime.now());

    final valid = <({
      T item,
      int year,
      double rating,
      double rank,
      double effectiveRank,
      String key,
      int tier,
      double popScore,
      int popRank,
      bool isNiche,
      String? nicheBucket,
      double dailyTie,
    })>[];

    for (final item in pool) {
      final year = yearOf(item);
      if (year == null || year <= 0 || year > maxValidYear) continue;

      final title = titleOf?.call(item) ?? '';
      final group = groupOf?.call(item);
      final genre = genreOf?.call(item);
      final genresText = genresTextOf?.call(item);

      if (title.isNotEmpty ||
          group != null ||
          genre != null ||
          genresText != null) {
        if (isExcludedFromLatestReleases(
          title: title,
          groupName: group,
          canonicalGenre: genre,
          genres: genresText,
        )) {
          continue;
        }
      }

      final pop = popularityMatchOf?.call(item);
      final popRating =
          (pop != null &&
                  pop.imdbScore != null &&
                  pop.imdbScore!.isFinite &&
                  pop.imdbScore! > 0)
              ? pop.imdbScore
              : null;
      final rating = popRating ?? ratingOf(item);
      if (rating == null || !rating.isFinite || rating <= 0) continue;

      final localNicheKind = _classifyNicheKind(
        title: title,
        groupName: group,
        canonicalGenre: genre,
        genres: genresText,
      );
      final isNiche = localNicheKind != null || (pop?.isNiche ?? false);
      final nicheBucket =
          localNicheKind ?? ((pop?.isNiche ?? false) ? 'other_niche' : null);

      final imdbR = imdbRatingOf?.call(item) ?? popRating;
      final votes = math.max(voteCountOf?.call(item) ?? 0, pop?.imdbVotes ?? 0);
      final hasVerifiedSignal = (imdbR != null && imdbR > 0) || votes > 0;
      final isSuspiciousInflated =
          pop == null && !hasVerifiedSignal && rating >= 8.9;

      final rawRank = rankScoreOf(item);
      final effectiveRank =
          isSuspiciousInflated ? math.min(rawRank, 6.4) : rawRank;

      final int tier;
      double popScore = 0.0;
      int popRank = 999999;
      if (pop != null) {
        final isMainstreamOrPhenomenon =
            !isNiche || pop.imdbVotes >= latestNichePhenomenonMinVotes;
        tier = isMainstreamOrPhenomenon ? 3 : 2;
        popRank = pop.rank;
        final rankComponent = ((121 - pop.rank.clamp(1, 120)) / 120.0) * 4.5;
        final votesComponent = pop.imdbVotes > 0
            ? (math.log(pop.imdbVotes + 1) / math.ln10).clamp(0.0, 6.5) * 0.45
            : 0.0;
        final recencyComponent =
            (year - (referenceYear - fallbackLookbackYears)).clamp(0, 6) * 0.45;
        final ratingComponent = rating.clamp(6.0, 9.5) * 0.30;
        final nichePenalty = isNiche ? -0.60 : 0.0;
        popScore = rankComponent +
            votesComponent +
            recencyComponent +
            ratingComponent +
            nichePenalty;
      } else if (!isNiche && !isSuspiciousInflated) {
        tier = 1;
      } else {
        tier = 0;
      }

      final key = keyOf(item).trim().toLowerCase();
      final dailyTie = _dailyHashUnit('$dayKey|latest|$key');

      valid.add((
        item: item,
        year: year,
        rating: rating,
        rank: rawRank,
        effectiveRank: effectiveRank,
        key: key,
        tier: tier,
        popScore: popScore,
        popRank: popRank,
        isNiche: isNiche,
        nicheBucket: nicheBucket,
        dailyTie: dailyTie,
      ));
    }
    if (valid.isEmpty) return const [];

    valid.sort((a, b) {
      final tCmp = b.tier.compareTo(a.tier);
      if (tCmp != 0) return tCmp;

      if (a.tier >= 2) {
        final pCmp = b.popScore.compareTo(a.popScore);
        if (pCmp != 0) return pCmp;
        final rCmp = a.popRank.compareTo(b.popRank);
        if (rCmp != 0) return rCmp;
        final yCmp = b.year.compareTo(a.year);
        if (yCmp != 0) return yCmp;
        return b.dailyTie.compareTo(a.dailyTie);
      }

      if (a.tier == 0) {
        final mainstreamCmp = (b.isNiche ? 0 : 1).compareTo(a.isNiche ? 0 : 1);
        if (mainstreamCmp != 0) return mainstreamCmp;
        final yCmp = b.year.compareTo(a.year);
        if (yCmp != 0) return yCmp;
        final rCmp = b.effectiveRank.compareTo(a.effectiveRank);
        if (rCmp != 0) return rCmp;
        return b.dailyTie.compareTo(a.dailyTie);
      }

      // Tier 1: local reliable mainstream titles.
      final yCmp = b.year.compareTo(a.year);
      if (yCmp != 0) return yCmp;
      final rCmp = b.rank.compareTo(a.rank);
      if (rCmp != 0) return rCmp;
      final ratCmp = b.rating.compareTo(a.rating);
      if (ratCmp != 0) return ratCmp;
      return b.dailyTie.compareTo(a.dailyTie);
    });

    List<T> pick({required int minYear, required double ratingFloor}) {
      final seen = <String>{};
      final out = <T>[];
      final deferredNiche = <T>[];
      var animCount = 0;
      var docCount = 0;
      var totalNiche = 0;

      for (final entry in valid) {
        if (entry.year < minYear || entry.rating < ratingFloor) continue;
        if (entry.key.isNotEmpty && !seen.add(entry.key)) continue;

        if (entry.isNiche) {
          final overAnim = entry.nicheBucket == 'animation' &&
              animCount >= latestMaxAnimationCount;
          final overDoc = entry.nicheBucket == 'documentary' &&
              docCount >= latestMaxDocumentaryCount;
          final overTotal = totalNiche >= latestMaxTotalNicheCount;
          if (overAnim || overDoc || overTotal) {
            deferredNiche.add(entry.item);
            continue;
          }
          totalNiche++;
          if (entry.nicheBucket == 'animation') animCount++;
          if (entry.nicheBucket == 'documentary') docCount++;
        }

        out.add(entry.item);
        if (out.length >= count) break;
      }

      // Relax niche quota ONLY when mainstream catalog cannot fill minDesiredCount.
      final relaxTarget = math.min(minDesiredCount, count);
      if (out.length < relaxTarget && deferredNiche.isNotEmpty) {
        for (final item in deferredNiche) {
          if (out.length >= relaxTarget) break;
          out.add(item);
        }
      }
      return out;
    }

    final primaryMinYear = referenceYear - primaryLookbackYears;
    final primary = pick(minYear: primaryMinYear, ratingFloor: minRating);
    if (primary.length >= minDesiredCount) return primary;

    final fallbackMinYear = referenceYear - fallbackLookbackYears;
    final expanded = pick(minYear: fallbackMinYear, ratingFloor: minRating);
    if (expanded.length >= minDesiredCount || fallbackMinRating == null) {
      return expanded;
    }

    final safeFloor = fallbackMinRating < latestSeriesFallbackMinRating
        ? latestSeriesFallbackMinRating
        : fallbackMinRating;
    if (safeFloor >= minRating) return expanded;

    return pick(minYear: fallbackMinYear, ratingFloor: safeFloor);
  }

  /// Repairs common double-encoded UTF-8 mojibake seen in Xtream category names (`AcciÃ³n` -> `Acción`).
  static String repairMojibake(String raw) {
    if (!raw.contains('Ã') && !raw.contains('Â')) return raw;
    return raw
        .replaceAll('Ã¡', 'á')
        .replaceAll('Ã©', 'é')
        .replaceAll('Ã­', 'í')
        .replaceAll('Ã³', 'ó')
        .replaceAll('Ãº', 'ú')
        .replaceAll('Ã±', 'ñ')
        .replaceAll('Ã¼', 'ü')
        .replaceAll('Ã', 'Á')
        .replaceAll('Ã‰', 'É')
        .replaceAll('Ã', 'Í')
        .replaceAll('Ã“', 'Ó')
        .replaceAll('Ãš', 'Ú')
        .replaceAll('Ã‘', 'Ñ')
        .replaceAll('Â', '');
  }

  static const Map<String, String> _diacriticMap = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a', 'å': 'a', 'ā': 'a',
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e', 'ē': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i', 'ī': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o', 'ø': 'o', 'ō': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u', 'ū': 'u',
    'ñ': 'n', 'ç': 'c', 'ý': 'y', 'ÿ': 'y', 'ž': 'z', 'š': 's', 'č': 'c',
    'ć': 'c', 'ł': 'l', 'ń': 'n', 'ś': 's', 'ź': 'z', 'ż': 'z',
  };

  static const Set<String> _junkPersonKeys = {
    'n/a',
    'na',
    'none',
    'null',
    'unknown',
    'desconocido',
    'varios',
    'various',
    'sin datos',
    'tba',
    'tbd',
  };

  static final RegExp _multiSpaceRegExp = RegExp(r'\s+');
  static final RegExp _parenNoteRegExp = RegExp(r'\([^)]*\)');
  static final RegExp _quoteBracketsRegExp = RegExp(r'["“”«»\[\]]');
  static final RegExp _trimEdgePunctRegExp = RegExp(r'^[-–—•·:\s]+|[-–—•·:\s]+$');
  static final RegExp _digitsOnlyRegExp = RegExp(r'^\d+$');
  static final RegExp _personKeyPunctRegExp = RegExp(r"[^\w\s'-]");
  static final RegExp _peopleDelimRegExp = RegExp(r'[,;|/\n]');

  /// Lowercases, repairs mojibake, folds Latin diacritics, and collapses whitespace.
  static String foldDiacritics(String raw) {
    if (raw.isEmpty) return '';
    final fixed = repairMojibake(raw).toLowerCase();
    var hasNonAscii = false;
    for (var i = 0; i < fixed.length; i++) {
      if (fixed.codeUnitAt(i) >= 128) {
        hasNonAscii = true;
        break;
      }
    }
    String folded;
    if (!hasNonAscii) {
      folded = fixed;
    } else {
      final sb = StringBuffer();
      for (var i = 0; i < fixed.length; i++) {
        final code = fixed.codeUnitAt(i);
        if (code < 128) {
          sb.writeCharCode(code);
        } else {
          final ch = fixed[i];
          sb.write(_diacriticMap[ch] ?? ch);
        }
      }
      folded = sb.toString();
    }
    return folded.replaceAll(_multiSpaceRegExp, ' ').trim();
  }

  static String _personKeyFromFolded(String folded) {
    return folded
        .replaceAll(_personKeyPunctRegExp, ' ')
        .replaceAll(_multiSpaceRegExp, ' ')
        .trim();
  }

  static ({String display, String key})? _cleanPersonWithKey(String raw) {
    var s = repairMojibake(raw)
        .replaceAll(_parenNoteRegExp, ' ')
        .replaceAll(_quoteBracketsRegExp, '')
        .replaceAll(_multiSpaceRegExp, ' ')
        .trim();
    s = s.replaceAll(_trimEdgePunctRegExp, '').trim();
    if (s.length < 2 || _digitsOnlyRegExp.hasMatch(s)) return null;
    final folded = foldDiacritics(s);
    if (folded.length < 2 || _junkPersonKeys.contains(folded)) return null;
    final key = _personKeyFromFolded(folded);
    if (key.isEmpty) return null;
    return (display: s, key: key);
  }

  /// Cleans a raw actor or director token (strips parenthetical role notes, quotes, junk).
  static String? cleanPersonDisplayName(String raw) {
    return _cleanPersonWithKey(raw)?.display;
  }

  /// Accent- and punctuation-insensitive canonical key for matching/merging people
  /// across Xtream, Cinemeta, and TVMaze (`Penélope Cruz` == `Penelope Cruz`).
  static String normalizePersonKey(String raw) {
    return _cleanPersonWithKey(raw)?.key ?? '';
  }

  /// Parses a delimited credits string into clean, deduplicated `(display, key)` pairs.
  static List<({String display, String key})> parsePeopleWithKeys(
    String? raw, {
    int? limit,
  }) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final fixed = repairMojibake(raw);
    final seen = <String>{};
    final out = <({String display, String key})>[];
    for (final part in fixed.split(_peopleDelimRegExp)) {
      final parsed = _cleanPersonWithKey(part);
      if (parsed == null || !seen.add(parsed.key)) continue;
      out.add(parsed);
      if (limit != null && out.length >= limit) break;
    }
    return out;
  }

  /// Parses a delimited credits string into clean, deduplicated display names.
  static List<String> parsePeopleList(String? raw, {int? limit}) {
    final pairs = parsePeopleWithKeys(raw, limit: limit);
    if (pairs.isEmpty) return const [];
    return [for (final p in pairs) p.display];
  }

  /// Returns true if any credit in [creditsField] matches [queryPerson] accent-insensitively.
  static bool matchesPerson(String? creditsField, String queryPerson) {
    if (creditsField == null || creditsField.trim().isEmpty) return false;
    final targetKey = normalizePersonKey(queryPerson);
    if (targetKey.isEmpty) return false;
    for (final parsed in parsePeopleWithKeys(creditsField)) {
      if (parsed.key == targetKey || parsed.key.contains(targetKey)) {
        return true;
      }
    }
    return false;
  }

  /// Accent-insensitive multi-token search matcher (all whitespace-separated words must match).
  static bool matchesSearchQuery(String haystack, String query) {
    final q = foldDiacritics(query);
    if (q.isEmpty) return true;
    final h = foldDiacritics(haystack);
    if (h.contains(q)) return true;
    final tokens = q.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.length <= 1) return false;
    return tokens.every(h.contains);
  }

  /// Detects original streaming platform from Xtream/M3U category names.
  static String extractPlatform(String rawGroup) {
    final up = repairMojibake(rawGroup).toUpperCase();
    if (up.contains('NETFLIX')) return 'Netflix';
    if (up.contains('AMAZON') || up.contains('PRIME')) return 'Prime Video';
    if (up.contains('DISNEY') || up.contains('MARVEL') || up.contains('PIXAR')) {
      return 'Disney+';
    }
    if (up.contains('HBO') || up.contains('MAX')) return 'HBO Max';
    if (up.contains('APPLE')) return 'Apple TV+';
    if (up.contains('HULU')) return 'Hulu';
    if (up.contains('MOVISTAR') || up.contains('M+')) return 'Movistar+';
    if (up.contains('SKYSHOWTIME') || up.contains('PARAMOUNT')) return 'SkyShowtime';
    return 'Otros';
  }

  /// Unifies heterogeneous Spanish & English category/genre names across all platforms into canonical genres.
  static String extractCanonicalGenre(String rawGroup, {String? apiGenres}) {
    final combined =
        '${repairMojibake(rawGroup)} ${repairMojibake(apiGenres ?? "")}'.toLowerCase();

    if (_hasAny(combined, ['animacion', 'animación', 'anime', 'animes'])) {
      return 'Animación';
    }
    if (_hasAny(combined, ['infantil', 'kids', 'family', 'familias', 'niños'])) {
      return 'Infantil';
    }
    if (_hasAny(combined, ['documental', 'docuserie', 'docu', 'documentary', 'geo'])) {
      return 'Documentales';
    }
    if (_hasAny(combined, ['terror', 'horror', 'paranormal', 'miedo'])) {
      return 'Terror';
    }
    if (_hasAny(combined, [
      'ciencia ficcion',
      'ciencia ficción',
      'sci-fi',
      'sci fi',
      ' | sci',
      'fantast',
      'fantást',
      'fantasy',
      'fantacy',
    ])) {
      return 'Ciencia Ficción';
    }
    if (_hasAny(combined, ['thriller', 'suspense', 'crimen', 'crime', 'mystery', 'misterio'])) {
      return 'Thriller';
    }
    if (_hasAny(combined, ['accion', 'acción', 'action', 'aventura', 'adventure', 'marvel', 'war', 'bélic', 'western'])) {
      return 'Acción';
    }
    if (_hasAny(combined, ['romant', 'románt', 'romance'])) {
      return 'Romance';
    }
    if (_hasAny(combined, ['comedia', 'comedy', 'standup', 'humor'])) {
      return 'Comedia';
    }
    if (_hasAny(combined, ['drama', 'historical', 'histór'])) {
      return 'Drama';
    }
    return 'Otros';
  }

  static bool _hasAny(String text, List<String> needles) {
    for (final n in needles) {
      if (text.contains(n)) return true;
    }
    return false;
  }

  /// Computes a weighted multi-source rating (0..10) combining IMDb, Letterboxd (0..5 -> 0..10), and TMDB.
  static double? computeCompositeRating({
    double? imdbRating,
    double? letterboxdRating5,
    double? tmdbRating,
  }) {
    final lb10 = letterboxdRating5 != null ? (letterboxdRating5 * 2.0) : null;
    double weightedSum = 0;
    double totalWeight = 0;

    if (imdbRating != null && imdbRating > 0 && imdbRating <= 10) {
      weightedSum += imdbRating * 0.42;
      totalWeight += 0.42;
    }
    if (lb10 != null && lb10 > 0 && lb10 <= 10) {
      weightedSum += lb10 * 0.42;
      totalWeight += 0.42;
    }
    if (tmdbRating != null && tmdbRating > 0 && tmdbRating <= 10) {
      weightedSum += tmdbRating * 0.16;
      totalWeight += 0.16;
    }

    if (totalWeight <= 0) return null;
    return double.parse((weightedSum / totalWeight).toStringAsFixed(1));
  }

  /// Bayesian popularity-weighted ranking score so universally acclaimed masterpieces
  /// (The Godfather, Breaking Bad, Interstellar, etc.) always outrank obscure 1-vote 10/10 entries.
  static double computeRankScore({
    required String cleanTitle,
    required String rawGroup,
    String? normalizedTitle,
    double? compositeRating,
    double? imdbRating,
    double? letterboxdRating5,
    double? tmdbRating,
    int voteCount = 0,
    int? year,
    bool hasPoster = false,
  }) {
    final norm = (normalizedTitle != null && normalizedTitle.isNotEmpty)
        ? normalizedTitle
        : ChannelNameNormalizer.normalize(cleanTitle);
    final rawAcclaim = _iconicAcclaimScores[norm];
    final canonicalAcclaim = (rawAcclaim != null &&
            year != null &&
            year >= 2024 &&
            _ambiguousShortClassicKeys.contains(norm))
        ? null
        : rawAcclaim;

    // 1. If we have real verified multi-source rating + real voteCount (e.g. Letterboxd/IMDb)
    final r = compositeRating ??
        computeCompositeRating(
          imdbRating: imdbRating,
          letterboxdRating5: letterboxdRating5,
          tmdbRating: tmdbRating,
        );

    if (r != null && voteCount > 0) {
      // IMDb-style Bayesian shrinkage toward prior C=6.4 with m=18,000 votes
      const double m = 18000.0;
      const double c = 6.4;
      final v = voteCount.toDouble();
      var bayesian = (v / (v + m)) * r + (m / (v + m)) * c;
      if (canonicalAcclaim != null) {
        bayesian = (bayesian * 0.65) + (canonicalAcclaim * 0.35);
      }
      return double.parse(bayesian.toStringAsFixed(3));
    }

    // 2. Pre-enrichment instant ranking across thousands of Xtream titles:
    // Recognized iconic masterpieces & acclaimed hits immediately surface to the top!
    if (canonicalAcclaim != null) {
      final base = r != null ? (canonicalAcclaim * 0.72 + r * 0.28) : canonicalAcclaim;
      return double.parse(base.toStringAsFixed(3));
    }

    // 3. Unverified TMDB-only score from Xtream:
    // Suspicious raw 8.9..10.0 without votes on TMDB/Xtream are frequently
    // 1-vote obscure entries -> shrink heavily so verified 7.5-8.5 hits win.
    double score = 5.5;
    if (r != null) {
      if (r >= 9.3 &&
          imdbRating == null &&
          letterboxdRating5 == null &&
          voteCount == 0) {
        score = 6.1; // Protect Top 25 from 1-vote 10/10 noise
      } else if (r >= 8.9 &&
          imdbRating == null &&
          letterboxdRating5 == null &&
          voteCount == 0) {
        score = 6.4; // Shrink inflated Xtream ~9.0 ratings with zero votes
      } else {
        // Gentle shrinkage toward 6.3 until multi-source votes verify it
        score = (r * 0.58) + (6.3 * 0.42);
      }
    }

    final upGroup = rawGroup.toUpperCase();
    if (upGroup.contains('TOP') ||
        upGroup.contains('FEATURED') ||
        upGroup.contains('IMAX') ||
        upGroup.contains('ORIGINAL')) {
      score += 0.35;
    }
    if (hasPoster) score += 0.15;
    if (year != null && year >= 2018 && year <= 2026) score += 0.12;

    return double.parse(score.toStringAsFixed(3));
  }

  /// Deterministic daily date key (`YYYYMMDD`) used to rotate Top 25 & Hero selections
  /// once per local calendar day while keeping order stable within the same day.
  static int dailyDateKey(DateTime date) =>
      date.year * 10000 + date.month * 100 + date.day;

  /// Picks a fresh, high-quality daily selection of [count] items from a broad
  /// acclaimed [pool] (e.g. top 180-500 catalog titles). Rotates cleanly every
  /// local calendar day with a 1-day cooldown against yesterday's top picks so
  /// consecutive days avoid repeating titles whenever the pool allows, while
  /// preserving genre variety across the first [heroVarietySlots] entries.
  static List<T> selectDailyTop<T>(
    List<T> pool, {
    int count = 25,
    int heroVarietySlots = 7,
    required DateTime date,
    required String salt,
    required String Function(T item) keyOf,
    required double Function(T item) scoreOf,
    String Function(T item)? genreOf,
  }) {
    if (pool.isEmpty || count <= 0) return const [];
    final dayKey = dailyDateKey(date);

    Set<String> yesterdayCooldownKeys = const {};
    if (pool.length > count) {
      final yesterday = DateTime(date.year, date.month, date.day - 1);
      final yesterdayDayKey = dailyDateKey(yesterday);
      final yesterdayTop = _rankDailyTop(
        pool,
        count: count,
        heroVarietySlots: heroVarietySlots,
        dayKey: yesterdayDayKey,
        salt: salt,
        keyOf: keyOf,
        scoreOf: scoreOf,
        genreOf: genreOf,
      );
      yesterdayCooldownKeys = yesterdayTop.map(keyOf).toSet();
    }

    return _rankDailyTop(
      pool,
      count: count,
      heroVarietySlots: heroVarietySlots,
      dayKey: dayKey,
      salt: salt,
      keyOf: keyOf,
      scoreOf: scoreOf,
      genreOf: genreOf,
      cooldownKeys: yesterdayCooldownKeys,
    );
  }

  static List<T> _rankDailyTop<T>(
    List<T> pool, {
    required int count,
    required int heroVarietySlots,
    required int dayKey,
    required String salt,
    required String Function(T item) keyOf,
    required double Function(T item) scoreOf,
    String Function(T item)? genreOf,
    Set<String> cooldownKeys = const {},
  }) {
    final scored = <(T item, double weight)>[];
    for (final item in pool) {
      final key = keyOf(item);
      final u = _dailyHashUnit('$dayKey|$salt|$key');
      final qualityNorm = ((scoreOf(item).clamp(5.0, 10.0)) - 5.0) / 5.0;
      // Strong daily rotation (92%) with a light acclaim nudge (8%) plus a
      // full-rank cooldown penalty for yesterday's picks so consecutive days
      // stay genuinely fresh while remaining inside the acclaimed pool.
      var weight = (u * 0.92) + (qualityNorm * 0.08);
      if (cooldownKeys.contains(key)) {
        weight -= 1.0;
      }
      scored.add((item, weight));
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final ranked = scored.map((e) => e.$1).toList();
    final targetCount = count < ranked.length ? count : ranked.length;

    if (genreOf == null || heroVarietySlots <= 1 || targetCount <= 2) {
      return ranked.take(targetCount).toList();
    }

    // Ensure genre diversity across the first heroVarietySlots (max 2 per genre)
    // so the rotating Hero Banner doesn't show 5 dramas in a row.
    final result = <T>[];
    final deferred = <T>[];
    final genreCounts = <String, int>{};

    for (final item in ranked) {
      if (result.length < heroVarietySlots && result.length < targetCount) {
        final g = genreOf(item);
        final used = genreCounts[g] ?? 0;
        if (g == 'Otros' || used < 2) {
          result.add(item);
          if (g != 'Otros') genreCounts[g] = used + 1;
        } else {
          deferred.add(item);
        }
      } else {
        deferred.add(item);
      }
    }

    for (final item in deferred) {
      if (result.length >= targetCount) break;
      result.add(item);
    }
    return result;
  }

  /// Deterministic FNV-1a 32-bit hash mapped to `[0.0, 1.0)`.
  static double _dailyHashUnit(String input) {
    int hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    // Additional Murmur-style avalanche mix so consecutive dates diverge sharply.
    hash ^= (hash >> 16);
    hash = (hash * 0x85ebca6b) & 0xFFFFFFFF;
    hash ^= (hash >> 13);
    hash = (hash * 0xc2b2ae35) & 0xFFFFFFFF;
    hash ^= (hash >> 16);
    return (hash & 0x7FFFFFFF) / 0x80000000;
  }

  /// Canonical Spanish + English normalized titles of universally acclaimed Movies & Series
  /// (~240+ movies and ~140+ series) so the daily rotating Top 25 & Hero always pull from
  /// a huge, recognizable, high-prestige pool before lazy API enrichment completes.
  static const Map<String, double> _iconicAcclaimScores = {
    // ---- Iconic Movies (ES + EN) ----
    'elpadrino': 9.45, 'thegodfather': 9.45, 'godfather': 9.45,
    'elpadrinoparteii': 9.35, 'elpadrinoii': 9.35, 'thegodfatherpartii': 9.35,
    'elpadrinoparteiii': 8.55, 'thegodfatherpartiii': 8.55,
    'cadenaperpetua': 9.40, 'theshawshankredemption': 9.40, 'shawshankredemption': 9.40, 'suenosdefuga': 9.40,
    'elcaballerooscuro': 9.30, 'thedarkknight': 9.30, 'batmanelcaballerooscuro': 9.30,
    'batmanbegins': 8.65, 'elcaballerooscurolaleyendarenace': 8.68, 'thedarkknightrises': 8.68,
    'lalistaeschindler': 9.25, 'lalistadeschindler': 9.25, 'schindlerslist': 9.25,
    'pulpfiction': 9.22, 'tiemposviolentos': 9.22,
    'elsenordelosanilloselretornodelrey': 9.28, 'thelordoftheringsthereturnoftheking': 9.28,
    'elsenordelosanilloslacomunidaddelanillo': 9.15, 'thelordoftheringsthefellowshipofthering': 9.15,
    'elsenordelosanilloslasdostorres': 9.10, 'thelordoftheringsthetwotowers': 9.10,
    'interstellar': 9.20, 'interestelar': 9.20,
    'origen': 9.12, 'inception': 9.12, 'elorigen': 9.12,
    'elclubdelalucha': 9.14, 'fightclub': 9.14, 'elclubdelapelea': 9.14,
    'forrestgump': 9.08,
    'matrix': 9.05, 'thematrix': 9.05,
    'unoelosnuestros': 9.10, 'unodelosnuestros': 9.10, 'goodfellas': 9.10, 'buenosmuchachos': 9.10,
    'parasitos': 9.12, 'parasite': 9.12,
    'elviajedechihiro': 9.10, 'spiritedaway': 9.10,
    'ciudaddedios': 9.05, 'cityofgod': 9.05,
    'seven': 9.02, 'se7en': 9.02,
    'elsilenciodeloscorderos': 9.04, 'thesilenceofthelambs': 9.04,
    'gladiator': 8.98, 'gladiador': 8.98,
    'whiplash': 9.02,
    'dunepartedos': 8.96, 'duneparttwo': 8.96, 'dune2': 8.96,
    'dune': 8.75, 'duna': 8.75,
    'oppenheimer': 8.92,
    'spidermanacrossthespiderverse': 8.95, 'spidermancruzandoelmultiverso': 8.95,
    'spidermanintothespiderverse': 8.92, 'spidermanunnuevouniverso': 8.92,
    'eltrucofinal': 8.95, 'theprestige': 8.95, 'elgranruco': 8.95, 'elgrantruco': 8.95,
    'infiltrados': 8.90, 'thedeparted': 8.90,
    'ellobodewallstreet': 8.85, 'thewolfofwallstreet': 8.85,
    'malditosbastardos': 8.88, 'inglouriousbasterds': 8.88,
    'djangodesencadenado': 8.88, 'djangounchained': 8.88,
    'reservoirdogs': 8.84, 'perrosdelacalle': 8.84,
    'killbill': 8.78, 'killbillvolumen1': 8.78, 'killbillvol1': 8.78, 'killbillvol2': 8.68,
    'eraseunavezenhollywood': 8.64, 'onceuponatimeinhollywood': 8.64,
    'losodiososocho': 8.62, 'thehatefuleight': 8.62,
    'shutterisland': 8.82, 'laislasiniestra': 8.82,
    'elresplandor': 8.92, 'theshining': 8.92,
    'apocalypsenow': 9.00,
    'taxidriver': 8.92,
    'bladerunner2049': 8.85, 'bladerunner': 8.90,
    'alieneloctavopasajero': 8.92, 'alien': 8.92,
    'alienselregreso': 8.86, 'aliens': 8.86,
    'jurassicpark': 8.85, 'parquejurasico': 8.85,
    'regresoalfuturo': 8.95, 'backtothefuture': 8.95, 'volveralfuturo': 8.95,
    'salvaraelsoldadoryan': 8.92, 'salvaralsoldadoryan': 8.92, 'savingprivateryan': 8.92,
    'lamillaverde': 8.95, 'thegreenmile': 8.95,
    'lavidaesbella': 8.96, 'lifeisbeautiful': 8.96,
    'cinemaparadiso': 9.00,
    'eternalsunshineofthespotlessmind': 8.92, 'olvidatedemi': 8.92,
    'elshowdetruman': 8.90, 'thetrumanshow': 8.90,
    'lalaland': 8.78,
    'madmaxfuriaenlacarretera': 8.84, 'madmaxfuryroad': 8.84,
    'furiosa': 8.52,
    'prisioneros': 8.80, 'prisoners': 8.80,
    'lallegada': 8.78, 'arrival': 8.78,
    'sicario': 8.72, 'incendies': 8.84,
    'noespaisparaviejos': 8.92, 'nocountryforoldmen': 8.92,
    'pozodesangre': 8.95, 'therewillbeblood': 8.95,
    'joker': 8.72, 'guason': 8.72,
    'vengadoresendgame': 8.70, 'avengersendgame': 8.70,
    'vengadoresinfinitywar': 8.74, 'avengersinfinitywar': 8.74,
    'thebatman': 8.65, 'batman': 8.55,
    'coco': 8.82, 'toystory': 8.80, 'toystory3': 8.78, 'walle': 8.86, 'up': 8.78, 'ratatouille': 8.75,
    'delreves': 8.74, 'intensamente': 8.74, 'insideout': 8.74, 'insideout2': 8.54,
    'losincreibles': 8.74, 'theincredibles': 8.74, 'buscandoanemo': 8.72, 'findingnemo': 8.72,
    'monstruossa': 8.70, 'monstersinc': 8.70, 'soul': 8.66, 'shrek': 8.65, 'shrek2': 8.62,
    'comoentrenaratudragon': 8.74, 'howtotrainyourdragon': 8.74,
    'elreyLeon': 8.88, 'elreyleon': 8.88, 'thelionking': 8.88,
    'laprincesamononoke': 8.94, 'princessmononoke': 8.94,
    'elcastilloambulante': 8.86, 'howlsmovingcastle': 8.86,
    'mivecinototoro': 8.84, 'myneighbortotoro': 8.84,
    'latumbadelasluciernagas': 8.96, 'graveofthefireflies': 8.96,
    'yourname': 8.88, 'kiminonawa': 8.88, 'akira': 8.84, 'perfectblue': 8.82,
    'elchicoYlagarza': 8.58, 'elchicoylagarza': 8.58, 'theboyandtheheron': 8.58,
    'klaus': 8.78, 'robotsalvaje': 8.76, 'thewildrobot': 8.76, 'flow': 8.72,
    'pobrescriaturas': 8.68, 'poorthings': 8.68,
    'anatomiadeunacaida': 8.74, 'anatomyofafall': 8.74,
    'todoalavezentodaspartes': 8.72, 'everythingeverywhereallatonce': 8.72,
    'lasociedaddelanieve': 8.66, 'societyofthesnow': 8.66,
    'losasesinosdelaluna': 8.62, 'killersoftheflowermoon': 8.62,
    'topgunmaverick': 8.70,
    'harrypotterylapiedrafilosofal': 8.55, 'harrypotter': 8.50,
    'harrypotteryelprisionerodeazkaban': 8.72, 'harrypotterandtheprisonerofazkaban': 8.72,
    'harrypotterylasreliquiasdelamuerteparte2': 8.68, 'harrypotterandthedeathlyhallowspart2': 8.68,
    'starwars': 8.80, 'laguerradelasgalaxias': 8.80,
    'elimperiocontraataca': 9.02, 'theempirestrikesback': 9.02,
    'elretornodeljedi': 8.74, 'returnofthejedi': 8.74, 'rogueone': 8.64,
    'elprofesionalleon': 8.88, 'leon': 8.88, 'leontheprofessional': 8.88,
    'oldboy': 8.92, 'memoriasdeunasesino': 8.90, 'memoriesofmurder': 8.90,
    'ladoncella': 8.78, 'thehandmaiden': 8.78, 'decisiontoleave': 8.58,
    'elgranhotelbudapest': 8.84, 'thegrandbudapesthotel': 8.84, 'fantasticmrfox': 8.72,
    'her': 8.78, 'perdida': 8.75, 'gonegirl': 8.75, 'zodiac': 8.78,
    'laredsocial': 8.80, 'thesocialnetwork': 8.80,
    'scarface': 8.84, 'elpreciodelpoder': 8.84, 'heat': 8.86, 'casino': 8.84,
    'elirlandes': 8.65, 'theirishman': 8.65, 'torosalvaje': 8.84, 'ragingbull': 8.84,
    'memento': 8.88, 'amoresperros': 8.78, 'relatossalvajes': 8.76,
    // ---- Classic Cinema & Masterpieces ----
    '12hombressinpiedad': 9.18, 'docehombressinpiedad': 9.18, '12angrymen': 9.18,
    'casablanca': 9.02, 'ciudadanokane': 8.95, 'citizenkane': 8.95,
    'psicosis': 8.94, 'psycho': 8.94, 'laventanaindiscreta': 8.96, 'rearwindow': 8.96, 'vertigo': 8.92,
    '2001unaodiseadelespacio': 8.96, '2001aspaceodyssey': 8.96,
    'lanaranjamecanica': 8.88, 'aclockworkorange': 8.88,
    'lachaquetaMetalica': 8.82, 'lachaquetametalica': 8.82, 'fullmetaljacket': 8.82,
    'barrylyndon': 8.84, 'senderosdegloria': 8.90, 'pathsofglory': 8.90,
    'elbuenoelfeoyelmalo': 9.04, 'thegoodthebadandtheugly': 9.04,
    'hastakellegosuhOra': 8.94, 'hastallegosuhOra': 8.94, 'onceuponatimeinthewest': 8.94,
    'eraseunavezenamerica': 8.92, 'onceuponatimeinamerica': 8.92,
    'alguienvolosobrelnidodelcuco': 9.02, 'alguienvolosobreelnidodelcuco': 9.02, 'oneflewoverthecuckoosnest': 9.02,
    'elclubdelospoetasmuertos': 8.82, 'deadpoetssociety': 8.82,
    'elindomablewillhunting': 8.86, 'goodwillhunting': 8.86,
    'terminator2': 8.94, 'terminator2eljuiciofinal': 8.94, 'terminator2judgmentday': 8.94, 'terminator': 8.74,
    'lacosa': 8.86, 'thething': 8.86, 'elexorcista': 8.80, 'theexorcist': 8.80,
    'tiburon': 8.82, 'jaws': 8.82,
    'enbuscadelarcaperdida': 8.86, 'raidersofthelostark': 8.86,
    'indianajonesylaultimacruzada': 8.78, 'indianajonesandthelastcrusade': 8.78,
    'jungladecristal': 8.78, 'diehard': 8.78,
    'rocky': 8.76, 'braveheart': 8.82, 'elpianista': 8.96, 'thepianist': 8.96,
    'americanhistoryx': 8.92, 'americanbeauty': 8.78,
    'sospechososhabituales': 8.86, 'theusualsuspects': 8.86,
    'elSextosentido': 8.78, 'elsextosentido': 8.78, 'thesixthsense': 8.78,
    'requiemporunsueno': 8.84, 'requiemforadream': 8.84, 'cisnenegro': 8.72, 'blackswan': 8.72,
    'elgranlebowski': 8.78, 'thebiglebowski': 8.78, 'fargo': 8.78,
    'trainspotting': 8.76, 'snatchcerdosydiamantes': 8.78, 'snatch': 8.78,
    'lockandstock': 8.68, 'elodiosolahaine': 8.84, 'lahaine': 8.84, 'elodio': 8.84,
    'amelie': 8.82, 'intocable': 8.88, 'theintouchables': 8.88, 'intouchables': 8.88,
    'lavidadelosotros': 8.92, 'thelivesofothers': 8.92,
    'elundimiento': 8.80, 'elhundimiento': 8.80, 'downfall': 8.80,
    'caza': 8.80, 'lacaza': 8.80, 'thehunt': 8.80, 'otraronda': 8.68, 'anotherrond': 8.68, 'anotherround': 8.68,
    'sinNovedadenelfrente': 8.64, 'sinnovedadenelfrente': 8.64, 'allquietonthewesternfront': 8.64,
    '1917': 8.74, 'dunkerque': 8.64, 'dunkirk': 8.64, 'hastalaultimahombre': 8.68, 'hacksawridge': 8.68,
    // ---- Acclaimed Modern & Contemporary Cinema (2005-2026) ----
    'childrenofmen': 8.82, 'hijosdeloshombres': 8.82,
    'ellaberintodelfauno': 8.82, 'panslabyrinth': 8.82,
    'elsecretodesusojos': 8.86, 'thesecretintheireyes': 8.86,
    'contratiempo': 8.68, 'theinvisibleguest': 8.68,
    'celda211': 8.64, 'laislaminima': 8.64, 'asbestas': 8.66, 'dolorygloria': 8.64,
    'volver': 8.62, 'todosobremimadre': 8.66, 'hableconella': 8.68, 'losotros': 8.64, 'theothers': 8.64,
    'maradentro': 8.66, 'tesis': 8.58, 'elorfanto': 8.56, 'elorfanato': 8.56,
    'drive': 8.68, 'nightcrawler': 8.70, 'exmachina': 8.68, 'hereditary': 8.64, 'midsommar': 8.54,
    'dejamesalir': 8.68, 'getout': 8.68, 'laSustancia': 8.58, 'lasustancia': 8.58, 'thesubstance': 8.58,
    'anora': 8.64, 'conclave': 8.64, 'thebrutalist': 8.68, 'elbrutalista': 8.68,
    'theholdovers': 8.68, 'losquesequedan': 8.68, 'pastlives': 8.66, 'vidaspasadas': 8.66,
    'aftersun': 8.68, 'almasenpenadeinisherin': 8.64, 'thebansheesofinisherin': 8.64,
    'tardesdesoledad': 8.45, 'lazonaDeinteres': 8.62, 'lazonadeinteres': 8.62, 'thezoneofinterest': 8.62,
    'puñalesporespalda': 8.64, 'punalesporespalda': 8.64, 'knivesout': 8.64,
    'tresanunciosenlasafueras': 8.74, 'threebillboardsoutsideebbingmissouri': 8.74,
    'greenbook': 8.74, 'eldiscursodelrey': 8.68, 'thekingsspeech': 8.68,
    'slumdogmillionaire': 8.66, '12anosdeesclavitud': 8.72, '12yearsaslave': 8.72,
    'moonlight': 8.62, 'spotlight': 8.70, 'lagranapuesta': 8.66, 'thebigshort': 8.66,
    'birdman': 8.62, 'elrenacido': 8.66, 'therevenant': 8.66, 'gravity': 8.56,
    'marte': 8.68, 'themartian': 8.68, 'district9': 8.64, 'distrito9': 8.64, 'alfilodelmanana': 8.62, 'edgeoftomorrow': 8.62,
    'logan': 8.72, 'guardianesdelagalaxia': 8.66, 'guardiansofthegalaxy': 8.66,
    'johnwick': 8.58, 'misionimposiblefallout': 8.60, 'missionimpossiblefallout': 8.60,
    'leMans66': 8.68, 'lemans66': 8.68, 'fordvferrari': 8.68, 'rush': 8.68,
    'granTorino': 8.78, 'grantorino': 8.78, 'milliondollarbaby': 8.78, 'sinperdon': 8.86, 'unforgiven': 8.86, 'mysticriver': 8.70,
    'vdevendetta': 8.76, 'vforvendetta': 8.76,
    'piratasdelcaribelamaldiciondelaperlanegra': 8.72, 'piratesofthecaribbeanthecurseoftheblackpearl': 8.72,
    'atrapamesipuedes': 8.76, 'catchmeifyoucan': 8.76, 'laTerminal': 8.56, 'laterminal': 8.56,
    'eldiariodenoa': 8.58, 'thenotebook': 8.58, 'antesdelamanecer': 8.76, 'beforesunrise': 8.76, 'antesdelatardecer': 8.74, 'beforesunset': 8.74,
    'deseandoamar': 8.84, 'inthemoodforlove': 8.84, 'chungkingexpress': 8.74,
    'lostintranslation': 8.64, 'elpadrede': 8.74, 'elpadre': 8.74, 'thefather': 8.74,
    'historiasdeunmatrimonio': 8.64, 'marriagestory': 8.64, 'callmebyyourname': 8.62,
    'mujercitas': 8.60, 'littlewomen': 8.60, 'ladybird': 8.56, 'barbie': 8.48,
    'godzillaminusone': 8.72, 'challengers': 8.52, 'rivales': 8.52, 'sinners': 8.62, 'pecadores': 8.62,
    'superbad': 8.52, 'supersalidos': 8.52, 'resaconenlasvegas': 8.54, 'thehangover': 8.54,
    'eldiablosevistedeprada': 8.48, 'thedevilwearsprada': 8.48, 'meanGirls': 8.44, 'chicasmalas': 8.44,
    'elproyectoflorida': 8.58, 'thefloridaproject': 8.58, 'uncutgems': 8.56, 'diamantesenbruto': 8.56,
    'bohemianrhapsody': 8.58, 'elvis': 8.48, 'elgranShowman': 8.52, 'elgranshowman': 8.52,
    'avatar': 8.58, 'titanic': 8.72, 'elhombrearanasincaminoacasa': 8.58, 'spidermannowayhome': 8.58,

    // ---- Iconic Series (ES + EN) ----
    'breakingbad': 9.55,
    'lossoprano': 9.42, 'thesopranos': 9.42,
    'thewire': 9.40, 'bajoelcielo': 9.40,
    'chernobyl': 9.42, 'chernobil': 9.42,
    'bettercallsaul': 9.32,
    'juegodetronos': 9.25, 'gameofthrones': 9.25,
    'hermanosdesangre': 9.35, 'bandofbrothers': 9.35, 'thepacific': 8.86,
    'succession': 9.22, 'sucesion': 9.22,
    'truedetective': 9.18,
    'mindhunter': 9.08,
    'dark': 9.12,
    'arcane': 9.18,
    'frieren': 9.15, 'frierenbeyondjourneysend': 9.15,
    'shogun': 9.10,
    'severance': 9.12, 'separacion': 9.12,
    'thelastofus': 9.02,
    'strangerthings': 8.98,
    'peakyblinders': 9.02,
    'thebear': 8.96,
    'narcos': 8.98, 'narcosmexico': 8.76,
    'blackmirror': 8.95,
    'theboys': 8.94, 'genv': 8.52,
    'mrrobot': 8.98,
    'sherlock': 9.04,
    'vikings': 8.88, 'vikingos': 8.88,
    'lacasadepapel': 8.78, 'moneyheist': 8.78,
    'lacasadeldragon': 8.82, 'houseofthedragon': 8.82,
    'theoffice': 9.06, 'friends': 8.96, 'seinfeld': 9.00,
    'themandalorian': 8.86, 'andor': 9.05,
    'tedlasso': 8.92, 'thewhitelotus': 8.82,
    'slowhorses': 8.90, 'caballoslentos': 8.90,
    'elmentalista': 8.68, 'thementalist': 8.68,
    'dexter': 8.84, 'lost': 8.78, 'perdidos': 8.78,
    'prisonbreak': 8.72, 'house': 8.92, 'drhouse': 8.92,
    'attackontitan': 9.22, 'ataquealostitanes': 9.22, 'shingekinokyojin': 9.22,
    'deathnote': 9.08, 'fullmetalalchemistbrotherhood': 9.20,
    'onepiece': 9.02, 'hunterxhunter': 9.08, 'vinlandsaga': 9.04,
    'steinsgate': 9.06, 'cowboybebop': 9.04, 'monster': 9.00, 'evangelion': 8.92, 'neongenesisevangelion': 8.92,
    'jujutsukaisen': 8.82, 'demonslayer': 8.80, 'kimetsunoyaiba': 8.80, 'chainsawman': 8.74,
    'cyberpunkedgerunners': 8.86, 'mobpsycho100': 8.86, 'codegeass': 8.90, 'narutoshippuden': 8.80, 'dragonballz': 8.84,
    'rickandmorty': 8.98, 'rickymorty': 8.98, 'bojackhorseman': 9.02,
    'avatarlaleyendadeaang': 9.14, 'avatarthelastairbender': 9.14, 'gravityfalls': 8.96,
    'lossimpson': 8.92, 'thesimpsons': 8.92, 'futurama': 8.86, 'southpark': 8.84,
    'thecrown': 8.88, 'ozark': 8.86, 'euphoria': 8.72,
    'yellowstone': 8.84, '1883': 8.80, '1923': 8.68, 'tulsaking': 8.54, 'landman': 8.64,
    'elpinguino': 8.92, 'thepenguin': 8.92, 'fallout': 8.84,
    'silo': 8.78, 'from': 8.70, 'invincible': 8.92, 'invencible': 8.92,
    'elproblemasdelostrescuerpos': 8.55, 'elproblemadelostrescuerpos': 8.55, '3bodyproblem': 8.55,
    'eljuegodelcalamar': 8.68, 'squidgame': 8.68, 'wednesday': 8.55, 'miercoles': 8.55,
    // ---- Additional Prestige, Sci-Fi, Mystery, Comedy & Spanish Series ----
    'madmen': 9.02, 'twinpeaks': 9.02, 'theleftovers': 8.96,
    'aDosmetrosbajotierra': 9.00, 'adosmetrosbajotierra': 9.00, 'sixfeetunder': 9.00,
    'boardwalkempire': 8.84, 'deadwood': 8.90, 'roma': 8.88, 'rome': 8.88,
    'fleabag': 8.98, 'gambitodedama': 8.88, 'thequeensgambit': 8.88,
    'mareofeasttown': 8.82, 'biglittlelies': 8.74, 'theunduing': 8.50,
    'barry': 8.84, 'atlanta': 8.84, 'siliconvalley': 8.80, 'veep': 8.78,
    'arresteddevelopment': 8.90, 'community': 8.82, 'parksandrecreation': 8.84,
    'brooklyn99': 8.80, 'brooklynninenine': 8.80, 'modernfamily': 8.78,
    'comoconociavuestramadre': 8.72, 'howimetyourmother': 8.72, 'thebigbangtheory': 8.68,
    'malcolminthemiddle': 8.80, 'malcolm': 8.80, 'itsalwayssunnyinphiladelphia': 8.90,
    'curbyourenthusiasm': 8.88, 'whatwedointheshadows': 8.82, 'loquehacemosenlassombras': 8.82,
    'theexpanse': 8.92, 'battlestargalactica': 8.92, 'westworld': 8.78,
    'forallmankind': 8.78, 'paratodalahumanidad': 8.78, 'foundation': 8.60, 'fundacion': 8.60,
    'expedientex': 8.92, 'thexfiles': 8.92, 'fringe': 8.80, 'doctorwho': 8.84,
    'thewalkingdead': 8.70, 'sonsofanarchy': 8.86, 'hijosdelaanarquia': 8.86,
    'theshield': 8.92, 'justified': 8.86, 'hannibal': 8.88,
    'daredevil': 8.90, 'thepunisher': 8.74, 'loki': 8.68, 'wandavision': 8.58,
    'gomorra': 8.92, 'gomorrah': 8.92, 'suburra': 8.64, 'borgen': 8.78, 'elpuente': 8.84, 'thebridge': 8.84, 'bronbroen': 8.84,
    'patria': 8.78, 'antidisturbios': 8.76, 'fariña': 8.72, 'farina': 8.72,
    'elministeriodeltiempo': 8.72, 'aquiNoHayQuienViva': 8.86, 'aquinohayquienviva': 8.86,
    'paquitasalas': 8.66, 'lamesias': 8.74, 'lamesia': 8.74, 'veneno': 8.72, 'rampa': 8.50, 'rachel': 8.40, 'ragnarok': 8.45,
    'elcuerpoenllamas': 8.46, 'reinaroja': 8.46, 'entrevias': 8.44, 'machosalfa': 8.50,
    'lamaldiciondehillhouse': 8.86, 'thehauntingofhillhouse': 8.86, 'misademedianoche': 8.68, 'midnightmass': 8.68,
    'adolescence': 8.86, 'adolescencia': 8.86, 'thepitt': 8.90, 'thestudio': 8.68,
    'reacher': 8.66, 'jackryan': 8.54, 'thelastkingdom': 8.80, 'elultimoreino': 8.80,
    'bridgerton': 8.52, 'losbridgerton': 8.52, 'downtonabbey': 8.84, 'outlander': 8.66,
    'suits': 8.72, 'laleydelosauaces': 8.72, 'whitecollar': 8.66, 'personofinterest': 8.84,
    'homeland': 8.72, '24': 8.76, 'theamericans': 8.92, 'killingeve': 8.68,
    'luther': 8.76, 'broadchurch': 8.78, 'lineofduty': 8.84, 'happyvalley': 8.80,
    'lupin': 8.56, 'babylonberlin': 8.74, 'theglory': 8.72, 'lagloria': 8.72, 'aliceinborderland': 8.64,
    'blueeyeSamurai': 8.88, 'blueeyesamurai': 8.88, 'samuraideojosazules': 8.88,
    'pluribus': 8.60, 'task': 8.56, 'mobland': 8.62, 'thedayofthejackal': 8.68, 'chacal': 8.68,
  };
}
