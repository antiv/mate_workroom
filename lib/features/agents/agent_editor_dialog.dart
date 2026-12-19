import 'package:material_ui/material_ui.dart';

import '../../core/api/api_exceptions.dart';
import '../../core/api/mate_api_client.dart';
import '../../core/models/server_models.dart';
import '../../core/theme/mate_theme.dart';

class AgentEditorResult {
  const AgentEditorResult({
    required this.agentName,
    required this.created,
    this.deleted = false,
    this.warning,
  });

  final String agentName;
  final bool created;
  final bool deleted;
  final String? warning;
}

/// Opens the Create / Edit Agent dialog with built-in AI draft generation
/// (`POST /dashboard/api/agents/generate`) and live activation
/// (`POST /dashboard/api/agents` -> `create-folder` -> `reinitialize`).
Future<AgentEditorResult?> showAgentEditorDialog(
  BuildContext context, {
  required MateApiClient client,
  DashboardAgentConfig? existing,
}) {
  return showDialog<AgentEditorResult>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AgentEditorDialog(
      client: client,
      existing: existing,
    ),
  );
}

class AgentEditorDialog extends StatefulWidget {
  const AgentEditorDialog({
    super.key,
    required this.client,
    this.existing,
  });

  final MateApiClient client;
  final DashboardAgentConfig? existing;

  @override
  State<AgentEditorDialog> createState() => _AgentEditorDialogState();
}

class _AgentEditorDialogState extends State<AgentEditorDialog> {
  final _aiPromptCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _instructionCtrl = TextEditingController();

  bool _loadingMeta = true;
  bool _generating = false;
  bool _saving = false;
  bool _deleting = false;
  String _saveStage = '';
  bool _forbidden = false;
  String? _error;
  List<String> _aiNotes = const [];

  List<DashboardProject> _projects = const [];
  List<WorkspaceSkillSummary> _availableSkills = const [];
  List<String> _knownModels = const [];

  int? _selectedProjectId;
  final Set<String> _selectedSkills = <String>{};
  bool _allowLocalTools = true;
  bool _showAiHelper = true;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _nameCtrl.text = existing.name;
      _modelCtrl.text = existing.modelName;
      _descCtrl.text = existing.description;
      _instructionCtrl.text = existing.instruction;
      _selectedProjectId = existing.projectId;
      _selectedSkills.addAll(existing.skills);
      _allowLocalTools = existing.clientToolsEnabled;
      _showAiHelper = false;
    }
    _loadMetadata();
  }

  @override
  void dispose() {
    _aiPromptCtrl.dispose();
    _nameCtrl.dispose();
    _modelCtrl.dispose();
    _descCtrl.dispose();
    _instructionCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadMetadata() async {
    setState(() {
      _loadingMeta = true;
      _error = null;
      _forbidden = false;
    });
    try {
      final results = await Future.wait<dynamic>([
        widget.client.listProjects(),
        widget.client
            .listSkills()
            .catchError((_) => <WorkspaceSkillSummary>[]),
        widget.client
            .listAgentConfigs()
            .catchError((_) => <DashboardAgentConfig>[]),
      ]);
      if (!mounted) return;
      final projects = results[0] as List<DashboardProject>;
      final skills = results[1] as List<WorkspaceSkillSummary>;
      final configs = results[2] as List<DashboardAgentConfig>;

      final models = <String>{};
      for (final cfg in configs) {
        final m = cfg.modelName.trim();
        if (m.isNotEmpty) models.add(m);
      }
      if (_modelCtrl.text.trim().isNotEmpty) {
        models.add(_modelCtrl.text.trim());
      }
      final sortedModels = models.toList()..sort();

      int? projectId = _selectedProjectId;
      if (projectId == null || !projects.any((p) => p.id == projectId)) {
        projectId = projects.isNotEmpty ? projects.first.id : 1;
      }

      setState(() {
        _loadingMeta = false;
        _projects = projects;
        _availableSkills = skills;
        _knownModels = sortedModels;
        _selectedProjectId = projectId;
        if (!_isEdit && _modelCtrl.text.trim().isEmpty && sortedModels.isNotEmpty) {
          _modelCtrl.text = sortedModels.first;
        }
      });
    } on ForbiddenException {
      if (!mounted) return;
      setState(() {
        _loadingMeta = false;
        _forbidden = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMeta = false;
        _error = _friendlyError(e);
      });
    }
  }

  Future<void> _generateWithAi() async {
    final prompt = _aiPromptCtrl.text.trim();
    if (prompt.isEmpty) {
      setState(() => _error = 'Describe what the agent should do first.');
      return;
    }
    if (prompt.length > 4000) {
      setState(() => _error = 'Prompt must be at most 4000 characters.');
      return;
    }

    setState(() {
      _generating = true;
      _error = null;
      _aiNotes = const [];
    });
    try {
      final draft = await widget.client.generateAgent(
        prompt: prompt,
        projectId: _selectedProjectId,
      );
      if (!mounted) return;
      setState(() {
        _generating = false;
        if (!_isEdit && draft.name.trim().isNotEmpty) {
          _nameCtrl.text = draft.name.trim();
        }
        if (draft.modelName.trim().isNotEmpty) {
          _modelCtrl.text = draft.modelName.trim();
          if (!_knownModels.contains(draft.modelName.trim())) {
            _knownModels = [draft.modelName.trim(), ..._knownModels];
          }
        }
        if (draft.description.trim().isNotEmpty) {
          _descCtrl.text = draft.description.trim();
        }
        if (draft.instruction.trim().isNotEmpty) {
          _instructionCtrl.text = draft.instruction.trim();
        }
        _selectedSkills
          ..clear()
          ..addAll(draft.skills);
        _aiNotes = draft.notes;
      });
    } on ForbiddenException {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _error = 'Workspace admin access is required to generate agents.';
      });
    } on NotFoundException {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _error =
            'This MATE server does not support POST /dashboard/api/agents/generate yet.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _error = _friendlyError(e);
      });
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final description = _descCtrl.text.trim();
    final instruction = _instructionCtrl.text.trim();
    final modelName = _modelCtrl.text.trim();
    final projectId = _selectedProjectId ?? 1;

    if (name.isEmpty) {
      setState(() => _error = 'Agent name is required.');
      return;
    }
    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(name)) {
      setState(
        () => _error =
            'Agent name must start with a letter and contain only letters, digits, and underscores (e.g. flutter_reviewer).',
      );
      return;
    }
    if (description.isEmpty) {
      setState(() => _error = 'Description is required.');
      return;
    }
    if (instruction.isEmpty) {
      setState(() => _error = 'Instruction is required.');
      return;
    }

    // Build tool_config preserving existing keys on edit.
    final toolConfig = _isEdit
        ? Map<String, dynamic>.from(widget.existing!.toolConfig)
        : <String, dynamic>{};
    if (_selectedSkills.isEmpty) {
      toolConfig.remove('skills');
    } else {
      toolConfig['skills'] = _selectedSkills.toList()..sort();
    }
    if (_allowLocalTools) {
      toolConfig['client_tools'] = true;
    } else {
      toolConfig.remove('client_tools');
    }

    setState(() {
      _saving = true;
      _error = null;
      _saveStage = _isEdit ? 'Saving changes…' : 'Creating agent…';
    });

    String? warning;
    try {
      if (_isEdit) {
        await widget.client.updateAgentConfig(
          widget.existing!,
          name: name,
          projectId: projectId,
          modelName: modelName.isEmpty ? null : modelName,
          description: description,
          instruction: instruction,
          toolConfig: toolConfig,
        );
      } else {
        await widget.client.createAgent(
          name: name,
          type: 'llm',
          projectId: projectId,
          modelName: modelName.isEmpty ? null : modelName,
          description: description,
          instruction: instruction,
          toolConfig: toolConfig,
        );
        if (!mounted) return;
        setState(() => _saveStage = 'Creating agent folder…');
        try {
          await widget.client.createAgentFolder(name);
        } catch (e) {
          warning = 'Agent saved, but folder setup returned: ${_friendlyError(e)}';
        }
      }

      if (!mounted) return;
      setState(() => _saveStage = 'Activating agent…');
      try {
        await widget.client.reinitializeAgent(name);
      } catch (e) {
        final msg = 'Live reload returned: ${_friendlyError(e)}';
        warning = warning == null ? msg : '$warning ($msg)';
      }

      if (!mounted) return;
      Navigator.of(context).pop(
        AgentEditorResult(
          agentName: name,
          created: !_isEdit,
          warning: warning,
        ),
      );
    } on ForbiddenException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveStage = '';
        _error = 'Workspace admin access is required to save agents.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveStage = '';
        _error = _friendlyError(e);
      });
    }
  }

  Future<void> _confirmAndDelete() async {
    final existing = widget.existing;
    if (existing == null) return;

    final confirm = await showDialog<_DeleteAgentConfirmation>(
      context: context,
      builder: (_) => _ConfirmDeleteAgentDialog(
        agentName: existing.name,
        isHardcoded: existing.isHardcoded,
      ),
    );
    if (confirm == null || !confirm.confirmed || !mounted) return;

    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await widget.client.deleteAgent(
        existing.id,
        deleteFolder: confirm.deleteFolder,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        AgentEditorResult(
          agentName: existing.name,
          created: false,
          deleted: true,
        ),
      );
    } on ForbiddenException {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = 'Workspace admin access is required to delete agents.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = _friendlyError(e);
      });
    }
  }

  String _friendlyError(Object e) {
    if (e is ApiException) {
      return e.message;
    }
    return e.toString();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mate = context.mate;
    final busy = _generating || _saving || _deleting;

    return AlertDialog(
      backgroundColor: mate.bgSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: mate.border),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 12),
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      title: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: mate.accentSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              _isEdit ? Icons.tune_rounded : Icons.auto_awesome_rounded,
              size: 16,
              color: mate.accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _isEdit ? 'Edit Agent: ${widget.existing!.name}' : 'New Agent',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: mate.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  _isEdit
                      ? 'Update configuration and live-reload on MATE.'
                      : 'Draft with AI or configure manually — ready to chat immediately.',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          if (_isEdit)
            TextButton.icon(
              onPressed: busy
                  ? null
                  : () => setState(() => _showAiHelper = !_showAiHelper),
              icon: Icon(
                Icons.auto_awesome,
                size: 15,
                color: mate.accent,
              ),
              label: Text(
                _showAiHelper ? 'Hide AI helper' : 'AI helper',
                style: TextStyle(color: mate.accent, fontSize: 12),
              ),
            ),
          IconButton(
            tooltip: 'Close',
            icon: Icon(Icons.close_rounded, size: 18, color: mate.textTertiary),
            onPressed: busy ? null : () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 680,
        child: _loadingMeta
            ? const SizedBox(
                height: 180,
                child: Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : _forbidden
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Row(
                      children: [
                        Icon(Icons.lock_outline_rounded,
                            color: mate.danger, size: 22),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Creating or editing agents requires workspace admin permissions.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: mate.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_showAiHelper) ...[
                          _buildAiGeneratorBox(theme, mate, busy),
                          const SizedBox(height: 14),
                        ],
                        if (_aiNotes.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: mate.accentSoft,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: mate.accent.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final note in _aiNotes)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 2),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          Icons.info_outline_rounded,
                                          size: 14,
                                          color: mate.accent,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            note,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: mate.textPrimary,
                                              height: 1.35,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (_error != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: mate.danger.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: mate.danger.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.error_outline_rounded,
                                    size: 16, color: mate.danger),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style:
                                        theme.textTheme.bodySmall?.copyWith(
                                      color: mate.danger,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        // Row 1: Name + Project
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _nameCtrl,
                                enabled: !busy && !_isEdit,
                                decoration: InputDecoration(
                                  labelText: 'Agent name *',
                                  hintText: 'e.g. flutter_reviewer',
                                  helperText: _isEdit
                                      ? 'Agent identifier cannot be renamed here.'
                                      : 'Letters, digits, underscores',
                                  isDense: true,
                                  border: const OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 2,
                              child: DropdownButtonFormField<int>(
                                initialValue: _projects
                                        .any((p) => p.id == _selectedProjectId)
                                    ? _selectedProjectId
                                    : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Project *',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                items: [
                                  for (final proj in _projects)
                                    DropdownMenuItem<int>(
                                      value: proj.id,
                                      child: Text(
                                        proj.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: busy
                                    ? null
                                    : (v) => setState(
                                          () => _selectedProjectId = v,
                                        ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // Row 2: Model + quick pick menu
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _modelCtrl,
                                enabled: !busy,
                                decoration: const InputDecoration(
                                  labelText: 'Model',
                                  hintText:
                                      'gemini-2.5-flash or openrouter/...',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            if (_knownModels.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              PopupMenuButton<String>(
                                tooltip: 'Pick a model used in this workspace',
                                enabled: !busy,
                                onSelected: (m) => setState(() {
                                  _modelCtrl.text = m;
                                }),
                                itemBuilder: (_) => [
                                  for (final m in _knownModels)
                                    PopupMenuItem<String>(
                                      value: m,
                                      child: Text(
                                        m,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                ],
                                child: Container(
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10),
                                  decoration: BoxDecoration(
                                    color: mate.bgSurface2,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: mate.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.memory_rounded,
                                          size: 15, color: mate.textSecondary),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Models',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          color: mate.textSecondary,
                                        ),
                                      ),
                                      Icon(Icons.arrow_drop_down_rounded,
                                          size: 18, color: mate.textTertiary),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                        // Allow local tools switch
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: mate.bgSurface2,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: mate.border),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.build_outlined,
                                size: 16,
                                color: _allowLocalTools
                                    ? mate.accent
                                    : mate.textTertiary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Allow Local Tools (client_tools)',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                        color: mate.textPrimary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      'Lets this agent read/edit local project files and run approved commands in MATE Workroom.',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                        color: mate.textTertiary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: _allowLocalTools,
                                onChanged: busy
                                    ? null
                                    : (v) =>
                                        setState(() => _allowLocalTools = v),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _descCtrl,
                          enabled: !busy,
                          minLines: 2,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Description *',
                            hintText:
                                'Short summary of what this agent helps with.',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _instructionCtrl,
                          enabled: !busy,
                          minLines: 6,
                          maxLines: 12,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'System instruction *',
                            hintText:
                                'Detailed role, workflow, constraints, and output style...',
                            alignLabelWithHint: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        if (_availableSkills.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Icon(Icons.psychology_alt_outlined,
                                  size: 15, color: mate.textSecondary),
                              const SizedBox(width: 6),
                              Text(
                                'Workspace Skills (${_selectedSkills.length} selected)',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: mate.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final skill in _availableSkills)
                                FilterChip(
                                  selected:
                                      _selectedSkills.contains(skill.name),
                                  label: Text(
                                    skill.name,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: _selectedSkills.contains(skill.name)
                                          ? mate.accent
                                          : mate.textPrimary,
                                      fontWeight:
                                          _selectedSkills.contains(skill.name)
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                    ),
                                  ),
                                  tooltip: skill.description.isEmpty
                                      ? skill.name
                                      : skill.description,
                                  selectedColor: mate.accentSoft,
                                  checkmarkColor: mate.accent,
                                  side: BorderSide(
                                    color: _selectedSkills.contains(skill.name)
                                        ? mate.accent.withValues(alpha: 0.5)
                                        : mate.border,
                                  ),
                                  onSelected: busy
                                      ? null
                                      : (sel) {
                                          setState(() {
                                            if (sel) {
                                              _selectedSkills.add(skill.name);
                                            } else {
                                              _selectedSkills
                                                  .remove(skill.name);
                                            }
                                          });
                                        },
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
      ),
      actions: [
        SizedBox(
          width: 680,
          child: Row(
            children: [
              if (_isEdit && !_forbidden && !_loadingMeta)
                TextButton.icon(
                  onPressed: busy ? null : _confirmAndDelete,
                  style: TextButton.styleFrom(
                    foregroundColor: mate.danger,
                  ),
                  icon: _deleting
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: mate.danger,
                          ),
                        )
                      : const Icon(Icons.delete_outline_rounded, size: 16),
                  label: Text(_deleting ? 'Deleting…' : 'Delete'),
                ),
              const Spacer(),
              TextButton(
                onPressed: busy ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              if (!_forbidden && !_loadingMeta) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: busy ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          _isEdit ? Icons.save_outlined : Icons.check_rounded,
                          size: 16,
                        ),
                  label: Text(
                    _saving
                        ? _saveStage
                        : (_isEdit ? 'Save & Reload' : 'Create & Activate'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAiGeneratorBox(
    ThemeData theme,
    MateColors mate,
    bool busy,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mate.bgSurface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mate.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 15, color: mate.accent),
              const SizedBox(width: 6),
              Text(
                'AI Agent Helper',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: mate.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                'Auto-fills name, instruction & matching skills',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.textTertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _aiPromptCtrl,
                  enabled: !busy,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText:
                        'Describe what the agent should do (e.g. "Review Flutter code against clean architecture and write missing unit tests")...',
                    hintStyle: TextStyle(
                      color: mate.textTertiary,
                      fontSize: 12.5,
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: mate.bgSurface,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: busy ? null : _generateWithAi,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                ),
                icon: _generating
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: mate.accent,
                        ),
                      )
                    : Icon(Icons.auto_awesome, size: 16, color: mate.accent),
                label: Text(_generating ? 'Drafting…' : 'Generate'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeleteAgentConfirmation {
  const _DeleteAgentConfirmation({
    required this.confirmed,
    required this.deleteFolder,
  });

  final bool confirmed;
  final bool deleteFolder;
}

class _ConfirmDeleteAgentDialog extends StatefulWidget {
  const _ConfirmDeleteAgentDialog({
    required this.agentName,
    required this.isHardcoded,
  });

  final String agentName;
  final bool isHardcoded;

  @override
  State<_ConfirmDeleteAgentDialog> createState() =>
      _ConfirmDeleteAgentDialogState();
}

class _ConfirmDeleteAgentDialogState extends State<_ConfirmDeleteAgentDialog> {
  late bool _deleteFolder = !widget.isHardcoded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mate = context.mate;

    return AlertDialog(
      backgroundColor: mate.bgSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: mate.border),
      ),
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: mate.danger, size: 20),
          const SizedBox(width: 8),
          Text(
            'Delete agent?',
            style: theme.textTheme.titleSmall?.copyWith(
              color: mate.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This permanently deletes the configuration for "${widget.agentName}" from this workspace.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: mate.textSecondary,
                height: 1.4,
              ),
            ),
            if (!widget.isHardcoded) ...[
              const SizedBox(height: 12),
              CheckboxListTile(
                value: _deleteFolder,
                onChanged: (v) => setState(() => _deleteFolder = v ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                title: Text(
                  'Also delete agent folder on server',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textPrimary,
                  ),
                ),
                subtitle: Text(
                  'Removes agents/${widget.agentName}/ created from template.',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.textTertiary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: mate.danger),
          onPressed: () => Navigator.of(context).pop(
            _DeleteAgentConfirmation(
              confirmed: true,
              deleteFolder: !widget.isHardcoded && _deleteFolder,
            ),
          ),
          child: const Text('Delete agent'),
        ),
      ],
    );
  }
}
