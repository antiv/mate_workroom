import 'dart:convert';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/approval_models.dart';
import '../../core/models/chat_models.dart';
import '../../core/theme/mate_theme.dart';
import '../../core/update/update_checker.dart';
import '../../platform/platform_capabilities.dart';
import '../agents/agent_editor_dialog.dart';
import '../approvals/approvals_inbox_view.dart';
import '../approvals/approvals_providers.dart';
import '../automations/automations_provider.dart';
import '../automations/automations_view.dart';
import '../canvas/canvas_models.dart';
import '../canvas/canvas_panel.dart';
import '../help/help_dialog.dart';
import '../local_tools/file_explorer_panel.dart';
import '../local_tools/local_tools_dialog.dart';
import '../local_tools/local_tools_models.dart';
import '../local_tools/local_tools_provider.dart';
import '../local_tools/project_rules_service.dart';
import '../local_tools/tool_approval_dialog.dart';
import '../notifications/notifications_provider.dart';
import '../servers/server_providers.dart';
import '../settings/settings_dialog.dart';
import '../skills/skills_view.dart';
import '../terminal/terminal_panel.dart';
import '../terminal/terminal_provider.dart';
import 'artifacts_gallery_panel.dart';
import 'changes_panel.dart';
import 'chat_providers.dart';
import 'code_block_builder.dart';
import 'command_palette_dialog.dart';
import 'context_inspector_models.dart';
import 'context_inspector_panel.dart';
import 'document_preview_panel.dart';
import 'embedded_browser_panel.dart';
import 'file_diff_utils.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  static const _clipboardChannel =
      MethodChannel('rs.antonijevic.mate.desktop/document_extractor');

  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  late final FocusNode _inputFocusNode =
      FocusNode(onKeyEvent: _handleComposerArrowKeys);
  final List<String> _sentHistory = [];
  int _historyIndex = -1;
  String _historyDraftBeforeBrowse = '';
  bool _sidebarOpen = true;
  bool _showingInbox = false;
  bool _showingAutomations = false;
  bool _showingSkills = false;
  bool _showingFileExplorer = false;
  bool _showingArtifactsGallery = false;
  bool _showingBrowser = false;
  bool _showingTerminal = false;
  bool _showingCanvas = false;
  bool _showingContextInspector = false;
  bool _showingChanges = false;
  String _cachedProjectKey = '';
  ProjectRulesFile? _cachedProjectRules;
  List<String> _indexedProjectFiles = const [];
  List<String> _mentionMatches = const [];
  int _mentionStartOffset = -1;
  int _mentionSelectedIndex = 0;
  CanvasDocument _canvasDocument = CanvasDocument.defaultStarter();
  String _browserUrl = '';
  bool _previewOpenedFromExplorer = false;
  bool _isDraggingFiles = false;
  double _sidebarWidth = 268;
  double _rightPanelWidth = 420;
  String _lastDraftKey = '';
  bool _checkedOnboarding = false;

  @override
  void initState() {
    super.initState();
    FileDiffStore.instance.addListener(_onDiffStoreChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowOnboarding());
  }

  void _onDiffStoreChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _maybeShowOnboarding() async {
    if (_checkedOnboarding || !mounted) return;
    _checkedOnboarding = true;
    final settings = ref.read(localSettingsProvider);
    final seen = await settings.getHasSeenOnboarding();
    if (seen || !mounted) return;
    await settings.setHasSeenOnboarding(true);
    if (!mounted) return;
    await showHelpDialog(
      context,
      isFirstRun: true,
      onTryPrompt: _tryHelpPrompt,
    );
  }

  void _tryHelpPrompt(String prompt) {
    setState(() {
      _showingInbox = false;
      _showingAutomations = false;
      _showingSkills = false;
    });
    if (ref.read(chatProvider).selectedAgent != null) {
      _send(prompt);
    } else {
      _inputController.text = prompt;
      _inputFocusNode.requestFocus();
    }
  }

  @override
  void dispose() {
    FileDiffStore.instance.removeListener(_onDiffStoreChanged);
    _inputController.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _send([String? overrideText]) {
    final text = overrideText ?? _inputController.text;
    final hasAttachments = ref.read(chatProvider).pendingAttachments.isNotEmpty;
    if (text.trim().isEmpty && !hasAttachments) return;
    final trimmed = text.trim();
    if (trimmed.isNotEmpty &&
        (_sentHistory.isEmpty || _sentHistory.last != trimmed)) {
      _sentHistory.add(trimmed);
      if (_sentHistory.length > 50) {
        _sentHistory.removeAt(0);
      }
    }
    _historyIndex = -1;
    _historyDraftBeforeBrowse = '';
    if (overrideText == null) {
      _inputController.clear();
    }
    ref.read(chatProvider.notifier).sendMessage(text);
    _scrollToBottom();
    _inputFocusNode.requestFocus();
  }

  List<String> _promptHistory() {
    final merged = <String>[];
    void addUnique(String raw) {
      final t = raw.trim();
      if (t.isEmpty) return;
      if (merged.isEmpty || merged.last != t) {
        merged.add(t);
      }
    }

    for (final s in _sentHistory) {
      addUnique(s);
    }
    for (final m in ref.read(chatProvider).messages) {
      if (m.role == 'user') {
        addUnique(m.text);
      }
    }
    return merged;
  }

  void _applyComposerText(String text) {
    _inputController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    ref.read(chatProvider.notifier).setDraft(text);
    _updateMentionSuggestions(text);
  }

  bool _navigatePromptHistory({required bool older}) {
    final history = _promptHistory();
    if (history.isEmpty) return false;

    if (older) {
      if (_historyIndex == -1) {
        // Only enter history browsing when the input field is empty.
        if (_inputController.text.isNotEmpty) return false;
        _historyDraftBeforeBrowse = _inputController.text;
        _historyIndex = history.length - 1;
        _applyComposerText(history[_historyIndex]);
        return true;
      }
      if (_historyIndex > 0) {
        _historyIndex--;
        _applyComposerText(history[_historyIndex]);
      }
      return true;
    } else {
      if (_historyIndex == -1) return false;
      if (_historyIndex < history.length - 1) {
        _historyIndex++;
        _applyComposerText(history[_historyIndex]);
      } else {
        _historyIndex = -1;
        _applyComposerText(_historyDraftBeforeBrowse);
      }
      return true;
    }
  }

  KeyEventResult _handleComposerArrowKeys(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowUp &&
        key != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    final hw = HardwareKeyboard.instance;
    if (hw.isShiftPressed ||
        hw.isControlPressed ||
        hw.isMetaPressed ||
        hw.isAltPressed) {
      return KeyEventResult.ignored;
    }

    if (_mentionMatches.isNotEmpty) {
      setState(() {
        if (key == LogicalKeyboardKey.arrowDown) {
          _mentionSelectedIndex =
              (_mentionSelectedIndex + 1) % _mentionMatches.length;
        } else {
          _mentionSelectedIndex =
              (_mentionSelectedIndex - 1 + _mentionMatches.length) %
                  _mentionMatches.length;
        }
      });
      return KeyEventResult.handled;
    }

    final handled = _navigatePromptHistory(
      older: key == LogicalKeyboardKey.arrowUp,
    );
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  Future<void> _openCreateAgentDialog() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    final result = await showAgentEditorDialog(context, client: client);
    if (result == null || !mounted) return;

    final chatNotifier = ref.read(chatProvider.notifier);
    await chatNotifier.loadPalette();
    if (!mounted) return;

    final updatedAgents = ref.read(chatProvider).agents;
    final created = updatedAgents
        .where((a) => a.name == result.agentName)
        .firstOrNull;
    if (created != null) {
      setState(() {
        _showingInbox = false;
        _showingAutomations = false;
        _showingSkills = false;
      });
      await chatNotifier.selectAgent(created);
    }
    if (!mounted) return;
    final msg = result.warning != null
        ? 'Agent "${result.agentName}" created (${result.warning})'
        : 'Agent "${result.agentName}" created and ready to chat.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openEditAgentDialog(AgentInfo agent) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    try {
      final configs = await client.listAgentConfigs();
      if (!mounted) return;
      final existing =
          configs.where((c) => c.name == agent.name).firstOrNull;
      if (existing == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not load config for "${agent.name}".'),
          ),
        );
        return;
      }
      final result = await showAgentEditorDialog(
        context,
        client: client,
        existing: existing,
      );
      if (result == null || !mounted) return;

      final chatNotifier = ref.read(chatProvider.notifier);
      await chatNotifier.loadPalette();
      if (!result.deleted) {
        await chatNotifier.reloadActiveAgentContext();
      }
      if (!mounted) return;
      final msg = result.deleted
          ? 'Agent "${result.agentName}" deleted.'
          : (result.warning != null
              ? 'Agent "${result.agentName}" updated (${result.warning})'
              : 'Agent "${result.agentName}" updated and reloaded.');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to open agent editor: $e')),
      );
    }
  }

  Future<void> _attachPaths(Iterable<String> paths) async {
    final picked = <ChatAttachment>[];
    for (final path in paths) {
      final f = File(path);
      if (!f.existsSync()) continue;
      final bytes = await f.readAsBytes();
      final name = p.basename(path);
      final mime =
          lookupMimeType(name, headerBytes: bytes) ?? 'application/octet-stream';
      picked.add(ChatAttachment(name: name, mimeType: mime, bytes: bytes));
    }
    if (picked.isNotEmpty) {
      ref.read(chatProvider.notifier).addAttachments(picked);
    }
  }

  Future<void> _captureScreenshot() async {
    if (!Platform.isMacOS) return;
    final ts = DateTime.now().millisecondsSinceEpoch;
    final tmpPath = p.join(Directory.systemTemp.path, 'mate_screenshot_$ts.png');
    try {
      final result = await Process.run(
        '/usr/sbin/screencapture',
        ['-i', '-x', tmpPath],
      );
      if (result.exitCode != 0) return;
      final file = File(tmpPath);
      if (!file.existsSync()) return;
      final bytes = await file.readAsBytes();
      try {
        await file.delete();
      } catch (_) {}
      if (bytes.isEmpty || !mounted) return;
      ref.read(chatProvider.notifier).addAttachments([
        ChatAttachment(
          name: 'screenshot_$ts.png',
          mimeType: 'image/png',
          bytes: bytes,
        ),
      ]);
      _inputFocusNode.requestFocus();
    } catch (_) {
      // User cancelled or screencapture unavailable.
    }
  }

  Future<void> _handlePasteShortcut() async {
    if (Platform.isMacOS) {
      try {
        final raw = await _clipboardChannel
            .invokeMapMethod<String, dynamic>('readClipboardAttachments');
        if (raw != null) {
          final filePaths = raw['file_paths'] as List<dynamic>?;
          if (filePaths != null && filePaths.isNotEmpty) {
            await _attachPaths(filePaths.map((e) => e.toString()));
            return;
          }
          final imagePng = raw['image_png'] as Uint8List?;
          if (imagePng != null && imagePng.isNotEmpty) {
            final stamp = DateTime.now().millisecondsSinceEpoch;
            ref.read(chatProvider.notifier).addAttachments([
              ChatAttachment(
                name: 'pasted_$stamp.png',
                mimeType: 'image/png',
                bytes: imagePng,
              ),
            ]);
            return;
          }
        }
      } catch (_) {}
    }
    // Fall back to standard text paste into the TextField.
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty) {
      final sel = _inputController.selection;
      final current = _inputController.text;
      final start = sel.isValid ? sel.start : current.length;
      final end = sel.isValid ? sel.end : current.length;
      final next = current.replaceRange(start, end, text);
      _inputController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: start + text.length),
      );
    }
  }

  void _refreshProjectCacheIfNeeded(List<String> allowedFolders) {
    final key = allowedFolders.join('|');
    if (key == _cachedProjectKey) return;
    _cachedProjectKey = key;
    if (allowedFolders.isEmpty) {
      _cachedProjectRules = null;
      _indexedProjectFiles = const [];
      _mentionMatches = const [];
      return;
    }
    _cachedProjectRules = ProjectRulesService.discoverSync(allowedFolders);
    _indexedProjectFiles = ProjectRulesService.indexFilesSync(allowedFolders);
  }

  void _updateMentionSuggestions(String text) {
    if (_indexedProjectFiles.isEmpty) {
      if (_mentionMatches.isNotEmpty) {
        setState(() {
          _mentionMatches = const [];
          _mentionStartOffset = -1;
        });
      }
      return;
    }
    final sel = _inputController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final beforeCursor =
        cursor >= 0 && cursor <= text.length ? text.substring(0, cursor) : text;
    final match = RegExp(r'(?:^|\s)@([^\s@]*)$').firstMatch(beforeCursor);
    if (match == null) {
      if (_mentionMatches.isNotEmpty) {
        setState(() {
          _mentionMatches = const [];
          _mentionStartOffset = -1;
        });
      }
      return;
    }
    final query = (match.group(1) ?? '').toLowerCase();
    final atOffset = beforeCursor.lastIndexOf('@');
    final hits = _indexedProjectFiles.where((path) {
      if (query.isEmpty) return true;
      final lower = path.toLowerCase();
      return p.basename(lower).contains(query) || lower.contains(query);
    }).take(6).toList(growable: false);

    setState(() {
      _mentionMatches = hits;
      _mentionStartOffset = atOffset;
      _mentionSelectedIndex = 0;
    });
  }

  void _insertMention(String filePath) {
    final text = _inputController.text;
    final sel = _inputController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final start =
        (_mentionStartOffset >= 0 && _mentionStartOffset <= cursor)
            ? _mentionStartOffset
            : cursor;
    final inserted = '$filePath ';
    final next = text.replaceRange(start, cursor, inserted);
    _inputController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
    ref.read(chatProvider.notifier).setDraft(next);
    setState(() {
      _mentionMatches = const [];
      _mentionStartOffset = -1;
      _mentionSelectedIndex = 0;
    });
    _inputFocusNode.requestFocus();
  }

  void _toggleTerminal() {
    if (!TerminalPanel.isSupported) return;
    setState(() {
      _showingTerminal = !_showingTerminal;
      if (_showingTerminal) {
        _showingBrowser = false;
        _showingFileExplorer = false;
        _showingArtifactsGallery = false;
        _showingCanvas = false;
        _showingContextInspector = false;
        _showingChanges = false;
        _showingInbox = false;
        _showingAutomations = false;
        ref.read(chatProvider.notifier).closePreview();
      }
    });
  }

  void _toggleCanvas() {
    setState(() {
      _showingCanvas = !_showingCanvas;
      if (_showingCanvas) {
        _showingBrowser = false;
        _showingFileExplorer = false;
        _showingArtifactsGallery = false;
        _showingTerminal = false;
        _showingContextInspector = false;
        _showingChanges = false;
        _showingInbox = false;
        _showingAutomations = false;
        if (_rightPanelWidth < 500) {
          _rightPanelWidth = 540;
        }
        ref.read(chatProvider.notifier).closePreview();
      }
    });
  }

  void _openInCanvas(
    String language,
    String code, {
    String? title,
    String? filePath,
  }) {
    final norm = CanvasDocument.normalizeLanguage(language);
    setState(() {
      _canvasDocument = CanvasDocument(
        title: title ?? CanvasDocument.defaultTitleFor(norm),
        language: norm,
        content: code,
        filePath: filePath,
      );
      _showingCanvas = true;
      _showingBrowser = false;
      _showingFileExplorer = false;
      _showingArtifactsGallery = false;
      _showingTerminal = false;
      _showingContextInspector = false;
      _showingChanges = false;
      _showingInbox = false;
      _showingAutomations = false;
      if (_rightPanelWidth < 500) {
        _rightPanelWidth = 560;
      }
      ref.read(chatProvider.notifier).closePreview();
    });
  }

  void _runInTerminal(String language, String code) {
    if (!TerminalPanel.isSupported) return;
    final folders = ref.read(localToolsProvider).allowedFolders;
    setState(() {
      _showingTerminal = true;
      _showingBrowser = false;
      _showingFileExplorer = false;
      _showingArtifactsGallery = false;
      _showingCanvas = false;
      _showingContextInspector = false;
      _showingChanges = false;
      _showingInbox = false;
      _showingAutomations = false;
      ref.read(chatProvider.notifier).closePreview();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(terminalProvider.notifier)
          .sendCommand(code, allowedFolders: folders);
    });
  }

  void _openCommandPalette() {
    final chatNotifier = ref.read(chatProvider.notifier);
    final auth = ref.read(authProvider);
    final isAdmin = auth.me?.isAdmin == true || auth.me?.isPlatformAdmin == true;
    showCommandPaletteDialog(
      context,
      onNewChat: () {
        setState(() => _showingInbox = false);
        chatNotifier.createNewSession();
      },
      onCreateAgent: isAdmin ? _openCreateAgentDialog : null,
      onOpenInbox: () {
        setState(() => _showingInbox = true);
        ref.read(approvalsProvider.notifier).refresh();
      },
      onOpenSettings: () => showSettingsDialog(context),
      onToggleTerminal: TerminalPanel.isSupported ? _toggleTerminal : null,
      onToggleCanvas: _toggleCanvas,
      onSelectAgent: (agent) {
        setState(() => _showingInbox = false);
        chatNotifier.selectAgent(agent);
      },
      onOpenSession: (id) {
        setState(() => _showingInbox = false);
        chatNotifier.openSession(id);
      },
    );
  }

  Future<void> _pickAttachments() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    await _attachPaths(files.map((f) => f.path).whereType<String>());
  }

  Future<void> _openArtifact(ArtifactRef artifactRef) async {
    final notifier = ref.read(chatProvider.notifier);
    try {
      final data = await notifier.fetchArtifact(artifactRef);
      if (!mounted || data == null) return;
      notifier.openPreview(
        DocumentPreviewRequest(
          title: data.name,
          bytes: data.bytes,
          mimeType: data.mimeType,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to fetch artifact: $e')),
      );
    }
  }

  Future<void> _savePreviewBytes(DocumentPreviewRequest req) async {
    final bytes = req.bytes;
    if (bytes == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Save file',
      fileName: req.title,
      bytes: bytes,
    );
    if (uri == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved ${req.title}')),
    );
  }

  void _scrollToBottom({bool instant = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (instant) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final chat = ref.watch(chatProvider);
    final approvals = ref.watch(approvalsProvider);
    final automations = ref.watch(automationsProvider);
    final localTools = ref.watch(localToolsProvider);
    final terminalState = ref.watch(terminalProvider);
    final notifications = ref.watch(notificationsPollerProvider);
    final updateState = ref.watch(updateCheckerProvider);

    ref.listen<PendingLocalToolPrompt?>(
      localToolsProvider.select((s) => s.pendingPrompt),
      (previous, next) async {
        if (next == null || previous?.callId == next.callId) return;
        final decision = await showLocalToolApprovalDialog(context, next);
        ref.read(localToolsProvider.notifier).resolvePrompt(decision);
      },
    );

    // Jump to the latest message whenever a session is opened/switched.
    ref.listen<String?>(
      chatProvider.select((s) => s.selectedSession?.id),
      (previous, next) {
        if (next != null && next != previous) {
          _scrollToBottom(instant: true);
        }
      },
    );

    // Restore per-session composer draft when switching agents or sessions.
    final draftKey = chat.currentDraftKey;
    if (draftKey != _lastDraftKey) {
      _lastDraftKey = draftKey;
      _historyIndex = -1;
      _historyDraftBeforeBrowse = '';
      final restored = chat.currentDraft;
      if (_inputController.text != restored) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _inputController.value = TextEditingValue(
            text: restored,
            selection: TextSelection.collapsed(offset: restored.length),
          );
        });
      }
    }
    final chatNotifier = ref.read(chatProvider.notifier);
    final mate = context.mate;
    final theme = Theme.of(context);
    final isCompact = MediaQuery.sizeOf(context).width < 760;

    Widget buildSidebar({bool inDrawer = false}) {
      void closeDrawerIfNeeded() {
        if (inDrawer && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }

      return _Sidebar(
        width: inDrawer ? 280 : _sidebarWidth,
        auth: auth,
        chat: chat,
        showingInbox: _showingInbox,
        showingAutomations: _showingAutomations,
        showingSkills: _showingSkills,
        pendingApprovalsCount: approvals.pendingCount,
        activeAutomationsCount: automations.enabledCount,
        allowedFolders: localTools.allowedFolders,
        onPickProjectFolder: () async {
          final uri = await FilePicker.pickDirectory(
            dialogTitle: 'Select project folder',
          );
          if (uri != null) {
            final path = uri.isScheme('file') ? uri.toFilePath() : uri.path;
            if (path.trim().isNotEmpty) {
              await ref.read(localToolsProvider.notifier).setPrimaryFolder(path);
            }
          }
        },
        onSelectPrimaryFolder: (folder) {
          ref.read(localToolsProvider.notifier).setPrimaryFolder(folder);
        },
        unreadSessionIds: notifications.unreadSessionIds,
        onCollapse: inDrawer
            ? closeDrawerIfNeeded
            : () => setState(() => _sidebarOpen = false),
        onOpenInbox: () {
          setState(() {
            _showingInbox = true;
            _showingAutomations = false;
            _showingSkills = false;
          });
          ref.read(approvalsProvider.notifier).refresh();
          closeDrawerIfNeeded();
        },
        onOpenAutomations: () {
          setState(() {
            _showingAutomations = true;
            _showingInbox = false;
            _showingSkills = false;
          });
          closeDrawerIfNeeded();
        },
        onOpenSkills: () {
          setState(() {
            _showingSkills = true;
            _showingInbox = false;
            _showingAutomations = false;
          });
          closeDrawerIfNeeded();
        },
        onOpenSettings: () {
          closeDrawerIfNeeded();
          showSettingsDialog(context);
        },
        onRefresh: chatNotifier.loadPalette,
        onCreateAgent: (auth.me?.isAdmin == true ||
                auth.me?.isPlatformAdmin == true)
            ? () {
                closeDrawerIfNeeded();
                _openCreateAgentDialog();
              }
            : null,
        onEditAgent: (auth.me?.isAdmin == true ||
                auth.me?.isPlatformAdmin == true)
            ? (agent) {
                closeDrawerIfNeeded();
                _openEditAgentDialog(agent);
              }
            : null,
        onSelectAgent: (agent) {
          setState(() {
            _showingInbox = false;
            _showingAutomations = false;
            _showingSkills = false;
          });
          chatNotifier.selectAgent(agent);
          closeDrawerIfNeeded();
        },
        onNewChat: () {
          setState(() {
            _showingInbox = false;
            _showingAutomations = false;
            _showingSkills = false;
          });
          chatNotifier.createNewSession();
          closeDrawerIfNeeded();
        },
        onOpenSession: (id) {
          setState(() {
            _showingInbox = false;
            _showingAutomations = false;
            _showingSkills = false;
          });
          chatNotifier.openSession(id);
          closeDrawerIfNeeded();
        },
        onDeleteSession: chatNotifier.deleteSession,
      );
    }

    final isMac = Platform.isMacOS;
    _refreshProjectCacheIfNeeded(localTools.allowedFolders);
    final contextSnapshot = ContextInspectorAnalyzer.analyze(
      events: chat.sessionEvents,
      clientTools: localTools.activeDeclarations,
      modelName: chat.detectedModelName,
      serverContext: chat.agentContext,
      projectRulesTokens: _cachedProjectRules?.estimatedTokens ?? 0,
    );
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.keyK,
            meta: isMac, control: !isMac): _openCommandPalette,
        SingleActivator(LogicalKeyboardKey.keyN,
            meta: isMac, control: !isMac): () {
          setState(() => _showingInbox = false);
          chatNotifier.createNewSession();
        },
        SingleActivator(LogicalKeyboardKey.keyB,
            meta: isMac, control: !isMac): () {
          setState(() => _sidebarOpen = !_sidebarOpen);
        },
        if (TerminalPanel.isSupported)
          SingleActivator(LogicalKeyboardKey.keyJ,
              meta: isMac, control: !isMac): _toggleTerminal,
        SingleActivator(LogicalKeyboardKey.keyE,
            meta: isMac, control: !isMac): _toggleCanvas,
        SingleActivator(LogicalKeyboardKey.comma,
            meta: isMac, control: !isMac): () => showSettingsDialog(context),
      },
      child: DropTarget(
        onDragEntered: (_) => setState(() => _isDraggingFiles = true),
        onDragExited: (_) => setState(() => _isDraggingFiles = false),
        onDragDone: (details) async {
          setState(() => _isDraggingFiles = false);
          await _attachPaths(details.files.map((f) => f.path));
        },
        child: Scaffold(
          drawer: isCompact
              ? Drawer(width: 280, child: buildSidebar(inDrawer: true))
              : null,
          body: SafeArea(
            top: isCompact,
            bottom: isCompact,
            child: Stack(
              children: [
                Row(
                  children: [
                    if (!isCompact && _sidebarOpen) ...[
                      buildSidebar(),
                      _ResizeHandle(
                        onDragDelta: (dx) {
                          setState(() {
                            _sidebarWidth =
                                (_sidebarWidth + dx).clamp(200.0, 440.0);
                          });
                        },
                      ),
                    ],

            // Main area: Approvals Inbox, Automations, Full-screen mobile Preview, or Chat
            Expanded(
              child: _showingInbox
                  ? const ApprovalsInboxView()
                  : _showingSkills
                      ? SkillsView(
                          onClose: () {
                            setState(() {
                              _showingSkills = false;
                            });
                          },
                        )
                  : _showingAutomations
                      ? AutomationsView(
                          onOpenSession: (agentName, sessionId) async {
                            setState(() {
                              _showingAutomations = false;
                              _showingInbox = false;
                            });
                            final target = chat.agents
                                .where((a) => a.name == agentName)
                                .firstOrNull;
                            if (target != null &&
                                chat.selectedAgent?.name != target.name) {
                              await chatNotifier.selectAgent(target);
                            }
                            await chatNotifier.openSession(sessionId);
                          },
                        )
                      : (isCompact && chat.activePreview != null)
                      ? DocumentPreviewPanel(
                          request: chat.activePreview!,
                          onClose: chatNotifier.closePreview,
                          onSaveBytes: chat.activePreview!.bytes != null
                              ? () => _savePreviewBytes(chat.activePreview!)
                              : null,
                        )
                      : Column(
              children: [
                // Minimal top bar
                Container(
                  height: 54,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: mate.bgPage,
                    border: Border(
                      bottom: BorderSide(color: mate.border),
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, barConstraints) {
                      final barWidth = barConstraints.maxWidth;
                      final isTightBar = barWidth < 600;
                      final showTitleText = barWidth >= 430;
                      final leftChrome =
                          ((isCompact || !_sidebarOpen) ? 46.0 : 0.0) +
                              (chat.selectedAgent != null ? 36.0 : 0.0) +
                              (showTitleText ? 76.0 : 0.0);
                      final maxActionsWidth =
                          (barWidth - leftChrome - 8).clamp(80.0, barWidth);

                      return Row(
                        children: [
                          if (isCompact) ...[
                            Builder(
                              builder: (ctx) => IconButton(
                                tooltip: 'Open menu',
                                icon: const Icon(Icons.menu, size: 20),
                                onPressed: () =>
                                    Scaffold.of(ctx).openDrawer(),
                              ),
                            ),
                            const SizedBox(width: 4),
                          ] else if (!_sidebarOpen) ...[
                            IconButton(
                              tooltip: 'Open sidebar',
                              icon: const Icon(Icons.menu, size: 20),
                              onPressed: () =>
                                  setState(() => _sidebarOpen = true),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (chat.selectedAgent != null) ...[
                            Tooltip(
                              message: chat.selectedAgent!.name,
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: mate.accentSoft,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  Icons.auto_awesome,
                                  size: 14,
                                  color: mate.accent,
                                ),
                              ),
                            ),
                            if (showTitleText) const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: showTitleText
                                ? Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          chat.selectedAgent?.name ??
                                              'Select an agent',
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: mate.textPrimary,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (chat.selectedSession != null) ...[
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8),
                                          child: Text(
                                            '/',
                                            style: TextStyle(
                                                color: mate.textTertiary),
                                          ),
                                        ),
                                        Flexible(
                                          child: Text(
                                            chat.selectedSession!.title,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                              color: mate.textSecondary,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ],
                                  )
                                : const SizedBox.shrink(),
                          ),
                          const SizedBox(width: 4),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: maxActionsWidth,
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip:
                                        'Command Palette (${isMac ? '⌘K' : 'Ctrl+K'})',
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(Icons.search_rounded,
                                        size: 18),
                                    onPressed: _openCommandPalette,
                                  ),
                                  if (!isCompact) ...[
                                    ContextRingButton(
                                      snapshot: contextSnapshot,
                                      isActive: _showingContextInspector,
                                      onPressed: () {
                                        setState(() {
                                          _showingContextInspector =
                                              !_showingContextInspector;
                                          if (_showingContextInspector) {
                                            _showingBrowser = false;
                                            _showingFileExplorer = false;
                                            _showingArtifactsGallery = false;
                                            _showingTerminal = false;
                                            _showingCanvas = false;
                                            _showingChanges = false;
                                            chatNotifier.closePreview();
                                          }
                                        });
                                      },
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  if (EmbeddedBrowserPanel.isSupported)
                                    IconButton(
                                      tooltip: 'Embedded Browser',
                                      constraints: const BoxConstraints.tightFor(
                                        width: 32,
                                        height: 32,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: Icon(
                                        Icons.language_rounded,
                                        size: 18,
                                        color: _showingBrowser
                                            ? mate.accent
                                            : mate.textSecondary,
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          _showingBrowser = !_showingBrowser;
                                          if (_showingBrowser) {
                                            if (_browserUrl.isEmpty &&
                                                auth.serverUrl.isNotEmpty) {
                                              _browserUrl = auth.serverUrl;
                                            }
                                            _showingFileExplorer = false;
                                            _showingArtifactsGallery = false;
                                            _showingTerminal = false;
                                            _showingCanvas = false;
                                            _showingContextInspector = false;
                                            _showingChanges = false;
                                            chatNotifier.closePreview();
                                          }
                                        });
                                      },
                                    ),
                                  if (chat.sessionArtifacts.isNotEmpty)
                                    IconButton(
                                      tooltip:
                                          'Artifacts Gallery (${chat.sessionArtifacts.length})',
                                      constraints: const BoxConstraints.tightFor(
                                        width: 32,
                                        height: 32,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: Badge(
                                        label: Text(
                                            '${chat.sessionArtifacts.length}'),
                                        child: Icon(
                                          Icons.collections_bookmark_outlined,
                                          size: 18,
                                          color: _showingArtifactsGallery
                                              ? mate.accent
                                              : mate.textSecondary,
                                        ),
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          _showingArtifactsGallery =
                                              !_showingArtifactsGallery;
                                          if (_showingArtifactsGallery) {
                                            _showingBrowser = false;
                                            _showingFileExplorer = false;
                                            _showingTerminal = false;
                                            _showingCanvas = false;
                                            _showingContextInspector = false;
                                            _showingChanges = false;
                                            chatNotifier.closePreview();
                                          }
                                        });
                                      },
                                    ),
                                  if (!isCompact &&
                                      (localTools.allowedFolders.isNotEmpty ||
                                          FileDiffStore.instance.count > 0))
                                    IconButton(
                                      tooltip:
                                          'Changes & Git (${FileDiffStore.instance.count})',
                                      constraints: const BoxConstraints.tightFor(
                                        width: 32,
                                        height: 32,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: FileDiffStore.instance.count > 0
                                          ? Badge(
                                              label: Text(
                                                '${FileDiffStore.instance.count}',
                                              ),
                                              child: Icon(
                                                Icons.difference_outlined,
                                                size: 18,
                                                color: _showingChanges
                                                    ? mate.accent
                                                    : mate.textSecondary,
                                              ),
                                            )
                                          : Icon(
                                              Icons.difference_outlined,
                                              size: 18,
                                              color: _showingChanges
                                                  ? mate.accent
                                                  : mate.textSecondary,
                                            ),
                                      onPressed: () {
                                        setState(() {
                                          _showingChanges = !_showingChanges;
                                          if (_showingChanges) {
                                            _showingBrowser = false;
                                            _showingFileExplorer = false;
                                            _showingArtifactsGallery = false;
                                            _showingTerminal = false;
                                            _showingCanvas = false;
                                            _showingContextInspector = false;
                                            chatNotifier.closePreview();
                                          }
                                        });
                                      },
                                    ),
                                  if (PlatformCapabilities.supportsLocalTools &&
                                      localTools.allowedFolders.isNotEmpty)
                                    IconButton(
                                      tooltip: 'File Explorer',
                                      constraints: const BoxConstraints.tightFor(
                                        width: 32,
                                        height: 32,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: Icon(
                                        Icons.folder_open_rounded,
                                        size: 18,
                                        color: _showingFileExplorer
                                            ? mate.accent
                                            : mate.textSecondary,
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          _showingFileExplorer =
                                              !_showingFileExplorer;
                                          if (_showingFileExplorer) {
                                            _showingBrowser = false;
                                            _showingArtifactsGallery = false;
                                            _showingTerminal = false;
                                            _showingCanvas = false;
                                            _showingContextInspector = false;
                                            _showingChanges = false;
                                            chatNotifier.closePreview();
                                          }
                                        });
                                      },
                                    ),
                                  if (!isCompact)
                                    IconButton(
                                      tooltip:
                                          'Canvas & Live Preview (${isMac ? '⌘E' : 'Ctrl+E'})',
                                      constraints: const BoxConstraints.tightFor(
                                        width: 32,
                                        height: 32,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: Icon(
                                        Icons.draw_rounded,
                                        size: 18,
                                        color: _showingCanvas
                                            ? mate.accent
                                            : mate.textSecondary,
                                      ),
                                      onPressed: _toggleCanvas,
                                    ),
                                  if (TerminalPanel.isSupported && !isCompact)
                                    IconButton(
                                      tooltip:
                                          'Terminal (${isMac ? '⌘J' : 'Ctrl+J'})',
                                      constraints: const BoxConstraints.tightFor(
                                        width: 32,
                                        height: 32,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: terminalState.unreadAgentCount > 0 &&
                                              !_showingTerminal
                                          ? Badge(
                                              label: Text(
                                                '${terminalState.unreadAgentCount}',
                                              ),
                                              child: Icon(
                                                Icons.terminal_rounded,
                                                size: 18,
                                                color: mate.textSecondary,
                                              ),
                                            )
                                          : Icon(
                                              Icons.terminal_rounded,
                                              size: 18,
                                              color: _showingTerminal
                                                  ? mate.accent
                                                  : mate.textSecondary,
                                            ),
                                      onPressed: _toggleTerminal,
                                    ),
                                  if (PlatformCapabilities.supportsLocalTools &&
                                      !isCompact) ...[
                                    if (localTools.enabled) ...[
                                      Tooltip(
                                        message: localTools.isTurbo
                                            ? 'Turbo mode ON (auto-approve local tools). Click to switch to Ask mode.'
                                            : 'Ask mode (confirm each local tool). Click to switch to Turbo mode.',
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          onTap: () => ref
                                              .read(localToolsProvider.notifier)
                                              .setApprovalMode(
                                                localTools.isTurbo
                                                    ? ToolApprovalMode.ask
                                                    : ToolApprovalMode.turbo,
                                              ),
                                          child: Container(
                                            padding: EdgeInsets.symmetric(
                                              horizontal: isTightBar ? 7 : 9,
                                              vertical: 5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: localTools.isTurbo
                                                  ? Colors.amber.shade700
                                                      .withValues(alpha: 0.16)
                                                  : mate.bgSurface2,
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                              border: Border.all(
                                                color: localTools.isTurbo
                                                    ? Colors.amber.shade700
                                                    : mate.border,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  localTools.isTurbo
                                                      ? Icons.bolt_rounded
                                                      : Icons.shield_outlined,
                                                  size: 13,
                                                  color: localTools.isTurbo
                                                      ? Colors.amber.shade700
                                                      : mate.textSecondary,
                                                ),
                                                if (!isTightBar) ...[
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    localTools.isTurbo
                                                        ? 'Turbo'
                                                        : 'Ask',
                                                    style: theme
                                                        .textTheme.labelSmall
                                                        ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: localTools.isTurbo
                                                          ? Colors
                                                              .amber.shade700
                                                          : mate.textSecondary,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Tooltip(
                                      message:
                                          'Configure allowed folders, local MCP servers, and client_tools',
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(20),
                                        onTap: () =>
                                            showLocalToolsDialog(context),
                                        child: Container(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: isTightBar ? 8 : 10,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: localTools.enabled
                                                ? mate.accentSoft
                                                : mate.bgSurface2,
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            border: Border.all(
                                              color: localTools.enabled
                                                  ? mate.accent
                                                  : mate.border,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.build_outlined,
                                                size: 13,
                                                color: localTools.enabled
                                                    ? mate.accent
                                                    : mate.textSecondary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                isTightBar
                                                    ? (localTools.enabled
                                                        ? '${localTools.activeTools.length}'
                                                        : '')
                                                    : (localTools.enabled
                                                        ? 'Local tools (${localTools.activeTools.length})'
                                                        : 'Local tools'),
                                                style: theme
                                                    .textTheme.labelSmall
                                                    ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: localTools.enabled
                                                      ? mate.accent
                                                      : mate.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  IconButton(
                                    tooltip: 'Sync session with server',
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(Icons.sync, size: 18),
                                    onPressed: chat.selectedSession == null
                                        ? null
                                        : chatNotifier.refreshActiveSession,
                                  ),
                                  IconButton(
                                    tooltip: 'Help & Quick Start',
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: Icon(
                                      Icons.help_outline_rounded,
                                      size: 18,
                                      color: mate.textSecondary,
                                    ),
                                    onPressed: () => showHelpDialog(
                                      context,
                                      onTryPrompt: _tryHelpPrompt,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),

                if (updateState.hasVisibleUpdate)
                  Container(
                    width: double.infinity,
                    color: mate.accentSoft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.system_update_alt_rounded,
                              size: 16,
                              color: mate.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                updateState.isBusyUpdating
                                    ? updateState.progressLabel
                                    : updateState.errorMessage != null
                                        ? updateState.errorMessage!
                                        : updateState.statusMessage != null
                                            ? updateState.statusMessage!
                                            : 'MATE Workroom v${updateState.availableUpdate!.latestVersion} is available.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: updateState.errorMessage != null
                                      ? mate.danger
                                      : mate.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (!updateState.isBusyUpdating) ...[
                              FilledButton.tonal(
                                onPressed: () {
                                  final upd = updateState.availableUpdate!;
                                  if (upd.canAutoInstall) {
                                    ref
                                        .read(updateCheckerProvider.notifier)
                                        .downloadAndInstallUpdate();
                                  } else {
                                    final uri = Uri.tryParse(upd.releaseUrl);
                                    if (uri != null) {
                                      launchUrl(
                                        uri,
                                        mode: LaunchMode.externalApplication,
                                      );
                                    }
                                  }
                                },
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  updateState.availableUpdate!.canAutoInstall
                                      ? 'Update & Restart'
                                      : 'Download',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: 'Open release on GitHub',
                                constraints: const BoxConstraints.tightFor(
                                  width: 24,
                                  height: 24,
                                ),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  Icons.open_in_new_rounded,
                                  size: 14,
                                  color: mate.textSecondary,
                                ),
                                onPressed: () {
                                  final uri = Uri.tryParse(
                                    updateState.availableUpdate!.releaseUrl,
                                  );
                                  if (uri != null) {
                                    launchUrl(
                                      uri,
                                      mode: LaunchMode.externalApplication,
                                    );
                                  }
                                },
                              ),
                              IconButton(
                                tooltip: 'Dismiss',
                                constraints: const BoxConstraints.tightFor(
                                  width: 24,
                                  height: 24,
                                ),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 15,
                                  color: mate.textSecondary,
                                ),
                                onPressed: ref
                                    .read(updateCheckerProvider.notifier)
                                    .dismissBanner,
                              ),
                            ],
                          ],
                        ),
                        if (updateState.isBusyUpdating) ...[
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: updateState.isInstalling
                                  ? null
                                  : updateState.downloadProgress,
                              minHeight: 4,
                              backgroundColor:
                                  mate.border.withValues(alpha: 0.5),
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(mate.accent),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (chat.errorMessage != null)
                  Container(
                    width: double.infinity,
                    color: mate.dangerSoft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 16,
                          color: mate.danger,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            chat.errorMessage!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: mate.danger,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (chat.lastFailedMessage != null &&
                            !chat.isStreaming) ...[
                          const SizedBox(width: 10),
                          TextButton.icon(
                            onPressed: chatNotifier.retryLastMessage,
                            style: TextButton.styleFrom(
                              foregroundColor: mate.danger,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(Icons.refresh_rounded, size: 15),
                            label: const Text('Retry'),
                          ),
                        ],
                        IconButton(
                          tooltip: 'Dismiss',
                          constraints: const BoxConstraints.tightFor(
                            width: 26,
                            height: 26,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.close_rounded,
                            size: 15,
                            color: mate.danger,
                          ),
                          onPressed: chatNotifier.clearError,
                        ),
                      ],
                    ),
                  ),

                // Messages, Loading Session, or Welcome state
                if (chat.isLoadingSession)
                  LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                    color: mate.accent,
                  ),
                Expanded(
                  child: chat.isLoadingSession
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: mate.accent,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Loading session…',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mate.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        )
                      : chat.visibleMessages.isEmpty
                          ? _EmptyConversationState(
                          agent: chat.selectedAgent,
                          onPromptTap: (prompt) => _send(prompt),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                          itemCount: chat.visibleMessages.length,
                          itemBuilder: (context, index) {
                            final msg = chat.visibleMessages[index];
                            return Center(
                              child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 760),
                                child: _MessageRow(
                                  message: msg,
                                  rootAgentName: chat.selectedAgent?.name,
                                  allowedFolders: localTools.allowedFolders,
                                  onArtifactTap: _openArtifact,
                                  onLocalFileTap: (filePath) {
                                    setState(() {
                                      _showingFileExplorer = false;
                                      _showingBrowser = false;
                                      _previewOpenedFromExplorer = false;
                                    });
                                    chatNotifier.openPreview(
                                      DocumentPreviewRequest(
                                        title: p.basename(filePath),
                                        filePath: filePath,
                                      ),
                                    );
                                  },
                                  onOpenWebUrl: (url) {
                                    if (EmbeddedBrowserPanel.isSupported &&
                                        !isCompact) {
                                      chatNotifier.closePreview();
                                      setState(() {
                                        _showingFileExplorer = false;
                                        _showingArtifactsGallery = false;
                                        _showingTerminal = false;
                                        _showingCanvas = false;
                                        _showingContextInspector = false;
                                        _showingChanges = false;
                                        _browserUrl = url;
                                        _showingBrowser = true;
                                      });
                                    } else {
                                      final uri = Uri.tryParse(url);
                                      if (uri != null) {
                                        launchUrl(
                                          uri,
                                          mode: LaunchMode.externalApplication,
                                        );
                                      }
                                    }
                                  },
                                  onPreviewHtml: (lang, code) {
                                    _openInCanvas(lang, code);
                                  },
                                  onOpenCanvas: _openInCanvas,
                                  onRunInTerminal: TerminalPanel.isSupported
                                      ? _runInTerminal
                                      : null,
                                  onFeedback: (msgId, rating) =>
                                      chatNotifier.submitFeedback(
                                    messageId: msgId,
                                    rating: rating,
                                  ),
                                  onDecideInlineApproval: (callId, confirmed) =>
                                      chatNotifier.decideInlineApproval(
                                    callId: callId,
                                    confirmed: confirmed,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),

                // Floating rounded composer
                Padding(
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
                            if (_mentionMatches.isNotEmpty) ...[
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
                                    for (var i = 0;
                                        i < _mentionMatches.length;
                                        i++)
                                      InkWell(
                                        onTap: () =>
                                            _insertMention(_mentionMatches[i]),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          color: i == _mentionSelectedIndex
                                              ? mate.accentSoft
                                              : Colors.transparent,
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.description_outlined,
                                                size: 14,
                                                color:
                                                    i == _mentionSelectedIndex
                                                        ? mate.accent
                                                        : mate.textSecondary,
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                p.basename(_mentionMatches[i]),
                                                style: theme
                                                    .textTheme.labelMedium
                                                    ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: mate.textPrimary,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  p.dirname(_mentionMatches[i]),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme.labelSmall
                                                      ?.copyWith(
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
                                    for (var i = 0;
                                        i < chat.pendingAttachments.length;
                                        i++)
                                      Chip(
                                        avatar: chat.pendingAttachments[i].isImage
                                            ? ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                                child: Image.memory(
                                                  chat.pendingAttachments[i]
                                                      .bytes,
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
                                        onDeleted: () => chatNotifier
                                            .removeAttachmentAt(i),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            CallbackShortcuts(
                              bindings: {
                                const SingleActivator(LogicalKeyboardKey.enter):
                                    () {
                                  if (_mentionMatches.isNotEmpty) {
                                    _insertMention(
                                      _mentionMatches[_mentionSelectedIndex],
                                    );
                                  } else {
                                    _send();
                                  }
                                },
                                const SingleActivator(LogicalKeyboardKey.tab):
                                    () {
                                  if (_mentionMatches.isNotEmpty) {
                                    _insertMention(
                                      _mentionMatches[_mentionSelectedIndex],
                                    );
                                  }
                                },
                                const SingleActivator(
                                    LogicalKeyboardKey.escape): () {
                                  if (_mentionMatches.isNotEmpty) {
                                    setState(() {
                                      _mentionMatches = const [];
                                      _mentionStartOffset = -1;
                                    });
                                  }
                                },
                                SingleActivator(
                                  LogicalKeyboardKey.keyV,
                                  meta: isMac,
                                  control: !isMac,
                                ): _handlePasteShortcut,
                              },
                              child: TextField(
                                controller: _inputController,
                                focusNode: _inputFocusNode,
                                enabled: chat.selectedAgent != null &&
                                    !chat.isStreaming &&
                                    !chat.isLoadingSession,
                                onChanged: (val) {
                                  _historyIndex = -1;
                                  chatNotifier.setDraft(val);
                                  _updateMentionSuggestions(val);
                                },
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
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  hintText: chat.selectedAgent == null
                                      ? 'Select an agent to start chatting...'
                                      : 'Message ${chat.selectedAgent!.name}...',
                                  hintStyle: TextStyle(
                                    color: mate.textTertiary,
                                  ),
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
                                  onPressed: chat.selectedAgent == null ||
                                          chat.isStreaming
                                      ? null
                                      : _pickAttachments,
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
                                    onPressed: chat.selectedAgent == null ||
                                            chat.isStreaming
                                        ? null
                                        : _captureScreenshot,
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
                                          onPressed: chatNotifier.stopStreaming,
                                          icon: const Icon(
                                            Icons.stop_rounded,
                                            size: 18,
                                          ),
                                        )
                                      : IconButton.filled(
                                          padding: EdgeInsets.zero,
                                          tooltip: 'Send message',
                                          style: IconButton.styleFrom(
                                            backgroundColor: mate.accent,
                                            foregroundColor: Colors.white,
                                            disabledBackgroundColor:
                                                mate.bgSurface2,
                                            disabledForegroundColor:
                                                mate.textTertiary,
                                          ),
                                          onPressed: chat.selectedAgent == null
                                              ? null
                                              : _send,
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
                ),
              ],
            ),
          ),

          if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              chat.activePreview != null) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(280.0, 760.0);
                });
              },
            ),
            DocumentPreviewPanel(
              width: _rightPanelWidth,
              request: chat.activePreview!,
              onBack: (_previewOpenedFromExplorer ||
                      (PlatformCapabilities.supportsLocalTools &&
                          localTools.allowedFolders.isNotEmpty))
                  ? () {
                      chatNotifier.closePreview();
                      setState(() {
                        _previewOpenedFromExplorer = false;
                        _showingFileExplorer = true;
                      });
                    }
                  : null,
              onClose: () {
                setState(() => _previewOpenedFromExplorer = false);
                chatNotifier.closePreview();
              },
              onSaveBytes: chat.activePreview!.bytes != null
                  ? () => _savePreviewBytes(chat.activePreview!)
                  : null,
            ),
          ] else if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              _showingFileExplorer &&
              PlatformCapabilities.supportsLocalTools) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(260.0, 680.0);
                });
              },
            ),
            FileExplorerPanel(
              width: _rightPanelWidth,
              allowedFolders: localTools.allowedFolders,
              onPreviewFile: (filePath) {
                setState(() {
                  _showingFileExplorer = false;
                  _previewOpenedFromExplorer = true;
                });
                chatNotifier.openPreview(
                  DocumentPreviewRequest(
                    title: p.basename(filePath),
                    filePath: filePath,
                  ),
                );
              },
              onInsertPath: (filePath) {
                final prefix = _inputController.text.isEmpty ||
                        _inputController.text.endsWith(' ')
                    ? ''
                    : ' ';
                _inputController.text =
                    '${_inputController.text}$prefix$filePath ';
                _inputFocusNode.requestFocus();
              },
              onClose: () => setState(() => _showingFileExplorer = false),
            ),
          ] else if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              _showingBrowser) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(320.0, 900.0);
                });
              },
            ),
            EmbeddedBrowserPanel(
              width: _rightPanelWidth,
              initialUrl: _browserUrl,
              onSendUrlToChat: (url) {
                final prefix = _inputController.text.isEmpty ||
                        _inputController.text.endsWith(' ')
                    ? ''
                    : ' ';
                _inputController.text = '${_inputController.text}$prefix$url ';
                _inputFocusNode.requestFocus();
              },
              onClose: () => setState(() => _showingBrowser = false),
            ),
          ] else if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              _showingArtifactsGallery) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(300.0, 760.0);
                });
              },
            ),
            ArtifactsGalleryPanel(
              width: _rightPanelWidth,
              artifacts: chat.sessionArtifacts,
              onOpenArtifact: (art) {
                setState(() => _showingArtifactsGallery = false);
                _openArtifact(art);
              },
              onClose: () => setState(() => _showingArtifactsGallery = false),
            ),
          ] else if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              _showingTerminal &&
              TerminalPanel.isSupported) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(300.0, 900.0);
                });
              },
            ),
            TerminalPanel(
              width: _rightPanelWidth,
              allowedFolders: localTools.allowedFolders,
              onSendToChat: (snippet) {
                final prefix = _inputController.text.isEmpty ? '' : '\n';
                _inputController.text =
                    '${_inputController.text}$prefix$snippet\n';
                _inputFocusNode.requestFocus();
              },
              onClose: () => setState(() => _showingTerminal = false),
            ),
          ] else if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              _showingCanvas) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(340.0, 960.0);
                });
              },
            ),
            CanvasPanel(
              width: _rightPanelWidth,
              document: _canvasDocument,
              onSendToChat: (snippet) {
                final prefix = _inputController.text.isEmpty ? '' : '\n';
                _inputController.text =
                    '${_inputController.text}$prefix$snippet\n';
                _inputFocusNode.requestFocus();
              },
              onRunInTerminal: TerminalPanel.isSupported ? _runInTerminal : null,
              onClose: () => setState(() => _showingCanvas = false),
            ),
          ] else if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              _showingContextInspector) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(340.0, 760.0);
                });
              },
            ),
            ContextInspectorPanel(
              width: _rightPanelWidth.clamp(
                300.0,
                (MediaQuery.sizeOf(context).width -
                        (_sidebarOpen ? _sidebarWidth : 0) -
                        320.0)
                    .clamp(300.0, 760.0),
              ),
              snapshot: contextSnapshot,
              onClose: () => setState(() => _showingContextInspector = false),
            ),
          ] else if (!isCompact &&
              !_showingInbox &&
              !_showingAutomations &&
              !_showingSkills &&
              _showingChanges) ...[
            _ResizeHandle(
              onDragDelta: (dx) {
                setState(() {
                  _rightPanelWidth =
                      (_rightPanelWidth - dx).clamp(320.0, 760.0);
                });
              },
            ),
            ChangesPanel(
              width: _rightPanelWidth.clamp(
                300.0,
                (MediaQuery.sizeOf(context).width -
                        (_sidebarOpen ? _sidebarWidth : 0) -
                        320.0)
                    .clamp(300.0, 760.0),
              ),
              allowedFolders: localTools.allowedFolders,
              onOpenFileDiff: (filePath, {bool showDiff = true}) {
                setState(() {
                  _showingChanges = false;
                  _previewOpenedFromExplorer = false;
                });
                chatNotifier.openPreview(
                  DocumentPreviewRequest(
                    title: p.basename(filePath),
                    filePath: filePath,
                    initialShowDiff: showDiff,
                    revision: DateTime.now().microsecondsSinceEpoch,
                  ),
                );
              },
              onClose: () => setState(() => _showingChanges = false),
            ),
          ],
                  ],
                ),
                if (_isDraggingFiles)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        color: mate.accent.withValues(alpha: 0.12),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 16,
                            ),
                            decoration: BoxDecoration(
                              color: mate.bgSurface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: mate.accent, width: 2),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.upload_file_rounded,
                                    color: mate.accent),
                                const SizedBox(width: 10),
                                Text(
                                  'Drop files to attach to message',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: mate.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({
    required this.width,
    required this.auth,
    required this.chat,
    required this.showingInbox,
    required this.showingAutomations,
    required this.showingSkills,
    required this.pendingApprovalsCount,
    required this.activeAutomationsCount,
    required this.allowedFolders,
    required this.onPickProjectFolder,
    required this.onSelectPrimaryFolder,
    required this.unreadSessionIds,
    required this.onCollapse,
    required this.onOpenInbox,
    required this.onOpenAutomations,
    required this.onOpenSkills,
    required this.onOpenSettings,
    required this.onRefresh,
    this.onCreateAgent,
    this.onEditAgent,
    required this.onSelectAgent,
    required this.onNewChat,
    required this.onOpenSession,
    required this.onDeleteSession,
  });

  final double width;
  final AuthState auth;
  final ChatState chat;
  final bool showingInbox;
  final bool showingAutomations;
  final bool showingSkills;
  final int pendingApprovalsCount;
  final int activeAutomationsCount;
  final List<String> allowedFolders;
  final VoidCallback onPickProjectFolder;
  final ValueChanged<String> onSelectPrimaryFolder;
  final Set<String> unreadSessionIds;
  final VoidCallback onCollapse;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenAutomations;
  final VoidCallback onOpenSkills;
  final VoidCallback onOpenSettings;
  final VoidCallback onRefresh;
  final VoidCallback? onCreateAgent;
  final ValueChanged<AgentInfo>? onEditAgent;
  final ValueChanged<AgentInfo> onSelectAgent;
  final VoidCallback onNewChat;
  final ValueChanged<String> onOpenSession;
  final ValueChanged<String> onDeleteSession;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  static const double _agentItemExtent = 54;

  final _searchController = TextEditingController();
  final _agentsScrollController = ScrollController();
  String _query = '';
  String? _lastScrolledAgent;
  bool _agentsExpanded = true;
  bool _sessionsExpanded = true;

  @override
  void initState() {
    super.initState();
    _scheduleScrollToSelectedAgent();
  }

  @override
  void didUpdateWidget(covariant _Sidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selectedName = widget.chat.selectedAgent?.name;
    if (selectedName != null &&
        (selectedName != _lastScrolledAgent ||
            widget.chat.agents.length != oldWidget.chat.agents.length)) {
      _scheduleScrollToSelectedAgent();
    }
  }

  void _scheduleScrollToSelectedAgent() {
    final selectedName = widget.chat.selectedAgent?.name;
    if (selectedName == null || _query.trim().isNotEmpty) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_agentsScrollController.hasClients) return;
      final index =
          widget.chat.agents.indexWhere((a) => a.name == selectedName);
      if (index < 0) return;

      final position = _agentsScrollController.position;
      final target = (index * _agentItemExtent) -
          (position.viewportDimension / 2) +
          (_agentItemExtent / 2);
      final clamped = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _agentsScrollController.jumpTo(clamped);
      _lastScrolledAgent = selectedName;
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _agentsScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    final chat = widget.chat;
    final mate = context.mate;
    final theme = Theme.of(context);

    final trimmedQuery = _query.trim().toLowerCase();
    final visibleAgents = trimmedQuery.isEmpty
        ? chat.agents
        : chat.agents.where((a) {
            return a.name.toLowerCase().contains(trimmedQuery) ||
                a.description.toLowerCase().contains(trimmedQuery);
          }).toList(growable: false);

    // Material ancestor ensures all InkWell ripples paint cleanly without
    // DecoratedBox background assertions.
    return SizedBox(
      width: widget.width,
      child: Material(
        color: mate.bgSurface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: mate.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Brand header
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.asset(
                        'assets/icons/mate_icon.png',
                        width: 26,
                        height: 26,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'MATE',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                          color: mate.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh, size: 17),
                      onPressed: widget.onRefresh,
                    ),
                    IconButton(
                      tooltip: 'Collapse sidebar',
                      icon: const Icon(Icons.view_sidebar_outlined, size: 18),
                      onPressed: widget.onCollapse,
                    ),
                  ],
                ),
              ),

              // New chat button + Approvals Inbox
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton.icon(
                      onPressed:
                          chat.selectedAgent == null ? null : widget.onNewChat,
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        backgroundColor: mate.bgSurface2,
                        side: BorderSide(color: mate.border),
                      ),
                      icon:
                          Icon(Icons.add_rounded, size: 18, color: mate.accent),
                      label: Text(
                        'New chat',
                        style: TextStyle(
                          color: mate.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    _SidebarItem(
                      icon: Icons.inbox_outlined,
                      label: 'Approvals Inbox',
                      selected: widget.showingInbox,
                      onTap: widget.onOpenInbox,
                      trailing: widget.pendingApprovalsCount > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: mate.accent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${widget.pendingApprovalsCount}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            )
                          : null,
                    ),
                    _SidebarItem(
                      icon: Icons.schedule_rounded,
                      label: 'Automations',
                      selected: widget.showingAutomations,
                      onTap: widget.onOpenAutomations,
                      trailing: widget.activeAutomationsCount > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: mate.bgSurface2,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: mate.border),
                              ),
                              child: Text(
                                '${widget.activeAutomationsCount}',
                                style: TextStyle(
                                  color: mate.textSecondary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : null,
                    ),
                    _SidebarItem(
                      icon: Icons.auto_stories_outlined,
                      label: 'Skills',
                      selected: widget.showingSkills,
                      onTap: widget.onOpenSkills,
                    ),
                    if (PlatformCapabilities.supportsLocalTools)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: mate.bgSurface2,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: mate.border),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.folder_special_outlined,
                                size: 14,
                                color: widget.allowedFolders.isNotEmpty
                                    ? mate.accent
                                    : mate.textTertiary,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: widget.allowedFolders.length > 1
                                    ? PopupMenuButton<String>(
                                        tooltip: 'Switch active project folder',
                                        padding: EdgeInsets.zero,
                                        onSelected:
                                            widget.onSelectPrimaryFolder,
                                        itemBuilder: (ctx) => [
                                          for (final f in widget.allowedFolders)
                                            PopupMenuItem(
                                              value: f,
                                              child: Text(
                                                p.basename(f),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                        ],
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                p.basename(
                                                  widget.allowedFolders.first,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme.labelSmall
                                                    ?.copyWith(
                                                  color: mate.textPrimary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            Icon(
                                              Icons.unfold_more_rounded,
                                              size: 14,
                                              color: mate.textTertiary,
                                            ),
                                          ],
                                        ),
                                      )
                                    : InkWell(
                                        onTap: widget.onPickProjectFolder,
                                        child: Text(
                                          widget.allowedFolders.isNotEmpty
                                              ? p.basename(
                                                  widget.allowedFolders.first,
                                                )
                                              : 'Open project folder…',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            color: widget
                                                    .allowedFolders.isNotEmpty
                                                ? mate.textPrimary
                                                : mate.textTertiary,
                                            fontWeight: widget
                                                    .allowedFolders.isNotEmpty
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                              ),
                              IconButton(
                                tooltip: 'Add / switch project folder',
                                constraints: const BoxConstraints.tightFor(
                                  width: 22,
                                  height: 22,
                                ),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  Icons.add_rounded,
                                  size: 14,
                                  color: mate.textSecondary,
                                ),
                                onPressed: widget.onPickProjectFolder,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Agents section (collapsible, dynamically sized)
              InkWell(
                onTap: () => setState(() => _agentsExpanded = !_agentsExpanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  child: Row(
                    children: [
                      Icon(
                        _agentsExpanded
                            ? Icons.expand_more_rounded
                            : Icons.chevron_right_rounded,
                        size: 16,
                        color: mate.textTertiary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'AGENTS',
                        style: theme.textTheme.labelSmall?.copyWith(
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w700,
                          color: mate.textTertiary,
                        ),
                      ),
                      if (!_agentsExpanded && chat.selectedAgent != null) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            chat.selectedAgent!.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ] else
                        const Spacer(),
                      if (chat.agents.isNotEmpty)
                        Text(
                          trimmedQuery.isEmpty
                              ? '${chat.agents.length}'
                              : '${visibleAgents.length}/${chat.agents.length}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textTertiary,
                          ),
                        ),
                      if (widget.onCreateAgent != null) ...[
                        const SizedBox(width: 4),
                        Tooltip(
                          message: 'Create new agent (with AI helper)',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: widget.onCreateAgent,
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(
                                Icons.add_rounded,
                                size: 16,
                                color: mate.accent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_agentsExpanded) ...[
                if (chat.agents.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mate.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Filter agents...',
                          hintStyle: theme.textTheme.bodySmall?.copyWith(
                            color: mate.textTertiary,
                          ),
                          filled: true,
                          fillColor: mate.bgSurface2,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 15,
                            color: mate.textTertiary,
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear filter',
                                  padding: EdgeInsets.zero,
                                  iconSize: 14,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    color: mate.textTertiary,
                                  ),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _query = '');
                                  },
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9),
                            borderSide: BorderSide(color: mate.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9),
                            borderSide: BorderSide(color: mate.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9),
                            borderSide: BorderSide(color: mate.accent),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (chat.isLoadingPalette)
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (chat.agents.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      'No runnable agents available.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textSecondary,
                      ),
                    ),
                  )
                else if (visibleAgents.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      'No agents match "$_query".',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mate.textTertiary,
                      ),
                    ),
                  )
                else
                  Flexible(
                    flex: _sessionsExpanded ? 4 : 1,
                    fit: _sessionsExpanded ? FlexFit.loose : FlexFit.tight,
                    child: ListView.builder(
                      controller: _agentsScrollController,
                      itemExtent: _agentItemExtent,
                      shrinkWrap: _sessionsExpanded,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: visibleAgents.length,
                      itemBuilder: (context, index) {
                        final agent = visibleAgents[index];
                        final selected = chat.selectedAgent?.name == agent.name;
                        return _SidebarItem(
                          icon: Icons.auto_awesome,
                          label: agent.name,
                          subtitle: agent.description,
                          selected: selected,
                          onTap: () => widget.onSelectAgent(agent),
                          trailing: (selected && widget.onEditAgent != null)
                              ? IconButton(
                                  tooltip: 'Edit agent',
                                  iconSize: 15,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 26,
                                    height: 26,
                                  ),
                                  padding: EdgeInsets.zero,
                                  icon: Icon(
                                    Icons.tune_rounded,
                                    color: mate.textTertiary,
                                  ),
                                  onPressed: () => widget.onEditAgent!(agent),
                                )
                              : null,
                        );
                      },
                    ),
                  ),
              ],

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Divider(height: 1, color: mate.border),
              ),

              // Sessions section (collapsible, dynamically sized)
              InkWell(
                onTap: () =>
                    setState(() => _sessionsExpanded = !_sessionsExpanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  child: Row(
                    children: [
                      Icon(
                        _sessionsExpanded
                            ? Icons.expand_more_rounded
                            : Icons.chevron_right_rounded,
                        size: 16,
                        color: mate.textTertiary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'RECENT CHATS',
                        style: theme.textTheme.labelSmall?.copyWith(
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w700,
                          color: mate.textTertiary,
                        ),
                      ),
                      const Spacer(),
                      if (chat.sessions.isNotEmpty)
                        Text(
                          '${chat.sessions.length}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textTertiary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_sessionsExpanded)
                Expanded(
                  flex: _agentsExpanded ? 5 : 1,
                  child: chat.isLoadingSessions
                      ? const Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : chat.sessions.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Text(
                                'No sessions yet.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mate.textTertiary,
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              itemCount: chat.sessions.length,
                              itemBuilder: (context, index) {
                                final session = chat.sessions[index];
                                final isLoadingThis =
                                    chat.loadingSessionId == session.id;
                                final selected = isLoadingThis ||
                                    (chat.loadingSessionId == null &&
                                        chat.selectedSession?.id == session.id);
                                final isUnread = widget.unreadSessionIds
                                    .contains(session.id);
                                return _SidebarItem(
                                  icon: Icons.chat_bubble_outline_rounded,
                                  label: session.title,
                                  selected: selected,
                                  onTap: () => widget.onOpenSession(session.id),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isLoadingThis)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(right: 6),
                                          child: SizedBox(
                                            width: 13,
                                            height: 13,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.8,
                                              color: mate.accent,
                                            ),
                                          ),
                                        )
                                      else if (isUnread)
                                        Container(
                                          width: 7,
                                          height: 7,
                                          margin:
                                              const EdgeInsets.only(right: 6),
                                          decoration: BoxDecoration(
                                            color: mate.accent,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: 'Delete session',
                                        iconSize: 15,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                          width: 26,
                                          height: 26,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: Icon(
                                          Icons.delete_outline,
                                          color: mate.textTertiary,
                                        ),
                                        onPressed: () =>
                                            widget.onDeleteSession(session.id),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                )
              else if (!_agentsExpanded ||
                  chat.isLoadingPalette ||
                  chat.agents.isEmpty ||
                  visibleAgents.isEmpty)
                const Spacer(),

              // Compact Footer: User + Settings button
              Divider(height: 1, color: mate.border),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: mate.accentSoft,
                      child: Text(
                        (auth.me?.userId.isNotEmpty == true
                                ? auth.me!.userId[0]
                                : 'U')
                            .toUpperCase(),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: mate.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.me?.userId ?? 'Signed in',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: mate.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            auth.activeServer?.name ??
                                (auth.me?.workspaceRole ?? ''),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textTertiary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Settings',
                      iconSize: 18,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: widget.onOpenSettings,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: selected ? mate.accentSoft.withValues(alpha: 0.55) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? mate.accent : mate.textSecondary,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? mate.textPrimary : mate.textSecondary,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textTertiary,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyConversationState extends StatelessWidget {
  const _EmptyConversationState({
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

class _MessageRow extends StatelessWidget {
  const _MessageRow({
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
      final approval = message.inlineApproval!;
      final formattedArgs =
          const JsonEncoder.withIndent('  ').convert(approval.toolArgs);
      final isPending = approval.status == 'pending';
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

    if (message.isToolEvent) {
      final filePath = message.localFilePath;
      final lower = message.text.toLowerCase();
      final isError = lower.contains('blocked/error') || lower.contains('error →');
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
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

    if (message.role == 'user') {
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

    // Assistant message: clean editorial style (Claude / ChatGPT / Gemini)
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

  /// Collects candidate base folders from allowedFolders plus any `/.../`
  /// directory paths mentioned in the message.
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

  /// Turns inline-code local paths or bare filenames (e.g. `Birds_of_Serbia.pdf`)
  /// into clickable `file://` Markdown links when the file exists locally.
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

  /// Extracts existing local file paths (full paths OR bare filenames in
  /// allowed/mentioned folders) and renders clickable Preview chips.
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

    // 1. Absolute paths anywhere in text
    final absRegex = RegExp(
      '(?:file://)?(/[A-Za-z0-9._\\-\\/ ]+\\.$_supportedExtPattern)',
      caseSensitive: false,
    );
    for (final m in absRegex.allMatches(text)) {
      tryAdd(m.group(1));
    }

    // 2. Bare filenames inside backticks or word boundaries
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

class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({required this.onDragDelta});

  final ValueChanged<double> onDragDelta;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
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
