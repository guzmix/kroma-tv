import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';
import '../../core/utils/epg_url_utils.dart';

class EpgDownloadResult {
  final Uint8List bytes;
  final Uri finalUri;
  final int statusCode;
  final bool gzipDetected;
  final int redirectCount;

  const EpgDownloadResult({
    required this.bytes,
    required this.finalUri,
    required this.statusCode,
    required this.gzipDetected,
    required this.redirectCount,
  });
}

/// HTTP downloader for XMLTV / M3U payloads.
///
/// Follows `301`/`302`/`307`/`308` manually so Dropbox share links and
/// intermediate hops stay visible. GZIP is detected only from magic bytes
/// `0x1F 0x8B`, never from the URL suffix or `Content-Type`.
class EpgHttpClient {
  static const int maxRedirects = 10;
  static const Set<int> redirectStatuses = {301, 302, 307, 308};

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  EpgHttpClient({
    http.Client? client,
    this.timeout = AppConstants.epgFetchTimeout,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  void close() {
    if (_ownsClient) _client.close();
  }

  static bool isGzipMagic(List<int> bytes) =>
      bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B;

  Future<EpgDownloadResult> download(
    String url, {
    String userAgent = AppConstants.defaultUserAgent,
  }) async {
    final started = DateTime.now();
    var uri = EpgUrlUtils.prepareDownloadUri(Uri.parse(url.trim()));
    var redirects = 0;

    while (true) {
      final remaining = timeout - DateTime.now().difference(started);
      if (remaining <= Duration.zero) {
        throw TimeoutException(
          'Tiempo de espera agotado descargando EPG (${timeout.inSeconds}s).',
          timeout,
        );
      }

      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['User-Agent'] = userAgent
        ..headers['Accept'] = '*/*';

      late http.StreamedResponse streamed;
      try {
        streamed = await _client.send(request).timeout(remaining);
      } catch (e, st) {
        AppLog.swallowed('EPG HTTP request failed for $uri', e, st);
        rethrow;
      }

      if (redirectStatuses.contains(streamed.statusCode)) {
        final location = streamed.headers['location'];
        await streamed.stream.drain<void>();
        if (location == null || location.trim().isEmpty) {
          throw Exception(
            'Redirección EPG HTTP ${streamed.statusCode} sin cabecera Location.',
          );
        }
        redirects++;
        if (redirects > maxRedirects) {
          throw Exception(
            'Demasiadas redirecciones EPG (máximo $maxRedirects).',
          );
        }
        uri = EpgUrlUtils.prepareDownloadUri(uri.resolve(location.trim()));
        continue;
      }

      if (streamed.statusCode != 200) {
        await streamed.stream.drain<void>();
        throw Exception('Error descargando EPG (HTTP ${streamed.statusCode}).');
      }

      final builder = BytesBuilder(copy: false);
      try {
        await for (final chunk in streamed.stream.timeout(remaining)) {
          builder.add(chunk);
        }
      } catch (e, st) {
        AppLog.swallowed('EPG HTTP body stream failed for $uri', e, st);
        rethrow;
      }

      final bytes = builder.takeBytes();
      return EpgDownloadResult(
        bytes: bytes,
        finalUri: uri,
        statusCode: streamed.statusCode,
        gzipDetected: isGzipMagic(bytes),
        redirectCount: redirects,
      );
    }
  }

  Future<File> downloadToTempFile(
    String url, {
    String userAgent = AppConstants.defaultUserAgent,
    String prefix = 'kroma_epg_',
  }) async {
    final result = await download(url, userAgent: userAgent);
    final file = File(
      '${Directory.systemTemp.path}/$prefix${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    await file.writeAsBytes(result.bytes, flush: true);
    return file;
  }
}
