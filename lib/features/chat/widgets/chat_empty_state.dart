import 'package:material_ui/material_ui.dart';

import '../../../core/models/chat_models.dart';
import '../../../core/theme/mate_theme.dart';

class ChatEmptyConversationState extends StatelessWidget {
  const ChatEmptyConversationState({
    super.key,
    required this.agent,
    required this.onPromptTap,
  });

  final AgentInfo? agent;
  final ValueChanged<String> onPromptTap;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset(
                  'assets/icons/mate_icon.png',
                  width: 52,
                  height: 52,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                agent?.name ?? 'Welcome to MATE Workroom',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: mate.textPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                (agent?.description.isNotEmpty == true)
                    ? agent!.description
                    : 'Choose an agent on the left and start a conversation.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: mate.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              if (agent != null) ...[
                const SizedBox(height: 24),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final suggestion in const [
                      'What can you help me with?',
                      'Summarize my latest tasks',
                      'What time is it locally?',
                    ])
                      ActionChip(
                        backgroundColor: mate.bgSurface,
                        side: BorderSide(color: mate.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        label: Text(
                          suggestion,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: mate.textPrimary,
                          ),
                        ),
                        onPressed: () => onPromptTap(suggestion),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ChatResizeHandle extends StatefulWidget {
  const ChatResizeHandle({super.key, required this.onDragDelta});

  final ValueChanged<double> onDragDelta;

  @override
  State<ChatResizeHandle> createState() => _ChatResizeHandleState();
}

class _ChatResizeHandleState extends State<ChatResizeHandle> {
  bool _hovered = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final active = _hovered || _dragging;

    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: (details) => widget.onDragDelta(details.delta.dx),
        onHorizontalDragEnd: (_) => setState(() => _dragging = false),
        onHorizontalDragCancel: () => setState(() => _dragging = false),
        child: SizedBox(
          width: 6,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: active ? 2.5 : 1,
              color: active ? mate.accent : Colors.transparent,
            ),
          ),
        ),
      ),
    );
  }
}
