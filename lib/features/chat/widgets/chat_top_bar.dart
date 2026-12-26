import 'package:material_ui/material_ui.dart';

import '../../../core/theme/mate_theme.dart';
import '../../../platform/platform_capabilities.dart';
import '../../local_tools/local_tools_provider.dart';
import '../../terminal/terminal_panel.dart';
import '../../terminal/terminal_provider.dart';
import '../chat_state.dart';
import '../context_inspector_models.dart';
import '../context_inspector_panel.dart';
import '../embedded_browser_panel.dart';
import '../file_diff_utils.dart';

class ChatTopBar extends StatelessWidget {
  const ChatTopBar({
    super.key,
    required this.isCompact,
    required this.isMac,
    required this.sidebarOpen,
    required this.chat,
    required this.localTools,
    required this.terminalState,
    required this.contextSnapshot,
    required this.showingContextInspector,
    required this.showingBrowser,
    required this.showingArtifactsGallery,
    required this.showingChanges,
    required this.showingFileExplorer,
    required this.showingCanvas,
    required this.showingTerminal,
    required this.onOpenSidebar,
    required this.onOpenCommandPalette,
    required this.onToggleContextInspector,
    required this.onToggleBrowser,
    required this.onToggleArtifactsGallery,
    required this.onToggleChanges,
    required this.onToggleFileExplorer,
    required this.onToggleCanvas,
    required this.onToggleTerminal,
    required this.onToggleApprovalMode,
    required this.onOpenLocalToolsDialog,
    required this.onRefreshActiveSession,
    required this.onOpenHelp,
  });

  final bool isCompact;
  final bool isMac;
  final bool sidebarOpen;
  final ChatState chat;
  final LocalToolsState localTools;
  final TerminalState terminalState;
  final SessionContextSnapshot contextSnapshot;
  final bool showingContextInspector;
  final bool showingBrowser;
  final bool showingArtifactsGallery;
  final bool showingChanges;
  final bool showingFileExplorer;
  final bool showingCanvas;
  final bool showingTerminal;
  final VoidCallback onOpenSidebar;
  final VoidCallback onOpenCommandPalette;
  final VoidCallback onToggleContextInspector;
  final VoidCallback onToggleBrowser;
  final VoidCallback onToggleArtifactsGallery;
  final VoidCallback onToggleChanges;
  final VoidCallback onToggleFileExplorer;
  final VoidCallback onToggleCanvas;
  final VoidCallback onToggleTerminal;
  final VoidCallback onToggleApprovalMode;
  final VoidCallback onOpenLocalToolsDialog;
  final VoidCallback onRefreshActiveSession;
  final VoidCallback onOpenHelp;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: mate.bgPage,
        border: Border(
          bottom: BorderSide(color: mate.border),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, barConstraints) {
          final barWidth = barConstraints.maxWidth;
          final isTightBar = barWidth < 600;
          final showTitleText = barWidth >= 430;
          final leftChrome = ((isCompact || !sidebarOpen) ? 46.0 : 0.0) +
              (chat.selectedAgent != null ? 36.0 : 0.0) +
              (showTitleText ? 76.0 : 0.0);
          final maxActionsWidth =
              (barWidth - leftChrome - 8).clamp(80.0, barWidth);

          return Row(
            children: [
              if (isCompact) ...[
                Builder(
                  builder: (ctx) => IconButton(
                    tooltip: 'Open menu',
                    icon: const Icon(Icons.menu, size: 20),
                    onPressed: () => Scaffold.of(ctx).openDrawer(),
                  ),
                ),
                const SizedBox(width: 4),
              ] else if (!sidebarOpen) ...[
                IconButton(
                  tooltip: 'Open sidebar',
                  icon: const Icon(Icons.menu, size: 20),
                  onPressed: onOpenSidebar,
                ),
                const SizedBox(width: 6),
              ],
              if (chat.selectedAgent != null) ...[
                Tooltip(
                  message: chat.selectedAgent!.name,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: mate.accentSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.auto_awesome,
                      size: 14,
                      color: mate.accent,
                    ),
                  ),
                ),
                if (showTitleText) const SizedBox(width: 10),
              ],
              Expanded(
                child: showTitleText
                    ? Row(
                        children: [
                          Flexible(
                            child: Text(
                              chat.selectedAgent?.name ?? 'Select an agent',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: mate.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (chat.selectedSession != null) ...[
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(
                                '/',
                                style: TextStyle(color: mate.textTertiary),
                              ),
                            ),
                            Flexible(
                              child: Text(
                                chat.selectedSession!.title,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mate.textSecondary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(width: 4),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxActionsWidth),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Command Palette (${isMac ? '⌘K' : 'Ctrl+K'})',
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.search_rounded, size: 18),
                        onPressed: onOpenCommandPalette,
                      ),
                      if (!isCompact) ...[
                        ContextRingButton(
                          snapshot: contextSnapshot,
                          isActive: showingContextInspector,
                          onPressed: onToggleContextInspector,
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (EmbeddedBrowserPanel.isSupported)
                        IconButton(
                          tooltip: 'Embedded Browser',
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.language_rounded,
                            size: 18,
                            color: showingBrowser
                                ? mate.accent
                                : mate.textSecondary,
                          ),
                          onPressed: onToggleBrowser,
                        ),
                      if (chat.sessionArtifacts.isNotEmpty)
                        IconButton(
                          tooltip:
                              'Artifacts Gallery (${chat.sessionArtifacts.length})',
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Badge(
                            label: Text('${chat.sessionArtifacts.length}'),
                            child: Icon(
                              Icons.collections_bookmark_outlined,
                              size: 18,
                              color: showingArtifactsGallery
                                  ? mate.accent
                                  : mate.textSecondary,
                            ),
                          ),
                          onPressed: onToggleArtifactsGallery,
                        ),
                      if (!isCompact &&
                          (localTools.allowedFolders.isNotEmpty ||
                              FileDiffStore.instance.count > 0))
                        IconButton(
                          tooltip:
                              'Changes & Git (${FileDiffStore.instance.count})',
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: FileDiffStore.instance.count > 0
                              ? Badge(
                                  label:
                                      Text('${FileDiffStore.instance.count}'),
                                  child: Icon(
                                    Icons.difference_outlined,
                                    size: 18,
                                    color: showingChanges
                                        ? mate.accent
                                        : mate.textSecondary,
                                  ),
                                )
                              : Icon(
                                  Icons.difference_outlined,
                                  size: 18,
                                  color: showingChanges
                                      ? mate.accent
                                      : mate.textSecondary,
                                ),
                          onPressed: onToggleChanges,
                        ),
                      if (PlatformCapabilities.supportsLocalTools &&
                          localTools.allowedFolders.isNotEmpty)
                        IconButton(
                          tooltip: 'File Explorer',
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.folder_open_rounded,
                            size: 18,
                            color: showingFileExplorer
                                ? mate.accent
                                : mate.textSecondary,
                          ),
                          onPressed: onToggleFileExplorer,
                        ),
                      if (!isCompact)
                        IconButton(
                          tooltip:
                              'Canvas & Live Preview (${isMac ? '⌘E' : 'Ctrl+E'})',
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.draw_rounded,
                            size: 18,
                            color: showingCanvas
                                ? mate.accent
                                : mate.textSecondary,
                          ),
                          onPressed: onToggleCanvas,
                        ),
                      if (TerminalPanel.isSupported && !isCompact)
                        IconButton(
                          tooltip: 'Terminal (${isMac ? '⌘J' : 'Ctrl+J'})',
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          padding: EdgeInsets.zero,
                          icon: terminalState.unreadAgentCount > 0 &&
                                  !showingTerminal
                              ? Badge(
                                  label:
                                      Text('${terminalState.unreadAgentCount}'),
                                  child: Icon(
                                    Icons.terminal_rounded,
                                    size: 18,
                                    color: mate.textSecondary,
                                  ),
                                )
                              : Icon(
                                  Icons.terminal_rounded,
                                  size: 18,
                                  color: showingTerminal
                                      ? mate.accent
                                      : mate.textSecondary,
                                ),
                          onPressed: onToggleTerminal,
                        ),
                      if (PlatformCapabilities.supportsLocalTools &&
                          !isCompact) ...[
                        if (localTools.enabled) ...[
                          Tooltip(
                            message: localTools.isTurbo
                                ? 'Turbo mode ON (auto-approve local tools). Click to switch to Ask mode.'
                                : 'Ask mode (confirm each local tool). Click to switch to Turbo mode.',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: onToggleApprovalMode,
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: isTightBar ? 7 : 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: localTools.isTurbo
                                      ? Colors.amber.shade700
                                          .withValues(alpha: 0.16)
                                      : mate.bgSurface2,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: localTools.isTurbo
                                        ? Colors.amber.shade700
                                        : mate.border,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      localTools.isTurbo
                                          ? Icons.bolt_rounded
                                          : Icons.shield_outlined,
                                      size: 13,
                                      color: localTools.isTurbo
                                          ? Colors.amber.shade700
                                          : mate.textSecondary,
                                    ),
                                    if (!isTightBar) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        localTools.isTurbo ? 'Turbo' : 'Ask',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: localTools.isTurbo
                                              ? Colors.amber.shade700
                                              : mate.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Tooltip(
                          message:
                              'Configure allowed folders, local MCP servers, and client_tools',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: onOpenLocalToolsDialog,
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: isTightBar ? 8 : 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: localTools.enabled
                                    ? mate.accentSoft
                                    : mate.bgSurface2,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: localTools.enabled
                                      ? mate.accent
                                      : mate.border,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.build_outlined,
                                    size: 13,
                                    color: localTools.enabled
                                        ? mate.accent
                                        : mate.textSecondary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    isTightBar
                                        ? (localTools.enabled
                                            ? '${localTools.activeTools.length}'
                                            : '')
                                        : (localTools.enabled
                                            ? 'Local tools (${localTools.activeTools.length})'
                                            : 'Local tools'),
                                    style:
                                        theme.textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: localTools.enabled
                                          ? mate.accent
                                          : mate.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      IconButton(
                        tooltip: 'Sync session with server',
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.sync, size: 18),
                        onPressed: chat.selectedSession == null
                            ? null
                            : onRefreshActiveSession,
                      ),
                      IconButton(
                        tooltip: 'Help & Quick Start',
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.help_outline_rounded,
                          size: 18,
                          color: mate.textSecondary,
                        ),
                        onPressed: onOpenHelp,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
