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
        title: '1. Agents, Collapsible Sidebar & Sub-Agent Handoffs',
        body:
            'Pick any workspace agent in the left sidebar (both Agents and Recent Chats sections can be collapsed to maximize space). Use ⌘K (Ctrl+K) to jump to any agent, session, or past message.',
      ),
      (
        icon: Icons.code_rounded,
        title: '2. Coding Agent Tools, @ Mentions & Project Rules',
        body:
            'Switch or add a project folder right from the sidebar. Agents get surgical local tools: local_find_files, local_grep, line-range local_read_file, local_edit_file, and local_run_command (always asks before running). Type @ in chat to autocomplete project files; AGENTS.md / CLAUDE.md instructions are auto-loaded on new sessions.',
      ),
      (
        icon: Icons.difference_outlined,
        title: '3. Git-Style File Diffs, Discard Changes & Changes Panel',
        body:
            'Whenever an agent or your Code Editor modifies a file, MATE Workroom highlights added (+) and removed (-) lines with one-click Keep or Discard (revert to pre-edit state). Open the Changes & Git panel in the top bar to review all session edits and your Git working tree.',
      ),
      (
        icon: Icons.donut_large_rounded,
        title: '4. Live Context Inspector & Compaction Budget',
        body:
            'Click the token ring in the top bar to inspect current context usage, cache hit %, remaining turns/tokens before compaction, turn-by-turn growth chart, and exact Setup & rules breakdown (System, Tool catalog, MCP, Skills, Memories, Client tools, AGENTS.md).',
      ),
      (
        icon: Icons.auto_stories_outlined,
        title: '5. Create, Edit & Delete Agents (AI Helper) + MATE Skills',
        body:
            'Workspace admins can click "+" next to AGENTS (or use Command Palette ⌘K / Ctrl+K → "Create new agent") to draft an agent with the AI Helper, enable Local Tools, pick skills, and live-activate without restarting MATE. Click the tune icon on the selected agent to edit, reload, or delete it, or open Skills to manage SKILL.md and live skill badges.',
      ),
      (
        icon: Icons.terminal_rounded,
        title: '6. Interactive Terminal, Editable Canvas & MCP Studio',
        body:
            'Open the multi-tab PTY Terminal (⌘J / Ctrl+J) or Editable Canvas + Live Preview (⌘E / Ctrl+E) right beside chat. Click "Local tools" to configure allowed folders, Turbo/Ask modes, and local/remote MCP servers.',
      ),
      (
        icon: Icons.verified_user_outlined,
        title: '7. Approvals, Rate Limits & Automated In-App Updates',
        body:
            'Approve sensitive calls inline, in the Approvals Inbox, or from the System Tray. Track your Usage, Cost & Active Rate Limits in Settings. When a new version is released, click "Update & Restart" to download, unpack, and relaunch automatically.',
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
      (key: '${mod}J', desc: 'Toggle built-in multi-tab PTY Terminal'),
      (key: '${mod}E', desc: 'Toggle Editable Canvas & Live Preview'),
      (key: '@', desc: 'Autocomplete & mention project files inside chat composer'),
      (key: '$mod,', desc: 'Open Settings (General, Connected Apps, Usage & Rate Limits)'),
      (key: '${mod}V', desc: 'Paste clipboard image or files directly into composer'),
      (key: '${mod}S', desc: 'Save edits in the right-side Code Editor'),
      (key: '↑ / ↓', desc: 'Cycle previous prompts when the chat composer is empty'),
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
        title: 'Inspect & surgically edit a local repo',
        subtitle: 'Demonstrates local_find_files, local_grep, local_edit_file & Git-style Diff/Discard',
        prompt:
            'Find the main source files in my project folder, search for TODO comments, and suggest a clean surgical edit.',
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
