import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/mate_theme.dart';
import 'local_tools_limits.dart';
import 'local_tools_models.dart';
import 'local_tools_provider.dart';

Future<void> showLocalToolsDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _LocalToolsDialog(),
  );
}

class _LocalToolsDialog extends ConsumerStatefulWidget {
  const _LocalToolsDialog();

  @override
  ConsumerState<_LocalToolsDialog> createState() => _LocalToolsDialogState();
}

class _LocalToolsDialogState extends ConsumerState<_LocalToolsDialog> {
  final _nameController = TextEditingController();
  final _commandController = TextEditingController();
  final _argsController = TextEditingController();
  final _envController = TextEditingController();
  final _urlController = TextEditingController();
  final _tokenController = TextEditingController();
  McpTransportType _newServerType = McpTransportType.stdio;
  bool _showAddMcp = false;
  String _selectedPresetCategory = McpServerPreset.categories.first;
  McpServerPreset? _selectedPreset;

  @override
  void dispose() {
    _nameController.dispose();
    _commandController.dispose();
    _argsController.dispose();
    _envController.dispose();
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Map<String, String> _parseEnvLines(String raw) {
    final env = <String, String>{};
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final idx = trimmed.indexOf('=');
      if (idx <= 0) continue;
      final key = trimmed.substring(0, idx).trim();
      final val = trimmed.substring(idx + 1).trim();
      if (key.isNotEmpty) env[key] = val;
    }
    return env;
  }

  Future<void> _importClaudeConfig() async {
    try {
      String? path;
      if (Platform.isMacOS) {
        final home = Platform.environment['HOME'] ?? '';
        final defaultPath = p.join(
          home,
          'Library',
          'Application Support',
          'Claude',
          'claude_desktop_config.json',
        );
        if (File(defaultPath).existsSync()) {
          path = defaultPath;
        }
      }
      if (path == null) {
        final res = await FilePicker.pickFiles(
          dialogTitle: 'Select claude_desktop_config.json',
          type: FileType.custom,
          allowedExtensions: const ['json'],
        );
        path = res.firstOrNull?.path;
      }
      if (path == null) return;
      final raw = await File(path).readAsString();
      final parsed = McpServerConfig.parseClaudeDesktopConfig(raw);
      final added =
          await ref.read(localToolsProvider.notifier).importMcpServers(parsed);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added > 0
                ? 'Imported $added MCP server${added == 1 ? '' : 's'} from ${p.basename(path)}.'
                : 'No new MCP servers found in ${p.basename(path)}.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
    }
  }

  void _showMcpLogs(McpServerConfig server) {
    final logs = ref.read(localToolsProvider.notifier).mcpLogsFor(server.id);
    final mate = context.mate;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: mate.bgSurface,
        title: Text('MCP Logs · ${server.name}'),
        content: SizedBox(
          width: 520,
          height: 300,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: mate.bgSurface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: mate.border),
            ),
            child: logs.isEmpty
                ? Center(
                    child: Text(
                      'No log entries yet. Start the server to capture output.',
                      style: Theme.of(ctx)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: mate.textSecondary),
                    ),
                  )
                : SingleChildScrollView(
                    child: SelectableText(
                      logs.join('\n'),
                      style: TextStyle(
                        fontFamily: 'Menlo',
                        fontSize: 11.5,
                        height: 1.45,
                        color: mate.textPrimary,
                      ),
                    ),
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickFolder() async {
    try {
      final uri = await FilePicker.pickDirectory(
        dialogTitle: 'Select allowed folder',
      );
      if (uri != null) {
        final path = uri.isScheme('file') ? uri.toFilePath() : uri.toString();
        if (path.isNotEmpty) {
          await ref.read(localToolsProvider.notifier).addAllowedFolder(path);
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open folder picker: $e')),
      );
    }
  }

  Future<void> _addMcpServer() async {
    if (_newServerType == McpTransportType.http) {
      final url = _urlController.text.trim();
      if (url.isEmpty) return;
      await ref.read(localToolsProvider.notifier).addMcpServer(
            name: _nameController.text.trim(),
            transportType: McpTransportType.http,
            url: url,
            bearerToken: _tokenController.text.trim(),
          );
    } else {
      final cmd = _commandController.text.trim();
      if (cmd.isEmpty) return;
      final rawArgs = _argsController.text.trim();
      final args = rawArgs.isEmpty
          ? const <String>[]
          : rawArgs.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();

      await ref.read(localToolsProvider.notifier).addMcpServer(
            name: _nameController.text.trim(),
            transportType: McpTransportType.stdio,
            command: cmd,
            args: args,
            env: _parseEnvLines(_envController.text),
          );
    }
    _nameController.clear();
    _commandController.clear();
    _argsController.clear();
    _envController.clear();
    _urlController.clear();
    _tokenController.clear();
    setState(() => _showAddMcp = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(localToolsProvider);
    final notifier = ref.read(localToolsProvider.notifier);
    final mate = context.mate;
    final theme = Theme.of(context);

    return Dialog(
      backgroundColor: mate.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: mate.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 12, 14),
              child: Row(
                children: [
                  Icon(Icons.build_outlined, size: 19, color: mate.accent),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      state.activeAgentName != null
                          ? 'Local Tools · ${state.activeAgentName}'
                          : 'Local Tools & MCP',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: mate.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: mate.bgSurface2,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: mate.border),
                    ),
                    child: Text(
                      '${state.activeTools.length} / ${LocalToolsLimits.maxTools} tools',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: mate.border),

            // Body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Master toggle
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: mate.bgSurface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: mate.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  state.activeAgentName != null
                                      ? 'Enable local tools for ${state.activeAgentName}'
                                      : 'Enable local tools for this agent',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: mate.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Folders, Code Executor, and MCP selection are saved per agent. Only agents with client_tools enabled accept them.',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: mate.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Switch(
                            value: state.enabled,
                            onChanged: notifier.setEnabled,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Opt-in Local Code Executor toggle
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: mate.bgSurface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: mate.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Enable local Code Executor (opt-in)',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: mate.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Allows running Python, Node.js, Dart, or Bash snippets locally (max 30s timeout). Every execution always asks for approval.',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: mate.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Switch(
                            value: state.codeExecutorEnabled,
                            onChanged: notifier.setCodeExecutorEnabled,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Approval Mode (Ask vs Turbo)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: mate.bgSurface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: state.isTurbo
                              ? Colors.amber.shade700.withValues(alpha: 0.6)
                              : mate.border,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                state.isTurbo
                                    ? Icons.bolt_rounded
                                    : Icons.shield_outlined,
                                size: 16,
                                color: state.isTurbo
                                    ? Colors.amber.shade700
                                    : mate.accent,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Tool approval mode',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: mate.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SegmentedButton<ToolApprovalMode>(
                            segments: const [
                              ButtonSegment(
                                value: ToolApprovalMode.ask,
                                icon: Icon(Icons.shield_outlined, size: 15),
                                label: Text('Ask (Default)'),
                              ),
                              ButtonSegment(
                                value: ToolApprovalMode.turbo,
                                icon: Icon(Icons.bolt_rounded, size: 15),
                                label: Text('Turbo (Auto-approve)'),
                              ),
                            ],
                            selected: {state.approvalMode},
                            onSelectionChanged: (set) {
                              if (set.isNotEmpty) {
                                notifier.setApprovalMode(set.first);
                              }
                            },
                          ),
                          const SizedBox(height: 6),
                          Text(
                            state.isTurbo
                                ? 'Turbo mode runs allowed local tools automatically without prompting for this agent.'
                                : 'Default mode asks for your confirmation before running local tools.',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: state.isTurbo
                                  ? Colors.amber.shade700
                                  : mate.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),

                    // Allowed Folders
                    Row(
                      children: [
                        Text(
                          'ALLOWED FOLDERS',
                          style: theme.textTheme.labelSmall?.copyWith(
                            letterSpacing: 0.8,
                            fontWeight: FontWeight.w700,
                            color: mate.textTertiary,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: _pickFolder,
                          icon: const Icon(Icons.create_new_folder_outlined,
                              size: 16),
                          label: const Text('Add folder'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (state.allowedFolders.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: mate.bgSurface2,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: mate.border),
                        ),
                        child: Text(
                          'No folders allowed yet. Paths are canonicalized with symlink-escape protection.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: mate.textSecondary,
                          ),
                        ),
                      )
                    else
                      for (final folder in state.allowedFolders)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: mate.bgSurface2,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: mate.border),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.folder_outlined,
                                  size: 16, color: mate.accent),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  folder,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: mate.textPrimary,
                                    fontFamily: 'Menlo',
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove folder',
                                iconSize: 16,
                                constraints: const BoxConstraints.tightFor(
                                  width: 28,
                                  height: 28,
                                ),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  Icons.delete_outline,
                                  color: mate.textTertiary,
                                ),
                                onPressed: () =>
                                    notifier.removeAllowedFolder(folder),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 22),

                    // MCP Servers (Local stdio + Remote HTTP)
                    Row(
                      children: [
                        Text(
                          'MCP SERVERS (LOCAL & REMOTE)',
                          style: theme.textTheme.labelSmall?.copyWith(
                            letterSpacing: 0.8,
                            fontWeight: FontWeight.w700,
                            color: mate.textTertiary,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: _importClaudeConfig,
                          icon: const Icon(Icons.file_download_outlined,
                              size: 16),
                          label: const Text('Import Claude'),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _showAddMcp = !_showAddMcp),
                          icon: Icon(
                            _showAddMcp ? Icons.close : Icons.add_rounded,
                            size: 16,
                          ),
                          label: Text(_showAddMcp ? 'Cancel' : 'Add MCP'),
                        ),
                      ],
                    ),
                    if (_showAddMcp) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: mate.bgSurface2,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: mate.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SegmentedButton<McpTransportType>(
                              segments: const [
                                ButtonSegment(
                                  value: McpTransportType.stdio,
                                  icon: Icon(Icons.terminal_rounded, size: 15),
                                  label: Text('Local (stdio)'),
                                ),
                                ButtonSegment(
                                  value: McpTransportType.http,
                                  icon: Icon(Icons.cloud_outlined, size: 15),
                                  label: Text('Remote (HTTP)'),
                                ),
                              ],
                              selected: {_newServerType},
                              onSelectionChanged: (set) {
                                if (set.isNotEmpty) {
                                  setState(() => _newServerType = set.first);
                                }
                              },
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _nameController,
                              decoration: InputDecoration(
                                labelText: 'Display name',
                                hintText:
                                    _newServerType == McpTransportType.http
                                        ? 'Remote Docs MCP'
                                        : 'Filesystem MCP',
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            if (_newServerType == McpTransportType.stdio) ...[
                              Text(
                                'RECOMMENDED MCP PRESETS',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  letterSpacing: 0.7,
                                  fontWeight: FontWeight.w700,
                                  color: mate.textTertiary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final cat in McpServerPreset.categories)
                                    ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        cat,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                      selected: _selectedPresetCategory == cat,
                                      onSelected: (_) => setState(
                                        () => _selectedPresetCategory = cat,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final preset in McpServerPreset.builtIn
                                      .where((p) =>
                                          p.category ==
                                          _selectedPresetCategory))
                                    Tooltip(
                                      message: preset.description,
                                      child: ActionChip(
                                        visualDensity: VisualDensity.compact,
                                        avatar: Icon(
                                          preset.requiresSetup
                                              ? Icons.vpn_key_outlined
                                              : Icons.bolt_rounded,
                                          size: 14,
                                          color: preset.requiresSetup
                                              ? Colors.amber.shade700
                                              : mate.accent2,
                                        ),
                                        label: Text(
                                          preset.label,
                                          style: theme.textTheme.labelSmall,
                                        ),
                                        onPressed: () {
                                          setState(() => _selectedPreset = preset);
                                          _nameController.text = preset.name;
                                          _commandController.text =
                                              preset.command;
                                          _argsController.text =
                                              preset.args.join(' ');
                                          _envController.text =
                                              preset.envTemplate;
                                        },
                                      ),
                                    ),
                                ],
                              ),
                              if (_selectedPreset != null) ...[
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: mate.bgSurface,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: _selectedPreset!.requiresSetup
                                          ? Colors.amber.shade700
                                              .withValues(alpha: 0.5)
                                          : mate.accent2.withValues(alpha: 0.5),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            _selectedPreset!.requiresSetup
                                                ? Icons.info_outline_rounded
                                                : Icons
                                                    .check_circle_outline_rounded,
                                            size: 14,
                                            color: _selectedPreset!.requiresSetup
                                                ? Colors.amber.shade700
                                                : mate.accent2,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              _selectedPreset!.requiresSetup
                                                  ? '${_selectedPreset!.label} · Setup required'
                                                  : '${_selectedPreset!.label} · Ready to use',
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: mate.textPrimary,
                                              ),
                                            ),
                                          ),
                                          if (_selectedPreset!.docsUrl != null)
                                            TextButton.icon(
                                              onPressed: () {
                                                final uri = Uri.tryParse(
                                                  _selectedPreset!.docsUrl!,
                                                );
                                                if (uri != null) {
                                                  launchUrl(
                                                    uri,
                                                    mode: LaunchMode
                                                        .externalApplication,
                                                  );
                                                }
                                              },
                                              style: TextButton.styleFrom(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 2,
                                                ),
                                                minimumSize: Size.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              icon: const Icon(
                                                Icons.open_in_new_rounded,
                                                size: 13,
                                              ),
                                              label: const Text('Setup docs'),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      SelectableText(
                                        _selectedPreset!.setupHint,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          color: mate.textSecondary,
                                          height: 1.4,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              TextField(
                                controller: _commandController,
                                decoration: const InputDecoration(
                                  labelText: 'Command',
                                  hintText: 'npx',
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _argsController,
                                decoration: const InputDecoration(
                                  labelText: 'Arguments (space-separated)',
                                  hintText:
                                      '-y @modelcontextprotocol/server-filesystem /path',
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _envController,
                                minLines: 1,
                                maxLines: 3,
                                decoration: const InputDecoration(
                                  labelText:
                                      'Environment variables (optional, KEY=VALUE per line)',
                                  hintText: 'GITHUB_PERSONAL_ACCESS_TOKEN=ghp_...',
                                  isDense: true,
                                ),
                              ),
                            ] else ...[
                              TextField(
                                controller: _urlController,
                                decoration: const InputDecoration(
                                  labelText: 'Streamable HTTP Endpoint URL',
                                  hintText: 'https://mcp.example.com/mcp',
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _tokenController,
                                obscureText: true,
                                decoration: const InputDecoration(
                                  labelText: 'Bearer Token (optional)',
                                  hintText: 'Leave empty if no auth required',
                                  isDense: true,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton(
                                onPressed: _addMcpServer,
                                child: const Text('Save server'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    if (state.mcpServers.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: mate.bgSurface2,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: mate.border),
                        ),
                        child: Text(
                          'No local MCP servers configured. Servers are configured strictly locally and shut down cleanly on exit.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: mate.textSecondary,
                          ),
                        ),
                      )
                    else
                      for (final srv in state.mcpServers)
                        _McpServerRow(
                          config: srv,
                          status: state.serverStatuses[srv.id] ??
                              const McpServerRuntimeStatus(),
                          enabledForAgent:
                              state.enabledMcpServerIds.contains(srv.id),
                          onToggleForAgent: (val) =>
                              notifier.toggleMcpForActiveAgent(srv.id, val),
                          onConnect: () => notifier.connectMcpServer(srv),
                          onDisconnect: () =>
                              notifier.disconnectMcpServer(srv.id),
                          onShowLogs: () => _showMcpLogs(srv),
                          onRemove: () => notifier.removeMcpServer(srv.id),
                        ),
                    const SizedBox(height: 22),

                    // Active Tools list
                    Text(
                      'ACTIVE TOOLS (${state.activeTools.length} / ${LocalToolsLimits.maxTools})',
                      style: theme.textTheme.labelSmall?.copyWith(
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                        color: mate.textTertiary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final tool in state.activeTools)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: mate.bgSurface2,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: mate.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.extension_outlined,
                                  size: 14,
                                  color: mate.accent,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    tool.name,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontFamily: 'Menlo',
                                      fontWeight: FontWeight.w600,
                                      color: mate.textPrimary,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: mate.bgSurface,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: mate.border),
                                  ),
                                  child: Text(
                                    tool.sourceLabel,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10.5,
                                      color: mate.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (tool.declaration.description.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                tool.declaration.description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: mate.textSecondary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _McpServerRow extends StatelessWidget {
  const _McpServerRow({
    required this.config,
    required this.status,
    required this.enabledForAgent,
    required this.onToggleForAgent,
    required this.onConnect,
    required this.onDisconnect,
    required this.onShowLogs,
    required this.onRemove,
  });

  final McpServerConfig config;
  final McpServerRuntimeStatus status;
  final bool enabledForAgent;
  final ValueChanged<bool> onToggleForAgent;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;
  final VoidCallback onShowLogs;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mate.bgSurface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mate.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: enabledForAgent,
                  onChanged: (v) => onToggleForAgent(v ?? false),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.circle,
                size: 9,
                color: status.isConnected ? mate.accent2 : mate.textTertiary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            config.name,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: mate.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: mate.bgSurface,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: mate.border),
                          ),
                          child: Text(
                            config.isRemote ? 'HTTP' : 'stdio',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              color: mate.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      config.displayTarget,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textSecondary,
                        fontFamily: 'Menlo',
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (status.isConnecting)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (status.isConnected)
                OutlinedButton(
                  onPressed: onDisconnect,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  child: Text('Stop (${status.toolCount})'),
                )
              else
                FilledButton(
                  onPressed: onConnect,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  child: const Text('Start'),
                ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'View MCP logs',
                iconSize: 16,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.article_outlined, color: mate.textSecondary),
                onPressed: onShowLogs,
              ),
              IconButton(
                tooltip: 'Remove MCP server',
                iconSize: 16,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.delete_outline, color: mate.textTertiary),
                onPressed: onRemove,
              ),
            ],
          ),
          if (status.error != null) ...[
            const SizedBox(height: 6),
            Text(
              status.error!,
              style: theme.textTheme.labelSmall?.copyWith(color: mate.danger),
            ),
          ],
        ],
      ),
    );
  }
}
