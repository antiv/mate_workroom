import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/mate_theme.dart';

class FileExplorerViewState {
  const FileExplorerViewState({
    this.expandedDirs = const {},
    this.query = '',
    this.initialized = false,
  });

  final Set<String> expandedDirs;
  final String query;
  final bool initialized;

  FileExplorerViewState copyWith({
    Set<String>? expandedDirs,
    String? query,
    bool? initialized,
  }) {
    return FileExplorerViewState(
      expandedDirs: expandedDirs ?? this.expandedDirs,
      query: query ?? this.query,
      initialized: initialized ?? this.initialized,
    );
  }
}

class FileExplorerViewNotifier extends Notifier<FileExplorerViewState> {
  @override
  FileExplorerViewState build() => const FileExplorerViewState();

  void ensureInitialRoot(List<String> allowedFolders) {
    if (state.initialized || allowedFolders.isEmpty) return;
    state = state.copyWith(
      expandedDirs: {...state.expandedDirs, allowedFolders.first},
      initialized: true,
    );
  }

  void toggleDir(String dirPath) {
    final next = Set<String>.from(state.expandedDirs);
    if (next.contains(dirPath)) {
      next.remove(dirPath);
    } else {
      next.add(dirPath);
    }
    state = state.copyWith(expandedDirs: next);
  }

  void setQuery(String q) {
    state = state.copyWith(query: q);
  }
}

final fileExplorerViewProvider =
    NotifierProvider<FileExplorerViewNotifier, FileExplorerViewState>(
  FileExplorerViewNotifier.new,
);

/// Right-side File Explorer panel for user-allowed local folders.
/// Preserves expanded folders & search filter when switching to Preview and back.
class FileExplorerPanel extends ConsumerStatefulWidget {
  const FileExplorerPanel({
    super.key,
    required this.allowedFolders,
    required this.onPreviewFile,
    required this.onInsertPath,
    required this.onClose,
    this.width = 340,
  });

  final List<String> allowedFolders;
  final ValueChanged<String> onPreviewFile;
  final ValueChanged<String> onInsertPath;
  final VoidCallback onClose;
  final double width;

  @override
  ConsumerState<FileExplorerPanel> createState() => _FileExplorerPanelState();
}

class _FileExplorerPanelState extends ConsumerState<FileExplorerPanel> {
  late final TextEditingController _filterController;
  int _reloadSeq = 0;

  @override
  void initState() {
    super.initState();
    final initialState = ref.read(fileExplorerViewProvider);
    _filterController = TextEditingController(text: initialState.query);
    if (!initialState.initialized && widget.allowedFolders.isNotEmpty) {
      Future.microtask(() {
        if (mounted) {
          ref
              .read(fileExplorerViewProvider.notifier)
              .ensureInitialRoot(widget.allowedFolders);
        }
      });
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  List<FileSystemEntity> _listChildren(String dirPath, String query) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];
    try {
      final items = dir.listSync(followLinks: false).where((e) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) return false;
        if (query.isEmpty) return true;
        return name.toLowerCase().contains(query.toLowerCase());
      }).toList();
      items.sort((a, b) {
        final aIsDir = a is Directory;
        final bIsDir = b is Directory;
        if (aIsDir != bIsDir) return aIsDir ? -1 : 1;
        return p
            .basename(a.path)
            .toLowerCase()
            .compareTo(p.basename(b.path).toLowerCase());
      });
      return items.take(150).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final explorerState = ref.watch(fileExplorerViewProvider);
    final explorerNotifier = ref.read(fileExplorerViewProvider.notifier);
    final query = explorerState.query;
    final mate = context.mate;
    final theme = Theme.of(context);

    return SizedBox(
      width: widget.width,
      child: Material(
        color: mate.bgSurface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: mate.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: mate.border)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.folder_open_rounded,
                        size: 18, color: mate.accent),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'File Explorer',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: mate.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh files',
                      iconSize: 17,
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: () => setState(() => _reloadSeq++),
                    ),
                    IconButton(
                      tooltip: 'Close explorer',
                      iconSize: 18,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),

              // Filter bar
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: SizedBox(
                  height: 34,
                  child: TextField(
                    controller: _filterController,
                    onChanged: (v) => explorerNotifier.setQuery(v.trim()),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mate.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Filter files...',
                      isDense: true,
                      filled: true,
                      fillColor: mate.bgSurface2,
                      prefixIcon: Icon(Icons.search_rounded,
                          size: 15, color: mate.textTertiary),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              padding: EdgeInsets.zero,
                              iconSize: 14,
                              icon: Icon(Icons.close_rounded,
                                  color: mate.textTertiary),
                              onPressed: () {
                                _filterController.clear();
                                explorerNotifier.setQuery('');
                              },
                            ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                ),
              ),

              // Tree
              Expanded(
                key: ValueKey(_reloadSeq),
                child: widget.allowedFolders.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Add an allowed folder in Local Tools to browse files here.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: mate.textSecondary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                        children: [
                          for (final root in widget.allowedFolders)
                            ..._buildDirNode(
                              context,
                              root,
                              depth: 0,
                              expandedDirs: explorerState.expandedDirs,
                              query: query,
                              onToggleDir: explorerNotifier.toggleDir,
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildDirNode(
    BuildContext context,
    String dirPath, {
    required int depth,
    required Set<String> expandedDirs,
    required String query,
    required ValueChanged<String> onToggleDir,
  }) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isExpanded = expandedDirs.contains(dirPath);
    final name = p.basename(dirPath);

    final widgets = <Widget>[
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => onToggleDir(dirPath),
        child: Padding(
          padding: EdgeInsets.fromLTRB(8 + depth * 14.0, 6, 6, 6),
          child: Row(
            children: [
              Icon(
                isExpanded
                    ? Icons.keyboard_arrow_down_rounded
                    : Icons.keyboard_arrow_right_rounded,
                size: 16,
                color: mate.textTertiary,
              ),
              const SizedBox(width: 4),
              Icon(
                isExpanded
                    ? Icons.folder_open_outlined
                    : Icons.folder_outlined,
                size: 15,
                color: mate.accent,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  name.isEmpty ? dirPath : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: mate.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ];

    if (isExpanded) {
      final children = _listChildren(dirPath, query);
      for (final entity in children) {
        if (entity is Directory) {
          widgets.addAll(
            _buildDirNode(
              context,
              entity.path,
              depth: depth + 1,
              expandedDirs: expandedDirs,
              query: query,
              onToggleDir: onToggleDir,
            ),
          );
        } else if (entity is File) {
          widgets.add(_buildFileNode(context, entity.path, depth: depth + 1));
        }
      }
    }

    return widgets;
  }

  Widget _buildFileNode(
    BuildContext context,
    String filePath, {
    required int depth,
  }) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final name = p.basename(filePath);
    final ext = p.extension(filePath).toLowerCase();

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => widget.onPreviewFile(filePath),
      child: Padding(
        padding: EdgeInsets.fromLTRB(26 + depth * 14.0, 5, 4, 5),
        child: Row(
          children: [
            Icon(
              _iconForExt(ext),
              size: 14,
              color: mate.textSecondary,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mate.textPrimary,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Mention in chat',
              iconSize: 14,
              constraints: const BoxConstraints.tightFor(width: 24, height: 24),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.add_comment_outlined, color: mate.textTertiary),
              onPressed: () => widget.onInsertPath(filePath),
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconForExt(String ext) {
    return switch (ext) {
      '.pdf' => Icons.picture_as_pdf_outlined,
      '.docx' || '.doc' || '.rtf' => Icons.description_outlined,
      '.xlsx' || '.csv' => Icons.table_chart_outlined,
      '.pptx' => Icons.slideshow_outlined,
      '.png' || '.jpg' || '.jpeg' || '.webp' || '.gif' => Icons.image_outlined,
      '.md' || '.txt' => Icons.article_outlined,
      _ => Icons.code_rounded,
    };
  }
}
