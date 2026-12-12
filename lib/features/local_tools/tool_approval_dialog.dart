import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/mate_theme.dart';
import 'code_executor_service.dart';
import 'local_tools_models.dart';
import 'local_tools_provider.dart';

Future<LocalToolApprovalDecision> showLocalToolApprovalDialog(
  BuildContext context,
  PendingLocalToolPrompt prompt,
) async {
  final result = await showDialog<LocalToolApprovalDecision>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _LocalToolApprovalDialog(prompt: prompt),
  );
  return result ?? LocalToolApprovalDecision.reject;
}

class _LocalToolApprovalDialog extends StatelessWidget {
  const _LocalToolApprovalDialog({required this.prompt});

  final PendingLocalToolPrompt prompt;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final formattedArgs =
        const JsonEncoder.withIndent('  ').convert(prompt.args);

    return Dialog(
      backgroundColor: mate.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: mate.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: mate.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.security_rounded,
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
                          'Allow local tool execution?',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: mate.textPrimary,
                          ),
                        ),
                        Text(
                          '${prompt.toolName} · ${prompt.sourceLabel}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                constraints: const BoxConstraints(maxHeight: 200),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: mate.bgSurface2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: mate.border),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    formattedArgs,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'Menlo',
                      fontSize: 12,
                      color: mate.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context)
                        .pop(LocalToolApprovalDecision.reject),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: mate.danger,
                      side: BorderSide(
                        color: mate.danger.withValues(alpha: 0.5),
                      ),
                    ),
                    child: const Text('Reject'),
                  ),
                  if (prompt.toolName != CodeExecutorService.runCodeToolName)
                    OutlinedButton(
                      onPressed: () => Navigator.of(context)
                          .pop(LocalToolApprovalDecision.alwaysForSession),
                      child: const Text('Always for session'),
                    ),
                  FilledButton(
                    onPressed: () => Navigator.of(context)
                        .pop(LocalToolApprovalDecision.approveOnce),
                    child: const Text('Approve once'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
