import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/mate_theme.dart';
import '../chat/chat_providers.dart';
import 'knowledge_models.dart';
import 'knowledge_provider.dart';
import 'local_knowledge_sync_service.dart';

class LocalKnowledgeView extends ConsumerStatefulWidget {
  const LocalKnowledgeView({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  ConsumerState<LocalKnowledgeView> createState() => _LocalKnowledgeViewState();
}

class _LocalKnowledgeViewState extends ConsumerState<LocalKnowledgeView> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final agent = ref.read(chatProvider).selectedAgent?.name;
      ref.read(localKnowledgeProvider.notifier).refresh(agent: agent);
    });
  }

  Future<void> _addFolderFlow() async {
    final chat = ref.read(chatProvider);
    final agent = chat.selectedAgent?.name ?? chat.agents.firstOrNull?.name;
    if (agent == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select an agent first.')),
      );
      return;
    }

    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Choose a local folder to index as agent knowledge',
    );
    if (uri == null || !mounted) return;
    final folderPath = uri.isScheme('file') ? uri.toFilePath() : uri.path;
    if (folderPath.trim().isEmpty) return;

    final limits = ref.read(localKnowledgeProvider).limits;
    FolderScanSummary scan;
    try {
      scan = await LocalKnowledgeSyncService.scanFolder(
        folderPath,
        limits: limits,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not scan folder: $e')),
      );
      return;
    }
    if (!mounted) return;

    final nameController = TextEditingController(
      text: p.basename(scan.folderPath),
    );
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final mate = ctx.mate;
        final theme = Theme.of(ctx);
        final kb = (scan.totalChars / 1024).toStringAsFixed(1);
        return AlertDialog(
          title: const Text('Confirm Local Folder Sync'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'MATE Workroom reads text locally and uploads it to the server so agents in "$agent"\'s project can search it.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Knowledge source name',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: mate.bgSurface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: mate.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        scan.folderPath,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontFamily: 'Menlo',
                          color: mate.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${scan.files.length} indexable file(s) (~$kb KB of text)'
                        '${scan.skipped.isNotEmpty ? ' · ${scan.skipped.length} skipped (binary/empty/limit)' : ''}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Private by default: only your own runs search this folder unless you explicitly request project sharing.',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: scan.files.isEmpty
                  ? null
                  : () => Navigator.of(ctx).pop(true),
              child: const Text('Upload & Sync'),
            ),
          ],
        );
      },
    );

    final chosenName = nameController.text.trim().isEmpty
        ? p.basename(scan.folderPath)
        : nameController.text.trim();
    nameController.dispose();

    if (approved != true || !mounted) return;
    await ref.read(localKnowledgeProvider.notifier).createAndSyncFolder(
          agent: agent,
          name: chosenName,
          scan: scan,
        );
  }

  Future<void> _rebindAndSync(LocalKnowledgeSource source, String? agent) async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select local folder for "${source.name}"',
    );
    if (uri == null || !mounted) return;
    final path = uri.isScheme('file') ? uri.toFilePath() : uri.path;
    if (path.trim().isEmpty) return;
    final notifier = ref.read(localKnowledgeProvider.notifier);
    await notifier.bindFolder(source.id, path);
    await notifier.syncSource(source.id, agentForRefresh: agent);
  }

  Future<void> _confirmDelete(LocalKnowledgeSource source) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${source.name}"?'),
        content: const Text(
          'This removes the indexed knowledge copy from the MATE server. Your local files on disk are never modified.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.mate.danger),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await ref.read(localKnowledgeProvider.notifier).deleteSource(source.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(localKnowledgeProvider);
    final notifier = ref.read(localKnowledgeProvider.notifier);
    final activeAgent = ref.watch(chatProvider.select((c) => c.selectedAgent));
    final mate = context.mate;
    final theme = Theme.of(context);

    return Column(
      children: [
        Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: mate.bgPage,
            border: Border(bottom: BorderSide(color: mate.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.library_books_outlined, size: 19, color: mate.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Local Folder Knowledge',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: mate.textPrimary,
                        ),
                      ),
                    ),
                    if (activeAgent != null) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: mate.accentSoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            activeAgent.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.accent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: state.isSyncing ? null : _addFolderFlow,
                icon: const Icon(Icons.create_new_folder_outlined, size: 15),
                label: const Text('Add folder'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Refresh',
                iconSize: 18,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.refresh_rounded),
                onPressed: state.isLoading
                    ? null
                    : () => notifier.refresh(agent: activeAgent?.name),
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
          ),
        ),
        if (state.isSyncing && state.syncProgressText != null)
          Container(
            width: double.infinity,
            color: mate.accentSoft,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text(
                  state.syncProgressText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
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
          child: state.isLoading && state.sources.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : state.sources.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.library_books_outlined,
                                size: 42,
                                color: mate.textTertiary,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'No synced local folders yet',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: mate.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Opt in a local folder to index its text (Markdown, code, PDF, Office docs) as a private knowledge source for your runs. Up to ${state.limits.sourcesPerProject} folders per project.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mate.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(24),
                      itemCount: state.sources.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final src = state.sources[index];
                        final boundPath = state.folderBindings[src.id];
                        final syncSummary = state.lastSyncBySourceId[src.id];
                        final isSyncingThis = state.syncingSourceId == src.id;
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: _KnowledgeSourceCard(
                              source: src,
                              boundPath: boundPath,
                              syncSummary: syncSummary,
                              isSyncing: isSyncingThis,
                              onSync: boundPath == null
                                  ? () =>
                                      _rebindAndSync(src, activeAgent?.name)
                                  : () => notifier.syncSource(
                                        src.id,
                                        agentForRefresh: activeAgent?.name,
                                      ),
                              onToggleSharing: () => notifier.setSharing(
                                src.id,
                                share: !src.isSharedOrRequested,
                              ),
                              onDelete: () => _confirmDelete(src),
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

class _KnowledgeSourceCard extends StatelessWidget {
  const _KnowledgeSourceCard({
    required this.source,
    required this.boundPath,
    required this.syncSummary,
    required this.isSyncing,
    required this.onSync,
    required this.onToggleSharing,
    required this.onDelete,
  });

  final LocalKnowledgeSource source;
  final String? boundPath;
  final KnowledgeSyncSummary? syncSummary;
  final bool isSyncing;
  final VoidCallback onSync;
  final VoidCallback onToggleSharing;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final sharingLabel = switch (source.sharing) {
      'yes' => 'Shared with project',
      'requested' => 'Share requested',
      _ => 'Private (only your runs)',
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: mate.bgSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: mate.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.folder_outlined, size: 18, color: mate.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  source.name,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: source.sharing == 'yes'
                      ? mate.accentSoft
                      : mate.bgSurface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: mate.border),
                ),
                child: Text(
                  sharingLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: source.sharing == 'yes'
                        ? mate.accent
                        : mate.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${source.documents} doc${source.documents == 1 ? '' : 's'}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.textTertiary,
                ),
              ),
            ],
          ),
          if (boundPath != null) ...[
            const SizedBox(height: 6),
            Text(
              boundPath!,
              style: theme.textTheme.labelSmall?.copyWith(
                fontFamily: 'Menlo',
                color: mate.textSecondary,
              ),
            ),
          ],
          if (syncSummary != null) ...[
            const SizedBox(height: 6),
            Text(
              'Last sync: ${syncSummary!.written} uploaded, ${syncSummary!.kept} unchanged, ${syncSummary!.deleted} deleted'
              '${syncSummary!.skippedCount > 0 ? ', ${syncSummary!.skippedCount} skipped' : ''}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: mate.accent2,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: isSyncing ? null : onSync,
                icon: isSyncing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded, size: 15),
                label: Text(
                  boundPath == null ? 'Link folder & sync' : 'Sync now',
                ),
              ),
              OutlinedButton.icon(
                onPressed: isSyncing ? null : onToggleSharing,
                icon: Icon(
                  source.isSharedOrRequested
                      ? Icons.lock_outline_rounded
                      : Icons.group_outlined,
                  size: 15,
                ),
                label: Text(
                  source.isSharedOrRequested
                      ? 'Make private'
                      : 'Request project sharing',
                ),
              ),
              IconButton(
                tooltip: 'Remove knowledge source',
                iconSize: 18,
                icon: Icon(Icons.delete_outline_rounded, color: mate.danger),
                onPressed: isSyncing ? null : onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
