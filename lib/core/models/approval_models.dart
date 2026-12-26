import 'dart:convert';
import 'dart:typed_data';

class ChatAttachment {
  const ChatAttachment({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;

  bool get isImage => mimeType.startsWith('image/');

  Map<String, dynamic> toRequestPart() => {
        'inline_data': {
          'mime_type': mimeType,
          'data': base64Encode(bytes),
        },
      };
}

class ArtifactRef {
  const ArtifactRef({
    required this.name,
    required this.version,
  });

  final String name;
  final int version;
}

class ArtifactData {
  const ArtifactData({
    required this.name,
    required this.version,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final int version;
  final String mimeType;
  final Uint8List bytes;

  bool get isImage => mimeType.startsWith('image/');
}

class ApprovalRequestItem {
  const ApprovalRequestItem({
    required this.id,
    required this.agentName,
    required this.toolName,
    required this.toolArgs,
    required this.status,
    this.confirmationCallId,
    this.requestedAt,
    this.expiresAt,
    this.decidedBy,
    this.decidedAt,
    this.resumeStatus,
    this.sessionId,
    this.reason,
  });

  final int id;
  final String agentName;
  final String toolName;
  final Map<String, dynamic> toolArgs;
  final String status;
  final String? confirmationCallId;
  final String? requestedAt;
  final String? expiresAt;
  final String? decidedBy;
  final String? decidedAt;
  final String? resumeStatus;
  final String? sessionId;
  final String? reason;

  factory ApprovalRequestItem.fromJson(Map<String, dynamic> json) {
    final rawArgs = json['tool_args'];
    Map<String, dynamic> parsedArgs = const {};
    if (rawArgs is Map<String, dynamic>) {
      parsedArgs = rawArgs;
    } else if (rawArgs is String && rawArgs.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawArgs);
        if (decoded is Map<String, dynamic>) parsedArgs = decoded;
      } catch (_) {}
    }

    String? parsedReason;
    final rawReason = json['reason'] ?? json['rule_reason'];
    if (rawReason is String && rawReason.trim().isNotEmpty) {
      parsedReason = rawReason.trim();
    } else {
      final mateAsk = json['mate_ask'] ?? json['mateAsk'];
      if (mateAsk is Map<String, dynamic> &&
          mateAsk['reason'] is String &&
          (mateAsk['reason'] as String).trim().isNotEmpty) {
        parsedReason = (mateAsk['reason'] as String).trim();
      }
    }

    return ApprovalRequestItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      agentName: (json['agent_name'] as String?) ?? '',
      toolName: (json['tool_name'] as String?) ?? '',
      toolArgs: parsedArgs,
      status: (json['status'] as String?) ?? 'pending',
      confirmationCallId: json['confirmation_call_id'] as String?,
      requestedAt: json['requested_at'] as String?,
      expiresAt: json['expires_at'] as String?,
      decidedBy: json['decided_by'] as String?,
      decidedAt: json['decided_at'] as String?,
      resumeStatus: json['resume_status'] as String?,
      sessionId: json['session_id'] as String?,
      reason: parsedReason,
    );
  }
}

class ApprovalsInboxResponse {
  const ApprovalsInboxResponse({
    required this.requests,
    required this.total,
    required this.canDecide,
  });

  final List<ApprovalRequestItem> requests;
  final int total;
  final bool canDecide;

  factory ApprovalsInboxResponse.fromJson(Map<String, dynamic> json) {
    final rawList = json['requests'];
    return ApprovalsInboxResponse(
      requests: rawList is List
          ? rawList
              .whereType<Map<String, dynamic>>()
              .map(ApprovalRequestItem.fromJson)
              .toList(growable: false)
          : const [],
      total: (json['total'] as num?)?.toInt() ?? 0,
      canDecide: (json['can_decide'] as bool?) ?? false,
    );
  }
}

class ApprovalDecisionResponse {
  const ApprovalDecisionResponse({
    required this.id,
    required this.status,
    this.resumeStatus,
  });

  final int id;
  final String status;
  final String? resumeStatus;

  factory ApprovalDecisionResponse.fromJson(Map<String, dynamic> json) {
    return ApprovalDecisionResponse(
      id: (json['id'] as num?)?.toInt() ?? 0,
      status: (json['status'] as String?) ?? '',
      resumeStatus: json['resume_status'] as String?,
    );
  }
}

class NotificationSessionItem {
  const NotificationSessionItem({
    required this.id,
    required this.agent,
    required this.title,
    required this.updatedAt,
  });

  final String id;
  final String agent;
  final String title;
  final String updatedAt;

  factory NotificationSessionItem.fromJson(Map<String, dynamic> json) {
    return NotificationSessionItem(
      id: (json['id'] as String?) ?? '',
      agent: (json['agent'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      updatedAt: (json['updated_at'] as String?) ?? '',
    );
  }
}

class NotificationHandoffItem {
  const NotificationHandoffItem({
    required this.id,
    required this.agentName,
    required this.status,
    this.channel = '',
    this.newMessages = 0,
    this.startedAt,
    this.expiresAt,
    this.takenAt,
  });

  final int id;
  final String agentName;
  final String status; // 'waiting' | 'taken'
  final String channel;
  final int newMessages;
  final String? startedAt;
  final String? expiresAt;
  final String? takenAt;

  factory NotificationHandoffItem.fromJson(Map<String, dynamic> json) {
    return NotificationHandoffItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      agentName: (json['agent_name'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'waiting',
      channel: (json['channel'] as String?) ?? '',
      newMessages: (json['new_messages'] as num?)?.toInt() ?? 0,
      startedAt: json['started_at'] as String?,
      expiresAt: json['expires_at'] as String?,
      takenAt: json['taken_at'] as String?,
    );
  }
}

class ClientNotificationsResponse {
  const ClientNotificationsResponse({
    required this.nextSince,
    required this.approvals,
    required this.decisions,
    required this.sessions,
    this.handoffs = const [],
  });

  final String nextSince;
  final List<ApprovalRequestItem> approvals;
  final List<ApprovalRequestItem> decisions;
  final List<NotificationSessionItem> sessions;
  final List<NotificationHandoffItem> handoffs;

  factory ClientNotificationsResponse.fromJson(Map<String, dynamic> json) {
    final rawApprovals = json['approvals'];
    final rawDecisions = json['decisions'];
    final rawSessions = json['sessions'];
    final rawHandoffs = json['handoffs'];
    return ClientNotificationsResponse(
      nextSince: (json['next_since'] as String?) ?? '',
      approvals: rawApprovals is List
          ? rawApprovals
              .whereType<Map<String, dynamic>>()
              .map(ApprovalRequestItem.fromJson)
              .toList(growable: false)
          : const [],
      decisions: rawDecisions is List
          ? rawDecisions
              .whereType<Map<String, dynamic>>()
              .map(ApprovalRequestItem.fromJson)
              .toList(growable: false)
          : const [],
      sessions: rawSessions is List
          ? rawSessions
              .whereType<Map<String, dynamic>>()
              .map(NotificationSessionItem.fromJson)
              .toList(growable: false)
          : const [],
      handoffs: rawHandoffs is List
          ? rawHandoffs
              .whereType<Map<String, dynamic>>()
              .map(NotificationHandoffItem.fromJson)
              .toList(growable: false)
          : const [],
    );
  }
}

/// Event yielded by `GET /api/client/notifications/stream`.
sealed class NotificationStreamEvent {
  const NotificationStreamEvent();
}

class NotificationsBatchEvent extends NotificationStreamEvent {
  const NotificationsBatchEvent(this.payload);

  final ClientNotificationsResponse payload;
}

class NotificationsStreamEndEvent extends NotificationStreamEvent {
  const NotificationsStreamEndEvent(this.nextSince);

  final String nextSince;
}
