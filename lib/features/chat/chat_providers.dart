import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/api/api_exceptions.dart';
import '../../core/api/mate_api_client.dart';
import '../../core/models/approval_models.dart';
import '../../core/models/chat_models.dart';
import '../../core/models/server_models.dart';
import '../local_tools/local_tools_provider.dart';
import '../local_tools/project_rules_service.dart';
import '../notifications/notifications_provider.dart';
import '../servers/server_providers.dart';
import '../../platform/platform_capabilities.dart';
import 'document_preview_panel.dart';

class InlineApprovalData {
  const InlineApprovalData({
    required this.callId,
    required this.toolName,
    required this.toolArgs,
    this.status = 'pending', // 'pending' | 'approved' | 'rejected'
  });

  final String callId;
  final String toolName;
  final Map<String, dynamic> toolArgs;
  final String status;

  InlineApprovalData copyWith({String? status}) {
    return InlineApprovalData(
      callId: callId,
      toolName: toolName,
      toolArgs: toolArgs,
      status: status ?? this.status,
    );
  }
}

class ChatMessageItem {
  const ChatMessageItem({
    required this.id,
    required this.role,
    required this.text,
    this.author,
    this.isStreaming = false,
    this.isToolEvent = false,
    this.alwaysShowToolEvent = false,
    this.attachments = const [],
    this.artifacts = const [],
    this.inlineApproval,
    this.localFilePath,
    this.rating,
  });

  final String id;
  final String role; // 'user', 'model', 'tool', 'approval'
  final String text;
  final String? author;
  final bool isStreaming;
  final bool isToolEvent;
  final bool alwaysShowToolEvent;
  final List<ChatAttachment> attachments;
  final List<ArtifactRef> artifacts;
  final InlineApprovalData? inlineApproval;
  final String? localFilePath;
  final String? rating; // 'up' | 'down' | null

  /// Detects MATE 2.3 guardrail outcomes from assistant/tool message content.
  String? get guardrailStatus {
    final lower = text.toLowerCase();
    if (lower.contains('guardrail triggered:') ||
        lower.contains('blocked by guardrail')) {
      return 'blocked';
    }
    if (lower.contains('[redacted') ||
        (isToolEvent && lower.contains('redacted'))) {
      return 'redacted';
    }
    return null;
  }

  ChatMessageItem copyWith({
    String? text,
    String? author,
    bool? isStreaming,
    List<ArtifactRef>? artifacts,
    InlineApprovalData? inlineApproval,
    String? localFilePath,
    String? rating,
  }) {
    return ChatMessageItem(
      id: id,
      role: role,
      text: text ?? this.text,
      author: author ?? this.author,
      isStreaming: isStreaming ?? this.isStreaming,
      isToolEvent: isToolEvent,
      alwaysShowToolEvent: alwaysShowToolEvent,
      attachments: attachments,
      artifacts: artifacts ?? this.artifacts,
      inlineApproval: inlineApproval ?? this.inlineApproval,
      localFilePath: localFilePath ?? this.localFilePath,
      rating: rating ?? this.rating,
    );
  }
}

class ChatState {
  const ChatState({
    this.isLoadingPalette = false,
    this.agents = const [],
    this.selectedAgent,
    this.isLoadingSessions = false,
    this.loadingSessionId,
    this.sessions = const [],
    this.selectedSession,
    this.sessionEvents = const [],
    this.detectedModelName,
    this.agentContext,
    this.messages = const [],
    this.pendingAttachments = const [],
    this.isStreaming = false,
    this.prototypeClientToolEnabled = false,
    this.showToolCalls = false,
    this.activePreview,
    this.errorMessage,
    this.lastFailedMessage,
    this.drafts = const {},
  });

  final bool isLoadingPalette;
  final List<AgentInfo> agents;
  final AgentInfo? selectedAgent;
  final bool isLoadingSessions;
  final String? loadingSessionId;
  final List<SessionInfo> sessions;
  final SessionInfo? selectedSession;

  bool get isLoadingSession => loadingSessionId != null;
  final List<ChatEvent> sessionEvents;
  final String? detectedModelName;
  final AgentContextInfo? agentContext;
  final List<ChatMessageItem> messages;
  final List<ChatAttachment> pendingAttachments;
  final bool isStreaming;
  final bool prototypeClientToolEnabled;
  final bool showToolCalls;
  final DocumentPreviewRequest? activePreview;
  final String? errorMessage;
  final String? lastFailedMessage;
  final Map<String, String> drafts;

  String get currentDraftKey =>
      '${selectedAgent?.name ?? ''}::${selectedSession?.id ?? 'new'}';

  String get currentDraft => drafts[currentDraftKey] ?? '';

  List<ChatMessageItem> get visibleMessages {
    if (showToolCalls) return messages;
    return messages
        .where((m) =>
            !m.isToolEvent || m.localFilePath != null || m.alwaysShowToolEvent)
        .toList(growable: false);
  }

  /// Deduplicated list of all artifacts generated in the current session,
  /// keeping the latest version of each file name.
  List<ArtifactRef> get sessionArtifacts {
    final byName = <String, ArtifactRef>{};
    for (final m in messages) {
      for (final a in m.artifacts) {
        final prev = byName[a.name];
        if (prev == null || a.version >= prev.version) {
          byName[a.name] = a;
        }
      }
    }
    return byName.values.toList(growable: false);
  }

  ChatState copyWith({
    bool? isLoadingPalette,
    List<AgentInfo>? agents,
    AgentInfo? selectedAgent,
    bool? isLoadingSessions,
    String? loadingSessionId,
    List<SessionInfo>? sessions,
    SessionInfo? selectedSession,
    List<ChatEvent>? sessionEvents,
    String? detectedModelName,
    AgentContextInfo? agentContext,
    List<ChatMessageItem>? messages,
    List<ChatAttachment>? pendingAttachments,
    bool? isStreaming,
    bool? prototypeClientToolEnabled,
    bool? showToolCalls,
    DocumentPreviewRequest? activePreview,
    String? errorMessage,
    String? lastFailedMessage,
    Map<String, String>? drafts,
    bool clearError = false,
    bool clearLastFailed = false,
    bool clearSelectedSession = false,
    bool clearLoadingSession = false,
    bool clearDetectedModel = false,
    bool clearAgentContext = false,
    bool clearPreview = false,
  }) {
    return ChatState(
      isLoadingPalette: isLoadingPalette ?? this.isLoadingPalette,
      agents: agents ?? this.agents,
      selectedAgent: selectedAgent ?? this.selectedAgent,
      isLoadingSessions: isLoadingSessions ?? this.isLoadingSessions,
      loadingSessionId: clearLoadingSession
          ? null
          : (loadingSessionId ?? this.loadingSessionId),
      sessions: sessions ?? this.sessions,
      selectedSession: clearSelectedSession
          ? null
          : (selectedSession ?? this.selectedSession),
      sessionEvents: sessionEvents ?? this.sessionEvents,
      detectedModelName: clearDetectedModel
          ? null
          : (detectedModelName ?? this.detectedModelName),
      agentContext: clearAgentContext
          ? null
          : (agentContext ?? this.agentContext),
      messages: messages ?? this.messages,
      pendingAttachments: pendingAttachments ?? this.pendingAttachments,
      isStreaming: isStreaming ?? this.isStreaming,
      prototypeClientToolEnabled:
          prototypeClientToolEnabled ?? this.prototypeClientToolEnabled,
      showToolCalls: showToolCalls ?? this.showToolCalls,
      activePreview:
          clearPreview ? null : (activePreview ?? this.activePreview),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastFailedMessage: clearLastFailed
          ? null
          : (lastFailedMessage ?? this.lastFailedMessage),
      drafts: drafts ?? this.drafts,
    );
  }
}

class ChatNotifier extends Notifier<ChatState> {
  StreamSubscription<ChatEvent>? _activeStreamSub;
  Completer<void>? _activeTurnCompleter;
  int _streamGeneration = 0;
  int _openSessionGeneration = 0;
  String? _lastSentUserText;

  void setDraft(String text) {
    final key = state.currentDraftKey;
    if ((state.drafts[key] ?? '') == text) return;
    final next = Map<String, String>.from(state.drafts);
    if (text.isEmpty) {
      next.remove(key);
    } else {
      next[key] = text;
    }
    state = state.copyWith(drafts: next);
  }

  void clearError() {
    state = state.copyWith(clearError: true, clearLastFailed: true);
  }

  Future<void> retryLastMessage() async {
    final failed = state.lastFailedMessage;
    if (failed == null || failed.trim().isEmpty || state.isStreaming) return;
    state = state.copyWith(clearError: true, clearLastFailed: true);
    await sendMessage(failed);
  }
  int _msgSeq = 0;

  @override
  ChatState build() {
    final auth = ref.watch(authProvider);
    ref.onDispose(() {
      _activeStreamSub?.cancel();
    });
    if (auth.isConnected) {
      Future.microtask(_initChat);
    }
    return const ChatState();
  }

  Future<void> _initChat() async {
    final showTools =
        await ref.read(localSettingsProvider).getShowToolCalls();
    state = state.copyWith(showToolCalls: showTools);
    await loadPalette();
  }

  Future<void> setShowToolCalls(bool show) async {
    state = state.copyWith(showToolCalls: show);
    await ref.read(localSettingsProvider).setShowToolCalls(show);
  }

  MateApiClient? get _client => ref.read(authProvider).apiClient;
  String? get _userId => ref.read(authProvider).me?.userId;
  String? get _serverId => ref.read(authProvider).activeServerId;

  String _nextId() => 'msg_${++_msgSeq}';

  void togglePrototypeClientTool(bool enabled) {
    state = state.copyWith(prototypeClientToolEnabled: enabled);
  }

  void openPreview(DocumentPreviewRequest request) {
    state = state.copyWith(activePreview: request);
  }

  void closePreview() {
    state = state.copyWith(clearPreview: true);
  }

  void addAttachments(List<ChatAttachment> items) {
    if (items.isEmpty) return;
    state = state.copyWith(
      pendingAttachments: [...state.pendingAttachments, ...items],
    );
  }

  void removeAttachmentAt(int index) {
    if (index < 0 || index >= state.pendingAttachments.length) return;
    final next = [...state.pendingAttachments]..removeAt(index);
    state = state.copyWith(pendingAttachments: next);
  }

  Future<void> loadPalette() async {
    final client = _client;
    if (client == null) return;

    state = state.copyWith(isLoadingPalette: true, clearError: true);
    try {
      final results = await Future.wait<dynamic>([
        client.getPalette(),
        client.listApps().catchError((_) => <String>[]),
      ]);
      final palette = results[0] as PaletteResponse;
      final runnableApps = (results[1] as List<String>).toSet();

      final filteredAgents = runnableApps.isEmpty
          ? palette.agents
          : palette.agents
              .where((a) => runnableApps.contains(a.name))
              .toList(growable: false);

      final savedAgentName = await ref
          .read(localSettingsProvider)
          .getLastAgent(serverId: _serverId);
      final currentAgent = state.selectedAgent;
      final preferredName = currentAgent?.name ?? savedAgentName;
      final nextAgent = pickDefaultAgent(
        filteredAgents,
        preferredName: preferredName,
      );

      if (nextAgent != null && nextAgent.name != savedAgentName) {
        await ref
            .read(localSettingsProvider)
            .setLastAgent(nextAgent.name, serverId: _serverId);
      }

      state = state.copyWith(
        isLoadingPalette: false,
        agents: filteredAgents,
        selectedAgent: nextAgent,
        clearSelectedSession: nextAgent?.name != currentAgent?.name,
        clearDetectedModel: nextAgent?.name != currentAgent?.name,
        clearAgentContext: nextAgent?.name != currentAgent?.name,
        sessionEvents: nextAgent?.name != currentAgent?.name
            ? const []
            : state.sessionEvents,
        messages:
            nextAgent?.name != currentAgent?.name ? const [] : state.messages,
      );

      if (nextAgent != null) {
        unawaited(
          ref.read(localToolsProvider.notifier).setActiveAgent(
                serverId: _serverId ?? 'default',
                agentName: nextAgent.name,
              ),
        );
        unawaited(_loadAgentContext(nextAgent.name));
        await loadSessionsForAgent(nextAgent.name);
      }
    } catch (e) {
      state = state.copyWith(
        isLoadingPalette: false,
        errorMessage: 'Failed to load agents: $e',
      );
    }
  }

  Future<void> selectAgent(AgentInfo agent) async {
    if (state.selectedAgent?.name == agent.name) return;
    _openSessionGeneration++;
    await _cancelStream();
    await ref
        .read(localSettingsProvider)
        .setLastAgent(agent.name, serverId: _serverId);
    state = state.copyWith(
      selectedAgent: agent,
      sessions: const [],
      clearSelectedSession: true,
      clearLoadingSession: true,
      clearDetectedModel: true,
      clearAgentContext: true,
      sessionEvents: const [],
      messages: const [],
      pendingAttachments: const [],
      clearError: true,
    );
    unawaited(
      ref.read(localToolsProvider.notifier).setActiveAgent(
            serverId: _serverId ?? 'default',
            agentName: agent.name,
          ),
    );
    unawaited(_loadAgentContext(agent.name));
    await loadSessionsForAgent(agent.name);
  }

  Future<void> reloadActiveAgentContext() async {
    final agent = state.selectedAgent;
    if (agent != null) {
      await _loadAgentContext(agent.name);
    }
  }

  Future<void> _loadAgentContext(String agentName) async {
    final client = _client;
    if (client == null) return;
    final serverInfo = ref.read(authProvider).serverInfo;
    if (serverInfo == null || serverInfo.supportsSessionContext) {
      final ctx = await client.getAgentContext(agentName);
      if (ctx != null && state.selectedAgent?.name == agentName) {
        state = state.copyWith(
          agentContext: ctx,
          detectedModelName:
              (ctx.model != null && ctx.model!.isNotEmpty)
                  ? ctx.model
                  : state.detectedModelName,
        );
        return;
      }
    }
    // Fallback for older MATE servers without `session_context`.
    await _detectAgentModel(agentName);
  }

  Future<void> _detectAgentModel(String agentName) async {
    final client = _client;
    if (client == null) return;
    try {
      final resp = await client.listUsageLogs(
        hours: 24 * 7,
        limit: 5,
        page: 1,
        agentName: agentName,
      );
      for (final log in resp.logs) {
        if (log.modelName.isNotEmpty && log.modelName != 'unknown') {
          if (state.selectedAgent?.name == agentName &&
              state.detectedModelName == null) {
            state = state.copyWith(detectedModelName: log.modelName);
          }
          break;
        }
      }
    } catch (_) {
      // Non-fatal: model can still be detected from SSE/session events.
    }
  }

  Future<void> loadSessionsForAgent(String agentName) async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return;

    state = state.copyWith(isLoadingSessions: true, clearError: true);
    try {
      final sessions = await client.listSessions(
        agent: agentName,
        userId: userId,
      );
      final sorted = [...sessions]..sort((a, b) =>
          (b.lastUpdateTime ?? 0).compareTo(a.lastUpdateTime ?? 0));
      state = state.copyWith(
        isLoadingSessions: false,
        sessions: sorted,
      );
    } catch (e) {
      state = state.copyWith(
        isLoadingSessions: false,
        errorMessage: 'Failed to load sessions: $e',
      );
    }
  }

  Future<SessionInfo?> createNewSession() async {
    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    if (client == null || userId == null || agent == null) return null;

    _openSessionGeneration++;
    await _cancelStream();
    state = state.copyWith(clearLoadingSession: true);
    try {
      final created = await client.createSession(
        agent: agent.name,
        userId: userId,
      );
      state = state.copyWith(
        selectedSession: created,
        sessions: [created, ...state.sessions],
        sessionEvents: const [],
        messages: const [],
        pendingAttachments: const [],
        clearError: true,
      );
      return created;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to create session: $e');
      return null;
    }
  }

  Future<void> openSession(String sessionId) async {
    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    if (client == null || userId == null || agent == null) return;
    if (state.loadingSessionId == sessionId) return;

    final gen = ++_openSessionGeneration;
    await _cancelStream();
    if (gen != _openSessionGeneration) return;
    ref.read(notificationsPollerProvider.notifier).markSessionRead(sessionId);
    state = state.copyWith(
      loadingSessionId: sessionId,
      clearError: true,
    );
    try {
      final results = await Future.wait<dynamic>([
        client
            .getSession(
              agent: agent.name,
              userId: userId,
              sessionId: sessionId,
            )
            .timeout(const Duration(seconds: 25)),
        client
            .getSessionFeedback(sessionId)
            .timeout(const Duration(seconds: 8))
            .catchError((_) => <String, String>{}),
      ]);
      if (gen != _openSessionGeneration) return;
      final full = results[0] as SessionInfo;
      final ratings = results[1] as Map<String, String>;
      final messages = _eventsToMessages(full.events, ratings: ratings);
      String? modelFromEvents;
      for (final ev in full.events.reversed) {
        if (ev.modelVersion != null && ev.modelVersion!.isNotEmpty) {
          modelFromEvents = ev.modelVersion;
          break;
        }
      }
      state = state.copyWith(
        selectedSession: full,
        clearLoadingSession: true,
        sessionEvents: full.events,
        detectedModelName: modelFromEvents ?? state.detectedModelName,
        messages: messages,
      );

      // Sync any pending inline approvals with the inbox status.
      final pendingCallIds = messages
          .where((m) => m.inlineApproval?.status == 'pending')
          .map((m) => m.inlineApproval!.callId)
          .toList(growable: false);
      if (pendingCallIds.isNotEmpty) {
        unawaited(_syncPendingInlineApprovals(
          agentName: agent.name,
          sessionId: sessionId,
          callIds: pendingCallIds,
        ));
      }
    } catch (e) {
      if (gen != _openSessionGeneration) return;
      state = state.copyWith(
        clearLoadingSession: true,
        errorMessage: 'Failed to load session: $e',
      );
    } finally {
      if (gen == _openSessionGeneration &&
          state.loadingSessionId == sessionId) {
        state = state.copyWith(clearLoadingSession: true);
      }
    }
  }

  Future<void> _syncPendingInlineApprovals({
    required String agentName,
    required String sessionId,
    required List<String> callIds,
  }) async {
    final client = _client;
    if (client == null) return;
    try {
      final resp = await client.getChatApprovals(
        appName: agentName,
        sessionId: sessionId,
        callIds: callIds,
      );
      final rawEvents = resp['events'];
      if (rawEvents is List && rawEvents.isNotEmpty) {
        final refreshed = rawEvents
            .whereType<Map<String, dynamic>>()
            .map(ChatEvent.fromJson)
            .toList(growable: false);
        if (state.selectedSession?.id == sessionId) {
          state = state.copyWith(messages: _eventsToMessages(refreshed));
        }
      }
    } catch (_) {
      // Non-fatal sync check.
    }
  }

  Future<void> refreshActiveSession() async {
    final session = state.selectedSession;
    if (session != null) {
      await openSession(session.id);
    }
    final agent = state.selectedAgent;
    if (agent != null) {
      unawaited(
      ref.read(localToolsProvider.notifier).setActiveAgent(
            serverId: _serverId ?? 'default',
            agentName: agent.name,
          ),
    );
    await loadSessionsForAgent(agent.name);
    }
  }

  Future<void> deleteSession(String sessionId) async {
    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    if (client == null || userId == null || agent == null) return;

    final isSelected = state.selectedSession?.id == sessionId;
    if (isSelected) {
      await _cancelStream();
    }
    try {
      await client.deleteSession(
        agent: agent.name,
        userId: userId,
        sessionId: sessionId,
      );
      state = state.copyWith(
        sessions: state.sessions.where((s) => s.id != sessionId).toList(),
        clearSelectedSession: isSelected,
        sessionEvents: isSelected ? const [] : state.sessionEvents,
        messages: isSelected ? const [] : state.messages,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to delete session: $e');
    }
  }

  Future<void> submitFeedback({
    required String messageId,
    required String rating, // 'up' | 'down'
  }) async {
    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    final session = state.selectedSession;
    if (client == null || userId == null || agent == null || session == null) {
      return;
    }

    // Optimistically update UI.
    state = state.copyWith(
      messages: [
        for (final m in state.messages)
          if (m.id == messageId) m.copyWith(rating: rating) else m,
      ],
    );

    try {
      await client.submitFeedback(
        sessionId: session.id,
        messageId: messageId,
        rating: rating,
        agentName: agent.name,
        userId: userId,
      );
    } catch (_) {
      // Non-fatal feedback error.
    }
  }

  Future<ArtifactData?> fetchArtifact(ArtifactRef ref) async {
    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    final session = state.selectedSession;
    if (client == null || userId == null || agent == null || session == null) {
      return null;
    }
    return client.getArtifact(
      agent: agent.name,
      userId: userId,
      sessionId: session.id,
      name: ref.name,
      version: ref.version,
    );
  }

  Future<void> sendMessage(String rawText) async {
    final text = rawText.trim();
    final attachments = state.pendingAttachments;
    if ((text.isEmpty && attachments.isEmpty) || state.isStreaming) return;

    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    if (client == null || userId == null || agent == null) return;

    var session = state.selectedSession;
    final isFirstTurn = session == null || state.messages.isEmpty;
    session ??= await createNewSession();
    if (session == null) return;

    final userMsg = ChatMessageItem(
      id: _nextId(),
      role: 'user',
      text: text,
      attachments: attachments,
    );

    final localTools = ref.read(localToolsProvider);
    final projectRules = (isFirstTurn &&
            PlatformCapabilities.supportsLocalTools &&
            localTools.enabled &&
            localTools.allowedFolders.isNotEmpty)
        ? ProjectRulesService.discoverSync(localTools.allowedFolders)
        : null;

    final parts = <Map<String, dynamic>>[
      if (projectRules != null)
        {
          'text':
              '[Project instructions from ${projectRules.fileName}]\n${projectRules.content}\n[End project instructions]',
        },
      if (text.isNotEmpty) {'text': text},
      for (final att in attachments) att.toRequestPart(),
    ];

    _lastSentUserText = text;
    final nextDrafts = Map<String, String>.from(state.drafts)
      ..remove(state.currentDraftKey);

    final inlineBytes = attachments.fold<int>(
      0,
      (sum, a) => sum + a.bytes.length,
    );
    final syntheticUserEvent = ChatEvent(
      id: userMsg.id,
      author: 'user',
      role: 'user',
      text: text,
      inlineDataBytes: inlineBytes,
      inlineDataCount: attachments.length,
      timestamp: DateTime.now().millisecondsSinceEpoch / 1000.0,
    );

    state = state.copyWith(
      messages: [...state.messages, userMsg],
      sessionEvents: [...state.sessionEvents, syntheticUserEvent],
      pendingAttachments: const [],
      drafts: nextDrafts,
      clearError: true,
      clearLastFailed: true,
    );

    await _runTurn(
      client: client,
      agentName: agent.name,
      userId: userId,
      sessionId: session.id,
      parts: parts,
      generateTitleAfter: isFirstTurn,
    );
  }

  Future<void> decideInlineApproval({
    required String callId,
    required bool confirmed,
  }) async {
    if (state.isStreaming) return;
    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    final session = state.selectedSession;
    if (client == null || userId == null || agent == null || session == null) {
      return;
    }

    // Mark the inline card as decided immediately.
    state = state.copyWith(
      messages: [
        for (final m in state.messages)
          if (m.inlineApproval?.callId == callId)
            m.copyWith(
              inlineApproval: m.inlineApproval!.copyWith(
                status: confirmed ? 'approved' : 'rejected',
              ),
            )
          else
            m,
      ],
      clearError: true,
    );

    await _runTurn(
      client: client,
      agentName: agent.name,
      userId: userId,
      sessionId: session.id,
      parts: [
        {
          'function_response': {
            'id': callId,
            'name': 'adk_request_confirmation',
            'response': {'confirmed': confirmed},
          },
        },
      ],
      generateTitleAfter: false,
    );
  }

  static const int _maxToolRoundsPerTurn = 35;

  Future<void> stopStreaming() async {
    await _cancelStream();
    if (state.isStreaming) {
      state = state.copyWith(isStreaming: false);
    }
  }

  Future<void> _runTurn({
    required MateApiClient client,
    required String agentName,
    required String userId,
    required String sessionId,
    required List<Map<String, dynamic>> parts,
    required bool generateTitleAfter,
    int toolRound = 0,
  }) async {
    await _cancelStream();

    final assistantMsgId = _nextId();
    state = state.copyWith(
      isStreaming: true,
      messages: [
        ...state.messages,
        ChatMessageItem(
          id: assistantMsgId,
          role: 'model',
          text: '',
          author: agentName,
          isStreaming: true,
        ),
      ],
    );

    final localToolsState = ref.read(localToolsProvider);
    final clientTools = (PlatformCapabilities.supportsLocalTools &&
            localToolsState.activeDeclarations.isNotEmpty)
        ? localToolsState.activeDeclarations
        : null;

    final stream = client.runSse(
      appName: agentName,
      userId: userId,
      sessionId: sessionId,
      parts: parts,
      clientTools: clientTools,
      streaming: true,
    );

    final buffer = StringBuffer();
    final collectedArtifacts = <String, ArtifactRef>{};
    final pendingCallsById = <String, FunctionCallPart>{};
    final confirmationCardsById = <String, InlineApprovalData>{};
    final seenServerToolCallIds = <String>{};
    final completer = Completer<void>();
    final generation = ++_streamGeneration;
    _activeTurnCompleter = completer;

    _activeStreamSub = stream.listen(
      (event) {
        if (generation != _streamGeneration) return;
        if (!event.isPartial) {
          state = state.copyWith(
            sessionEvents: [...state.sessionEvents, event],
            detectedModelName: (event.modelVersion != null &&
                    event.modelVersion!.isNotEmpty)
                ? event.modelVersion
                : state.detectedModelName,
          );
        }

        if (event.errorMessage != null && event.errorMessage!.isNotEmpty) {
          state = state.copyWith(errorMessage: event.errorMessage);
        }

        if (!event.isPartial) {
          final lrtIds = event.longRunningToolIds.toSet();
          for (final fc in event.functionCalls) {
            if (fc.name == 'adk_request_confirmation') continue;
            if (lrtIds.contains(fc.id)) continue;
            if (seenServerToolCallIds.add(fc.id)) {
              final skillSummary = _formatSkillToolCall(fc);
              state = state.copyWith(
                messages: [
                  ...state.messages,
                  ChatMessageItem(
                    id: _nextId(),
                    role: 'tool',
                    text: skillSummary ?? 'Agent tool `${fc.name}`(${fc.args})',
                    isToolEvent: true,
                    alwaysShowToolEvent: skillSummary != null,
                  ),
                ],
              );
            }
          }
        }

        for (final fc in event.pendingClientToolCalls) {
          pendingCallsById[fc.id] = fc;
        }

        for (final conf in event.confirmationCalls) {
          confirmationCardsById[conf.id] = _parseConfirmationCall(conf);
        }

        if (event.artifactDelta.isNotEmpty) {
          for (final entry in event.artifactDelta.entries) {
            collectedArtifacts[entry.key] = ArtifactRef(
              name: entry.key,
              version: entry.value,
            );
          }
          _updateMessage(
            assistantMsgId,
            text: buffer.toString(),
            isStreaming: true,
            artifacts: collectedArtifacts.values.toList(growable: false),
          );
        }

        if (event.text.isNotEmpty) {
          if (event.isPartial) {
            buffer.write(event.text);
          } else {
            buffer
              ..clear()
              ..write(event.text);
          }
          _updateMessage(
            assistantMsgId,
            text: buffer.toString(),
            author: event.author,
            isStreaming: true,
            artifacts: collectedArtifacts.values.toList(growable: false),
          );
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (generation != _streamGeneration) {
          if (!completer.isCompleted) completer.complete();
          return;
        }
        String message = error.toString();
        if (error is ForbiddenException &&
            ref.read(localToolsProvider).enabled) {
          message =
              '403 Forbidden: This agent does not allow client_tools. Disable Local tools for this agent.';
        } else if (error is ApiException) {
          message = '${error.statusCode}: ${error.message}';
        }
        _finalizeAssistantMessage(
          assistantMsgId,
          buffer.toString(),
          collectedArtifacts.values.toList(growable: false),
        );
        state = state.copyWith(
          isStreaming: false,
          errorMessage: message,
          lastFailedMessage: _lastSentUserText,
        );
        if (!completer.isCompleted) completer.complete();
      },
      onDone: () {
        if (generation != _streamGeneration) {
          if (!completer.isCompleted) completer.complete();
          return;
        }
        _finalizeAssistantMessage(
          assistantMsgId,
          buffer.toString(),
          collectedArtifacts.values.toList(growable: false),
        );
        if (confirmationCardsById.isNotEmpty) {
          state = state.copyWith(
            isStreaming: false,
            messages: [
              ...state.messages,
              for (final card in confirmationCardsById.values)
                ChatMessageItem(
                  id: _nextId(),
                  role: 'approval',
                  text: '',
                  inlineApproval: card,
                ),
            ],
          );
        } else {
          state = state.copyWith(isStreaming: false);
        }
        if (!completer.isCompleted) completer.complete();
      },
      cancelOnError: true,
    );

    await completer.future;

    if (generation != _streamGeneration) {
      return;
    }

    final pendingCalls = pendingCallsById.values.toList(growable: false);

    // If the agent paused waiting for local client tools, request user
    // approval, execute each tool, and resume `/run_sse` (bounded to prevent
    // infinite retry loops by smaller models).
    if (pendingCalls.isNotEmpty) {
      if (toolRound >= _maxToolRoundsPerTurn) {
        state = state.copyWith(
          errorMessage:
              'Stopped after $_maxToolRoundsPerTurn consecutive local tool rounds to prevent an infinite loop.',
        );
        return;
      }

      final localToolsNotifier = ref.read(localToolsProvider.notifier);
      final responseParts = <Map<String, dynamic>>[];
      for (final call in pendingCalls) {
        final result = await localToolsNotifier.executeWithApproval(
          sessionId: sessionId,
          call: call,
        );
        final isError = result.containsKey('error');
        final filePath = (!isError && result['path'] is String)
            ? result['path'] as String
            : null;
        final isFileTool = call.name == 'local_write_file' ||
            call.name == 'local_edit_file' ||
            call.name == 'local_read_file';
        final isFileMutation = call.name == 'local_write_file' ||
            call.name == 'local_edit_file';
        final existedBefore = result['existed_before'] == true;
        String summary;
        if (isError) {
          summary = 'Local tool `${call.name}` blocked/error → ${result['error']}';
        } else if (filePath != null && call.name == 'local_edit_file') {
          final added = (result['added_lines'] as num?)?.toInt() ?? 0;
          final removed = (result['removed_lines'] as num?)?.toInt() ?? 0;
          summary = 'Edited ${p.basename(filePath)} (+$added -$removed)';
        } else if (filePath != null && isFileTool) {
          summary =
              '${call.name == 'local_write_file' ? (existedBefore ? 'Modified' : 'Created') : 'Read'} ${p.basename(filePath)}';
        } else if (call.name == 'local_grep') {
          final cnt = (result['match_count'] as num?)?.toInt() ?? 0;
          summary = 'Searched "${call.args['query'] ?? ''}" ($cnt matches)';
        } else if (call.name == 'local_find_files') {
          final cnt = (result['count'] as num?)?.toInt() ?? 0;
          summary = 'Found $cnt files';
        } else if (call.name == 'local_run_command') {
          final code = (result['exit_code'] as num?)?.toInt() ?? 0;
          summary = 'Ran `${call.args['command'] ?? ''}` (exit $code)';
        } else {
          summary = 'Local tool `${call.name}` returned (${result.keys.join(', ')})';
        }
        final fnResp = FunctionResponsePart(
          id: call.id,
          name: call.name,
          response: result,
        );
        state = state.copyWith(
          messages: [
            ...state.messages,
            ChatMessageItem(
              id: _nextId(),
              role: 'tool',
              text: summary,
              isToolEvent: true,
              localFilePath: isFileTool ? filePath : null,
            ),
          ],
          sessionEvents: [
            ...state.sessionEvents,
            ChatEvent(
              id: _nextId(),
              author: 'user',
              role: 'user',
              functionResponses: [fnResp],
              timestamp: DateTime.now().millisecondsSinceEpoch / 1000.0,
            ),
          ],
          activePreview: (isFileMutation && filePath != null)
              ? DocumentPreviewRequest(
                  title: p.basename(filePath),
                  filePath: filePath,
                  initialShowDiff:
                      call.name == 'local_edit_file' || existedBefore,
                  revision: DateTime.now().microsecondsSinceEpoch,
                )
              : null,
        );
        responseParts.add(fnResp.toRequestPart());
      }

      await _runTurn(
        client: client,
        agentName: agentName,
        userId: userId,
        sessionId: sessionId,
        parts: responseParts,
        generateTitleAfter: generateTitleAfter,
        toolRound: toolRound + 1,
      );
      return;
    }

    if (generateTitleAfter) {
      try {
        await client.generateSessionTitle(
          agent: agentName,
          userId: userId,
          sessionId: sessionId,
        );
        await loadSessionsForAgent(agentName);
      } catch (_) {}
    }
  }

  static String? _formatSkillToolCall(FunctionCallPart fc) {
    final skillName = (fc.args['name'] ??
            fc.args['skill_name'] ??
            fc.args['skill'] ??
            '')
        .toString()
        .trim();
    if (fc.name == 'load_skill') {
      return skillName.isNotEmpty
          ? 'Used skill: $skillName'
          : 'Loaded agent skill';
    }
    if (fc.name == 'load_skill_resource') {
      final path =
          (fc.args['path'] ?? fc.args['file_path'] ?? '').toString().trim();
      final label = [
        if (skillName.isNotEmpty) skillName,
        if (path.isNotEmpty) path,
      ].join('/');
      return label.isNotEmpty
          ? 'Read skill resource: $label'
          : 'Read skill resource';
    }
    if (fc.name == 'run_skill_script') {
      final script =
          (fc.args['script'] ?? fc.args['path'] ?? '').toString().trim();
      final label = [
        if (skillName.isNotEmpty) skillName,
        if (script.isNotEmpty) script,
      ].join('/');
      return label.isNotEmpty
          ? 'Ran skill script: $label'
          : 'Ran skill script';
    }
    return null;
  }

  InlineApprovalData _parseConfirmationCall(FunctionCallPart call) {
    final orig = call.args['originalFunctionCall'] ??
        call.args['original_function_call'];
    String toolName = call.name;
    Map<String, dynamic> toolArgs = call.args;
    if (orig is Map<String, dynamic>) {
      toolName = (orig['name'] as String?) ?? toolName;
      final a = orig['args'];
      if (a is Map<String, dynamic>) {
        toolArgs = a;
      }
    }
    return InlineApprovalData(
      callId: call.id,
      toolName: toolName,
      toolArgs: toolArgs,
      status: 'pending',
    );
  }

  void _updateMessage(
    String id, {
    required String text,
    String? author,
    required bool isStreaming,
    List<ArtifactRef>? artifacts,
  }) {
    state = state.copyWith(
      messages: [
        for (final m in state.messages)
          if (m.id == id)
            m.copyWith(
              text: text,
              author: author,
              isStreaming: isStreaming,
              artifacts: artifacts,
            )
          else
            m,
      ],
    );
  }

  void _finalizeAssistantMessage(
    String id,
    String text,
    List<ArtifactRef> artifacts,
  ) {
    final trimmed = text.trim();
    if (trimmed.isEmpty && artifacts.isEmpty) {
      state = state.copyWith(
        messages: state.messages.where((m) => m.id != id).toList(),
      );
    } else {
      _updateMessage(
        id,
        text: text,
        isStreaming: false,
        artifacts: artifacts,
      );
    }
  }

  Future<void> _cancelStream() async {
    _streamGeneration++;
    final sub = _activeStreamSub;
    _activeStreamSub = null;
    final completer = _activeTurnCompleter;
    _activeTurnCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    if (sub != null) {
      // Never block UI actions (Stop, Switch Session, Switch Agent) waiting
      // for a stalled HTTP stream subscription to unwind.
      unawaited(sub.cancel().catchError((_) {}));
    }
    final hasStreamingMsg = state.messages.any((m) => m.isStreaming);
    if (state.isStreaming || hasStreamingMsg) {
      state = state.copyWith(
        isStreaming: false,
        messages: hasStreamingMsg
            ? state.messages
                .map((m) => m.isStreaming ? m.copyWith(isStreaming: false) : m)
                .toList(growable: false)
            : state.messages,
      );
    }
  }

  List<ChatMessageItem> _eventsToMessages(
    List<ChatEvent> events, {
    Map<String, String> ratings = const {},
  }) {
    // Track which confirmation call IDs already received a functionResponse.
    final resolvedConfirmations = <String, bool>{};
    for (final event in events) {
      for (final fr in event.functionResponses) {
        if (fr.name == 'adk_request_confirmation') {
          resolvedConfirmations[fr.id] = fr.response['confirmed'] == true;
        }
      }
    }

    final items = <ChatMessageItem>[];
    for (final event in events) {
      final artifacts = event.artifactDelta.entries
          .map((e) => ArtifactRef(name: e.key, version: e.value))
          .toList(growable: false);

      if (event.text.trim().isNotEmpty || artifacts.isNotEmpty) {
        final isUser = event.role == 'user' || event.author == 'user';
        final msgId = event.id ?? _nextId();
        items.add(
          ChatMessageItem(
            id: msgId,
            role: isUser ? 'user' : 'model',
            text: event.text,
            author: event.author,
            artifacts: artifacts,
            rating: ratings[msgId],
          ),
        );
      }
      for (final call in event.functionCalls) {
        if (call.name == 'adk_request_confirmation') {
          final parsed = _parseConfirmationCall(call);
          final decided = resolvedConfirmations[call.id];
          items.add(
            ChatMessageItem(
              id: _nextId(),
              role: 'approval',
              text: '',
              inlineApproval: decided == null
                  ? parsed
                  : parsed.copyWith(status: decided ? 'approved' : 'rejected'),
            ),
          );
        } else {
          final skillSummary = _formatSkillToolCall(call);
          items.add(
            ChatMessageItem(
              id: _nextId(),
              role: 'tool',
              text: skillSummary ?? 'Tool call `${call.name}`(${call.args})',
              isToolEvent: true,
              alwaysShowToolEvent: skillSummary != null,
            ),
          );
        }
      }
      for (final fr in event.functionResponses) {
        if (fr.name == 'local_write_file' ||
            fr.name == 'local_edit_file' ||
            fr.name == 'local_read_file') {
          final filePath = fr.response['path'];
          if (filePath is String &&
              filePath.isNotEmpty &&
              !fr.response.containsKey('error')) {
            final label = switch (fr.name) {
              'local_edit_file' => 'Edited',
              'local_write_file' =>
                fr.response['existed_before'] == true ? 'Modified' : 'Created',
              _ => 'Read',
            };
            items.add(
              ChatMessageItem(
                id: _nextId(),
                role: 'tool',
                text: '$label ${p.basename(filePath)}',
                isToolEvent: true,
                localFilePath: filePath,
              ),
            );
          }
        }
      }
    }
    return items;
  }
}

final chatProvider = NotifierProvider<ChatNotifier, ChatState>(
  ChatNotifier.new,
);

/// Picks the initial agent for a server using the naming convention:
/// 1. Saved/current [preferredName] if still available
/// 2. Showcase agent (`mate_desktop_showcase*`)
/// 3. Built-in desktop assistant (`desktop_assistant*` / `desktop_root`)
/// 4. First available agent
AgentInfo? pickDefaultAgent(
  List<AgentInfo> agents, {
  String? preferredName,
}) {
  if (agents.isEmpty) return null;
  if (preferredName != null && preferredName.isNotEmpty) {
    for (final a in agents) {
      if (a.name == preferredName) return a;
    }
  }
  for (final a in agents) {
    final lower = a.name.toLowerCase();
    if (lower == 'mate_desktop_showcase' ||
        lower.startsWith('mate_desktop_showcase_') ||
        lower == 'showcase_root') {
      return a;
    }
  }
  for (final a in agents) {
    final lower = a.name.toLowerCase();
    if (lower.startsWith('desktop_assistant') || lower == 'desktop_root') {
      return a;
    }
  }
  return agents.first;
}
