import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/app_log.dart';

class ShaderManager {
  ShaderManager._();
  static final ShaderManager instance = ShaderManager._();

  static const _bundledShaders = <String>[
    'FSRCNNX_x2_8-0-4-1.glsl',
    'FSRCNNX_x2_16-0-4-1.glsl',
    'CfL_Prediction.glsl',
    'CfL_Prediction_Lite.glsl',
    'KrigBilateral.glsl',
    'SSimSuperRes.glsl',
    'SSimDownscaler.glsl',
    'CAS-scaled.glsl',
    'adaptive-sharpen.glsl',
    'iptv_deblock_lite.glsl',
    'iptv_deblock_strong.glsl',
    'iptv_color_grade.glsl',
    'iptv_ab_save.glsl',
    'iptv_ab_split.glsl',
  ];

  static const String _stampFileName = '.kroma_shaders_stamp_v1';
  static final RegExp _casSharpnessRegExp = RegExp(
    r'#define\s+SHARPNESS\s+[0-9.\-]+',
  );
  static final RegExp _contrastSRegExp = RegExp(
    r'#define\s+CONTRAST_S\s+[0-9.\-]+',
  );
  static final RegExp _vibranceRegExp = RegExp(
    r'#define\s+VIBRANCE\s+[0-9.\-]+',
  );
  static final RegExp _blackFloorRegExp = RegExp(
    r'#define\s+BLACK_FLOOR\s+[0-9.\-]+',
  );
  static final RegExp _splitXRegExp = RegExp(
    r'#define\s+SPLIT_X\s+[0-9.\-]+',
  );

  Directory? _shaderDir;
  String? _casTemplate;
  String? _colorGradeTemplate;
  String? _abSplitTemplate;
  String? _lastCasKey;
  String? _lastCasPath;
  String? _lastColorGradeKey;
  String? _lastColorGradePath;
  String? _lastAbSplitKey;
  String? _lastAbSplitPath;
  bool _initialized = false;
  Future<void>? _initFuture;

  Future<void> ensureInitialized() {
    if (_initialized && _shaderDir != null) return Future<void>.value();
    return _initFuture ??= _doInitialize();
  }

  /// SHA-256 of every bundled shader source so a new app version regenerates
  /// extracted files even when the stamp path and filenames stay the same.
  Future<String> _computeContentStamp() async {
    final parts = <String>[];
    for (final fileName in _bundledShaders) {
      final content = await rootBundle.loadString('assets/shaders/$fileName');
      parts.add('$fileName\n$content');
    }
    final digest = sha256.convert(utf8.encode(parts.join('\n--shader--\n')));
    return '14_shaders_v2:${digest.toString()}';
  }

  Future<void> _doInitialize() async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final dir = Directory(p.join(supportDir.path, 'kroma_shaders_v1'));
      await dir.create(recursive: true);

      final expectedStamp = await _computeContentStamp();
      final stampFile = File(p.join(dir.path, _stampFileName));
      var allPresent = false;
      if (await stampFile.exists()) {
        try {
          final existingStamp = (await stampFile.readAsString()).trim();
          if (existingStamp == expectedStamp) {
            final checks = await Future.wait(
              _bundledShaders.map((f) => File(p.join(dir.path, f)).exists()),
            );
            allPresent = checks.every((ok) => ok);
          }
        } catch (e, st) {
          AppLog.swallowed(
            'lib/player/shader_manager.dart: stamp validation failed',
            e,
            st,
          );
          allPresent = false;
        }
      }

      if (!allPresent) {
        await Future.wait(
          _bundledShaders.map((fileName) async {
            final content = await rootBundle.loadString(
              'assets/shaders/$fileName',
            );
            final outFile = File(p.join(dir.path, fileName));
            await outFile.writeAsString(content);
            if (fileName == 'CAS-scaled.glsl') _casTemplate = content;
            if (fileName == 'iptv_color_grade.glsl') {
              _colorGradeTemplate = content;
            }
            if (fileName == 'iptv_ab_split.glsl') _abSplitTemplate = content;
          }),
        );
        await stampFile.writeAsString(expectedStamp);
      }

      _shaderDir = dir;
      _initialized = true;
    } finally {
      _initFuture = null;
    }
  }

  Future<String> _loadTemplate(String fileName, String? cached) async {
    if (cached != null) return cached;
    final dir = _shaderDir;
    if (dir != null) {
      final diskFile = File(p.join(dir.path, fileName));
      if (await diskFile.exists()) {
        return diskFile.readAsString();
      }
    }
    return rootBundle.loadString('assets/shaders/$fileName');
  }

  /// Returns an mpv-safe absolute path using forward slashes on Windows.
  String shaderPath(String fileName) {
    final dir = _shaderDir;
    if (dir == null) {
      throw StateError('ShaderManager not initialized');
    }
    return p.join(dir.path, fileName).replaceAll('\\', '/');
  }

  /// Writes a customized AMD FidelityFX CAS shader with the user's exact sharpness.
  Future<String> writeCasShader(double sharpness) async {
    await ensureInitialized();
    final clamped = sharpness.clamp(0.0, 1.0);
    final key = clamped.toStringAsFixed(3);
    if (_lastCasKey == key && _lastCasPath != null) {
      return _lastCasPath!;
    }
    final tpl = _casTemplate ??= await _loadTemplate(
      'CAS-scaled.glsl',
      _casTemplate,
    );
    final src = tpl.replaceFirst(_casSharpnessRegExp, '#define SHARPNESS $key');
    final file = File(p.join(_shaderDir!.path, 'CAS-scaled-live.glsl'));
    await file.writeAsString(src);
    final path = file.path.replaceAll('\\', '/');
    _lastCasKey = key;
    _lastCasPath = path;
    return path;
  }

  /// Writes a customized skin-safe vibrance + S-curve contrast + black-floor shader.
  Future<String> writeColorGradeShader({
    required double contrastS,
    required double vibrance,
    required double blackFloor,
  }) async {
    await ensureInitialized();
    final cStr = contrastS.clamp(-0.2, 0.4).toStringAsFixed(3);
    final vStr = vibrance.clamp(-0.3, 0.5).toStringAsFixed(3);
    final bStr = blackFloor.clamp(0.0, 0.04).toStringAsFixed(4);
    final key = '$cStr|$vStr|$bStr';
    if (_lastColorGradeKey == key && _lastColorGradePath != null) {
      return _lastColorGradePath!;
    }
    var src = _colorGradeTemplate ??= await _loadTemplate(
      'iptv_color_grade.glsl',
      _colorGradeTemplate,
    );
    src = src.replaceFirst(_contrastSRegExp, '#define CONTRAST_S $cStr');
    src = src.replaceFirst(_vibranceRegExp, '#define VIBRANCE $vStr');
    src = src.replaceFirst(_blackFloorRegExp, '#define BLACK_FLOOR $bStr');
    final file = File(p.join(_shaderDir!.path, 'iptv_color_grade-live.glsl'));
    await file.writeAsString(src);
    final path = file.path.replaceAll('\\', '/');
    _lastColorGradeKey = key;
    _lastColorGradePath = path;
    return path;
  }

  /// Writes the A/B split compositor shader with exact horizontal split ratio.
  Future<String> writeAbSplitShader(double splitX) async {
    await ensureInitialized();
    final clamped = splitX.clamp(0.05, 0.95);
    final key = clamped.toStringAsFixed(3);
    if (_lastAbSplitKey == key && _lastAbSplitPath != null) {
      return _lastAbSplitPath!;
    }
    final tpl = _abSplitTemplate ??= await _loadTemplate(
      'iptv_ab_split.glsl',
      _abSplitTemplate,
    );
    final src = tpl.replaceAll(_splitXRegExp, '#define SPLIT_X $key');
    final file = File(p.join(_shaderDir!.path, 'iptv_ab_split-live.glsl'));
    await file.writeAsString(src);
    final path = file.path.replaceAll('\\', '/');
    _lastAbSplitKey = key;
    _lastAbSplitPath = path;
    return path;
  }

  /// Formats an ordered shader list for `mpv`'s `glsl-shaders` property.
  String joinForMpv(List<String> paths) {
    if (paths.isEmpty) return '';
    final sep = Platform.isWindows ? ';' : ':';
    return paths.join(sep);
  }

  @visibleForTesting
  void resetForTesting() {
    _shaderDir = null;
    _casTemplate = null;
    _colorGradeTemplate = null;
    _abSplitTemplate = null;
    _lastCasKey = null;
    _lastCasPath = null;
    _lastColorGradeKey = null;
    _lastColorGradePath = null;
    _lastAbSplitKey = null;
    _lastAbSplitPath = null;
    _initialized = false;
    _initFuture = null;
  }

  @visibleForTesting
  Future<String> debugContentStamp() => _computeContentStamp();
}
