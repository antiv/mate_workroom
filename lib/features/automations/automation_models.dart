enum AutomationScheduleType {
  interval,
  daily,
}

class ScheduledAutomation {
  const ScheduledAutomation({
    required this.id,
    required this.name,
    required this.agentName,
    required this.prompt,
    this.scheduleType = AutomationScheduleType.interval,
    this.intervalMinutes = 240,
    this.dailyHour = 8,
    this.dailyMinute = 30,
    this.enabled = true,
    this.notifyOnComplete = true,
    this.lastRunAt,
    this.lastSummary,
    this.lastSessionId,
    this.lastError,
    this.waitingApprovalTool,
  });

  final String id;
  final String name;
  final String agentName;
  final String prompt;
  final AutomationScheduleType scheduleType;
  final int intervalMinutes;
  final int dailyHour;
  final int dailyMinute;
  final bool enabled;
  final bool notifyOnComplete;
  final DateTime? lastRunAt;
  final String? lastSummary;
  final String? lastSessionId;
  final String? lastError;
  final String? waitingApprovalTool;

  bool get isWaitingForApproval =>
      waitingApprovalTool != null && waitingApprovalTool!.trim().isNotEmpty;

  String get scheduleLabel {
    if (scheduleType == AutomationScheduleType.daily) {
      final hh = dailyHour.toString().padLeft(2, '0');
      final mm = dailyMinute.toString().padLeft(2, '0');
      return 'Daily at $hh:$mm';
    }
    if (intervalMinutes >= 60 && intervalMinutes % 60 == 0) {
      final hrs = intervalMinutes ~/ 60;
      return 'Every $hrs hour${hrs == 1 ? '' : 's'}';
    }
    return 'Every $intervalMinutes min';
  }

  /// Returns `true` if this automation should fire at [now].
  bool isDue(DateTime now) {
    if (!enabled) return false;
    final localNow = now.toLocal();
    if (scheduleType == AutomationScheduleType.interval) {
      if (lastRunAt == null) return true;
      final elapsed = localNow.difference(lastRunAt!.toLocal());
      return elapsed.inMinutes >= intervalMinutes.clamp(1, 10080);
    }

    // Daily schedule at dailyHour:dailyMinute
    final todayTarget = DateTime(
      localNow.year,
      localNow.month,
      localNow.day,
      dailyHour.clamp(0, 23),
      dailyMinute.clamp(0, 59),
    );
    if (localNow.isBefore(todayTarget)) return false;
    if (lastRunAt == null) return true;
    final lastLocal = lastRunAt!.toLocal();
    return lastLocal.isBefore(todayTarget);
  }

  ScheduledAutomation copyWith({
    String? name,
    String? agentName,
    String? prompt,
    AutomationScheduleType? scheduleType,
    int? intervalMinutes,
    int? dailyHour,
    int? dailyMinute,
    bool? enabled,
    bool? notifyOnComplete,
    DateTime? lastRunAt,
    String? lastSummary,
    String? lastSessionId,
    String? lastError,
    String? waitingApprovalTool,
    bool clearError = false,
    bool clearWaitingApproval = false,
  }) {
    return ScheduledAutomation(
      id: id,
      name: name ?? this.name,
      agentName: agentName ?? this.agentName,
      prompt: prompt ?? this.prompt,
      scheduleType: scheduleType ?? this.scheduleType,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
      dailyHour: dailyHour ?? this.dailyHour,
      dailyMinute: dailyMinute ?? this.dailyMinute,
      enabled: enabled ?? this.enabled,
      notifyOnComplete: notifyOnComplete ?? this.notifyOnComplete,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      lastSummary: lastSummary ?? this.lastSummary,
      lastSessionId: lastSessionId ?? this.lastSessionId,
      lastError: clearError ? null : (lastError ?? this.lastError),
      waitingApprovalTool: clearWaitingApproval
          ? null
          : (waitingApprovalTool ?? this.waitingApprovalTool),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'agent_name': agentName,
        'prompt': prompt,
        'schedule_type': scheduleType.name,
        'interval_minutes': intervalMinutes,
        'daily_hour': dailyHour,
        'daily_minute': dailyMinute,
        'enabled': enabled,
        'notify_on_complete': notifyOnComplete,
        if (lastRunAt != null) 'last_run_at': lastRunAt!.toUtc().toIso8601String(),
        if (lastSummary != null) 'last_summary': lastSummary,
        if (lastSessionId != null) 'last_session_id': lastSessionId,
        if (lastError != null) 'last_error': lastError,
        if (waitingApprovalTool != null)
          'waiting_approval_tool': waitingApprovalTool,
      };

  factory ScheduledAutomation.fromJson(Map<String, dynamic> json) {
    final rawType = json['schedule_type'] as String?;
    return ScheduledAutomation(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Automation',
      agentName: (json['agent_name'] as String?) ?? '',
      prompt: (json['prompt'] as String?) ?? '',
      scheduleType: rawType == 'daily'
          ? AutomationScheduleType.daily
          : AutomationScheduleType.interval,
      intervalMinutes: (json['interval_minutes'] as num?)?.toInt() ?? 240,
      dailyHour: (json['daily_hour'] as num?)?.toInt() ?? 8,
      dailyMinute: (json['daily_minute'] as num?)?.toInt() ?? 30,
      enabled: (json['enabled'] as bool?) ?? true,
      notifyOnComplete: (json['notify_on_complete'] as bool?) ?? true,
      lastRunAt: json['last_run_at'] is String
          ? DateTime.tryParse(json['last_run_at'] as String)
          : null,
      lastSummary: json['last_summary'] as String?,
      lastSessionId: json['last_session_id'] as String?,
      lastError: json['last_error'] as String?,
      waitingApprovalTool: json['waiting_approval_tool'] as String?,
    );
  }
}
