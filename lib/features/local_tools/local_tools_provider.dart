import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/chat_models.dart';
import '../servers/server_providers.dart';
import '../terminal/terminal_provider.dart';
import 'allowed_folders_service.dart';
import 'code_executor_service.dart';
import 'local_tools_limits.dart';
import 'local_tools_models.dart';
import 'mcp_manager.dart';

class PendingLocalToolPrompt {
  PendingLocalToolPrompt({
    required this.callId,
    required this.toolName,
    required this.sourceLabel,
    required this.args,
    required this.completer,
  });

  final String callId;
  final String toolName;
  final String sourceLabel;
  final Map<String, dynamic> args;
  final Completer<LocalToolApprovalDecision> completer;
}

class LocalToolsState {
  const LocalToolsState({
    this.activeAgentName,
    this.activeAgentKey,
    this.enabled = false,
    this.codeExecutorEnabled = false,
    this.approvalMode = ToolApprovalMode.ask,
    this.allowedFolders = const [],
    this.enabledMcpServerIds = const {},
    this.mcpServers = const [],
    this.serverStatuses = const {},
    this.activeTools = const [],
    this.sessionApprovedTools = const {},
    this.pendingPrompt,
  });

  final String? activeAgentName;
  final String? activeAgentKey;
  final bool enabled;
  final bool codeExecutorEnabled;
  final ToolApprovalMode approvalMode;
  final List<String> allowedFolders;
  final Set<String> enabledMcpServerIds;
  final List<McpServerConfig> mcpServers;
  final Map<String, McpServerRuntimeStatus> serverStatuses;
  final List<LocalToolDescriptor> activeTools;
  final Map<String, Set<String>> sessionApprovedTools;
  final PendingLocalToolPrompt? pendingPrompt;

  bool get isTurbo => approvalMode == ToolApprovalMode.turbo;

  List<ClientToolDeclaration> get activeDeclarations => enabled
      ? activeTools.map((t) => t.declaration).toList(growable: false)
      : const [];

  /// Read-only local tool declarations safe for unattended scheduled runs.
  List<ClientToolDeclaration> get readOnlyDeclarations => enabled
      ? activeTools
          .where((t) => LocalToolsNotifier.isReadOnlyLocalTool(t.declaration.name))
          .map((t) => t.declaration)
          .toList(growable: false)
      : const [];

  LocalToolsState copyWith({
    String? activeAgentName,
    String? activeAgentKey,
    bool? enabled,
    bool? codeExecutorEnabled,
    ToolApprovalMode? approvalMode,
    List<String>? allowedFolders,
    Set<String>? enabledMcpServerIds,
    List<McpServerConfig>? mcpServers,
    Map<String, McpServerRuntimeStatus>? serverStatuses,
    List<LocalToolDescriptor>? activeTools,
    Map<String, Set<String>>? sessionApprovedTools,
    PendingLocalToolPrompt? pendingPrompt,
    bool clearPendingPrompt = false,
  }) {
    return LocalToolsState(
      activeAgentName: activeAgentName ?? this.activeAgentName,
      activeAgentKey: activeAgentKey ?? this.activeAgentKey,
      enabled: enabled ?? this.enabled,
      codeExecutorEnabled: codeExecutorEnabled ?? this.codeExecutorEnabled,
      approvalMode: approvalMode ?? this.approvalMode,
      allowedFolders: allowedFolders ?? this.allowedFolders,
      enabledMcpServerIds: enabledMcpServerIds ?? this.enabledMcpServerIds,
      mcpServers: mcpServers ?? this.mcpServers,
      serverStatuses: serverStatuses ?? this.serverStatuses,
      activeTools: activeTools ?? this.activeTools,
      sessionApprovedTools: sessionApprovedTools ?? this.sessionApprovedTools,
      pendingPrompt:
          clearPendingPrompt ? null : (pendingPrompt ?? this.pendingPrompt),
    );
  }
}

const _builtInTimeTool = LocalToolDescriptor(
  sourceLabel: 'Built-in',
  declaration: ClientToolDeclaration(
    name: 'get_local_time',
    description:
        'Returns the current local date, time, and timezone on the user desktop.',
    parameters: {
      'type': 'object',
      'properties': <String, dynamic>{},
    },
  ),
);

class LocalToolsNotifier extends Notifier<LocalToolsState> {
  static const Set<String> readOnlyLocalToolNames = {
    'get_local_time',
    AllowedFoldersService.listDirToolName,
    AllowedFoldersService.readFileToolName,
    AllowedFoldersService.grepToolName,
    AllowedFoldersService.findFilesToolName,
  };

  /// Returns true only for built-in read-only local tools that are safe to
  /// invoke during unattended scheduled automations.
  static bool isReadOnlyLocalTool(String toolName) =>
      readOnlyLocalToolNames.contains(toolName);

  final _mcpManager = McpManager();
  Map<String, AgentLocalToolsConfig> _agentConfigs = {};
  bool _loaded = false;
  AgentLocalToolsConfig? _legacySeed;

  @override
  LocalToolsState build() {
    ref.onDispose(() {
      unawaited(_mcpManager.disconnectAll());
    });
    Future.microtask(_loadSaved);
    return LocalToolsState(
      activeTools: LocalToolsLimits.enforceToolListLimits(const [_builtInTimeTool]),
    );
  }

  Future<void> _loadSaved() async {
    final settings = ref.read(localSettingsProvider);
    final servers = await settings.getMcpServers();
    final configs = Map<String, AgentLocalToolsConfig>.from(
      await settings.getAgentToolsConfigs(),
    );
    _agentConfigs = configs;
    if (configs.isEmpty) {
      final legacyEnabled = await settings.getLocalToolsEnabled();
      final legacyCodeExec = await settings.getCodeExecutorEnabled();
      final legacyFolders = await settings.getAllowedFolders();
      if (legacyEnabled || legacyCodeExec || legacyFolders.isNotEmpty) {
        _legacySeed = AgentLocalToolsConfig(
          enabled: legacyEnabled,
          codeExecutorEnabled: legacyCodeExec,
          allowedFolders: legacyFolders,
          enabledMcpServerIds: servers.map((s) => s.id).toSet(),
        );
      }
    }
    _loaded = true;

    final key = state.activeAgentKey;
    if (key != null) {
      final cfg = _resolveConfigForKey(key);
      state = state.copyWith(
        enabled: cfg.enabled,
        codeExecutorEnabled: cfg.codeExecutorEnabled,
        approvalMode: cfg.approvalMode,
        allowedFolders: cfg.allowedFolders,
        enabledMcpServerIds: cfg.enabledMcpServerIds,
        mcpServers: servers,
        activeTools: _recomputeActiveTools(
          cfg.allowedFolders,
          codeExecutor: cfg.codeExecutorEnabled,
          enabledMcpIds: cfg.enabledMcpServerIds,
        ),
      );
    } else {
      state = state.copyWith(mcpServers: servers);
    }
  }

  AgentLocalToolsConfig _resolveConfigForKey(String agentKey) {
    final existing = _agentConfigs[agentKey];
    if (existing != null) return existing;
    if (_legacySeed != null) {
      final seed = _legacySeed!;
      _legacySeed = null;
      _agentConfigs[agentKey] = seed;
      unawaited(
        ref.read(localSettingsProvider).setAgentToolsConfig(agentKey, seed),
      );
      return seed;
    }
    return const AgentLocalToolsConfig();
  }

  Future<void> setActiveAgent({
    required String serverId,
    required String? agentName,
  }) async {
    if (agentName == null || agentName.isEmpty) return;
    final key = '$serverId::$agentName';
    if (state.activeAgentKey == key && _loaded) return;

    if (!_loaded) {
      state = state.copyWith(activeAgentName: agentName, activeAgentKey: key);
      await _loadSaved();
      return;
    }

    final cfg = _resolveConfigForKey(key);
    state = state.copyWith(
      activeAgentName: agentName,
      activeAgentKey: key,
      enabled: cfg.enabled,
      codeExecutorEnabled: cfg.codeExecutorEnabled,
      approvalMode: cfg.approvalMode,
      allowedFolders: cfg.allowedFolders,
      enabledMcpServerIds: cfg.enabledMcpServerIds,
      activeTools: _recomputeActiveTools(
        cfg.allowedFolders,
        codeExecutor: cfg.codeExecutorEnabled,
        enabledMcpIds: cfg.enabledMcpServerIds,
      ),
    );
  }

  void _persistActiveAgentConfig() {
    final key = state.activeAgentKey;
    if (key == null) return;
    final cfg = AgentLocalToolsConfig(
      enabled: state.enabled,
      codeExecutorEnabled: state.codeExecutorEnabled,
      approvalMode: state.approvalMode,
      allowedFolders: state.allowedFolders,
      enabledMcpServerIds: state.enabledMcpServerIds,
    );
    _agentConfigs[key] = cfg;
    unawaited(
      ref.read(localSettingsProvider).setAgentToolsConfig(key, cfg),
    );
  }

  void setEnabled(bool value) {
    state = state.copyWith(enabled: value);
    _persistActiveAgentConfig();
  }

  void setApprovalMode(ToolApprovalMode mode) {
    state = state.copyWith(approvalMode: mode);
    _persistActiveAgentConfig();
  }

  void setCodeExecutorEnabled(bool value) {
    state = state.copyWith(
      codeExecutorEnabled: value,
      activeTools: _recomputeActiveTools(
        state.allowedFolders,
        codeExecutor: value,
      ),
    );
    _persistActiveAgentConfig();
  }

  void toggleMcpForActiveAgent(String serverId, bool enabled) {
    final next = Set<String>.from(state.enabledMcpServerIds);
    if (enabled) {
      next.add(serverId);
    } else {
      next.remove(serverId);
    }
    state = state.copyWith(
      enabledMcpServerIds: next,
      activeTools: _recomputeActiveTools(
        state.allowedFolders,
        enabledMcpIds: next,
      ),
    );
    _persistActiveAgentConfig();
  }

  List<String> mcpLogsFor(String serverId) => _mcpManager.logsFor(serverId);

  Future<void> addAllowedFolder(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty || state.allowedFolders.contains(trimmed)) return;
    final next = [...state.allowedFolders, trimmed];
    state = state.copyWith(
      allowedFolders: next,
      activeTools: _recomputeActiveTools(next),
    );
    _persistActiveAgentConfig();
  }

  /// Sets [path] as the primary (first) project folder, adding it if needed
  /// and optionally enabling local tools in one click.
  Future<void> setPrimaryFolder(String path, {bool enableTools = true}) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return;
    final rest = state.allowedFolders.where((f) => f != trimmed);
    final next = [trimmed, ...rest];
    state = state.copyWith(
      enabled: enableTools ? true : state.enabled,
      allowedFolders: next,
      activeTools: _recomputeActiveTools(next),
    );
    _persistActiveAgentConfig();
  }

  Future<void> removeAllowedFolder(String path) async {
    final next =
        state.allowedFolders.where((f) => f != path).toList(growable: false);
    state = state.copyWith(
      allowedFolders: next,
      activeTools: _recomputeActiveTools(next),
    );
    _persistActiveAgentConfig();
  }

  Future<void> addMcpServer({
    required String name,
    required McpTransportType transportType,
    String command = '',
    List<String> args = const [],
    String? url,
    String? bearerToken,
    Map<String, String> env = const {},
  }) async {
    final id = 'mcp_${DateTime.now().microsecondsSinceEpoch}';
    final fallbackName =
        transportType == McpTransportType.http ? (url ?? 'Remote MCP') : command;
    final config = McpServerConfig(
      id: id,
      name: name.trim().isEmpty ? fallbackName.trim() : name.trim(),
      transportType: transportType,
      command: command.trim(),
      args: args,
      url: url?.trim(),
      bearerToken: bearerToken?.trim(),
      env: env,
    );
    final next = [...state.mcpServers, config];
    await ref.read(localSettingsProvider).setMcpServers(next);
    state = state.copyWith(mcpServers: next);
  }

  Future<int> importMcpServers(List<McpServerConfig> imported) async {
    final existingNames =
        state.mcpServers.map((s) => s.name.toLowerCase()).toSet();
    final toAdd = <McpServerConfig>[];
    for (final s in imported) {
      if (existingNames.add(s.name.toLowerCase())) {
        toAdd.add(s);
      }
    }
    if (toAdd.isEmpty) return 0;
    final next = [...state.mcpServers, ...toAdd];
    await ref.read(localSettingsProvider).setMcpServers(next);
    state = state.copyWith(mcpServers: next);
    return toAdd.length;
  }

  Future<void> removeMcpServer(String id) async {
    await _mcpManager.disconnectServer(id);
    final next =
        state.mcpServers.where((s) => s.id != id).toList(growable: false);
    await ref.read(localSettingsProvider).setMcpServers(next);
    final statuses = Map<String, McpServerRuntimeStatus>.from(
      state.serverStatuses,
    )..remove(id);
    state = state.copyWith(
      mcpServers: next,
      serverStatuses: statuses,
      activeTools: _recomputeActiveTools(state.allowedFolders),
    );
  }

  Future<void> connectMcpServer(McpServerConfig config) async {
    final statuses = Map<String, McpServerRuntimeStatus>.from(
      state.serverStatuses,
    );
    statuses[config.id] = const McpServerRuntimeStatus(isConnecting: true);
    state = state.copyWith(serverStatuses: statuses);

    try {
      final tools = await _mcpManager.connectServer(config);
      final updated = Map<String, McpServerRuntimeStatus>.from(
        state.serverStatuses,
      );
      updated[config.id] = McpServerRuntimeStatus(
        isConnected: true,
        toolCount: tools.length,
      );
      final nextMcpIds = {...state.enabledMcpServerIds, config.id};
      state = state.copyWith(
        serverStatuses: updated,
        enabledMcpServerIds: nextMcpIds,
        activeTools: _recomputeActiveTools(
          state.allowedFolders,
          enabledMcpIds: nextMcpIds,
        ),
      );
      _persistActiveAgentConfig();
    } catch (e) {
      final updated = Map<String, McpServerRuntimeStatus>.from(
        state.serverStatuses,
      );
      updated[config.id] = McpServerRuntimeStatus(
        isConnected: false,
        error: e.toString(),
      );
      state = state.copyWith(serverStatuses: updated);
    }
  }

  Future<void> disconnectMcpServer(String id) async {
    await _mcpManager.disconnectServer(id);
    final updated = Map<String, McpServerRuntimeStatus>.from(
      state.serverStatuses,
    );
    updated[id] = const McpServerRuntimeStatus(isConnected: false);
    state = state.copyWith(
      serverStatuses: updated,
      activeTools: _recomputeActiveTools(state.allowedFolders),
    );
  }

  void resolvePrompt(LocalToolApprovalDecision decision) {
    final prompt = state.pendingPrompt;
    if (prompt == null) return;
    if (!prompt.completer.isCompleted) {
      prompt.completer.complete(decision);
    }
    state = state.copyWith(clearPendingPrompt: true);
  }

  /// Requests user approval (unless already allowed for this session) and
  /// executes the local tool call with 256 KB result cap.
  ///
  /// Security invariants:
  /// - `local_run_code` ALWAYS requires explicit per-call user approval,
  ///   even when Turbo mode is enabled (cannot be session-approved).
  /// - When [unattended] is true (e.g. scheduled automations), only built-in
  ///   read-only local tools are allowed; code execution, file writes, and
  ///   MCP tools are rejected immediately without prompting.
  Future<Map<String, dynamic>> executeWithApproval({
    required String sessionId,
    required FunctionCallPart call,
    bool unattended = false,
  }) async {
    final descriptor = _findDescriptor(call.name);
    if (descriptor == null) {
      return {'error': 'Unknown local tool: ${call.name}'};
    }

    if (unattended) {
      if (!isReadOnlyLocalTool(call.name)) {
        return {
          'error':
              'Blocked: scheduled automations are restricted to read-only local tools.',
        };
      }
    } else {
      final isCodeExec = call.name == CodeExecutorService.runCodeToolName ||
          call.name == CodeExecutorService.runCommandToolName;
      final approvedSet = state.sessionApprovedTools[sessionId] ?? const {};
      // Code execution ALWAYS asks — even in Turbo mode — to prevent prompt
      // injection from executing arbitrary code without an explicit click.
      final requiresPrompt =
          isCodeExec || (!state.isTurbo && !approvedSet.contains(call.name));
      if (requiresPrompt) {
        final completer = Completer<LocalToolApprovalDecision>();
        state = state.copyWith(
          pendingPrompt: PendingLocalToolPrompt(
            callId: call.id,
            toolName: call.name,
            sourceLabel: descriptor.sourceLabel,
            args: call.args,
            completer: completer,
          ),
        );

        final decision = await completer.future;
        if (decision == LocalToolApprovalDecision.reject) {
          return {'error': 'User rejected local tool execution.'};
        }
        if (!isCodeExec &&
            decision == LocalToolApprovalDecision.alwaysForSession) {
          final nextMap = Map<String, Set<String>>.from(
            state.sessionApprovedTools,
          );
          nextMap[sessionId] = {...approvedSet, call.name};
          state = state.copyWith(sessionApprovedTools: nextMap);
        }
      }
    }

    if (call.name == _builtInTimeTool.name) {
      final now = DateTime.now();
      return {
        'iso': now.toIso8601String(),
        'timezone': now.timeZoneName,
        'utc_offset_minutes': now.timeZoneOffset.inMinutes,
      };
    }

    if (AllowedFoldersService.isFolderTool(call.name)) {
      return AllowedFoldersService.executeFolderTool(
        toolName: call.name,
        args: call.args,
        allowedRoots: state.allowedFolders,
      );
    }

    if (call.name == CodeExecutorService.runCommandToolName) {
      if (!state.codeExecutorEnabled) {
        return {'error': 'Local code/shell executor is disabled in settings.'};
      }
      final command = (call.args['command'] as String?) ?? '';
      final timeout = (call.args['timeout_seconds'] as num?)?.toInt() ?? 30;
      final requestedDir = (call.args['working_dir'] as String?)?.trim();
      String? workDir;
      if (state.allowedFolders.isNotEmpty) {
        if (requestedDir != null && requestedDir.isNotEmpty) {
          try {
            workDir = AllowedFoldersService.resolveAllowedPath(
              requestedPath: requestedDir,
              allowedRoots: state.allowedFolders,
            );
          } catch (_) {
            return {
              'error': 'working_dir "$requestedDir" is outside allowed folders.',
            };
          }
        } else {
          workDir = state.allowedFolders.first;
        }
      }
      final res = await CodeExecutorService.executeCommand(
        command: command,
        workingDirectory: workDir,
        timeoutSeconds: timeout,
      );
      ref.read(terminalProvider.notifier).recordAgentExecution(
            language: 'shell',
            code: command,
            result: res,
            workingDirectory: workDir,
          );
      return res.toJson();
    }

    if (call.name == CodeExecutorService.runCodeToolName) {
      if (!state.codeExecutorEnabled) {
        return {'error': 'Local code executor is disabled in settings.'};
      }
      final language = (call.args['language'] as String?) ?? '';
      final code = (call.args['code'] as String?) ?? '';
      final timeout = (call.args['timeout_seconds'] as num?)?.toInt() ?? 15;
      final requestedDir = (call.args['working_dir'] as String?)?.trim();
      String? workDir;
      if (state.allowedFolders.isNotEmpty) {
        if (requestedDir != null && requestedDir.isNotEmpty) {
          try {
            workDir = AllowedFoldersService.resolveAllowedPath(
              requestedPath: requestedDir,
              allowedRoots: state.allowedFolders,
            );
          } catch (e) {
            return {
              'error': 'working_dir "$requestedDir" is outside allowed folders.',
            };
          }
        } else {
          workDir = state.allowedFolders.first;
        }
      }
      final res = await CodeExecutorService.executeSnippet(
        language: language,
        code: code,
        workingDirectory: workDir,
        timeoutSeconds: timeout,
      );
      ref.read(terminalProvider.notifier).recordAgentExecution(
            language: language,
            code: code,
            result: res,
            workingDirectory: workDir,
          );
      return res.toJson();
    }

    if (descriptor.mcpServerId != null && descriptor.mcpOriginalName != null) {
      return _mcpManager.callTool(
        serverId: descriptor.mcpServerId!,
        originalToolName: descriptor.mcpOriginalName!,
        args: call.args,
      );
    }

    return {'error': 'No executor registered for local tool: ${call.name}'};
  }

  LocalToolDescriptor? _findDescriptor(String name) {
    for (final t in state.activeTools) {
      if (t.name == name) return t;
    }
    return null;
  }

  List<LocalToolDescriptor> _recomputeActiveTools(
    List<String> folders, {
    bool? codeExecutor,
    Set<String>? enabledMcpIds,
  }) {
    final execEnabled = codeExecutor ?? state.codeExecutorEnabled;
    final mcpFilter = enabledMcpIds ?? state.enabledMcpServerIds;
    final candidates = <LocalToolDescriptor>[
      _builtInTimeTool,
      ...AllowedFoldersService.buildFolderTools(folders),
      if (execEnabled) CodeExecutorService.buildToolDescriptor(),
      if (execEnabled) CodeExecutorService.buildRunCommandToolDescriptor(),
      for (final tool in _mcpManager.allTools)
        if (tool.mcpServerId != null && mcpFilter.contains(tool.mcpServerId))
          tool,
    ];
    return LocalToolsLimits.enforceToolListLimits(candidates);
  }
}

final localToolsProvider =
    NotifierProvider<LocalToolsNotifier, LocalToolsState>(
  LocalToolsNotifier.new,
);
