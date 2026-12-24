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

class EpgFileDownloadResult {
  final File file;
  final Uri finalUri;
  final int statusCode;
  final bool gzipDetected;
  final int redirectCount;
  final int byteCount;

  const EpgFileDownloadResult({
    required this.file,
    required this.finalUri,
    required this.statusCode,
    required this.gzipDetected,
    required this.redirectCount,
    required this.byteCount,
  });
}

class _OpenedEpgResponse {
  final http.StreamedResponse response;
  final Uri uri;
  final int redirectCount;

  const _OpenedEpgResponse({
    required this.response,
    required this.uri,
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
  static const int defaultMaxDownloadBytes = 150 * 1024 * 1024;
  static const Duration drainTimeout = Duration(seconds: 5);
  static const Set<int> redirectStatuses = {301, 302, 307, 308};

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final int maxDownloadBytes;

  EpgHttpClient({
    http.Client? client,
    this.timeout = AppConstants.epgFetchTimeout,
    this.maxDownloadBytes = defaultMaxDownloadBytes,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  void close() {
    if (_ownsClient) _client.close();
  }

  static bool isGzipMagic(List<int> bytes) =>
      bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B;

  static bool isHttpScheme(Uri uri) =>
      uri.scheme == 'http' || uri.scheme == 'https';

  Future<EpgDownloadResult> download(
    String url, {
    String userAgent = AppConstants.defaultUserAgent,
  }) async {
    final deadline = DateTime.now().add(timeout);
    final opened = await _openFollowingRedirects(
      url,
      userAgent: userAgent,
      deadline: deadline,
    );
    final builder = BytesBuilder(copy: false);
    var total = 0;
    try {
      await _forEachChunk(opened.response.stream, deadline, (chunk) {
        total += chunk.length;
        _ensureDownloadCap(total);
        builder.add(chunk);
      });
    } catch (e, st) {
      AppLog.swallowed('EPG HTTP body stream failed for ${opened.uri}', e, st);
      rethrow;
    }

    final bytes = builder.takeBytes();
    return EpgDownloadResult(
      bytes: bytes,
      finalUri: opened.uri,
      statusCode: opened.response.statusCode,
      gzipDetected: isGzipMagic(bytes),
      redirectCount: opened.redirectCount,
    );
  }

  /// Streams the HTTP body directly to a temp file. Callers must delete the
  /// file in a `finally` block.
  Future<EpgFileDownloadResult> downloadToTempFile(
    String url, {
    String userAgent = AppConstants.defaultUserAgent,
    String prefix = 'kroma_epg_',
  }) async {
    final deadline = DateTime.now().add(timeout);
    File? file;
    IOSink? sink;
    try {
      final opened = await _openFollowingRedirects(
        url,
        userAgent: userAgent,
        deadline: deadline,
      );
      file = File(
        '${Directory.systemTemp.path}/$prefix${DateTime.now().microsecondsSinceEpoch}.bin',
      );
      sink = file.openWrite();
      final header = <int>[];
      var total = 0;
      await _forEachChunk(opened.response.stream, deadline, (chunk) {
        total += chunk.length;
        _ensureDownloadCap(total);
        if (header.length < 2) {
          header.addAll(chunk.take(2 - header.length));
        }
        sink!.add(chunk);
      });
      await sink.flush();
      await sink.close();
      sink = null;
      return EpgFileDownloadResult(
        file: file,
        finalUri: opened.uri,
        statusCode: opened.response.statusCode,
        gzipDetected: isGzipMagic(header),
        redirectCount: opened.redirectCount,
        byteCount: total,
      );
    } catch (e, st) {
      AppLog.swallowed('EPG temp-file download failed for $url', e, st);
      try {
        await sink?.close();
      } catch (closeError, closeSt) {
        AppLog.swallowed('Failed to close EPG temp sink', closeError, closeSt);
      }
      try {
        if (file != null && await file.exists()) {
          await file.delete();
        }
      } catch (deleteError, deleteSt) {
        AppLog.swallowed(
          'Failed to delete incomplete EPG temp file',
          deleteError,
          deleteSt,
        );
      }
      rethrow;
    }
  }

  Future<_OpenedEpgResponse> _openFollowingRedirects(
    String url, {
    required String userAgent,
    required DateTime deadline,
  }) async {
    var uri = EpgUrlUtils.prepareDownloadUri(Uri.parse(url.trim()));
    _ensureHttpScheme(uri);
    var redirects = 0;

    while (true) {
      _ensureDeadline(deadline);
      final remaining = deadline.difference(DateTime.now());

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
        await _drainQuietly(streamed.stream, deadline);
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
        _ensureHttpScheme(uri);
        continue;
      }

      if (streamed.statusCode != 200) {
        await _drainQuietly(streamed.stream, deadline);
        throw Exception('Error descargando EPG (HTTP ${streamed.statusCode}).');
      }

      return _OpenedEpgResponse(
        response: streamed,
        uri: uri,
        redirectCount: redirects,
      );
    }
  }

  Future<void> _forEachChunk(
    Stream<List<int>> stream,
    DateTime deadline,
    void Function(List<int> chunk) onChunk,
  ) async {
    final iterator = StreamIterator(stream);
    try {
      while (true) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          throw TimeoutException(
            'Tiempo de espera agotado descargando EPG (${timeout.inSeconds}s).',
            timeout,
          );
        }
        final hasNext = await iterator.moveNext().timeout(remaining);
        if (!hasNext) break;
        onChunk(iterator.current);
      }
    } on TimeoutException {
      await _cancelIterator(iterator);
      rethrow;
    } finally {
      await _cancelIterator(iterator);
    }
  }

  Future<void> _cancelIterator(StreamIterator<List<int>> iterator) async {
    try {
      await iterator.cancel().timeout(drainTimeout);
    } catch (e, st) {
      AppLog.swallowed('EPG HTTP stream cancel failed', e, st);
    }
  }

  Future<void> _drainQuietly(Stream<List<int>> stream, DateTime deadline) async {
    try {
      await _forEachChunk(stream, deadline, (_) {});
    } catch (e, st) {
      AppLog.swallowed('EPG HTTP drain failed', e, st);
    }
  }

  void _ensureDeadline(DateTime deadline) {
    if (!DateTime.now().isBefore(deadline)) {
      throw TimeoutException(
        'Tiempo de espera agotado descargando EPG (${timeout.inSeconds}s).',
        timeout,
      );
    }
  }

  void _ensureDownloadCap(int total) {
    if (total > maxDownloadBytes) {
      throw Exception(
        'La descarga EPG supera el límite de $maxDownloadBytes bytes.',
      );
    }
  }

  void _ensureHttpScheme(Uri uri) {
    if (!isHttpScheme(uri)) {
      throw Exception(
        'URL EPG con esquema no permitido: ${uri.scheme.isEmpty ? '(vacío)' : uri.scheme}.',
      );
    }
  }
}
