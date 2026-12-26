import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/server_models.dart';
import '../../features/automations/automation_models.dart';
import '../../features/local_tools/local_tools_models.dart';

class LocalSettingsStorage {
  static const _serverUrlKey = 'mate_active_server_url';
  static const _workspaceIdKey = 'mate_active_workspace_id';
  static const _themeModeKey = 'mate_theme_mode';
  static const _lastAgentKey = 'mate_last_selected_agent';
  static const _serverProfilesKey = 'mate_server_profiles';
  static const _activeServerIdKey = 'mate_active_server_id';
  static const _windowXKey = 'mate_window_x';
  static const _windowYKey = 'mate_window_y';
  static const _windowWKey = 'mate_window_w';
  static const _windowHKey = 'mate_window_h';
  static const _allowedFoldersKey = 'mate_local_allowed_folders';
  static const _mcpServersKey = 'mate_local_mcp_servers';
  static const _localToolsEnabledKey = 'mate_local_tools_enabled';
  static const _codeExecutorEnabledKey = 'mate_code_executor_enabled';
  static const _agentToolsConfigsKey = 'mate_agent_local_tools_configs';
  static const _showToolCallsKey = 'mate_show_tool_calls';
  static const _hasSeenOnboardingKey = 'mate_has_seen_onboarding';
  static const _automationsKey = 'mate_local_automations';
  static const _localKnowledgeFoldersKey = 'mate_local_knowledge_folders';

  Future<List<ServerProfile>> getServerProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_serverProfilesKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded
              .whereType<Map<String, dynamic>>()
              .map(ServerProfile.fromJson)
              .where((p) => p.id.isNotEmpty && p.url.isNotEmpty)
              .toList(growable: false);
        }
      } catch (_) {}
    }

    // Migrate legacy single-server URL if present (write directly to avoid
    // recursing back into getServerProfiles).
    final legacyUrl = prefs.getString(_serverUrlKey);
    if (legacyUrl != null && legacyUrl.isNotEmpty) {
      final uri = Uri.tryParse(legacyUrl);
      if (uri != null && uri.host.isNotEmpty) {
        final migrated = ServerProfile(
          id: uri.origin.toLowerCase(),
          url: legacyUrl,
          name: ServerProfile.defaultNameFor(uri),
          lastWorkspaceId: prefs.getInt(_workspaceIdKey),
          lastAgentName: prefs.getString(_lastAgentKey),
        );
        await prefs.setString(
          _serverProfilesKey,
          jsonEncode([migrated.toJson()]),
        );
        await prefs.setString(_activeServerIdKey, migrated.id);
        return [migrated];
      }
    }
    return const [];
  }

  Future<void> saveServerProfile(ServerProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await getServerProfiles();
    final next = <ServerProfile>[
      for (final p in current)
        if (p.id == profile.id) profile else p,
      if (!current.any((p) => p.id == profile.id)) profile,
    ];
    await prefs.setString(
      _serverProfilesKey,
      jsonEncode(next.map((p) => p.toJson()).toList(growable: false)),
    );
  }

  Future<void> removeServerProfile(String serverId) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await getServerProfiles();
    final next = current.where((p) => p.id != serverId).toList(growable: false);
    await prefs.setString(
      _serverProfilesKey,
      jsonEncode(next.map((p) => p.toJson()).toList(growable: false)),
    );
    if (prefs.getString(_activeServerIdKey) == serverId) {
      await prefs.remove(_activeServerIdKey);
    }
  }

  Future<String?> getActiveServerId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_activeServerIdKey);
  }

  Future<void> setActiveServerId(String? serverId) async {
    final prefs = await SharedPreferences.getInstance();
    if (serverId == null || serverId.isEmpty) {
      await prefs.remove(_activeServerIdKey);
    } else {
      await prefs.setString(_activeServerIdKey, serverId);
    }
  }

  Future<String?> getServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_serverUrlKey);
  }

  Future<void> setServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverUrlKey, url);
  }

  Future<int?> getWorkspaceId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_workspaceIdKey);
  }

  Future<void> setWorkspaceId(int? workspaceId) async {
    final prefs = await SharedPreferences.getInstance();
    if (workspaceId == null) {
      await prefs.remove(_workspaceIdKey);
    } else {
      await prefs.setInt(_workspaceIdKey, workspaceId);
    }
  }

  Future<ThemeMode> getThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_themeModeKey);
    return switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await prefs.setString(_themeModeKey, value);
  }

  Future<String?> getLastAgent({String? serverId}) async {
    if (serverId != null) {
      final profiles = await getServerProfiles();
      for (final p in profiles) {
        if (p.id == serverId && p.lastAgentName != null) {
          return p.lastAgentName;
        }
      }
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastAgentKey);
  }

  Future<void> setLastAgent(String? agentName, {String? serverId}) async {
    final prefs = await SharedPreferences.getInstance();
    if (agentName == null || agentName.isEmpty) {
      await prefs.remove(_lastAgentKey);
    } else {
      await prefs.setString(_lastAgentKey, agentName);
    }
    if (serverId != null) {
      final profiles = await getServerProfiles();
      for (final p in profiles) {
        if (p.id == serverId) {
          await saveServerProfile(p.copyWith(lastAgentName: agentName));
          break;
        }
      }
    }
  }

  Future<Rect?> getWindowBounds() async {
    final prefs = await SharedPreferences.getInstance();
    final x = prefs.getDouble(_windowXKey);
    final y = prefs.getDouble(_windowYKey);
    final w = prefs.getDouble(_windowWKey);
    final h = prefs.getDouble(_windowHKey);
    if (x == null || y == null || w == null || h == null) {
      return null;
    }
    if (w < 400 || h < 300) return null;
    return Rect.fromLTWH(x, y, w, h);
  }

  Future<void> setWindowBounds(Rect bounds) async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setDouble(_windowXKey, bounds.left),
      prefs.setDouble(_windowYKey, bounds.top),
      prefs.setDouble(_windowWKey, bounds.width),
      prefs.setDouble(_windowHKey, bounds.height),
    ]);
  }

  Future<bool> getShowToolCalls() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_showToolCallsKey) ?? false;
  }

  Future<void> setShowToolCalls(bool show) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showToolCallsKey, show);
  }

  Future<bool> getHasSeenOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_hasSeenOnboardingKey) ?? false;
  }

  Future<void> setHasSeenOnboarding(bool seen) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hasSeenOnboardingKey, seen);
  }

  Future<List<ScheduledAutomation>> getAutomations() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_automationsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(ScheduledAutomation.fromJson)
            .where((a) => a.id.isNotEmpty && a.agentName.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {}
    return const [];
  }

  Future<void> setAutomations(List<ScheduledAutomation> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _automationsKey,
      jsonEncode(items.map((a) => a.toJson()).toList(growable: false)),
    );
  }

  Future<bool> getLocalToolsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_localToolsEnabledKey) ?? false;
  }

  Future<void> setLocalToolsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_localToolsEnabledKey, enabled);
  }

  Future<bool> getCodeExecutorEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_codeExecutorEnabledKey) ?? false;
  }

  Future<void> setCodeExecutorEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_codeExecutorEnabledKey, enabled);
  }

  Future<Map<String, AgentLocalToolsConfig>> getAgentToolsConfigs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_agentToolsConfigsKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final out = <String, AgentLocalToolsConfig>{};
        for (final entry in decoded.entries) {
          if (entry.value is Map<String, dynamic>) {
            out[entry.key] = AgentLocalToolsConfig.fromJson(
              entry.value as Map<String, dynamic>,
            );
          }
        }
        return out;
      }
    } catch (_) {}
    return const {};
  }

  Future<void> setAgentToolsConfig(
    String agentKey,
    AgentLocalToolsConfig config,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final current = Map<String, AgentLocalToolsConfig>.from(
      await getAgentToolsConfigs(),
    );
    current[agentKey] = config;
    await prefs.setString(
      _agentToolsConfigsKey,
      jsonEncode(current.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }

  Future<List<String>> getAllowedFolders() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_allowedFoldersKey) ?? const [];
  }

  Future<void> setAllowedFolders(List<String> folders) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_allowedFoldersKey, folders);
  }

  Future<List<McpServerConfig>> getMcpServers() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_mcpServersKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(McpServerConfig.fromJson)
            .where((s) =>
                s.id.isNotEmpty &&
                (s.command.isNotEmpty || (s.url?.isNotEmpty ?? false)))
            .toList(growable: false);
      }
    } catch (_) {}
    return const [];
  }

  Future<void> setMcpServers(List<McpServerConfig> servers) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _mcpServersKey,
      jsonEncode(servers.map((s) => s.toJson()).toList(growable: false)),
    );
  }

  /// Persists explicit opt-in mappings from `serverId:sourceId` -> local folder path.
  Future<Map<String, String>> getLocalKnowledgeFolders() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_localKnowledgeFoldersKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
    } catch (_) {}
    return const {};
  }

  Future<void> setLocalKnowledgeFolder(String key, String folderPath) async {
    final prefs = await SharedPreferences.getInstance();
    final map = Map<String, String>.from(await getLocalKnowledgeFolders());
    map[key] = folderPath;
    await prefs.setString(_localKnowledgeFoldersKey, jsonEncode(map));
  }

  Future<void> removeLocalKnowledgeFolder(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final map = Map<String, String>.from(await getLocalKnowledgeFolders());
    map.remove(key);
    await prefs.setString(_localKnowledgeFoldersKey, jsonEncode(map));
  }
}
