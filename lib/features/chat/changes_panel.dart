import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/mate_theme.dart';
import 'file_diff_utils.dart';

class _GitFileEntry {
  const _GitFileEntry({
    required this.statusCode,
    required this.relativePath,
    required this.fullPath,
  });

  final String statusCode;
  final String relativePath;
  final String fullPath;
}

/// Right-side panel showing all session file edits (with +N/-M, Keep all,
/// Discard all) plus live `git status` when the allowed folder is a Git repo.
class ChangesPanel extends StatefulWidget {
  const ChangesPanel({
    super.key,
    required this.allowedFolders,
    required this.onOpenFileDiff,
    required this.onClose,
    this.width = 400,
  });

  final List<String> allowedFolders;
  final void Function(String filePath, {bool showDiff}) onOpenFileDiff;
  final VoidCallback onClose;
  final double width;

  @override
  State<ChangesPanel> createState() => _ChangesPanelState();
}

class _ChangesPanelState extends State<ChangesPanel> {
  bool _loadingGit = false;
  String? _gitBranch;
  String? _gitRepoRoot;
  List<_GitFileEntry> _gitFiles = const [];

  @override
  void initState() {
    super.initState();
    FileDiffStore.instance.addListener(_onStoreChanged);
    _refreshGit();
  }

  @override
  void didUpdateWidget(covariant ChangesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.allowedFolders.join('|') != widget.allowedFolders.join('|')) {
      _refreshGit();
    }
  }

  @override
  void dispose() {
    FileDiffStore.instance.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
      _refreshGit();
    }
  }

  Future<void> _refreshGit() async {
    if (widget.allowedFolders.isEmpty) {
      if (mounted) {
        setState(() {
          _gitBranch = null;
          _gitRepoRoot = null;
          _gitFiles = const [];
        });
      }
      return;
    }

    final root = widget.allowedFolders.first;
    if (!Directory(root).existsSync()) return;

    if (mounted) setState(() => _loadingGit = true);
    try {
      final topRes = await Process.run(
        'git',
        ['rev-parse', '--show-toplevel'],
        workingDirectory: root,
      );
      if (topRes.exitCode != 0) {
        if (mounted) {
          setState(() {
            _loadingGit = false;
            _gitBranch = null;
            _gitRepoRoot = null;
            _gitFiles = const [];
          });
        }
        return;
      }
      final repoRoot = (topRes.stdout as String).trim();
      final branchRes = await Process.run(
        'git',
        ['rev-parse', '--abbrev-ref', 'HEAD'],
        workingDirectory: repoRoot,
      );
      final statusRes = await Process.run(
        'git',
        ['status', '--porcelain'],
        workingDirectory: repoRoot,
      );

      final parsed = <_GitFileEntry>[];
      if (statusRes.exitCode == 0) {
        final lines = (statusRes.stdout as String)
            .replaceAll('\r\n', '\n')
            .split('\n');
        for (final raw in lines) {
          if (raw.length < 4) continue;
          final code = raw.substring(0, 2).trim();
          var rel = raw.substring(3).trim();
          if (rel.contains(' -> ')) {
            rel = rel.split(' -> ').last.trim();
          }
          if (rel.startsWith('"') && rel.endsWith('"') && rel.length >= 2) {
            rel = rel.substring(1, rel.length - 1);
          }
          parsed.add(
            _GitFileEntry(
              statusCode: code.isEmpty ? 'M' : code,
              relativePath: rel,
              fullPath: p.join(repoRoot, rel),
            ),
          );
        }
      }

      if (!mounted) return;
      setState(() {
        _loadingGit = false;
        _gitRepoRoot = repoRoot;
        _gitBranch = branchRes.exitCode == 0
            ? (branchRes.stdout as String).trim()
            : null;
        _gitFiles = parsed;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingGit = false;
          _gitBranch = null;
          _gitRepoRoot = null;
          _gitFiles = const [];
        });
      }
    }
  }

  Future<void> _openGitFileWithDiff(_GitFileEntry entry) async {
    // If not already tracked in FileDiffStore, seed baseline from `git show HEAD:<rel>`
    // so clicking any Git-modified file opens a live Git-style diff!
    if (FileDiffStore.instance.getBaseline(entry.fullPath) == null &&
        _gitRepoRoot != null) {
      if (entry.statusCode == '??' || entry.statusCode == 'A') {
        FileDiffStore.instance.recordBeforeWrite(
          filePath: entry.fullPath,
          existedBefore: false,
          originalContent: '',
        );
      } else {
        try {
          final res = await Process.run(
            'git',
            ['show', 'HEAD:${entry.relativePath}'],
            workingDirectory: _gitRepoRoot,
          );
          if (res.exitCode == 0) {
            FileDiffStore.instance.recordBeforeWrite(
              filePath: entry.fullPath,
              existedBefore: true,
              originalContent: res.stdout as String,
            );
          }
        } catch (_) {}
      }
    }
    widget.onOpenFileDiff(entry.fullPath, showDiff: true);
  }

  Future<void> _discardSingle(FileChangeBaseline baseline) async {
    try {
      final f = File(baseline.filePath);
      if (!baseline.existedBefore) {
        if (f.existsSync()) await f.delete();
      } else {
        await f.writeAsString(baseline.originalContent, flush: true);
      }
      FileDiffStore.instance.clear(baseline.filePath);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Discarded changes to ${p.basename(baseline.filePath)}'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to discard: $e')),
      );
    }
  }

  Future<void> _discardAll() async {
    final entries = FileDiffStore.instance.entries;
    if (entries.isEmpty) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard all session changes?'),
        content: Text(
          'This will revert ${entries.length} modified/created '
          '${entries.length == 1 ? 'file' : 'files'} back to their pre-edit state.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: context.mate.danger,
            ),
            child: const Text('Discard all'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    var reverted = 0;
    for (final b in entries) {
      try {
        final f = File(b.filePath);
        if (!b.existedBefore) {
          if (f.existsSync()) await f.delete();
        } else {
          await f.writeAsString(b.originalContent, flush: true);
        }
        reverted++;
      } catch (_) {}
    }
    FileDiffStore.instance.clearAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Reverted $reverted ${reverted == 1 ? 'file' : 'files'}.'),
      ),
    );
  }

  (int, int) _computeCounts(FileChangeBaseline b) {
    try {
      final f = File(b.filePath);
      final current = f.existsSync()
          ? utf8.decode(f.readAsBytesSync(), allowMalformed: true)
          : '';
      final diff = LineDiffEngine.compute(b.originalContent, current);
      return (diff.addedCount, diff.removedCount);
    } catch (_) {
      return (0, 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final addedColor =
        isDark ? const Color(0xFF5AC576) : const Color(0xFF1F7A3D);
    final removedColor =
        isDark ? const Color(0xFFEF6661) : const Color(0xFFCB4644);

    final sessionEntries = FileDiffStore.instance.entries;

    return SizedBox(
      width: widget.width,
      child: Container(
        decoration: BoxDecoration(
          color: mate.bgPage,
          border: Border(left: BorderSide(color: mate.border)),
        ),
        child: Column(
          children: [
            // Header
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: mate.bgSurface,
                border: Border(bottom: BorderSide(color: mate.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.difference_outlined, size: 18, color: mate.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Changes (${sessionEntries.length})',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: mate.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh Git status',
                    iconSize: 17,
                    constraints:
                        const BoxConstraints.tightFor(width: 30, height: 30),
                    padding: EdgeInsets.zero,
                    icon: _loadingGit
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(Icons.refresh_rounded, color: mate.textSecondary),
                    onPressed: _loadingGit ? null : _refreshGit,
                  ),
                  IconButton(
                    tooltip: 'Close Changes panel',
                    iconSize: 18,
                    constraints:
                        const BoxConstraints.tightFor(width: 30, height: 30),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: widget.onClose,
                  ),
                ],
              ),
            ),

            // Bulk action bar when session edits exist
            if (sessionEntries.isNotEmpty)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: mate.bgSurface2,
                  border: Border(bottom: BorderSide(color: mate.border)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Session edits',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: FileDiffStore.instance.clearAll,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        'Keep all',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: _discardAll,
                      icon: Icon(Icons.undo_rounded,
                          size: 13, color: removedColor),
                      label: Text(
                        'Discard all',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: removedColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        side: BorderSide(
                          color: removedColor.withValues(alpha: 0.45),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Body
            Expanded(
              child: (sessionEntries.isEmpty && _gitFiles.isEmpty)
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check_circle_outline_rounded,
                                size: 34, color: mate.textTertiary),
                            const SizedBox(height: 10),
                            Text(
                              'No pending changes',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: mate.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Files modified by the agent or in the editor will appear here with Git-style diffs and one-click Discard.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: mate.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        if (sessionEntries.isNotEmpty) ...[
                          for (final b in sessionEntries)
                            _buildSessionEntryTile(
                              b,
                              mate: mate,
                              theme: theme,
                              addedColor: addedColor,
                              removedColor: removedColor,
                            ),
                        ],
                        if (_gitRepoRoot != null) ...[
                          if (sessionEntries.isNotEmpty)
                            const SizedBox(height: 14),
                          Row(
                            children: [
                              Icon(Icons.account_tree_outlined,
                                  size: 14, color: mate.textSecondary),
                              const SizedBox(width: 6),
                              Text(
                                'Git working tree',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: mate.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (_gitBranch != null) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: mate.accentSoft,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    _gitBranch!,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      color: mate.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                              const Spacer(),
                              Text(
                                '${_gitFiles.length}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: mate.textTertiary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (_gitFiles.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                'Working tree clean.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mate.textTertiary,
                                ),
                              ),
                            )
                          else
                            for (final g in _gitFiles)
                              _buildGitFileTile(
                                g,
                                mate: mate,
                                theme: theme,
                                addedColor: addedColor,
                                removedColor: removedColor,
                              ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionEntryTile(
    FileChangeBaseline b, {
    required MateColors mate,
    required ThemeData theme,
    required Color addedColor,
    required Color removedColor,
  }) {
    final (added, removed) = _computeCounts(b);
    final name = p.basename(b.filePath);
    final dir = p.basename(p.dirname(b.filePath));
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: mate.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mate.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => widget.onOpenFileDiff(b.filePath, showDiff: true),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                b.existedBefore
                    ? Icons.edit_document
                    : Icons.note_add_outlined,
                size: 15,
                color: b.existedBefore ? mate.accent : addedColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: mate.textPrimary,
                      ),
                    ),
                    Text(
                      dir,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        color: mate.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              if (added > 0)
                Text(
                  '+$added',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: addedColor,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              if (added > 0 && removed > 0) const SizedBox(width: 5),
              if (removed > 0)
                Text(
                  '-$removed',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: removedColor,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Discard changes',
                constraints:
                    const BoxConstraints.tightFor(width: 26, height: 26),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.undo_rounded, size: 15, color: removedColor),
                onPressed: () => _discardSingle(b),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGitFileTile(
    _GitFileEntry g, {
    required MateColors mate,
    required ThemeData theme,
    required Color addedColor,
    required Color removedColor,
  }) {
    final badgeColor = switch (g.statusCode) {
      '??' || 'A' => addedColor,
      'D' => removedColor,
      _ => mate.accent,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 5),
      decoration: BoxDecoration(
        color: mate.bgSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mate.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _openGitFileWithDiff(g),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              Container(
                width: 22,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 1),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  g.statusCode,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  g.relativePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textPrimary,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 16, color: mate.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
