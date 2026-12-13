import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';

enum UpdateCheckStatus {
  upToDate,
  updateAvailable,
  noReleasesYet,
  error,
}

class AppReleaseInfo {
  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final String releaseName;
  final String releaseNotes;
  final String htmlUrl;
  final DateTime? publishedAt;
  final String? assetName;
  final String? assetDownloadUrl;
  final int assetSizeBytes;

  const AppReleaseInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseName,
    required this.releaseNotes,
    required this.htmlUrl,
    this.publishedAt,
    this.assetName,
    this.assetDownloadUrl,
    this.assetSizeBytes = 0,
  });

  bool get isNewer =>
      AppUpdateService.compareVersions(latestVersion, currentVersion) > 0;

  bool get hasInstallableAsset =>
      assetDownloadUrl != null && assetDownloadUrl!.isNotEmpty;

  String get formattedSize {
    if (assetSizeBytes <= 0) return '';
    final mb = assetSizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class UpdateCheckResult {
  final UpdateCheckStatus status;
  final String currentVersion;
  final AppReleaseInfo? release;
  final String? errorMessage;

  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.release,
    this.errorMessage,
  });
}

class UpdateDownloadProgress {
  final int receivedBytes;
  final int totalBytes;

  const UpdateDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
  });

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

class UpdateCancelledException implements Exception {
  const UpdateCancelledException();
}

/// Checks GitHub Releases for newer KromaTV versions, downloads the matching
/// platform/ABI binary (Fire TV armeabi-v7a, arm64-v8a, or Windows x64 zip),
/// and hands off installation natively.
class AppUpdateService {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  static const MethodChannel _androidChannel =
      MethodChannel('com.kromatv.kroma_tv/updater');
  static const String _prefLastCheckMs = 'kroma_last_update_check_ms';
  static const String _prefIgnoredVersion = 'kroma_ignored_update_version';
  static const Duration _autoCheckInterval = Duration(hours: 6);

  String? _cachedVersion;
  List<String>? _cachedAndroidAbis;

  /// Strips leading `v`/`V` and `+build` suffix from a semver string.
  static String normalizeVersion(String raw) {
    var v = raw.trim();
    if (v.startsWith('v') || v.startsWith('V')) {
      v = v.substring(1);
    }
    final plusIdx = v.indexOf('+');
    if (plusIdx >= 0) {
      v = v.substring(0, plusIdx);
    }
    return v.trim();
  }

  /// Compares two semantic version strings (`> 0` if `a > b`, `< 0` if `a < b`, `0` if equal).
  /// Pre-release suffixes (e.g. `1.1.0-beta.1`) sort lower than final (`1.1.0`).
  static int compareVersions(String a, String b) {
    final normA = normalizeVersion(a);
    final normB = normalizeVersion(b);
    final partsA = normA.split('-');
    final partsB = normB.split('-');

    final numsA = partsA[0]
        .split('.')
        .map((s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final numsB = partsB[0]
        .split('.')
        .map((s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();

    final maxLen = numsA.length > numsB.length ? numsA.length : numsB.length;
    for (var i = 0; i < maxLen; i++) {
      final va = i < numsA.length ? numsA[i] : 0;
      final vb = i < numsB.length ? numsB[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }

    final preA = partsA.length > 1 ? partsA.sublist(1).join('-') : '';
    final preB = partsB.length > 1 ? partsB.sublist(1).join('-') : '';
    if (preA.isEmpty && preB.isEmpty) return 0;
    if (preA.isEmpty) return 1;
    if (preB.isEmpty) return -1;
    return preA.compareTo(preB);
  }

  /// Picks the best GitHub Release asset matching the target platform and Android ABI.
  static Map<String, dynamic>? selectAssetForPlatform(
    List<dynamic> rawAssets, {
    required bool isAndroid,
    required bool isWindows,
    List<String> androidAbis = const [],
  }) {
    final assets = rawAssets
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .where((m) =>
            (m['name'] as String?)?.isNotEmpty == true &&
            (m['browser_download_url'] as String?)?.isNotEmpty == true)
        .toList();
    if (assets.isEmpty) return null;

    if (isAndroid) {
      final apks = assets
          .where((a) => (a['name'] as String).toLowerCase().endsWith('.apk'))
          .toList();
      if (apks.isEmpty) return null;

      // 1. Exact ABI match in Android's preferred order (e.g. armeabi-v7a on Fire TV Stick)
      for (final abi in androidAbis) {
        final target = abi.toLowerCase();
        for (final apk in apks) {
          if ((apk['name'] as String).toLowerCase().contains(target)) {
            return apk;
          }
        }
      }

      // 2. Universal APK (name does not lock to a different ABI)
      const knownAbis = ['armeabi-v7a', 'arm64-v8a', 'x86_64', 'x86'];
      for (final apk in apks) {
        final name = (apk['name'] as String).toLowerCase();
        final locksAbi = knownAbis.any(name.contains);
        if (!locksAbi || name.contains('universal')) {
          return apk;
        }
      }

      // 3. Last resort when only one APK exists
      if (apks.length == 1) return apks.first;
      return null;
    }

    if (isWindows) {
      final zips = assets.where((a) {
        final name = (a['name'] as String).toLowerCase();
        return name.endsWith('.zip') &&
            (name.contains('win') || name.contains('x64'));
      }).toList();
      if (zips.isNotEmpty) return zips.first;

      final installers = assets.where((a) {
        final name = (a['name'] as String).toLowerCase();
        return name.endsWith('.exe') || name.endsWith('.msix');
      }).toList();
      if (installers.isNotEmpty) return installers.first;
    }

    return null;
  }

  Future<String> getCurrentVersion() async {
    if (_cachedVersion != null) return _cachedVersion!;
    if (Platform.isAndroid) {
      try {
        final info = await _androidChannel
            .invokeMapMethod<String, dynamic>('getDeviceInfo');
        final v = (info?['versionName'] as String?)?.trim();
        if (v != null && v.isNotEmpty) {
          _cachedVersion = normalizeVersion(v);
          final abis = info?['supportedAbis'];
          if (abis is List) {
            _cachedAndroidAbis = abis.map((e) => e.toString()).toList();
          }
          return _cachedVersion!;
        }
      } catch (_) {
        // Fallback to constant
      }
    }
    _cachedVersion = normalizeVersion(AppConstants.appVersion);
    return _cachedVersion!;
  }

  Future<List<String>> getAndroidSupportedAbis() async {
    if (!Platform.isAndroid) return const [];
    if (_cachedAndroidAbis != null) return _cachedAndroidAbis!;
    await getCurrentVersion();
    return _cachedAndroidAbis ?? const [];
  }

  Future<bool> canAndroidInstallPackages() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _androidChannel
          .invokeMethod<bool>('canRequestPackageInstalls');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAndroidInstallPermissionSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _androidChannel.invokeMethod<bool>('openInstallPermissionSettings');
    } catch (_) {}
  }

  Future<void> ignoreVersion(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefIgnoredVersion, normalizeVersion(version));
  }

  Future<UpdateCheckResult> checkForUpdate({
    bool force = false,
    bool includeIgnored = false,
  }) async {
    final currentVersion = await getCurrentVersion();
    final prefs = await SharedPreferences.getInstance();

    if (!force) {
      final lastMs = prefs.getInt(_prefLastCheckMs) ?? 0;
      final elapsed = DateTime.now().millisecondsSinceEpoch - lastMs;
      if (elapsed >= 0 && elapsed < _autoCheckInterval.inMilliseconds) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.upToDate,
          currentVersion: currentVersion,
        );
      }
    }

    try {
      // 1. Prefer CDN-served latest.json (zero GitHub API rate limits, works behind WARP/VPN/CGNAT)
      http.Response? resp;
      try {
        final cdnResp = await http
            .get(
              Uri.parse(AppConstants.githubLatestManifestUrl),
              headers: {
                'Accept': 'application/json',
                'User-Agent': '${AppConstants.appName}/$currentVersion',
              },
            )
            .timeout(const Duration(seconds: 12));
        if (cdnResp.statusCode == 200) {
          resp = cdnResp;
        }
      } catch (_) {
        // Fall through to GitHub REST API
      }

      // 2. Fallback to GitHub Releases REST API (for releases without latest.json)
      resp ??= await http
          .get(
            Uri.parse(AppConstants.githubReleasesApiUrl),
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': '${AppConstants.appName}/$currentVersion',
            },
          )
          .timeout(const Duration(seconds: 12));

      await prefs.setInt(
        _prefLastCheckMs,
        DateTime.now().millisecondsSinceEpoch,
      );

      if (resp.statusCode == 404) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.noReleasesYet,
          currentVersion: currentVersion,
        );
      }
      if (resp.statusCode != 200) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.error,
          currentVersion: currentVersion,
          errorMessage: 'GitHub respondió HTTP ${resp.statusCode}',
        );
      }

      final jsonMap = jsonDecode(resp.body);
      if (jsonMap is! Map<String, dynamic>) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.error,
          currentVersion: currentVersion,
          errorMessage: 'Respuesta de versión no válida',
        );
      }

      final tagName = (jsonMap['tag_name'] as String? ?? '').trim();
      final latestVersion = normalizeVersion(tagName);
      if (latestVersion.isEmpty) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.noReleasesYet,
          currentVersion: currentVersion,
        );
      }

      final abis = await getAndroidSupportedAbis();
      final rawAssets = (jsonMap['assets'] as List?) ?? const [];
      final chosenAsset = selectAssetForPlatform(
        rawAssets,
        isAndroid: Platform.isAndroid,
        isWindows: Platform.isWindows,
        androidAbis: abis,
      );

      final release = AppReleaseInfo(
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        tagName: tagName,
        releaseName: (jsonMap['name'] as String? ?? tagName).trim(),
        releaseNotes: (jsonMap['body'] as String? ?? '').trim(),
        htmlUrl: (jsonMap['html_url'] as String? ??
                AppConstants.githubReleasesPageUrl)
            .trim(),
        publishedAt: DateTime.tryParse(jsonMap['published_at'] as String? ?? ''),
        assetName: chosenAsset?['name'] as String?,
        assetDownloadUrl: chosenAsset?['browser_download_url'] as String?,
        assetSizeBytes: (chosenAsset?['size'] as num?)?.toInt() ?? 0,
      );

      if (!release.isNewer) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.upToDate,
          currentVersion: currentVersion,
          release: release,
        );
      }

      if (!includeIgnored) {
        final ignored = prefs.getString(_prefIgnoredVersion);
        if (ignored != null && compareVersions(latestVersion, ignored) <= 0) {
          return UpdateCheckResult(
            status: UpdateCheckStatus.upToDate,
            currentVersion: currentVersion,
            release: release,
          );
        }
      }

      return UpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        currentVersion: currentVersion,
        release: release,
      );
    } catch (e) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.error,
        currentVersion: currentVersion,
        errorMessage: 'No se pudo comprobar actualizaciones: $e',
      );
    }
  }

  /// Streams the release binary to a clean temporary update directory.
  Future<File> downloadReleaseAsset(
    AppReleaseInfo release, {
    void Function(UpdateDownloadProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final url = release.assetDownloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError('Esta versión no incluye archivo para este dispositivo.');
    }

    final Directory updatesDir;
    if (Platform.isAndroid) {
      final cacheDir = await getTemporaryDirectory();
      updatesDir = Directory(p.join(cacheDir.path, 'updates'));
    } else {
      updatesDir = Directory(p.join(Directory.systemTemp.path, 'kromatv_update'));
    }

    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    } else {
      // Remove stale installers so Fire TV storage stays clean
      await for (final entity in updatesDir.list()) {
        if (entity is File &&
            (entity.path.endsWith('.apk') ||
                entity.path.endsWith('.zip') ||
                entity.path.endsWith('.part'))) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }

    final rawName = release.assetName ??
        (Platform.isAndroid
            ? 'KromaTV-${release.latestVersion}.apk'
            : 'KromaTV-${release.latestVersion}-windows-x64.zip');
    final safeName = rawName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final finalFile = File(p.join(updatesDir.path, safeName));
    final partFile = File('${finalFile.path}.part');

    final client = http.Client();
    IOSink? sink;
    try {
      final request = http.Request('GET', Uri.parse(url));
      request.headers['User-Agent'] =
          '${AppConstants.appName}/${release.currentVersion}';
      request.headers['Accept'] = 'application/octet-stream';

      final response =
          await client.send(request).timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('Error al descargar (HTTP ${response.statusCode})');
      }

      final totalBytes = (response.contentLength ?? 0) > 0
          ? response.contentLength!
          : release.assetSizeBytes;
      var received = 0;

      sink = partFile.openWrite();
      await for (final chunk in response.stream) {
        if (isCancelled?.call() == true) {
          throw const UpdateCancelledException();
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(
          UpdateDownloadProgress(
            receivedBytes: received,
            totalBytes: totalBytes,
          ),
        );
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalFile.path);
      return finalFile;
    } catch (e) {
      await sink?.close();
      try {
        if (await partFile.exists()) await partFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Launches the OS-native installation flow.
  /// Returns `null` when handoff succeeded, or an informational guidance message
  /// if user action is needed first (e.g. enabling unknown sources on Fire TV).
  Future<String?> installDownloadedUpdate(File downloadedFile) async {
    if (Platform.isAndroid) {
      final canInstall = await canAndroidInstallPackages();
      if (!canInstall) {
        await openAndroidInstallPermissionSettings();
        return 'Activa "Instalar apps desconocidas" para KromaTV en los ajustes y vuelve a pulsar "Instalar ahora".';
      }
      await _androidChannel.invokeMethod<bool>(
        'installApk',
        {'path': downloadedFile.path},
      );
      return null;
    }

    if (Platform.isWindows) {
      return _applyWindowsZipUpdate(downloadedFile);
    }

    return 'Instalación automática no soportada en esta plataforma.';
  }

  Future<String?> _applyWindowsZipUpdate(File zipFile) async {
    final exePath = Platform.resolvedExecutable;
    final installDir = File(exePath).parent.path;
    final lowerPath = installDir.toLowerCase();

    // Avoid overwriting a local Flutter development workspace build
    if (kDebugMode || lowerPath.contains(r'\build\windows\')) {
      return 'Descargado en: ${zipFile.path}\n(Ejecutando en modo desarrollo; extráelo manualmente o usa la carpeta Release).';
    }

    final workDir = zipFile.parent.path;
    final extractDir = p.join(workDir, 'extracted');
    final scriptFile = File(p.join(workDir, 'apply_kromatv_update.ps1'));
    final exeName = p.basename(exePath);

    String psEscape(String s) => s.replaceAll("'", "''");

    final script = '''
\$ErrorActionPreference = 'Stop'
\$targetPid = $pid
for (\$i = 0; \$i -lt 30; \$i++) {
  if (-not (Get-Process -Id \$targetPid -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 500
}
\$extractDir = '${psEscape(extractDir)}'
if (Test-Path \$extractDir) { Remove-Item -Recurse -Force \$extractDir }
Expand-Archive -Path '${psEscape(zipFile.path)}' -DestinationPath \$extractDir -Force
\$srcDir = \$extractDir
\$exeMatch = Get-ChildItem -Path \$extractDir -Filter '${psEscape(exeName)}' -Recurse | Select-Object -First 1
if (\$exeMatch) { \$srcDir = \$exeMatch.Directory.FullName }
Copy-Item -Path (Join-Path \$srcDir '*') -Destination '${psEscape(installDir)}' -Recurse -Force
Start-Process -FilePath '${psEscape(exePath)}' -WorkingDirectory '${psEscape(installDir)}'
''';

    await scriptFile.writeAsString(script, flush: true);
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptFile.path,
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}
