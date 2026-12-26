import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/approval_models.dart';
import '../../core/models/chat_models.dart';
import '../../core/models/server_models.dart';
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
import '../handoffs/handoffs_provider.dart';
import '../handoffs/handoffs_view.dart';
import '../help/help_dialog.dart';
import '../knowledge/local_knowledge_view.dart';
import '../local_tools/file_explorer_panel.dart';
import '../local_tools/local_tools_dialog.dart';
import '../local_tools/local_tools_models.dart';
import '../local_tools/local_tools_provider.dart';
import '../local_tools/project_rules_service.dart';
import '../local_tools/tool_approval_dialog.dart';
import '../memories/memories_view.dart';
import '../notifications/notifications_provider.dart';
import '../servers/server_providers.dart';
import '../settings/settings_dialog.dart';
import '../skills/skills_view.dart';
import '../terminal/terminal_panel.dart';
import '../terminal/terminal_provider.dart';
import 'artifacts_gallery_panel.dart';
import 'changes_panel.dart';
import 'chat_providers.dart';
import 'command_palette_dialog.dart';
import 'context_inspector_models.dart';
import 'context_inspector_panel.dart';
import 'document_preview_panel.dart';
import 'embedded_browser_panel.dart';
import 'file_diff_utils.dart';
import 'widgets/chat_composer.dart';
import 'widgets/chat_empty_state.dart';
import 'widgets/chat_message_row.dart';
import 'widgets/chat_sidebar.dart';
import 'widgets/chat_top_bar.dart';

export 'widgets/chat_message_row.dart' show linkifyMarkdownUrls;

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
  bool _showingHandoffs = false;
  bool _showingAutomations = false;
  bool _showingSkills = false;
  bool _showingMemories = false;
  bool _showingKnowledge = false;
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
  List<AgentSkillInfo> _skillMatches = const [];
  int _skillStartOffset = -1;
  int _skillSelectedIndex = 0;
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

  void _clearPrimaryViews() {
    _showingInbox = false;
    _showingHandoffs = false;
    _showingAutomations = false;
    _showingSkills = false;
    _showingMemories = false;
    _showingKnowledge = false;
  }

  bool get _showingFullView =>
      _showingInbox ||
      _showingHandoffs ||
      _showingAutomations ||
      _showingSkills ||
      _showingMemories ||
      _showingKnowledge;

  void _tryHelpPrompt(String prompt) {
    setState(_clearPrimaryViews);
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
    _updateSkillSuggestions(text);
  }

  bool _navigatePromptHistory({required bool older}) {
    final history = _promptHistory();
    if (history.isEmpty) return false;

    if (older) {
      if (_historyIndex == -1) {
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

    if (_skillMatches.isNotEmpty) {
      setState(() {
        if (key == LogicalKeyboardKey.arrowDown) {
          _skillSelectedIndex =
              (_skillSelectedIndex + 1) % _skillMatches.length;
        } else {
          _skillSelectedIndex =
              (_skillSelectedIndex - 1 + _skillMatches.length) %
                  _skillMatches.length;
        }
      });
      return KeyEventResult.handled;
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
    final created =
        updatedAgents.where((a) => a.name == result.agentName).firstOrNull;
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
      final existing = configs.where((c) => c.name == agent.name).firstOrNull;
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
    final tmpPath =
        p.join(Directory.systemTemp.path, 'mate_screenshot_$ts.png');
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
    final beforeCursor = cursor >= 0 && cursor <= text.length
        ? text.substring(0, cursor)
        : text;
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
    final start = (_mentionStartOffset >= 0 && _mentionStartOffset <= cursor)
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

  void _updateSkillSuggestions(String text) {
    final skills = ref.read(chatProvider).agentSkills;
    final sel = _inputController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final hit = matchSkillAutocomplete(text, cursor, skills);
    if (hit == null) {
      if (_skillMatches.isNotEmpty) {
        setState(() {
          _skillMatches = const [];
          _skillStartOffset = -1;
          _skillSelectedIndex = 0;
        });
      }
      return;
    }
    setState(() {
      _skillMatches = hit.matches;
      _skillStartOffset = hit.startOffset;
      _skillSelectedIndex = 0;
    });
  }

  void _insertSkill(AgentSkillInfo skill) {
    final text = _inputController.text;
    final sel = _inputController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final start = (_skillStartOffset >= 0 && _skillStartOffset <= cursor)
        ? _skillStartOffset
        : cursor;
    final inserted = '/skill ${skill.name} ';
    final next = text.replaceRange(start, cursor, inserted);
    _inputController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
    ref.read(chatProvider.notifier).setDraft(next);
    setState(() {
      _skillMatches = const [];
      _skillStartOffset = -1;
      _skillSelectedIndex = 0;
    });
    _inputFocusNode.requestFocus();
  }

  void _clearRightPanels() {
    _showingBrowser = false;
    _showingFileExplorer = false;
    _showingArtifactsGallery = false;
    _showingTerminal = false;
    _showingCanvas = false;
    _showingContextInspector = false;
    _showingChanges = false;
  }

  void _toggleTerminal() {
    if (!TerminalPanel.isSupported) return;
    setState(() {
      final next = !_showingTerminal;
      _clearRightPanels();
      _showingTerminal = next;
      if (next) {
        _showingInbox = false;
        _showingAutomations = false;
        ref.read(chatProvider.notifier).closePreview();
      }
    });
  }

  void _toggleCanvas() {
    setState(() {
      final next = !_showingCanvas;
      _clearRightPanels();
      _showingCanvas = next;
      if (next) {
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
      _clearRightPanels();
      _showingCanvas = true;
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
      _clearRightPanels();
      _showingTerminal = true;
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
    final isAdmin =
        auth.me?.isAdmin == true || auth.me?.isPlatformAdmin == true;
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

  Widget _buildUpdateBanner(
    UpdateCheckState updateState,
    MateColors mate,
    ThemeData theme,
  ) {
    return Container(
      width: double.infinity,
      color: mate.accentSoft,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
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
                        launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    }
                  },
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                      launchUrl(uri, mode: LaunchMode.externalApplication);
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
                  onPressed:
                      ref.read(updateCheckerProvider.notifier).dismissBanner,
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
                backgroundColor: mate.border.withValues(alpha: 0.5),
                valueColor: AlwaysStoppedAnimation<Color>(mate.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorBanner(
    ChatState chat,
    ChatNotifier chatNotifier,
    MateColors mate,
    ThemeData theme,
  ) {
    return Container(
      width: double.infinity,
      color: mate.dangerSoft,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 16, color: mate.danger),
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
          if (chat.lastFailedMessage != null && !chat.isStreaming) ...[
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
            constraints: const BoxConstraints.tightFor(width: 26, height: 26),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.close_rounded, size: 15, color: mate.danger),
            onPressed: chatNotifier.clearError,
          ),
        ],
      ),
    );
  }

  List<Widget> _buildRightSidePanel({
    required bool isCompact,
    required ChatState chat,
    required ChatNotifier chatNotifier,
    required LocalToolsState localTools,
    required SessionContextSnapshot contextSnapshot,
  }) {
    if (isCompact || _showingFullView) {
      return const [];
    }

    if (chat.activePreview != null) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(280.0, 760.0);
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
      ];
    }

    if (_showingFileExplorer && PlatformCapabilities.supportsLocalTools) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(260.0, 680.0);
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
            _inputController.text = '${_inputController.text}$prefix$filePath ';
            _inputFocusNode.requestFocus();
          },
          onClose: () => setState(() => _showingFileExplorer = false),
        ),
      ];
    }

    if (_showingBrowser) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(320.0, 900.0);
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
      ];
    }

    if (_showingArtifactsGallery) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(300.0, 760.0);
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
      ];
    }

    if (_showingTerminal && TerminalPanel.isSupported) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(300.0, 900.0);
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
      ];
    }

    if (_showingCanvas) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(340.0, 960.0);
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
      ];
    }

    if (_showingContextInspector) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(340.0, 760.0);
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
      ];
    }

    if (_showingChanges) {
      return [
        ChatResizeHandle(
          onDragDelta: (dx) {
            setState(() {
              _rightPanelWidth = (_rightPanelWidth - dx).clamp(320.0, 760.0);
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
      ];
    }

    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final chat = ref.watch(chatProvider);
    final approvals = ref.watch(approvalsProvider);
    final handoffs = ref.watch(handoffsProvider);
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

    ref.listen<String?>(
      chatProvider.select((s) => s.selectedSession?.id),
      (previous, next) {
        if (next != null && next != previous) {
          _scrollToBottom(instant: true);
        }
      },
    );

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
    final isMac = Platform.isMacOS;
    final isAdmin =
        auth.me?.isAdmin == true || auth.me?.isPlatformAdmin == true;

    Widget buildSidebar({bool inDrawer = false}) {
      void closeDrawerIfNeeded() {
        if (inDrawer && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }

      return ChatSidebar(
        width: inDrawer ? 280 : _sidebarWidth,
        auth: auth,
        chat: chat,
        showingInbox: _showingInbox,
        showingHandoffs: _showingHandoffs,
        showingAutomations: _showingAutomations,
        showingSkills: _showingSkills,
        showingMemories: _showingMemories,
        showingKnowledge: _showingKnowledge,
        canOperateHandoffs: handoffs.canOperate,
        pendingHandoffsCount: notifications.pendingHandoffsCount > 0
            ? notifications.pendingHandoffsCount
            : handoffs.openCount,
        showMemoriesNav:
            auth.serverInfo?.supportsMemories == true || isAdmin,
        showKnowledgeNav: auth.serverInfo?.supportsLocalKnowledge == true,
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
            _clearPrimaryViews();
            _showingInbox = true;
          });
          ref.read(approvalsProvider.notifier).refresh();
          closeDrawerIfNeeded();
        },
        onOpenHandoffs: () {
          setState(() {
            _clearPrimaryViews();
            _showingHandoffs = true;
          });
          ref.read(handoffsProvider.notifier).refresh();
          closeDrawerIfNeeded();
        },
        onOpenAutomations: () {
          setState(() {
            _clearPrimaryViews();
            _showingAutomations = true;
          });
          closeDrawerIfNeeded();
        },
        onOpenSkills: () {
          setState(() {
            _clearPrimaryViews();
            _showingSkills = true;
          });
          closeDrawerIfNeeded();
        },
        onOpenMemories: () {
          setState(() {
            _clearPrimaryViews();
            _showingMemories = true;
          });
          closeDrawerIfNeeded();
        },
        onOpenKnowledge: () {
          setState(() {
            _clearPrimaryViews();
            _showingKnowledge = true;
          });
          closeDrawerIfNeeded();
        },
        onOpenSettings: () {
          closeDrawerIfNeeded();
          showSettingsDialog(context);
        },
        onRefresh: chatNotifier.loadPalette,
        onCreateAgent: isAdmin
            ? () {
                closeDrawerIfNeeded();
                _openCreateAgentDialog();
              }
            : null,
        onEditAgent: isAdmin
            ? (agent) {
                closeDrawerIfNeeded();
                _openEditAgentDialog(agent);
              }
            : null,
        onSelectAgent: (agent) {
          setState(_clearPrimaryViews);
          chatNotifier.selectAgent(agent);
          closeDrawerIfNeeded();
        },
        onNewChat: () {
          setState(_clearPrimaryViews);
          chatNotifier.createNewSession();
          closeDrawerIfNeeded();
        },
        onOpenSession: (id) {
          setState(_clearPrimaryViews);
          chatNotifier.openSession(id);
          closeDrawerIfNeeded();
        },
        onDeleteSession: chatNotifier.deleteSession,
        onLoadMoreSessions: chatNotifier.loadMoreSessions,
      );
    }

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
        SingleActivator(LogicalKeyboardKey.keyK, meta: isMac, control: !isMac):
            _openCommandPalette,
        SingleActivator(LogicalKeyboardKey.keyN, meta: isMac, control: !isMac):
            () {
          setState(() => _showingInbox = false);
          chatNotifier.createNewSession();
        },
        SingleActivator(LogicalKeyboardKey.keyB, meta: isMac, control: !isMac):
            () {
          setState(() => _sidebarOpen = !_sidebarOpen);
        },
        if (TerminalPanel.isSupported)
          SingleActivator(LogicalKeyboardKey.keyJ,
              meta: isMac, control: !isMac): _toggleTerminal,
        SingleActivator(LogicalKeyboardKey.keyE, meta: isMac, control: !isMac):
            _toggleCanvas,
        SingleActivator(LogicalKeyboardKey.comma, meta: isMac, control: !isMac):
            () => showSettingsDialog(context),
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
                      ChatResizeHandle(
                        onDragDelta: (dx) {
                          setState(() {
                            _sidebarWidth =
                                (_sidebarWidth + dx).clamp(200.0, 440.0);
                          });
                        },
                      ),
                    ],
                    Expanded(
                      child: _showingInbox
                          ? const ApprovalsInboxView()
                          : _showingHandoffs
                              ? const HandoffsView()
                              : _showingMemories
                                  ? MemoriesView(
                                      onClose: () => setState(
                                          () => _showingMemories = false),
                                    )
                                  : _showingKnowledge
                                      ? LocalKnowledgeView(
                                          onClose: () => setState(
                                              () => _showingKnowledge = false),
                                        )
                                      : _showingSkills
                                          ? SkillsView(
                                              onClose: () => setState(
                                                  () => _showingSkills = false),
                                            )
                                          : _showingAutomations
                                              ? AutomationsView(
                                                  onOpenSession: (agentName,
                                                      sessionId) async {
                                                    setState(
                                                        _clearPrimaryViews);
                                                    final target = chat.agents
                                                        .where((a) =>
                                                            a.name == agentName)
                                                        .firstOrNull;
                                                    if (target != null &&
                                                        chat.selectedAgent
                                                                ?.name !=
                                                            target.name) {
                                                      await chatNotifier
                                                          .selectAgent(target);
                                                    }
                                                    await chatNotifier
                                                        .openSession(sessionId);
                                                  },
                                                )
                                              : (isCompact &&
                                                      chat.activePreview !=
                                                          null)
                                      ? DocumentPreviewPanel(
                                          request: chat.activePreview!,
                                          onClose: chatNotifier.closePreview,
                                          onSaveBytes:
                                              chat.activePreview!.bytes != null
                                                  ? () => _savePreviewBytes(
                                                      chat.activePreview!)
                                                  : null,
                                        )
                                      : Column(
                                          children: [
                                            ChatTopBar(
                                              isCompact: isCompact,
                                              isMac: isMac,
                                              sidebarOpen: _sidebarOpen,
                                              chat: chat,
                                              localTools: localTools,
                                              terminalState: terminalState,
                                              contextSnapshot: contextSnapshot,
                                              showingContextInspector:
                                                  _showingContextInspector,
                                              showingBrowser: _showingBrowser,
                                              showingArtifactsGallery:
                                                  _showingArtifactsGallery,
                                              showingChanges: _showingChanges,
                                              showingFileExplorer:
                                                  _showingFileExplorer,
                                              showingCanvas: _showingCanvas,
                                              showingTerminal: _showingTerminal,
                                              onOpenSidebar: () => setState(
                                                  () => _sidebarOpen = true),
                                              onOpenCommandPalette:
                                                  _openCommandPalette,
                                              onToggleContextInspector: () {
                                                setState(() {
                                                  final next =
                                                      !_showingContextInspector;
                                                  _clearRightPanels();
                                                  _showingContextInspector =
                                                      next;
                                                  if (next) {
                                                    chatNotifier.closePreview();
                                                  }
                                                });
                                              },
                                              onToggleBrowser: () {
                                                setState(() {
                                                  final next = !_showingBrowser;
                                                  _clearRightPanels();
                                                  _showingBrowser = next;
                                                  if (next) {
                                                    if (_browserUrl.isEmpty &&
                                                        auth.serverUrl
                                                            .isNotEmpty) {
                                                      _browserUrl =
                                                          auth.serverUrl;
                                                    }
                                                    chatNotifier.closePreview();
                                                  }
                                                });
                                              },
                                              onToggleArtifactsGallery: () {
                                                setState(() {
                                                  final next =
                                                      !_showingArtifactsGallery;
                                                  _clearRightPanels();
                                                  _showingArtifactsGallery =
                                                      next;
                                                  if (next) {
                                                    chatNotifier.closePreview();
                                                  }
                                                });
                                              },
                                              onToggleChanges: () {
                                                setState(() {
                                                  final next = !_showingChanges;
                                                  _clearRightPanels();
                                                  _showingChanges = next;
                                                  if (next) {
                                                    chatNotifier.closePreview();
                                                  }
                                                });
                                              },
                                              onToggleFileExplorer: () {
                                                setState(() {
                                                  final next =
                                                      !_showingFileExplorer;
                                                  _clearRightPanels();
                                                  _showingFileExplorer = next;
                                                  if (next) {
                                                    chatNotifier.closePreview();
                                                  }
                                                });
                                              },
                                              onToggleCanvas: _toggleCanvas,
                                              onToggleTerminal: _toggleTerminal,
                                              onToggleApprovalMode: () => ref
                                                  .read(localToolsProvider
                                                      .notifier)
                                                  .setApprovalMode(
                                                    localTools.isTurbo
                                                        ? ToolApprovalMode.ask
                                                        : ToolApprovalMode
                                                            .turbo,
                                                  ),
                                              onOpenLocalToolsDialog: () =>
                                                  showLocalToolsDialog(context),
                                              onRefreshActiveSession: chatNotifier
                                                  .refreshActiveSession,
                                              onOpenHelp: () => showHelpDialog(
                                                context,
                                                onTryPrompt: _tryHelpPrompt,
                                              ),
                                            ),
                                            if (updateState.hasVisibleUpdate)
                                              _buildUpdateBanner(
                                                updateState,
                                                mate,
                                                theme,
                                              ),
                                            if (chat.errorMessage != null)
                                              _buildErrorBanner(
                                                chat,
                                                chatNotifier,
                                                mate,
                                                theme,
                                              ),
                                            if (chat.isLoadingSession)
                                              LinearProgressIndicator(
                                                minHeight: 2,
                                                backgroundColor:
                                                    Colors.transparent,
                                                color: mate.accent,
                                              ),
                                            Expanded(
                                              child: chat.isLoadingSession
                                                  ? Center(
                                                      child: Column(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          SizedBox(
                                                            width: 24,
                                                            height: 24,
                                                            child:
                                                                CircularProgressIndicator(
                                                              strokeWidth: 2.2,
                                                              color:
                                                                  mate.accent,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                            height: 12,
                                                          ),
                                                          Text(
                                                            'Loading session…',
                                                            style: theme
                                                                .textTheme
                                                                .bodySmall
                                                                ?.copyWith(
                                                              color: mate
                                                                  .textSecondary,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    )
                                                  : chat.visibleMessages.isEmpty
                                                      ? ChatEmptyConversationState(
                                                          agent: chat
                                                              .selectedAgent,
                                                          onPromptTap: (p) =>
                                                              _send(p),
                                                        )
                                                      : ListView.builder(
                                                          controller:
                                                              _scrollController,
                                                          padding:
                                                              const EdgeInsets
                                                                  .fromLTRB(
                                                            24,
                                                            24,
                                                            24,
                                                            16,
                                                          ),
                                                          itemCount: chat
                                                              .visibleMessages
                                                              .length,
                                                          itemBuilder:
                                                              (context, index) {
                                                            final msg = chat
                                                                    .visibleMessages[
                                                                index];
                                                            return Center(
                                                              child:
                                                                  ConstrainedBox(
                                                                constraints:
                                                                    const BoxConstraints(
                                                                  maxWidth: 760,
                                                                ),
                                                                child:
                                                                    ChatMessageRow(
                                                                  message: msg,
                                                                  rootAgentName:
                                                                      chat
                                                                          .selectedAgent
                                                                          ?.name,
                                                                  allowedFolders:
                                                                      localTools
                                                                          .allowedFolders,
                                                                  onArtifactTap:
                                                                      _openArtifact,
                                                                  onLocalFileTap:
                                                                      (filePath) {
                                                                    setState(
                                                                        () {
                                                                      _showingFileExplorer =
                                                                          false;
                                                                      _showingBrowser =
                                                                          false;
                                                                      _previewOpenedFromExplorer =
                                                                          false;
                                                                    });
                                                                    chatNotifier
                                                                        .openPreview(
                                                                      DocumentPreviewRequest(
                                                                        title: p
                                                                            .basename(filePath),
                                                                        filePath:
                                                                            filePath,
                                                                      ),
                                                                    );
                                                                  },
                                                                  onOpenWebUrl:
                                                                      (url) {
                                                                    if (EmbeddedBrowserPanel
                                                                            .isSupported &&
                                                                        !isCompact) {
                                                                      chatNotifier
                                                                          .closePreview();
                                                                      setState(
                                                                          () {
                                                                        _clearRightPanels();
                                                                        _browserUrl =
                                                                            url;
                                                                        _showingBrowser =
                                                                            true;
                                                                      });
                                                                    } else {
                                                                      final uri =
                                                                          Uri.tryParse(
                                                                              url);
                                                                      if (uri !=
                                                                          null) {
                                                                        launchUrl(
                                                                          uri,
                                                                          mode: LaunchMode
                                                                              .externalApplication,
                                                                        );
                                                                      }
                                                                    }
                                                                  },
                                                                  onPreviewHtml:
                                                                      (lang,
                                                                          code) {
                                                                    _openInCanvas(
                                                                      lang,
                                                                      code,
                                                                    );
                                                                  },
                                                                  onOpenCanvas:
                                                                      _openInCanvas,
                                                                  onRunInTerminal:
                                                                      TerminalPanel
                                                                              .isSupported
                                                                          ? _runInTerminal
                                                                          : null,
                                                                  onFeedback:
                                                                      (msgId,
                                                                          rating) {
                                                                    chatNotifier
                                                                        .submitFeedback(
                                                                      messageId:
                                                                          msgId,
                                                                      rating:
                                                                          rating,
                                                                    );
                                                                  },
                                                                  onDecideInlineApproval:
                                                                      (callId,
                                                                          confirmed) {
                                                                    chatNotifier
                                                                        .decideInlineApproval(
                                                                      callId:
                                                                          callId,
                                                                      confirmed:
                                                                          confirmed,
                                                                    );
                                                                  },
                                                                ),
                                                              ),
                                                            );
                                                          },
                                                        ),
                                            ),
                                            ChatComposer(
                                              isMac: isMac,
                                              chat: chat,
                                              inputController: _inputController,
                                              inputFocusNode: _inputFocusNode,
                                              mentionMatches: _mentionMatches,
                                              mentionSelectedIndex:
                                                  _mentionSelectedIndex,
                                              skillMatches: _skillMatches,
                                              skillSelectedIndex:
                                                  _skillSelectedIndex,
                                              onInsertMention: _insertMention,
                                              onInsertSkill: _insertSkill,
                                              onDismissPopups: () {
                                                setState(() {
                                                  _mentionMatches = const [];
                                                  _mentionStartOffset = -1;
                                                  _skillMatches = const [];
                                                  _skillStartOffset = -1;
                                                });
                                              },
                                              onPasteShortcut:
                                                  _handlePasteShortcut,
                                              onChanged: (val) {
                                                _historyIndex = -1;
                                                chatNotifier.setDraft(val);
                                                _updateMentionSuggestions(val);
                                                _updateSkillSuggestions(val);
                                              },
                                              onRemoveAttachment: chatNotifier
                                                  .removeAttachmentAt,
                                              onPickAttachments:
                                                  _pickAttachments,
                                              onCaptureScreenshot:
                                                  _captureScreenshot,
                                              onSend: _send,
                                              onStopStreaming:
                                                  chatNotifier.stopStreaming,
                                            ),
                                          ],
                                        ),
                    ),
                    ..._buildRightSidePanel(
                      isCompact: isCompact,
                      chat: chat,
                      chatNotifier: chatNotifier,
                      localTools: localTools,
                      contextSnapshot: contextSnapshot,
                    ),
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
