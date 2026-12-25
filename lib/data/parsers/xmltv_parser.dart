import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import '../../core/utils/channel_name_normalizer.dart';
import '../models/epg_program.dart';

class ParsedXmltvResult {
  final List<EpgProgram> programs;
  final Map<String, String> normalizedToChannelId;

  const ParsedXmltvResult({
    required this.programs,
    required this.normalizedToChannelId,
  });
}

class XmltvParser {
  /// Decompresses (if gzipped) and streams XMLTV events inside a background isolate.
  /// Keeps memory footprint low even for large multi-day European EPG files.
  static Future<ParsedXmltvResult> parseBytesAsync(
    Uint8List rawBytes, {
    int offsetMinutes = 0,
  }) {
    return Isolate.run(
      () => parseBytesSync(rawBytes, offsetMinutes: offsetMinutes),
    );
  }

  static ParsedXmltvResult parseBytesSync(
    Uint8List rawBytes, {
    int offsetMinutes = 0,
  }) {
    List<int> decodedBytes = rawBytes;
    // Detect gzip magic bytes 0x1F 0x8B
    if (rawBytes.length >= 2 && rawBytes[0] == 0x1F && rawBytes[1] == 0x8B) {
      decodedBytes = GZipCodec().decode(rawBytes);
    }

    final xmlString = utf8.decode(decodedBytes, allowMalformed: true);
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final minKeepMs = nowUtcMs - const Duration(hours: 4).inMilliseconds;
    final maxKeepMs = nowUtcMs + const Duration(hours: 60).inMilliseconds;
    final offsetMs = offsetMinutes * 60 * 1000;

    final channelPrimaryNorm = <String, String>{};
    final normalizedToChannelId = <String, String>{};
    final programs = <EpgProgram>[];

    String? currentChannelId;
    bool inDisplayName = false;
    final textBuffer = StringBuffer();

    bool inProgramme = false;
    String? progChannelId;
    int? progStartMs;
    int? progEndMs;
    String? progTitle;
    String? progDesc;
    String? progCategory;
    String? activeProgTag;

    for (final event in parseEvents(xmlString)) {
      if (event is XmlStartElementEvent) {
        final name = event.name;
        if (name == 'channel') {
          currentChannelId = _attrValue(event, 'id');
          if (currentChannelId != null && currentChannelId.isNotEmpty) {
            final normId = ChannelNameNormalizer.normalize(currentChannelId);
            if (normId.isNotEmpty) {
              normalizedToChannelId.putIfAbsent(normId, () => currentChannelId!);
              channelPrimaryNorm.putIfAbsent(currentChannelId, () => normId);
            }
          }
        } else if (currentChannelId != null && name == 'display-name') {
          inDisplayName = true;
          textBuffer.clear();
        } else if (name == 'programme') {
          final ch = _attrValue(event, 'channel');
          final startRaw = _attrValue(event, 'start');
          final stopRaw = _attrValue(event, 'stop');
          final sMs = _parseXmltvTimestamp(startRaw);
          final eMs = _parseXmltvTimestamp(stopRaw);

          if (ch != null && sMs != null && eMs != null) {
            final adjStart = sMs + offsetMs;
            final adjEnd = eMs + offsetMs;
            // Filter strictly to relevant rolling window to keep SQLite blazingly fast
            if (adjEnd >= minKeepMs && adjStart <= maxKeepMs && adjEnd > adjStart) {
              inProgramme = true;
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
      } else if (event is XmlTextEvent) {
        if (inDisplayName || activeProgTag != null) {
          textBuffer.write(event.value);
        }
      } else if (event is XmlCDATAEvent) {
        if (inDisplayName || activeProgTag != null) {
          textBuffer.write(event.value);
        }
      } else if (event is XmlEndElementEvent) {
        final name = event.name;
        if (name == 'display-name' && inDisplayName) {
          inDisplayName = false;
          final txt = textBuffer.toString().trim();
          final cid = currentChannelId;
          if (txt.isNotEmpty && cid != null) {
            final norm = ChannelNameNormalizer.normalize(txt);
            if (norm.isNotEmpty) {
              normalizedToChannelId.putIfAbsent(norm, () => cid);
              // Prefer human display-name normalization as canonical channel key
              channelPrimaryNorm[cid] = norm;
            }
          }
          textBuffer.clear();
        } else if (name == 'channel') {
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
        } else if (name == 'programme' && inProgramme) {
          if (progChannelId != null &&
              progTitle != null &&
              progTitle.isNotEmpty &&
              progStartMs != null &&
              progEndMs != null) {
            final normKey = channelPrimaryNorm[progChannelId] ??
                ChannelNameNormalizer.normalize(progChannelId);
            programs.add(
              EpgProgram(
                epgChannelId: progChannelId,
                normalizedChannelKey: normKey,
                title: progTitle,
                description: progDesc,
                category: progCategory,
                startUtcMs: progStartMs,
                endUtcMs: progEndMs,
              ),
            );
          }
          inProgramme = false;
          progChannelId = null;
          activeProgTag = null;
        }
      }
    }

    return ParsedXmltvResult(
      programs: programs,
      normalizedToChannelId: normalizedToChannelId,
    );
  }

  static String? _attrValue(XmlStartElementEvent event, String name) {
    for (final a in event.attributes) {
      if (a.name == name) return a.value;
    }
    return null;
  }

  static final RegExp _tzOffsetRegex = RegExp(r'([+-])(\d{2}):?(\d{2})');

  static int? _parseDigits(String s, int start, int length) {
    var acc = 0;
    for (var i = 0; i < length; i++) {
      final d = s.codeUnitAt(start + i) - 48;
      if (d < 0 || d > 9) return null;
      acc = acc * 10 + d;
    }
    return acc;
  }

  /// Parses XMLTV timestamps like `20261212183000 +0100` or `20261212183000`.
  static int? _parseXmltvTimestamp(String? raw) {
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

    // Handle timezone offset (+0100, -0500, +02:00)
    if (s.length > 14) {
      final tzMatch = _tzOffsetRegex.firstMatch(s.substring(12));
      if (tzMatch != null) {
        final sign = tzMatch.group(1) == '+' ? 1 : -1;
        final tzH = int.tryParse(tzMatch.group(2)!) ?? 0;
        final tzM = int.tryParse(tzMatch.group(3)!) ?? 0;
        final offsetMs = (tzH * 60 + tzM) * 60000;
        utcMs = sign > 0 ? utcMs - offsetMs : utcMs + offsetMs;
      }
    }

    return utcMs;
  }
}
