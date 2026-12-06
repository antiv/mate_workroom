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
  });

  final String id;
  final String appName;
  final String userId;
  final Map<String, dynamic> state;
  final List<ChatEvent> events;
  final double? lastUpdateTime;

  String get title {
    final t = state['_title'];
    if (t is String && t.trim().isNotEmpty) {
      return t.trim();
    }
    return id.length > 8 ? 'Session ${id.substring(0, 8)}' : 'Session $id';
  }

  factory SessionInfo.fromJson(Map<String, dynamic> json) {
    final rawEvents = json['events'];
    final rawState = json['state'];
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
      lastUpdateTime: (json['lastUpdateTime'] as num?)?.toDouble() ??
          (json['last_update_time'] as num?)?.toDouble(),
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

class ChatEvent {
  const ChatEvent({
    this.id,
    this.author,
    this.role,
    this.text = '',
    this.isPartial = false,
    this.functionCalls = const [],
    this.functionResponses = const [],
    this.longRunningToolIds = const [],
    this.artifactDelta = const {},
    this.errorMessage,
    this.raw = const {},
  });

  final String? id;
  final String? author;
  final String? role;
  final String text;
  final bool isPartial;
  final List<FunctionCallPart> functionCalls;
  final List<FunctionResponsePart> functionResponses;
  final List<String> longRunningToolIds;
  final Map<String, int> artifactDelta;
  final String? errorMessage;
  final Map<String, dynamic> raw;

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
          if (partText is String && !thought) {
            textBuffer.write(partText);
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
    }

    final err = json['errorMessage'] ?? json['error_message'] ?? json['error'];

    return ChatEvent(
      id: json['id'] as String?,
      author: json['author'] as String?,
      role: role,
      text: textBuffer.toString(),
      isPartial: (json['partial'] as bool?) ?? false,
      functionCalls: calls,
      functionResponses: responses,
      longRunningToolIds: lrtIds,
      artifactDelta: artifactDelta,
      errorMessage: err is String ? err : null,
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
