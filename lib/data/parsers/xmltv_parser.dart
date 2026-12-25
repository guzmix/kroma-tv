import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import '../../core/utils/app_log.dart';
import '../../core/utils/channel_name_normalizer.dart';
import '../../core/utils/epg_channel_matcher.dart';
import '../models/epg_program.dart';
import '../services/epg_http_client.dart';

class ParsedXmltvResult {
  final List<EpgProgram> programs;
  final Map<String, String> normalizedToChannelId;
  final bool sawTvRoot;

  const ParsedXmltvResult({
    required this.programs,
    required this.normalizedToChannelId,
    this.sawTvRoot = false,
  });
}

class XmltvParser {
  static const Duration keepPast = Duration(hours: 2);
  static const Duration keepFuture = Duration(days: 3);
  static const int defaultMaxDecompressedBytes = 250 * 1024 * 1024;

  /// Decompresses (if gzipped) and streams XMLTV events inside a background isolate.
  /// Keeps memory footprint low even for large multi-day European EPG files.
  static Future<ParsedXmltvResult> parseBytesAsync(
    Uint8List rawBytes, {
    int offsetMinutes = 0,
    List<EpgPlaylistChannelHint>? playlistChannels,
    DateTime? nowUtc,
  }) {
    final hints = playlistChannels;
    final clock = nowUtc?.toUtc().millisecondsSinceEpoch;
    return Isolate.run(
      () => parseByteStream(
        Stream<List<int>>.value(rawBytes),
        offsetMinutes: offsetMinutes,
        playlistChannels: hints,
        nowUtcMs: clock,
      ),
    );
  }

  static Future<ParsedXmltvResult> parseFileAsync(
    String path, {
    int offsetMinutes = 0,
    List<EpgPlaylistChannelHint>? playlistChannels,
    DateTime? nowUtc,
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
  }) {
    final hints = playlistChannels;
    final clock = nowUtc?.toUtc().millisecondsSinceEpoch;
    final cap = maxDecompressedBytes;
    return Isolate.run(
      () => parseFile(
        path,
        offsetMinutes: offsetMinutes,
        playlistChannels: hints,
        nowUtcMs: clock,
        maxDecompressedBytes: cap,
      ),
    );
  }

  /// Synchronous helper kept for small fixtures and existing unit tests.
  /// Production refresh uses [parseBytesAsync] / [parseFileAsync] streaming.
  static ParsedXmltvResult parseBytesSync(
    Uint8List rawBytes, {
    int offsetMinutes = 0,
    List<EpgPlaylistChannelHint>? playlistChannels,
    DateTime? nowUtc,
  }) {
    List<int> decodedBytes = rawBytes;
    if (EpgHttpClient.isGzipMagic(rawBytes)) {
      decodedBytes = GZipCodec().decode(rawBytes);
    }
    if (decodedBytes.length > defaultMaxDecompressedBytes) {
      throw Exception(
        'El XMLTV descomprimido supera el límite de $defaultMaxDecompressedBytes bytes.',
      );
    }
    final xmlString = utf8.decode(decodedBytes, allowMalformed: true);
    final consumer = _XmltvConsumer(
      offsetMinutes: offsetMinutes,
      playlistChannels: playlistChannels,
      nowUtcMs: (nowUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch,
    );
    for (final event in parseEvents(xmlString)) {
      consumer.add(event);
    }
    return consumer.finish();
  }

  static Future<ParsedXmltvResult> parseFile(
    String path, {
    int offsetMinutes = 0,
    List<EpgPlaylistChannelHint>? playlistChannels,
    int? nowUtcMs,
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
  }) async {
    final file = File(path);
    final raf = await file.open();
    List<int> magic;
    try {
      magic = await raf.read(2);
    } finally {
      await raf.close();
    }

    Stream<List<int>> bytes = file.openRead();
    if (EpgHttpClient.isGzipMagic(magic)) {
      bytes = bytes.transform(gzip.decoder);
    }
    bytes = _limitBytes(bytes, maxDecompressedBytes);
    return parseByteStream(
      bytes,
      offsetMinutes: offsetMinutes,
      playlistChannels: playlistChannels,
      nowUtcMs: nowUtcMs,
      alreadyDecoded: true,
      maxDecompressedBytes: maxDecompressedBytes,
    );
  }

  /// Streaming gzip-aware XMLTV parse. Does not build a DOM or hold the full
  /// uncompressed document as a single string.
  static Future<ParsedXmltvResult> parseByteStream(
    Stream<List<int>> rawBytes, {
    int offsetMinutes = 0,
    List<EpgPlaylistChannelHint>? playlistChannels,
    int? nowUtcMs,
    bool alreadyDecoded = false,
    int maxDecompressedBytes = defaultMaxDecompressedBytes,
  }) async {
    Stream<List<int>> bytes = rawBytes;
    if (!alreadyDecoded) {
      final peeked = await _peekAndReplay(rawBytes);
      bytes = peeked.stream;
      if (EpgHttpClient.isGzipMagic(peeked.header)) {
        bytes = bytes.transform(gzip.decoder);
      }
      bytes = _limitBytes(bytes, maxDecompressedBytes);
    }

    final consumer = _XmltvConsumer(
      offsetMinutes: offsetMinutes,
      playlistChannels: playlistChannels,
      nowUtcMs: nowUtcMs ?? DateTime.now().toUtc().millisecondsSinceEpoch,
    );

    try {
      await for (final batch in bytes.toXmlEvents(defaultEncoding: utf8)) {
        for (final event in batch) {
          consumer.add(event);
        }
      }
    } catch (e, st) {
      AppLog.swallowed('XMLTV streaming parse failed', e, st);
      rethrow;
    }
    return consumer.finish();
  }

  static Stream<List<int>> _limitBytes(
    Stream<List<int>> input,
    int maxBytes,
  ) async* {
    var total = 0;
    await for (final chunk in input) {
      total += chunk.length;
      if (total > maxBytes) {
        throw Exception(
          'El XMLTV descomprimido supera el límite de $maxBytes bytes.',
        );
      }
      yield chunk;
    }
  }

  static final RegExp _tzOffsetRegex = RegExp(r'^([+-])(\d{2}):?(\d{2})$');

  static int? _parseDigits(String s, int start, int length) {
    var acc = 0;
    for (var i = 0; i < length; i++) {
      final d = s.codeUnitAt(start + i) - 48;
      if (d < 0 || d > 9) return null;
      acc = acc * 10 + d;
    }
    return acc;
  }

  /// Parses XMLTV timestamps like `20261224124500 +0100` or `20261224124500`.
  /// Offset-less and `UTC`/`Z` values are treated as UTC. Returns epoch millis.
  static int? parseXmltvTimestamp(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.length < 12) return null;

    final year = _parseDigits(s, 0, 4);
    final month = _parseDigits(s, 4, 2);
    final day = _parseDigits(s, 6, 2);
    final hour = _parseDigits(s, 8, 2);
    final minute = _parseDigits(s, 10, 2);
    final second = s.length >= 14 ? (_parseDigits(s, 12, 2) ?? 0) : 0;

    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null) {
      return null;
    }

    var utcMs = DateTime.utc(year, month, day, hour, minute, second)
        .millisecondsSinceEpoch;

    if (s.length > 14) {
      final rest = s.substring(14).trim();
      if (rest.isEmpty ||
          rest.toUpperCase() == 'UTC' ||
          rest.toUpperCase() == 'Z') {
        return utcMs;
      }

      final tzMatch = _tzOffsetRegex.firstMatch(rest);
      if (tzMatch != null) {
        final sign = tzMatch.group(1) == '+' ? 1 : -1;
        final tzH = _parseDigits(tzMatch.group(2)!, 0, 2) ?? 0;
        final tzM = _parseDigits(tzMatch.group(3)!, 0, 2) ?? 0;
        final offsetMs = (tzH * 60 + tzM) * 60000;
        utcMs = sign > 0 ? utcMs - offsetMs : utcMs + offsetMs;
      }
    }

    return utcMs;
  }

  /// Converts an XMLTV timestamp to the device local timezone.
  static DateTime? parseXmltvTimestampToLocal(String? raw) {
    final ms = parseXmltvTimestamp(raw);
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
  }

  static Future<({List<int> header, Stream<List<int>> stream})> _peekAndReplay(
    Stream<List<int>> input,
  ) async {
    final iterator = StreamIterator(input);
    final buffered = <List<int>>[];
    final header = <int>[];
    while (header.length < 2 && await iterator.moveNext()) {
      buffered.add(iterator.current);
      header.addAll(iterator.current);
    }

    Stream<List<int>> replay() async* {
      for (final chunk in buffered) {
        yield chunk;
      }
      while (await iterator.moveNext()) {
        yield iterator.current;
      }
    }

    return (header: header, stream: replay());
  }
}

class _XmltvConsumer {
  final int offsetMinutes;
  final List<EpgPlaylistChannelHint>? playlistChannels;
  final int nowUtcMs;

  final Map<String, String> normalizedToChannelId = {};
  final Map<String, String> channelPrimaryNorm = {};
  final Map<String, List<String>> channelDisplayNames = {};
  final Set<String> keptXmltvChannelIds = {};
  final List<EpgProgram> programs = [];

  late final int minEndMs;
  late final int maxStartMs;
  late final int offsetMs;
  late final bool filterPlaylist;
  late final Set<String> exactTvgIds;
  late final Set<String> normalizedTvgIds;
  late final Set<String> normalizedDisplayNames;
  late final Set<String> legacyKeys;

  bool sawTvRoot = false;
  String? currentChannelId;
  bool inDisplayName = false;
  final StringBuffer textBuffer = StringBuffer();

  bool inProgramme = false;
  bool skipProgramme = false;
  String? progChannelId;
  int? progStartMs;
  int? progEndMs;
  String? progTitle;
  String? progDesc;
  String? progCategory;
  String? activeProgTag;

  _XmltvConsumer({
    required this.offsetMinutes,
    required this.playlistChannels,
    required this.nowUtcMs,
  }) {
    minEndMs = nowUtcMs - XmltvParser.keepPast.inMilliseconds;
    maxStartMs = nowUtcMs + XmltvParser.keepFuture.inMilliseconds;
    offsetMs = offsetMinutes * 60 * 1000;
    filterPlaylist = playlistChannels != null && playlistChannels!.isNotEmpty;
    exactTvgIds = {};
    normalizedTvgIds = {};
    normalizedDisplayNames = {};
    legacyKeys = {};
    if (filterPlaylist) {
      for (final hint in playlistChannels!) {
        final tvg = hint.tvgId?.trim();
        if (tvg != null && tvg.isNotEmpty) {
          exactTvgIds.add(tvg);
          final n = EpgChannelMatcher.normalize(tvg);
          if (n.isNotEmpty) normalizedTvgIds.add(n);
          final legacy = ChannelNameNormalizer.normalize(tvg);
          if (legacy.isNotEmpty) legacyKeys.add(legacy);
        }
        final display = hint.displayName.trim();
        if (display.isNotEmpty) {
          final n = EpgChannelMatcher.normalize(display);
          if (n.isNotEmpty) normalizedDisplayNames.add(n);
          final legacy = ChannelNameNormalizer.normalize(display);
          if (legacy.isNotEmpty) legacyKeys.add(legacy);
        }
      }
    }
  }

  void add(XmlEvent event) {
    if (event is XmlStartElementEvent) {
      _onStart(event);
    } else if (event is XmlTextEvent) {
      if (inDisplayName || activeProgTag != null) {
        textBuffer.write(event.value);
      }
    } else if (event is XmlCDATAEvent) {
      if (inDisplayName || activeProgTag != null) {
        textBuffer.write(event.value);
      }
    } else if (event is XmlEndElementEvent) {
      _onEnd(event);
    }
  }

  void _onStart(XmlStartElementEvent event) {
    final name = event.name;
    if (name == 'tv') {
      sawTvRoot = true;
    } else if (name == 'channel') {
      currentChannelId = _attrValue(event, 'id');
      if (currentChannelId != null && currentChannelId!.isNotEmpty) {
        channelDisplayNames.putIfAbsent(currentChannelId!, () => <String>[]);
        _indexChannelId(currentChannelId!);
      }
    } else if (currentChannelId != null && name == 'display-name') {
      inDisplayName = true;
      textBuffer.clear();
    } else if (name == 'programme') {
      final ch = _attrValue(event, 'channel');
      final startRaw = _attrValue(event, 'start');
      final stopRaw = _attrValue(event, 'stop');
      final sMs = XmltvParser.parseXmltvTimestamp(startRaw);
      final eMs = XmltvParser.parseXmltvTimestamp(stopRaw);

      inProgramme = false;
      skipProgramme = true;
      if (ch != null && sMs != null && eMs != null) {
        final adjStart = sMs + offsetMs;
        final adjEnd = eMs + offsetMs;
        final inWindow =
            adjEnd >= minEndMs && adjStart <= maxStartMs && adjEnd > adjStart;
        final channelOk = _keepProgrammeChannel(ch);
        if (inWindow && channelOk) {
          inProgramme = true;
          skipProgramme = false;
          progChannelId = ch;
          progStartMs = adjStart;
          progEndMs = adjEnd;
          progTitle = null;
          progDesc = null;
          progCategory = null;
          activeProgTag = null;
        }
      }
    } else if (inProgramme &&
        (name == 'title' || name == 'desc' || name == 'category')) {
      activeProgTag = name;
      textBuffer.clear();
    }
  }

  void _onEnd(XmlEndElementEvent event) {
    final name = event.name;
    if (name == 'display-name' && inDisplayName) {
      inDisplayName = false;
      final txt = textBuffer.toString().trim();
      final cid = currentChannelId;
      if (txt.isNotEmpty && cid != null) {
        channelDisplayNames.putIfAbsent(cid, () => <String>[]).add(txt);
        _indexDisplayName(cid, txt);
      }
      textBuffer.clear();
    } else if (name == 'channel') {
      final cid = currentChannelId;
      if (cid != null) {
        _finalizeChannelKeep(cid);
      }
      currentChannelId = null;
      inDisplayName = false;
    } else if (inProgramme && activeProgTag == name) {
      final txt = textBuffer.toString().trim();
      if (txt.isNotEmpty) {
        if (name == 'title' && progTitle == null) {
          progTitle = txt;
        } else if (name == 'desc' && progDesc == null) {
          progDesc = txt;
        } else if (name == 'category' && progCategory == null) {
          progCategory = txt;
        }
      }
      activeProgTag = null;
      textBuffer.clear();
    } else if (name == 'programme') {
      if (inProgramme &&
          progChannelId != null &&
          progTitle != null &&
          progTitle!.isNotEmpty &&
          progStartMs != null &&
          progEndMs != null) {
        final normKey =
            channelPrimaryNorm[progChannelId] ??
            ChannelNameNormalizer.normalize(progChannelId!);
        programs.add(
          EpgProgram(
            epgChannelId: progChannelId!,
            normalizedChannelKey: normKey,
            title: progTitle!,
            description: progDesc,
            category: progCategory,
            startUtcMs: progStartMs!,
            endUtcMs: progEndMs!,
          ),
        );
      }
      inProgramme = false;
      skipProgramme = false;
      progChannelId = null;
      activeProgTag = null;
    }
  }

  void _indexChannelId(String channelId) {
    final light = EpgChannelMatcher.normalize(channelId);
    if (light.isNotEmpty) {
      normalizedToChannelId.putIfAbsent(light, () => channelId);
    }
    final legacy = ChannelNameNormalizer.normalize(channelId);
    if (legacy.isNotEmpty) {
      normalizedToChannelId.putIfAbsent(legacy, () => channelId);
      channelPrimaryNorm.putIfAbsent(channelId, () => legacy);
    }
  }

  void _indexDisplayName(String channelId, String displayName) {
    final light = EpgChannelMatcher.normalize(displayName);
    if (light.isNotEmpty) {
      normalizedToChannelId.putIfAbsent(light, () => channelId);
    }
    final legacy = ChannelNameNormalizer.normalize(displayName);
    if (legacy.isNotEmpty) {
      normalizedToChannelId.putIfAbsent(legacy, () => channelId);
      channelPrimaryNorm[channelId] = legacy;
    }
  }

  void _finalizeChannelKeep(String channelId) {
    if (!filterPlaylist) {
      keptXmltvChannelIds.add(channelId);
      return;
    }
    final names = channelDisplayNames[channelId] ?? const <String>[];
    if (EpgChannelMatcher.xmltvChannelMatchesPlaylist(
      channelId: channelId,
      displayNames: names,
      exactTvgIds: exactTvgIds,
      normalizedTvgIds: normalizedTvgIds,
      normalizedDisplayNames: normalizedDisplayNames,
      legacyKeys: legacyKeys,
    )) {
      keptXmltvChannelIds.add(channelId);
    }
  }

  bool _keepProgrammeChannel(String channelId) {
    if (!filterPlaylist) return true;
    if (keptXmltvChannelIds.contains(channelId)) return true;
    // Programme may appear before its <channel> block; match the id directly.
    if (exactTvgIds.contains(channelId)) return true;
    final light = EpgChannelMatcher.normalize(channelId);
    if (light.isNotEmpty &&
        (normalizedTvgIds.contains(light) ||
            normalizedDisplayNames.contains(light))) {
      return true;
    }
    final legacy = ChannelNameNormalizer.normalize(channelId);
    return legacy.isNotEmpty && legacyKeys.contains(legacy);
  }

  ParsedXmltvResult finish() {
    if (!sawTvRoot) {
      throw Exception(
        'La respuesta EPG no es XMLTV válido (falta el elemento raíz <tv>).',
      );
    }
    return ParsedXmltvResult(
      programs: programs,
      normalizedToChannelId: normalizedToChannelId,
      sawTvRoot: sawTvRoot,
    );
  }

  static String? _attrValue(XmlStartElementEvent event, String name) {
    for (final a in event.attributes) {
      if (a.name == name) return a.value;
    }
    return null;
  }
}
