import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

class AppUpdateAsset {
  const AppUpdateAsset({
    required this.name,
    required this.downloadUrl,
    this.sizeBytes = 0,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;

  factory AppUpdateAsset.fromJson(Map<String, dynamic> json) {
    return AppUpdateAsset(
      name: (json['name'] as String?) ?? '',
      downloadUrl: (json['browser_download_url'] as String?) ?? '',
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

enum SelfUpdateOutcome {
  restarting,
  openedInstallerFallback,
}

class SelfUpdater {
  /// Selects the release asset matching the current (or overridden) desktop OS.
  static AppUpdateAsset? selectAssetForPlatform(
    List<AppUpdateAsset> assets, {
    bool? isMacOS,
    bool? isWindows,
    bool? isLinux,
  }) {
    final mac = isMacOS ?? Platform.isMacOS;
    final win = isWindows ?? Platform.isWindows;
    final lin = isLinux ?? Platform.isLinux;

    final valid = assets
        .where((a) => a.name.isNotEmpty && a.downloadUrl.isNotEmpty)
        .toList(growable: false);
    if (valid.isEmpty) return null;

    if (mac) {
      return _firstMatch(valid, (n) => n.endsWith('.dmg') && n.contains('macos')) ??
          _firstMatch(valid, (n) => n.endsWith('.dmg'));
    }
    if (win) {
      return _firstMatch(valid, (n) => n.endsWith('.zip') && n.contains('windows')) ??
          _firstMatch(valid, (n) => n.endsWith('.zip'));
    }
    if (lin) {
      return _firstMatch(valid, (n) => n.endsWith('.tar.gz') && n.contains('linux')) ??
          _firstMatch(valid, (n) => n.endsWith('.tar.gz'));
    }
    return null;
  }

  static AppUpdateAsset? _firstMatch(
    List<AppUpdateAsset> assets,
    bool Function(String lowerName) test,
  ) {
    for (final a in assets) {
      if (test(a.name.toLowerCase())) return a;
    }
    return null;
  }

  /// Given `Platform.resolvedExecutable` on macOS (e.g.
  /// `/Applications/MATE Workroom.app/Contents/MacOS/mate_desktop`), returns
  /// `/Applications/MATE Workroom.app`, or `null` if not inside a `.app` bundle.
  static String? resolveMacOsAppBundle(String executablePath) {
    var current = p.normalize(executablePath);
    while (true) {
      if (current.endsWith('.app')) return current;
      final parent = p.dirname(current);
      if (parent == current) return null;
      current = parent;
    }
  }

  static bool isDebugBuildPath(String executablePath) {
    final norm = executablePath.replaceAll('\\', '/').toLowerCase();
    return norm.contains('/build/macos/build/products/debug/') ||
        norm.contains('/build/windows/x64/runner/debug/') ||
        norm.contains('/build/linux/x64/debug/');
  }

  static bool _isDirectoryWritable(String dirPath) {
    try {
      final probe = File(
        p.join(dirPath, '.mate_update_probe_${DateTime.now().microsecondsSinceEpoch}'),
      );
      probe.writeAsStringSync('ok');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  static String _shQuote(String s) => "'${s.replaceAll("'", "'\\''")}'";

  static String _psQuote(String s) => "'${s.replaceAll("'", "''")}'";

  /// Builds a POSIX `/bin/sh` script that waits for [currentPid] to exit,
  /// silently mounts [dmgPath], atomically replaces [targetAppPath] with the
  /// new `.app` bundle (with rollback on failure), detaches the DMG, and
  /// relaunches the updated app.
  static String buildMacOsUpdateScript({
    required int currentPid,
    required String dmgPath,
    required String targetAppPath,
    required String stagingDir,
  }) {
    final mountDir = p.join(stagingDir, 'dmg_mount');
    final backupPath = '$targetAppPath.mate_update_bak';
    return '''#!/bin/sh
set -e
PID=$currentPid
DMG=${_shQuote(dmgPath)}
MOUNT=${_shQuote(mountDir)}
TARGET=${_shQuote(targetAppPath)}
BACKUP=${_shQuote(backupPath)}
STAGE=${_shQuote(stagingDir)}

# Wait up to 15s for the running app to exit cleanly.
i=0
while kill -0 "\$PID" 2>/dev/null && [ "\$i" -lt 30 ]; do
  sleep 0.5
  i=\$((i + 1))
done

cleanup() {
  hdiutil detach "\$MOUNT" -quiet 2>/dev/null || hdiutil detach "\$MOUNT" -force -quiet 2>/dev/null || true
  rm -rf "\$STAGE" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "\$MOUNT"
hdiutil attach -nobrowse -quiet -mountpoint "\$MOUNT" "\$DMG"

SRC_APP=""
if [ -d "\$MOUNT/MATE Workroom.app" ]; then
  SRC_APP="\$MOUNT/MATE Workroom.app"
else
  for candidate in "\$MOUNT"/*.app; do
    if [ -d "\$candidate" ]; then
      SRC_APP="\$candidate"
      break
    fi
  done
fi

if [ -z "\$SRC_APP" ]; then
  exit 1
fi

rm -rf "\$BACKUP" 2>/dev/null || true
if [ -d "\$TARGET" ]; then
  mv "\$TARGET" "\$BACKUP"
fi

if ditto "\$SRC_APP" "\$TARGET"; then
  xattr -dr com.apple.quarantine "\$TARGET" 2>/dev/null || true
  rm -rf "\$BACKUP" 2>/dev/null || true
else
  rm -rf "\$TARGET" 2>/dev/null || true
  if [ -d "\$BACKUP" ]; then
    mv "\$BACKUP" "\$TARGET"
  fi
  exit 1
fi

open -n "\$TARGET"
''';
  }

  /// Builds a PowerShell script that waits for [currentPid] to exit, unpacks
  /// [zipPath] into [stagingDir], copies the files over [installDir], and
  /// relaunches [exePath].
  static String buildWindowsUpdateScript({
    required int currentPid,
    required String zipPath,
    required String installDir,
    required String exePath,
    required String stagingDir,
  }) {
    final extractDir = p.join(stagingDir, 'extracted');
    return '''\$ErrorActionPreference = 'Stop'
\$PidToWait = $currentPid
\$ZipPath = ${_psQuote(zipPath)}
\$ExtractDir = ${_psQuote(extractDir)}
\$InstallDir = ${_psQuote(installDir)}
\$ExePath = ${_psQuote(exePath)}
\$StageDir = ${_psQuote(stagingDir)}

try {
  Wait-Process -Id \$PidToWait -Timeout 15 -ErrorAction SilentlyContinue
} catch {}
Start-Sleep -Milliseconds 500

Expand-Archive -Path \$ZipPath -DestinationPath \$ExtractDir -Force
Copy-Item -Path (Join-Path \$ExtractDir '*') -Destination \$InstallDir -Recurse -Force

Start-Process -FilePath \$ExePath -WorkingDirectory \$InstallDir
try { Remove-Item -Path \$StageDir -Recurse -Force -ErrorAction SilentlyContinue } catch {}
''';
  }

  /// Builds a POSIX `/bin/sh` script that waits for [currentPid] to exit,
  /// unpacks [tarGzPath] over [installDir], and relaunches [exePath].
  static String buildLinuxUpdateScript({
    required int currentPid,
    required String tarGzPath,
    required String installDir,
    required String exePath,
    required String stagingDir,
  }) {
    return '''#!/bin/sh
set -e
PID=$currentPid
ARCHIVE=${_shQuote(tarGzPath)}
INSTALL_DIR=${_shQuote(installDir)}
EXE=${_shQuote(exePath)}
STAGE=${_shQuote(stagingDir)}

i=0
while kill -0 "\$PID" 2>/dev/null && [ "\$i" -lt 30 ]; do
  sleep 0.5
  i=\$((i + 1))
done

tar -xzf "\$ARCHIVE" -C "\$INSTALL_DIR"
rm -rf "\$STAGE" 2>/dev/null || true
nohup "\$EXE" >/dev/null 2>&1 &
''';
  }

  /// Streams [asset] to a temporary staging directory and reports progress.
  static Future<File> downloadAsset({
    required AppUpdateAsset asset,
    required String version,
    required String userAgent,
    void Function(int downloadedBytes, int totalBytes)? onProgress,
    http.Client? httpClient,
  }) async {
    final safeVer = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final stagingDir = Directory(
      p.join(
        Directory.systemTemp.path,
        'mate_workroom_update_${safeVer}_${DateTime.now().millisecondsSinceEpoch}',
      ),
    );
    await stagingDir.create(recursive: true);

    final outFile = File(p.join(stagingDir.path, p.basename(asset.name)));
    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;

    try {
      final request = http.Request('GET', Uri.parse(asset.downloadUrl))
        ..headers['User-Agent'] = userAgent
        ..headers['Accept'] = 'application/octet-stream';
      final response = await client.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Download failed (HTTP ${response.statusCode})',
          uri: Uri.parse(asset.downloadUrl),
        );
      }

      final total = (response.contentLength != null && response.contentLength! > 0)
          ? response.contentLength!
          : asset.sizeBytes;
      var downloaded = 0;
      final sink = outFile.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          downloaded += chunk.length;
          onProgress?.call(downloaded, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (downloaded <= 0) {
        throw const FileSystemException('Downloaded update file is empty.');
      }
      if (asset.sizeBytes > 0 && downloaded != asset.sizeBytes) {
        throw FileSystemException(
          'Incomplete download ($downloaded of ${asset.sizeBytes} bytes).',
        );
      }
      return outFile;
    } catch (_) {
      try {
        if (stagingDir.existsSync()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (_) {}
      rethrow;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  /// Launches the detached OS updater script and exits the current app so the
  /// update can replace the installed bundle and relaunch cleanly.
  ///
  /// Falls back to opening the downloaded installer/folder when running a local
  /// Debug build or when the install folder is not writable.
  static Future<SelfUpdateOutcome> installAndRestart({
    required File downloadedFile,
    void Function()? onBeforeExit,
  }) async {
    final exePath = Platform.resolvedExecutable;
    final stagingDir = downloadedFile.parent.path;

    if (Platform.isMacOS) {
      final appBundle = resolveMacOsAppBundle(exePath);
      final canSelfReplace = appBundle != null &&
          !isDebugBuildPath(exePath) &&
          _isDirectoryWritable(p.dirname(appBundle));
      if (!canSelfReplace) {
        await launchUrl(Uri.file(downloadedFile.path));
        return SelfUpdateOutcome.openedInstallerFallback;
      }

      final scriptFile = File(p.join(stagingDir, 'apply_update.sh'));
      await scriptFile.writeAsString(
        buildMacOsUpdateScript(
          currentPid: pid,
          dmgPath: downloadedFile.path,
          targetAppPath: appBundle,
          stagingDir: stagingDir,
        ),
        flush: true,
      );
      await Process.run('chmod', ['+x', scriptFile.path]);
      await Process.start(
        '/bin/sh',
        [scriptFile.path],
        mode: ProcessStartMode.detached,
      );
      onBeforeExit?.call();
      exit(0);
    }

    if (Platform.isWindows) {
      final installDir = File(exePath).parent.path;
      final canSelfReplace =
          !isDebugBuildPath(exePath) && _isDirectoryWritable(installDir);
      if (!canSelfReplace) {
        await launchUrl(Uri.file(downloadedFile.parent.path));
        return SelfUpdateOutcome.openedInstallerFallback;
      }

      final scriptFile = File(p.join(stagingDir, 'apply_update.ps1'));
      await scriptFile.writeAsString(
        buildWindowsUpdateScript(
          currentPid: pid,
          zipPath: downloadedFile.path,
          installDir: installDir,
          exePath: exePath,
          stagingDir: stagingDir,
        ),
        flush: true,
      );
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
      onBeforeExit?.call();
      exit(0);
    }

    if (Platform.isLinux) {
      final installDir = File(exePath).parent.path;
      final canSelfReplace =
          !isDebugBuildPath(exePath) && _isDirectoryWritable(installDir);
      if (!canSelfReplace) {
        await launchUrl(Uri.file(downloadedFile.parent.path));
        return SelfUpdateOutcome.openedInstallerFallback;
      }

      final scriptFile = File(p.join(stagingDir, 'apply_update.sh'));
      await scriptFile.writeAsString(
        buildLinuxUpdateScript(
          currentPid: pid,
          tarGzPath: downloadedFile.path,
          installDir: installDir,
          exePath: exePath,
          stagingDir: stagingDir,
        ),
        flush: true,
      );
      await Process.run('chmod', ['+x', scriptFile.path]);
      await Process.start(
        '/bin/sh',
        [scriptFile.path],
        mode: ProcessStartMode.detached,
      );
      onBeforeExit?.call();
      exit(0);
    }

    await launchUrl(Uri.file(downloadedFile.path));
    return SelfUpdateOutcome.openedInstallerFallback;
  }
}
