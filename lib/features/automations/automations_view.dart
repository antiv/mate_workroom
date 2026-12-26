import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/mate_theme.dart';
import '../chat/chat_providers.dart';
import 'automation_models.dart';
import 'automations_provider.dart';

class AutomationsView extends ConsumerStatefulWidget {
  const AutomationsView({
    super.key,
    required this.onOpenSession,
  });

  final Future<void> Function(String agentName, String sessionId) onOpenSession;

  @override
  ConsumerState<AutomationsView> createState() => _AutomationsViewState();
}

class _AutomationsViewState extends ConsumerState<AutomationsView> {
  bool _showCreate = false;
  final _nameController = TextEditingController();
  final _promptController = TextEditingController();
  final _intervalController = TextEditingController(text: '240');
  final _hourController = TextEditingController(text: '08');
  final _minuteController = TextEditingController(text: '30');

  String? _selectedAgent;
  AutomationScheduleType _scheduleType = AutomationScheduleType.interval;
  bool _notifyOnComplete = true;

  @override
  void dispose() {
    _nameController.dispose();
    _promptController.dispose();
    _intervalController.dispose();
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  void _applyTemplate({
    required String name,
    required String prompt,
    required AutomationScheduleType type,
    int intervalMinutes = 240,
    int hour = 8,
    int minute = 30,
  }) {
    setState(() {
      _showCreate = true;
      _nameController.text = name;
      _promptController.text = prompt;
      _scheduleType = type;
      _intervalController.text = '$intervalMinutes';
      _hourController.text = hour.toString().padLeft(2, '0');
      _minuteController.text = minute.toString().padLeft(2, '0');
    });
  }

  Future<void> _save() async {
    final chat = ref.read(chatProvider);
    final agent = _selectedAgent ??
        chat.selectedAgent?.name ??
        chat.agents.firstOrNull?.name;
    if (agent == null || _promptController.text.trim().isEmpty) return;

    final interval =
        (int.tryParse(_intervalController.text.trim()) ?? 240).clamp(1, 10080);
    final hour = (int.tryParse(_hourController.text.trim()) ?? 8).clamp(0, 23);
    final minute =
        (int.tryParse(_minuteController.text.trim()) ?? 30).clamp(0, 59);

    await ref.read(automationsProvider.notifier).addAutomation(
          name: _nameController.text.trim(),
          agentName: agent,
          prompt: _promptController.text.trim(),
          scheduleType: _scheduleType,
          intervalMinutes: interval,
          dailyHour: hour,
          dailyMinute: minute,
          notifyOnComplete: _notifyOnComplete,
        );

    _nameController.clear();
    _promptController.clear();
    setState(() => _showCreate = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(automationsProvider);
    final notifier = ref.read(automationsProvider.notifier);
    final chat = ref.watch(chatProvider);
    final mate = context.mate;
    final theme = Theme.of(context);

    final effectiveAgent = _selectedAgent ??
        chat.selectedAgent?.name ??
        chat.agents.firstOrNull?.name;

    return Column(
      children: [
        // Header
        Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: mate.bgPage,
            border: Border(bottom: BorderSide(color: mate.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.schedule_rounded, size: 18, color: mate.accent),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Local Automations',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                ),
              ),
              if (state.enabledCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: mate.accentSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${state.enabledCount} active',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mate.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              FilledButton.icon(
                onPressed: () => setState(() => _showCreate = !_showCreate),
                icon: Icon(
                  _showCreate ? Icons.close_rounded : Icons.add_rounded,
                  size: 16,
                ),
                label: Text(_showCreate ? 'Cancel' : 'New automation'),
              ),
            ],
          ),
        ),

        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Quick templates row
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          avatar: Icon(
                            Icons.storage_rounded,
                            size: 15,
                            color: mate.accent,
                          ),
                          label: const Text('Template: Morning Disk Check'),
                          onPressed: () => _applyTemplate(
                            name: 'Morning Disk Usage Check',
                            prompt:
                                'Check disk usage on my machine using local code execution (df -h on macOS/Linux or Get-PSDrive on Windows) and report if any drive is above 80%.',
                            type: AutomationScheduleType.daily,
                            hour: 8,
                            minute: 30,
                          ),
                        ),
                        ActionChip(
                          avatar: Icon(
                            Icons.travel_explore_rounded,
                            size: 15,
                            color: mate.accent,
                          ),
                          label: const Text('Template: Web Monitor (4h)'),
                          onPressed: () => _applyTemplate(
                            name: 'Web Listings Monitor',
                            prompt:
                                'Search the web for new listings matching my criteria, summarize any new results, and include direct links.',
                            type: AutomationScheduleType.interval,
                            intervalMinutes: 240,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    if (_showCreate) ...[
                      Container(
                        padding: const EdgeInsets.all(18),
                        margin: const EdgeInsets.only(bottom: 18),
                        decoration: BoxDecoration(
                          color: mate.bgSurface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: mate.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Create Scheduled Automation',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: mate.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _nameController,
                              decoration: const InputDecoration(
                                labelText: 'Task name',
                                hintText: 'e.g. Morning disk usage check',
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            if (chat.agents.isNotEmpty)
                              DropdownButtonFormField<String>(
                                initialValue: effectiveAgent,
                                isDense: true,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Agent',
                                ),
                                items: [
                                  for (final a in chat.agents)
                                    DropdownMenuItem(
                                      value: a.name,
                                      child: Text(
                                        a.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: (val) =>
                                    setState(() => _selectedAgent = val),
                              ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _promptController,
                              minLines: 2,
                              maxLines: 4,
                              decoration: const InputDecoration(
                                labelText: 'Prompt to run',
                                hintText:
                                    'Describe what the agent should check or execute...',
                              ),
                            ),
                            const SizedBox(height: 12),
                            SegmentedButton<AutomationScheduleType>(
                              segments: const [
                                ButtonSegment(
                                  value: AutomationScheduleType.interval,
                                  icon: Icon(Icons.repeat_rounded, size: 15),
                                  label: Text('Every N minutes'),
                                ),
                                ButtonSegment(
                                  value: AutomationScheduleType.daily,
                                  icon: Icon(Icons.today_rounded, size: 15),
                                  label: Text('Daily at time'),
                                ),
                              ],
                              selected: {_scheduleType},
                              onSelectionChanged: (set) {
                                if (set.isNotEmpty) {
                                  setState(() => _scheduleType = set.first);
                                }
                              },
                            ),
                            const SizedBox(height: 10),
                            if (_scheduleType ==
                                AutomationScheduleType.interval)
                              TextField(
                                controller: _intervalController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Interval (minutes)',
                                  hintText: '240 = every 4 hours',
                                  isDense: true,
                                ),
                              )
                            else
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _hourController,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Hour (0-23)',
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextField(
                                      controller: _minuteController,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Minute (0-59)',
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            const SizedBox(height: 8),
                            Material(
                              type: MaterialType.transparency,
                              child: SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text('Show desktop notification'),
                                value: _notifyOnComplete,
                                onChanged: (v) =>
                                    setState(() => _notifyOnComplete = v),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton(
                                onPressed: _save,
                                child: const Text('Save automation'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (state.items.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(32),
                        decoration: BoxDecoration(
                          color: mate.bgSurface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: mate.border),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.schedule_rounded,
                              size: 40,
                              color: mate.textTertiary,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'No local automations yet',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: mate.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Schedule recurring agent tasks that run while MATE Workroom is open or minimized in the System Tray. Tip: enable Turbo mode for hands-free local tool execution.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: mate.textSecondary,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      )
                    else
                      for (final item in state.items)
                        _AutomationCard(
                          item: item,
                          isRunning: state.runningIds.contains(item.id),
                          onToggle: (v) => notifier.toggleEnabled(item.id, v),
                          onRunNow: () => notifier.runNow(item.id),
                          onOpenLastChat: item.lastSessionId == null
                              ? null
                              : () => widget.onOpenSession(
                                    item.agentName,
                                    item.lastSessionId!,
                                  ),
                          onDelete: () => notifier.removeAutomation(item.id),
                        ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AutomationCard extends StatelessWidget {
  const _AutomationCard({
    required this.item,
    required this.isRunning,
    required this.onToggle,
    required this.onRunNow,
    required this.onOpenLastChat,
    required this.onDelete,
  });

  final ScheduledAutomation item;
  final bool isRunning;
  final ValueChanged<bool> onToggle;
  final VoidCallback onRunNow;
  final VoidCallback? onOpenLastChat;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: mate.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${item.agentName} · ${item.scheduleLabel}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: item.enabled,
                onChanged: onToggle,
              ),
              const SizedBox(width: 4),
              FilledButton.tonalIcon(
                onPressed: isRunning ? null : onRunNow,
                icon: isRunning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 16),
                label: Text(isRunning ? 'Running…' : 'Run now'),
              ),
              IconButton(
                tooltip: 'Delete automation',
                iconSize: 18,
                icon: Icon(Icons.delete_outline, color: mate.textTertiary),
                onPressed: onDelete,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            item.prompt,
            style: theme.textTheme.bodySmall?.copyWith(
              color: mate.textSecondary,
            ),
          ),
          if (item.lastError != null) ...[
            const SizedBox(height: 8),
            Text(
              'Last run failed: ${item.lastError}',
              style: theme.textTheme.labelSmall?.copyWith(color: mate.danger),
            ),
          ] else if (item.isWaitingForApproval) ...[
            const SizedBox(height: 8),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onOpenLastChat,
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade700.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.amber.shade700.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      size: 16,
                      color: Colors.amber.shade700,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Waiting for approval · ${item.waitingApprovalTool}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (onOpenLastChat != null) ...[
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: onOpenLastChat,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('Review in chat'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ] else if (item.lastSummary != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: mate.bgSurface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: mate.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item.lastSummary!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textPrimary,
                      ),
                    ),
                  ),
                  if (onOpenLastChat != null) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: onOpenLastChat,
                      child: const Text('Open chat'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
