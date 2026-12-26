import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/models/chat_models.dart';
import '../../../core/theme/mate_theme.dart';
import '../../../platform/platform_capabilities.dart';
import '../../servers/server_providers.dart';
import '../chat_state.dart';

class ChatSidebar extends StatefulWidget {
  const ChatSidebar({
    super.key,
    required this.width,
    required this.auth,
    required this.chat,
    required this.showingInbox,
    required this.showingAutomations,
    required this.showingSkills,
    this.showingHandoffs = false,
    this.showingMemories = false,
    this.showingKnowledge = false,
    this.canOperateHandoffs = false,
    this.pendingHandoffsCount = 0,
    this.showMemoriesNav = false,
    this.showKnowledgeNav = false,
    required this.pendingApprovalsCount,
    required this.activeAutomationsCount,
    required this.allowedFolders,
    required this.onPickProjectFolder,
    required this.onSelectPrimaryFolder,
    required this.unreadSessionIds,
    required this.onCollapse,
    required this.onOpenInbox,
    this.onOpenHandoffs,
    required this.onOpenAutomations,
    required this.onOpenSkills,
    this.onOpenMemories,
    this.onOpenKnowledge,
    required this.onOpenSettings,
    required this.onRefresh,
    this.onCreateAgent,
    this.onEditAgent,
    required this.onSelectAgent,
    required this.onNewChat,
    required this.onOpenSession,
    required this.onDeleteSession,
    this.onLoadMoreSessions,
  });

  final double width;
  final AuthState auth;
  final ChatState chat;
  final bool showingInbox;
  final bool showingAutomations;
  final bool showingSkills;
  final bool showingHandoffs;
  final bool showingMemories;
  final bool showingKnowledge;
  final bool canOperateHandoffs;
  final int pendingHandoffsCount;
  final bool showMemoriesNav;
  final bool showKnowledgeNav;
  final int pendingApprovalsCount;
  final int activeAutomationsCount;
  final List<String> allowedFolders;
  final VoidCallback onPickProjectFolder;
  final ValueChanged<String> onSelectPrimaryFolder;
  final Set<String> unreadSessionIds;
  final VoidCallback onCollapse;
  final VoidCallback onOpenInbox;
  final VoidCallback? onOpenHandoffs;
  final VoidCallback onOpenAutomations;
  final VoidCallback onOpenSkills;
  final VoidCallback? onOpenMemories;
  final VoidCallback? onOpenKnowledge;
  final VoidCallback onOpenSettings;
  final VoidCallback onRefresh;
  final VoidCallback? onCreateAgent;
  final ValueChanged<AgentInfo>? onEditAgent;
  final ValueChanged<AgentInfo> onSelectAgent;
  final VoidCallback onNewChat;
  final ValueChanged<String> onOpenSession;
  final ValueChanged<String> onDeleteSession;
  final VoidCallback? onLoadMoreSessions;

  @override
  State<ChatSidebar> createState() => _ChatSidebarState();
}

class _ChatSidebarState extends State<ChatSidebar> {
  static const double _agentItemExtent = 54;

  final _searchController = TextEditingController();
  final _agentsScrollController = ScrollController();
  final _sessionsScrollController = ScrollController();
  String _query = '';
  String? _lastScrolledAgent;
  bool _agentsExpanded = true;
  bool _sessionsExpanded = true;

  @override
  void initState() {
    super.initState();
    _sessionsScrollController.addListener(_onSessionsScroll);
    _scheduleScrollToSelectedAgent();
  }

  void _onSessionsScroll() {
    if (widget.onLoadMoreSessions == null) return;
    if (!widget.chat.hasMoreSessions || widget.chat.isLoadingMoreSessions) {
      return;
    }
    if (!_sessionsScrollController.hasClients) return;
    final pos = _sessionsScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 120) {
      widget.onLoadMoreSessions!();
    }
  }

  @override
  void didUpdateWidget(covariant ChatSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selectedName = widget.chat.selectedAgent?.name;
    if (selectedName != null &&
        (selectedName != _lastScrolledAgent ||
            widget.chat.agents.length != oldWidget.chat.agents.length)) {
      _scheduleScrollToSelectedAgent();
    }
  }

  void _scheduleScrollToSelectedAgent() {
    final selectedName = widget.chat.selectedAgent?.name;
    if (selectedName == null || _query.trim().isNotEmpty) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_agentsScrollController.hasClients) return;
      final index =
          widget.chat.agents.indexWhere((a) => a.name == selectedName);
      if (index < 0) return;

      final position = _agentsScrollController.position;
      final target = (index * _agentItemExtent) -
          (position.viewportDimension / 2) +
          (_agentItemExtent / 2);
      final clamped = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _agentsScrollController.jumpTo(clamped);
      _lastScrolledAgent = selectedName;
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _agentsScrollController.dispose();
    _sessionsScrollController.removeListener(_onSessionsScroll);
    _sessionsScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    final chat = widget.chat;
    final mate = context.mate;
    final theme = Theme.of(context);

    final trimmedQuery = _query.trim().toLowerCase();
    final visibleAgents = trimmedQuery.isEmpty
        ? chat.agents
        : chat.agents.where((a) {
            return a.name.toLowerCase().contains(trimmedQuery) ||
                a.description.toLowerCase().contains(trimmedQuery);
          }).toList(growable: false);

    return SizedBox(
      width: widget.width,
      child: Material(
        color: mate.bgSurface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: mate.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Brand header
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.asset(
                        'assets/icons/mate_icon.png',
                        width: 26,
                        height: 26,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'MATE',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                          color: mate.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh, size: 17),
                      onPressed: widget.onRefresh,
                    ),
                    IconButton(
                      tooltip: 'Collapse sidebar',
                      icon: const Icon(Icons.view_sidebar_outlined, size: 18),
                      onPressed: widget.onCollapse,
                    ),
                  ],
                ),
              ),

              // New chat button + Workspace nav items
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton.icon(
                      onPressed:
                          chat.selectedAgent == null ? null : widget.onNewChat,
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        backgroundColor: mate.bgSurface2,
                        side: BorderSide(color: mate.border),
                      ),
                      icon:
                          Icon(Icons.add_rounded, size: 18, color: mate.accent),
                      label: Text(
                        'New chat',
                        style: TextStyle(
                          color: mate.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    _SidebarItem(
                      icon: Icons.inbox_outlined,
                      label: 'Approvals Inbox',
                      selected: widget.showingInbox,
                      onTap: widget.onOpenInbox,
                      trailing: widget.pendingApprovalsCount > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: mate.accent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${widget.pendingApprovalsCount}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            )
                          : null,
                    ),
                    if (widget.canOperateHandoffs &&
                        widget.onOpenHandoffs != null)
                      _SidebarItem(
                        icon: Icons.support_agent_rounded,
                        label: 'Handed over',
                        selected: widget.showingHandoffs,
                        onTap: widget.onOpenHandoffs!,
                        trailing: widget.pendingHandoffsCount > 0
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0EA5E9),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${widget.pendingHandoffsCount}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            : null,
                      ),
                    _SidebarItem(
                      icon: Icons.schedule_rounded,
                      label: 'Automations',
                      selected: widget.showingAutomations,
                      onTap: widget.onOpenAutomations,
                      trailing: widget.activeAutomationsCount > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: mate.bgSurface2,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: mate.border),
                              ),
                              child: Text(
                                '${widget.activeAutomationsCount}',
                                style: TextStyle(
                                  color: mate.textSecondary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : null,
                    ),
                    _SidebarItem(
                      icon: Icons.auto_stories_outlined,
                      label: 'Skills',
                      selected: widget.showingSkills,
                      onTap: widget.onOpenSkills,
                    ),
                    if (widget.showMemoriesNav &&
                        widget.onOpenMemories != null)
                      _SidebarItem(
                        icon: Icons.psychology_outlined,
                        label: 'Memories',
                        selected: widget.showingMemories,
                        onTap: widget.onOpenMemories!,
                      ),
                    if (widget.showKnowledgeNav &&
                        widget.onOpenKnowledge != null)
                      _SidebarItem(
                        icon: Icons.library_books_outlined,
                        label: 'Local Knowledge',
                        selected: widget.showingKnowledge,
                        onTap: widget.onOpenKnowledge!,
                      ),
                    if (PlatformCapabilities.supportsLocalTools)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: mate.bgSurface2,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: mate.border),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.folder_special_outlined,
                                size: 14,
                                color: widget.allowedFolders.isNotEmpty
                                    ? mate.accent
                                    : mate.textTertiary,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: widget.allowedFolders.length > 1
                                    ? PopupMenuButton<String>(
                                        tooltip: 'Switch active project folder',
                                        padding: EdgeInsets.zero,
                                        onSelected:
                                            widget.onSelectPrimaryFolder,
                                        itemBuilder: (ctx) => [
                                          for (final f in widget.allowedFolders)
                                            PopupMenuItem(
                                              value: f,
                                              child: Text(
                                                p.basename(f),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                        ],
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                p.basename(
                                                  widget.allowedFolders.first,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme.labelSmall
                                                    ?.copyWith(
                                                  color: mate.textPrimary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            Icon(
                                              Icons.unfold_more_rounded,
                                              size: 14,
                                              color: mate.textTertiary,
                                            ),
                                          ],
                                        ),
                                      )
                                    : InkWell(
                                        onTap: widget.onPickProjectFolder,
                                        child: Text(
                                          widget.allowedFolders.isNotEmpty
                                              ? p.basename(
                                                  widget.allowedFolders.first,
                                                )
                                              : 'Open project folder…',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            color: widget
                                                    .allowedFolders.isNotEmpty
                                                ? mate.textPrimary
                                                : mate.textTertiary,
                                            fontWeight: widget
                                                    .allowedFolders.isNotEmpty
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                              ),
                              IconButton(
                                tooltip: 'Add / switch project folder',
                                constraints: const BoxConstraints.tightFor(
                                  width: 22,
                                  height: 22,
                                ),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  Icons.add_rounded,
                                  size: 14,
                                  color: mate.textSecondary,
                                ),
                                onPressed: widget.onPickProjectFolder,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Agents section
              InkWell(
                onTap: () => setState(() => _agentsExpanded = !_agentsExpanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  child: Row(
                    children: [
                      Icon(
                        _agentsExpanded
                            ? Icons.expand_more_rounded
                            : Icons.chevron_right_rounded,
                        size: 16,
                        color: mate.textTertiary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'AGENTS',
                        style: theme.textTheme.labelSmall?.copyWith(
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w700,
                          color: mate.textTertiary,
                        ),
                      ),
                      if (!_agentsExpanded && chat.selectedAgent != null) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            chat.selectedAgent!.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ] else
                        const Spacer(),
                      if (chat.agents.isNotEmpty)
                        Text(
                          trimmedQuery.isEmpty
                              ? '${chat.agents.length}'
                              : '${visibleAgents.length}/${chat.agents.length}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textTertiary,
                          ),
                        ),
                      if (widget.onCreateAgent != null) ...[
                        const SizedBox(width: 4),
                        Tooltip(
                          message: 'Create new agent (with AI helper)',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: widget.onCreateAgent,
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(
                                Icons.add_rounded,
                                size: 16,
                                color: mate.accent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_agentsExpanded) ...[
                if (chat.agents.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Filter agents...',
                          hintStyle: theme.textTheme.bodySmall?.copyWith(
                            color: mate.textTertiary,
                          ),
                          filled: true,
                          fillColor: mate.bgSurface2,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 15,
                            color: mate.textTertiary,
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear filter',
                                  padding: EdgeInsets.zero,
                                  iconSize: 14,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    color: mate.textTertiary,
                                  ),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _query = '');
                                  },
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9),
                            borderSide: BorderSide(color: mate.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9),
                            borderSide: BorderSide(color: mate.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9),
                            borderSide: BorderSide(color: mate.accent),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (chat.isLoadingPalette)
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (chat.agents.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      'No runnable agents available.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textSecondary,
                      ),
                    ),
                  )
                else if (visibleAgents.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      'No agents match "$_query".',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textTertiary,
                      ),
                    ),
                  )
                else
                  Flexible(
                    flex: _sessionsExpanded ? 4 : 1,
                    fit: _sessionsExpanded ? FlexFit.loose : FlexFit.tight,
                    child: ListView.builder(
                      controller: _agentsScrollController,
                      itemExtent: _agentItemExtent,
                      shrinkWrap: _sessionsExpanded,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: visibleAgents.length,
                      itemBuilder: (context, index) {
                        final agent = visibleAgents[index];
                        final selected = chat.selectedAgent?.name == agent.name;
                        return _SidebarItem(
                          icon: Icons.auto_awesome,
                          label: agent.name,
                          subtitle: agent.description,
                          selected: selected,
                          onTap: () => widget.onSelectAgent(agent),
                          trailing: (selected && widget.onEditAgent != null)
                              ? IconButton(
                                  tooltip: 'Edit agent',
                                  iconSize: 15,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 26,
                                    height: 26,
                                  ),
                                  padding: EdgeInsets.zero,
                                  icon: Icon(
                                    Icons.tune_rounded,
                                    color: mate.textTertiary,
                                  ),
                                  onPressed: () => widget.onEditAgent!(agent),
                                )
                              : null,
                        );
                      },
                    ),
                  ),
              ],

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Divider(height: 1, color: mate.border),
              ),

              // Sessions section
              InkWell(
                onTap: () =>
                    setState(() => _sessionsExpanded = !_sessionsExpanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  child: Row(
                    children: [
                      Icon(
                        _sessionsExpanded
                            ? Icons.expand_more_rounded
                            : Icons.chevron_right_rounded,
                        size: 16,
                        color: mate.textTertiary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'RECENT CHATS',
                        style: theme.textTheme.labelSmall?.copyWith(
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w700,
                          color: mate.textTertiary,
                        ),
                      ),
                      const Spacer(),
                      if (chat.sessions.isNotEmpty)
                        Text(
                          chat.sessionsTotal > chat.sessions.length
                              ? '${chat.sessions.length}/${chat.sessionsTotal}'
                              : '${chat.sessions.length}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textTertiary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_sessionsExpanded)
                Expanded(
                  flex: _agentsExpanded ? 5 : 1,
                  child: chat.isLoadingSessions
                      ? const Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : chat.sessions.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Text(
                                'No sessions yet.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mate.textTertiary,
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: _sessionsScrollController,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              itemCount: chat.sessions.length +
                                  (chat.hasMoreSessions ||
                                          chat.isLoadingMoreSessions
                                      ? 1
                                      : 0),
                              itemBuilder: (context, index) {
                                if (index >= chat.sessions.length) {
                                  if (chat.isLoadingMoreSessions) {
                                    return const Padding(
                                      padding: EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                      child: Center(
                                        child: SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: TextButton(
                                      onPressed: widget.onLoadMoreSessions,
                                      child: Text(
                                        'Load more',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(color: mate.accent),
                                      ),
                                    ),
                                  );
                                }
                                final session = chat.sessions[index];
                                final isLoadingThis =
                                    chat.loadingSessionId == session.id;
                                final selected = isLoadingThis ||
                                    (chat.loadingSessionId == null &&
                                        chat.selectedSession?.id == session.id);
                                final isUnread = widget.unreadSessionIds
                                    .contains(session.id);
                                return _SidebarItem(
                                  icon: Icons.chat_bubble_outline_rounded,
                                  label: session.title,
                                  selected: selected,
                                  onTap: () => widget.onOpenSession(session.id),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isLoadingThis)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(right: 6),
                                          child: SizedBox(
                                            width: 13,
                                            height: 13,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.8,
                                              color: mate.accent,
                                            ),
                                          ),
                                        )
                                      else if (isUnread)
                                        Container(
                                          width: 7,
                                          height: 7,
                                          margin:
                                              const EdgeInsets.only(right: 6),
                                          decoration: BoxDecoration(
                                            color: mate.accent,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: 'Delete session',
                                        iconSize: 15,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                          width: 26,
                                          height: 26,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: Icon(
                                          Icons.delete_outline,
                                          color: mate.textTertiary,
                                        ),
                                        onPressed: () =>
                                            widget.onDeleteSession(session.id),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                )
              else if (!_agentsExpanded ||
                  chat.isLoadingPalette ||
                  chat.agents.isEmpty ||
                  visibleAgents.isEmpty)
                const Spacer(),

              // Footer: User + Settings button
              Divider(height: 1, color: mate.border),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: mate.accentSoft,
                      child: Text(
                        (auth.me?.userId.isNotEmpty == true
                                ? auth.me!.userId[0]
                                : 'U')
                            .toUpperCase(),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: mate.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.me?.userId ?? 'Signed in',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: mate.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            auth.activeServer?.name ??
                                (auth.me?.workspaceRole ?? ''),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textTertiary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Settings',
                      iconSize: 18,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: widget.onOpenSettings,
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
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: selected
            ? mate.accentSoft.withValues(alpha: 0.55)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? mate.accent : mate.textSecondary,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color:
                              selected ? mate.textPrimary : mate.textSecondary,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textTertiary,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
