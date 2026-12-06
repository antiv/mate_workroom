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
  bool get supportsNotifications => features.contains('notifications');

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
  final double? costUsd;
  final String? status;
  final DateTime? timestamp;

  int get totalTokens => promptTokens + responseTokens + thoughtsTokens;

  factory UsageLogEntry.fromJson(Map<String, dynamic> json) {
    return UsageLogEntry(
      id: (json['id'] as num?)?.toInt() ?? 0,
      agentName: (json['agent_name'] as String?) ?? '',
      modelName: (json['model_name'] as String?) ?? 'unknown',
      promptTokens: (json['prompt_tokens'] as num?)?.toInt() ?? 0,
      responseTokens: (json['response_tokens'] as num?)?.toInt() ?? 0,
      thoughtsTokens: (json['thoughts_tokens'] as num?)?.toInt() ?? 0,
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

  factory UsageLogsResponse.fromJson(Map<String, dynamic> json) {
    final rawLogs = json['logs'];
    final pagination = json['pagination'];
    final totalCount = pagination is Map<String, dynamic>
        ? (pagination['total_count'] as num?)?.toInt()
        : (json['total_count'] as num?)?.toInt();
    final page = pagination is Map<String, dynamic>
        ? (pagination['page'] as num?)?.toInt()
        : (json['page'] as num?)?.toInt();
    final totalPages = pagination is Map<String, dynamic>
        ? (pagination['total_pages'] as num?)?.toInt()
        : (json['total_pages'] as num?)?.toInt();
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
