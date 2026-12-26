import 'dart:convert';

class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.url,
    required this.name,
    this.lastWorkspaceId,
    this.lastAgentName,
    this.lastUserId,
  });

  final String id;
  final String url;
  final String name;
  final int? lastWorkspaceId;
  final String? lastAgentName;
  final String? lastUserId;

  ServerProfile copyWith({
    String? name,
    int? lastWorkspaceId,
    String? lastAgentName,
    String? lastUserId,
    bool clearWorkspace = false,
  }) {
    return ServerProfile(
      id: id,
      url: url,
      name: name ?? this.name,
      lastWorkspaceId:
          clearWorkspace ? null : (lastWorkspaceId ?? this.lastWorkspaceId),
      lastAgentName: lastAgentName ?? this.lastAgentName,
      lastUserId: lastUserId ?? this.lastUserId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'name': name,
        if (lastWorkspaceId != null) 'last_workspace_id': lastWorkspaceId,
        if (lastAgentName != null) 'last_agent_name': lastAgentName,
        if (lastUserId != null) 'last_user_id': lastUserId,
      };

  factory ServerProfile.fromJson(Map<String, dynamic> json) {
    return ServerProfile(
      id: (json['id'] as String?) ?? '',
      url: (json['url'] as String?) ?? '',
      name: (json['name'] as String?) ?? (json['url'] as String?) ?? 'MATE',
      lastWorkspaceId: (json['last_workspace_id'] as num?)?.toInt(),
      lastAgentName: json['last_agent_name'] as String?,
      lastUserId: json['last_user_id'] as String?,
    );
  }

  static String defaultNameFor(Uri uri) {
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }
}

class ServerInfo {
  const ServerInfo({
    required this.server,
    required this.version,
    required this.contract,
    required this.features,
  });

  final String server;
  final String version;
  final int contract;
  final List<String> features;

  bool get supportsAppSignIn => features.contains('app_sign_in');
  bool get supportsClientTools => features.contains('client_tools');
  bool get supportsClientToolRules => features.contains('client_tool_rules');
  bool get supportsNotifications => features.contains('notifications');
  bool get supportsOperatorInbox => features.contains('operator_inbox');
  bool get supportsSessionContext => features.contains('session_context');
  bool get supportsSkills => features.contains('skills');
  bool get supportsMemories => features.contains('memories');
  bool get supportsLocalKnowledge => features.contains('local_knowledge');

  factory ServerInfo.fromJson(Map<String, dynamic> json) {
    final rawFeatures = json['features'];
    return ServerInfo(
      server: (json['server'] as String?) ?? 'mate',
      version: (json['version'] as String?) ?? 'unknown',
      contract: (json['contract'] as num?)?.toInt() ?? 0,
      features: rawFeatures is List
          ? rawFeatures.map((e) => e.toString()).toList(growable: false)
          : const [],
    );
  }
}

class ClientMe {
  const ClientMe({
    required this.userId,
    required this.workspaceId,
    required this.workspaceRole,
    required this.isAdmin,
    required this.isPlatformAdmin,
  });

  final String userId;
  final int workspaceId;
  final String workspaceRole;
  final bool isAdmin;
  final bool isPlatformAdmin;

  factory ClientMe.fromJson(Map<String, dynamic> json) {
    return ClientMe(
      userId: (json['user_id'] as String?) ?? '',
      workspaceId: (json['workspace_id'] as num?)?.toInt() ?? 1,
      workspaceRole: (json['workspace_role'] as String?) ?? 'member',
      isAdmin: (json['is_admin'] as bool?) ?? false,
      isPlatformAdmin: (json['is_platform_admin'] as bool?) ?? false,
    );
  }
}

class Workspace {
  const Workspace({
    required this.id,
    required this.name,
    required this.role,
  });

  final int id;
  final String name;
  final String role;

  factory Workspace.fromJson(Map<String, dynamic> json) {
    return Workspace(
      id: (json['id'] as num).toInt(),
      name: (json['name'] as String?) ?? 'Workspace',
      role: (json['role'] as String?) ?? 'member',
    );
  }
}

class WorkspacesResponse {
  const WorkspacesResponse({
    required this.current,
    required this.workspaces,
  });

  final int current;
  final List<Workspace> workspaces;

  factory WorkspacesResponse.fromJson(Map<String, dynamic> json) {
    final rawList = json['workspaces'];
    return WorkspacesResponse(
      current: (json['current'] as num?)?.toInt() ?? 1,
      workspaces: rawList is List
          ? rawList
              .whereType<Map<String, dynamic>>()
              .map(Workspace.fromJson)
              .toList(growable: false)
          : const [],
    );
  }
}

class ConnectedApp {
  const ConnectedApp({
    required this.id,
    required this.clientId,
    required this.deviceName,
    this.createdAt,
    this.lastUsedAt,
  });

  final int id;
  final String clientId;
  final String deviceName;
  final DateTime? createdAt;
  final DateTime? lastUsedAt;

  factory ConnectedApp.fromJson(Map<String, dynamic> json) {
    return ConnectedApp(
      id: (json['id'] as num).toInt(),
      clientId: (json['client_id'] as String?) ?? '',
      deviceName: (json['device_name'] as String?) ?? 'Unknown device',
      createdAt: json['created_at'] is String
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      lastUsedAt: json['last_used_at'] is String
          ? DateTime.tryParse(json['last_used_at'] as String)
          : null,
    );
  }
}

class UsageLogEntry {
  const UsageLogEntry({
    required this.id,
    required this.agentName,
    required this.modelName,
    required this.promptTokens,
    required this.responseTokens,
    this.thoughtsTokens = 0,
    this.toolUseTokens = 0,
    this.userId,
    this.costUsd,
    this.status,
    this.timestamp,
  });

  final int id;
  final String agentName;
  final String modelName;
  final int promptTokens;
  final int responseTokens;
  final int thoughtsTokens;
  final int toolUseTokens;
  final String? userId;
  final double? costUsd;
  final String? status;
  final DateTime? timestamp;

  int get totalTokens =>
      promptTokens + responseTokens + thoughtsTokens + toolUseTokens;

  factory UsageLogEntry.fromJson(Map<String, dynamic> json) {
    return UsageLogEntry(
      id: (json['id'] as num?)?.toInt() ?? 0,
      agentName: (json['agent_name'] as String?) ?? '',
      modelName: (json['model_name'] as String?) ?? 'unknown',
      promptTokens: (json['prompt_tokens'] as num?)?.toInt() ?? 0,
      responseTokens: (json['response_tokens'] as num?)?.toInt() ?? 0,
      thoughtsTokens: (json['thoughts_tokens'] as num?)?.toInt() ?? 0,
      toolUseTokens: (json['tool_use_tokens'] as num?)?.toInt() ?? 0,
      userId: json['user_id'] as String?,
      costUsd: (json['cost_usd'] as num?)?.toDouble(),
      status: json['status'] as String?,
      timestamp: json['timestamp'] is String
          ? DateTime.tryParse(json['timestamp'] as String)
          : null,
    );
  }
}

class UsageLogsResponse {
  const UsageLogsResponse({
    required this.logs,
    required this.totalCount,
    required this.page,
    required this.totalPages,
  });

  final List<UsageLogEntry> logs;
  final int totalCount;
  final int page;
  final int totalPages;

  int get totalPromptTokens =>
      logs.fold<int>(0, (sum, e) => sum + e.promptTokens);
  int get totalResponseTokens =>
      logs.fold<int>(0, (sum, e) => sum + e.responseTokens);
  int get totalTokens => logs.fold<int>(0, (sum, e) => sum + e.totalTokens);
  double get totalCostUsd =>
      logs.fold<double>(0, (sum, e) => sum + (e.costUsd ?? 0));

  /// Filters [logs] client-side to entries within [window] ending at [now]
  /// and optionally to a specific [userId] (so admins see their own usage
  /// matching their user rate limits instead of all workspace users).
  UsageLogsResponse filterByDuration(
    Duration window, {
    DateTime? now,
    String? userId,
  }) {
    final cutoff = (now ?? DateTime.now()).toUtc().subtract(window);
    final targetUser = userId?.trim();
    final filtered = logs.where((e) {
      if (e.timestamp != null && e.timestamp!.toUtc().isBefore(cutoff)) {
        return false;
      }
      if (targetUser != null &&
          targetUser.isNotEmpty &&
          e.userId != null &&
          e.userId!.isNotEmpty &&
          e.userId != targetUser) {
        return false;
      }
      return true;
    }).toList(growable: false);
    final wasTrimmed = filtered.length < logs.length;
    return UsageLogsResponse(
      logs: filtered,
      totalCount: wasTrimmed ? filtered.length : totalCount,
      page: page,
      totalPages: wasTrimmed ? 1 : totalPages,
    );
  }

  factory UsageLogsResponse.fromJson(Map<String, dynamic> json) {
    final rawLogs = json['logs'];
    final pagination = json['pagination'];
    final totalCount = (json['total_records'] as num?)?.toInt() ??
        (pagination is Map<String, dynamic>
            ? (pagination['total_count'] as num?)?.toInt()
            : (json['total_count'] as num?)?.toInt());
    final page = (json['current_page'] as num?)?.toInt() ??
        (pagination is Map<String, dynamic>
            ? (pagination['page'] as num?)?.toInt()
            : (json['page'] as num?)?.toInt());
    final totalPages = (json['total_pages'] as num?)?.toInt() ??
        (pagination is Map<String, dynamic>
            ? (pagination['total_pages'] as num?)?.toInt()
            : null);
    final entries = rawLogs is List
        ? rawLogs
            .whereType<Map<String, dynamic>>()
            .map(UsageLogEntry.fromJson)
            .toList(growable: false)
        : const <UsageLogEntry>[];
    return UsageLogsResponse(
      logs: entries,
      totalCount: totalCount ?? entries.length,
      page: page ?? 1,
      totalPages: totalPages ?? 1,
    );
  }
}

class UserRateLimitConfig {
  const UserRateLimitConfig({
    required this.scope,
    required this.scopeId,
    this.requestsPerMinute,
    this.tokensPerHour,
    this.tokensPerDay,
    this.tokensPerMonth,
    this.maxTokensPerRequest,
    this.usdPerDay,
    this.usdPerMonth,
    this.actionOnLimit = 'block',
  });

  final String scope;
  final String scopeId;
  final int? requestsPerMinute;
  final int? tokensPerHour;
  final int? tokensPerDay;
  final int? tokensPerMonth;
  final int? maxTokensPerRequest;
  final double? usdPerDay;
  final double? usdPerMonth;
  final String actionOnLimit;

  bool get hasAnyLimit =>
      requestsPerMinute != null ||
      tokensPerHour != null ||
      tokensPerDay != null ||
      tokensPerMonth != null ||
      maxTokensPerRequest != null ||
      usdPerDay != null ||
      usdPerMonth != null;

  factory UserRateLimitConfig.fromJson(Map<String, dynamic> json) {
    return UserRateLimitConfig(
      scope: (json['scope'] as String?) ?? 'user',
      scopeId: (json['scope_id'] as String?) ?? '',
      requestsPerMinute: (json['requests_per_minute'] as num?)?.toInt(),
      tokensPerHour: (json['tokens_per_hour'] as num?)?.toInt(),
      tokensPerDay: (json['tokens_per_day'] as num?)?.toInt(),
      tokensPerMonth: (json['tokens_per_month'] as num?)?.toInt(),
      maxTokensPerRequest: (json['max_tokens_per_request'] as num?)?.toInt(),
      usdPerDay: (json['usd_per_day'] as num?)?.toDouble(),
      usdPerMonth: (json['usd_per_month'] as num?)?.toDouble(),
      actionOnLimit: (json['action_on_limit'] as String?) ?? 'block',
    );
  }
}

class RateLimitUsageSnapshot {
  const RateLimitUsageSnapshot({
    this.requestsLastMin = 0,
    this.tokensLastHour = 0,
    this.tokensLastDay = 0,
    this.tokensLastMonth = 0,
    this.usdLastDay = 0,
    this.usdLastMonth = 0,
  });

  final int requestsLastMin;
  final int tokensLastHour;
  final int tokensLastDay;
  final int tokensLastMonth;
  final double usdLastDay;
  final double usdLastMonth;

  factory RateLimitUsageSnapshot.fromJson(Map<String, dynamic> json) {
    return RateLimitUsageSnapshot(
      requestsLastMin: (json['requests_last_min'] as num?)?.toInt() ?? 0,
      tokensLastHour: (json['tokens_last_hour'] as num?)?.toInt() ?? 0,
      tokensLastDay: (json['tokens_last_day'] as num?)?.toInt() ?? 0,
      tokensLastMonth: (json['tokens_last_month'] as num?)?.toInt() ?? 0,
      usdLastDay: (json['usd_last_day'] as num?)?.toDouble() ?? 0,
      usdLastMonth: (json['usd_last_month'] as num?)?.toDouble() ?? 0,
    );
  }
}

class UserRateLimitStatus {
  const UserRateLimitStatus({
    required this.config,
    required this.usage,
  });

  final UserRateLimitConfig config;
  final RateLimitUsageSnapshot usage;
}

class AgentCompactionConfig {
  const AgentCompactionConfig({
    this.enabled = false,
    this.mode,
    this.interval,
    this.overlapSize,
    this.tokenThreshold,
    this.summarizerModel,
  });

  final bool enabled;
  final String? mode; // 'invocations' | 'tokens'
  final int? interval;
  final int? overlapSize;
  final int? tokenThreshold;
  final String? summarizerModel;

  factory AgentCompactionConfig.fromJson(Map<String, dynamic> json) {
    return AgentCompactionConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      mode: json['mode'] as String?,
      interval: (json['interval'] as num?)?.toInt(),
      overlapSize: (json['overlap_size'] as num?)?.toInt(),
      tokenThreshold: (json['token_threshold'] as num?)?.toInt(),
      summarizerModel: json['summarizer_model'] as String?,
    );
  }
}

class AgentCacheConfig {
  const AgentCacheConfig({
    this.enabled = false,
    this.minTokens,
    this.ttlSeconds,
    this.cacheIntervals,
  });

  final bool enabled;
  final int? minTokens;
  final int? ttlSeconds;
  final int? cacheIntervals;

  factory AgentCacheConfig.fromJson(Map<String, dynamic> json) {
    return AgentCacheConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      minTokens: (json['min_tokens'] as num?)?.toInt(),
      ttlSeconds: (json['ttl_seconds'] as num?)?.toInt(),
      cacheIntervals: (json['cache_intervals'] as num?)?.toInt(),
    );
  }
}

class AgentSetupBreakdown {
  const AgentSetupBreakdown({
    this.systemPromptTokens,
    this.serverToolCatalogTokens,
    this.serverMcpTokens,
    this.skillsTokens,
    this.memoriesTokens,
  });

  final int? systemPromptTokens;
  final int? serverToolCatalogTokens;
  final int? serverMcpTokens;
  final int? skillsTokens;
  final int? memoriesTokens;

  bool get hasAny =>
      (systemPromptTokens ?? 0) > 0 ||
      (serverToolCatalogTokens ?? 0) > 0 ||
      (serverMcpTokens ?? 0) > 0 ||
      (skillsTokens ?? 0) > 0 ||
      (memoriesTokens ?? 0) > 0;

  factory AgentSetupBreakdown.fromJson(Map<String, dynamic> json) {
    return AgentSetupBreakdown(
      systemPromptTokens: (json['system_prompt_tokens'] as num?)?.toInt(),
      serverToolCatalogTokens:
          (json['server_tool_catalog_tokens'] as num?)?.toInt(),
      serverMcpTokens: (json['server_mcp_tokens'] as num?)?.toInt(),
      skillsTokens: (json['skills_tokens'] as num?)?.toInt(),
      memoriesTokens: (json['memories_tokens'] as num?)?.toInt(),
    );
  }
}

/// Response of `GET /api/client/context?agent=<name>` (`session_context` feature).
class AgentContextInfo {
  const AgentContextInfo({
    required this.agent,
    this.model,
    this.contextWindow,
    this.compaction = const AgentCompactionConfig(),
    this.cache = const AgentCacheConfig(),
    this.setupBreakdown = const AgentSetupBreakdown(),
  });

  final String agent;
  final String? model;
  final int? contextWindow;
  final AgentCompactionConfig compaction;
  final AgentCacheConfig cache;
  final AgentSetupBreakdown setupBreakdown;

  factory AgentContextInfo.fromJson(Map<String, dynamic> json) {
    final rawCompaction = json['compaction'];
    final rawCache = json['cache'];
    final rawSetup = json['setup_breakdown'];
    return AgentContextInfo(
      agent: (json['agent'] as String?) ?? '',
      model: json['model'] as String?,
      contextWindow: (json['context_window'] as num?)?.toInt(),
      compaction: rawCompaction is Map<String, dynamic>
          ? AgentCompactionConfig.fromJson(rawCompaction)
          : const AgentCompactionConfig(),
      cache: rawCache is Map<String, dynamic>
          ? AgentCacheConfig.fromJson(rawCache)
          : const AgentCacheConfig(),
      setupBreakdown: rawSetup is Map<String, dynamic>
          ? AgentSetupBreakdown.fromJson(rawSetup)
          : const AgentSetupBreakdown(),
    );
  }
}

/// Summary of an agent's skill from `GET /api/client/skills?agent=<name>`.
class AgentSkillInfo {
  const AgentSkillInfo({
    required this.name,
    this.description = '',
  });

  final String name;
  final String description;

  factory AgentSkillInfo.fromJson(Map<String, dynamic> json) {
    return AgentSkillInfo(
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
    );
  }
}

class WorkspaceSkillSummary {
  const WorkspaceSkillSummary({
    required this.id,
    required this.name,
    this.description = '',
    this.version = 1,
    this.updatedAt,
    this.agentsUsing = const [],
  });

  final int id;
  final String name;
  final String description;
  final int version;
  final String? updatedAt;
  final List<String> agentsUsing;

  factory WorkspaceSkillSummary.fromJson(Map<String, dynamic> json) {
    final rawAgents = json['agents'] ?? json['agents_using'];
    return WorkspaceSkillSummary(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      version: (json['version'] as num?)?.toInt() ?? 1,
      updatedAt: json['updated_at'] as String?,
      agentsUsing: rawAgents is List
          ? rawAgents.map((e) => e.toString()).toList(growable: false)
          : const [],
    );
  }
}

class WorkspaceSkillDetail {
  const WorkspaceSkillDetail({
    required this.id,
    required this.name,
    this.description = '',
    this.version = 1,
    this.skillMd = '',
    this.files = const {},
  });

  final int id;
  final String name;
  final String description;
  final int version;
  final String skillMd;
  final Map<String, String> files;

  factory WorkspaceSkillDetail.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'];
    final parsedFiles = <String, String>{};
    if (rawFiles is Map) {
      for (final e in rawFiles.entries) {
        parsedFiles[e.key.toString()] = e.value?.toString() ?? '';
      }
    }
    return WorkspaceSkillDetail(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      version: (json['version'] as num?)?.toInt() ?? 1,
      skillMd: (json['skill_md'] as String?) ?? '',
      files: parsedFiles,
    );
  }
}

class SkillCatalogItem {
  const SkillCatalogItem({
    required this.name,
    this.description = '',
    this.skillMd = '',
    this.files = const {},
    this.inWorkspace = false,
  });

  final String name;
  final String description;
  final String skillMd;
  final Map<String, String> files;
  final bool inWorkspace;

  factory SkillCatalogItem.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'];
    final parsedFiles = <String, String>{};
    if (rawFiles is Map) {
      for (final e in rawFiles.entries) {
        parsedFiles[e.key.toString()] = e.value?.toString() ?? '';
      }
    }
    return SkillCatalogItem(
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      skillMd: (json['skill_md'] as String?) ?? '',
      files: parsedFiles,
      inWorkspace: (json['in_workspace'] as bool?) ?? false,
    );
  }
}

class GeneratedSkillDraft {
  const GeneratedSkillDraft({
    required this.skillMd,
    this.files = const {},
    this.errors = const [],
    this.notes = const [],
    this.model,
  });

  final String skillMd;
  final Map<String, String> files;
  final List<String> errors;
  final List<String> notes;
  final String? model;

  factory GeneratedSkillDraft.fromJson(Map<String, dynamic> json) {
    final check = json['check'] is Map<String, dynamic>
        ? json['check'] as Map<String, dynamic>
        : json;
    final rawFiles = check['files'];
    final parsedFiles = <String, String>{};
    if (rawFiles is Map) {
      for (final e in rawFiles.entries) {
        parsedFiles[e.key.toString()] = e.value?.toString() ?? '';
      }
    }
    return GeneratedSkillDraft(
      skillMd: (check['skill_md'] as String?) ?? '',
      files: parsedFiles,
      errors: check['errors'] is List
          ? (check['errors'] as List).map((e) => e.toString()).toList(growable: false)
          : const [],
      notes: check['notes'] is List
          ? (check['notes'] as List).map((e) => e.toString()).toList(growable: false)
          : const [],
      model: json['model'] as String?,
    );
  }
}

class DashboardAgentConfig {
  const DashboardAgentConfig({
    required this.id,
    required this.name,
    this.type = 'llm',
    this.description = '',
    this.instruction = '',
    this.modelName = '',
    this.projectId,
    this.skills = const [],
    this.toolConfig = const {},
    this.parentAgents = const [],
    this.raw = const {},
  });

  final int id;
  final String name;
  final String type;
  final String description;
  final String instruction;
  final String modelName;
  final int? projectId;
  final List<String> skills;
  final Map<String, dynamic> toolConfig;
  final List<String> parentAgents;
  final Map<String, dynamic> raw;

  bool get clientToolsEnabled => toolConfig['client_tools'] == true;
  bool get isRootAgent => parentAgents.isEmpty;
  bool get isHardcoded => raw['hardcoded'] == true;

  factory DashboardAgentConfig.fromJson(Map<String, dynamic> json) {
    var parsedSkills = <String>[];
    final rawToolCfg = json['tool_config'];
    Map<String, dynamic> toolMap = const {};
    if (rawToolCfg is Map<String, dynamic>) {
      toolMap = Map<String, dynamic>.from(rawToolCfg);
    } else if (rawToolCfg is String && rawToolCfg.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawToolCfg);
        if (decoded is Map<String, dynamic>) {
          toolMap = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    final rawSkills = toolMap['skills'];
    if (rawSkills is List) {
      parsedSkills = rawSkills.map((e) => e.toString()).toList(growable: false);
    }
    var parsedParents = <String>[];
    final rawParents = json['parent_agents'];
    if (rawParents is List) {
      parsedParents =
          rawParents.map((e) => e.toString()).toList(growable: false);
    } else if (rawParents is String && rawParents.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawParents);
        if (decoded is List) {
          parsedParents =
              decoded.map((e) => e.toString()).toList(growable: false);
        }
      } catch (_) {}
    }
    return DashboardAgentConfig(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      type: (json['type'] as String?) ?? 'llm',
      description: (json['description'] as String?) ?? '',
      instruction: (json['instruction'] as String?) ?? '',
      modelName: (json['model_name'] as String?) ?? '',
      projectId: (json['project_id'] as num?)?.toInt(),
      skills: parsedSkills,
      toolConfig: toolMap,
      parentAgents: parsedParents,
      raw: json,
    );
  }
}

class DashboardProject {
  const DashboardProject({
    required this.id,
    required this.name,
    this.description = '',
  });

  final int id;
  final String name;
  final String description;

  factory DashboardProject.fromJson(Map<String, dynamic> json) {
    return DashboardProject(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
    );
  }
}

class GeneratedAgentDraft {
  const GeneratedAgentDraft({
    required this.name,
    this.type = 'llm',
    required this.description,
    required this.instruction,
    this.modelName = '',
    this.skills = const [],
    this.toolConfig = const {},
    this.generatorModel,
    this.notes = const [],
  });

  final String name;
  final String type;
  final String description;
  final String instruction;
  final String modelName;
  final List<String> skills;
  final Map<String, dynamic> toolConfig;
  final String? generatorModel;
  final List<String> notes;

  factory GeneratedAgentDraft.fromJson(Map<String, dynamic> json) {
    final rawSkills = json['skills'];
    final rawToolCfg = json['tool_config'];
    final rawNotes = json['notes'];
    return GeneratedAgentDraft(
      name: (json['name'] as String?) ?? '',
      type: (json['type'] as String?) ?? 'llm',
      description: (json['description'] as String?) ?? '',
      instruction: (json['instruction'] as String?) ?? '',
      modelName: (json['model_name'] as String?) ?? '',
      skills: rawSkills is List
          ? rawSkills.map((e) => e.toString()).toList(growable: false)
          : const [],
      toolConfig: rawToolCfg is Map<String, dynamic>
          ? Map<String, dynamic>.from(rawToolCfg)
          : const {},
      generatorModel: json['generator_model'] as String?,
      notes: rawNotes is List
          ? rawNotes.map((e) => e.toString()).toList(growable: false)
          : const [],
    );
  }
}
