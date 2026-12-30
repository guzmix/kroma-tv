import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;
import '../../core/utils/app_log.dart';

class SegmentInterval {
  final Duration start;
  final Duration end;

  const SegmentInterval({required this.start, required this.end});

  bool get isValid => start >= Duration.zero && end > start;

  bool contains(Duration position) => position >= start && position < end;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SegmentInterval && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

class EpisodeSegments {
  final SegmentInterval? intro;
  final SegmentInterval? outro;
  final String source;

  const EpisodeSegments({
    this.intro,
    this.outro,
    this.source = 'none',
  });

  static const EpisodeSegments empty = EpisodeSegments();
  static const Duration skipIntroDisplayDuration = Duration(seconds: 5);

  bool get hasIntro => intro != null && intro!.isValid;
  bool get hasOutro => outro != null && outro!.isValid;

  /// Only shows "Saltar introducción" when real intro metadata exists (never
  /// guessed), and only during the opening [skipIntroDisplayDuration] window
  /// (5s) so it auto-dismisses cleanly if the viewer does not press it.
  bool shouldShowSkipIntro(Duration position) {
    final seg = intro;
    if (seg == null || !seg.isValid) return false;
    final hideCutoff = seg.end - const Duration(seconds: 1);
    final effectiveEnd = hideCutoff > seg.start ? hideCutoff : seg.end;
    final maxVisibleEnd = seg.start + skipIntroDisplayDuration;
    final visibleEnd =
        effectiveEnd < maxVisibleEnd ? effectiveEnd : maxVisibleEnd;
    return position >= seg.start && position < visibleEnd;
  }

  /// Shows "Siguiente episodio" during real outro/credits, or within the last 45s
  /// fallback when no outro metadata is available (only if duration >= 5 min),
  /// or once playback has completed at the end of the episode.
  bool shouldShowNextEpisode(
    Duration position, {
    required Duration duration,
    required bool hasNextEpisode,
    bool playbackCompleted = false,
  }) {
    if (!hasNextEpisode) return false;
    if (playbackCompleted) return true;

    final seg = outro;
    if (seg != null && seg.isValid) {
      return position >= seg.start;
    }

    // Safe end-of-episode fallback only for "Siguiente episodio" button
    if (duration >= const Duration(minutes: 5) && position > Duration.zero) {
      final remaining = duration - position;
      return remaining <= const Duration(seconds: 45);
    }
    return false;
  }

  /// Combines primary segments (e.g. IntroDB) with fallback segments (e.g. embedded chapters).
  EpisodeSegments mergeWithFallback(EpisodeSegments fallback) {
    final mergedIntro = hasIntro ? intro : (fallback.hasIntro ? fallback.intro : null);
    final mergedOutro = hasOutro ? outro : (fallback.hasOutro ? fallback.outro : null);
    final mergedSource = (hasIntro || hasOutro)
        ? (fallback.hasIntro && !hasIntro || fallback.hasOutro && !hasOutro
            ? '$source+${fallback.source}'
            : source)
        : fallback.source;
    return EpisodeSegments(
      intro: mergedIntro,
      outro: mergedOutro,
      source: mergedSource,
    );
  }
}

typedef SegmentCacheRead = Future<EpisodeSegments?> Function(String cacheKey);
typedef SegmentCacheWrite = Future<void> Function(
  String cacheKey,
  EpisodeSegments segments,
);

/// Fetches & caches episode intro/outro timestamps from IntroDB
/// (`https://api.introdb.app/segments?imdb_id=...&season=...&episode=...`)
/// and supports parsing embedded media chapters (mpv `chapter-list`).
class EpisodeSegmentsService {
  static const String introDbBaseUrl = 'https://api.introdb.app/segments';
  static const Duration requestTimeout = Duration(seconds: 4);
  static const int _maxMemCacheEntries = 200;

  final http.Client _http;
  final SegmentCacheRead? readCache;
  final SegmentCacheWrite? writeCache;
  final LinkedHashMap<String, EpisodeSegments> _memCache =
      LinkedHashMap<String, EpisodeSegments>();
  final Map<String, Future<EpisodeSegments>> _inFlight = {};

  EpisodeSegmentsService({
    http.Client? httpClient,
    this.readCache,
    this.writeCache,
  }) : _http = httpClient ?? http.Client();

  static String cacheKeyFor({
    required String imdbId,
    required int season,
    required int episode,
  }) =>
      '${imdbId.trim().toLowerCase()}|s$season|e$episode';

  void _storeMem(String key, EpisodeSegments segments) {
    _memCache.remove(key);
    _memCache[key] = segments;
    while (_memCache.length > _maxMemCacheEntries) {
      _memCache.remove(_memCache.keys.first);
    }
  }

  Future<EpisodeSegments> fetchSegments({
    required String imdbId,
    required int season,
    required int episode,
  }) async {
    final cleanImdb = imdbId.trim();
    if (!cleanImdb.startsWith('tt') || season <= 0 || episode <= 0) {
      return EpisodeSegments.empty;
    }

    final key = cacheKeyFor(
      imdbId: cleanImdb,
      season: season,
      episode: episode,
    );

    if (_memCache.containsKey(key)) {
      final hit = _memCache.remove(key)!;
      _memCache[key] = hit;
      return hit;
    }

    final pending = _inFlight[key];
    if (pending != null) return pending;

    final future = _fetchSegmentsUncached(
      key: key,
      cleanImdb: cleanImdb,
      season: season,
      episode: episode,
    );
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<EpisodeSegments> _fetchSegmentsUncached({
    required String key,
    required String cleanImdb,
    required int season,
    required int episode,
  }) async {
    if (readCache != null) {
      try {
        final diskHit = await readCache!(key);
        if (diskHit != null) {
          _storeMem(key, diskHit);
          return diskHit;
        }
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/episode_segments_service.dart: swallowed error', e, st);
      }
    }

    try {
      final uri = Uri.parse(introDbBaseUrl).replace(
        queryParameters: {
          'imdb_id': cleanImdb,
          'season': '$season',
          'episode': '$episode',
        },
      );
      final resp = await _http.get(
        uri,
        headers: const {
          'Accept': 'application/json',
          'User-Agent': 'KromaTV/1.3',
        },
      ).timeout(requestTimeout);

      if (resp.statusCode == 200) {
        final parsed = parseIntroDbJson(resp.body);
        _storeMem(key, parsed);
        if (writeCache != null) {
          try {
            await writeCache!(key, parsed);
          } catch (e, st) {
            AppLog.swallowed('lib/data/services/episode_segments_service.dart: swallowed error', e, st);
          }
        }
        return parsed;
      }

      if (resp.statusCode == 404) {
        _storeMem(key, EpisodeSegments.empty);
        if (writeCache != null) {
          try {
            await writeCache!(key, EpisodeSegments.empty);
          } catch (e, st) {
            AppLog.swallowed('lib/data/services/episode_segments_service.dart: swallowed error', e, st);
          }
        }
      }
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/episode_segments_service.dart: swallowed error', e, st);
      // Never block playback on metadata/network errors.
    }

    return EpisodeSegments.empty;
  }

  /// Parses the real IntroDB `/segments` JSON response:
  /// `{ "intro": { "start_ms": 6000, "end_ms": 105000, "start_sec": 6, "end_sec": 105 }, "outro": { ... } }`
  static EpisodeSegments parseIntroDbJson(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return EpisodeSegments.empty;

      final intro = _parseIntervalMap(decoded['intro']);
      final outro = _parseIntervalMap(decoded['outro']);
      if (intro == null && outro == null) {
        return EpisodeSegments.empty;
      }
      return EpisodeSegments(
        intro: intro,
        outro: outro,
        source: 'introdb',
      );
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/episode_segments_service.dart: swallowed error', e, st);
      return EpisodeSegments.empty;
    }
  }

  static SegmentInterval? _parseIntervalMap(Object? raw) {
    if (raw is! Map) return null;
    final startMs = (raw['start_ms'] as num?)?.round() ??
        ((raw['start_sec'] as num?) != null
            ? ((raw['start_sec'] as num).toDouble() * 1000).round()
            : null);
    final endMs = (raw['end_ms'] as num?)?.round() ??
        ((raw['end_sec'] as num?) != null
            ? ((raw['end_sec'] as num).toDouble() * 1000).round()
            : null);
    if (startMs == null || endMs == null) return null;
    if (startMs < 0 || endMs <= startMs) return null;
    return SegmentInterval(
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: endMs),
    );
  }

  static final RegExp _introChapterRe = RegExp(
    r'\b(intro|introduction|introducción|introduccion|opening|opening credits|title sequence|theme|cabecera|op)\b',
    caseSensitive: false,
  );
  static final RegExp _outroChapterRe = RegExp(
    r'\b(outro|credits|end credits|closing|ending|créditos|creditos|créditos finales|creditos finales|ed)\b',
    caseSensitive: false,
  );

  /// Parses mpv's `chapter-list` JSON property into intro/outro segments when available.
  static EpisodeSegments parseEmbeddedChaptersJson(
    String rawJson, {
    Duration totalDuration = Duration.zero,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! List || decoded.isEmpty) return EpisodeSegments.empty;

      final chapters = <({String title, Duration time})>[];
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final title = (entry['title'] as String?)?.trim() ?? '';
        final timeSec = (entry['time'] as num?)?.toDouble();
        if (timeSec == null || timeSec < 0) continue;
        chapters.add((
          title: title,
          time: Duration(milliseconds: (timeSec * 1000).round()),
        ));
      }
      if (chapters.isEmpty) return EpisodeSegments.empty;

      SegmentInterval? intro;
      SegmentInterval? outro;

      for (var i = 0; i < chapters.length; i++) {
        final cur = chapters[i];
        final nextTime = (i + 1 < chapters.length)
            ? chapters[i + 1].time
            : (totalDuration > cur.time ? totalDuration : cur.time);

        if (intro == null &&
            cur.title.isNotEmpty &&
            _introChapterRe.hasMatch(cur.title) &&
            nextTime > cur.time) {
          final len = nextTime - cur.time;
          if (len >= const Duration(seconds: 5) &&
              len <= const Duration(seconds: 240)) {
            intro = SegmentInterval(start: cur.time, end: nextTime);
            continue;
          }
        }

        if (outro == null &&
            cur.title.isNotEmpty &&
            !_introChapterRe.hasMatch(cur.title) &&
            _outroChapterRe.hasMatch(cur.title)) {
          final end = nextTime > cur.time
              ? nextTime
              : cur.time + const Duration(seconds: 60);
          outro = SegmentInterval(start: cur.time, end: end);
        }
      }

      if (intro == null && outro == null) return EpisodeSegments.empty;
      return EpisodeSegments(intro: intro, outro: outro, source: 'chapters');
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/episode_segments_service.dart: swallowed error', e, st);
      return EpisodeSegments.empty;
    }
  }
}
