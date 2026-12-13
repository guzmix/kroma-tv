import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

  Directory? _shaderDir;
  String? _casTemplate;
  String? _colorGradeTemplate;
  String? _abSplitTemplate;
  bool _initialized = false;

  Future<void> ensureInitialized() async {
    if (_initialized && _shaderDir != null) return;
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'kroma_shaders_v1'));
    await dir.create(recursive: true);

    for (final fileName in _bundledShaders) {
      final content = await rootBundle.loadString('assets/shaders/$fileName');
      final outFile = File(p.join(dir.path, fileName));
      await outFile.writeAsString(content, flush: true);

      if (fileName == 'CAS-scaled.glsl') _casTemplate = content;
      if (fileName == 'iptv_color_grade.glsl') _colorGradeTemplate = content;
      if (fileName == 'iptv_ab_split.glsl') _abSplitTemplate = content;
    }

    _shaderDir = dir;
    _initialized = true;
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
    final src = (_casTemplate ?? '').replaceFirst(
      RegExp(r'#define\s+SHARPNESS\s+[0-9.\-]+'),
      '#define SHARPNESS ${clamped.toStringAsFixed(3)}',
    );
    final file = File(p.join(_shaderDir!.path, 'CAS-scaled-live.glsl'));
    await file.writeAsString(src, flush: true);
    return file.path.replaceAll('\\', '/');
  }

  /// Writes a customized skin-safe vibrance + S-curve contrast + black-floor shader.
  Future<String> writeColorGradeShader({
    required double contrastS,
    required double vibrance,
    required double blackFloor,
  }) async {
    await ensureInitialized();
    var src = _colorGradeTemplate ?? '';
    src = src.replaceFirst(
      RegExp(r'#define\s+CONTRAST_S\s+[0-9.\-]+'),
      '#define CONTRAST_S ${contrastS.clamp(-0.2, 0.4).toStringAsFixed(3)}',
    );
    src = src.replaceFirst(
      RegExp(r'#define\s+VIBRANCE\s+[0-9.\-]+'),
      '#define VIBRANCE ${vibrance.clamp(-0.3, 0.5).toStringAsFixed(3)}',
    );
    src = src.replaceFirst(
      RegExp(r'#define\s+BLACK_FLOOR\s+[0-9.\-]+'),
      '#define BLACK_FLOOR ${blackFloor.clamp(0.0, 0.04).toStringAsFixed(4)}',
    );
    final file = File(p.join(_shaderDir!.path, 'iptv_color_grade-live.glsl'));
    await file.writeAsString(src, flush: true);
    return file.path.replaceAll('\\', '/');
  }

  /// Writes the A/B split compositor shader with exact horizontal split ratio.
  Future<String> writeAbSplitShader(double splitX) async {
    await ensureInitialized();
    final clamped = splitX.clamp(0.05, 0.95);
    final src = (_abSplitTemplate ?? '').replaceAll(
      RegExp(r'#define\s+SPLIT_X\s+[0-9.\-]+'),
      '#define SPLIT_X ${clamped.toStringAsFixed(3)}',
    );
    final file = File(p.join(_shaderDir!.path, 'iptv_ab_split-live.glsl'));
    await file.writeAsString(src, flush: true);
    return file.path.replaceAll('\\', '/');
  }

  /// Formats an ordered shader list for `mpv`'s `glsl-shaders` property.
  String joinForMpv(List<String> paths) {
    if (paths.isEmpty) return '';
    final sep = Platform.isWindows ? ';' : ':';
    return paths.join(sep);
  }
}
