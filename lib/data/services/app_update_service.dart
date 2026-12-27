import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_log.dart';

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
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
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
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
      return false;
    }
  }

  Future<void> openAndroidInstallPermissionSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _androidChannel.invokeMethod<bool>('openInstallPermissionSettings');
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
    }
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
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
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
          } catch (e, st) {
            AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
          }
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
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
      }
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

  static String _psEscape(String value) => value.replaceAll("'", "''");

  @visibleForTesting
  static String buildWindowsUpdaterCmdWrapper({
    String psScriptName = 'apply_kromatv_update.ps1',
    String bootstrapLogName = 'update_bootstrap.log',
  }) {
    // Do NOT invoke `chcp 65001` inside a consoleless DETACHED_PROCESS cmd.exe:
    // on Windows 10/11 chcp.com can emit a spurious ^C that terminates child PowerShell.
    // Rely on Process.start(workingDirectory: workDir) with pure-ASCII relative filenames
    // and a UTF-8 BOM on the .ps1 script for full Unicode path support.
    return '@echo off\r\n'
        '"%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" '
        '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden '
        '-File "$psScriptName" < NUL >> "$bootstrapLogName" 2>&1\r\n';
  }

  @visibleForTesting
  static String buildWindowsUpdaterPowerShellScript({
    required int targetPid,
    required String zipPath,
    required String extractDir,
    required String installDir,
    required String exePath,
    required String logPath,
    bool launchAfterUpdate = true,
  }) {
    final exeName = p.basename(exePath);
    final escapedZip = _psEscape(zipPath);
    final escapedExtract = _psEscape(extractDir);
    final escapedInstall = _psEscape(installDir);
    final escapedExe = _psEscape(exePath);
    final escapedExeName = _psEscape(exeName);
    final escapedLog = _psEscape(logPath);

    return '\uFEFF'
        '''
\$ErrorActionPreference = 'Stop'
\$ProgressPreference = 'SilentlyContinue'
\$logFile = '$escapedLog'
\$installDir = '$escapedInstall'
\$exePath = '$escapedExe'
function Write-Log([string]\$msg) {
  \$ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
  \$line = "[\$ts] \$msg" + [Environment]::NewLine
  for (\$try = 0; \$try -lt 6; \$try++) {
    try {
      [System.IO.File]::AppendAllText(\$logFile, \$line, [System.Text.Encoding]::UTF8)
      return
    } catch {
      Start-Sleep -Milliseconds 60
    }
  }
}
try {
  Write-Log 'Starting KromaTV Windows OTA update...'
  \$targetPid = $targetPid
  \$zipPath = '$escapedZip'
  \$extractDir = '$escapedExtract'
  \$exeName = '$escapedExeName'

  for (\$i = 0; \$i -lt 100; \$i++) {
    if (-not (Get-Process -Id \$targetPid -ErrorAction SilentlyContinue)) { break }
    Start-Sleep -Milliseconds 300
  }

  \$exeBaseName = [System.IO.Path]::GetFileNameWithoutExtension(\$exeName)
  for (\$i = 0; \$i -lt 30; \$i++) {
    \$sameExe = @(Get-Process -Name \$exeBaseName -ErrorAction SilentlyContinue | Where-Object {
      try { \$_.MainModule.FileName -ieq \$exePath } catch { \$false }
    })
    if (\$sameExe.Count -eq 0) { break }
    Start-Sleep -Milliseconds 300
  }

  Start-Sleep -Milliseconds 700

  Write-Log "Extracting \$zipPath to \$extractDir"
  if (Test-Path -LiteralPath \$extractDir) {
    Remove-Item -LiteralPath \$extractDir -Recurse -Force
  }
  New-Item -ItemType Directory -Path \$extractDir -Force | Out-Null
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [System.IO.Compression.ZipFile]::ExtractToDirectory(\$zipPath, \$extractDir)

  \$exeMatch = Get-ChildItem -LiteralPath \$extractDir -Filter \$exeName -Recurse -File | Select-Object -First 1
  if (-not \$exeMatch) {
    throw "Extracted archive does not contain \$exeName"
  }
  \$srcDir = \$exeMatch.Directory.FullName.TrimEnd('\\')
  \$destDir = \$installDir.TrimEnd('\\')
  Write-Log "Resolved payload directory: \$srcDir -> \$destDir"

  \$robocopyExe = Join-Path \$env:SystemRoot 'System32\\robocopy.exe'
  if (Test-Path -LiteralPath \$robocopyExe) {
    & \$robocopyExe \$srcDir \$destDir /E /IS /IT /R:20 /W:1 /NP /NFL /NDL | Out-Null
    \$rc = \$LASTEXITCODE
    Write-Log "Robocopy finished with exit code \$rc"
    if (\$rc -ge 8) {
      throw "Robocopy failed with exit code \$rc"
    }
  } else {
    Copy-Item -Path (Join-Path \$srcDir '*') -Destination \$destDir -Recurse -Force
    Write-Log 'Copy-Item fallback completed'
  }

  Remove-Item -LiteralPath \$extractDir -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath \$zipPath -Force -ErrorAction SilentlyContinue
  Write-Log 'Update applied successfully.'
} catch {
  Write-Log "UPDATE FAILED: \$(\$_.Exception.Message)"
} finally {
  if (${launchAfterUpdate ? r'$true' : r'$false'} -and (Test-Path -LiteralPath \$exePath)) {
    Write-Log "Launching \$exePath"
    Start-Process -FilePath \$exePath -WorkingDirectory \$installDir
  }
}
''';
  }

  @visibleForTesting
  static Future<Process> launchWindowsUpdaterCmd({
    required String workDir,
    String cmdFileName = 'apply_kromatv_update.cmd',
  }) {
    // Launch via cmd.exe /d /c + < NUL redirection inside the .cmd wrapper so
    // PowerShell 5.1 ConsoleHost gets valid stdio handles under DETACHED_PROCESS
    // (launching powershell.exe directly with ProcessStartMode.detached crashes on startup).
    return Process.start(
      'cmd.exe',
      // Prefix with `.\` so cmd.exe resolves the batch file relative to its
      // working directory even when that path contains non-ASCII characters
      // (e.g. `C:\Users\Adrián\...`), where a bare filename lookup fails.
      ['/d', '/c', '.\\$cmdFileName'],
      workingDirectory: workDir,
      mode: ProcessStartMode.detached,
    );
  }

  Future<String?> _applyWindowsZipUpdate(File zipFile) async {
    final exePath = Platform.resolvedExecutable;
    final installDir = File(exePath).parent.path;
    final lowerPath = installDir.toLowerCase();

    // Avoid overwriting a local Flutter development workspace build
    if (kDebugMode || lowerPath.contains(r'\build\windows\')) {
      return 'Descargado en: ${zipFile.path}\n(Ejecutando en modo desarrollo; extráelo manualmente o usa la carpeta Release).';
    }

    // Verify write permission on installDir before closing the app
    try {
      final probe = File(p.join(installDir, '.kroma_update_write_test.tmp'));
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
    } catch (e, st) {
      AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
      return 'Sin permisos de escritura en $installDir.\n'
          'Ejecuta KromaTV como administrador o extrae manualmente: ${zipFile.path}';
    }

    final workDir = zipFile.parent.path;
    final extractDir = p.join(workDir, 'extracted');
    const psName = 'apply_kromatv_update.ps1';
    const cmdName = 'apply_kromatv_update.cmd';
    const logName = 'update.log';
    const bootstrapLogName = 'update_bootstrap.log';

    final scriptFile = File(p.join(workDir, psName));
    final cmdFile = File(p.join(workDir, cmdName));
    final logFile = File(p.join(workDir, logName));
    final bootstrapLogFile = File(p.join(workDir, bootstrapLogName));

    for (final oldLog in [logFile, bootstrapLogFile]) {
      try {
        if (await oldLog.exists()) await oldLog.delete();
      } catch (e, st) {
        AppLog.swallowed('lib/data/services/app_update_service.dart: swallowed error', e, st);
      }
    }

    final script = buildWindowsUpdaterPowerShellScript(
      targetPid: pid,
      zipPath: zipFile.path,
      extractDir: extractDir,
      installDir: installDir,
      exePath: exePath,
      logPath: logFile.path,
    );
    final cmdWrapper = buildWindowsUpdaterCmdWrapper(
      psScriptName: psName,
      bootstrapLogName: bootstrapLogName,
    );

    await scriptFile.writeAsBytes(utf8.encode(script), flush: true);
    await cmdFile.writeAsString(cmdWrapper, flush: true);

    await launchWindowsUpdaterCmd(workDir: workDir, cmdFileName: cmdName);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    exit(0);
  }
}
