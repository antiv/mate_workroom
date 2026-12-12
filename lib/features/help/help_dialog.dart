import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/app_info.dart';
import '../../core/theme/mate_theme.dart';

Future<void> showHelpDialog(
  BuildContext context, {
  bool isFirstRun = false,
  ValueChanged<String>? onTryPrompt,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _HelpDialog(
      isFirstRun: isFirstRun,
      onTryPrompt: onTryPrompt,
    ),
  );
}

enum _HelpTab { guide, shortcuts, prompts }

class _HelpDialog extends StatefulWidget {
  const _HelpDialog({
    required this.isFirstRun,
    this.onTryPrompt,
  });

  final bool isFirstRun;
  final ValueChanged<String>? onTryPrompt;

  @override
  State<_HelpDialog> createState() => _HelpDialogState();
}

class _HelpDialogState extends State<_HelpDialog> {
  _HelpTab _tab = _HelpTab.guide;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Dialog(
      backgroundColor: mate.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: mate.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: mate.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      widget.isFirstRun
                          ? Icons.waving_hand_rounded
                          : Icons.help_outline_rounded,
                      size: 18,
                      color: mate.accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isFirstRun
                              ? 'Welcome to MATE Workroom'
                              : 'MATE Workroom Help & Guide',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: mate.textPrimary,
                          ),
                        ),
                        Text(
                          widget.isFirstRun
                              ? 'Quick tour of what you can do with MATE + Desktop v$kAppVersion'
                              : 'Quick start, keyboard shortcuts, and ready-to-try prompts',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Tabs
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
              child: SegmentedButton<_HelpTab>(
                segments: const [
                  ButtonSegment(
                    value: _HelpTab.guide,
                    icon: Icon(Icons.auto_awesome_outlined, size: 15),
                    label: Text('Quick Start'),
                  ),
                  ButtonSegment(
                    value: _HelpTab.shortcuts,
                    icon: Icon(Icons.keyboard_rounded, size: 15),
                    label: Text('Shortcuts'),
                  ),
                  ButtonSegment(
                    value: _HelpTab.prompts,
                    icon: Icon(Icons.play_circle_outline_rounded, size: 15),
                    label: Text('Try Prompts'),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: (set) {
                  if (set.isNotEmpty) setState(() => _tab = set.first);
                },
              ),
            ),
            Divider(height: 1, color: mate.border),

            // Body
            Flexible(
              child: switch (_tab) {
                _HelpTab.guide => _buildGuideTab(context),
                _HelpTab.shortcuts => _buildShortcutsTab(context),
                _HelpTab.prompts => _buildPromptsTab(context),
              },
            ),

            // Footer
            Divider(height: 1, color: mate.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
              child: Row(
                children: [
                  Text(
                    'Open this guide anytime via the ? icon in the top bar.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mate.textTertiary,
                    ),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(widget.isFirstRun ? 'Get Started' : 'Done'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuideTab(BuildContext context) {
    const items = [
      (
        icon: Icons.smart_toy_outlined,
        title: '1. Agents, Sessions & Sub-Agent Handoffs',
        body:
            'Pick any workspace agent in the left sidebar. Multi-agent teams show live handoff badges as sub-agents work. Use ⌘K (Ctrl+K) to jump to any agent, session, or past message.',
      ),
      (
        icon: Icons.folder_open_rounded,
        title: '2. Per-Agent Local Tools, File Explorer & MCP',
        body:
            'Click "Local tools" in the top bar to allow folders, enable the opt-in Code Executor, or connect local/remote MCP servers (or import claude_desktop_config.json). Settings are saved per agent, and every tool call asks for your approval.',
      ),
      (
        icon: Icons.description_outlined,
        title: '3. Document Preview, Code Editor & Live HTML Preview',
        body:
            'Open PDFs, DOCX, XLSX, PPTX, Markdown, images, or code from the File Explorer or by clicking filenames in chat. Edit code with syntax highlighting, run scripts with ▶, or click Preview on HTML/SVG code blocks.',
      ),
      (
        icon: Icons.language_rounded,
        title: '4. Embedded Browser, Drag & Drop & Screenshots',
        body:
            'Click the globe icon or any https:// link in chat to browse inside the split panel and send URLs back to your agent. Paste images with ⌘V, drag files into chat, or capture a screen region with the Screenshot button.',
      ),
      (
        icon: Icons.verified_user_outlined,
        title: '5. Human-in-the-Loop Approvals & System Tray',
        body:
            'Approve or reject sensitive tool calls inline in chat, in the Approvals Inbox (with live expiration countdowns), or directly from the System Tray menu. Press ⌥Space on macOS to summon or hide MATE Workroom anytime.',
      ),
    ];

    final mate = context.mate;
    final theme = Theme.of(context);

    return ListView.separated(
      padding: const EdgeInsets.all(22),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = items[index];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: mate.bgSurface2,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: mate.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: mate.accentSoft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(item.icon, size: 17, color: mate.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: mate.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.body,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textSecondary,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildShortcutsTab(BuildContext context) {
    final isMac = Platform.isMacOS;
    final mod = isMac ? '⌘' : 'Ctrl+';
    final shortcuts = [
      (key: isMac ? '⌥ Space' : 'Tray icon', desc: 'Summon or hide MATE Workroom globally'),
      (key: '${mod}K', desc: 'Open Command Palette (agents, sessions & messages)'),
      (key: '${mod}N', desc: 'Start a new conversation'),
      (key: '${mod}B', desc: 'Toggle left sidebar'),
      (key: '$mod,', desc: 'Open Settings (General, Connected Apps, Usage & Cost)'),
      (key: '${mod}V', desc: 'Paste clipboard image or files directly into composer'),
      (key: '${mod}S', desc: 'Save edits in the right-side Code Editor'),
      (key: 'Enter', desc: 'Send message (Shift+Enter for a new line)'),
    ];

    final mate = context.mate;
    final theme = Theme.of(context);

    return ListView.separated(
      padding: const EdgeInsets.all(22),
      itemCount: shortcuts.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final s = shortcuts[index];
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: mate.bgSurface2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: mate.border),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: mate.bgSurface,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: mate.border),
                ),
                child: Text(
                  s.key,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: 'Menlo',
                    fontWeight: FontWeight.w700,
                    color: mate.accent,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  s.desc,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPromptsTab(BuildContext context) {
    const prompts = [
      (
        title: 'Explore & summarize local files',
        subtitle: 'Demonstrates Local Tools, PDF/Office extraction & clickable Document Preview',
        prompt:
            'List the files in my allowed folder, read the most recent document, and create a concise summary.',
      ),
      (
        title: 'Build a live interactive HTML preview',
        subtitle: 'Demonstrates Live HTML/SVG Code Preview right inside the chat panel',
        prompt:
            'Create a clean, self-contained HTML interactive LLM token & cost calculator I can preview immediately.',
      ),
      (
        title: 'Research with Embedded Browser sources',
        subtitle: 'Demonstrates Sub-Agent Handoff & clickable links in the Embedded Browser',
        prompt:
            'Research the latest updates on the Model Context Protocol (MCP) and include direct official links.',
      ),
      (
        title: 'Write & run a local Python script',
        subtitle: 'Demonstrates Code Editor syntax highlighting, Run ▶ & opt-in Code Executor',
        prompt:
            'Write a short Python script `stats_demo.py` in my allowed folder that computes sample metrics and prints a neat summary table.',
      ),
    ];

    final mate = context.mate;
    final theme = Theme.of(context);

    return ListView.separated(
      padding: const EdgeInsets.all(22),
      itemCount: prompts.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = prompts[index];
        return InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.onTryPrompt == null
              ? null
              : () {
                  Navigator.of(context).pop();
                  widget.onTryPrompt!(item.prompt);
                },
          child: Container(
            padding: const EdgeInsets.all(14),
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
                        item.title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: mate.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.subtitle,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '"${item.prompt}"',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.accent,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onTryPrompt != null) ...[
                  const SizedBox(width: 10),
                  Icon(Icons.arrow_forward_rounded, size: 18, color: mate.accent),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
