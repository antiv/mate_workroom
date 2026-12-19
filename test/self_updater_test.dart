import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/core/update/self_updater.dart';

void main() {
  group('SelfUpdater', () {
    const sampleAssets = [
      AppUpdateAsset(
        name: 'MATE-Workroom-macos.dmg',
        downloadUrl: 'https://example.com/MATE-Workroom-macos.dmg',
        sizeBytes: 1000,
      ),
      AppUpdateAsset(
        name: 'MATE-Workroom-windows-x64.zip',
        downloadUrl: 'https://example.com/MATE-Workroom-windows-x64.zip',
        sizeBytes: 2000,
      ),
      AppUpdateAsset(
        name: 'MATE-Workroom-linux-x64.tar.gz',
        downloadUrl: 'https://example.com/MATE-Workroom-linux-x64.tar.gz',
        sizeBytes: 3000,
      ),
    ];

    test('selectAssetForPlatform picks the right archive for each OS', () {
      expect(
        SelfUpdater.selectAssetForPlatform(sampleAssets, isMacOS: true, isWindows: false, isLinux: false)?.name,
        'MATE-Workroom-macos.dmg',
      );
      expect(
        SelfUpdater.selectAssetForPlatform(sampleAssets, isMacOS: false, isWindows: true, isLinux: false)?.name,
        'MATE-Workroom-windows-x64.zip',
      );
      expect(
        SelfUpdater.selectAssetForPlatform(sampleAssets, isMacOS: false, isWindows: false, isLinux: true)?.name,
        'MATE-Workroom-linux-x64.tar.gz',
      );
    });

    test('resolveMacOsAppBundle extracts enclosing .app path and detects debug paths', () {
      expect(
        SelfUpdater.resolveMacOsAppBundle(
          '/Applications/MATE Workroom.app/Contents/MacOS/mate_desktop',
        ),
        '/Applications/MATE Workroom.app',
      );
      expect(
        SelfUpdater.isDebugBuildPath(
          '/Users/dev/mate_desktop/build/macos/Build/Products/Debug/mate_desktop.app/Contents/MacOS/mate_desktop',
        ),
        isTrue,
      );
      expect(
        SelfUpdater.isDebugBuildPath(
          '/Applications/MATE Workroom.app/Contents/MacOS/mate_desktop',
        ),
        isFalse,
      );
    });

    test('generates safe update scripts for macOS, Windows, and Linux', () {
      final macScript = SelfUpdater.buildMacOsUpdateScript(
        currentPid: 1234,
        dmgPath: '/tmp/u/MATE-Workroom-macos.dmg',
        targetAppPath: '/Applications/MATE Workroom.app',
        stagingDir: '/tmp/u',
      );
      expect(macScript, contains('hdiutil attach -nobrowse'));
      expect(macScript, contains('ditto'));
      expect(macScript, contains("'/Applications/MATE Workroom.app'"));
      expect(macScript, contains('open -n'));

      final winScript = SelfUpdater.buildWindowsUpdateScript(
        currentPid: 5678,
        zipPath: r'C:\Temp\MATE-Workroom-windows-x64.zip',
        installDir: r'C:\Apps\MATE Workroom',
        exePath: r'C:\Apps\MATE Workroom\mate_desktop.exe',
        stagingDir: r'C:\Temp',
      );
      expect(winScript, contains('Expand-Archive'));
      expect(winScript, contains('Copy-Item'));
      expect(winScript, contains('Start-Process'));

      final linScript = SelfUpdater.buildLinuxUpdateScript(
        currentPid: 9012,
        tarGzPath: '/tmp/u/MATE-Workroom-linux-x64.tar.gz',
        installDir: '/opt/mate-workroom',
        exePath: '/opt/mate-workroom/mate_desktop',
        stagingDir: '/tmp/u',
      );
      expect(linScript, contains('tar -xzf'));
      expect(linScript, contains('nohup'));
    });

    test('downloadAsset streams file to disk and reports byte progress', () async {
      final payload = Uint8List.fromList(List<int>.generate(1024, (i) => i % 256));
      final mockClient = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream.fromIterable([payload.sublist(0, 512), payload.sublist(512)]),
          200,
          contentLength: payload.length,
        );
      });

      final progressEvents = <(int, int)>[];
      final file = await SelfUpdater.downloadAsset(
        asset: AppUpdateAsset(
          name: 'MATE-Workroom-macos.dmg',
          downloadUrl: 'https://example.com/MATE-Workroom-macos.dmg',
          sizeBytes: payload.length,
        ),
        version: '1.6.4',
        userAgent: 'MATE-Workroom/1.6.3',
        httpClient: mockClient,
        onProgress: (dl, total) => progressEvents.add((dl, total)),
      );
      addTearDown(() {
        if (file.parent.existsSync()) {
          file.parent.deleteSync(recursive: true);
        }
      });

      expect(file.existsSync(), isTrue);
      expect(file.lengthSync(), payload.length);
      expect(progressEvents.last, (1024, 1024));
    });
  });
}
