import '../../core/utils/channel_name_normalizer.dart';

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

  /// Lowercases, repairs mojibake, folds Latin diacritics, and collapses whitespace.
  static String foldDiacritics(String raw) {
    final fixed = repairMojibake(raw).toLowerCase();
    final sb = StringBuffer();
    for (var i = 0; i < fixed.length; i++) {
      final ch = fixed[i];
      sb.write(_diacriticMap[ch] ?? ch);
    }
    return sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Cleans a raw actor or director token (strips parenthetical role notes, quotes, junk).
  static String? cleanPersonDisplayName(String raw) {
    var s = repairMojibake(raw)
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'["“”«»\[\]]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    s = s.replaceAll(RegExp(r'^[-–—•·:\s]+|[-–—•·:\s]+$'), '').trim();
    if (s.length < 2) return null;
    if (RegExp(r'^\d+$').hasMatch(s)) return null;
    final folded = foldDiacritics(s);
    if (folded.length < 2 || _junkPersonKeys.contains(folded)) return null;
    return s;
  }

  /// Accent- and punctuation-insensitive canonical key for matching/merging people
  /// across Xtream, Cinemeta, and TVMaze (`Penélope Cruz` == `Penelope Cruz`).
  static String normalizePersonKey(String raw) {
    final clean = cleanPersonDisplayName(raw);
    if (clean == null) return '';
    return foldDiacritics(clean)
        .replaceAll(RegExp(r"[^\w\s'-]"), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Parses a delimited credits string into clean, deduplicated display names.
  static List<String> parsePeopleList(String? raw, {int? limit}) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final fixed = repairMojibake(raw);
    final seen = <String>{};
    final out = <String>[];
    for (final part in fixed.split(RegExp(r'[,;|/\n]'))) {
      final cleaned = cleanPersonDisplayName(part);
      if (cleaned == null) continue;
      final key = normalizePersonKey(cleaned);
      if (key.isEmpty || !seen.add(key)) continue;
      out.add(cleaned);
      if (limit != null && out.length >= limit) break;
    }
    return out;
  }

  /// Returns true if any credit in [creditsField] matches [queryPerson] accent-insensitively.
  static bool matchesPerson(String? creditsField, String queryPerson) {
    if (creditsField == null || creditsField.trim().isEmpty) return false;
    final targetKey = normalizePersonKey(queryPerson);
    if (targetKey.isEmpty) return false;
    for (final person in parsePeopleList(creditsField)) {
      final key = normalizePersonKey(person);
      if (key == targetKey || key.contains(targetKey)) {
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
    double? compositeRating,
    double? imdbRating,
    double? letterboxdRating5,
    double? tmdbRating,
    int voteCount = 0,
    int? year,
    bool hasPoster = false,
  }) {
    final norm = ChannelNameNormalizer.normalize(cleanTitle);
    final canonicalAcclaim = _iconicAcclaimScores[norm];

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
    // Suspicious raw 9.4..10.0 without votes on TMDB are almost always 1-vote obscure entries -> shrink heavily!
    double score = 5.5;
    if (r != null) {
      if (r >= 9.3 && imdbRating == null && letterboxdRating5 == null) {
        score = 6.1; // Protect Top 25 from 1-vote 10/10 noise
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

  /// Canonical Spanish + English normalized titles of universally acclaimed Movies & Series
  /// so Top 25 & Hero immediately feature recognizable masterpieces before lazy API calls finish.
  static const Map<String, double> _iconicAcclaimScores = {
    // ---- Iconic Movies (ES + EN) ----
    'elpadrino': 9.45, 'thegodfather': 9.45, 'godfather': 9.45,
    'elpadrinoparteii': 9.35, 'elpadrinoii': 9.35, 'thegodfatherpartii': 9.35,
    'cadenaperpetua': 9.40, 'theshawshankredemption': 9.40, 'shawshankredemption': 9.40, 'suenosdefuga': 9.40,
    'elcaballerooscuro': 9.30, 'thedarkknight': 9.30, 'batmanelcaballerooscuro': 9.30,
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
    'eltrucofinal': 8.95, 'theprestige': 8.95, 'elgranruco': 8.95,
    'infiltrados': 8.90, 'thedeparted': 8.90,
    'ellobodewallstreet': 8.85, 'thewolfofwallstreet': 8.85,
    'malditosbastardos': 8.88, 'inglouriousbasterds': 8.88,
    'djangodesencadenado': 8.88, 'djangounchained': 8.88,
    'shutterisland': 8.82, 'laislasiniestra': 8.82,
    'elresplandor': 8.92, 'theshining': 8.92,
    'apocalypsenow': 9.00,
    'taxidriver': 8.92,
    'bladeRunner2049': 8.85, 'bladerunner2049': 8.85, 'bladerunner': 8.90,
    'alieneloctavopasajero': 8.92, 'alien': 8.92,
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
    'prisioneros': 8.80, 'prisoners': 8.80,
    'lallegada': 8.78, 'arrival': 8.78,
    'noespaisparaviejos': 8.92, 'nocountryforoldmen': 8.92,
    'pozodesangre': 8.95, 'therewillbeblood': 8.95,
    'joker': 8.72, 'guasón': 8.72,
    'vengadoresendgame': 8.70, 'avengersendgame': 8.70,
    'vengadoresinfinitywar': 8.74, 'avengersinfinitywar': 8.74,
    'thebatman': 8.65, 'batman': 8.55,
    'coco': 8.82, 'toystory': 8.80, 'walle': 8.86, 'up': 8.78, 'ratatouille': 8.75,
    'pobrescriaturas': 8.68, 'poorthings': 8.68,
    'anatomiadeunacaida': 8.74, 'anatomyofafall': 8.74,
    'todoalavezentodaspartes': 8.72, 'everythingeverywhereallatonce': 8.72,
    'lasociedaddelanieve': 8.66, 'societyofthesnow': 8.66,
    'losasesinosdelaluna': 8.62, 'killersoftheflowermoon': 8.62,
    'topgunmaverick': 8.70,
    'harrypotterylapiedrafilosofal': 8.55, 'harrypotter': 8.50,
    'starwars': 8.80, 'elimperiocontraataca': 9.02, 'theempirestrikesback': 9.02,
    'elprofesionalleon': 8.88, 'leon': 8.88, 'leontheprofessional': 8.88,
    'oldboy': 8.92, 'memoriasdeunasesino': 8.90, 'memoriesofmurder': 8.90,
    'elgranhotelbudapest': 8.84, 'thegrandbudapesthotel': 8.84,
    'her': 8.78, 'perdida': 8.75, 'gonegirl': 8.75, 'zodiac': 8.78,
    'laredsocial': 8.80, 'thesocialnetwork': 8.80,
    'scarface': 8.84, 'elpreciodelpoder': 8.84, 'heat': 8.86, 'casino': 8.84,
    'elirlandes': 8.65, 'theirishman': 8.65,
    'memento': 8.88, 'amoresperros': 8.78, 'relatossalvajes': 8.76,

    // ---- Iconic Series (ES + EN) ----
    'breakingbad': 9.55,
    'lossoprano': 9.42, 'thesopranos': 9.42,
    'thewire': 9.40, 'bajoelcielo': 9.40,
    'chernobyl': 9.42, 'chernobil': 9.42,
    'bettercallsaul': 9.32,
    'juegodetronos': 9.25, 'gameofthrones': 9.25,
    'hermanosdesangre': 9.35, 'bandofbrothers': 9.35,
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
    'fargo': 9.04,
    'narcos': 8.98,
    'blackmirror': 8.95,
    'theboys': 8.94,
    'mrrobot': 8.98,
    'sherlock': 9.04,
    'vikings': 8.88, 'vikingos': 8.88,
    'lacasadepapel': 8.78, 'moneyheist': 8.78,
    'lacasadeldragon': 8.82, 'houseofthedragon': 8.82,
    'theoffice': 9.06, 'friends': 8.96, 'seinfeld': 9.00,
    'themandalorian': 8.86, 'andor': 9.05,
    'tedlasso': 8.92, 'thewhiteLotus': 8.82, 'thewhitelotus': 8.82,
    'slowhorses': 8.90, 'caballoslentos': 8.90,
    'elmentalista': 8.68, 'thementalist': 8.68,
    'dexter': 8.84, 'lost': 8.78, 'perdidos': 8.78,
    'prisonbreak': 8.72, 'house': 8.92, 'drhouse': 8.92,
    'attackontitan': 9.22, 'ataquealostitanes': 9.22, 'shingekinokyojin': 9.22,
    'deathnote': 9.08, 'fullmetalalchemistbrotherhood': 9.20,
    'onepiece': 9.02, 'hunterxhunter': 9.08, 'vinlandsaga': 9.04,
    'rickandmorty': 8.98, 'rickymorty': 8.98, 'bojackhorseman': 9.02,
    'thecrown': 8.88, 'ozark': 8.86, 'euphoria': 8.72,
    'yellowstone': 8.84, 'tulsaKing': 8.50, 'tulsaking': 8.50,
    'elpinguino': 8.92, 'thepenguin': 8.92, 'fallout': 8.84,
    'silo': 8.78, 'from': 8.70, 'invincible': 8.92, 'invencible': 8.92,
    'elproblemasdelostrescuerpos': 8.55, '3bodyproblem': 8.55,
    'eljuegodelcalamar': 8.68, 'squidgame': 8.68, 'wednesday': 8.55, 'miercoles': 8.55,
  };
}
