import 'dart:convert';

import '../../core/utils/app_log.dart';

/// Last XMLTV refresh outcome persisted in local SQLite settings.
class EpgUpdateStatus {
  static const String storageKey = 'epg_last_update_status';

  final int? lastUpdatedMs;
  final bool success;
  final String summary;
  final String? errorMessage;
  final int programCount;
  final int urlCount;

  const EpgUpdateStatus({
    this.lastUpdatedMs,
    required this.success,
    required this.summary,
    this.errorMessage,
    this.programCount = 0,
    this.urlCount = 0,
  });

  const EpgUpdateStatus.never()
    : lastUpdatedMs = null,
      success = false,
      summary = 'La guía EPG todavía no se ha actualizado.',
      errorMessage = null,
      programCount = 0,
      urlCount = 0;

  DateTime? get lastUpdatedLocal => lastUpdatedMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastUpdatedMs!).toLocal();

  /// Returns true when the EPG has never succeeded, last attempt failed,
  /// succeeded on a different local calendar day, or has a future timestamp.
  bool needsDailyRefresh({DateTime? nowLocal}) {
    final lastLocal = lastUpdatedLocal;
    if (!success || lastLocal == null) return true;
    final ref = (nowLocal ?? DateTime.now()).toLocal();
    final sameLocalDay = lastLocal.year == ref.year &&
        lastLocal.month == ref.month &&
        lastLocal.day == ref.day;
    if (!sameLocalDay) return true;
    return lastLocal.isAfter(ref);
  }

  String get displayLine {
    if (lastUpdatedMs == null) return summary;
    final stamp = _formatLocal(lastUpdatedLocal!);
    if (!success) {
      final err = (errorMessage != null && errorMessage!.trim().isNotEmpty)
          ? errorMessage!.trim()
          : summary;
      return '$stamp · Error: $err';
    }
    return '$stamp · $summary';
  }

  Map<String, Object?> toJson() => {
    'last_updated_ms': lastUpdatedMs,
    'success': success,
    'summary': summary,
    'error_message': errorMessage,
    'program_count': programCount,
    'url_count': urlCount,
  };

  String toJsonString() => jsonEncode(toJson());

  factory EpgUpdateStatus.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const EpgUpdateStatus.never();
    }
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const EpgUpdateStatus.never();
      return EpgUpdateStatus(
        lastUpdatedMs: (map['last_updated_ms'] as num?)?.toInt(),
        success: map['success'] == true,
        summary: (map['summary'] as String?) ?? '',
        errorMessage: map['error_message'] as String?,
        programCount: (map['program_count'] as num?)?.toInt() ?? 0,
        urlCount: (map['url_count'] as num?)?.toInt() ?? 0,
      );
    } catch (e, st) {
      AppLog.swallowed('EpgUpdateStatus.fromJsonString', e, st);
      return const EpgUpdateStatus.never();
    }
  }

  static String _formatLocal(DateTime local) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}
