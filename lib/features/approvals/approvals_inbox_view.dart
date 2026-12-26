import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/approval_models.dart';
import '../../core/theme/mate_theme.dart';
import 'approvals_providers.dart';

/// Formats an ISO-8601 `expires_at` timestamp into a human-readable countdown.
/// Returns `null` if [expiresAtIso] is null/unparseable.
({String label, bool isExpired, bool isUrgent})? formatApprovalCountdown(
  String? expiresAtIso, {
  DateTime? now,
}) {
  if (expiresAtIso == null || expiresAtIso.trim().isEmpty) return null;
  final parsed = DateTime.tryParse(expiresAtIso);
  if (parsed == null) return null;
  final refNow = (now ?? DateTime.now()).toUtc();
  final diff = parsed.toUtc().difference(refNow);
  if (diff.isNegative || diff.inSeconds <= 0) {
    return (label: 'Expired', isExpired: true, isUrgent: true);
  }
  final hours = diff.inHours;
  final mins = diff.inMinutes.remainder(60);
  final secs = diff.inSeconds.remainder(60);
  final label = hours > 0
      ? 'Expires in ${hours}h ${mins}m'
      : mins > 0
          ? 'Expires in ${mins}m ${secs.toString().padLeft(2, '0')}s'
          : 'Expires in ${secs}s';
  return (label: label, isExpired: false, isUrgent: diff.inMinutes < 2);
}

class ApprovalsInboxView extends ConsumerWidget {
  const ApprovalsInboxView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(approvalsProvider);
    final notifier = ref.read(approvalsProvider.notifier);
    final mate = context.mate;
    final theme = Theme.of(context);

    return Column(
      children: [
        Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: mate.bgPage,
            border: Border(bottom: BorderSide(color: mate.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.inbox_outlined, size: 18, color: mate.accent),
              const SizedBox(width: 10),
              Text(
                'Approvals Inbox',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: mate.textPrimary,
                ),
              ),
              if (state.pendingCount > 0) ...[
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
                    '${state.pendingCount} pending',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mate.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              IconButton(
                tooltip: 'Refresh inbox',
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: state.isLoading ? null : notifier.refresh,
              ),
            ],
          ),
        ),
        if (state.errorMessage != null)
          Container(
            width: double.infinity,
            color: mate.dangerSoft,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Text(
              state.errorMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: mate.danger,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        Expanded(
          child: state.isLoading && state.requests.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : state.requests.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_circle_outline_rounded,
                            size: 44,
                            color: mate.accent2,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No pending approvals',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: mate.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Requests waiting on your decision will appear here.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: mate.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(24),
                      itemCount: state.requests.length,
                      itemBuilder: (context, index) {
                        final req = state.requests[index];
                        final isDeciding = state.decidingIds.contains(req.id);
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 720),
                            child: _InboxApprovalCard(
                              request: req,
                              isDeciding: isDeciding,
                              canDecide: state.canDecide,
                              onApprove: (note) => notifier.decide(
                                id: req.id,
                                decision: 'approve',
                                note: note,
                              ),
                              onReject: (note) => notifier.decide(
                                id: req.id,
                                decision: 'reject',
                                note: note,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class _InboxApprovalCard extends StatefulWidget {
  const _InboxApprovalCard({
    required this.request,
    required this.isDeciding,
    required this.canDecide,
    required this.onApprove,
    required this.onReject,
  });

  final ApprovalRequestItem request;
  final bool isDeciding;
  final bool canDecide;
  final ValueChanged<String?> onApprove;
  final ValueChanged<String?> onReject;

  @override
  State<_InboxApprovalCard> createState() => _InboxApprovalCardState();
}

class _InboxApprovalCardState extends State<_InboxApprovalCard> {
  final _noteController = TextEditingController();
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    if (widget.request.expiresAt != null) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final req = widget.request;
    final formattedArgs =
        const JsonEncoder.withIndent('  ').convert(req.toolArgs);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: mate.bgSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: mate.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: mate.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  req.agentName,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  req.toolName,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '#${req.id}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.textTertiary,
                ),
              ),
              if (formatApprovalCountdown(req.expiresAt) case final cd?) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: cd.isExpired
                        ? mate.dangerSoft
                        : cd.isUrgent
                            ? Colors.amber.shade700.withValues(alpha: 0.16)
                            : mate.bgSurface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: cd.isExpired
                          ? mate.danger.withValues(alpha: 0.5)
                          : cd.isUrgent
                              ? Colors.amber.shade700.withValues(alpha: 0.5)
                              : mate.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        size: 12,
                        color: cd.isExpired
                            ? mate.danger
                            : cd.isUrgent
                                ? Colors.amber.shade700
                                : mate.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        cd.label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: cd.isExpired
                              ? mate.danger
                              : cd.isUrgent
                                  ? Colors.amber.shade700
                                  : mate.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          if (req.reason != null && req.reason!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: mate.accentSoft.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: mate.accent.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  Icon(Icons.gavel_rounded, size: 14, color: mate.accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Rule: ${req.reason!}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: mate.bgSurface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: mate.border),
            ),
            child: SelectableText(
              formattedArgs,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'Menlo',
                color: mate.textPrimary,
                fontSize: 12,
              ),
            ),
          ),
          if (widget.canDecide) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _noteController,
              enabled: !widget.isDeciding,
              style: theme.textTheme.bodySmall,
              decoration: const InputDecoration(
                hintText: 'Optional note...',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: widget.isDeciding
                      ? null
                      : () => widget.onReject(_noteController.text),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: mate.danger,
                    side: BorderSide(color: mate.danger.withValues(alpha: 0.5)),
                  ),
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('Reject'),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: widget.isDeciding
                      ? null
                      : () => widget.onApprove(_noteController.text),
                  style: FilledButton.styleFrom(
                    backgroundColor: mate.accent2,
                  ),
                  icon: widget.isDeciding
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_rounded, size: 16),
                  label: const Text('Approve'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
