import 'dart:async';
import 'dart:io';

import 'package:mcp_dart/mcp_dart.dart';
import 'package:path/path.dart' as p;

import 'local_tools_limits.dart';
import 'local_tools_models.dart';

class _ActiveMcpConnection {
  _ActiveMcpConnection({
    required this.config,
    required this.client,
    required this.tools,
  });

  final McpServerConfig config;
  final McpClient client;
  final List<LocalToolDescriptor> tools;
}

/// Manages local stdio AND remote Streamable HTTP MCP servers via `mcp_dart`.
class McpManager {
  final Map<String, _ActiveMcpConnection> _connections = {};
  final Map<String, List<String>> _logs = {};

  bool isConnected(String serverId) => _connections.containsKey(serverId);

  List<String> logsFor(String serverId) =>
      List.unmodifiable(_logs[serverId] ?? const []);

  void _appendLog(String serverId, String line) {
    final list = _logs.putIfAbsent(serverId, () => <String>[]);
    final ts = DateTime.now().toIso8601String().substring(11, 19);
    list.add('[$ts] $line');
    if (list.length > 100) {
      list.removeRange(0, list.length - 100);
    }
  }

  List<LocalToolDescriptor> get allTools => [
        for (final conn in _connections.values) ...conn.tools,
      ];

  List<LocalToolDescriptor> toolsFor(String serverId) =>
      _connections[serverId]?.tools ?? const [];

  /// Builds an enriched environment for macOS/Linux GUI apps whose default PATH
  /// omits Homebrew (`/opt/homebrew/bin`), `/usr/local/bin`, and user bins.
  static Map<String, String> buildProcessEnvironment() {
    final env = Map<String, String>.from(Platform.environment);
    if (Platform.isWindows) return env;

    final home = env['HOME'] ?? '';
    final extraDirs = <String>[
      '/opt/homebrew/bin',
      '/opt/homebrew/sbin',
      '/usr/local/bin',
      if (home.isNotEmpty) p.join(home, '.local', 'bin'),
      if (home.isNotEmpty) p.join(home, '.cargo', 'bin'),
      if (home.isNotEmpty) p.join(home, '.volta', 'bin'),
      if (home.isNotEmpty) p.join(home, '.asdf', 'shims'),
      if (home.isNotEmpty) p.join(home, '.mise', 'shims'),
    ];

    final existing = (env['PATH'] ?? '/usr/bin:/bin:/usr/sbin:/sbin')
        .split(':')
        .where((s) => s.isNotEmpty)
        .toList();

    final merged = <String>[
      for (final d in extraDirs)
        if (!existing.contains(d)) d,
      ...existing,
    ];
    env['PATH'] = merged.join(':');
    return env;
  }

  /// Resolves bare commands like `npx`, `node`, `uvx`, `python3` against the
  /// enriched PATH so macOS `.app` bundles can launch them reliably.
  static String resolveCommand(String command, Map<String, String> env) {
    final trimmed = command.trim();
    if (trimmed.isEmpty ||
        trimmed.contains(Platform.pathSeparator) ||
        trimmed.contains('/')) {
      return trimmed;
    }
    final sep = Platform.isWindows ? ';' : ':';
    final pathDirs = (env['PATH'] ?? '').split(sep);
    for (final dir in pathDirs) {
      if (dir.isEmpty) continue;
      final candidate = File(p.join(dir, trimmed));
      if (candidate.existsSync()) {
        return candidate.path;
      }
    }
    return trimmed;
  }

  Future<List<LocalToolDescriptor>> connectServer(
    McpServerConfig config,
  ) async {
    await disconnectServer(config.id);

    final Transport transport;
    if (config.isRemote) {
      final rawUrl = config.url?.trim() ?? '';
      if (rawUrl.isEmpty) {
        throw const FormatException('Remote MCP server URL cannot be empty.');
      }
      final uri = Uri.parse(rawUrl);
      final headers = <String, String>{};
      final token = config.bearerToken?.trim();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] =
            token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token';
      }
      transport = StreamableHttpClientTransport(
        uri,
        opts: StreamableHttpClientTransportOptions(
          requestInit: headers.isNotEmpty ? {'headers': headers} : null,
        ),
      );
    } else {
      final env = buildProcessEnvironment()..addAll(config.env);
      final resolvedCmd = resolveCommand(config.command, env);
      _appendLog(
        config.id,
        'Starting stdio: $resolvedCmd ${config.args.join(' ')}'
        '${config.env.isNotEmpty ? ' (env keys: ${config.env.keys.join(', ')})' : ''}',
      );
      transport = StdioClientTransport(
        StdioServerParameters(
          command: resolvedCmd,
          args: config.args,
          environment: env,
        ),
      );
    }

    transport.onerror = (err) {
      _appendLog(config.id, 'stderr/error: $err');
    };

    final client = McpClient(
      const Implementation(name: 'mate-desktop', version: '1.3.0'),
    );

    try {
      await client.connect(transport).timeout(const Duration(seconds: 20));
      final listResult =
          await client.listTools().timeout(const Duration(seconds: 15));
      _appendLog(
        config.id,
        'Connected (${listResult.tools.length} tools discovered).',
      );

      final descriptors = <LocalToolDescriptor>[];
      for (final tool in listResult.tools) {
        final rawSchema = tool.inputSchema.toJson();
        final schema = Map<String, dynamic>.from(rawSchema);
        schema.putIfAbsent('type', () => 'object');
        schema.putIfAbsent('properties', () => <String, dynamic>{});

        descriptors.add(
          LocalToolDescriptor(
            sourceLabel:
                '${config.isRemote ? 'Remote MCP' : 'MCP'} · ${config.name}',
            mcpServerId: config.id,
            mcpOriginalName: tool.name,
            declaration: makeClientToolDeclaration(
              name: tool.name,
              description: tool.description ?? 'Tool from MCP ${config.name}',
              parameters: schema,
            ),
          ),
        );
      }

      _connections[config.id] = _ActiveMcpConnection(
        config: config,
        client: client,
        tools: descriptors,
      );
      return descriptors;
    } catch (e) {
      _appendLog(config.id, 'Connect failed: $e');
      await client.close().catchError((_) {});
      rethrow;
    }
  }

  Future<Map<String, dynamic>> callTool({
    required String serverId,
    required String originalToolName,
    required Map<String, dynamic> args,
  }) async {
    final conn = _connections[serverId];
    if (conn == null) {
      return {'error': 'MCP server is not connected.'};
    }

    try {
      final result = await conn.client
          .callTool(
            CallToolRequest(
              name: originalToolName,
              arguments: args,
            ),
          )
          .timeout(const Duration(seconds: 60));

      final textParts = <String>[];
      for (final item in result.content) {
        final json = item.toJson();
        final text = json['text'];
        if (text is String) {
          textParts.add(text);
        } else {
          textParts.add(json.toString());
        }
      }

      final combined = textParts.join('\n');
      if (result.isError == true) {
        return LocalToolsLimits.enforceResultLimit({
          'error': combined.isNotEmpty ? combined : 'MCP tool returned error.',
        });
      }

      return LocalToolsLimits.enforceResultLimit({
        'content': combined,
      });
    } catch (e) {
      return {'error': 'MCP tool execution failed: $e'};
    }
  }

  Future<void> disconnectServer(String serverId) async {
    final existing = _connections.remove(serverId);
    if (existing != null) {
      try {
        await existing.client.close();
      } catch (_) {}
    }
  }

  Future<void> disconnectAll() async {
    final ids = _connections.keys.toList(growable: false);
    for (final id in ids) {
      await disconnectServer(id);
    }
  }
}
