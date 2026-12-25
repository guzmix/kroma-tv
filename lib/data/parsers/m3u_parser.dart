import 'dart:convert';
import 'dart:isolate';

import '../../core/utils/channel_name_normalizer.dart';
import '../models/channel.dart';
import '../models/vod_item.dart';
import '../services/vod_taxonomy.dart';

class ParsedM3uResult {
  final List<Channel> channels;
  final List<VodItem> vodItems;
  final List<String> detectedEpgUrls;

  const ParsedM3uResult({
    required this.channels,
    required this.vodItems,
    required this.detectedEpgUrls,
  });
}

class VodClassification {
  final MediaContentType contentType;
  final String cleanTitle;
  final String? seriesName;
  final int? seasonNumber;
  final int? episodeNumber;
  final int? year;
  final double? inlineRating;

  const VodClassification({
    required this.contentType,
    required this.cleanTitle,
    this.seriesName,
    this.seasonNumber,
    this.episodeNumber,
    this.year,
    this.inlineRating,
  });
}

class M3uParser {
  static final RegExp _attrRegex = RegExp(
    r'([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|([^\s,]*))',
  );

  // Episode detectors: S01 E02, S01E02, T01 E02, 1x02, Temporada 1 Episodio 2, Cap 04
  static final RegExp _epSeRegex = RegExp(
    r'\b[ST](\d{1,2})\s*[-._ ]?\s*[ExX](\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _epXRegex = RegExp(r'\b(\d{1,2})x(\d{1,3})\b', caseSensitive: false);
  static final RegExp _epWordRegex = RegExp(
    r'\b(?:temporada|season|temp\.?)\s*(\d{1,2})\s*[-:,]?\s*(?:episodio|episode|cap[ií]tulo|cap\.?|ep\.?)\s*(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _epSingleRegex = RegExp(
    r'\b(?:episodio|episode|cap[ií]tulo|cap\.?|ep\.?)\s*(\d{1,3})\b',
    caseSensitive: false,
  );

  // File extension & URL path VOD signals
  static final RegExp _vodFileExtRegex = RegExp(
    r'\.(mp4|mkv|avi|mov|m4v|wmv|webm|flv)(\?|$)',
    caseSensitive: false,
  );
  static final RegExp _movieGroupRegex = RegExp(
    r'\b(vod|pel[ií]culas?|pelis|movies?|films?|estrenos\s*vod|cine\s*vod|4k\s*vod|4k\s*movies?|cinema\s*vod)\b',
    caseSensitive: false,
  );
  static final RegExp _seriesGroupRegex = RegExp(
    r'\b(series?|vod\s*series?|tv\s*shows?|novelas|miniseries|anime\s*vod)\b',
    caseSensitive: false,
  );

  // Inline rating & year extraction from IPTV VOD titles
  static final RegExp _yearRegex = RegExp(r'(?:\(|\[|\b)(19\d{2}|20[0-3]\d)(?:\)|\]|\b)');
  static final RegExp _inlineRatingRegex = RegExp(
    r'(?:(?:★|⭐)\s*|imdb\s*[: ]?|rating\s*[: ]?|\[|\()(\d(?:\.\d)?|10(?:\.0)?)(?:\s*/\s*10|\]|\))?',
    caseSensitive: false,
  );
  static final RegExp _prefixTagRegex = RegExp(
    r'^(?:(?:ES|ESP|LAT|LATINO|CAST|CASTELLANO|EN|ENG|US|UK|FR|DE|IT|PT|VOSE|SUB|DUAL|MULTI|4K|UHD|FHD|HD|SD|VOD|TOP|ESTRENO)\s*[\|\-:\]]\s*)+',
    caseSensitive: false,
  );
  static final RegExp _noiseBracketRegex = RegExp(
    r'[\(\[](?:4k|uhd|fhd|hd|sd|1080p|720p|2160p|hevc|h265|hdr|dv|dual|vose|castellano|latino|español|espanol|sub|es|en|cam|ts|hdrip|bluray|web-dl)[^\)\]]*[\)\]]',
    caseSensitive: false,
  );

  static final RegExp _trailingYearBracketRegex = RegExp(
    r'[\(\[]\s*(?:19\d{2}|20[0-3]\d)\s*[\)\]]',
  );
  static final RegExp _starRatingRegex = RegExp(
    r'(?:★|⭐)\s*\d(?:\.\d)?(?:/10)?',
  );
  static final RegExp _bracketDecimalRatingRegex = RegExp(r'\[\s*\d\.\d\s*\]');
  static final RegExp _trailingTitlePunctRegex = RegExp(r'[\|\-:\s]+$');
  static final RegExp _multiSpaceRegex = RegExp(r'\s{2,}');

  /// Decodes UTF-8 bytes and parses an M3U/M3U8 playlist completely off the UI isolate.
  static Future<ParsedM3uResult> parseBytesAsync(
    List<int> rawBytes, {
    required int playlistId,
    String? defaultUserAgent,
  }) {
    return Isolate.run(() {
      final content = utf8.decode(rawBytes, allowMalformed: true);
      return parseSync(
        content,
        playlistId: playlistId,
        defaultUserAgent: defaultUserAgent,
      );
    });
  }

  /// Parses an M3U/M3U8 string in a background isolate and classifies Live TV, Movies, and Series.
  static Future<ParsedM3uResult> parseAsync(
    String content, {
    required int playlistId,
    String? defaultUserAgent,
  }) {
    return Isolate.run(
      () => parseSync(
        content,
        playlistId: playlistId,
        defaultUserAgent: defaultUserAgent,
      ),
    );
  }

  static ParsedM3uResult parseSync(
    String content, {
    required int playlistId,
    String? defaultUserAgent,
  }) {
    final channels = <Channel>[];
    final vodItems = <VodItem>[];
    final detectedEpgUrls = <String>[];

    final lines = const LineSplitter().convert(content);

    String? pendingName;
    String? pendingTvgId;
    String? pendingTvgName;
    String? pendingLogo;
    String? pendingGroup;
    int? pendingChNo;
    double? pendingAttrRating;
    String? pendingUserAgent;
    String? pendingReferrer;

    var autoNumber = 1;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTM3U')) {
        for (final match in _attrRegex.allMatches(line)) {
          final key = match.group(1)?.toLowerCase() ?? '';
          final val = (match.group(2) ?? match.group(3) ?? '').trim();
          if ((key == 'url-tvg' || key == 'x-tvg-url' || key == 'tvg-url') &&
              val.isNotEmpty) {
            for (final u in val.split(',')) {
              final clean = u.trim();
              if (clean.startsWith('http://') || clean.startsWith('https://')) {
                if (!detectedEpgUrls.contains(clean)) {
                  detectedEpgUrls.add(clean);
                }
              }
            }
          }
        }
        continue;
      }

      if (line.startsWith('#EXTINF:')) {
        pendingTvgId = null;
        pendingTvgName = null;
        pendingLogo = null;
        pendingGroup = null;
        pendingChNo = null;
        pendingAttrRating = null;
        pendingUserAgent = null;
        pendingReferrer = null;

        final commaIdx = _findTitleCommaIndex(line);
        final headerPart =
            commaIdx > 0 ? line.substring(8, commaIdx) : line.substring(8);
        final rawTitle = commaIdx > 0 ? line.substring(commaIdx + 1).trim() : '';

        for (final match in _attrRegex.allMatches(headerPart)) {
          final key = match.group(1)?.toLowerCase() ?? '';
          final val = (match.group(2) ?? match.group(3) ?? '').trim();
          if (val.isEmpty) continue;
          switch (key) {
            case 'tvg-id':
            case 'channel-id':
              pendingTvgId = val;
            case 'tvg-name':
              pendingTvgName = val;
            case 'tvg-logo':
              pendingLogo = val;
            case 'group-title':
              pendingGroup = _pickPrimaryGroup(val);
            case 'tvg-chno':
            case 'chno':
              pendingChNo = int.tryParse(val);
            case 'rating':
            case 'tvg-rating':
            case 'imdb':
            case 'imdb-rating':
            case 'score':
              pendingAttrRating = _parseScore(val);
            case 'http-user-agent':
              pendingUserAgent = val;
            case 'http-referrer':
              pendingReferrer = val;
          }
        }

        final displayName = rawTitle.isNotEmpty
            ? ChannelNameNormalizer.cleanDisplayName(rawTitle)
            : (pendingTvgName ?? 'Canal $autoNumber');
        pendingName = displayName;
        continue;
      }

      if (line.startsWith('#EXTGRP:')) {
        final grp = line.substring(8).trim();
        if (grp.isNotEmpty) {
          pendingGroup = _pickPrimaryGroup(grp);
        }
        continue;
      }

      if (line.startsWith('#EXTVLCOPT:')) {
        final opt = line.substring(11).trim();
        final eq = opt.indexOf('=');
        if (eq > 0) {
          final key = opt.substring(0, eq).trim().toLowerCase();
          final val = opt.substring(eq + 1).trim();
          if (key == 'http-user-agent' && val.isNotEmpty) {
            pendingUserAgent = val;
          } else if (key == 'http-referrer' && val.isNotEmpty) {
            pendingReferrer = val;
          }
        }
        continue;
      }

      if (line.startsWith('#')) {
        continue;
      }

      if (_looksLikeStreamUrl(line)) {
        final name = pendingName ?? 'Canal $autoNumber';
        final group = (pendingGroup != null && pendingGroup.isNotEmpty)
            ? pendingGroup
            : 'General';

        final classification = classifyEntry(
          name: name,
          group: group,
          streamUrl: line,
          tvgId: pendingTvgId,
          attrRating: pendingAttrRating,
        );

        if (classification.contentType == MediaContentType.live) {
          final normSource =
              (pendingTvgName != null && pendingTvgName.isNotEmpty)
                  ? pendingTvgName
                  : name;
          channels.add(
            Channel(
              playlistId: playlistId,
              channelNumber: pendingChNo ?? autoNumber,
              name: name,
              normalizedName: ChannelNameNormalizer.normalize(normSource),
              streamUrl: line,
              logoUrl: pendingLogo,
              groupName: group,
              tvgId: pendingTvgId,
              tvgName: pendingTvgName,
              userAgent: pendingUserAgent ?? defaultUserAgent,
              referrer: pendingReferrer,
            ),
          );
          autoNumber++;
        } else {
          final clean = classification.cleanTitle;
          final seriesName = classification.seriesName;
          final normKey = ChannelNameNormalizer.normalize(seriesName ?? clean);
          final score = pendingAttrRating ?? classification.inlineRating;
          final cleanGroup = VodTaxonomy.repairMojibake(group);
          final platform = VodTaxonomy.extractPlatform(cleanGroup);
          final canonicalGenre = VodTaxonomy.extractCanonicalGenre(cleanGroup);
          final rankScore = VodTaxonomy.computeRankScore(
            cleanTitle: seriesName ?? clean,
            rawGroup: cleanGroup,
            normalizedTitle: normKey,
            tmdbRating: score,
            year: classification.year,
            hasPoster: pendingLogo != null && pendingLogo.startsWith('http'),
          );
          vodItems.add(
            VodItem(
              playlistId: playlistId,
              contentType: classification.contentType,
              title: name,
              cleanTitle: clean,
              normalizedTitle: normKey.isNotEmpty ? normKey : clean.toLowerCase(),
              groupName: cleanGroup,
              platform: platform,
              canonicalGenre: canonicalGenre,
              streamUrl: line,
              posterUrl: pendingLogo,
              year: classification.year,
              rating: score,
              ratingSource: score != null ? 'M3U' : null,
              tmdbRating: score,
              rankScore: rankScore,
              seriesName: seriesName,
              seasonNumber: classification.seasonNumber,
              episodeNumber: classification.episodeNumber,
              userAgent: pendingUserAgent ?? defaultUserAgent,
              referrer: pendingReferrer,
            ),
          );
        }

        pendingName = null;
        pendingTvgId = null;
        pendingTvgName = null;
        pendingLogo = null;
        pendingGroup = null;
        pendingChNo = null;
        pendingAttrRating = null;
        pendingUserAgent = null;
        pendingReferrer = null;
      }
    }

    return ParsedM3uResult(
      channels: channels,
      vodItems: vodItems,
      detectedEpgUrls: detectedEpgUrls,
    );
  }

  /// Classifies an M3U item into Live TV, Movie, or Series episode, and extracts
  /// clean title, series name, season/episode numbers, release year, and inline rating.
  static VodClassification classifyEntry({
    required String name,
    required String group,
    required String streamUrl,
    String? tvgId,
    double? attrRating,
  }) {
    final lowerUrl = streamUrl.toLowerCase();
    final hasVodExt = _vodFileExtRegex.hasMatch(lowerUrl);
    final isSeriesUrl = lowerUrl.contains('/series/');
    final isMovieUrl = lowerUrl.contains('/movie/');
    final hasLiveHint =
        lowerUrl.contains('/live/') || lowerUrl.endsWith('.ts') || lowerUrl.endsWith('.m3u8');

    // 1. Check Series episode patterns in title
    int? season;
    int? episode;
    RegExpMatch? epMatch = _epSeRegex.firstMatch(name);
    if (epMatch != null) {
      season = int.tryParse(epMatch.group(1) ?? '');
      episode = int.tryParse(epMatch.group(2) ?? '');
    } else {
      epMatch = _epXRegex.firstMatch(name);
      if (epMatch != null) {
        season = int.tryParse(epMatch.group(1) ?? '');
        episode = int.tryParse(epMatch.group(2) ?? '');
      } else {
        epMatch = _epWordRegex.firstMatch(name);
        if (epMatch != null) {
          season = int.tryParse(epMatch.group(1) ?? '');
          episode = int.tryParse(epMatch.group(2) ?? '');
        } else {
          epMatch = _epSingleRegex.firstMatch(name);
          if (epMatch != null) {
            season = 1;
            episode = int.tryParse(epMatch.group(1) ?? '');
          }
        }
      }
    }

    final isSeries = isSeriesUrl ||
        epMatch != null ||
        (hasVodExt && _seriesGroupRegex.hasMatch(group));

    if (isSeries) {
      var rawSeries = epMatch != null ? name.substring(0, epMatch.start) : name;
      final year = _extractYear(name);
      final inlineRating = attrRating ?? _extractInlineRating(name);
      rawSeries = _cleanVodTitle(rawSeries);
      if (rawSeries.isEmpty) rawSeries = _cleanVodTitle(name);
      return VodClassification(
        contentType: MediaContentType.series,
        cleanTitle: _cleanVodTitle(name),
        seriesName: rawSeries,
        seasonNumber: season ?? 1,
        episodeNumber: episode ?? 1,
        year: year,
        inlineRating: inlineRating,
      );
    }

    // 2. Check Movie signals (URL /movie/, file extension .mkv/.mp4, or explicit VOD group without live stream hints)
    final hasExplicitVodGroup = _movieGroupRegex.hasMatch(group);
    final hasTvgId = tvgId != null && tvgId.trim().isNotEmpty;
    final isMovie = isMovieUrl ||
        hasVodExt ||
        (hasExplicitVodGroup && !hasLiveHint && !hasTvgId);

    if (isMovie) {
      final year = _extractYear(name);
      final inlineRating = attrRating ?? _extractInlineRating(name);
      return VodClassification(
        contentType: MediaContentType.movie,
        cleanTitle: _cleanVodTitle(name),
        year: year,
        inlineRating: inlineRating,
      );
    }

    // 3. Default: Live TV channel
    return VodClassification(
      contentType: MediaContentType.live,
      cleanTitle: name,
    );
  }

  static int? _extractYear(String title) {
    final matches = _yearRegex.allMatches(title).toList();
    if (matches.isEmpty) return null;
    // Prefer the last 4-digit year (e.g. "2001: A Space Odyssey (1968)" -> 1968)
    for (var i = matches.length - 1; i >= 0; i--) {
      final y = int.tryParse(matches[i].group(1) ?? '');
      if (y != null && y >= 1920 && y <= 2030) return y;
    }
    return null;
  }

  static double? _extractInlineRating(String title) {
    // Only extract explicit rating indicators (★, ⭐, IMDb, /10, or [7.8]) to avoid mistaking numbers
    for (final m in _inlineRatingRegex.allMatches(title)) {
      final full = m.group(0) ?? '';
      final hasExplicitMarker = full.contains('★') ||
          full.contains('⭐') ||
          full.toLowerCase().contains('imdb') ||
          full.toLowerCase().contains('rating') ||
          full.contains('/10') ||
          (full.startsWith('[') && full.contains('.'));
      if (!hasExplicitMarker) continue;
      final parsed = _parseScore(m.group(1) ?? '');
      if (parsed != null) return parsed;
    }
    return null;
  }

  static double? _parseScore(String raw) {
    final val = double.tryParse(raw.replaceAll(',', '.').trim());
    if (val == null || val <= 0 || val > 10) return null;
    return double.parse(val.toStringAsFixed(1));
  }

  static String _cleanVodTitle(String raw) {
    var s = raw.trim();
    s = s.replaceAll(_prefixTagRegex, '');
    s = s.replaceAll(_noiseBracketRegex, ' ');
    // Strip trailing year in parentheses and inline rating tags for cleaner display & IMDb search
    s = s.replaceAll(_trailingYearBracketRegex, ' ');
    s = s.replaceAll(_starRatingRegex, ' ');
    s = s.replaceAll(_bracketDecimalRatingRegex, ' ');
    s = s.replaceAll(_trailingTitlePunctRegex, '');
    s = s.replaceAll(_multiSpaceRegex, ' ').trim();
    return s.isEmpty ? raw.trim() : s;
  }

  static int _findTitleCommaIndex(String line) {
    var inQuotes = false;
    for (var i = line.length - 1; i >= 0; i--) {
      final code = line.codeUnitAt(i);
      if (code == 34) {
        inQuotes = !inQuotes;
      } else if (code == 44 && !inQuotes) {
        return i;
      }
    }
    return -1;
  }

  static String _pickPrimaryGroup(String rawGroup) {
    final clean = rawGroup.trim();
    if (!clean.contains(';')) return clean;
    final parts = clean
        .split(';')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'General';
    for (final p in parts) {
      if (p.toLowerCase() != 'public' && p.toLowerCase() != 'undefined') {
        return p;
      }
    }
    return parts.first;
  }

  static bool _looksLikeStreamUrl(String line) {
    final lower = line.toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('rtmp://') ||
        lower.startsWith('rtsp://') ||
        lower.startsWith('udp://') ||
        lower.startsWith('rtp://') ||
        lower.startsWith('mms://');
  }
}
