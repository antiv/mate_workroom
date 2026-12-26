import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/models/server_models.dart';
import '../../../core/theme/mate_theme.dart';
import '../chat_state.dart';

/// Matches `/skill` (or partial `/`, `/s`, `/sk`…) before [cursorOffset] and
/// returns the start offset of `/` plus matching skills from [skills].
({int startOffset, List<AgentSkillInfo> matches})? matchSkillAutocomplete(
  String text,
  int cursorOffset,
  List<AgentSkillInfo> skills,
) {
  if (skills.isEmpty) return null;
  final cursor = cursorOffset.clamp(0, text.length);
  final beforeCursor = text.substring(0, cursor);
  final match = RegExp(
    r'(?:^|\s)(/(?:skill(?:\s+([^\s]*))?|s(?:k(?:i(?:l(?:l)?)?)?)?)?)$',
    caseSensitive: false,
  ).firstMatch(beforeCursor);
  if (match == null) return null;

  final token = match.group(1)!;
  final startOffset = beforeCursor.length - token.length;
  final query = (match.group(2) ?? '').trim().toLowerCase();

  final hits = skills
      .where((s) {
        if (query.isEmpty) return true;
        return s.name.toLowerCase().contains(query) ||
            s.description.toLowerCase().contains(query);
      })
      .take(6)
      .toList(growable: false);

  if (hits.isEmpty) return null;
  return (startOffset: startOffset, matches: hits);
}

class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.isMac,
    required this.chat,
    required this.inputController,
    required this.inputFocusNode,
    required this.mentionMatches,
    required this.mentionSelectedIndex,
    this.skillMatches = const [],
    this.skillSelectedIndex = 0,
    required this.onInsertMention,
    this.onInsertSkill,
    required this.onDismissPopups,
    required this.onPasteShortcut,
    required this.onChanged,
    required this.onRemoveAttachment,
    required this.onPickAttachments,
    required this.onCaptureScreenshot,
    required this.onSend,
    required this.onStopStreaming,
  });

  final bool isMac;
  final ChatState chat;
  final TextEditingController inputController;
  final FocusNode inputFocusNode;
  final List<String> mentionMatches;
  final int mentionSelectedIndex;
  final List<AgentSkillInfo> skillMatches;
  final int skillSelectedIndex;
  final ValueChanged<String> onInsertMention;
  final ValueChanged<AgentSkillInfo>? onInsertSkill;
  final VoidCallback onDismissPopups;
  final VoidCallback onPasteShortcut;
  final ValueChanged<String> onChanged;
  final ValueChanged<int> onRemoveAttachment;
  final VoidCallback onPickAttachments;
  final VoidCallback onCaptureScreenshot;
  final VoidCallback onSend;
  final VoidCallback onStopStreaming;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Container(
            decoration: BoxDecoration(
              color: mate.bgSurface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: mate.borderStrong),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (skillMatches.isNotEmpty && onInsertSkill != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: mate.bgSurface2,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: mate.borderStrong),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < skillMatches.length; i++)
                          InkWell(
                            onTap: () => onInsertSkill!(skillMatches[i]),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              color: i == skillSelectedIndex
                                  ? mate.accentSoft
                                  : Colors.transparent,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.auto_stories_outlined,
                                    size: 14,
                                    color: i == skillSelectedIndex
                                        ? mate.accent
                                        : mate.textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '/skill ${skillMatches[i].name}',
                                    style:
                                        theme.textTheme.labelMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: mate.textPrimary,
                                    ),
                                  ),
                                  if (skillMatches[i]
                                      .description
                                      .isNotEmpty) ...[
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        skillMatches[i].description,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            theme.textTheme.labelSmall?.copyWith(
                                          fontSize: 11,
                                          color: mate.textTertiary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (mentionMatches.isNotEmpty) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: mate.bgSurface2,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: mate.borderStrong),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < mentionMatches.length; i++)
                          InkWell(
                            onTap: () => onInsertMention(mentionMatches[i]),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              color: i == mentionSelectedIndex
                                  ? mate.accentSoft
                                  : Colors.transparent,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.description_outlined,
                                    size: 14,
                                    color: i == mentionSelectedIndex
                                        ? mate.accent
                                        : mate.textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    p.basename(mentionMatches[i]),
                                    style:
                                        theme.textTheme.labelMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: mate.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      p.dirname(mentionMatches[i]),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        fontSize: 10.5,
                                        color: mate.textTertiary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (chat.pendingAttachments.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < chat.pendingAttachments.length; i++)
                          Chip(
                            avatar: chat.pendingAttachments[i].isImage
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: Image.memory(
                                      chat.pendingAttachments[i].bytes,
                                      width: 20,
                                      height: 20,
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                : Icon(
                                    Icons.insert_drive_file_outlined,
                                    size: 15,
                                    color: mate.accent,
                                  ),
                            label: Text(
                              chat.pendingAttachments[i].name,
                              style: theme.textTheme.labelSmall,
                            ),
                            onDeleted: () => onRemoveAttachment(i),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter): () {
                      if (skillMatches.isNotEmpty && onInsertSkill != null) {
                        onInsertSkill!(skillMatches[skillSelectedIndex]);
                      } else if (mentionMatches.isNotEmpty) {
                        onInsertMention(mentionMatches[mentionSelectedIndex]);
                      } else {
                        onSend();
                      }
                    },
                    const SingleActivator(LogicalKeyboardKey.tab): () {
                      if (skillMatches.isNotEmpty && onInsertSkill != null) {
                        onInsertSkill!(skillMatches[skillSelectedIndex]);
                      } else if (mentionMatches.isNotEmpty) {
                        onInsertMention(mentionMatches[mentionSelectedIndex]);
                      }
                    },
                    const SingleActivator(LogicalKeyboardKey.escape): () {
                      if (skillMatches.isNotEmpty ||
                          mentionMatches.isNotEmpty) {
                        onDismissPopups();
                      }
                    },
                    SingleActivator(
                      LogicalKeyboardKey.keyV,
                      meta: isMac,
                      control: !isMac,
                    ): onPasteShortcut,
                  },
                  child: TextField(
                    controller: inputController,
                    focusNode: inputFocusNode,
                    enabled: chat.selectedAgent != null &&
                        !chat.isStreaming &&
                        !chat.isLoadingSession,
                    onChanged: onChanged,
                    minLines: 1,
                    maxLines: 6,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: mate.textPrimary,
                      height: 1.45,
                    ),
                    decoration: InputDecoration(
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                      hintText: chat.selectedAgent == null
                          ? 'Select an agent to start chatting...'
                          : (chat.agentSkills.isNotEmpty
                              ? 'Message ${chat.selectedAgent!.name}… (type /skill for skills)'
                              : 'Message ${chat.selectedAgent!.name}...'),
                      hintStyle: TextStyle(color: mate.textTertiary),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Attach file or image',
                      iconSize: 18,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.attach_file_rounded,
                        color: mate.textSecondary,
                      ),
                      onPressed: chat.selectedAgent == null || chat.isStreaming
                          ? null
                          : onPickAttachments,
                    ),
                    if (isMac)
                      IconButton(
                        tooltip: 'Capture screenshot (select area or window)',
                        iconSize: 18,
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.screenshot_monitor_rounded,
                          color: mate.textSecondary,
                        ),
                        onPressed:
                            chat.selectedAgent == null || chat.isStreaming
                                ? null
                                : onCaptureScreenshot,
                      ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Enter to send · Shift+Enter for new line',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textTertiary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: chat.isStreaming
                          ? IconButton.filled(
                              padding: EdgeInsets.zero,
                              tooltip: 'Stop response',
                              style: IconButton.styleFrom(
                                backgroundColor: mate.danger,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: onStopStreaming,
                              icon: const Icon(Icons.stop_rounded, size: 18),
                            )
                          : IconButton.filled(
                              padding: EdgeInsets.zero,
                              tooltip: 'Send message',
                              style: IconButton.styleFrom(
                                backgroundColor: mate.accent,
                                foregroundColor: Colors.white,
                                disabledBackgroundColor: mate.bgSurface2,
                                disabledForegroundColor: mate.textTertiary,
                              ),
                              onPressed:
                                  chat.selectedAgent == null ? null : onSend,
                              icon: const Icon(
                                Icons.arrow_upward_rounded,
                                size: 18,
                              ),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
