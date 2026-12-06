import 'dart:convert';

import '../../core/models/chat_models.dart';

enum LocalToolApprovalDecision {
  approveOnce,
  alwaysForSession,
  reject,
}

enum ToolApprovalMode {
  ask,
  turbo,
}

enum McpTransportType {
  stdio,
  http,
}

class McpServerConfig {
  const McpServerConfig({
    required this.id,
    required this.name,
    this.transportType = McpTransportType.stdio,
    this.command = '',
    this.args = const [],
    this.url,
    this.bearerToken,
    this.env = const {},
    this.enabled = true,
  });

  final String id;
  final String name;
  final McpTransportType transportType;
  final String command;
  final List<String> args;
  final String? url;
  final String? bearerToken;
  final Map<String, String> env;
  final bool enabled;

  bool get isRemote => transportType == McpTransportType.http;

  String get displayTarget => isRemote
      ? (url ?? '')
      : '$command${args.isNotEmpty ? ' ${args.join(' ')}' : ''}';

  McpServerConfig copyWith({
    String? name,
    McpTransportType? transportType,
    String? command,
    List<String>? args,
    String? url,
    String? bearerToken,
    Map<String, String>? env,
    bool? enabled,
  }) {
    return McpServerConfig(
      id: id,
      name: name ?? this.name,
      transportType: transportType ?? this.transportType,
      command: command ?? this.command,
      args: args ?? this.args,
      url: url ?? this.url,
      bearerToken: bearerToken ?? this.bearerToken,
      env: env ?? this.env,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'transport_type': transportType.name,
        if (command.isNotEmpty) 'command': command,
        if (args.isNotEmpty) 'args': args,
        if (url != null && url!.isNotEmpty) 'url': url,
        if (bearerToken != null && bearerToken!.isNotEmpty)
          'bearer_token': bearerToken,
        if (env.isNotEmpty) 'env': env,
        'enabled': enabled,
      };

  factory McpServerConfig.fromJson(Map<String, dynamic> json) {
    final rawArgs = json['args'];
    final rawEnv = json['env'];
    final rawType = json['transport_type'] as String?;
    final type = rawType == 'http'
        ? McpTransportType.http
        : McpTransportType.stdio;
    final parsedEnv = <String, String>{};
    if (rawEnv is Map) {
      for (final entry in rawEnv.entries) {
        final k = entry.key.toString().trim();
        if (k.isNotEmpty) parsedEnv[k] = entry.value?.toString() ?? '';
      }
    }
    return McpServerConfig(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      transportType: type,
      command: (json['command'] as String?) ?? '',
      args: rawArgs is List
          ? rawArgs.map((e) => e.toString()).toList(growable: false)
          : const [],
      url: json['url'] as String?,
      bearerToken: json['bearer_token'] as String?,
      env: parsedEnv,
      enabled: (json['enabled'] as bool?) ?? true,
    );
  }

  /// Parses `claude_desktop_config.json` format (`{"mcpServers": {...}}`).
  static List<McpServerConfig> parseClaudeDesktopConfig(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) return const [];
    final servers = decoded['mcpServers'];
    if (servers is! Map) return const [];
    final result = <McpServerConfig>[];
    var idx = 0;
    final ts = DateTime.now().microsecondsSinceEpoch;
    for (final entry in servers.entries) {
      final name = entry.key.toString().trim();
      final cfg = entry.value;
      if (name.isEmpty || cfg is! Map) continue;
      final url = cfg['url']?.toString().trim();
      final cmd = cfg['command']?.toString().trim() ?? '';
      final rawArgs = cfg['args'];
      final args = rawArgs is List
          ? rawArgs.map((e) => e.toString()).toList(growable: false)
          : const <String>[];
      final rawEnv = cfg['env'];
      final env = <String, String>{};
      if (rawEnv is Map) {
        for (final e in rawEnv.entries) {
          env[e.key.toString()] = e.value?.toString() ?? '';
        }
      }
      final isHttp = url != null && url.isNotEmpty && cmd.isEmpty;
      result.add(
        McpServerConfig(
          id: 'mcp_imp_${ts}_${idx++}',
          name: name,
          transportType: isHttp ? McpTransportType.http : McpTransportType.stdio,
          command: cmd,
          args: args,
          url: isHttp ? url : null,
          env: env,
        ),
      );
    }
    return result;
  }
}

class McpServerPreset {
  const McpServerPreset({
    required this.category,
    required this.label,
    required this.description,
    required this.name,
    required this.command,
    required this.args,
    this.envTemplate = '',
    this.requiresSetup = false,
    this.setupHint = 'Ready to use immediately — just click Save and Start.',
    this.docsUrl,
  });

  final String category;
  final String label;
  final String description;
  final String name;
  final String command;
  final List<String> args;
  final String envTemplate;
  final bool requiresSetup;
  final String setupHint;
  final String? docsUrl;

  static const List<String> categories = [
    'Docs & Projects',
    'Email & Calendar',
    'Messaging',
    'Web & Dev',
  ];

  static const List<McpServerPreset> builtIn = [
    // Docs & Projects
    McpServerPreset(
      category: 'Docs & Projects',
      label: 'Jira & Confluence',
      description: 'Search issues, create tickets, and read Confluence pages',
      name: 'Jira & Confluence',
      command: 'uvx',
      args: ['mcp-atlassian'],
      envTemplate:
          'JIRA_URL=https://your-domain.atlassian.net\nJIRA_USERNAME=you@company.com\nJIRA_API_TOKEN=',
      requiresSetup: true,
      setupHint:
          'Requires `uvx`. Create an Atlassian API token at id.atlassian.com/manage-profile/security/api-tokens and fill JIRA_URL, JIRA_USERNAME, and JIRA_API_TOKEN (you can also add CONFLUENCE_URL/USERNAME/API_TOKEN).',
      docsUrl: 'https://github.com/sooperset/mcp-atlassian',
    ),
    McpServerPreset(
      category: 'Docs & Projects',
      label: 'Google Drive',
      description: 'Search and read Google Docs, Sheets & Drive files',
      name: 'Google Drive',
      command: 'npx',
      args: ['-y', '@modelcontextprotocol/server-gdrive'],
      requiresSetup: true,
      setupHint:
          'Requires one-time Google OAuth: download Desktop OAuth JSON from Google Cloud Console and run `GDRIVE_OAUTH_PATH=/path/gcp-oauth.keys.json npx -y @modelcontextprotocol/server-gdrive auth` in Terminal. (Tip: if your MATE server has Google Drive enabled, use Remote HTTP `/gdrive/mcp` instead.)',
      docsUrl:
          'https://github.com/modelcontextprotocol/servers/tree/main/src/gdrive',
    ),
    McpServerPreset(
      category: 'Docs & Projects',
      label: 'Notion',
      description: 'Search, read, and create Notion pages and databases',
      name: 'Notion',
      command: 'npx',
      args: ['-y', '@notionhq/notion-mcp-server'],
      envTemplate:
          'OPENAPI_MCP_HEADERS={"Authorization":"Bearer ntn_...","Notion-Version":"2022-06-28"}',
      requiresSetup: true,
      setupHint:
          'Create an Internal Integration at notion.so/profile/integrations, share target pages with it, and replace `ntn_...` in Environment variables with your Notion token.',
      docsUrl: 'https://github.com/makenotion/notion-mcp-server',
    ),
    // Email & Calendar
    McpServerPreset(
      category: 'Email & Calendar',
      label: 'Gmail',
      description: 'Read, search, draft, and send Gmail messages',
      name: 'Gmail',
      command: 'npx',
      args: ['-y', '@gongrzhe/server-gmail-autoauth-mcp'],
      requiresSetup: true,
      setupHint:
          'Requires one-time OAuth: place Google Cloud Desktop `gcp-oauth.keys.json` in `~/.gmail-mcp/` and run `npx @gongrzhe/server-gmail-autoauth-mcp auth` in Terminal.',
      docsUrl: 'https://github.com/GongRzhe/Gmail-MCP-Server',
    ),
    McpServerPreset(
      category: 'Email & Calendar',
      label: 'Outlook & M365',
      description: 'Outlook email, Calendar, OneDrive, and Teams via Microsoft Graph',
      name: 'Outlook & M365',
      command: 'npx',
      args: ['-y', '@softeria/ms-365-mcp-server'],
      requiresSetup: true,
      setupHint:
          'Connects to Microsoft 365 (Outlook Mail, Calendar, OneDrive, Teams). First run triggers Microsoft device-code OAuth sign-in — see Setup docs for Entra ID app setup if required by your org.',
      docsUrl: 'https://github.com/Softeria/ms-365-mcp-server',
    ),
    McpServerPreset(
      category: 'Email & Calendar',
      label: 'Google Calendar',
      description: 'View upcoming events and schedule calendar meetings',
      name: 'Google Calendar',
      command: 'npx',
      args: ['-y', '@cocal/google-calendar-mcp'],
      envTemplate: 'GOOGLE_OAUTH_CREDENTIALS=/path/to/gcp-oauth.keys.json',
      requiresSetup: true,
      setupHint:
          'Set `GOOGLE_OAUTH_CREDENTIALS` to your Google Cloud Desktop OAuth JSON path (with Google Calendar API enabled). First start opens Google sign-in in your browser.',
      docsUrl: 'https://github.com/nspady/google-calendar-mcp',
    ),
    // Messaging
    McpServerPreset(
      category: 'Messaging',
      label: 'Slack',
      description: 'Read channels, search threads, and post Slack messages',
      name: 'Slack',
      command: 'npx',
      args: ['-y', '@modelcontextprotocol/server-slack'],
      envTemplate: 'SLACK_BOT_TOKEN=xoxb-...\nSLACK_TEAM_ID=T...',
      requiresSetup: true,
      setupHint:
          'Create a Slack App at api.slack.com/apps with Bot scopes (`channels:history`, `chat:write`, `users:read`), install it to your workspace, and paste `SLACK_BOT_TOKEN` & `SLACK_TEAM_ID`.',
      docsUrl:
          'https://github.com/modelcontextprotocol/servers/tree/main/src/slack',
    ),
    McpServerPreset(
      category: 'Messaging',
      label: 'Microsoft Teams',
      description: 'Read Teams channels/chats and post messages via Microsoft 365',
      name: 'Microsoft Teams',
      command: 'npx',
      args: ['-y', '@softeria/ms-365-mcp-server', '--org-mode'],
      requiresSetup: true,
      setupHint:
          'Uses Microsoft Graph (`--org-mode` enables Teams chats/channels on work/school M365 accounts). Sign in via Microsoft OAuth on first run.',
      docsUrl: 'https://github.com/Softeria/ms-365-mcp-server',
    ),
    McpServerPreset(
      category: 'Messaging',
      label: 'Discord',
      description: 'Read channels, search messages, and post via a Discord bot',
      name: 'Discord',
      command: 'npx',
      args: ['-y', 'mcp-discord'],
      envTemplate: 'DISCORD_TOKEN=',
      requiresSetup: true,
      setupHint:
          'Create a Discord Bot at discord.com/developers/applications, enable Message Content Intent, invite the bot to your server, and paste its token into `DISCORD_TOKEN=`.',
      docsUrl: 'https://github.com/barryyip0625/mcp-discord',
    ),
    McpServerPreset(
      category: 'Messaging',
      label: 'Telegram',
      description: 'Read and send messages via Telegram',
      name: 'Telegram',
      command: 'uvx',
      args: ['mcp-telegram'],
      envTemplate: 'TELEGRAM_API_ID=\nTELEGRAM_API_HASH=',
      requiresSetup: true,
      setupHint:
          'Requires Python `uvx`. Get `TELEGRAM_API_ID` and `TELEGRAM_API_HASH` from my.telegram.org and run `uvx mcp-telegram sign-in` once in Terminal.',
      docsUrl: 'https://github.com/sparfenyuk/mcp-telegram',
    ),
    // Web & Dev
    McpServerPreset(
      category: 'Web & Dev',
      label: 'Fetch (Web)',
      description: 'Fetch and extract clean text/Markdown from web pages',
      name: 'Fetch',
      command: 'uvx',
      args: ['mcp-server-fetch'],
      requiresSetup: false,
      setupHint:
          'Ready to use (requires `uv`/`uvx` installed — `brew install uv` on macOS). No API key needed.',
      docsUrl:
          'https://github.com/modelcontextprotocol/servers/tree/main/src/fetch',
    ),
    McpServerPreset(
      category: 'Web & Dev',
      label: 'Playwright',
      description: 'Automate a real browser for dynamic web pages & forms',
      name: 'Playwright',
      command: 'npx',
      args: ['-y', '@playwright/mcp@latest'],
      requiresSetup: false,
      setupHint:
          'Ready to use immediately — no API key needed (requires Node.js / npx).',
      docsUrl: 'https://github.com/microsoft/playwright-mcp',
    ),
    McpServerPreset(
      category: 'Web & Dev',
      label: 'GitHub',
      description: 'Manage repositories, issues, and pull requests',
      name: 'GitHub',
      command: 'npx',
      args: ['-y', '@modelcontextprotocol/server-github'],
      envTemplate: 'GITHUB_PERSONAL_ACCESS_TOKEN=',
      requiresSetup: true,
      setupHint:
          'Create a Personal Access Token at github.com/settings/tokens and paste it after `GITHUB_PERSONAL_ACCESS_TOKEN=` in Environment variables.',
      docsUrl:
          'https://github.com/modelcontextprotocol/servers/tree/main/src/github',
    ),
    McpServerPreset(
      category: 'Web & Dev',
      label: 'Postgres',
      description: 'Inspect schemas and run read-only SQL queries',
      name: 'Postgres',
      command: 'npx',
      args: [
        '-y',
        '@modelcontextprotocol/server-postgres',
        'postgresql://localhost/mydb',
      ],
      requiresSetup: true,
      setupHint:
          'Replace `postgresql://localhost/mydb` in Arguments with your actual PostgreSQL connection URL.',
      docsUrl:
          'https://github.com/modelcontextprotocol/servers/tree/main/src/postgres',
    ),
    McpServerPreset(
      category: 'Web & Dev',
      label: 'Memory',
      description: 'Persistent local knowledge graph across chats',
      name: 'Memory',
      command: 'npx',
      args: ['-y', '@modelcontextprotocol/server-memory'],
      requiresSetup: false,
      setupHint:
          'Ready to use immediately — stores a local knowledge graph with no API key required.',
      docsUrl:
          'https://github.com/modelcontextprotocol/servers/tree/main/src/memory',
    ),
  ];
}

class LocalToolDescriptor {
  const LocalToolDescriptor({
    required this.declaration,
    required this.sourceLabel,
    this.mcpServerId,
    this.mcpOriginalName,
  });

  final ClientToolDeclaration declaration;
  final String sourceLabel;
  final String? mcpServerId;
  final String? mcpOriginalName;

  String get name => declaration.name;
}

class McpServerRuntimeStatus {
  const McpServerRuntimeStatus({
    this.isConnecting = false,
    this.isConnected = false,
    this.toolCount = 0,
    this.error,
  });

  final bool isConnecting;
  final bool isConnected;
  final int toolCount;
  final String? error;
}

class AgentLocalToolsConfig {
  const AgentLocalToolsConfig({
    this.enabled = false,
    this.codeExecutorEnabled = false,
    this.approvalMode = ToolApprovalMode.ask,
    this.allowedFolders = const [],
    this.enabledMcpServerIds = const {},
  });

  final bool enabled;
  final bool codeExecutorEnabled;
  final ToolApprovalMode approvalMode;
  final List<String> allowedFolders;
  final Set<String> enabledMcpServerIds;

  AgentLocalToolsConfig copyWith({
    bool? enabled,
    bool? codeExecutorEnabled,
    ToolApprovalMode? approvalMode,
    List<String>? allowedFolders,
    Set<String>? enabledMcpServerIds,
  }) {
    return AgentLocalToolsConfig(
      enabled: enabled ?? this.enabled,
      codeExecutorEnabled: codeExecutorEnabled ?? this.codeExecutorEnabled,
      approvalMode: approvalMode ?? this.approvalMode,
      allowedFolders: allowedFolders ?? this.allowedFolders,
      enabledMcpServerIds: enabledMcpServerIds ?? this.enabledMcpServerIds,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'code_executor_enabled': codeExecutorEnabled,
        'approval_mode': approvalMode.name,
        'allowed_folders': allowedFolders,
        'enabled_mcp_server_ids': enabledMcpServerIds.toList(growable: false),
      };

  factory AgentLocalToolsConfig.fromJson(Map<String, dynamic> json) {
    final rawFolders = json['allowed_folders'];
    final rawMcps = json['enabled_mcp_server_ids'];
    final rawMode = json['approval_mode'] as String?;
    final mode = rawMode == 'turbo'
        ? ToolApprovalMode.turbo
        : ToolApprovalMode.ask;
    return AgentLocalToolsConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      codeExecutorEnabled: (json['code_executor_enabled'] as bool?) ?? false,
      approvalMode: mode,
      allowedFolders: rawFolders is List
          ? rawFolders.map((e) => e.toString()).toList(growable: false)
          : const [],
      enabledMcpServerIds: rawMcps is List
          ? rawMcps.map((e) => e.toString()).toSet()
          : const {},
    );
  }
}
