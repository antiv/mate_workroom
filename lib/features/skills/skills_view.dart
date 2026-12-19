import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_exceptions.dart';
import '../../core/models/server_models.dart';
import '../../core/theme/mate_theme.dart';
import '../chat/chat_providers.dart';
import '../servers/server_providers.dart';

enum _SkillsTab { workspace, catalog }

/// Workspace Skills manager (`GET/POST/PUT/DELETE /dashboard/api/skills`,
/// `/catalog`, and AI `/generate`).
class SkillsView extends ConsumerStatefulWidget {
  const SkillsView({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  ConsumerState<SkillsView> createState() => _SkillsViewState();
}

class _SkillsViewState extends ConsumerState<SkillsView> {
  _SkillsTab _tab = _SkillsTab.workspace;
  bool _loading = true;
  bool _forbidden = false;
  String? _error;
  List<WorkspaceSkillSummary> _skills = const [];
  List<SkillCatalogItem> _catalog = const [];
  List<DashboardAgentConfig> _agentConfigs = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    setState(() {
      _loading = true;
      _error = null;
      _forbidden = false;
    });
    try {
      final results = await Future.wait<dynamic>([
        client.listSkills(),
        client.getSkillCatalog().catchError((_) => <SkillCatalogItem>[]),
        client.listAgentConfigs().catchError((_) => <DashboardAgentConfig>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _skills = results[0] as List<WorkspaceSkillSummary>;
        _catalog = results[1] as List<SkillCatalogItem>;
        _agentConfigs = results[2] as List<DashboardAgentConfig>;
      });
    } on ForbiddenException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _forbidden = true;
      });
    } on NotFoundException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'This MATE server does not support Skills yet.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Failed to load skills: $e';
      });
    }
  }

  String? get _activeAgentName => ref.read(chatProvider).selectedAgent?.name;

  Future<void> _assignSkillToAgentByName(
    String skillName,
    String agentName,
  ) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    final configs = _agentConfigs.isNotEmpty
        ? _agentConfigs
        : await client.listAgentConfigs();
    final target = configs.where((a) => a.name == agentName).firstOrNull;
    if (target == null) return;
    if (target.skills.contains(skillName)) return;
    await client.setAgentSkills(target, [...target.skills, skillName]);
    await ref.read(chatProvider.notifier).reloadActiveAgentContext();
  }

  Future<void> _openAssignAgentsDialog(WorkspaceSkillSummary skill) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    var configs = _agentConfigs;
    if (configs.isEmpty) {
      try {
        configs = await client.listAgentConfigs();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load agents: $e')),
        );
        return;
      }
    }
    if (!mounted) return;
    final activeName = _activeAgentName;
    final sorted = [...configs]..sort((a, b) {
        if (a.name == activeName) return -1;
        if (b.name == activeName) return 1;
        return a.name.compareTo(b.name);
      });

    final changed = await showDialog<bool>(
      context: context,
      builder: (ctx) => _AssignSkillToAgentsDialog(
        skillName: skill.name,
        agents: sorted,
        activeAgentName: activeName,
        onSave: (selectedIds) async {
          for (final agent in sorted) {
            final had = agent.skills.contains(skill.name);
            final wants = selectedIds.contains(agent.id);
            if (had == wants) continue;
            final nextSkills = wants
                ? [...agent.skills, skill.name]
                : agent.skills.where((s) => s != skill.name).toList();
            await client.setAgentSkills(agent, nextSkills);
          }
          await ref.read(chatProvider.notifier).reloadActiveAgentContext();
        },
      ),
    );
    if (changed == true && mounted) {
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated agent assignments for "${skill.name}"')),
      );
    }
  }

  Future<void> _openEditor({
    WorkspaceSkillDetail? existing,
    String? initialSkillMd,
    Map<String, String> initialFiles = const {},
    String? draftBanner,
  }) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    final activeAgent = _activeAgentName;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _SkillEditorDialog(
        existing: existing,
        initialSkillMd: initialSkillMd,
        initialFiles: initialFiles,
        draftBanner: draftBanner,
        defaultAssignAgentName: existing == null ? activeAgent : null,
        onSave: (skillMd, assignToActiveAgent) async {
          if (existing != null) {
            await client.updateSkill(
              existing.id,
              skillMd: skillMd,
              files: existing.files,
            );
          } else {
            final created = await client.createSkill(
              skillMd: skillMd,
              files: initialFiles,
            );
            if (assignToActiveAgent &&
                activeAgent != null &&
                created.name.isNotEmpty) {
              try {
                await _assignSkillToAgentByName(created.name, activeAgent);
              } catch (_) {
                // Skill was created; assignment can be retried via Agents button.
              }
            }
          }
        },
      ),
    );
    if (saved == true && mounted) {
      await _load();
    }
  }

  Future<void> _openAiGenerator() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    final draft = await showDialog<GeneratedSkillDraft>(
      context: context,
      builder: (ctx) => _AiGenerateSkillDialog(
        onGenerate: client.generateSkill,
      ),
    );
    if (draft != null && mounted) {
      await _openEditor(
        initialSkillMd: draft.skillMd,
        initialFiles: draft.files,
        draftBanner: draft.notes.isNotEmpty
            ? draft.notes.first
            : 'AI draft ready — review and click Create skill to save.',
      );
    }
  }

  Future<void> _editSkill(WorkspaceSkillSummary summary) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    try {
      final full = await client.getSkill(summary.id);
      if (!mounted) return;
      await _openEditor(existing: full);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to open skill: $e')),
      );
    }
  }

  Future<void> _deleteSkill(WorkspaceSkillSummary summary) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete skill "${summary.name}"?'),
        content: const Text(
          'This deletes the skill and its version history from the workspace.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.mate.danger),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    try {
      await client.deleteSkill(summary.id);
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
  }

  Future<void> _installFromCatalog(SkillCatalogItem item) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    final activeAgent = _activeAgentName;
    try {
      final created = await client.createSkill(
        skillMd: item.skillMd,
        files: item.files,
      );
      var assigned = false;
      if (activeAgent != null && created.name.isNotEmpty) {
        try {
          await _assignSkillToAgentByName(created.name, activeAgent);
          assigned = true;
        } catch (_) {}
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            assigned
                ? 'Installed "${item.name}" and assigned to $activeAgent'
                : 'Installed skill "${item.name}"',
          ),
        ),
      );
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Install failed: ${e.message}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Column(
      children: [
        // Top header bar
        Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: mate.bgPage,
            border: Border(bottom: BorderSide(color: mate.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.auto_stories_outlined, size: 19, color: mate.accent),
              const SizedBox(width: 10),
              Text(
                'Skills',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: mate.textPrimary,
                ),
              ),
              const SizedBox(width: 16),
              SegmentedButton<_SkillsTab>(
                segments: [
                  ButtonSegment(
                    value: _SkillsTab.workspace,
                    label: Text('Workspace (${_skills.length})'),
                  ),
                  ButtonSegment(
                    value: _SkillsTab.catalog,
                    label: Text('Catalog (${_catalog.length})'),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() => _tab = s.first),
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStatePropertyAll(theme.textTheme.labelSmall),
                ),
              ),
              const Spacer(),
              if (!_forbidden) ...[
                OutlinedButton.icon(
                  onPressed: _openAiGenerator,
                  icon: Icon(Icons.auto_awesome, size: 14, color: mate.accent),
                  label: const Text('AI Generate'),
                  style: OutlinedButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _openEditor(),
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('New skill'),
                  style: FilledButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              IconButton(
                tooltip: 'Refresh',
                iconSize: 18,
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _loading ? null : _load,
              ),
              IconButton(
                tooltip: 'Back to chat',
                iconSize: 18,
                icon: const Icon(Icons.close_rounded),
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _forbidden
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_outline_rounded,
                                size: 38, color: mate.textTertiary),
                            const SizedBox(height: 12),
                            Text(
                              'Workspace admin required',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: mate.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Managing server Skills requires workspace owner or admin permissions.\nYou can still add a local AGENTS.md or CLAUDE.md in your project folder for coding agents.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: mate.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _error != null
                      ? Center(
                          child: Text(
                            _error!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: mate.danger,
                            ),
                          ),
                        )
                      : _tab == _SkillsTab.workspace
                          ? _buildWorkspaceList(mate, theme)
                          : _buildCatalogList(mate, theme),
        ),
      ],
    );
  }

  Widget _buildWorkspaceList(MateColors mate, ThemeData theme) {
    if (_skills.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_stories_outlined,
                  size: 38, color: mate.textTertiary),
              const SizedBox(height: 10),
              Text(
                'No workspace skills yet',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: mate.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Create a skill, generate one with AI, or install from the built-in MATE Catalog.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mate.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: _skills.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final s = _skills[index];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: mate.bgSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: mate.border),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: mate.accentSoft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(Icons.auto_stories_outlined,
                    size: 17, color: mate.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          s.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: mate.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: mate.bgSurface2,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: mate.border),
                          ),
                          child: Text(
                            'v${s.version}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              color: mate.textSecondary,
                            ),
                          ),
                        ),
                        if (s.agentsUsing.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Assigned: ${s.agentsUsing.join(', ')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: mate.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(width: 8),
                          Text(
                            'Unassigned',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textTertiary,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (s.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        s.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _openAssignAgentsDialog(s),
                icon: Icon(Icons.smart_toy_outlined,
                    size: 14, color: mate.accent),
                label: Text(
                  s.agentsUsing.isEmpty
                      ? 'Assign'
                      : 'Agents (${s.agentsUsing.length})',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Edit SKILL.md',
                iconSize: 17,
                icon: Icon(Icons.edit_outlined, color: mate.textSecondary),
                onPressed: () => _editSkill(s),
              ),
              IconButton(
                tooltip: 'Delete skill',
                iconSize: 17,
                icon: Icon(Icons.delete_outline_rounded, color: mate.danger),
                onPressed: () => _deleteSkill(s),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCatalogList(MateColors mate, ThemeData theme) {
    if (_catalog.isEmpty) {
      return Center(
        child: Text(
          'No catalog skills available on this server.',
          style: theme.textTheme.bodySmall?.copyWith(color: mate.textSecondary),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: _catalog.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = _catalog[index];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: mate.bgSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: mate.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: mate.textPrimary,
                      ),
                    ),
                    if (item.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (item.inWorkspace)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: mate.accentSoft,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'Installed',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mate.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => _openEditor(
                        initialSkillMd: item.skillMd,
                        initialFiles: item.files,
                        draftBanner:
                            'Catalog template "${item.name}" — review or customize before saving.',
                      ),
                      child: const Text('Review'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.tonal(
                      onPressed: () => _installFromCatalog(item),
                      child: const Text('Install'),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SkillEditorDialog extends StatefulWidget {
  const _SkillEditorDialog({
    required this.onSave,
    this.existing,
    this.initialSkillMd,
    this.initialFiles = const {},
    this.draftBanner,
    this.defaultAssignAgentName,
  });

  final WorkspaceSkillDetail? existing;
  final String? initialSkillMd;
  final Map<String, String> initialFiles;
  final String? draftBanner;
  final String? defaultAssignAgentName;
  final Future<void> Function(String skillMd, bool assignToActiveAgent) onSave;

  @override
  State<_SkillEditorDialog> createState() => _SkillEditorDialogState();
}

class _SkillEditorDialogState extends State<_SkillEditorDialog> {
  late final TextEditingController _controller;
  late bool _assignToActiveAgent;
  String? _saveError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _assignToActiveAgent = widget.defaultAssignAgentName != null;
    _controller = TextEditingController(
      text: widget.existing?.skillMd ??
          widget.initialSkillMd ??
          '---\nname: my-coding-skill\ndescription: Concise description of when the agent should use this skill.\n---\n\n# Instructions\n\n- Step 1...\n',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.onSave(_controller.text, _assignToActiveAgent);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final existing = widget.existing;
    return Dialog(
      backgroundColor: mate.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: mate.border),
      ),
      child: SizedBox(
        width: 680,
        height: 540,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: mate.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.auto_stories_outlined,
                      size: 18, color: mate.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      existing != null
                          ? 'Edit skill: ${existing.name} (v${existing.version})'
                          : 'New workspace skill (SKILL.md)',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: mate.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    iconSize: 18,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
            ),
            if (widget.draftBanner != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: mate.accentSoft,
                child: Text(
                  widget.draftBanner!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.textPrimary,
                  ),
                ),
              ),
            if (_saveError != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: mate.dangerSoft,
                child: Text(
                  _saveError!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.danger,
                  ),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: TextField(
                  controller: _controller,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                    height: 1.5,
                    color: mate.textPrimary,
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: mate.bgPage,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: mate.border),
                    ),
                  ),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: mate.border)),
              ),
              child: Row(
                children: [
                  if (widget.defaultAssignAgentName != null) ...[
                    Checkbox(
                      value: _assignToActiveAgent,
                      onChanged: _saving
                          ? null
                          : (v) =>
                              setState(() => _assignToActiveAgent = v ?? false),
                      visualDensity: VisualDensity.compact,
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: _saving
                            ? null
                            : () => setState(
                                () => _assignToActiveAgent = !_assignToActiveAgent),
                        child: Text(
                          'Assign to ${widget.defaultAssignAgentName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  TextButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _submit,
                    child: Text(_saving
                        ? 'Saving…'
                        : existing != null
                            ? 'Save new version'
                            : 'Create skill'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiGenerateSkillDialog extends StatefulWidget {
  const _AiGenerateSkillDialog({required this.onGenerate});

  final Future<GeneratedSkillDraft> Function(String request) onGenerate;

  @override
  State<_AiGenerateSkillDialog> createState() => _AiGenerateSkillDialogState();
}

class _AiGenerateSkillDialogState extends State<_AiGenerateSkillDialog> {
  final _promptCtrl = TextEditingController();
  bool _generating = false;
  String? _genError;

  @override
  void dispose() {
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final req = _promptCtrl.text.trim();
    if (req.isEmpty) return;
    setState(() {
      _generating = true;
      _genError = null;
    });
    try {
      final res = await widget.onGenerate(req);
      if (mounted) Navigator.of(context).pop(res);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _generating = false;
          _genError = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _generating = false;
          _genError = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: mate.bgSurface,
      title: Row(
        children: [
          Icon(Icons.auto_awesome, size: 18, color: mate.accent),
          const SizedBox(width: 8),
          const Text('Generate skill with AI'),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Describe what the skill should teach your coding or workspace agents:',
              style: theme.textTheme.bodySmall?.copyWith(
                color: mate.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _promptCtrl,
              maxLines: 4,
              autofocus: true,
              decoration: const InputDecoration(
                hintText:
                    'e.g. Write Spring Boot unit tests with Mockito without loading full Spring context…',
              ),
            ),
            if (_genError != null) ...[
              const SizedBox(height: 8),
              Text(
                _genError!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.danger,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _generating ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _generating ? null : _submit,
          child: Text(_generating ? 'Generating…' : 'Generate draft'),
        ),
      ],
    );
  }
}

class _AssignSkillToAgentsDialog extends StatefulWidget {
  const _AssignSkillToAgentsDialog({
    required this.skillName,
    required this.agents,
    required this.onSave,
    this.activeAgentName,
  });

  final String skillName;
  final List<DashboardAgentConfig> agents;
  final String? activeAgentName;
  final Future<void> Function(Set<int> selectedAgentIds) onSave;

  @override
  State<_AssignSkillToAgentsDialog> createState() =>
      _AssignSkillToAgentsDialogState();
}

class _AssignSkillToAgentsDialogState
    extends State<_AssignSkillToAgentsDialog> {
  late final Set<int> _selectedIds;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedIds = {
      for (final a in widget.agents)
        if (a.skills.contains(widget.skillName)) a.id,
    };
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_selectedIds);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: mate.bgSurface,
      title: Row(
        children: [
          Icon(Icons.smart_toy_outlined, size: 18, color: mate.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Assign "${widget.skillName}" to agents',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        height: 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              Container(
                padding: const EdgeInsets.all(8),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: mate.dangerSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _error!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.danger,
                  ),
                ),
              ),
            ],
            Expanded(
              child: widget.agents.isEmpty
                  ? Center(
                      child: Text(
                        'No agents found in this workspace.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: widget.agents.length,
                      itemBuilder: (ctx, i) {
                        final agent = widget.agents[i];
                        final checked = _selectedIds.contains(agent.id);
                        final isCurrent = agent.name == widget.activeAgentName;
                        return CheckboxListTile(
                          value: checked,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: _saving
                              ? null
                              : (v) {
                                  setState(() {
                                    if (v == true) {
                                      _selectedIds.add(agent.id);
                                    } else {
                                      _selectedIds.remove(agent.id);
                                    }
                                  });
                                },
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  agent.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: mate.textPrimary,
                                  ),
                                ),
                              ),
                              if (isCurrent)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: mate.accentSoft,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'Current',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      color: mate.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: agent.description.isNotEmpty
                              ? Text(
                                  agent.description,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: mate.textTertiary,
                                  ),
                                )
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving…' : 'Save assignments'),
        ),
      ],
    );
  }
}
