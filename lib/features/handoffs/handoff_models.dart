import '../../core/models/chat_models.dart';

class HandoffItem {
  const HandoffItem({
    required this.id,
    required this.status,
    required this.agentName,
    this.channel = '',
    this.reason,
    this.note,
    this.summary,
    this.operatorName,
    this.newMessages = 0,
    this.startedAt,
    this.expiresAt,
    this.takenAt,
  });

  final int id;
  final String status; // 'waiting' | 'taken' | 'closed' | 'expired' | 'cancelled'
  final String agentName;
  final String channel; // 'widget' | 'slack' | 'client' | ...
  final String? reason;
  final String? note;
  final String? summary;
  final String? operatorName;
  final int newMessages;
  final String? startedAt;
  final String? expiresAt;
  final String? takenAt;

  bool get isWaiting => status == 'waiting';
  bool get isTaken => status == 'taken';
  bool get isOpen => isWaiting || isTaken;

  factory HandoffItem.fromJson(Map<String, dynamic> json) {
    return HandoffItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      status: (json['status'] as String?) ?? 'waiting',
      agentName: (json['agent_name'] as String?) ?? '',
      channel: (json['channel'] as String?) ?? '',
      reason: json['reason'] as String?,
      note: json['note'] as String?,
      summary: json['summary'] as String?,
      operatorName: json['operator'] as String?,
      newMessages: (json['new_messages'] as num?)?.toInt() ?? 0,
      startedAt: json['started_at'] as String?,
      expiresAt: json['expires_at'] as String?,
      takenAt: json['taken_at'] as String?,
    );
  }
}

class HandoffsListResponse {
  const HandoffsListResponse({
    required this.handoffs,
    required this.total,
    required this.canOperate,
  });

  final List<HandoffItem> handoffs;
  final int total;
  final bool canOperate;

  factory HandoffsListResponse.fromJson(Map<String, dynamic> json) {
    final raw = json['handoffs'];
    return HandoffsListResponse(
      handoffs: raw is List
          ? raw
              .whereType<Map<String, dynamic>>()
              .map(HandoffItem.fromJson)
              .toList(growable: false)
          : const [],
      total: (json['total'] as num?)?.toInt() ?? 0,
      canOperate: (json['can_operate'] as bool?) ?? false,
    );
  }
}

class HandoffDetailResponse {
  const HandoffDetailResponse({
    required this.handoff,
    this.events,
  });

  final HandoffItem handoff;
  final List<ChatEvent>? events;

  factory HandoffDetailResponse.fromJson(Map<String, dynamic> json) {
    final rawHandoff = json['handoff'];
    final rawEvents = json['events'];
    return HandoffDetailResponse(
      handoff: rawHandoff is Map<String, dynamic>
          ? HandoffItem.fromJson(rawHandoff)
          : HandoffItem.fromJson(json),
      events: rawEvents is List
          ? rawEvents
              .whereType<Map<String, dynamic>>()
              .map(ChatEvent.fromJson)
              .toList(growable: false)
          : null,
    );
  }
}

class HandoffAnswerResponse {
  const HandoffAnswerResponse({
    required this.handoff,
    this.event,
    this.notDelivered,
  });

  final HandoffItem handoff;
  final ChatEvent? event;
  final String? notDelivered;

  factory HandoffAnswerResponse.fromJson(Map<String, dynamic> json) {
    final rawHandoff = json['handoff'];
    final rawEvent = json['event'];
    final rawNotDelivered = json['not_delivered'];
    return HandoffAnswerResponse(
      handoff: rawHandoff is Map<String, dynamic>
          ? HandoffItem.fromJson(rawHandoff)
          : HandoffItem.fromJson(json),
      event: rawEvent is Map<String, dynamic>
          ? ChatEvent.fromJson(rawEvent)
          : null,
      notDelivered: rawNotDelivered is String && rawNotDelivered.trim().isNotEmpty
          ? rawNotDelivered.trim()
          : null,
    );
  }
}
