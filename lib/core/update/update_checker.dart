import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app_info.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.releaseUrl,
    this.releaseName,
  });

  final String latestVersion;
  final String releaseUrl;
  final String? releaseName;
}

class UpdateCheckState {
  const UpdateCheckState({
    this.isChecking = false,
    this.checkedOnce = false,
    this.dismissed = false,
    this.availableUpdate,
    this.errorMessage,
  });

  final bool isChecking;
  final bool checkedOnce;
  final bool dismissed;
  final AppUpdateInfo? availableUpdate;
  final String? errorMessage;

  bool get hasVisibleUpdate => availableUpdate != null && !dismissed;

  UpdateCheckState copyWith({
    bool? isChecking,
    bool? checkedOnce,
    bool? dismissed,
    AppUpdateInfo? availableUpdate,
    String? errorMessage,
    bool clearUpdate = false,
    bool clearError = false,
  }) {
    return UpdateCheckState(
      isChecking: isChecking ?? this.isChecking,
      checkedOnce: checkedOnce ?? this.checkedOnce,
      dismissed: dismissed ?? this.dismissed,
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
    state = state.copyWith(dismissed: true);
  }

  Future<void> checkForUpdates({bool silent = false}) async {
    if (state.isChecking) return;
    state = state.copyWith(
      isChecking: true,
      clearError: true,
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
          errorMessage: silent ? null : 'Could not check updates (HTTP ${resp.statusCode}).',
        );
        return;
      }
      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String?) ?? '';
      final url = (json['html_url'] as String?) ??
          'https://github.com/antiv/mate_workroom/releases';
      final name = json['name'] as String?;

      if (tag.isNotEmpty && isNewerVersion(tag, kAppVersion)) {
        state = state.copyWith(
          isChecking: false,
          checkedOnce: true,
          availableUpdate: AppUpdateInfo(
            latestVersion: tag.replaceFirst(RegExp(r'^[vV]'), ''),
            releaseUrl: url,
            releaseName: name,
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
}

final updateCheckerProvider =
    NotifierProvider<UpdateCheckerNotifier, UpdateCheckState>(
  UpdateCheckerNotifier.new,
);
