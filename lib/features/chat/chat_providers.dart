import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/api/api_exceptions.dart';
import '../../core/api/mate_api_client.dart';
import '../../core/models/approval_models.dart';
import '../../core/models/chat_models.dart';
import '../../platform/platform_capabilities.dart';
import '../local_tools/local_tools_provider.dart';
import '../local_tools/project_rules_service.dart';
import '../notifications/notifications_provider.dart';
import '../servers/server_providers.dart';
import 'chat_event_parser.dart';
import 'chat_state.dart';
import 'document_preview_panel.dart';

export 'chat_event_parser.dart';
export 'chat_state.dart';

class ChatNotifier extends Notifier<ChatState> {
  StreamSubscription<ChatEvent>? _activeStreamSub;
  Completer<void>? _activeTurnCompleter;
  int _streamGeneration = 0;
  int _openSessionGeneration = 0;
  String? _lastSentUserText;
  int _msgSeq = 0;
  final Set<String> _serversWithoutPagedSessions = {};

  static const int sessionsPageSize = 20;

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

  Future<void> _initChat() async {
    final showTools =
        await ref.read(localSettingsProvider).getShowToolCalls();
    if (!ref.mounted) return;
    state = state.copyWith(showToolCalls: showTools);
    if (state.agents.isEmpty && !state.isLoadingPalette) {
      await loadPalette();
    }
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
    if (client == null || state.isLoadingPalette) return;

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

      final agentChanged = nextAgent?.name != currentAgent?.name;
      state = state.copyWith(
        isLoadingPalette: false,
        agents: filteredAgents,
        selectedAgent: nextAgent,
        clearSelectedSession: agentChanged,
        clearDetectedModel: agentChanged,
        clearAgentContext: agentChanged,
        agentSkills: agentChanged ? const [] : state.agentSkills,
        sessionEvents: agentChanged ? const [] : state.sessionEvents,
        messages: agentChanged ? const [] : state.messages,
      );

      if (nextAgent != null) {
        unawaited(
          ref.read(localToolsProvider.notifier).setActiveAgent(
                serverId: _serverId ?? 'default',
                agentName: nextAgent.name,
              ),
        );
        unawaited(_loadAgentContext(nextAgent.name));
        unawaited(_loadAgentSkills(nextAgent.name));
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
      sessionsTotal: 0,
      hasMoreSessions: false,
      isLoadingMoreSessions: false,
      clearSelectedSession: true,
      clearLoadingSession: true,
      clearDetectedModel: true,
      clearAgentContext: true,
      agentSkills: const [],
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
    unawaited(_loadAgentSkills(agent.name));
    await loadSessionsForAgent(agent.name);
  }

  Future<void> reloadActiveAgentContext() async {
    final agent = state.selectedAgent;
    if (agent != null) {
      await Future.wait([
        _loadAgentContext(agent.name),
        _loadAgentSkills(agent.name),
      ]);
    }
  }

  Future<void> _loadAgentSkills(String agentName) async {
    final client = _client;
    if (client == null) return;
    final serverInfo = ref.read(authProvider).serverInfo;
    if (serverInfo != null && !serverInfo.supportsSkills) {
      if (state.selectedAgent?.name == agentName &&
          state.agentSkills.isNotEmpty) {
        state = state.copyWith(agentSkills: const []);
      }
      return;
    }
    final skills = await client.getAgentSkills(agentName);
    if (state.selectedAgent?.name == agentName) {
      state = state.copyWith(agentSkills: skills);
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
          detectedModelName: (ctx.model != null && ctx.model!.isNotEmpty)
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

  Future<void> loadSessionsForAgent(
    String agentName, {
    String? query,
  }) async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return;

    final serverKey = _serverId ?? client.baseUri.toString();
    final trimmedQuery = (query ?? '').trim();
    state = state.copyWith(
      isLoadingSessions: true,
      isLoadingMoreSessions: false,
      sessionsQuery: trimmedQuery,
      clearError: true,
    );

    if (!_serversWithoutPagedSessions.contains(serverKey)) {
      try {
        final paged = await client.listWorkroomSessions(
          agent: agentName,
          userId: userId,
          query: trimmedQuery.isEmpty ? null : trimmedQuery,
          offset: 0,
          limit: sessionsPageSize,
        );
        if (state.selectedAgent?.name != agentName) return;
        state = state.copyWith(
          isLoadingSessions: false,
          sessions: paged.sessions,
          sessionsTotal: paged.total,
          hasMoreSessions: paged.sessions.length < paged.total,
        );
        return;
      } on NotFoundException {
        _serversWithoutPagedSessions.add(serverKey);
      } catch (e) {
        if (state.selectedAgent?.name != agentName) return;
        state = state.copyWith(
          isLoadingSessions: false,
          errorMessage: 'Failed to load sessions: $e',
        );
        return;
      }
    }

    try {
      final sessions = await client.listSessions(
        agent: agentName,
        userId: userId,
      );
      if (state.selectedAgent?.name != agentName) return;
      final sorted = [...sessions]..sort((a, b) =>
          (b.lastUpdateTime ?? 0).compareTo(a.lastUpdateTime ?? 0));
      state = state.copyWith(
        isLoadingSessions: false,
        sessions: sorted,
        sessionsTotal: sorted.length,
        hasMoreSessions: false,
      );
    } catch (e) {
      if (state.selectedAgent?.name != agentName) return;
      state = state.copyWith(
        isLoadingSessions: false,
        errorMessage: 'Failed to load sessions: $e',
      );
    }
  }

  Future<void> loadMoreSessions() async {
    final client = _client;
    final userId = _userId;
    final agent = state.selectedAgent;
    if (client == null || userId == null || agent == null) return;
    if (!state.hasMoreSessions ||
        state.isLoadingMoreSessions ||
        state.isLoadingSessions) {
      return;
    }

    final serverKey = _serverId ?? client.baseUri.toString();
    if (_serversWithoutPagedSessions.contains(serverKey)) return;

    final agentName = agent.name;
    final offset = state.sessions.length;
    state = state.copyWith(isLoadingMoreSessions: true);
    try {
      final paged = await client.listWorkroomSessions(
        agent: agentName,
        userId: userId,
        query: state.sessionsQuery.isEmpty ? null : state.sessionsQuery,
        offset: offset,
        limit: sessionsPageSize,
      );
      if (state.selectedAgent?.name != agentName) return;
      final existingIds = state.sessions.map((s) => s.id).toSet();
      final merged = [
        ...state.sessions,
        for (final s in paged.sessions)
          if (existingIds.add(s.id)) s,
      ];
      state = state.copyWith(
        isLoadingMoreSessions: false,
        sessions: merged,
        sessionsTotal: paged.total,
        hasMoreSessions:
            paged.sessions.isNotEmpty && merged.length < paged.total,
      );
    } on NotFoundException {
      _serversWithoutPagedSessions.add(serverKey);
      state = state.copyWith(
        isLoadingMoreSessions: false,
        hasMoreSessions: false,
      );
    } catch (_) {
      state = state.copyWith(isLoadingMoreSessions: false);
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
        sessionsTotal: state.sessionsTotal + 1,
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
      final messages = eventsToMessages(
        full.events,
        nextId: _nextId,
        ratings: ratings,
      );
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
          state = state.copyWith(
            messages: eventsToMessages(refreshed, nextId: _nextId),
          );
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
      final remaining = state.sessions.where((s) => s.id != sessionId).toList();
      state = state.copyWith(
        sessions: remaining,
        sessionsTotal: state.sessionsTotal > 0 ? state.sessionsTotal - 1 : 0,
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
              final skillSummary = formatSkillToolCall(fc);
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
          confirmationCardsById[conf.id] = parseConfirmationCall(conf);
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
          if (event.isOperatorEvent) {
            state = state.copyWith(
              messages: [
                ...state.messages,
                ChatMessageItem(
                  id: event.id ?? _nextId(),
                  role: 'operator',
                  text: event.text,
                  author: event.author,
                  operatorName: event.operatorName,
                ),
              ],
            );
          } else {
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
          summary =
              'Local tool `${call.name}` blocked/error → ${result['error']}';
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
          summary =
              'Local tool `${call.name}` returned (${result.keys.join(', ')})';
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
        final newTitle = await client.generateSessionTitle(
          agent: agentName,
          userId: userId,
          sessionId: sessionId,
        );
        if (newTitle.trim().isNotEmpty) {
          _updateSessionTitleInPlace(sessionId, newTitle.trim());
        } else {
          await loadSessionsForAgent(agentName);
        }
      } catch (_) {}
    }
  }

  void _updateSessionTitleInPlace(String sessionId, String title) {
    final updatedList = [
      for (final s in state.sessions)
        if (s.id == sessionId)
          s.copyWith(
            titleOverride: title,
            state: {...s.state, '_title': title},
          )
        else
          s,
    ];
    final current = state.selectedSession;
    state = state.copyWith(
      sessions: updatedList,
      selectedSession: current?.id == sessionId
          ? current!.copyWith(
              titleOverride: title,
              state: {...current.state, '_title': title},
            )
          : current,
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
}

final chatProvider = NotifierProvider<ChatNotifier, ChatState>(
  ChatNotifier.new,
);
