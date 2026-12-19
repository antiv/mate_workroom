import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/chat_models.dart';
import '../../core/theme/mate_theme.dart';
import '../servers/server_providers.dart';
import 'chat_providers.dart';

Future<void> showCommandPaletteDialog(
  BuildContext context, {
  required VoidCallback onNewChat,
  VoidCallback? onCreateAgent,
  required VoidCallback onOpenInbox,
  required VoidCallback onOpenSettings,
  VoidCallback? onToggleTerminal,
  VoidCallback? onToggleCanvas,
  required ValueChanged<AgentInfo> onSelectAgent,
  required ValueChanged<String> onOpenSession,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _CommandPaletteDialog(
      onNewChat: onNewChat,
      onCreateAgent: onCreateAgent,
      onOpenInbox: onOpenInbox,
      onOpenSettings: onOpenSettings,
      onToggleTerminal: onToggleTerminal,
      onToggleCanvas: onToggleCanvas,
      onSelectAgent: onSelectAgent,
      onOpenSession: onOpenSession,
    ),
  );
}

class _CommandPaletteDialog extends ConsumerStatefulWidget {
  const _CommandPaletteDialog({
    required this.onNewChat,
    this.onCreateAgent,
    required this.onOpenInbox,
    required this.onOpenSettings,
    this.onToggleTerminal,
    this.onToggleCanvas,
    required this.onSelectAgent,
    required this.onOpenSession,
  });

  final VoidCallback onNewChat;
  final VoidCallback? onCreateAgent;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenSettings;
  final VoidCallback? onToggleTerminal;
  final VoidCallback? onToggleCanvas;
  final ValueChanged<AgentInfo> onSelectAgent;
  final ValueChanged<String> onOpenSession;

  @override
  ConsumerState<_CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<_CommandPaletteDialog> {
  final _controller = TextEditingController();
  String _query = '';
  Timer? _debounce;
  bool _isSearchingServer = false;
  List<Map<String, dynamic>> _serverSessionMatches = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    setState(() => _query = value.trim());
    _debounce?.cancel();
    if (_query.length < 2) {
      setState(() {
        _serverSessionMatches = const [];
        _isSearchingServer = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 280), _searchServerSessions);
  }

  Future<void> _searchServerSessions() async {
    final client = ref.read(authProvider).apiClient;
    final agent = ref.read(chatProvider).selectedAgent;
    if (client == null || agent == null || _query.length < 2) return;

    setState(() => _isSearchingServer = true);
    try {
      final results = await client.searchSessions(
        agent: agent.name,
        query: _query,
      );
      if (!mounted) return;
      setState(() {
        _serverSessionMatches = results;
        _isSearchingServer = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSearchingServer = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatProvider);
    final mate = context.mate;
    final theme = Theme.of(context);
    final q = _query.toLowerCase();

    final matchingAgents = chat.agents
        .where((a) =>
            q.isEmpty ||
            a.name.toLowerCase().contains(q) ||
            a.description.toLowerCase().contains(q))
        .take(6)
        .toList();

    final matchingSessions = chat.sessions
        .where((s) => q.isEmpty || s.title.toLowerCase().contains(q))
        .take(6)
        .toList();

    return Dialog(
      backgroundColor: mate.bgSurface,
      alignment: const Alignment(0, -0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: mate.borderStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Search input
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 19, color: mate.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      autofocus: true,
                      onChanged: _onQueryChanged,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: mate.textPrimary,
                      ),
                      decoration: InputDecoration(
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText:
                            'Search agents, sessions, or messages... (Esc to close)',
                        hintStyle: TextStyle(color: mate.textTertiary),
                        isDense: true,
                      ),
                    ),
                  ),
                  if (_isSearchingServer)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: mate.border),

            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(10),
                children: [
                  if (q.isEmpty ||
                      (widget.onCreateAgent != null &&
                          'create new agent ai helper'.contains(q))) ...[
                    _PaletteSection('ACTIONS'),
                    if (q.isEmpty)
                      _PaletteRow(
                        icon: Icons.add_rounded,
                        label: 'New chat',
                        shortcut: '⌘N',
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onNewChat();
                        },
                      ),
                    if (widget.onCreateAgent != null)
                      _PaletteRow(
                        icon: Icons.auto_awesome_rounded,
                        label: 'Create new agent (AI Helper)',
                        subtitle:
                            'Draft & live-activate a workspace agent',
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onCreateAgent!();
                        },
                      ),
                    if (q.isEmpty) ...[
                      _PaletteRow(
                        icon: Icons.inbox_outlined,
                        label: 'Open Approvals Inbox',
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onOpenInbox();
                        },
                      ),
                      if (widget.onToggleTerminal != null)
                        _PaletteRow(
                          icon: Icons.terminal_rounded,
                          label: 'Toggle Terminal',
                          shortcut: '⌘J',
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onToggleTerminal!();
                          },
                        ),
                      if (widget.onToggleCanvas != null)
                        _PaletteRow(
                          icon: Icons.draw_rounded,
                          label: 'Toggle Canvas & Live Preview',
                          shortcut: '⌘E',
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onToggleCanvas!();
                          },
                        ),
                      _PaletteRow(
                        icon: Icons.settings_outlined,
                        label: 'Open Settings',
                        shortcut: '⌘,',
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onOpenSettings();
                        },
                      ),
                    ],
                  ],
                  if (matchingAgents.isNotEmpty) ...[
                    const _PaletteSection('AGENTS'),
                    for (final agent in matchingAgents)
                      _PaletteRow(
                        icon: Icons.auto_awesome,
                        label: agent.name,
                        subtitle: agent.description,
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onSelectAgent(agent);
                        },
                      ),
                  ],
                  if (matchingSessions.isNotEmpty) ...[
                    const _PaletteSection('RECENT SESSIONS'),
                    for (final s in matchingSessions)
                      _PaletteRow(
                        icon: Icons.chat_bubble_outline_rounded,
                        label: s.title,
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onOpenSession(s.id);
                        },
                      ),
                  ],
                  if (_serverSessionMatches.isNotEmpty) ...[
                    const _PaletteSection('MESSAGE MATCHES'),
                    for (final match in _serverSessionMatches.take(8))
                      _PaletteRow(
                        icon: Icons.manage_search_rounded,
                        label: (match['title'] as String?)?.isNotEmpty == true
                            ? match['title'] as String
                            : 'Session ${(match['id'] as String? ?? '').substring(0, (match['id'] as String? ?? '').length.clamp(0, 8))}',
                        subtitle: match['snippet'] as String?,
                        onTap: () {
                          final id = match['id'] as String?;
                          Navigator.of(context).pop();
                          if (id != null && id.isNotEmpty) {
                            widget.onOpenSession(id);
                          }
                        },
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
}

class _PaletteSection extends StatelessWidget {
  const _PaletteSection(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w700,
              color: mate.textTertiary,
            ),
      ),
    );
  }
}

class _PaletteRow extends StatelessWidget {
  const _PaletteRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.shortcut,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final String? shortcut;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 16, color: mate.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: mate.textPrimary,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            if (shortcut != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: mate.bgSurface2,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: mate.border),
                ),
                child: Text(
                  shortcut!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.textTertiary,
                    fontSize: 11,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
