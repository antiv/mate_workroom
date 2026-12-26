class AgentInfo {
  const AgentInfo({
    required this.name,
    required this.description,
    required this.project,
    this.url,
  });

  final String name;
  final String description;
  final String project;
  final String? url;

  factory AgentInfo.fromJson(Map<String, dynamic> json) {
    return AgentInfo(
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      project: (json['project'] as String?) ?? '',
      url: json['url'] as String?,
    );
  }
}

class PaletteSessionSummary {
  const PaletteSessionSummary({
    required this.agent,
    required this.title,
    this.updatedAt,
    this.url,
    this.sessionId,
  });

  final String agent;
  final String title;
  final String? updatedAt;
  final String? url;
  final String? sessionId;

  factory PaletteSessionSummary.fromJson(Map<String, dynamic> json) {
    final url = json['url'] as String?;
    String? extractedId = json['id'] as String? ?? json['session_id'] as String?;
    if (extractedId == null && url != null) {
      final uri = Uri.tryParse(url);
      extractedId = uri?.queryParameters['session'] ??
          uri?.queryParameters['session_id'];
    }
    return PaletteSessionSummary(
      agent: (json['agent'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      updatedAt: json['updated_at'] as String?,
      url: url,
      sessionId: extractedId,
    );
  }
}

class PaletteResponse {
  const PaletteResponse({
    required this.agents,
    required this.sessions,
  });

  final List<AgentInfo> agents;
  final List<PaletteSessionSummary> sessions;

  factory PaletteResponse.fromJson(Map<String, dynamic> json) {
    final rawAgents = json['agents'];
    final rawSessions = json['sessions'];
    return PaletteResponse(
      agents: rawAgents is List
          ? rawAgents
              .whereType<Map<String, dynamic>>()
              .map(AgentInfo.fromJson)
              .toList(growable: false)
          : const [],
      sessions: rawSessions is List
          ? rawSessions
              .whereType<Map<String, dynamic>>()
              .map(PaletteSessionSummary.fromJson)
              .toList(growable: false)
          : const [],
    );
  }
}

class SessionInfo {
  const SessionInfo({
    required this.id,
    required this.appName,
    required this.userId,
    required this.state,
    required this.events,
    this.lastUpdateTime,
    this.titleOverride,
  });

  final String id;
  final String appName;
  final String userId;
  final Map<String, dynamic> state;
  final List<ChatEvent> events;
  final double? lastUpdateTime;
  final String? titleOverride;

  String get title {
    if (titleOverride != null && titleOverride!.trim().isNotEmpty) {
      return titleOverride!.trim();
    }
    final t = state['_title'];
    if (t is String && t.trim().isNotEmpty) {
      return t.trim();
    }
    return id.length > 8 ? 'Session ${id.substring(0, 8)}' : 'Session $id';
  }

  SessionInfo copyWith({
    String? titleOverride,
    Map<String, dynamic>? state,
    List<ChatEvent>? events,
    double? lastUpdateTime,
  }) {
    return SessionInfo(
      id: id,
      appName: appName,
      userId: userId,
      state: state ?? this.state,
      events: events ?? this.events,
      lastUpdateTime: lastUpdateTime ?? this.lastUpdateTime,
      titleOverride: titleOverride ?? this.titleOverride,
    );
  }

  factory SessionInfo.fromJson(Map<String, dynamic> json) {
    final rawEvents = json['events'];
    final rawState = json['state'];
    final rawTitle = json['title'] as String?;
    double? updatedEpoch = (json['lastUpdateTime'] as num?)?.toDouble() ??
        (json['last_update_time'] as num?)?.toDouble();
    if (updatedEpoch == null && json['updated_at'] is String) {
      final parsed = DateTime.tryParse(json['updated_at'] as String);
      if (parsed != null) {
        updatedEpoch = parsed.millisecondsSinceEpoch / 1000.0;
      }
    }
    return SessionInfo(
      id: (json['id'] as String?) ?? '',
      appName: (json['appName'] as String?) ?? (json['app_name'] as String?) ?? '',
      userId: (json['userId'] as String?) ?? (json['user_id'] as String?) ?? '',
      state: rawState is Map<String, dynamic> ? rawState : const {},
      events: rawEvents is List
          ? rawEvents
              .whereType<Map<String, dynamic>>()
              .map(ChatEvent.fromJson)
              .toList(growable: false)
          : const [],
      lastUpdateTime: updatedEpoch,
      titleOverride:
          (rawTitle != null && rawTitle.trim().isNotEmpty) ? rawTitle.trim() : null,
    );
  }
}

class PagedSessionsResponse {
  const PagedSessionsResponse({
    required this.sessions,
    required this.total,
  });

  final List<SessionInfo> sessions;
  final int total;

  factory PagedSessionsResponse.fromJson(
    Map<String, dynamic> json, {
    String agentName = '',
    String userId = '',
  }) {
    final rawList = json['sessions'];
    final items = rawList is List
        ? rawList.whereType<Map<String, dynamic>>().map((item) {
            final s = SessionInfo.fromJson(item);
            if (s.appName.isNotEmpty || agentName.isEmpty) return s;
            return SessionInfo(
              id: s.id,
              appName: agentName,
              userId: s.userId.isNotEmpty ? s.userId : userId,
              state: s.state,
              events: s.events,
              lastUpdateTime: s.lastUpdateTime,
              titleOverride: s.titleOverride,
            );
          }).toList(growable: false)
        : const <SessionInfo>[];
    return PagedSessionsResponse(
      sessions: items,
      total: (json['total'] as num?)?.toInt() ?? items.length,
    );
  }
}

class FunctionCallPart {
  const FunctionCallPart({
    required this.id,
    required this.name,
    required this.args,
  });

  final String id;
  final String name;
  final Map<String, dynamic> args;

  factory FunctionCallPart.fromJson(Map<String, dynamic> json) {
    final rawArgs = json['args'];
    return FunctionCallPart(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      args: rawArgs is Map<String, dynamic> ? rawArgs : const {},
    );
  }
}

class FunctionResponsePart {
  const FunctionResponsePart({
    required this.id,
    required this.name,
    required this.response,
  });

  final String id;
  final String name;
  final Map<String, dynamic> response;

  factory FunctionResponsePart.fromJson(Map<String, dynamic> json) {
    final rawResp = json['response'];
    return FunctionResponsePart(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      response: rawResp is Map<String, dynamic> ? rawResp : const {},
    );
  }

  Map<String, dynamic> toRequestPart() => {
        'function_response': {
          'id': id,
          'name': name,
          'response': response,
        },
      };
}

class EventUsageMetadata {
  const EventUsageMetadata({
    this.promptTokenCount = 0,
    this.candidatesTokenCount = 0,
    this.thoughtsTokenCount = 0,
    this.cachedContentTokenCount = 0,
    this.toolUsePromptTokenCount = 0,
    this.totalTokenCount = 0,
  });

  final int promptTokenCount;
  final int candidatesTokenCount;
  final int thoughtsTokenCount;
  final int cachedContentTokenCount;
  final int toolUsePromptTokenCount;
  final int totalTokenCount;

  bool get hasAny =>
      promptTokenCount > 0 ||
      candidatesTokenCount > 0 ||
      thoughtsTokenCount > 0 ||
      cachedContentTokenCount > 0 ||
      totalTokenCount > 0;

  factory EventUsageMetadata.fromJson(Map<String, dynamic> json) {
    int readInt(List<String> keys) {
      for (final k in keys) {
        final v = json[k];
        if (v is num) return v.toInt();
      }
      return 0;
    }

    return EventUsageMetadata(
      promptTokenCount: readInt(const [
        'promptTokenCount',
        'prompt_token_count',
        'input_tokens',
      ]),
      candidatesTokenCount: readInt(const [
        'candidatesTokenCount',
        'candidates_token_count',
        'output_tokens',
      ]),
      thoughtsTokenCount: readInt(const [
        'thoughtsTokenCount',
        'thoughts_token_count',
      ]),
      cachedContentTokenCount: readInt(const [
        'cachedContentTokenCount',
        'cached_content_token_count',
        'cache_read_input_tokens',
      ]),
      toolUsePromptTokenCount: readInt(const [
        'toolUsePromptTokenCount',
        'tool_use_prompt_token_count',
      ]),
      totalTokenCount: readInt(const [
        'totalTokenCount',
        'total_token_count',
      ]),
    );
  }
}

class EventCompactionData {
  const EventCompactionData({
    this.startTimestamp,
    this.endTimestamp,
    this.compactedText = '',
  });

  final double? startTimestamp;
  final double? endTimestamp;
  final String compactedText;

  factory EventCompactionData.fromJson(Map<String, dynamic> json) {
    final buf = StringBuffer();
    final content = json['compactedContent'] ?? json['compacted_content'];
    if (content is Map<String, dynamic>) {
      final parts = content['parts'];
      if (parts is List) {
        for (final part in parts) {
          if (part is Map<String, dynamic> && part['text'] is String) {
            if (buf.isNotEmpty) buf.write('\n');
            buf.write(part['text'] as String);
          }
        }
      }
    } else if (content is String) {
      buf.write(content);
    }
    return EventCompactionData(
      startTimestamp: (json['startTimestamp'] as num?)?.toDouble() ??
          (json['start_timestamp'] as num?)?.toDouble(),
      endTimestamp: (json['endTimestamp'] as num?)?.toDouble() ??
          (json['end_timestamp'] as num?)?.toDouble(),
      compactedText: buf.toString(),
    );
  }
}

class ChatEvent {
  const ChatEvent({
    this.id,
    this.invocationId,
    this.timestamp,
    this.author,
    this.role,
    this.text = '',
    this.thoughtText = '',
    this.inlineDataBytes = 0,
    this.inlineDataCount = 0,
    this.isPartial = false,
    this.functionCalls = const [],
    this.functionResponses = const [],
    this.longRunningToolIds = const [],
    this.artifactDelta = const {},
    this.usageMetadata,
    this.compaction,
    this.modelVersion,
    this.errorMessage,
    this.customMetadata = const {},
    this.raw = const {},
  });

  final String? id;
  final String? invocationId;
  final double? timestamp;
  final String? author;
  final String? role;
  final String text;
  final String thoughtText;
  final int inlineDataBytes;
  final int inlineDataCount;
  final bool isPartial;
  final List<FunctionCallPart> functionCalls;
  final List<FunctionResponsePart> functionResponses;
  final List<String> longRunningToolIds;
  final Map<String, int> artifactDelta;
  final EventUsageMetadata? usageMetadata;
  final EventCompactionData? compaction;
  final String? modelVersion;
  final String? errorMessage;
  final Map<String, dynamic> customMetadata;
  final Map<String, dynamic> raw;

  bool get isOperatorEvent => author == 'operator';

  String? get operatorName {
    final v = customMetadata['mate_operator'] ?? customMetadata['mateOperator'];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    return null;
  }

  List<FunctionCallPart> get pendingClientToolCalls {
    if (longRunningToolIds.isEmpty || functionCalls.isEmpty) {
      return const [];
    }
    final ids = longRunningToolIds.toSet();
    return functionCalls
        .where((fc) => ids.contains(fc.id) && fc.name != 'adk_request_confirmation')
        .toList(growable: false);
  }

  List<FunctionCallPart> get confirmationCalls {
    return functionCalls
        .where((fc) => fc.name == 'adk_request_confirmation')
        .toList(growable: false);
  }

  factory ChatEvent.fromJson(Map<String, dynamic> json) {
    final content = json['content'];
    String? role;
    final textBuffer = StringBuffer();
    final thoughtBuffer = StringBuffer();
    var inlineBytes = 0;
    var inlineCount = 0;
    final calls = <FunctionCallPart>[];
    final responses = <FunctionResponsePart>[];

    if (content is Map<String, dynamic>) {
      role = content['role'] as String?;
      final parts = content['parts'];
      if (parts is List) {
        for (final part in parts) {
          if (part is! Map<String, dynamic>) continue;
          final partText = part['text'];
          final thought = part['thought'] == true;
          if (partText is String) {
            if (thought) {
              thoughtBuffer.write(partText);
            } else {
              textBuffer.write(partText);
            }
          }
          final inline = part['inlineData'] ?? part['inline_data'];
          if (inline is Map<String, dynamic>) {
            inlineCount++;
            final data = inline['data'];
            if (data is String) {
              inlineBytes += (data.length * 3) ~/ 4;
            }
          }
          final fc = part['functionCall'] ?? part['function_call'];
          if (fc is Map<String, dynamic>) {
            calls.add(FunctionCallPart.fromJson(fc));
          }
          final fr = part['functionResponse'] ?? part['function_response'];
          if (fr is Map<String, dynamic>) {
            responses.add(FunctionResponsePart.fromJson(fr));
          }
        }
      }
    }

    final rawLrt = json['longRunningToolIds'] ?? json['long_running_tool_ids'];
    final lrtIds = rawLrt is List
        ? rawLrt.map((e) => e.toString()).toList(growable: false)
        : const <String>[];

    final actions = json['actions'];
    final artifactDelta = <String, int>{};
    EventCompactionData? compaction;
    if (actions is Map<String, dynamic>) {
      final rawDelta = actions['artifactDelta'] ?? actions['artifact_delta'];
      if (rawDelta is Map) {
        for (final entry in rawDelta.entries) {
          final v = entry.value;
          if (v is num) {
            artifactDelta[entry.key.toString()] = v.toInt();
          }
        }
      }
      final rawCompaction = actions['compaction'];
      if (rawCompaction is Map<String, dynamic>) {
        compaction = EventCompactionData.fromJson(rawCompaction);
      }
    }

    EventUsageMetadata? usageMetadata;
    final rawUsage = json['usageMetadata'] ?? json['usage_metadata'];
    if (rawUsage is Map<String, dynamic>) {
      final parsed = EventUsageMetadata.fromJson(rawUsage);
      if (parsed.hasAny) {
        usageMetadata = parsed;
      }
    }

    final modelVersion = (json['modelVersion'] as String?) ??
        (json['model_version'] as String?);
    final invocationId = (json['invocationId'] as String?) ??
        (json['invocation_id'] as String?);
    final timestamp = (json['timestamp'] as num?)?.toDouble();

    final err = json['errorMessage'] ?? json['error_message'] ?? json['error'];
    final rawMeta = json['customMetadata'] ?? json['custom_metadata'];
    final customMetadata = rawMeta is Map<String, dynamic>
        ? rawMeta
        : const <String, dynamic>{};

    return ChatEvent(
      id: json['id'] as String?,
      invocationId: invocationId,
      timestamp: timestamp,
      author: json['author'] as String?,
      role: role,
      text: textBuffer.toString(),
      thoughtText: thoughtBuffer.toString(),
      inlineDataBytes: inlineBytes,
      inlineDataCount: inlineCount,
      isPartial: (json['partial'] as bool?) ?? false,
      functionCalls: calls,
      functionResponses: responses,
      longRunningToolIds: lrtIds,
      artifactDelta: artifactDelta,
      usageMetadata: usageMetadata,
      compaction: compaction,
      modelVersion: modelVersion,
      errorMessage: err is String ? err : null,
      customMetadata: customMetadata,
      raw: json,
    );
  }
}

class ClientToolDeclaration {
  const ClientToolDeclaration({
    required this.name,
    required this.description,
    required this.parameters,
  });

  final String name;
  final String description;
  final Map<String, dynamic> parameters;

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'parameters': parameters,
      };
}
