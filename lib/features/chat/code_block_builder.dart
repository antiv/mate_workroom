import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../core/theme/mate_theme.dart';
import 'syntax_highlighter.dart';

/// Custom Markdown code-block builder adding a language header bar,
/// per-block Copy button, and clean monospace styling.
class MateCodeBlockBuilder extends MarkdownElementBuilder {
  MateCodeBlockBuilder(this.context, {this.onPreviewHtml});

  final BuildContext context;
  final void Function(String language, String code)? onPreviewHtml;

  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    final text = element.textContent;
    // Inline code (`foo`) has no newlines and no language class -> let default render it.
    final rawClass = element.attributes['class'] ?? '';
    final isFencedBlock = rawClass.startsWith('language-') || text.contains('\n');
    if (!isFencedBlock) return null;

    final language = rawClass.startsWith('language-')
        ? rawClass.substring('language-'.length).trim()
        : 'code';
    final cleanCode =
        text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
    final canPreview = onPreviewHtml != null &&
        const {'html', 'htm', 'svg'}.contains(language.toLowerCase());

    return _CodeBlockCard(
      language: language.isEmpty ? 'code' : language,
      code: cleanCode,
      onPreview: canPreview ? () => onPreviewHtml!(language, cleanCode) : null,
    );
  }
}

class _CodeBlockCard extends StatefulWidget {
  const _CodeBlockCard({
    required this.language,
    required this.code,
    this.onPreview,
  });

  final String language;
  final String code;
  final VoidCallback? onPreview;

  @override
  State<_CodeBlockCard> createState() => _CodeBlockCardState();
}

class _CodeBlockCardState extends State<_CodeBlockCard> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: mate.bgSurface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mate.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: mate.bgSurface,
              border: Border(bottom: BorderSide(color: mate.border)),
            ),
            child: Row(
              children: [
                Text(
                  widget.language,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: 'Menlo',
                    fontWeight: FontWeight.w600,
                    color: mate.textSecondary,
                  ),
                ),
                const Spacer(),
                if (widget.onPreview != null) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: widget.onPreview,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.play_arrow_rounded,
                            size: 14,
                            color: mate.accent,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            'Preview',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: _copy,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _copied ? Icons.check_rounded : Icons.copy_rounded,
                          size: 13,
                          color: _copied ? mate.accent2 : mate.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _copied ? 'Copied' : 'Copy',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: _copied ? mate.accent2 : mate.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText.rich(
              MateSyntaxHighlighter.buildSpan(
                code: widget.code,
                language: widget.language,
                baseStyle: (theme.textTheme.bodySmall ?? const TextStyle())
                    .copyWith(
                  fontFamily: 'Menlo',
                  fontSize: 12.5,
                  height: 1.45,
                ),
                brightness: theme.brightness,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
