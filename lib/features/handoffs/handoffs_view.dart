import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/chat_models.dart';
import '../../core/theme/mate_theme.dart';
import '../servers/server_providers.dart';
import 'handoff_models.dart';
import 'handoffs_provider.dart';

class HandoffsView extends ConsumerStatefulWidget {
  const HandoffsView({super.key});

  @override
  ConsumerState<HandoffsView> createState() => _HandoffsViewState();
}

class _HandoffsViewState extends ConsumerState<HandoffsView> {
  static const int _maxAnswerChars = 4000;
  final _answerController = TextEditingController();
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(handoffsProvider.notifier).refresh());
  }

  @override
  void dispose() {
    _answerController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _sendAnswer(int id) async {
    final text = _answerController.text.trim();
    if (text.isEmpty || text.length > _maxAnswerChars) return;
    final ok = await ref.read(handoffsProvider.notifier).answer(id, text);
    if (ok && mounted) {
      _answerController.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(handoffsProvider);
    final notifier = ref.read(handoffsProvider.notifier);
    final me = ref.watch(authProvider).me;
    final mate = context.mate;
    final theme = Theme.of(context);

    return Column(
      children: [
        // Top header
        Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: mate.bgPage,
            border: Border(bottom: BorderSide(color: mate.border)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.support_agent_rounded,
                size: 19,
                color: Color(0xFF0EA5E9),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Handed over',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                ),
              ),
              if (state.openCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0EA5E9).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${state.openCount} open',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: const Color(0xFF0EA5E9),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Open')),
                  ButtonSegment(value: false, label: Text('All')),
                ],
                selected: {state.openOnly},
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) notifier.setOpenOnly(s.first);
                },
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStatePropertyAll(theme.textTheme.labelSmall),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Refresh handed over conversations',
                icon: const Icon(Icons.refresh_rounded, size: 18),
                onPressed: state.isLoadingList ? null : notifier.refresh,
              ),
            ],
          ),
        ),
        if (state.errorMessage != null)
          Container(
            width: double.infinity,
            color: mate.dangerSoft,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.error_outline, size: 16, color: mate.danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.errorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mate.danger,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 15, color: mate.danger),
                  onPressed: notifier.clearMessages,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 24,
                    height: 24,
                  ),
                ),
              ],
            ),
          ),
        if (state.deliveryWarning != null)
          Container(
            width: double.infinity,
            color: Colors.amber.shade700.withValues(alpha: 0.14),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: Colors.amber.shade700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.deliveryWarning!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mate.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 15),
                  onPressed: notifier.clearMessages,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 24,
                    height: 24,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final listWidth = (constraints.maxWidth * 0.36).clamp(220.0, 310.0);
              return Row(
            children: [
              // Left list pane
              Container(
                width: listWidth,
                decoration: BoxDecoration(
                  color: mate.bgSurface,
                  border: Border(right: BorderSide(color: mate.border)),
                ),
                child: state.isLoadingList && state.handoffs.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : state.handoffs.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.check_circle_outline_rounded,
                                    size: 38,
                                    color: mate.accent2,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    state.openOnly
                                        ? 'No open hand-overs'
                                        : 'No handed-over conversations',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: mate.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Conversations an agent hands to your team appear here.',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: mate.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(10),
                            itemCount: state.handoffs.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 6),
                            itemBuilder: (context, index) {
                              final item = state.handoffs[index];
                              final selected = state.selectedId == item.id;
                              return _HandoffListTile(
                                item: item,
                                selected: selected,
                                onTap: () => notifier.selectHandoff(item.id),
                              );
                            },
                          ),
              ),

              // Right detail pane
              Expanded(
                child: state.selectedId == null
                    ? Center(
                        child: Text(
                          'Select a conversation on the left to inspect or take it.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: mate.textSecondary,
                          ),
                        ),
                      )
                    : state.isLoadingDetail && state.selectedDetail == null
                        ? const Center(child: CircularProgressIndicator())
                        : _buildDetailPane(
                            context,
                            state: state,
                            notifier: notifier,
                            currentUserId: me?.userId,
                          ),
              ),
            ],
          );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDetailPane(
    BuildContext context, {
    required HandoffsState state,
    required HandoffsNotifier notifier,
    required String? currentUserId,
  }) {
    final detail = state.selectedDetail;
    if (detail == null) return const SizedBox.shrink();
    final handoff = detail.handoff;
    final mate = context.mate;
    final theme = Theme.of(context);
    final isMine = handoff.isTaken &&
        (handoff.operatorName == null ||
            currentUserId == null ||
            handoff.operatorName == currentUserId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Conversation metadata bar + action buttons
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: mate.bgSurface,
            border: Border(bottom: BorderSide(color: mate.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${handoff.agentName} · #${handoff.id}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: mate.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _StatusBadge(status: handoff.status),
                        if (handoff.channel.isNotEmpty) ...[
                          const SizedBox(width: 6),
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
                              handoff.channel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: mate.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (handoff.summary?.isNotEmpty == true ||
                        handoff.reason?.isNotEmpty == true) ...[
                      const SizedBox(height: 4),
                      Text(
                        handoff.summary?.isNotEmpty == true
                            ? handoff.summary!
                            : handoff.reason!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    ],
                    if (handoff.operatorName?.isNotEmpty == true) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Operator: ${handoff.operatorName}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: const Color(0xFF0EA5E9),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (handoff.isWaiting)
                FilledButton.icon(
                  onPressed:
                      state.isSubmitting ? null : () => notifier.take(handoff.id),
                  icon: const Icon(Icons.pan_tool_alt_outlined, size: 16),
                  label: const Text('Take'),
                )
              else if (handoff.isTaken)
                OutlinedButton.icon(
                  onPressed: state.isSubmitting
                      ? null
                      : () => notifier.handBack(handoff.id),
                  icon: const Icon(Icons.undo_rounded, size: 16),
                  label: const Text('Hand back to the agent'),
                ),
            ],
          ),
        ),

        // Conversation events
        Expanded(
          child: detail.events == null
              ? Center(
                  child: Text(
                    'Conversation history could not be loaded.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mate.textSecondary,
                    ),
                  ),
                )
              : detail.events!.isEmpty
                  ? Center(
                      child: Text(
                        'No messages yet.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(20),
                      itemCount: detail.events!.length,
                      itemBuilder: (context, index) {
                        final ev = detail.events![index];
                        if (ev.text.trim().isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return _HandoffEventBubble(event: ev);
                      },
                    ),
        ),

        // Operator reply composer (when taken)
        if (handoff.isTaken)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(
              color: mate.bgSurface,
              border: Border(top: BorderSide(color: mate.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _answerController,
                        enabled: !state.isSubmitting && isMine,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: _maxAnswerChars,
                        onSubmitted: (_) => _sendAnswer(handoff.id),
                        decoration: InputDecoration(
                          hintText: isMine
                              ? 'Reply to the person as an operator...'
                              : 'Taken by ${handoff.operatorName ?? 'another operator'}',
                          isDense: true,
                          counterText: '',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: (state.isSubmitting || !isMine)
                          ? null
                          : () => _sendAnswer(handoff.id),
                      icon: state.isSubmitting
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send_rounded, size: 15),
                      label: const Text('Send'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _HandoffListTile extends StatelessWidget {
  const _HandoffListTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final HandoffItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    return Material(
      color: selected ? mate.accentSoft.withValues(alpha: 0.6) : mate.bgSurface2,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? mate.accent : mate.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.agentName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: mate.textPrimary,
                      ),
                    ),
                  ),
                  _StatusBadge(status: item.status),
                ],
              ),
              if (item.summary?.isNotEmpty == true ||
                  item.reason?.isNotEmpty == true) ...[
                const SizedBox(height: 5),
                Text(
                  item.summary?.isNotEmpty == true ? item.summary! : item.reason!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '#${item.id}${item.channel.isNotEmpty ? ' · ${item.channel}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textTertiary,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  if (item.newMessages > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0EA5E9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '+${item.newMessages} new',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final (bg, fg) = switch (status) {
      'waiting' => (
          Colors.amber.shade700.withValues(alpha: 0.16),
          Colors.amber.shade700,
        ),
      'taken' => (
          const Color(0xFF0EA5E9).withValues(alpha: 0.16),
          const Color(0xFF0EA5E9),
        ),
      'closed' => (mate.accentSoft, mate.accent),
      _ => (mate.bgSurface2, mate.textSecondary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        status.toUpperCase(),
        style: theme.textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: 10,
        ),
      ),
    );
  }
}

class _HandoffEventBubble extends StatelessWidget {
  const _HandoffEventBubble({required this.event});

  final ChatEvent event;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isOperator = event.isOperatorEvent;
    final isUser = !isOperator && (event.role == 'user' || event.author == 'user');
    const opColor = Color(0xFF0EA5E9);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Align(
        alignment: isUser ? Alignment.centerLeft : Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: isOperator
                ? opColor.withValues(alpha: 0.12)
                : isUser
                    ? mate.bgSurface
                    : mate.bgSurface2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isOperator
                  ? opColor.withValues(alpha: 0.45)
                  : mate.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isOperator
                    ? (event.operatorName ?? 'Operator')
                    : isUser
                        ? 'Person'
                        : (event.author ?? 'Agent'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: isOperator
                      ? opColor
                      : isUser
                          ? mate.accent
                          : mate.textTertiary,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(
                event.text,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mate.textPrimary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
