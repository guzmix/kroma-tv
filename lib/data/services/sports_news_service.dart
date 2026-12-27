import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/app_log.dart';
import '../models/sport_event.dart';
import '../models/sport_news_item.dart';
import 'sports_events_service.dart';

class EspnNewsFeedConfig {
  final String slug;
  final String categoryLabel;
  final SportKind sport;
  final int limit;

  const EspnNewsFeedConfig({
    required this.slug,
    required this.categoryLabel,
    required this.sport,
    required this.limit,
  });
}

class _CachedNewsBatch {
  final List<SportNewsItem> items;
  final DateTime fetchedAtUtc;

  const _CachedNewsBatch({
    required this.items,
    required this.fetchedAtUtc,
  });
}

/// Fetches daily visual Spanish sports news headlines with high-resolution
/// cover photography from ESPN's public localized news endpoints, with
/// stale-while-revalidate caching in memory and [SharedPreferences].
class SportsNewsService {
  static final http.Client _sharedClient = http.Client();

  static const Duration defaultCacheTtl = Duration(minutes: 15);
  static const Duration defaultDiskCacheMaxAge = Duration(minutes: 60);
  static const Duration defaultTimeout = Duration(seconds: 6);
  static const String diskCacheKey = 'kroma_sports_news_v1';
  static const int maxHeroItems = 8;

  static const List<EspnNewsFeedConfig> feeds = [
    EspnNewsFeedConfig(
      slug: 'soccer/esp.1',
      categoryLabel: 'LaLiga',
      sport: SportKind.football,
      limit: 5,
    ),
    EspnNewsFeedConfig(
      slug: 'soccer/uefa.champions',
      categoryLabel: 'Champions League',
      sport: SportKind.football,
      limit: 3,
    ),
    EspnNewsFeedConfig(
      slug: 'basketball/nba',
      categoryLabel: 'NBA',
      sport: SportKind.basketball,
      limit: 4,
    ),
    EspnNewsFeedConfig(
      slug: 'racing/f1',
      categoryLabel: 'Fórmula 1',
      sport: SportKind.motorsport,
      limit: 3,
    ),
    EspnNewsFeedConfig(
      slug: 'tennis/atp',
      categoryLabel: 'Tenis',
      sport: SportKind.tennis,
      limit: 3,
    ),
    EspnNewsFeedConfig(
      slug: 'football/nfl',
      categoryLabel: 'NFL',
      sport: SportKind.americanFootball,
      limit: 3,
    ),
  ];

  final http.Client? httpClient;
  final Duration cacheTtl;
  final Duration timeout;
  final DateTime Function() _clock;
  final bool enableDiskCache;

  _CachedNewsBatch? _memoryCache;
  Future<List<SportNewsItem>>? _inFlight;

  SportsNewsService({
    this.httpClient,
    this.cacheTtl = defaultCacheTtl,
    this.timeout = defaultTimeout,
    DateTime Function()? clock,
    this.enableDiskCache = true,
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  void clearCache() {
    _memoryCache = null;
  }

  /// Hydrates cached news items immediately for zero-flicker hero rendering.
  Future<List<SportNewsItem>> loadCachedNews() async {
    final nowUtc = _clock().toUtc();
    final mem = _memoryCache;
    if (mem != null &&
        nowUtc.difference(mem.fetchedAtUtc) < defaultDiskCacheMaxAge) {
      return mem.items;
    }
    if (!enableDiskCache) return const [];
    final disk = await _readDiskCache(nowUtc);
    if (disk != null) {
      _memoryCache = disk;
      return disk.items;
    }
    return const [];
  }

  /// Loads today's visual sports news headlines across major competitions.
  Future<List<SportNewsItem>> loadNews({bool forceRefresh = false}) async {
    final nowUtc = _clock().toUtc();
    final mem = _memoryCache;
    if (!forceRefresh &&
        mem != null &&
        nowUtc.difference(mem.fetchedAtUtc) < cacheTtl) {
      return mem.items;
    }

    if (!forceRefresh && _inFlight != null) {
      return _inFlight!;
    }

    final future = _fetchAllFeeds(nowUtc);
    _inFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    }
  }

  Future<List<SportNewsItem>> _fetchAllFeeds(DateTime nowUtc) async {
    final client = httpClient ?? _sharedClient;
    final perFeedResults = await Future.wait(
      feeds.map((cfg) => _fetchSingleFeed(client, cfg)),
    );

    final combined = <SportNewsItem>[];
    for (final list in perFeedResults) {
      combined.addAll(list);
    }

    final curated = curateHeroNews(combined, maxItems: maxHeroItems);
    if (curated.isNotEmpty) {
      _memoryCache = _CachedNewsBatch(items: curated, fetchedAtUtc: nowUtc);
      if (enableDiskCache) {
        unawaited(_writeDiskCache(curated, nowUtc));
      }
      return curated;
    }

    return _memoryCache?.items ?? const [];
  }

  Future<List<SportNewsItem>> _fetchSingleFeed(
    http.Client client,
    EspnNewsFeedConfig cfg,
  ) async {
    final uri = Uri.parse(
      'https://site.api.espn.com/apis/site/v2/sports/${cfg.slug}/news'
      '?lang=es&region=es&limit=${cfg.limit}',
    );
    try {
      final resp = await client
          .get(uri, headers: SportsEventsService.sportsHeaders)
          .timeout(timeout);
      if (resp.statusCode != 200) return const [];
      String body;
      try {
        body = utf8.decode(resp.bodyBytes, allowMalformed: false);
      } on FormatException {
        body = latin1.decode(resp.bodyBytes);
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return const [];
      return parseEspnNewsJson(
        decoded,
        sport: cfg.sport,
        categoryLabel: cfg.categoryLabel,
      );
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_news_service.dart: news feed failed (${cfg.slug})',
        e,
        st,
      );
      return const [];
    }
  }

  /// Parses an ESPN `site/v2/sports/{slug}/news` JSON response into visual
  /// [SportNewsItem] entries, selecting the highest-resolution landscape cover
  /// image available per article.
  static List<SportNewsItem> parseEspnNewsJson(
    Map<String, dynamic> payload, {
    required SportKind sport,
    required String categoryLabel,
  }) {
    final articles = payload['articles'];
    if (articles is! List) return const [];

    final results = <SportNewsItem>[];
    for (final raw in articles) {
      if (raw is! Map<String, dynamic>) continue;
      final rawHeadline = (raw['headline'] as String?) ?? '';
      final headline = SportsEventsService.sanitizeDisplayText(rawHeadline);
      if (headline.isEmpty) continue;

      final bestImage = _selectBestCoverImage(raw['images']);
      if (bestImage == null) continue;

      final rawDesc = (raw['description'] as String?) ?? '';
      final desc = SportsEventsService.sanitizeDisplayText(rawDesc);
      final publishedRaw =
          (raw['published'] as String?) ?? (raw['lastModified'] as String?);
      final publishedUtc = publishedRaw != null
          ? DateTime.tryParse(publishedRaw)?.toUtc()
          : null;

      final rawId = raw['dataSourceIdentifier']?.toString() ??
          raw['id']?.toString() ??
          '${sport.name}_${headline.hashCode}';

      results.add(
        SportNewsItem(
          id: rawId,
          headline: headline,
          description: desc.isNotEmpty ? desc : null,
          imageUrl: bestImage.url,
          imageWidth: bestImage.width,
          imageHeight: bestImage.height,
          sport: sport,
          categoryLabel: categoryLabel,
          sourceName: 'ESPN',
          publishedAtUtc: publishedUtc,
        ),
      );
    }
    return results;
  }

  /// Selects the sharpest wide landscape cover photograph from an ESPN
  /// article's `images` array. Rejects tiny or vertical thumbnails.
  static ({String url, int width, int height})? _selectBestCoverImage(
    Object? rawImages,
  ) {
    if (rawImages is! List || rawImages.isEmpty) return null;

    ({String url, int width, int height, int score})? best;
    for (final item in rawImages) {
      if (item is! Map<String, dynamic>) continue;
      final url = (item['url'] as String?)?.trim();
      if (url == null || url.isEmpty || !url.startsWith('http')) continue;

      final width = (item['width'] as num?)?.toInt() ?? 0;
      final height = (item['height'] as num?)?.toInt() ?? 0;
      final type = (item['type'] as String? ?? '').toLowerCase();

      // Skip clearly portrait or tiny images when dimensions are known.
      if (width > 0 && height > 0) {
        if (width < 480) continue;
        final aspect = width / height;
        if (aspect < 1.2) continue;
      }

      var score = width * (height > 0 ? height : 1);
      if (width >= 1000) score += 2000000;
      if (type == 'header') score += 1000000;

      if (best == null || score > best.score) {
        best = (url: url, width: width, height: height, score: score);
      }
    }

    if (best == null) return null;
    return (url: best.url, width: best.width, height: best.height);
  }

  /// Deduplicates, prioritizes high-resolution cover photography and fresh
  /// articles, and balances variety across sports so the hero carousel reads
  /// like a rich daily sports front page.
  static List<SportNewsItem> curateHeroNews(
    List<SportNewsItem> rawItems, {
    int maxItems = maxHeroItems,
  }) {
    if (rawItems.isEmpty) return const [];

    // Deduplicate by ID and normalized headline, keeping the sharper image.
    final byKey = <String, SportNewsItem>{};
    for (final item in rawItems) {
      final normTitle = SportsEventsService.normalizeSearchText(item.headline);
      final key = normTitle.isNotEmpty ? normTitle : item.id;
      final existing = byKey[key];
      if (existing == null || item.imageWidth > existing.imageWidth) {
        byKey[key] = item;
      }
    }

    final unique = byKey.values.toList();
    unique.sort((a, b) {
      // High-res (>=900px) editorial photography first so the hero looks crisp.
      final hiResCmp = (b.isHighResCover ? 1 : 0) - (a.isHighResCover ? 1 : 0);
      if (hiResCmp != 0) return hiResCmp;
      final aMs = a.publishedAtUtc?.millisecondsSinceEpoch ?? 0;
      final bMs = b.publishedAtUtc?.millisecondsSinceEpoch ?? 0;
      return bMs.compareTo(aMs);
    });

    // Round-robin pick across sports first so the carousel doesn't show 5
    // identical-sport stories back-to-back, then fill remaining slots.
    final buckets = <SportKind, List<SportNewsItem>>{};
    for (final item in unique) {
      buckets.putIfAbsent(item.sport, () => <SportNewsItem>[]).add(item);
    }

    final orderedSports = [
      SportKind.football,
      SportKind.basketball,
      SportKind.motorsport,
      SportKind.tennis,
      SportKind.americanFootball,
      SportKind.padel,
      SportKind.other,
    ];

    final curated = <SportNewsItem>[];
    var round = 0;
    while (curated.length < maxItems) {
      var addedThisRound = false;
      for (final sport in orderedSports) {
        final list = buckets[sport];
        if (list != null && round < list.length) {
          curated.add(list[round]);
          addedThisRound = true;
          if (curated.length >= maxItems) break;
        }
      }
      if (!addedThisRound) break;
      round++;
    }

    return List<SportNewsItem>.unmodifiable(curated);
  }

  Future<_CachedNewsBatch?> _readDiskCache(DateTime nowUtc) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(diskCacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final fetchedMs = decoded['fetchedUtcMs'] as int?;
      final rawItems = decoded['items'];
      if (fetchedMs == null || rawItems is! List) return null;

      final fetchedAtUtc =
          DateTime.fromMillisecondsSinceEpoch(fetchedMs, isUtc: true);
      if (nowUtc.difference(fetchedAtUtc) > defaultDiskCacheMaxAge) {
        return null;
      }

      final items = <SportNewsItem>[];
      for (final entry in rawItems) {
        if (entry is Map<String, dynamic>) {
          final parsed = SportNewsItem.fromCacheJson(entry);
          if (parsed != null) items.add(parsed);
        }
      }
      if (items.isEmpty) return null;
      return _CachedNewsBatch(items: items, fetchedAtUtc: fetchedAtUtc);
    } on MissingPluginException {
      return null;
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_news_service.dart: disk cache read failed',
        e,
        st,
      );
      return null;
    }
  }

  Future<void> _writeDiskCache(
    List<SportNewsItem> items,
    DateTime fetchedAtUtc,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode({
        'fetchedUtcMs': fetchedAtUtc.millisecondsSinceEpoch,
        'items': items.map((e) => e.toCacheJson()).toList(growable: false),
      });
      await prefs.setString(diskCacheKey, payload);
    } on MissingPluginException {
      // Ignore in unit tests without SharedPreferences mock.
    } catch (e, st) {
      AppLog.swallowed(
        'lib/data/services/sports_news_service.dart: disk cache write failed',
        e,
        st,
      );
    }
  }
}
