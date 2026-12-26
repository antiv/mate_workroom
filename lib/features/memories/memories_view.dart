import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/mate_theme.dart';
import '../chat/chat_providers.dart';
import 'memories_provider.dart';
import 'memory_models.dart';

enum _MemoriesTab { aboutMe, blocks }

class MemoriesView extends ConsumerStatefulWidget {
  const MemoriesView({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  ConsumerState<MemoriesView> createState() => _MemoriesViewState();
}

class _MemoriesViewState extends ConsumerState<MemoriesView> {
  _MemoriesTab _tab = _MemoriesTab.aboutMe;
  bool _didAutoSelectTab = false;
  final _blockSearchController = TextEditingController();
  String _blockSearchQuery = '';

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final activeAgent = ref.read(chatProvider).selectedAgent?.name;
      await ref.read(memoriesProvider.notifier).openForAgent(activeAgent);
      if (!mounted || _didAutoSelectTab) return;
      _didAutoSelectTab = true;
      final s = ref.read(memoriesProvider);
      if (s.memories.isEmpty && s.memoryBlocks.isNotEmpty) {
        setState(() => _tab = _MemoriesTab.blocks);
      }
    });
  }

  @override
  void dispose() {
    _blockSearchController.dispose();
    super.dispose();
  }

  Future<void> _confirmClearAll() async {
    final state = ref.read(memoriesProvider);
    final scope = state.agentFilter != null
        ? 'stored by "${state.agentFilter}"'
        : 'across all agents in this workspace';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget memories?'),
        content: Text(
          'This will permanently delete all ${state.memories.length} memory item(s) $scope.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.mate.danger),
            child: const Text('Forget all'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final count = await ref.read(memoriesProvider.notifier).deleteAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Deleted $count memory item(s).')),
      );
    }
  }

  Future<void> _openBlockEditor({
    MemoryBlockItem? existing,
    required List<String> agentNames,
  }) async {
    final state = ref.read(memoriesProvider);
    final activeAgent = ref.read(chatProvider).selectedAgent?.name;
    final defaultAgent = existing?.agentName ??
        state.agentFilter ??
        activeAgent ??
        agentNames.firstOrNull;
    if (defaultAgent == null) return;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _MemoryBlockEditorDialog(
        existing: existing,
        agentNames: agentNames,
        initialAgent: defaultAgent,
        onCreate: ({
          required String agentName,
          required String label,
          required String value,
          String? description,
          int? characterLimit,
          required bool readOnly,
        }) {
          return ref.read(memoriesProvider.notifier).createMemoryBlock(
                agentName: agentName,
                label: label,
                value: value,
                description: description,
                characterLimit: characterLimit,
                readOnly: readOnly,
              );
        },
        onUpdate: ({
          required MemoryBlockItem block,
          required String value,
          String? description,
          int? characterLimit,
          required bool readOnly,
        }) {
          return ref.read(memoriesProvider.notifier).updateMemoryBlock(
                block: block,
                value: value,
                description: description,
                characterLimit: characterLimit,
                readOnly: readOnly,
              );
        },
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            existing != null
                ? 'Memory block "${existing.label}" updated.'
                : 'Memory block created.',
          ),
        ),
      );
    }
  }

  Future<void> _confirmDeleteBlock(MemoryBlockItem block) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete memory block "${block.label}"?'),
        content: const Text(
          'This removes the memory block from the project. You can restore deleted blocks from the MATE dashboard history.',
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
    if (ok == true && mounted) {
      await ref.read(memoriesProvider.notifier).deleteMemoryBlock(block);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(memoriesProvider);
    final notifier = ref.read(memoriesProvider.notifier);
    final agents = ref.watch(chatProvider.select((c) => c.agents));
    final mate = context.mate;
    final theme = Theme.of(context);

    final agentNames = <String>{
      for (final a in agents) a.name,
      for (final m in state.memories)
        if (m.agent.isNotEmpty) m.agent,
      for (final b in state.memoryBlocks)
        for (final a in b.displayAgents)
          if (a.isNotEmpty) a,
    }.toList()
      ..sort();

    final selectedFilter =
        agentNames.contains(state.agentFilter) ? state.agentFilter : null;

    return Column(
      children: [
        // Responsive header bar (safe at narrow widths & long agent names)
        Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: mate.bgPage,
            border: Border(bottom: BorderSide(color: mate.border)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 740;
              return Row(
                children: [
                  Icon(Icons.psychology_outlined, size: 19, color: mate.accent),
                  const SizedBox(width: 8),
                  if (!narrow) ...[
                    Flexible(
                      child: Text(
                        'Memories',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: mate.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  SegmentedButton<_MemoriesTab>(
                    segments: [
                      ButtonSegment(
                        value: _MemoriesTab.aboutMe,
                        label: Text('About me (${state.memories.length})'),
                      ),
                      ButtonSegment(
                        value: _MemoriesTab.blocks,
                        label: Text('Blocks (${state.memoryBlocks.length})'),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (s) {
                      if (s.isNotEmpty) setState(() => _tab = s.first);
                    },
                    style: ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      textStyle:
                          WidgetStatePropertyAll(theme.textTheme.labelSmall),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (agentNames.isNotEmpty)
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 110,
                          maxWidth: 210,
                        ),
                        child: DropdownButtonFormField<String?>(
                          key: ValueKey('mem_filter_$selectedFilter'),
                          initialValue: selectedFilter,
                          isDense: true,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text(
                                'All agents',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final name in agentNames)
                              DropdownMenuItem<String?>(
                                value: name,
                                child: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) => notifier.setAgentFilter(v),
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (_tab == _MemoriesTab.aboutMe &&
                      state.memories.isNotEmpty) ...[
                    OutlinedButton.icon(
                      onPressed: state.isDeleting ? null : _confirmClearAll,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: mate.danger,
                        side: BorderSide(
                          color: mate.danger.withValues(alpha: 0.5),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 15),
                      label: Text(
                        narrow
                            ? 'Forget'
                            : (selectedFilter != null
                                ? 'Forget agent'
                                : 'Forget all'),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ] else if (_tab == _MemoriesTab.blocks &&
                      !state.memoryBlocksForbidden &&
                      agentNames.isNotEmpty) ...[
                    FilledButton.icon(
                      onPressed: state.isSaving
                          ? null
                          : () => _openBlockEditor(agentNames: agentNames),
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: Text(narrow ? 'New' : 'New block'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  IconButton(
                    tooltip: 'Refresh',
                    iconSize: 18,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: state.isLoading ? null : notifier.refresh,
                  ),
                  IconButton(
                    tooltip: 'Back to chat',
                    iconSize: 18,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: widget.onClose,
                  ),
                ],
              );
            },
          ),
        ),
        if (state.errorMessage != null)
          Container(
            width: double.infinity,
            color: mate.dangerSoft,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Text(
              state.errorMessage!,
              style: theme.textTheme.bodySmall?.copyWith(color: mate.danger),
            ),
          ),
        Expanded(
          child: state.isLoading &&
                  state.memories.isEmpty &&
                  state.memoryBlocks.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _tab == _MemoriesTab.aboutMe
                  ? _buildPersonalMemoriesList(context, state, notifier)
                  : _buildMemoryBlocksList(
                      context,
                      state,
                      agentNames: agentNames,
                    ),
        ),
      ],
    );
  }

  Widget _buildPersonalMemoriesList(
    BuildContext context,
    MemoriesState state,
    MemoriesNotifier notifier,
  ) {
    final mate = context.mate;
    final theme = Theme.of(context);
    if (state.memories.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.psychology_outlined,
                  size: 42,
                  color: mate.textTertiary,
                ),
                const SizedBox(height: 10),
                Text(
                  'No personal memories stored about you',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: mate.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  'Long-term facts extracted from your conversations and User Profile items appear here.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textSecondary,
                  ),
                ),
                if (state.memoryBlocks.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        setState(() => _tab = _MemoriesTab.blocks),
                    icon: const Icon(Icons.view_agenda_outlined, size: 16),
                    label: Text(
                      'View ${state.memoryBlocks.length} Memory Block(s)',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(24),
      itemCount: state.memories.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = state.memories[index];
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: _MemoryCard(
              item: item,
              disabled: state.isDeleting,
              onDelete: () => notifier.deleteMemory(item.id),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMemoryBlocksList(
    BuildContext context,
    MemoriesState state, {
    required List<String> agentNames,
  }) {
    final mate = context.mate;
    final theme = Theme.of(context);

    if (state.memoryBlocksForbidden) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 38,
                  color: mate.textTertiary,
                ),
                const SizedBox(height: 10),
                Text(
                  'Workspace admin required',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Viewing and editing project Memory Blocks requires workspace admin or owner permissions.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (state.memoryBlocks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.view_agenda_outlined,
                  size: 42,
                  color: mate.textTertiary,
                ),
                const SizedBox(height: 10),
                Text(
                  'No memory blocks found',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: mate.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  state.agentFilter != null
                      ? 'No project memory blocks found for "${state.agentFilter}".'
                      : 'Shared named notes (policies, instructions, customer notes) belonging to your projects appear here.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final query = _blockSearchQuery.trim().toLowerCase();
    final filteredBlocks = query.isEmpty
        ? state.memoryBlocks
        : state.memoryBlocks.where((b) {
            return b.label.toLowerCase().contains(query) ||
                b.description.toLowerCase().contains(query) ||
                b.value.toLowerCase().contains(query) ||
                b.displayAgents.any((a) => a.toLowerCase().contains(query));
          }).toList(growable: false);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 6),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _blockSearchController,
                      onChanged: (v) => setState(() => _blockSearchQuery = v),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText:
                            'Search memory blocks by label, description, or value…',
                        isDense: true,
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 17,
                          color: mate.textTertiary,
                        ),
                        suffixIcon: _blockSearchQuery.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                iconSize: 16,
                                icon: Icon(
                                  Icons.close_rounded,
                                  color: mate.textTertiary,
                                ),
                                onPressed: () {
                                  _blockSearchController.clear();
                                  setState(() => _blockSearchQuery = '');
                                },
                              ),
                      ),
                    ),
                  ),
                  if (query.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Text(
                      '${filteredBlocks.length}/${state.memoryBlocks.length}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: filteredBlocks.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No memory blocks match "$_blockSearchQuery".',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textSecondary,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
                  itemCount: filteredBlocks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final block = filteredBlocks[index];
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: _MemoryBlockCard(
                          block: block,
                          disabled: state.isDeleting || state.isSaving,
                          onEdit: () => _openBlockEditor(
                            existing: block,
                            agentNames: agentNames,
                          ),
                          onDelete: () => _confirmDeleteBlock(block),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard({
    required this.item,
    required this.disabled,
    required this.onDelete,
  });

  final AgentMemoryItem item;
  final bool disabled;
  final VoidCallback onDelete;

  String _shortDate(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return raw;
    final y = dt.year.toString();
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final updated = _shortDate(item.updatedAt ?? item.createdAt);
    final expires = _shortDate(item.expiresAt);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: mate.bgSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mate.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: mate.accentSoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        item.agent,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: mate.bgSurface2,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: mate.border),
                      ),
                      child: Text(
                        item.isProfile ? 'Profile' : 'Memory',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    if (updated.isNotEmpty)
                      Text(
                        'Updated $updated${expires.isNotEmpty ? ' · Expires $expires' : ''}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textTertiary,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SelectableText(
                  item.content,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: mate.textPrimary,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Forget this fact',
            iconSize: 18,
            icon: Icon(Icons.delete_outline_rounded, color: mate.danger),
            onPressed: disabled ? null : onDelete,
          ),
        ],
      ),
    );
  }
}

class _MemoryBlockCard extends StatelessWidget {
  const _MemoryBlockCard({
    required this.block,
    required this.disabled,
    required this.onEdit,
    required this.onDelete,
  });

  final MemoryBlockItem block;
  final bool disabled;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final charLabel = block.characterLimit != null
        ? '${block.value.length} / ${block.characterLimit} chars'
        : '${block.value.length} chars';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: mate.bgSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mate.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                block.readOnly
                    ? Icons.lock_outline_rounded
                    : Icons.view_agenda_outlined,
                size: 16,
                color: block.readOnly ? Colors.amber.shade700 : mate.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  block.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontFamily: 'Menlo',
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                ),
              ),
              if (block.readOnly) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade700.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Colors.amber.shade700.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    'Read-only',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.amber.shade700,
                      fontWeight: FontWeight.w600,
                      fontSize: 10.5,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 6),
              Text(
                charLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.textTertiary,
                  fontSize: 11,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Edit memory block',
                iconSize: 17,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.edit_outlined, color: mate.textSecondary),
                onPressed: disabled ? null : onEdit,
              ),
              IconButton(
                tooltip: block.readOnly
                    ? 'Unlock read-only in Edit before deleting'
                    : 'Delete memory block',
                iconSize: 17,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: block.readOnly ? mate.textTertiary : mate.danger,
                ),
                onPressed: (disabled || block.readOnly) ? null : onDelete,
              ),
            ],
          ),
          if (block.displayAgents.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final agent in block.displayAgents)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: mate.accentSoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      agent,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.accent,
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (block.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              block.description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: mate.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: mate.bgSurface2,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mate.border),
            ),
            child: SelectableText(
              block.value,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'Menlo',
                color: mate.textPrimary,
                height: 1.45,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MemoryBlockEditorDialog extends StatefulWidget {
  const _MemoryBlockEditorDialog({
    this.existing,
    required this.agentNames,
    required this.initialAgent,
    required this.onCreate,
    required this.onUpdate,
  });

  final MemoryBlockItem? existing;
  final List<String> agentNames;
  final String initialAgent;
  final Future<bool> Function({
    required String agentName,
    required String label,
    required String value,
    String? description,
    int? characterLimit,
    required bool readOnly,
  }) onCreate;
  final Future<bool> Function({
    required MemoryBlockItem block,
    required String value,
    String? description,
    int? characterLimit,
    required bool readOnly,
  }) onUpdate;

  @override
  State<_MemoryBlockEditorDialog> createState() =>
      _MemoryBlockEditorDialogState();
}

class _MemoryBlockEditorDialogState extends State<_MemoryBlockEditorDialog> {
  late String _agentName = widget.initialAgent;
  late final TextEditingController _labelController = TextEditingController(
    text: widget.existing?.label ?? '',
  );
  late final TextEditingController _descriptionController =
      TextEditingController(text: widget.existing?.description ?? '');
  late final TextEditingController _valueController = TextEditingController(
    text: widget.existing?.value ?? '',
  );
  late final TextEditingController _limitController = TextEditingController(
    text: widget.existing?.characterLimit?.toString() ?? '',
  );
  late bool _readOnly = widget.existing?.readOnly ?? false;
  bool _saving = false;

  @override
  void dispose() {
    _labelController.dispose();
    _descriptionController.dispose();
    _valueController.dispose();
    _limitController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final value = _valueController.text;
    final label = _labelController.text.trim();
    if (widget.existing == null && (label.isEmpty || value.isEmpty)) return;
    final limit = int.tryParse(_limitController.text.trim());
    setState(() => _saving = true);
    final ok = widget.existing != null
        ? await widget.onUpdate(
            block: widget.existing!,
            value: value,
            description: _descriptionController.text.trim(),
            characterLimit: limit,
            readOnly: _readOnly,
          )
        : await widget.onCreate(
            agentName: _agentName,
            label: label,
            value: value,
            description: _descriptionController.text.trim(),
            characterLimit: limit,
            readOnly: _readOnly,
          );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final mate = context.mate;
    final theme = Theme.of(context);
    return Dialog(
      backgroundColor: mate.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: mate.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.view_agenda_outlined,
                      size: 18, color: mate.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      existing != null
                          ? 'Edit memory block: ${existing.label}'
                          : 'New memory block',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: mate.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (existing == null) ...[
                DropdownButtonFormField<String>(
                  initialValue: widget.agentNames.contains(_agentName)
                      ? _agentName
                      : widget.agentNames.firstOrNull,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Agent / project',
                  ),
                  items: [
                    for (final name in widget.agentNames)
                      DropdownMenuItem(
                        value: name,
                        child: Text(name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) {
                          if (v != null) setState(() => _agentName = v);
                        },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _labelController,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Label',
                    hintText: 'e.g. returns_policy',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _descriptionController,
                      enabled: !_saving,
                      decoration: const InputDecoration(
                        labelText: 'Description (optional)',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _limitController,
                      enabled: !_saving,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Char limit',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: TextField(
                  controller: _valueController,
                  enabled: !_saving,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'Menlo',
                    color: mate.textPrimary,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Value',
                    alignLabelWithHint: true,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Read-only (prevent edits by agents)'),
                  value: _readOnly,
                  onChanged:
                      _saving ? null : (v) => setState(() => _readOnly = v),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _submit,
                    child: Text(existing != null ? 'Save changes' : 'Create'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
