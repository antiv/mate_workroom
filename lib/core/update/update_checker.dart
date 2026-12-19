import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app_info.dart';
import 'self_updater.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.releaseUrl,
    this.releaseName,
    this.asset,
  });

  final String latestVersion;
  final String releaseUrl;
  final String? releaseName;
  final AppUpdateAsset? asset;

  bool get canAutoInstall => asset != null;
}

class UpdateCheckState {
  const UpdateCheckState({
    this.isChecking = false,
    this.checkedOnce = false,
    this.dismissed = false,
    this.isDownloading = false,
    this.isInstalling = false,
    this.downloadProgress,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.statusMessage,
    this.availableUpdate,
    this.errorMessage,
  });

  final bool isChecking;
  final bool checkedOnce;
  final bool dismissed;
  final bool isDownloading;
  final bool isInstalling;
  final double? downloadProgress; // 0.0 .. 1.0 (null when indeterminate)
  final int downloadedBytes;
  final int totalBytes;
  final String? statusMessage;
  final AppUpdateInfo? availableUpdate;
  final String? errorMessage;

  bool get hasVisibleUpdate => availableUpdate != null && !dismissed;
  bool get isBusyUpdating => isDownloading || isInstalling;

  String get progressLabel {
    if (isInstalling) return 'Installing update & restarting…';
    if (!isDownloading) return statusMessage ?? '';
    final dlMb = (downloadedBytes / (1024 * 1024)).toStringAsFixed(1);
    if (totalBytes > 0) {
      final totMb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
      final pct = ((downloadedBytes / totalBytes) * 100).clamp(0, 100).round();
      return 'Downloading $pct% ($dlMb / $totMb MB)…';
    }
    return 'Downloading $dlMb MB…';
  }

  UpdateCheckState copyWith({
    bool? isChecking,
    bool? checkedOnce,
    bool? dismissed,
    bool? isDownloading,
    bool? isInstalling,
    double? downloadProgress,
    int? downloadedBytes,
    int? totalBytes,
    String? statusMessage,
    AppUpdateInfo? availableUpdate,
    String? errorMessage,
    bool clearUpdate = false,
    bool clearError = false,
    bool clearProgress = false,
    bool clearStatus = false,
  }) {
    return UpdateCheckState(
      isChecking: isChecking ?? this.isChecking,
      checkedOnce: checkedOnce ?? this.checkedOnce,
      dismissed: dismissed ?? this.dismissed,
      isDownloading: isDownloading ?? this.isDownloading,
      isInstalling: isInstalling ?? this.isInstalling,
      downloadProgress: clearProgress
          ? null
          : (downloadProgress ?? this.downloadProgress),
      downloadedBytes:
          clearProgress ? 0 : (downloadedBytes ?? this.downloadedBytes),
      totalBytes: clearProgress ? 0 : (totalBytes ?? this.totalBytes),
      statusMessage:
          clearStatus ? null : (statusMessage ?? this.statusMessage),
      availableUpdate:
          clearUpdate ? null : (availableUpdate ?? this.availableUpdate),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Compares semantic versions like `1.5.1` vs `1.5.0` (accepts optional `v` prefix).
bool isNewerVersion(String latestRaw, String currentRaw) {
  List<int> parse(String s) {
    final cleaned = s.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    final core = cleaned.split('-').first;
    return core
        .split('.')
        .map((p) => int.tryParse(p) ?? 0)
        .toList(growable: false);
  }

  final latest = parse(latestRaw);
  final current = parse(currentRaw);
  final maxLen = latest.length > current.length ? latest.length : current.length;
  for (var i = 0; i < maxLen; i++) {
    final l = i < latest.length ? latest[i] : 0;
    final c = i < current.length ? current[i] : 0;
    if (l != c) return l > c;
  }
  return false;
}

class UpdateCheckerNotifier extends Notifier<UpdateCheckState> {
  static final Uri _latestReleaseUri = Uri.parse(
    'https://api.github.com/repos/antiv/mate_workroom/releases/latest',
  );

  @override
  UpdateCheckState build() {
    Future.microtask(() => checkForUpdates(silent: true));
    return const UpdateCheckState();
  }

  void dismissBanner() {
    if (state.isBusyUpdating) return;
    state = state.copyWith(dismissed: true);
  }

  Future<void> checkForUpdates({bool silent = false}) async {
    if (state.isChecking || state.isBusyUpdating) return;
    state = state.copyWith(
      isChecking: true,
      clearError: true,
      clearStatus: true,
      dismissed: silent ? state.dismissed : false,
    );
    try {
      final resp = await http
          .get(
            _latestReleaseUri,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'MATE-Workroom/$kAppVersion',
            },
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) {
        state = state.copyWith(
          isChecking: false,
          checkedOnce: true,
          errorMessage: silent
              ? null
              : 'Could not check updates (HTTP ${resp.statusCode}).',
        );
        return;
      }
      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String?) ?? '';
      final url = (json['html_url'] as String?) ??
          'https://github.com/antiv/mate_workroom/releases';
      final name = json['name'] as String?;

      final rawAssets = json['assets'];
      final assets = rawAssets is List
          ? rawAssets
              .whereType<Map<String, dynamic>>()
              .map(AppUpdateAsset.fromJson)
              .toList(growable: false)
          : const <AppUpdateAsset>[];
      final matchedAsset = SelfUpdater.selectAssetForPlatform(assets);

      if (tag.isNotEmpty && isNewerVersion(tag, kAppVersion)) {
        state = state.copyWith(
          isChecking: false,
          checkedOnce: true,
          availableUpdate: AppUpdateInfo(
            latestVersion: tag.replaceFirst(RegExp(r'^[vV]'), ''),
            releaseUrl: url,
            releaseName: name,
            asset: matchedAsset,
          ),
        );
      } else {
        state = state.copyWith(
          isChecking: false,
          checkedOnce: true,
          clearUpdate: true,
        );
      }
    } catch (e) {
      state = state.copyWith(
        isChecking: false,
        checkedOnce: true,
        errorMessage: silent ? null : 'Update check failed: $e',
      );
    }
  }

  /// Downloads the OS-matched release asset in-app and launches the detached
  /// self-updater to replace the running app and restart automatically.
  Future<void> downloadAndInstallUpdate() async {
    final update = state.availableUpdate;
    final asset = update?.asset;
    if (update == null || asset == null || state.isBusyUpdating) return;

    state = state.copyWith(
      isDownloading: true,
      isInstalling: false,
      downloadProgress: 0.0,
      downloadedBytes: 0,
      totalBytes: asset.sizeBytes,
      clearError: true,
      clearStatus: true,
    );

    var lastProgressReport = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      final file = await SelfUpdater.downloadAsset(
        asset: asset,
        version: update.latestVersion,
        userAgent: 'MATE-Workroom/$kAppVersion',
        onProgress: (downloaded, total) {
          final now = DateTime.now();
          if (downloaded < total &&
              now.difference(lastProgressReport).inMilliseconds < 100) {
            return;
          }
          lastProgressReport = now;
          state = state.copyWith(
            downloadedBytes: downloaded,
            totalBytes: total,
            downloadProgress:
                total > 0 ? (downloaded / total).clamp(0.0, 1.0) : null,
          );
        },
      );

      state = state.copyWith(
        isDownloading: false,
        isInstalling: true,
        downloadProgress: 1.0,
      );

      final outcome = await SelfUpdater.installAndRestart(
        downloadedFile: file,
      );

      if (outcome == SelfUpdateOutcome.openedInstallerFallback) {
        state = state.copyWith(
          isInstalling: false,
          clearProgress: true,
          statusMessage:
              'Downloaded v${update.latestVersion} and opened installer (install folder is read-only or debug build).',
        );
      }
    } catch (e) {
      state = state.copyWith(
        isDownloading: false,
        isInstalling: false,
        clearProgress: true,
        errorMessage: 'Auto-update failed: $e',
      );
    }
  }
}

final updateCheckerProvider =
    NotifierProvider<UpdateCheckerNotifier, UpdateCheckState>(
  UpdateCheckerNotifier.new,
);
