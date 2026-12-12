import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart' as dww;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:path/path.dart' as p;
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as win_wv;

import '../../core/theme/mate_theme.dart';
import '../chat/code_block_builder.dart';
import '../chat/syntax_highlighter.dart';
import 'canvas_models.dart';

/// Editable Canvas + Live Preview right-side panel.
/// Supports Code, Split, and Live Preview modes for HTML, SVG, Mermaid,
/// Markdown, CSS, JSON, and general source code.
class CanvasPanel extends StatefulWidget {
  const CanvasPanel({
    super.key,
    required this.document,
    required this.onSendToChat,
    required this.onClose,
    this.onRunInTerminal,
    this.width = 560,
  });

  final CanvasDocument document;
  final ValueChanged<String> onSendToChat;
  final VoidCallback onClose;
  final void Function(String language, String code)? onRunInTerminal;
  final double width;

  @override
  State<CanvasPanel> createState() => _CanvasPanelState();
}

class _CanvasPanelState extends State<CanvasPanel> {
  late final SyntaxHighlightController _editorController;
  final ScrollController _editorScrollController = ScrollController();

  late String _title;
  late String _language;
  late CanvasViewMode _mode;
  String? _filePath;
  bool _isDirty = false;
  bool _copied = false;
  Timer? _previewDebounce;

  // WebView state (macOS/iOS/Android)
  wf.WebViewController? _wfController;
  String? _webViewError;

  // Windows WebView2
  win_wv.WebviewController? _winController;
  bool _winReady = false;

  // Linux WebKitGTK native window
  dww.Webview? _linuxWebview;

  String _renderedHtml = '';

  @override
  void initState() {
    super.initState();
    _editorController = SyntaxHighlightController();
    _loadDocument(widget.document, initial: true);
  }

  @override
  void didUpdateWidget(covariant CanvasPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document) {
      _loadDocument(widget.document);
    }
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _editorController.dispose();
    _editorScrollController.dispose();
    _winController?.dispose();
    _linuxWebview?.close();
    super.dispose();
  }

  void _loadDocument(CanvasDocument doc, {bool initial = false}) {
    final normLang = CanvasDocument.normalizeLanguage(doc.language);
    _title = doc.title.isEmpty
        ? CanvasDocument.defaultTitleFor(normLang)
        : doc.title;
    _language = normLang;
    _filePath = doc.filePath;
    _editorController.language = normLang;
    _editorController.text = doc.content;
    _isDirty = false;

    final supportsPreview = CanvasDocument.supportsLivePreview(normLang);
    _mode = supportsPreview ? CanvasViewMode.split : CanvasViewMode.code;

    if (!initial && mounted) {
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshPreview();
    });
  }

  void _onCodeChanged(String _) {
    if (!_isDirty) {
      setState(() => _isDirty = true);
    } else if (_language == 'markdown' || _language == 'json') {
      // Native previews update immediately with minimal cost.
      setState(() {});
      return;
    }

    if (CanvasDocument.usesWebViewPreview(_language)) {
      _previewDebounce?.cancel();
      _previewDebounce = Timer(const Duration(milliseconds: 420), () {
        if (mounted) _refreshPreview();
      });
    }
  }

  void _refreshPreview() {
    if (!CanvasDocument.usesWebViewPreview(_language)) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final html = CanvasDocument.buildPreviewHtml(
      language: _language,
      content: _editorController.text,
      isDark: isDark,
    );
    _renderedHtml = html;

    if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid) {
      try {
        _wfController ??= wf.WebViewController()
          ..setJavaScriptMode(wf.JavaScriptMode.unrestricted);
        _wfController!.loadHtmlString(html);
        if (_webViewError != null && mounted) {
          setState(() => _webViewError = null);
        }
      } catch (e) {
        if (mounted) {
          setState(() => _webViewError = 'Live WebView unavailable: $e');
        }
      }
      return;
    }

    if (Platform.isWindows) {
      unawaited(_loadWindowsHtml(html));
      return;
    }

    if (Platform.isLinux && _mode == CanvasViewMode.preview) {
      unawaited(_openLinuxHtmlWindow(html));
    }
  }

  Future<void> _loadWindowsHtml(String html) async {
    try {
      if (_winController == null) {
        final ctrl = win_wv.WebviewController();
        _winController = ctrl;
        await ctrl.initialize();
        if (!mounted) return;
        setState(() => _winReady = true);
      }
      if (_winReady) {
        await _winController!.loadStringContent(html);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _webViewError = 'WebView2 preview error: $e');
      }
    }
  }

  Future<void> _openLinuxHtmlWindow(String html) async {
    try {
      final tmp = File(
        p.join(Directory.systemTemp.path, 'mate_canvas_preview.html'),
      );
      await tmp.writeAsString(html);
      final uri = tmp.uri.toString();
      if (_linuxWebview == null) {
        _linuxWebview = await dww.WebviewWindow.create(
          configuration: dww.CreateConfiguration(
            windowWidth: 900,
            windowHeight: 700,
            title: 'MATE Canvas — $_title',
          ),
        );
        _linuxWebview!.onClose.whenComplete(() => _linuxWebview = null);
      }
      _linuxWebview!.launch(uri);
    } catch (e) {
      if (mounted) {
        setState(() => _webViewError = 'Linux preview error: $e');
      }
    }
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: _editorController.text));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  Future<void> _saveToDisk() async {
    try {
      final existingPath = _filePath;
      if (existingPath != null && existingPath.isNotEmpty) {
        await File(existingPath).writeAsString(_editorController.text);
        if (!mounted) return;
        setState(() => _isDirty = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to ${p.basename(existingPath)}'),
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }

      final ext = CanvasDocument.defaultExtensionFor(_language);
      final suggested = _title.endsWith(ext) ? _title : '$_title$ext';
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Save Canvas File',
        fileName: suggested,
        bytes: Uint8List.fromList(utf8.encode(_editorController.text)),
      );
      if (uri == null || !mounted) return;
      final savedPath = uri.scheme == 'file' ? uri.toFilePath() : null;
      setState(() {
        if (savedPath != null && savedPath.isNotEmpty) {
          _filePath = savedPath;
          _title = p.basename(savedPath);
        }
        _isDirty = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved $_title'),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save: $e')),
      );
    }
  }

  void _sendToChat() {
    final code = _editorController.text.trimRight();
    if (code.isEmpty) return;
    widget.onSendToChat('```$_language\n$code\n```');
  }

  Widget _buildEditor(MateColors mate, ThemeData theme) {
    final fontFamily = Platform.isMacOS
        ? 'Menlo'
        : Platform.isWindows
            ? 'Consolas'
            : 'monospace';

    return Container(
      color: mate.bgSurface2,
      child: TextField(
        controller: _editorController,
        scrollController: _editorScrollController,
        onChanged: _onCodeChanged,
        expands: true,
        maxLines: null,
        minLines: null,
        keyboardType: TextInputType.multiline,
        style: TextStyle(
          fontFamily: fontFamily,
          fontSize: 12.5,
          height: 1.45,
          color: mate.textPrimary,
        ),
        decoration: const InputDecoration(
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: EdgeInsets.all(14),
          hintText: 'Write or edit code here...',
        ),
      ),
    );
  }

  Widget _buildPreview(MateColors mate, ThemeData theme) {
    final norm = _language;

    if (norm == 'markdown') {
      return Container(
        color: mate.bgPage,
        alignment: Alignment.topLeft,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: MarkdownBody(
            data: _editorController.text,
            selectable: true,
            styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
              p: theme.textTheme.bodyMedium?.copyWith(
                color: mate.textPrimary,
                height: 1.5,
              ),
              code: TextStyle(
                fontFamily: 'Menlo',
                fontSize: 12,
                backgroundColor: mate.bgSurface2,
                color: mate.textPrimary,
              ),
            ),
          ),
        ),
      );
    }

    if (norm == 'json') {
      String? parseError;
      String formatted = _editorController.text;
      try {
        final decoded = jsonDecode(_editorController.text);
        formatted = const JsonEncoder.withIndent('  ').convert(decoded);
      } catch (e) {
        parseError = e.toString();
      }
      return Container(
        color: mate.bgPage,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: parseError == null
                  ? mate.accent2.withValues(alpha: 0.14)
                  : mate.dangerSoft,
              child: Row(
                children: [
                  Icon(
                    parseError == null
                        ? Icons.check_circle_outline_rounded
                        : Icons.error_outline_rounded,
                    size: 14,
                    color: parseError == null ? mate.accent2 : mate.danger,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      parseError ?? 'Valid JSON',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: parseError == null ? mate.accent2 : mate.danger,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: SelectableText.rich(
                  MateSyntaxHighlighter.buildSpan(
                    code: formatted,
                    language: 'json',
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
            ),
          ],
        ),
      );
    }

    // WebView-backed live previews: html, svg, mermaid, css
    if (_webViewError != null) {
      return Container(
        color: mate.bgPage,
        padding: const EdgeInsets.all(20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.web_asset_off_rounded, size: 28, color: mate.textTertiary),
              const SizedBox(height: 8),
              Text(
                _webViewError!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mate.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid) {
      final ctrl = _wfController;
      if (ctrl == null) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      return wf.WebViewWidget(controller: ctrl);
    }

    if (Platform.isWindows) {
      if (!_winReady || _winController == null) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      return win_wv.Webview(_winController!);
    }

    // Linux external WebKitGTK preview button
    return Container(
      color: mate.bgPage,
      padding: const EdgeInsets.all(20),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.open_in_new_rounded, size: 28, color: mate.accent),
            const SizedBox(height: 10),
            Text(
              'Linux Live Preview opens in a native WebKitGTK window.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: mate.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _openLinuxHtmlWindow(
                _renderedHtml.isNotEmpty
                    ? _renderedHtml
                    : CanvasDocument.buildPreviewHtml(
                        language: _language,
                        content: _editorController.text,
                        isDark: theme.brightness == Brightness.dark,
                      ),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 16),
              label: const Text('Open Live Preview Window'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final supportsPreview = CanvasDocument.supportsLivePreview(_language);
    final isShell = MateCodeBlockBuilder.shellLanguages.contains(_language);

    final languages = CanvasDocument.supportedLanguages.contains(_language)
        ? CanvasDocument.supportedLanguages
        : [_language, ...CanvasDocument.supportedLanguages];

    return Container(
      width: widget.width,
      decoration: BoxDecoration(
        color: mate.bgSurface,
        border: Border(left: BorderSide(color: mate.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header bar
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: mate.bgSurface,
              border: Border(bottom: BorderSide(color: mate.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.draw_rounded, size: 17, color: mate.accent),
                const SizedBox(width: 6),
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _title,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: mate.textPrimary,
                          ),
                        ),
                      ),
                      if (_isDirty) ...[
                        const SizedBox(width: 5),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: mate.accent,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Language selector
                Container(
                  height: 24,
                  padding: const EdgeInsets.only(left: 7, right: 3),
                  decoration: BoxDecoration(
                    color: mate.bgSurface2,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: mate.border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _language,
                      isDense: true,
                      iconSize: 16,
                      dropdownColor: mate.bgSurface2,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                      items: [
                        for (final lang in languages)
                          DropdownMenuItem(value: lang, child: Text(lang)),
                      ],
                      onChanged: (val) {
                        if (val == null || val == _language) return;
                        setState(() {
                          _language = val;
                          _editorController.language = val;
                          if (!CanvasDocument.supportsLivePreview(val)) {
                            _mode = CanvasViewMode.code;
                          }
                        });
                        _refreshPreview();
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (isShell && widget.onRunInTerminal != null)
                  IconButton(
                    tooltip: 'Run in Terminal',
                    constraints: const BoxConstraints.tightFor(
                      width: 26,
                      height: 26,
                    ),
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.terminal_rounded,
                      size: 16,
                      color: mate.accent2,
                    ),
                    onPressed: () =>
                        widget.onRunInTerminal!(_language, _editorController.text),
                  ),
                IconButton(
                  tooltip: 'Send updated code to chat',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 15,
                    color: mate.textSecondary,
                  ),
                  onPressed: _sendToChat,
                ),
                IconButton(
                  tooltip: _copied ? 'Copied' : 'Copy code',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    _copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 15,
                    color: _copied ? mate.accent2 : mate.textSecondary,
                  ),
                  onPressed: _copyCode,
                ),
                IconButton(
                  tooltip: 'Save to file',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.save_outlined,
                    size: 16,
                    color: _isDirty ? mate.accent : mate.textSecondary,
                  ),
                  onPressed: _saveToDisk,
                ),
                IconButton(
                  tooltip: 'Close Canvas',
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: mate.textSecondary,
                  ),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),

          // Mode bar (Code | Split | Preview + Refresh)
          if (supportsPreview)
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: mate.bgSurface2,
                border: Border(bottom: BorderSide(color: mate.border)),
              ),
              child: Row(
                children: [
                  _ModeTab(
                    label: 'Code',
                    icon: Icons.code_rounded,
                    selected: _mode == CanvasViewMode.code,
                    onTap: () => setState(() => _mode = CanvasViewMode.code),
                  ),
                  const SizedBox(width: 4),
                  _ModeTab(
                    label: 'Split',
                    icon: Icons.view_column_outlined,
                    selected: _mode == CanvasViewMode.split,
                    onTap: () {
                      setState(() => _mode = CanvasViewMode.split);
                      _refreshPreview();
                    },
                  ),
                  const SizedBox(width: 4),
                  _ModeTab(
                    label: 'Preview',
                    icon: Icons.visibility_outlined,
                    selected: _mode == CanvasViewMode.preview,
                    onTap: () {
                      setState(() => _mode = CanvasViewMode.preview);
                      _refreshPreview();
                    },
                  ),
                  const Spacer(),
                  if (CanvasDocument.usesWebViewPreview(_language))
                    IconButton(
                      tooltip: 'Refresh live preview',
                      constraints: const BoxConstraints.tightFor(
                        width: 26,
                        height: 26,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 15,
                        color: mate.textSecondary,
                      ),
                      onPressed: _refreshPreview,
                    ),
                ],
              ),
            ),

          // Body
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (!supportsPreview || _mode == CanvasViewMode.code) {
                  return _buildEditor(mate, theme);
                }
                if (_mode == CanvasViewMode.preview) {
                  return _buildPreview(mate, theme);
                }
                // Split mode: side-by-side when wide enough, stacked otherwise.
                final sideBySide = constraints.maxWidth >= 640;
                if (sideBySide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _buildEditor(mate, theme)),
                      Container(width: 1, color: mate.border),
                      Expanded(child: _buildPreview(mate, theme)),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _buildEditor(mate, theme)),
                    Container(height: 1, color: mate.border),
                    Expanded(child: _buildPreview(mate, theme)),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? mate.bgSurface : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: selected ? Border.all(color: mate.borderStrong) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: selected ? mate.accent : mate.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected ? mate.textPrimary : mate.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
