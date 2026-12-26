import '../../core/models/approval_models.dart';
import '../../core/models/chat_models.dart';
import '../../core/models/server_models.dart';
import 'document_preview_panel.dart';

class InlineApprovalData {
  const InlineApprovalData({
    required this.callId,
    required this.toolName,
    required this.toolArgs,
    this.status = 'pending', // 'pending' | 'approved' | 'rejected'
    this.askBy,
    this.askReason,
    this.askUndecided = false,
    this.askHint,
  });

  final String callId;
  final String toolName;
  final Map<String, dynamic> toolArgs;
  final String status;
  final String? askBy; // 'rule' | 'tool' | null
  final String? askReason;
  final bool askUndecided;
  final String? askHint;

  InlineApprovalData copyWith({
    String? status,
    String? askBy,
    String? askReason,
    bool? askUndecided,
    String? askHint,
  }) {
    return InlineApprovalData(
      callId: callId,
      toolName: toolName,
      toolArgs: toolArgs,
      status: status ?? this.status,
      askBy: askBy ?? this.askBy,
      askReason: askReason ?? this.askReason,
      askUndecided: askUndecided ?? this.askUndecided,
      askHint: askHint ?? this.askHint,
    );
  }
}

class ChatMessageItem {
  const ChatMessageItem({
    required this.id,
    required this.role,
    required this.text,
    this.author,
    this.operatorName,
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
  final String role; // 'user', 'model', 'operator', 'tool', 'approval'
  final String text;
  final String? author;
  final String? operatorName;
  final bool isStreaming;
  final bool isToolEvent;
  final bool alwaysShowToolEvent;
  final List<ChatAttachment> attachments;
  final List<ArtifactRef> artifacts;
  final InlineApprovalData? inlineApproval;
  final String? localFilePath;
  final String? rating; // 'up' | 'down' | null

  bool get isOperator => role == 'operator' || author == 'operator';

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
    String? operatorName,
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
      operatorName: operatorName ?? this.operatorName,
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
    this.isLoadingMoreSessions = false,
    this.sessionsTotal = 0,
    this.hasMoreSessions = false,
    this.sessionsQuery = '',
    this.loadingSessionId,
    this.sessions = const [],
    this.selectedSession,
    this.sessionEvents = const [],
    this.detectedModelName,
    this.agentContext,
    this.agentSkills = const [],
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
  final bool isLoadingMoreSessions;
  final int sessionsTotal;
  final bool hasMoreSessions;
  final String sessionsQuery;
  final String? loadingSessionId;
  final List<SessionInfo> sessions;
  final SessionInfo? selectedSession;

  bool get isLoadingSession => loadingSessionId != null;
  final List<ChatEvent> sessionEvents;
  final String? detectedModelName;
  final AgentContextInfo? agentContext;
  final List<AgentSkillInfo> agentSkills;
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
    bool? isLoadingMoreSessions,
    int? sessionsTotal,
    bool? hasMoreSessions,
    String? sessionsQuery,
    String? loadingSessionId,
    List<SessionInfo>? sessions,
    SessionInfo? selectedSession,
    List<ChatEvent>? sessionEvents,
    String? detectedModelName,
    AgentContextInfo? agentContext,
    List<AgentSkillInfo>? agentSkills,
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
      isLoadingMoreSessions:
          isLoadingMoreSessions ?? this.isLoadingMoreSessions,
      sessionsTotal: sessionsTotal ?? this.sessionsTotal,
      hasMoreSessions: hasMoreSessions ?? this.hasMoreSessions,
      sessionsQuery: sessionsQuery ?? this.sessionsQuery,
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
      agentSkills: agentSkills ?? this.agentSkills,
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
