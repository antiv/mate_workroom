import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart' as dww;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as win_wv;

import '../../core/theme/mate_theme.dart';
import '../local_tools/code_executor_service.dart';
import '../local_tools/document_text_extractor.dart';
import 'code_block_builder.dart';
import 'file_diff_utils.dart';
import 'syntax_highlighter.dart';

class DocumentPreviewRequest {
  const DocumentPreviewRequest({
    required this.title,
    this.filePath,
    this.bytes,
    this.mimeType,
    this.htmlContent,
    this.initialShowDiff = false,
    this.revision = 0,
  });

  final String title;
  final String? filePath;
  final Uint8List? bytes;
  final String? mimeType;
  final String? htmlContent;
  final bool initialShowDiff;
  final int revision;
}

class DocumentPreviewPanel extends StatefulWidget {
  const DocumentPreviewPanel({
    super.key,
    required this.request,
    required this.onClose,
    this.onBack,
    this.onSaveBytes,
    this.width,
  });

  final DocumentPreviewRequest request;
  final VoidCallback onClose;
  final VoidCallback? onBack;
  final VoidCallback? onSaveBytes;
  final double? width;

  @override
  State<DocumentPreviewPanel> createState() => _DocumentPreviewPanelState();
}

class _DocumentPreviewPanelState extends State<DocumentPreviewPanel> {
  static const _docChannel =
      MethodChannel('rs.antonijevic.mate.desktop/document_extractor');

  bool _isLoading = true;
  String? _error;
  String _format = '';
  String? _textContent;
  List<Uint8List> _pdfPages = const [];
  int _pdfTotalPages = 0;
  Uint8List? _imageBytes;

  bool _isEditing = false;
  bool _isDirty = false;
  bool _isSaving = false;
  bool _isRunning = false;
  bool _showingDiff = false;
  String? _baselineContent;
  bool _existedBefore = true;
  CodeExecutionResult? _runResult;
  final _editorController = SyntaxHighlightController();
  final _editorScrollController = ScrollController();
  WebViewController? _htmlPreviewController;
  win_wv.WebviewController? _winHtmlController;
  bool _winHtmlReady = false;
  String? _latestHtmlSource;
  dww.Webview? _linuxHtmlPreview;

  bool get _canRunFile =>
      widget.request.filePath != null &&
      CodeExecutorService.isRunnableFile(widget.request.filePath!);

  Future<void> _runCurrentFile() async {
    final path = widget.request.filePath;
    if (path == null || _isRunning) return;
    if (_isDirty) {
      await _saveEdits();
    }
    setState(() {
      _isRunning = true;
      _runResult = null;
    });
    final res = await CodeExecutorService.executeFile(path);
    if (!mounted) return;
    setState(() {
      _isRunning = false;
      _runResult = res;
    });
  }

  static const Set<String> _codeExts = {
    'sh',
    'bash',
    'zsh',
    'ps1',
    'py',
    'dart',
    'java',
    'kt',
    'kts',
    'js',
    'mjs',
    'cjs',
    'jsx',
    'ts',
    'tsx',
    'html',
    'htm',
    'css',
    'scss',
    'json',
    'yaml',
    'yml',
    'xml',
    'sql',
    'go',
    'rs',
    'swift',
    'c',
    'cpp',
    'cc',
    'h',
    'hpp',
    'rb',
    'php',
    'toml',
    'ini',
    'env',
    'properties',
    'gradle',
  };

  static const Set<String> _editableTextExts = {
    ..._codeExts,
    'md',
    'markdown',
    'txt',
    'csv',
    'text',
  };

  bool get _canEdit =>
      widget.request.filePath != null &&
      _textContent != null &&
      _editableTextExts.contains(_format.toLowerCase());

  String get _currentEffectiveText =>
      _isEditing ? _editorController.text : (_textContent ?? '');

  FileDiffResult? get _currentDiff {
    if (_baselineContent == null || _textContent == null) return null;
    return LineDiffEngine.compute(_baselineContent!, _currentEffectiveText);
  }

  bool get _hasDiff {
    final d = _currentDiff;
    if (d == null) return false;
    return d.hasChanges || !_existedBefore;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _editorController.dispose();
    _editorScrollController.dispose();
    _winHtmlController?.dispose();
    _linuxHtmlPreview?.close();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DocumentPreviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request.filePath != widget.request.filePath ||
        oldWidget.request.title != widget.request.title ||
        oldWidget.request.bytes != widget.request.bytes ||
        oldWidget.request.htmlContent != widget.request.htmlContent ||
        oldWidget.request.revision != widget.request.revision) {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _textContent = null;
      _pdfPages = const [];
      _pdfTotalPages = 0;
      _imageBytes = null;
    });

    try {
      final req = widget.request;
      if (req.htmlContent != null) {
        final raw = req.htmlContent!;
        final wrapped = raw.trimLeft().startsWith('<svg')
            ? '<!doctype html><html><body style="margin:0;display:flex;align-items:center;justify-content:center;min-height:100vh;background:#ffffff;">$raw</body></html>'
            : raw;
        _prepareHtmlPreview(wrapped);
        _editorController.language = 'html';
        _editorController.text = raw;
        setState(() {
          _format = 'html';
          _textContent = raw;
          _isEditing = false;
          _isDirty = false;
          _isLoading = false;
        });
        return;
      }

      if (req.bytes != null) {
        final mime = req.mimeType ?? '';
        if (mime.startsWith('image/')) {
          setState(() {
            _format = p.extension(req.title).replaceFirst('.', '');
            _imageBytes = req.bytes;
            _isLoading = false;
          });
          return;
        }
        setState(() {
          _format = p.extension(req.title).replaceFirst('.', '');
          _textContent = utf8.decode(req.bytes!, allowMalformed: true);
          _isLoading = false;
        });
        return;
      }

      final filePath = req.filePath;
      if (filePath == null || filePath.isEmpty) {
        setState(() {
          _error = 'No file path provided.';
          _isLoading = false;
        });
        return;
      }

      final file = File(filePath);
      if (!file.existsSync()) {
        setState(() {
          _error = 'File not found: $filePath';
          _isLoading = false;
        });
        return;
      }

      final ext = p.extension(filePath).toLowerCase();
      _format = ext.isEmpty ? 'text' : ext.substring(1);

      // Images
      if (const {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'}
          .contains(ext)) {
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        setState(() {
          _imageBytes = bytes;
          _isLoading = false;
        });
        return;
      }

      // PDF: render visual pages via macOS PDFKit if available, plus extract text
      if (ext == '.pdf' && Platform.isMacOS) {
        try {
          final rendered = await _docChannel.invokeMapMethod<String, dynamic>(
            'renderPdfPages',
            {'path': filePath, 'max_pages': 10, 'width': 760.0},
          );
          if (rendered != null && mounted) {
            final rawPages = rendered['pages'] as List<dynamic>? ?? const [];
            final pages = rawPages.whereType<Uint8List>().toList();
            final total = (rendered['total_pages'] as num?)?.toInt() ?? pages.length;
            if (pages.isNotEmpty) {
              setState(() {
                _pdfPages = pages;
                _pdfTotalPages = total;
                _isLoading = false;
              });
              return;
            }
          }
        } catch (_) {
          // Fall through to text extraction if rendering fails.
        }
      }

      final extracted = await DocumentTextExtractor.extractFromFile(file);
      if (!mounted) return;
      final fmt = extracted.format.toLowerCase();
      _editorController.language = fmt;
      _editorController.text = extracted.content;
      final isLiveWeb = fmt == 'html' || fmt == 'htm' || fmt == 'svg';
      if (isLiveWeb) {
        final wrapped = fmt == 'svg'
            ? '<!doctype html><html><body style="margin:0;display:flex;align-items:center;justify-content:center;min-height:100vh;background:#ffffff;">${extracted.content}</body></html>'
            : extracted.content;
        _prepareHtmlPreview(wrapped);
      }
      final baseline = FileDiffStore.instance.getBaseline(filePath);
      final baselineText = baseline?.originalContent ?? extracted.content;
      final existedBefore = baseline?.existedBefore ?? true;
      final hasDiffOnLoad = baseline != null &&
          (baseline.originalContent != extracted.content || !existedBefore);

      setState(() {
        _format = fmt;
        _textContent = extracted.content;
        _baselineContent = baselineText;
        _existedBefore = existedBefore;
        _showingDiff = widget.request.initialShowDiff && hasDiffOnLoad;
        _isEditing = _codeExts.contains(fmt) && !isLiveWeb;
        _isDirty = false;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  void _prepareHtmlPreview(String html) {
    _latestHtmlSource = html;
    if (Platform.isWindows) {
      unawaited(_loadWindowsHtml(html));
      return;
    }
    if (Platform.isLinux) {
      unawaited(_openLinuxHtmlPreview(html));
      return;
    }
    if (!Platform.isMacOS && !Platform.isIOS && !Platform.isAndroid) return;
    final ctrl = _htmlPreviewController ??
        (WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted));
    ctrl.loadHtmlString(html);
    _htmlPreviewController = ctrl;
  }

  Future<void> _loadWindowsHtml(String html) async {
    try {
      if (_winHtmlController == null) {
        final ctrl = win_wv.WebviewController();
        _winHtmlController = ctrl;
        await ctrl.initialize();
        if (mounted) setState(() => _winHtmlReady = true);
      }
      await _winHtmlController?.loadStringContent(html);
    } catch (_) {}
  }

  Future<void> _openLinuxHtmlPreview(String html) async {
    try {
      final tmpFile = File(
        p.join(
          Directory.systemTemp.path,
          'mate_preview_${DateTime.now().millisecondsSinceEpoch}.html',
        ),
      );
      await tmpFile.writeAsString(html, flush: true);
      if (_linuxHtmlPreview == null) {
        final wv = await dww.WebviewWindow.create(
          configuration: dww.CreateConfiguration(
            windowWidth: 960,
            windowHeight: 700,
            title: 'Preview · ${widget.request.title}',
          ),
        );
        wv.onClose.whenComplete(() {
          if (mounted) {
            setState(() => _linuxHtmlPreview = null);
          } else {
            _linuxHtmlPreview = null;
          }
        });
        _linuxHtmlPreview = wv;
      }
      _linuxHtmlPreview!.launch(tmpFile.uri.toString());
    } catch (_) {}
  }

  Future<void> _saveEdits() async {
    final path = widget.request.filePath;
    if (path == null || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final updated = _editorController.text;
      if (_baselineContent != null) {
        FileDiffStore.instance.recordBeforeWrite(
          filePath: path,
          existedBefore: _existedBefore,
          originalContent: _baselineContent!,
        );
      }
      await File(path).writeAsString(updated, flush: true);
      if (!mounted) return;
      setState(() {
        _textContent = updated;
        _isDirty = false;
        _isSaving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved ${widget.request.title}')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save: $e')),
      );
    }
  }

  Future<void> _acceptChanges() async {
    final path = widget.request.filePath;
    if (_isDirty && path != null) {
      await _saveEdits();
    }
    if (!mounted) return;
    if (path != null) {
      FileDiffStore.instance.clear(path);
    }
    setState(() {
      _baselineContent = _currentEffectiveText;
      _existedBefore = true;
      _showingDiff = false;
    });
  }

  Future<void> _discardChanges() async {
    final path = widget.request.filePath;
    if (path == null || _baselineContent == null) return;

    if (!_existedBefore) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Discard new file?'),
          content: Text(
            'This will delete "${widget.request.title}" because it did not exist before.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: context.mate.danger,
              ),
              child: const Text('Delete file'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      try {
        final f = File(path);
        if (f.existsSync()) {
          await f.delete();
        }
        FileDiffStore.instance.clear(path);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Discarded and deleted ${widget.request.title}')),
        );
        widget.onClose();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to delete file: $e')),
        );
      }
      return;
    }

    try {
      final restored = _baselineContent!;
      await File(path).writeAsString(restored, flush: true);
      FileDiffStore.instance.clear(path);
      if (!mounted) return;
      _editorController.text = restored;
      setState(() {
        _textContent = restored;
        _isDirty = false;
        _showingDiff = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Discarded changes to ${widget.request.title}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to discard changes: $e')),
      );
    }
  }

  Future<void> _openExternally() async {
    final path = widget.request.filePath;
    if (path == null) return;
    final uri = Uri.file(path);
    await launchUrl(uri);
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return SizedBox(
      width: widget.width,
      child: Material(
        color: mate.bgSurface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: mate.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: mate.border)),
                ),
                child: Row(
                  children: [
                    if (widget.onBack != null) ...[
                      IconButton(
                        tooltip: 'Back to File Explorer',
                        iconSize: 17,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: widget.onBack,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Icon(
                      _iconForFormat(_format),
                      size: 17,
                      color: mate.accent,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${widget.request.title}${_isDirty ? ' •' : ''}',
                            maxLines: 1,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: mate.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (_format.isNotEmpty)
                            Text(
                              '${_format.toUpperCase()}${_showingDiff ? ' · DIFF' : (_isEditing ? ' · EDITING' : '')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: (_showingDiff || _isEditing)
                                    ? mate.accent
                                    : mate.textTertiary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_hasDiff)
                      IconButton(
                        tooltip: _showingDiff ? 'Hide diff' : 'Show diff',
                        iconSize: 17,
                        icon: Icon(
                          Icons.difference_outlined,
                          color: _showingDiff ? mate.accent : mate.textSecondary,
                        ),
                        onPressed: () =>
                            setState(() => _showingDiff = !_showingDiff),
                      ),
                    if (_canEdit && _isEditing)
                      IconButton(
                        tooltip: 'Save (${Platform.isMacOS ? '⌘S' : 'Ctrl+S'})',
                        iconSize: 17,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                Icons.save_outlined,
                                color: _isDirty
                                    ? mate.accent
                                    : mate.textSecondary,
                              ),
                        onPressed: _isDirty ? _saveEdits : null,
                      ),
                    if (_canEdit)
                      IconButton(
                        tooltip: _isEditing ? 'Switch to Preview' : 'Edit file',
                        iconSize: 17,
                        icon: Icon(
                          _isEditing
                              ? Icons.visibility_outlined
                              : Icons.edit_outlined,
                          color: _isEditing ? mate.accent : mate.textSecondary,
                        ),
                        onPressed: () {
                          setState(() {
                            if (_isEditing) {
                              _textContent = _editorController.text;
                              if (_format == 'html' ||
                                  _format == 'htm' ||
                                  _format == 'svg') {
                                final raw = _editorController.text;
                                final wrapped = _format == 'svg'
                                    ? '<!doctype html><html><body style="margin:0;display:flex;align-items:center;justify-content:center;min-height:100vh;background:#ffffff;">$raw</body></html>'
                                    : raw;
                                _prepareHtmlPreview(wrapped);
                              }
                            } else {
                              _editorController.text = _textContent ?? '';
                            }
                            _isEditing = !_isEditing;
                          });
                        },
                      ),
                    if (_canRunFile)
                      IconButton(
                        tooltip: 'Run file locally',
                        iconSize: 18,
                        icon: _isRunning
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                Icons.play_arrow_rounded,
                                color: mate.accent2,
                              ),
                        onPressed: _isRunning ? null : _runCurrentFile,
                      ),
                    if (_textContent != null && _textContent!.isNotEmpty)
                      IconButton(
                        tooltip: 'Copy text',
                        iconSize: 16,
                        icon: const Icon(Icons.copy_rounded),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _textContent!));
                        },
                      ),
                    if (widget.request.filePath != null) ...[
                      IconButton(
                        tooltip: 'Refresh preview',
                        iconSize: 17,
                        icon: const Icon(Icons.refresh_rounded),
                        onPressed: _load,
                      ),
                      IconButton(
                        tooltip: 'Open in default app',
                        iconSize: 17,
                        icon: const Icon(Icons.open_in_new_rounded),
                        onPressed: _openExternally,
                      ),
                    ] else if (widget.onSaveBytes != null)
                      IconButton(
                        tooltip: 'Save to disk',
                        iconSize: 17,
                        icon: const Icon(Icons.download_rounded),
                        onPressed: widget.onSaveBytes,
                      ),
                    IconButton(
                      tooltip: 'Close preview',
                      iconSize: 18,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),

              // Changes / Diff action bar
              if (!_isLoading && _hasDiff)
                _buildDiffBanner(context, _currentDiff!),

              // Body
              Expanded(
                child: _buildBody(context),
              ),
              if (_runResult != null) ...[
                Divider(height: 1, color: mate.border),
                Container(
                  height: 180,
                  color: mate.bgSurface2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(color: mate.border)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _runResult!.exitCode == 0
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.error_outline_rounded,
                              size: 14,
                              color: _runResult!.exitCode == 0
                                  ? mate.accent2
                                  : mate.danger,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Output · exit ${_runResult!.exitCode} (${_runResult!.durationMs}ms)',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: mate.textPrimary,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: 'Close output',
                              iconSize: 14,
                              constraints: const BoxConstraints.tightFor(
                                width: 22,
                                height: 22,
                              ),
                              padding: EdgeInsets.zero,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () =>
                                  setState(() => _runResult = null),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(10),
                          child: SelectableText(
                            [
                              if (_runResult!.stdout.isNotEmpty)
                                _runResult!.stdout,
                              if (_runResult!.stderr.isNotEmpty)
                                '[stderr]\n${_runResult!.stderr}',
                              if (_runResult!.stdout.isEmpty &&
                                  _runResult!.stderr.isEmpty)
                                '(no output)',
                            ].join('\n'),
                            style: TextStyle(
                              fontFamily: 'Menlo',
                              fontSize: 11.5,
                              height: 1.4,
                              color: _runResult!.exitCode == 0
                                  ? mate.textPrimary
                                  : mate.danger,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(color: mate.danger),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    if (_imageBytes != null) {
      return InteractiveViewer(
        minScale: 0.5,
        maxScale: 4.0,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Image.memory(_imageBytes!, fit: BoxFit.contain),
          ),
        ),
      );
    }

    if (_pdfPages.isNotEmpty) {
      return ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _pdfPages.length + (_pdfTotalPages > _pdfPages.length ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _pdfPages.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Showing first ${_pdfPages.length} of $_pdfTotalPages pages. Click "Open in default app" for the full PDF.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: mate.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.memory(_pdfPages[index], fit: BoxFit.fitWidth),
              ),
            ],
          );
        },
      );
    }

    final text = _textContent ?? '';

    if (_showingDiff && _hasDiff) {
      return _buildDiffView(context, _currentDiff!);
    }

    if (_isEditing && _canEdit) {
      return _buildCodeEditor(context);
    }

    if (_format == 'html' || _format == 'htm' || _format == 'svg') {
      if (Platform.isWindows) {
        if (_winHtmlReady && _winHtmlController != null) {
          return win_wv.Webview(_winHtmlController!);
        }
        return const Center(child: CircularProgressIndicator());
      }
      if (Platform.isLinux) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.web_rounded, size: 40, color: mate.accent),
                const SizedBox(height: 12),
                Text(
                  'HTML / SVG Live Preview (WebKitGTK)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _latestHtmlSource == null
                      ? null
                      : () => _openLinuxHtmlPreview(_latestHtmlSource!),
                  icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                  label: const Text('Open Live Preview Window'),
                ),
              ],
            ),
          ),
        );
      }
      if (_htmlPreviewController != null) {
        return WebViewWidget(controller: _htmlPreviewController!);
      }
    }

    if (_format == 'md' || _format == 'markdown') {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: MarkdownBody(
          data: text,
          selectable: true,
          styleSheet: buildMateMarkdownStyleSheet(
            theme,
            mate,
            codeBlockRadius: 10,
          ),
        ),
      );
    }

    if (_format == 'xlsx' || _format == 'csv') {
      return _buildSpreadsheetView(context, text);
    }

    if (_format == 'pptx') {
      return _buildSlidesView(context, text);
    }

    if (_format == 'docx' || _format == 'rtf' || _format == 'doc' || _format == 'odt') {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: mate.bgPage,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: mate.border),
          ),
          child: SelectableText(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: mate.textPrimary,
              height: 1.6,
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SelectableText.rich(
        MateSyntaxHighlighter.buildSpan(
          code: text,
          language: _format,
          baseStyle: (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
            fontFamily: 'Menlo',
            fontSize: 12.5,
            height: 1.5,
          ),
          brightness: theme.brightness,
        ),
      ),
    );
  }

  Widget _buildCodeEditor(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isMac = Platform.isMacOS;
    final lineCount = '\n'.allMatches(_editorController.text).length + 1;

    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          LogicalKeyboardKey.keyS,
          meta: isMac,
          control: !isMac,
        ): () {
          if (_isDirty) _saveEdits();
        },
      },
      child: Container(
        color: mate.bgPage,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                controller: _editorScrollController,
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Line numbers gutter
                    Container(
                      width: 44,
                      padding: const EdgeInsets.only(right: 10, top: 2),
                      decoration: BoxDecoration(
                        border: Border(right: BorderSide(color: mate.border)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 1; i <= lineCount; i++)
                            Text(
                              '$i',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'Menlo',
                                fontSize: 12,
                                height: 1.55,
                                color: mate.textTertiary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Editable code surface
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: TextField(
                          controller: _editorController,
                          maxLines: null,
                          autocorrect: false,
                          enableSuggestions: false,
                          onChanged: (val) {
                            setState(() {
                              _isDirty = val != _textContent;
                            });
                          },
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'Menlo',
                            fontSize: 12.5,
                            height: 1.55,
                            color: mate.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isCollapsed: true,
                            contentPadding: EdgeInsets.only(top: 2),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: mate.bgSurface2,
                border: Border(top: BorderSide(color: mate.border)),
              ),
              child: Row(
                children: [
                  Text(
                    '$lineCount lines · UTF-8',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mate.textTertiary,
                      fontSize: 11,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _isDirty
                        ? 'Unsaved changes (${isMac ? '⌘S' : 'Ctrl+S'} to save)'
                        : 'Saved',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _isDirty ? mate.accent : mate.textTertiary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpreadsheetView(BuildContext context, String rawText) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final lines = const LineSplitter()
        .convert(rawText)
        .where((l) => l.trim().isNotEmpty && !l.startsWith('--- Sheet'))
        .toList();
    if (lines.isEmpty) {
      return Center(
        child: Text(
          'Empty spreadsheet',
          style: theme.textTheme.bodySmall?.copyWith(color: mate.textTertiary),
        ),
      );
    }

    final rows = lines.map((l) {
      return l.contains('\t') ? l.split('\t') : l.split(',');
    }).toList();
    final maxCols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    if (maxCols == 0) return const SizedBox.shrink();

    final header = rows.first;
    final dataRows = rows.skip(1).take(100).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowColor: WidgetStatePropertyAll(mate.bgSurface2),
          border: TableBorder.all(color: mate.border, borderRadius: BorderRadius.circular(8)),
          columns: [
            for (var c = 0; c < maxCols; c++)
              DataColumn(
                label: Text(
                  c < header.length ? header[c].trim() : 'Col ${c + 1}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: mate.textPrimary,
                  ),
                ),
              ),
          ],
          rows: [
            for (final r in dataRows)
              DataRow(
                cells: [
                  for (var c = 0; c < maxCols; c++)
                    DataCell(
                      Text(
                        c < r.length ? r[c].trim() : '',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textPrimary,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSlidesView(BuildContext context, String rawText) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final chunks = rawText
        .split(RegExp(r'--- Slide \d+ ---'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: chunks.length,
      itemBuilder: (context, index) {
        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: mate.bgPage,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: mate.borderStrong),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'SLIDE ${index + 1}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mate.accent,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 10),
              SelectableText(
                chunks[index],
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: mate.textPrimary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDiffBanner(BuildContext context, FileDiffResult diff) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final addedColor = isDark ? const Color(0xFF5AC576) : const Color(0xFF1F7A3D);
    final removedColor =
        isDark ? const Color(0xFFEF6661) : const Color(0xFFCB4644);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: mate.bgSurface2,
        border: Border(bottom: BorderSide(color: mate.border)),
      ),
      child: Row(
        children: [
          if (!_existedBefore)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: addedColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                'NEW',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: addedColor,
                ),
              ),
            ),
          if (!_existedBefore) const SizedBox(width: 6),
          if (diff.addedCount > 0)
            Text(
              '+${diff.addedCount}',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: addedColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          if (diff.addedCount > 0 && diff.removedCount > 0)
            const SizedBox(width: 6),
          if (diff.removedCount > 0)
            Text(
              '-${diff.removedCount}',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: removedColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          const Spacer(),
          TextButton(
            onPressed: () => setState(() => _showingDiff = !_showingDiff),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              _showingDiff ? 'Code' : 'Diff',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: mate.accent,
              ),
            ),
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: _acceptChanges,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Keep',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: mate.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 4),
          OutlinedButton.icon(
            onPressed: _discardChanges,
            icon: Icon(Icons.undo_rounded, size: 13, color: removedColor),
            label: Text(
              'Discard',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: removedColor,
              ),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              side: BorderSide(color: removedColor.withValues(alpha: 0.45)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDiffView(BuildContext context, FileDiffResult diff) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final addedBg = isDark
        ? const Color(0xFF2E9E52).withValues(alpha: 0.18)
        : const Color(0xFF2E9E52).withValues(alpha: 0.13);
    final removedBg = isDark
        ? const Color(0xFFEF6661).withValues(alpha: 0.20)
        : const Color(0xFFCB4644).withValues(alpha: 0.13);
    final addedSign =
        isDark ? const Color(0xFF5AC576) : const Color(0xFF1F7A3D);
    final removedSign =
        isDark ? const Color(0xFFEF6661) : const Color(0xFFCB4644);

    if (diff.lines.isEmpty) {
      return Center(
        child: Text(
          'No differences.',
          style: theme.textTheme.bodySmall?.copyWith(color: mate.textSecondary),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: diff.lines.length,
      itemBuilder: (context, index) {
        final line = diff.lines[index];
        final Color? rowBg;
        final String sign;
        final Color signColor;
        switch (line.kind) {
          case DiffLineKind.added:
            rowBg = addedBg;
            sign = '+';
            signColor = addedSign;
          case DiffLineKind.removed:
            rowBg = removedBg;
            sign = '-';
            signColor = removedSign;
          case DiffLineKind.equal:
            rowBg = null;
            sign = ' ';
            signColor = mate.textTertiary;
        }

        return Container(
          color: rowBg,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1.5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 30,
                child: Text(
                  line.oldLineNumber?.toString() ?? '',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    height: 1.45,
                    color: mate.textTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 30,
                child: Text(
                  line.newLineNumber?.toString() ?? '',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    height: 1.45,
                    color: mate.textTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 14,
                child: Text(
                  sign,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                    height: 1.45,
                    fontWeight: FontWeight.w700,
                    color: signColor,
                  ),
                ),
              ),
              Expanded(
                child: SelectableText(
                  line.text.isEmpty ? ' ' : line.text,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                    height: 1.45,
                    color: mate.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  IconData _iconForFormat(String format) {
    return switch (format) {
      'pdf' => Icons.picture_as_pdf_outlined,
      'docx' || 'doc' || 'rtf' || 'odt' => Icons.description_outlined,
      'xlsx' || 'csv' => Icons.table_chart_outlined,
      'pptx' => Icons.slideshow_outlined,
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' => Icons.image_outlined,
      _ => Icons.article_outlined,
    };
  }
}
