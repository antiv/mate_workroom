import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/models/approval_models.dart';
import '../../../core/theme/mate_theme.dart';
import '../chat_state.dart';
import '../code_block_builder.dart';

class ChatMessageRow extends StatelessWidget {
  const ChatMessageRow({
    super.key,
    required this.message,
    required this.rootAgentName,
    required this.allowedFolders,
    required this.onArtifactTap,
    required this.onLocalFileTap,
    required this.onOpenWebUrl,
    required this.onPreviewHtml,
    this.onOpenCanvas,
    this.onRunInTerminal,
    required this.onFeedback,
    required this.onDecideInlineApproval,
  });

  final ChatMessageItem message;
  final String? rootAgentName;
  final List<String> allowedFolders;
  final ValueChanged<ArtifactRef> onArtifactTap;
  final ValueChanged<String> onLocalFileTap;
  final ValueChanged<String> onOpenWebUrl;
  final void Function(String language, String code) onPreviewHtml;
  final void Function(String language, String code)? onOpenCanvas;
  final void Function(String language, String code)? onRunInTerminal;
  final void Function(String messageId, String rating) onFeedback;
  final void Function(String callId, bool confirmed) onDecideInlineApproval;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    if (message.inlineApproval != null) {
      return _buildInlineApprovalCard(context, mate, theme);
    }

    if (message.isToolEvent) {
      return _buildToolEventPill(context, mate, theme);
    }

    if (message.role == 'user') {
      return _buildUserBubble(context, mate, theme);
    }

    if (message.isOperator) {
      return _buildOperatorMessage(context, mate, theme);
    }

    return _buildAssistantMessage(context, mate, theme);
  }

  Widget _buildInlineApprovalCard(
    BuildContext context,
    MateColors mate,
    ThemeData theme,
  ) {
    final approval = message.inlineApproval!;
    final formattedArgs =
        const JsonEncoder.withIndent('  ').convert(approval.toolArgs);
    final isPending = approval.status == 'pending';
    final reasonLabel = _formatApprovalReason(approval);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: mate.bgSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isPending ? mate.accent : mate.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 17,
                  color: isPending ? mate.accent : mate.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Confirmation required: ${approval.toolName}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: mate.textPrimary,
                    ),
                  ),
                ),
                if (!isPending)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: approval.status == 'approved'
                          ? mate.accentSoft
                          : mate.dangerSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      approval.status.toUpperCase(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: approval.status == 'approved'
                            ? mate.accent
                            : mate.danger,
                      ),
                    ),
                  ),
              ],
            ),
            if (reasonLabel != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: approval.askUndecided
                      ? Colors.amber.shade700.withValues(alpha: 0.14)
                      : mate.accentSoft.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: approval.askUndecided
                        ? Colors.amber.shade700.withValues(alpha: 0.45)
                        : mate.accent.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      approval.askUndecided
                          ? Icons.warning_amber_rounded
                          : Icons.gavel_rounded,
                      size: 14,
                      color: approval.askUndecided
                          ? Colors.amber.shade700
                          : mate.accent,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        reasonLabel,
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
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: mate.bgSurface2,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: mate.border),
              ),
              child: SelectableText(
                formattedArgs,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'Menlo',
                  fontSize: 12,
                  color: mate.textPrimary,
                ),
              ),
            ),
            if (isPending) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        onDecideInlineApproval(approval.callId, false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: mate.danger,
                      side: BorderSide(
                        color: mate.danger.withValues(alpha: 0.5),
                      ),
                    ),
                    icon: const Icon(Icons.close_rounded, size: 15),
                    label: const Text('Reject'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: () =>
                        onDecideInlineApproval(approval.callId, true),
                    style: FilledButton.styleFrom(
                      backgroundColor: mate.accent2,
                    ),
                    icon: const Icon(Icons.check_rounded, size: 15),
                    label: const Text('Approve'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String? _formatApprovalReason(InlineApprovalData approval) {
    if (approval.askReason != null && approval.askReason!.isNotEmpty) {
      return 'Rule: ${approval.askReason!}';
    }
    if (approval.askUndecided) {
      return approval.askHint?.isNotEmpty == true
          ? approval.askHint!
          : 'Approval rule could not evaluate all arguments — asking to be safe.';
    }
    if (approval.askBy == 'rule') {
      return approval.askHint?.isNotEmpty == true
          ? approval.askHint!
          : 'Matched an approval rule for this tool.';
    }
    if (approval.askBy == 'tool') {
      return 'This tool requires confirmation on every call.';
    }
    if (approval.askHint != null && approval.askHint!.isNotEmpty) {
      return approval.askHint!;
    }
    return null;
  }

  Widget _buildToolEventPill(
    BuildContext context,
    MateColors mate,
    ThemeData theme,
  ) {
    final filePath = message.localFilePath;
    final lower = message.text.toLowerCase();
    final isError =
        lower.contains('blocked/error') || lower.contains('error →');
    final isEdit = lower.startsWith('edited ') ||
        lower.startsWith('modified ') ||
        lower.startsWith('created ');
    final isSearch =
        lower.startsWith('searched ') || lower.startsWith('found ');
    final isShell = lower.startsWith('ran ');
    final isSkill = lower.startsWith('used skill:') ||
        lower.startsWith('loaded agent skill') ||
        lower.startsWith('read skill resource') ||
        lower.startsWith('ran skill script');
    final IconData toolIcon;
    final Color iconColor;
    if (isError) {
      toolIcon = Icons.error_outline_rounded;
      iconColor = mate.danger;
    } else if (isSkill) {
      toolIcon = Icons.auto_stories_outlined;
      iconColor = const Color(0xFF2DD4BF);
    } else if (isEdit) {
      toolIcon = Icons.difference_outlined;
      iconColor = mate.accent2;
    } else if (isSearch) {
      toolIcon = Icons.manage_search_rounded;
      iconColor = mate.accent;
    } else if (isShell) {
      toolIcon = Icons.terminal_rounded;
      iconColor = lower.contains('(exit 0)') ? mate.accent2 : mate.danger;
    } else if (filePath != null) {
      toolIcon = Icons.description_outlined;
      iconColor = mate.accent;
    } else {
      toolIcon = Icons.build_outlined;
      iconColor = mate.accent;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Material(
          color: mate.bgSurface2,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: filePath != null ? () => onLocalFileTap(filePath) : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isError
                      ? mate.danger.withValues(alpha: 0.45)
                      : filePath != null
                          ? iconColor.withValues(alpha: 0.45)
                          : mate.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(toolIcon, size: 14, color: iconColor),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      message.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isError
                            ? mate.danger
                            : (filePath != null || isSearch || isShell)
                                ? mate.textPrimary
                                : mate.textSecondary,
                        fontFamily: (filePath != null || isEdit || isSearch)
                            ? null
                            : 'Menlo',
                        fontWeight: (filePath != null || isEdit || isShell)
                            ? FontWeight.w600
                            : FontWeight.normal,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  if (filePath != null) ...[
                    const SizedBox(width: 8),
                    Icon(
                      isEdit
                          ? Icons.difference_outlined
                          : Icons.visibility_outlined,
                      size: 14,
                      color: iconColor,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserBubble(
    BuildContext context,
    MateColors mate,
    ThemeData theme,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(
            color: mate.bgSurface2,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: mate.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (message.attachments.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final att in message.attachments)
                      att.isImage
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.memory(
                                att.bytes,
                                width: 140,
                                height: 100,
                                fit: BoxFit.cover,
                              ),
                            )
                          : Chip(
                              avatar: Icon(
                                Icons.insert_drive_file_outlined,
                                size: 14,
                                color: mate.accent,
                              ),
                              label: Text(
                                att.name,
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                  ],
                ),
                if (message.text.isNotEmpty) const SizedBox(height: 8),
              ],
              if (message.text.isNotEmpty)
                SelectableText(
                  message.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: mate.textPrimary,
                    height: 1.45,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Operator message: visually distinct from agent answers with operator badge.
  Widget _buildOperatorMessage(
    BuildContext context,
    MateColors mate,
    ThemeData theme,
  ) {
    final opLabel = (message.operatorName?.isNotEmpty == true)
        ? message.operatorName!
        : 'Team operator';
    const opColor = Color(0xFF0EA5E9);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            margin: const EdgeInsets.only(top: 2),
            decoration: BoxDecoration(
              color: opColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: opColor.withValues(alpha: 0.45)),
            ),
            child: const Icon(
              Icons.support_agent_rounded,
              size: 15,
              color: opColor,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: opColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: opColor.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: opColor.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          opLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: opColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Human operator',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textTertiary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    message.text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: mate.textPrimary,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssistantMessage(
    BuildContext context,
    MateColors mate,
    ThemeData theme,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset(
                'assets/icons/mate_icon.png',
                width: 24,
                height: 24,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.guardrailStatus != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: message.guardrailStatus == 'blocked'
                            ? mate.dangerSoft
                            : Colors.amber.shade700.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: message.guardrailStatus == 'blocked'
                              ? mate.danger.withValues(alpha: 0.5)
                              : Colors.amber.shade700.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            message.guardrailStatus == 'blocked'
                                ? Icons.gpp_bad_outlined
                                : Icons.shield_outlined,
                            size: 12,
                            color: message.guardrailStatus == 'blocked'
                                ? mate.danger
                                : Colors.amber.shade700,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            message.guardrailStatus == 'blocked'
                                ? 'Blocked by Guardrail'
                                : 'Redacted by Guardrail',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: message.guardrailStatus == 'blocked'
                                  ? mate.danger
                                  : Colors.amber.shade700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (message.author != null &&
                    message.author!.isNotEmpty &&
                    message.author != rootAgentName)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: mate.accentSoft.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.subdirectory_arrow_right_rounded,
                            size: 12,
                            color: mate.accent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            message.author!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.accent,
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (message.text.isEmpty && message.isStreaming)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: mate.accent,
                      ),
                    ),
                  )
                else
                  MarkdownBody(
                    data: message.isStreaming
                        ? message.text
                        : linkifyMarkdownUrls(_linkifyLocalFiles(message.text)),
                    selectable: true,
                    builders: {
                      'code': MateCodeBlockBuilder(
                        context,
                        onPreviewHtml: onPreviewHtml,
                        onOpenCanvas: onOpenCanvas,
                        onRunInTerminal: onRunInTerminal,
                      ),
                    },
                    onTapLink: (text, href, title) {
                      if (href == null || href.isEmpty) return;
                      if (href.startsWith('file://')) {
                        final uri = Uri.tryParse(href);
                        if (uri != null) {
                          onLocalFileTap(uri.toFilePath());
                        }
                        return;
                      }
                      if (href.startsWith('/') && File(href).existsSync()) {
                        onLocalFileTap(href);
                        return;
                      }
                      final uri = Uri.tryParse(href);
                      if (uri != null &&
                          (uri.isScheme('http') || uri.isScheme('https'))) {
                        onOpenWebUrl(href);
                      }
                    },
                    styleSheet: buildMateMarkdownStyleSheet(theme, mate),
                  ),
                if (!message.isStreaming)
                  ..._buildDetectedFileChips(context, message.text),
                if (message.artifacts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final art in message.artifacts)
                        ActionChip(
                          avatar: Icon(
                            Icons.download_rounded,
                            size: 15,
                            color: mate.accent,
                          ),
                          backgroundColor: mate.bgSurface,
                          side: BorderSide(color: mate.border),
                          label: Text(
                            '${art.name} (v${art.version})',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () => onArtifactTap(art),
                        ),
                    ],
                  ),
                ],
                if (!message.isStreaming && message.text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Copy response',
                          iconSize: 15,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 28,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.copy_rounded,
                            color: mate.textTertiary,
                          ),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: message.text));
                          },
                        ),
                        IconButton(
                          tooltip: 'Good response',
                          iconSize: 15,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 28,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            message.rating == 'up'
                                ? Icons.thumb_up_rounded
                                : Icons.thumb_up_outlined,
                            color: message.rating == 'up'
                                ? mate.accent2
                                : mate.textTertiary,
                          ),
                          onPressed: () => onFeedback(message.id, 'up'),
                        ),
                        IconButton(
                          tooltip: 'Bad response',
                          iconSize: 15,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 28,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            message.rating == 'down'
                                ? Icons.thumb_down_rounded
                                : Icons.thumb_down_outlined,
                            color: message.rating == 'down'
                                ? mate.danger
                                : mate.textTertiary,
                          ),
                          onPressed: () => onFeedback(message.id, 'down'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static final _supportedExtPattern =
      r'(?:pdf|docx|xlsx|pptx|md|markdown|txt|json|csv|yaml|yml|xml|html|rtf|png|jpg|jpeg|webp|gif)';

  List<String> _candidateBaseDirs(String text) {
    final dirs = <String>[...allowedFolders];
    final dirMatches = RegExp(r'(/[A-Za-z0-9._\-\/]+/)').allMatches(text);
    for (final m in dirMatches) {
      final d = m.group(1);
      if (d != null && !dirs.contains(d) && Directory(d).existsSync()) {
        dirs.add(d);
      }
    }
    return dirs;
  }

  String? _resolveExistingFile(String token, List<String> baseDirs) {
    final cleaned = token.replaceFirst(RegExp(r'^file://'), '').trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.startsWith('/')) {
      return File(cleaned).existsSync() ? cleaned : null;
    }
    for (final dir in baseDirs) {
      final candidate = p.join(dir, cleaned);
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    return null;
  }

  String _linkifyLocalFiles(String text) {
    final baseDirs = _candidateBaseDirs(text);
    if (baseDirs.isEmpty && !text.contains('/')) return text;

    final inlineCodeFile = RegExp(
      '`((?:file://)?[^`\\n]+\\.$_supportedExtPattern)`',
      caseSensitive: false,
    );
    return text.replaceAllMapped(inlineCodeFile, (m) {
      final raw = m.group(1)!;
      final resolved = _resolveExistingFile(raw, baseDirs);
      if (resolved == null) return m.group(0)!;
      final uri = Uri.file(resolved).toString();
      return '[`$raw`]($uri)';
    });
  }

  List<Widget> _buildDetectedFileChips(BuildContext context, String text) {
    final baseDirs = _candidateBaseDirs(text);
    final seen = <String>{};
    final existingPaths = <String>[];

    void tryAdd(String? token) {
      if (token == null || token.isEmpty) return;
      final resolved = _resolveExistingFile(token, baseDirs);
      if (resolved != null && seen.add(resolved)) {
        existingPaths.add(resolved);
      }
    }

    final absRegex = RegExp(
      '(?:file://)?(/[A-Za-z0-9._\\-\\/ ]+\\.$_supportedExtPattern)',
      caseSensitive: false,
    );
    for (final m in absRegex.allMatches(text)) {
      tryAdd(m.group(1));
    }

    if (baseDirs.isNotEmpty) {
      final bareRegex = RegExp(
        '([A-Za-z0-9._\\-]+\\.$_supportedExtPattern)',
        caseSensitive: false,
      );
      for (final m in bareRegex.allMatches(text)) {
        tryAdd(m.group(1));
      }
    }

    if (existingPaths.isEmpty) return const [];

    final mate = context.mate;
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final filePath in existingPaths)
            ActionChip(
              avatar: Icon(
                Icons.visibility_outlined,
                size: 15,
                color: mate.accent,
              ),
              backgroundColor: mate.bgSurface,
              side: BorderSide(color: mate.accent.withValues(alpha: 0.45)),
              label: Text(
                'Preview ${p.basename(filePath)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => onLocalFileTap(filePath),
            ),
        ],
      ),
    ];
  }
}

final _markdownUrlTokenRegex = RegExp(
  // 1. Fenced code blocks (leave untouched)
  r'```[\s\S]*?```'
  // 2. Existing Markdown links `[label](href)` (leave untouched)
  r'|\[[^\]]*\]\([^\)]*\)'
  // 3. Angle-bracket autolinks `<http://...>` (leave untouched)
  r'|<https?://[^>]+>'
  // 4. Inline-code URLs `` `http://localhost:5173/` `` (group 1)
  r'|`(https?://[^\s`]+)`'
  // 5. Bare URLs including localhost/IP/ports (group 2)
  r'''|(https?://[^\s<>()\[\]"`'*_]+)''',
  caseSensitive: false,
);

/// Converts bare `http://` / `https://` URLs (including `http://localhost:5173/`
/// which GFM autolinks skip because `localhost` has no dot) and inline-code
/// URLs into clickable Markdown links, while leaving fenced code blocks and
/// existing Markdown links untouched.
String linkifyMarkdownUrls(String text) {
  if (!text.contains('http://') &&
      !text.contains('https://') &&
      !text.contains('HTTP://') &&
      !text.contains('HTTPS://')) {
    return text;
  }

  return text.replaceAllMapped(_markdownUrlTokenRegex, (m) {
    final inlineCodeUrl = m.group(1);
    if (inlineCodeUrl != null) {
      return '[`$inlineCodeUrl`]($inlineCodeUrl)';
    }

    final bareUrl = m.group(2);
    if (bareUrl != null) {
      var url = bareUrl;
      var suffix = '';
      while (url.isNotEmpty) {
        final last = url[url.length - 1];
        if (last == '.' ||
            last == ',' ||
            last == ';' ||
            last == ':' ||
            last == '!' ||
            last == '?') {
          suffix = '$last$suffix';
          url = url.substring(0, url.length - 1);
        } else {
          break;
        }
      }
      if (url.isEmpty) return m.group(0)!;
      return '[$url]($url)$suffix';
    }

    return m.group(0)!;
  });
}
