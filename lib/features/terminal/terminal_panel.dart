import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:xterm/xterm.dart';

import '../../core/theme/mate_theme.dart';
import 'terminal_provider.dart';

/// Interactive multi-tab PTY terminal panel displayed on the right side of the
/// workroom. Supports zsh/bash on macOS & Linux, and PowerShell/CMD on Windows.
class TerminalPanel extends ConsumerStatefulWidget {
  const TerminalPanel({
    super.key,
    required this.onSendToChat,
    required this.onClose,
    this.allowedFolders = const [],
    this.width = 480,
  });

  final ValueChanged<String> onSendToChat;
  final VoidCallback onClose;
  final List<String> allowedFolders;
  final double width;

  static bool get isSupported => TerminalNotifier.isSupported;

  @override
  ConsumerState<TerminalPanel> createState() => _TerminalPanelState();
}

class _TerminalPanelState extends ConsumerState<TerminalPanel> {
  final FocusNode _terminalFocusNode = FocusNode();
  late final TerminalNotifier _terminalNotifier;

  @override
  void initState() {
    super.initState();
    _terminalNotifier = ref.read(terminalProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _terminalNotifier.setPanelOpen(true);
      _terminalNotifier.ensureStarted(allowedFolders: widget.allowedFolders);
      _terminalFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    Future.microtask(() {
      try {
        _terminalNotifier.setPanelOpen(false);
      } catch (_) {}
    });
    _terminalFocusNode.dispose();
    super.dispose();
  }

  Future<void> _copySelection() async {
    final notifier = ref.read(terminalProvider.notifier);
    final selection = notifier.controller.selection;
    if (selection == null) return;
    final text = notifier.terminal.buffer.getText(selection);
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    notifier.controller.clearSelection();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    ref.read(terminalProvider.notifier).terminal.paste(text);
  }

  void _sendOutputToChat() {
    final text = ref.read(terminalProvider.notifier).extractTextForChat();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Terminal output is empty.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    widget.onSendToChat('```\n$text\n```');
  }

  Future<void> _showContextMenu(Offset globalPosition) async {
    final notifier = ref.read(terminalProvider.notifier);
    final hasSelection = notifier.controller.selection != null;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'copy',
          enabled: hasSelection,
          child: const Text('Copy'),
        ),
        const PopupMenuItem(
          value: 'paste',
          child: Text('Paste'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'send',
          child: Text(
            hasSelection ? 'Send selection to chat' : 'Send output to chat',
          ),
        ),
        const PopupMenuItem(
          value: 'clear',
          child: Text('Clear terminal'),
        ),
      ],
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'copy':
        await _copySelection();
      case 'paste':
        await _pasteFromClipboard();
      case 'send':
        _sendOutputToChat();
      case 'clear':
        notifier.clear();
    }
  }

  TerminalTheme _buildTerminalTheme(MateColors mate, bool isDark) {
    if (isDark) {
      return TerminalTheme(
        cursor: mate.accent,
        selection: mate.accent.withValues(alpha: 0.35),
        foreground: const Color(0xFFE6EDF3),
        background: const Color(0xFF0D1117),
        black: const Color(0xFF484F58),
        red: const Color(0xFFFF7B72),
        green: const Color(0xFF3FB950),
        yellow: const Color(0xFFD29922),
        blue: const Color(0xFF58A6FF),
        magenta: const Color(0xFFBC8CFF),
        cyan: const Color(0xFF39C5CF),
        white: const Color(0xFFB1BAC4),
        brightBlack: const Color(0xFF6E7681),
        brightRed: const Color(0xFFFFA198),
        brightGreen: const Color(0xFF56D364),
        brightYellow: const Color(0xFFE3B341),
        brightBlue: const Color(0xFF79C0FF),
        brightMagenta: const Color(0xFFD2A8FF),
        brightCyan: const Color(0xFF56D4DD),
        brightWhite: const Color(0xFFF0F6FC),
        searchHitBackground: const Color(0xFFE3B341),
        searchHitBackgroundCurrent: mate.accent,
        searchHitForeground: const Color(0xFF0D1117),
      );
    }

    return TerminalTheme(
      cursor: mate.accent,
      selection: mate.accent.withValues(alpha: 0.25),
      foreground: const Color(0xFF1F2328),
      background: const Color(0xFFF8FAFC),
      black: const Color(0xFF24292F),
      red: const Color(0xFFCF222E),
      green: const Color(0xFF116329),
      yellow: const Color(0xFF9A6700),
      blue: const Color(0xFF0969DA),
      magenta: const Color(0xFF8250DF),
      cyan: const Color(0xFF1B7C83),
      white: const Color(0xFF6E7781),
      brightBlack: const Color(0xFF57606A),
      brightRed: const Color(0xFFA40E26),
      brightGreen: const Color(0xFF1A7F37),
      brightYellow: const Color(0xFFBF8700),
      brightBlue: const Color(0xFF218BFF),
      brightMagenta: const Color(0xFFA475F9),
      brightCyan: const Color(0xFF3192AA),
      brightWhite: const Color(0xFF8C959F),
      searchHitBackground: const Color(0xFFFFF8C5),
      searchHitBackgroundCurrent: mate.accent,
      searchHitForeground: const Color(0xFF1F2328),
    );
  }

  List<String> _folderChoices(String? currentDir) {
    final seen = <String>{};
    final result = <String>[];
    for (final f in widget.allowedFolders) {
      if (f.trim().isNotEmpty && seen.add(f)) result.add(f);
    }
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home != null && home.isNotEmpty && seen.add(home)) {
      result.add(home);
    }
    if (currentDir != null && currentDir.isNotEmpty && seen.add(currentDir)) {
      result.add(currentDir);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final termState = ref.watch(terminalProvider);
    final notifier = ref.read(terminalProvider.notifier);
    final activeTab = termState.activeTab;

    final cwdLabel = activeTab.workingDirectory != null
        ? p.basename(activeTab.workingDirectory!)
        : '';
    final folderChoices = _folderChoices(activeTab.workingDirectory);

    final fontFamily = Platform.isMacOS
        ? 'Menlo'
        : Platform.isWindows
            ? 'Consolas'
            : 'monospace';

    return Container(
      width: widget.width,
      decoration: BoxDecoration(
        color: mate.bgSurface,
        border: Border(left: BorderSide(color: mate.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header bar
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: mate.bgSurface,
              border: Border(bottom: BorderSide(color: mate.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.terminal_rounded, size: 17, color: mate.accent),
                const SizedBox(width: 6),
                Text(
                  'Terminal',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: mate.textPrimary,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: activeTab.isRunning
                        ? mate.accent2
                        : (activeTab.error != null
                            ? mate.danger
                            : mate.textTertiary),
                  ),
                ),
                const SizedBox(width: 8),
                // Shell picker
                if (termState.availableShells.length > 1)
                  Container(
                    height: 24,
                    padding: const EdgeInsets.only(left: 7, right: 3),
                    decoration: BoxDecoration(
                      color: mate.bgSurface2,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: mate.border),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: termState.selectedShell.id,
                        isDense: true,
                        iconSize: 16,
                        dropdownColor: mate.bgSurface2,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                        items: [
                          for (final sh in termState.availableShells)
                            DropdownMenuItem(
                              value: sh.id,
                              child: Text(sh.label),
                            ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            notifier.switchShell(val);
                            _terminalFocusNode.requestFocus();
                          }
                        },
                      ),
                    ),
                  )
                else
                  Text(
                    termState.selectedShell.label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mate.textSecondary,
                    ),
                  ),
                const Spacer(),
                IconButton(
                  tooltip: 'Send selection or recent output to chat',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 15,
                    color: mate.textSecondary,
                  ),
                  onPressed: _sendOutputToChat,
                ),
                IconButton(
                  tooltip: 'Clear terminal',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.delete_sweep_outlined,
                    size: 16,
                    color: mate.textSecondary,
                  ),
                  onPressed: () {
                    notifier.clear();
                    _terminalFocusNode.requestFocus();
                  },
                ),
                IconButton(
                  tooltip: 'Restart shell',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 16,
                    color: mate.textSecondary,
                  ),
                  onPressed: () {
                    notifier.restart(
                      workingDirectory: widget.allowedFolders.isNotEmpty
                          ? widget.allowedFolders.first
                          : null,
                    );
                    _terminalFocusNode.requestFocus();
                  },
                ),
                IconButton(
                  tooltip: 'Close Terminal',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: mate.textSecondary,
                  ),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),

          // Tabs + working directory strip
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: mate.bgSurface2,
              border: Border(bottom: BorderSide(color: mate.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final tab in termState.tabs)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Center(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                notifier.selectTab(tab.id);
                                _terminalFocusNode.requestFocus();
                              },
                              child: Container(
                                height: 24,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                decoration: BoxDecoration(
                                  color: tab.id == activeTab.id
                                      ? mate.bgSurface
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                  border: tab.id == activeTab.id
                                      ? Border.all(color: mate.borderStrong)
                                      : null,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: tab.isRunning
                                            ? mate.accent2
                                            : mate.textTertiary,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      tab.title,
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        color: tab.id == activeTab.id
                                            ? mate.textPrimary
                                            : mate.textSecondary,
                                        fontWeight: tab.id == activeTab.id
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                    if (termState.tabs.length > 1) ...[
                                      const SizedBox(width: 4),
                                      InkWell(
                                        borderRadius: BorderRadius.circular(4),
                                        onTap: () => notifier.closeTab(tab.id),
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 12,
                                          color: mate.textTertiary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (termState.tabs.length < TerminalNotifier.maxTabs)
                        Center(
                          child: IconButton(
                            tooltip: 'New terminal tab',
                            constraints: const BoxConstraints.tightFor(
                              width: 24,
                              height: 24,
                            ),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.add_rounded,
                              size: 15,
                              color: mate.textSecondary,
                            ),
                            onPressed: () {
                              notifier.addTab(
                                allowedFolders: widget.allowedFolders,
                              );
                              _terminalFocusNode.requestFocus();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                if (cwdLabel.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 150),
                    child: folderChoices.length > 1
                        ? PopupMenuButton<String>(
                            tooltip:
                                'Switch working folder (${activeTab.workingDirectory})',
                            padding: EdgeInsets.zero,
                            onSelected: (dir) {
                              notifier.changeDirectory(dir);
                              _terminalFocusNode.requestFocus();
                            },
                            itemBuilder: (_) => [
                              for (final dir in folderChoices)
                                PopupMenuItem(
                                  value: dir,
                                  child: Row(
                                    children: [
                                      Icon(
                                        dir == activeTab.workingDirectory
                                            ? Icons.check_rounded
                                            : Icons.folder_outlined,
                                        size: 15,
                                        color: dir == activeTab.workingDirectory
                                            ? mate.accent
                                            : mate.textSecondary,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          dir,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.folder_outlined,
                                  size: 13,
                                  color: mate.textTertiary,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    cwdLabel,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: mate.textSecondary,
                                      fontFamily: fontFamily,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.arrow_drop_down_rounded,
                                  size: 15,
                                  color: mate.textTertiary,
                                ),
                              ],
                            ),
                          )
                        : Tooltip(
                            message: activeTab.workingDirectory ?? '',
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.folder_outlined,
                                  size: 13,
                                  color: mate.textTertiary,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    cwdLabel,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: mate.textSecondary,
                                      fontFamily: fontFamily,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ],
              ],
            ),
          ),

          // Terminal viewport
          Expanded(
            child: TerminalView(
              notifier.terminalForTab(activeTab.id),
              key: ValueKey(activeTab.id),
              controller: notifier.controllerForTab(activeTab.id),
              focusNode: _terminalFocusNode,
              autofocus: true,
              padding: const EdgeInsets.all(10),
              theme: _buildTerminalTheme(mate, isDark),
              textStyle: TerminalStyle(
                fontFamily: fontFamily,
                fontSize: 12.5,
                height: 1.25,
              ),
              onSecondaryTapDown: (details, _) {
                _showContextMenu(details.globalPosition);
              },
            ),
          ),

          // Exited / error status bar
          if (!activeTab.isRunning && activeTab.hasStarted)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: mate.bgSurface2,
                border: Border(top: BorderSide(color: mate.border)),
              ),
              child: Row(
                children: [
                  Icon(
                    activeTab.error != null
                        ? Icons.error_outline_rounded
                        : Icons.info_outline_rounded,
                    size: 15,
                    color: activeTab.error != null
                        ? mate.danger
                        : mate.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      activeTab.error ??
                          'Shell exited (code ${activeTab.lastExitCode ?? 0})',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () {
                      notifier.restart();
                      _terminalFocusNode.requestFocus();
                    },
                    icon: const Icon(Icons.play_arrow_rounded, size: 15),
                    label: const Text('Restart'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
