import 'package:media_kit/media_kit.dart';

import '../../core/utils/channel_name_normalizer.dart';
import 'stremio_addon.dart';

/// Quick presets for VOD audio & subtitle language selection.
enum VodAudioSubtitlePreset {
  spanishSpainNoSubs,
  englishSpanishSubs,
  englishEnglishSubs,
}

extension VodAudioSubtitlePresetMeta on VodAudioSubtitlePreset {
  String get id {
    switch (this) {
      case VodAudioSubtitlePreset.spanishSpainNoSubs:
        return 'es_no_sub';
      case VodAudioSubtitlePreset.englishSpanishSubs:
        return 'en_es_sub';
      case VodAudioSubtitlePreset.englishEnglishSubs:
        return 'en_en_sub';
    }
  }

  String get title {
    switch (this) {
      case VodAudioSubtitlePreset.spanishSpainNoSubs:
        return 'Español (España) · Sin subtítulos';
      case VodAudioSubtitlePreset.englishSpanishSubs:
        return 'Inglés · Subtítulos en español';
      case VodAudioSubtitlePreset.englishEnglishSubs:
        return 'Inglés · Subtítulos en inglés';
    }
  }

  String get subtitle {
    switch (this) {
      case VodAudioSubtitlePreset.spanishSpainNoSubs:
        return 'Audio castellano por defecto y subtítulos desactivados';
      case VodAudioSubtitlePreset.englishSpanishSubs:
        return 'Versión original en inglés con subtítulos en español';
      case VodAudioSubtitlePreset.englishEnglishSubs:
        return 'Versión original en inglés con subtítulos en inglés';
    }
  }

  static VodAudioSubtitlePreset? fromId(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    for (final p in VodAudioSubtitlePreset.values) {
      if (p.id == raw.trim()) return p;
    }
    return null;
  }
}

/// Persisted audio & subtitle preference for a series (keyed by normalized series name).
class SeriesAudioSubtitlePref {
  final String seriesKey;
  final String seriesName;
  final VodAudioSubtitlePreset? preset;
  final String? audioLang;
  final String? audioLabel;
  final String? subtitleLang;
  final String? subtitleLabel;
  final bool subtitleDisabled;
  final int updatedAtMs;

  const SeriesAudioSubtitlePref({
    required this.seriesKey,
    required this.seriesName,
    this.preset,
    this.audioLang,
    this.audioLabel,
    this.subtitleLang,
    this.subtitleLabel,
    this.subtitleDisabled = false,
    required this.updatedAtMs,
  });

  static String normalizeSeriesKey(String seriesName) {
    final norm = ChannelNameNormalizer.normalize(seriesName);
    if (norm.isNotEmpty) return norm;
    return seriesName.trim().toLowerCase();
  }

  factory SeriesAudioSubtitlePref.fromPreset({
    required String seriesName,
    required VodAudioSubtitlePreset preset,
    int? updatedAtMs,
  }) {
    final now = updatedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    switch (preset) {
      case VodAudioSubtitlePreset.spanishSpainNoSubs:
        return SeriesAudioSubtitlePref(
          seriesKey: normalizeSeriesKey(seriesName),
          seriesName: seriesName.trim(),
          preset: preset,
          audioLang: 'es-es',
          subtitleDisabled: true,
          updatedAtMs: now,
        );
      case VodAudioSubtitlePreset.englishSpanishSubs:
        return SeriesAudioSubtitlePref(
          seriesKey: normalizeSeriesKey(seriesName),
          seriesName: seriesName.trim(),
          preset: preset,
          audioLang: 'en',
          subtitleLang: 'es',
          subtitleDisabled: false,
          updatedAtMs: now,
        );
      case VodAudioSubtitlePreset.englishEnglishSubs:
        return SeriesAudioSubtitlePref(
          seriesKey: normalizeSeriesKey(seriesName),
          seriesName: seriesName.trim(),
          preset: preset,
          audioLang: 'en',
          subtitleLang: 'en',
          subtitleDisabled: false,
          updatedAtMs: now,
        );
    }
  }

  SeriesAudioSubtitlePref copyWith({
    VodAudioSubtitlePreset? preset,
    bool clearPreset = false,
    String? audioLang,
    bool clearAudioLang = false,
    String? audioLabel,
    bool clearAudioLabel = false,
    String? subtitleLang,
    bool clearSubtitleLang = false,
    String? subtitleLabel,
    bool clearSubtitleLabel = false,
    bool? subtitleDisabled,
    int? updatedAtMs,
  }) {
    return SeriesAudioSubtitlePref(
      seriesKey: seriesKey,
      seriesName: seriesName,
      preset: clearPreset ? null : (preset ?? this.preset),
      audioLang: clearAudioLang ? null : (audioLang ?? this.audioLang),
      audioLabel: clearAudioLabel ? null : (audioLabel ?? this.audioLabel),
      subtitleLang:
          clearSubtitleLang ? null : (subtitleLang ?? this.subtitleLang),
      subtitleLabel:
          clearSubtitleLabel ? null : (subtitleLabel ?? this.subtitleLabel),
      subtitleDisabled: subtitleDisabled ?? this.subtitleDisabled,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, Object?> toDbMap() => {
        'series_key': seriesKey,
        'series_name': seriesName,
        'preset': preset?.id,
        'audio_lang': audioLang,
        'audio_label': audioLabel,
        'subtitle_lang': subtitleLang,
        'subtitle_label': subtitleLabel,
        'subtitle_disabled': subtitleDisabled ? 1 : 0,
        'updated_at_ms': updatedAtMs,
      };

  factory SeriesAudioSubtitlePref.fromDbMap(Map<String, Object?> map) {
    return SeriesAudioSubtitlePref(
      seriesKey: (map['series_key'] as String?) ?? '',
      seriesName: (map['series_name'] as String?) ?? '',
      preset: VodAudioSubtitlePresetMeta.fromId(map['preset'] as String?),
      audioLang: map['audio_lang'] as String?,
      audioLabel: map['audio_label'] as String?,
      subtitleLang: map['subtitle_lang'] as String?,
      subtitleLabel: map['subtitle_label'] as String?,
      subtitleDisabled: ((map['subtitle_disabled'] as num?)?.toInt() ?? 0) == 1,
      updatedAtMs: (map['updated_at_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

class ResolvedVodTrackSelection {
  final AudioTrack? audio;
  final SubtitleTrack subtitle;
  final bool missingAudio;
  final bool missingSubtitle;

  const ResolvedVodTrackSelection({
    required this.audio,
    required this.subtitle,
    this.missingAudio = false,
    this.missingSubtitle = false,
  });
}

class ResolvedExternalVodSelection {
  final AudioTrack? audio;
  final SubtitleTrack? embeddedSubtitle;
  final StremioSubtitleSource? addonSubtitle;
  final bool missingAudio;
  final bool missingSubtitle;

  const ResolvedExternalVodSelection({
    this.audio,
    this.embeddedSubtitle,
    this.addonSubtitle,
    this.missingAudio = false,
    this.missingSubtitle = false,
  });
}

/// Robust language & track matching for VOD audio and subtitles.
class VodTrackMatcher {
  static final RegExp _latinoRe = RegExp(
    r'\b(latino|latam|lat|latin|es[-_]?419|419|es[-_]?mx|es[-_]?la|es[-_]?ar|es[-_]?co|es[-_]?cl|es[-_]?us|mx|mexico|méxico|hispano|america|américa|la|latin\s+america|latinoamerica|latinoamérica)\b',
  );
  static final RegExp _spainRe = RegExp(
    r'\b(es[-_]?es|spa[-_]?es|castellano|cast|españa|espana|spain|iberico|ibérico|peninsular)\b',
  );
  static final RegExp _genericEsRe =
      RegExp(r'\b(español|espanol|spanish|esp|spa|es)\b');
  static final RegExp _englishRe =
      RegExp(r'\b(english|inglés|ingles|eng|en)\b');
  static final RegExp _originalVoRe = RegExp(r'\b(vo|vose|original|orig)\b');
  static final RegExp _forcedRe = RegExp(r'\b(forced|forzado|forzados|signs|songs)\b');
  static final RegExp _sdhRe = RegExp(r'\b(sdh|cc|hi|hearing|closed)\b');

  static List<AudioTrack> realAudioTracks(List<AudioTrack> tracks) =>
      tracks.where((t) => t.id != 'auto' && t.id != 'no').toList();

  static List<SubtitleTrack> realSubtitleTracks(List<SubtitleTrack> tracks) =>
      tracks.where((t) => t.id != 'auto' && t.id != 'no').toList();

  static bool _isSpanishLangCode(String lang) =>
      lang == 'es' ||
      lang == 'spa' ||
      lang == 'esp' ||
      lang.startsWith('es-') ||
      lang.startsWith('es_') ||
      lang.startsWith('spa-') ||
      lang.startsWith('spa_');

  static bool _isEnglishLangCode(String lang) =>
      lang == 'en' ||
      lang == 'eng' ||
      lang.startsWith('en-') ||
      lang.startsWith('en_') ||
      lang.startsWith('eng-') ||
      lang.startsWith('eng_');

  /// Returns `true` when [track] is labelled as Latin American Spanish audio.
  static bool isLatinoAudioTrack(AudioTrack track) {
    if (track.id == 'auto' || track.id == 'no') return false;
    final lang = (track.language ?? '').trim().toLowerCase();
    final title = (track.title ?? '').trim().toLowerCase();
    final combined = '$lang $title';
    return _latinoRe.hasMatch(combined);
  }

  /// Picks the best Spanish (Spain / Castilian) audio track, preferring explicit
  /// Spain/Castilian over neutral Spanish. Latin American Spanish tracks are
  /// strictly excluded from automatic standard selection.
  static AudioTrack? pickSpanishSpainAudioTrack(List<AudioTrack> tracks) {
    final candidates = realAudioTracks(tracks);
    if (candidates.isEmpty) return null;

    AudioTrack? bestTrack;
    var bestScore = 0;

    for (final t in candidates) {
      if (isLatinoAudioTrack(t)) continue;

      final lang = (t.language ?? '').trim().toLowerCase();
      final title = (t.title ?? '').trim().toLowerCase();
      final combined = '$lang $title';

      final isExplicitSpain = _spainRe.hasMatch(combined);
      final isSpanishLang = _isSpanishLangCode(lang) ||
          _genericEsRe.hasMatch(title) ||
          isExplicitSpain;

      if (!isSpanishLang) continue;

      final score = isExplicitSpain ? 100 : 75;
      if (score > bestScore) {
        bestScore = score;
        bestTrack = t;
      }
    }
    return bestTrack;
  }

  /// Fallback audio track when no Castilian/neutral Spanish audio is available:
  /// prefers English (VO), otherwise the first real non-Latino track. Returns
  /// `null` only if no non-Latino track exists.
  static AudioTrack? pickNonLatinoFallbackAudioTrack(List<AudioTrack> tracks) {
    final nonLatino = realAudioTracks(tracks)
        .where((t) => !isLatinoAudioTrack(t))
        .toList();
    if (nonLatino.isEmpty) return null;
    return pickEnglishAudioTrack(nonLatino) ?? nonLatino.first;
  }

  /// Picks the best English audio track (`en`/`eng`/`english`/`inglés`, with
  /// fallback to VO/original markers if explicitly labelled).
  static AudioTrack? pickEnglishAudioTrack(List<AudioTrack> tracks) {
    final candidates = realAudioTracks(tracks);
    if (candidates.isEmpty) return null;

    AudioTrack? bestTrack;
    var bestScore = 0;

    for (final t in candidates) {
      final lang = (t.language ?? '').trim().toLowerCase();
      final title = (t.title ?? '').trim().toLowerCase();
      final combined = '$lang $title';

      final isExplicitEnglish =
          _isEnglishLangCode(lang) || _englishRe.hasMatch(title);
      final isVoFallback = !isExplicitEnglish &&
          !_isSpanishLangCode(lang) &&
          !_genericEsRe.hasMatch(title) &&
          _originalVoRe.hasMatch(combined);

      if (!isExplicitEnglish && !isVoFallback) continue;

      final score = isExplicitEnglish ? 100 : 60;
      if (score > bestScore) {
        bestScore = score;
        bestTrack = t;
      }
    }
    return bestTrack;
  }

  /// Picks the best subtitle track for a target language family (`es` or `en`),
  /// preferring full (non-forced, non-SDH) tracks and Spain/neutral Spanish over Latino.
  static SubtitleTrack? pickSubtitleTrackForLanguage(
    List<SubtitleTrack> tracks,
    String langFamily,
  ) {
    final candidates = realSubtitleTracks(tracks);
    if (candidates.isEmpty) return null;

    final target = langFamily.trim().toLowerCase();
    SubtitleTrack? bestTrack;
    var bestScore = 0;

    for (final t in candidates) {
      final lang = (t.language ?? '').trim().toLowerCase();
      final title = (t.title ?? '').trim().toLowerCase();
      final combined = '$lang $title';
      final isForced = _forcedRe.hasMatch(combined);
      final isSdh = _sdhRe.hasMatch(combined);

      int score = 0;
      if (target == 'es' || target == 'es-es' || target == 'spa') {
        final isLatino = _latinoRe.hasMatch(combined);
        final isExplicitSpain = _spainRe.hasMatch(combined) && !isLatino;
        final isSpanish = _isSpanishLangCode(lang) ||
            _genericEsRe.hasMatch(title) ||
            isExplicitSpain;
        if (!isSpanish) continue;
        score = isExplicitSpain ? 100 : (isLatino ? 65 : 88);
      } else if (target == 'en' || target == 'eng') {
        final isEnglish =
            _isEnglishLangCode(lang) || _englishRe.hasMatch(title);
        if (!isEnglish) continue;
        score = 100;
      } else {
        if (lang == target ||
            lang.startsWith('$target-') ||
            lang.startsWith('${target}_') ||
            title.contains(target)) {
          score = 90;
        } else {
          continue;
        }
      }

      if (isForced) {
        score -= 50;
      } else if (isSdh) {
        score -= 10;
      }
      if (score < 1) score = 1;

      if (score > bestScore) {
        bestScore = score;
        bestTrack = t;
      }
    }

    return bestTrack;
  }

  static ResolvedVodTrackSelection resolveForPreset(
    VodAudioSubtitlePreset preset,
    Tracks tracks,
  ) {
    final realAudio = realAudioTracks(tracks.audio);
    final realSubs = realSubtitleTracks(tracks.subtitle);

    switch (preset) {
      case VodAudioSubtitlePreset.spanishSpainNoSubs:
        final audio = pickSpanishSpainAudioTrack(realAudio);
        return ResolvedVodTrackSelection(
          audio: audio,
          subtitle: SubtitleTrack.no(),
          missingAudio: realAudio.isNotEmpty && audio == null,
          missingSubtitle: false,
        );
      case VodAudioSubtitlePreset.englishSpanishSubs:
        final audio = pickEnglishAudioTrack(realAudio);
        final sub = pickSubtitleTrackForLanguage(realSubs, 'es');
        return ResolvedVodTrackSelection(
          audio: audio,
          subtitle: sub ?? SubtitleTrack.no(),
          missingAudio: realAudio.isNotEmpty && audio == null,
          missingSubtitle: sub == null,
        );
      case VodAudioSubtitlePreset.englishEnglishSubs:
        final audio = pickEnglishAudioTrack(realAudio);
        final sub = pickSubtitleTrackForLanguage(realSubs, 'en');
        return ResolvedVodTrackSelection(
          audio: audio,
          subtitle: sub ?? SubtitleTrack.no(),
          missingAudio: realAudio.isNotEmpty && audio == null,
          missingSubtitle: sub == null,
        );
    }
  }

  /// Defaults for external addon movies: prefer Spanish (Spain) audio; if no
  /// Castilian/neutral Spanish audio exists, turn on the best embedded Spanish
  /// subtitle when available and steer away from any Latin American audio track
  /// towards a non-Latino fallback (e.g. English VO).
  static ResolvedVodTrackSelection resolveForExternalPlayback(Tracks tracks) {
    final realAudio = realAudioTracks(tracks.audio);
    final realSubs = realSubtitleTracks(tracks.subtitle);
    final preferredAudio = pickSpanishSpainAudioTrack(realAudio);
    final audioForLanguage =
        preferredAudio ?? (realAudio.isNotEmpty ? realAudio.first : null);
    final audioLang = audioForLanguage == null
        ? null
        : canonicalLanguageForTrack(
            language: audioForLanguage.language,
            title: audioForLanguage.title,
          );
    final audioIsSpanish = audioLang == 'es' || audioLang == 'es-es';

    AudioTrack? resolvedAudio = preferredAudio;
    SubtitleTrack? subtitle;
    if (!audioIsSpanish) {
      subtitle = pickSubtitleTrackForLanguage(realSubs, 'es');
      if (resolvedAudio == null && realAudio.any(isLatinoAudioTrack)) {
        resolvedAudio = pickNonLatinoFallbackAudioTrack(realAudio);
      }
    }
    return ResolvedVodTrackSelection(
      audio: resolvedAudio,
      subtitle: subtitle ?? SubtitleTrack.no(),
    );
  }

  static ResolvedExternalVodSelection resolveForExternalPreset(
    VodAudioSubtitlePreset preset,
    Tracks tracks,
    List<StremioSubtitleSource> addonSubtitles,
  ) {
    final realAudio = realAudioTracks(tracks.audio);
    final realSubs = realSubtitleTracks(tracks.subtitle);
    switch (preset) {
      case VodAudioSubtitlePreset.spanishSpainNoSubs:
        final audio = pickSpanishSpainAudioTrack(realAudio);
        return ResolvedExternalVodSelection(
          audio: audio,
          missingAudio: realAudio.isNotEmpty && audio == null,
        );
      case VodAudioSubtitlePreset.englishSpanishSubs:
        final audio = pickEnglishAudioTrack(realAudio);
        final embedded = pickSubtitleTrackForLanguage(realSubs, 'es');
        final addon = embedded == null
            ? pickExternalSubtitleForLanguage(addonSubtitles, 'es')
            : null;
        return ResolvedExternalVodSelection(
          audio: audio,
          embeddedSubtitle: embedded,
          addonSubtitle: addon,
          missingAudio: realAudio.isNotEmpty && audio == null,
          missingSubtitle: embedded == null && addon == null,
        );
      case VodAudioSubtitlePreset.englishEnglishSubs:
        final audio = pickEnglishAudioTrack(realAudio);
        final embedded = pickSubtitleTrackForLanguage(realSubs, 'en');
        final addon = embedded == null
            ? pickExternalSubtitleForLanguage(addonSubtitles, 'en')
            : null;
        return ResolvedExternalVodSelection(
          audio: audio,
          embeddedSubtitle: embedded,
          addonSubtitle: addon,
          missingAudio: realAudio.isNotEmpty && audio == null,
          missingSubtitle: embedded == null && addon == null,
        );
    }
  }

  static StremioSubtitleSource? pickExternalSubtitleForLanguage(
    List<StremioSubtitleSource> sources,
    String langFamily,
  ) {
    if (sources.isEmpty) return null;
    final target = langFamily.trim().toLowerCase();
    StremioSubtitleSource? best;
    var bestScore = 0;
    for (final source in sources) {
      final lang = source.language.trim().toLowerCase().replaceAll('_', '-');
      if (lang.isEmpty) continue;
      final pretty = prettyStremioLanguage(lang).toLowerCase();
      var score = 0;
      if (target == 'es' || target == 'es-es' || target == 'spa') {
        final isSpanish = _isSpanishLangCode(lang) ||
            lang == 'spa' ||
            lang == 'esp' ||
            pretty.startsWith('español');
        if (!isSpanish) continue;
        if (lang.contains('419') || lang.contains('lat') || lang.contains('mx')) {
          score = 70;
        } else if (lang.contains('es-es') || lang.contains('spa-es')) {
          score = 100;
        } else {
          score = 90;
        }
      } else if (target == 'en' || target == 'eng') {
        final isEnglish = _isEnglishLangCode(lang) ||
            lang == 'eng' ||
            pretty.startsWith('inglés');
        if (!isEnglish) continue;
        score = 100;
      } else {
        if (lang == target || lang.startsWith('$target-')) {
          score = 90;
        } else {
          continue;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        best = source;
      }
    }
    return best;
  }

  static ResolvedVodTrackSelection resolveForSeriesPref(
    SeriesAudioSubtitlePref pref,
    Tracks tracks,
  ) {
    if (pref.preset != null) {
      return resolveForPreset(pref.preset!, tracks);
    }

    final realAudio = realAudioTracks(tracks.audio);
    final realSubs = realSubtitleTracks(tracks.subtitle);

    AudioTrack? audio;
    if ((pref.audioLang != null && pref.audioLang!.trim().isNotEmpty) ||
        (pref.audioLabel != null && pref.audioLabel!.trim().isNotEmpty)) {
      audio = _matchManualAudio(
        realAudio,
        lang: pref.audioLang,
        label: pref.audioLabel,
      );
    }

    SubtitleTrack subtitle = SubtitleTrack.no();
    var missingSubtitle = false;
    if (!pref.subtitleDisabled &&
        ((pref.subtitleLang != null && pref.subtitleLang!.trim().isNotEmpty) ||
            (pref.subtitleLabel != null &&
                pref.subtitleLabel!.trim().isNotEmpty))) {
      final matchedSub = _matchManualSubtitle(
        realSubs,
        lang: pref.subtitleLang,
        label: pref.subtitleLabel,
      );
      if (matchedSub != null) {
        subtitle = matchedSub;
      } else {
        missingSubtitle = true;
      }
    }

    return ResolvedVodTrackSelection(
      audio: audio,
      subtitle: subtitle,
      missingAudio:
          realAudio.isNotEmpty && pref.audioLang != null && audio == null,
      missingSubtitle: missingSubtitle,
    );
  }

  /// Returns `true` when an auto-subtitle decision is ready to be applied and
  /// locked for the current playback epoch.
  ///
  /// When a saved series preference (or external movie default) expects
  /// subtitles to be enabled, we wait until real subtitle tracks are demuxed
  /// and a matching track is resolved rather than locking `SubtitleTrack.no()`
  /// on an early empty `tracks` emission.
  static bool canLockAutoSubtitleSelection({
    required SeriesAudioSubtitlePref? seriesPref,
    required bool isExternalMovie,
    required Tracks tracks,
    required ResolvedVodTrackSelection selection,
  }) {
    final realSubs = realSubtitleTracks(tracks.subtitle);
    final wantsSubtitlesEnabled =
        (seriesPref != null &&
            !seriesPref.subtitleDisabled &&
            seriesPref.preset != VodAudioSubtitlePreset.spanishSpainNoSubs &&
            (seriesPref.preset != null ||
                (seriesPref.subtitleLang != null &&
                    seriesPref.subtitleLang!.trim().isNotEmpty) ||
                (seriesPref.subtitleLabel != null &&
                    seriesPref.subtitleLabel!.trim().isNotEmpty))) ||
        isExternalMovie;

    if (wantsSubtitlesEnabled) {
      return realSubs.isNotEmpty && !selection.missingSubtitle;
    }
    return realSubs.isNotEmpty || selection.subtitle.id == 'no';
  }

  static AudioTrack? _matchManualAudio(
    List<AudioTrack> candidates, {
    String? lang,
    String? label,
  }) {
    final targetLang = (lang ?? '').trim().toLowerCase();
    final targetLabel = (label ?? '').trim().toLowerCase();

    if (targetLabel.isNotEmpty) {
      for (final t in candidates) {
        final curLabel = formatAudioTrackLabel(t).toLowerCase();
        final curTitle = (t.title ?? '').trim().toLowerCase();
        if (curLabel == targetLabel || curTitle == targetLabel) {
          return t;
        }
      }
    }

    if (targetLang == 'es-es' || targetLang == 'es' || targetLang == 'spa') {
      return pickSpanishSpainAudioTrack(candidates);
    }
    if (targetLang == 'en' || targetLang == 'eng') {
      return pickEnglishAudioTrack(candidates);
    }

    if (targetLang.isNotEmpty) {
      for (final t in candidates) {
        final l = (t.language ?? '').trim().toLowerCase();
        if (l == targetLang ||
            l.startsWith('$targetLang-') ||
            l.startsWith('${targetLang}_')) {
          return t;
        }
      }
    }
    return null;
  }

  static SubtitleTrack? _matchManualSubtitle(
    List<SubtitleTrack> candidates, {
    String? lang,
    String? label,
  }) {
    final targetLang = (lang ?? '').trim().toLowerCase();
    final targetLabel = (label ?? '').trim().toLowerCase();

    if (targetLabel.isNotEmpty) {
      for (final t in candidates) {
        final curLabel = formatSubtitleTrackLabel(t).toLowerCase();
        final curTitle = (t.title ?? '').trim().toLowerCase();
        if (curLabel == targetLabel || curTitle == targetLabel) {
          return t;
        }
      }
    }
    if (targetLang.isNotEmpty) {
      return pickSubtitleTrackForLanguage(candidates, targetLang);
    }
    return null;
  }

  static String? canonicalLanguageForTrack({String? language, String? title}) {
    final lang = (language ?? '').trim().toLowerCase();
    final t = (title ?? '').trim().toLowerCase();
    final combined = '$lang $t';

    if (_isSpanishLangCode(lang) || _genericEsRe.hasMatch(t) || _spainRe.hasMatch(combined)) {
      if (_latinoRe.hasMatch(combined)) return 'es-419';
      if (_spainRe.hasMatch(combined)) return 'es-es';
      return 'es';
    }
    if (_isEnglishLangCode(lang) || _englishRe.hasMatch(t)) {
      return 'en';
    }
    if (lang.isNotEmpty) return lang;
    return null;
  }

  /// Detects if the currently active audio + subtitle track pair corresponds to
  /// one of the 3 built-in presets (for highlighting in the UI).
  static VodAudioSubtitlePreset? detectActivePreset(Track activeTrack) {
    final audio = activeTrack.audio;
    final sub = activeTrack.subtitle;
    final subDisabled = sub.id == 'no' || sub.id.isEmpty;

    final audioLang = canonicalLanguageForTrack(
      language: audio.language,
      title: audio.title,
    );
    final subLang = subDisabled
        ? null
        : canonicalLanguageForTrack(
            language: sub.language,
            title: sub.title,
          );

    if ((audioLang == 'es-es' || audioLang == 'es') && subDisabled) {
      return VodAudioSubtitlePreset.spanishSpainNoSubs;
    }
    if (audioLang == 'en' && (subLang == 'es' || subLang == 'es-es' || subLang == 'es-419')) {
      return VodAudioSubtitlePreset.englishSpanishSubs;
    }
    if (audioLang == 'en' && subLang == 'en') {
      return VodAudioSubtitlePreset.englishEnglishSubs;
    }
    return null;
  }

  static String formatAudioTrackLabel(AudioTrack track) {
    final title = (track.title ?? '').trim();
    final lang = (track.language ?? '').trim();
    if (title.isNotEmpty && lang.isNotEmpty && !title.toLowerCase().contains(lang.toLowerCase())) {
      return '$title (${lang.toUpperCase()})';
    }
    if (title.isNotEmpty) return title;
    if (lang.isNotEmpty) return _prettyLangName(lang);
    return 'Pista ${track.id}';
  }

  static String formatSubtitleTrackLabel(SubtitleTrack track) {
    if (track.id == 'no') return 'Desactivados';
    final title = (track.title ?? '').trim();
    final lang = (track.language ?? '').trim();
    if (title.isNotEmpty && lang.isNotEmpty && !title.toLowerCase().contains(lang.toLowerCase())) {
      return '$title (${lang.toUpperCase()})';
    }
    if (title.isNotEmpty) return title;
    if (lang.isNotEmpty) return _prettyLangName(lang);
    return 'Subtítulo ${track.id}';
  }

  static String _prettyLangName(String raw) {
    final l = raw.trim().toLowerCase();
    if (l == 'es-es' || l == 'spa-es') return 'Español (España)';
    if (l == 'es-419' || l == 'es-mx') return 'Español (Latino)';
    if (l == 'es' || l == 'spa' || l == 'esp') return 'Español';
    if (l == 'en' || l == 'eng' || l.startsWith('en-')) return 'Inglés';
    if (l == 'fr' || l == 'fre' || l == 'fra') return 'Francés';
    if (l == 'de' || l == 'ger' || l == 'deu') return 'Alemán';
    if (l == 'it' || l == 'ita') return 'Italiano';
    if (l == 'pt' || l == 'por') return 'Portugués';
    if (l == 'ja' || l == 'jpn') return 'Japonés';
    if (l == 'ca' || l == 'cat') return 'Catalán';
    return raw.toUpperCase();
  }
}
