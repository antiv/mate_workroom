import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/chat_models.dart';
import '../chat/chat_event_parser.dart';
import '../local_tools/local_tools_provider.dart';
import '../servers/server_providers.dart';
import 'automation_models.dart';

typedef AutomationNotifyCallback = Future<void> Function({
  required int id,
  required String title,
  required String body,
  String? payload,
});

class AutomationsState {
  const AutomationsState({
    this.items = const [],
    this.runningIds = const {},
  });

  final List<ScheduledAutomation> items;
  final Set<String> runningIds;

  int get enabledCount => items.where((a) => a.enabled).length;

  AutomationsState copyWith({
    List<ScheduledAutomation>? items,
    Set<String>? runningIds,
  }) {
    return AutomationsState(
      items: items ?? this.items,
      runningIds: runningIds ?? this.runningIds,
    );
  }
}

class AutomationsNotifier extends Notifier<AutomationsState> {
  AutomationsNotifier({this.onNotify});

  final AutomationNotifyCallback? onNotify;
  Timer? _ticker;
  final _notifications = FlutterLocalNotificationsPlugin();
  bool _notifReady = false;

  @override
  AutomationsState build() {
    ref.onDispose(() {
      _ticker?.cancel();
      _ticker = null;
    });
    Future.microtask(_init);
    return const AutomationsState();
  }

  Future<void> _init() async {
    final saved = await ref.read(localSettingsProvider).getAutomations();
    state = state.copyWith(items: saved);
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_checkDueAutomations());
    });
  }

  Future<void> _ensureNotifications() async {
    if (_notifReady) return;
    try {
      const initSettings = InitializationSettings(
        macOS: DarwinInitializationSettings(),
        linux:
            LinuxInitializationSettings(defaultActionName: 'Open MATE Workroom'),
      );
      await _notifications.initialize(settings: initSettings);
      _notifReady = true;
    } catch (_) {}
  }

  Future<void> _showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    if (onNotify != null) {
      await onNotify!(id: id, title: title, body: body, payload: payload);
      return;
    }
    await _ensureNotifications();
    try {
      await _notifications.show(
        id: id,
        title: title,
        body: body,
        payload: payload,
        notificationDetails: const NotificationDetails(
          macOS: DarwinNotificationDetails(),
          linux: LinuxNotificationDetails(),
        ),
      );
    } catch (_) {}
  }

  Future<void> _persist(List<ScheduledAutomation> next) async {
    state = state.copyWith(items: next);
    await ref.read(localSettingsProvider).setAutomations(next);
  }

  Future<void> addAutomation({
    required String name,
    required String agentName,
    required String prompt,
    required AutomationScheduleType scheduleType,
    int intervalMinutes = 240,
    int dailyHour = 8,
    int dailyMinute = 30,
    bool notifyOnComplete = true,
  }) async {
    final item = ScheduledAutomation(
      id: 'auto_${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'Scheduled Task' : name.trim(),
      agentName: agentName,
      prompt: prompt.trim(),
      scheduleType: scheduleType,
      intervalMinutes: intervalMinutes,
      dailyHour: dailyHour,
      dailyMinute: dailyMinute,
      enabled: true,
      notifyOnComplete: notifyOnComplete,
    );
    await _persist([...state.items, item]);
  }

  Future<void> toggleEnabled(String id, bool enabled) async {
    final next = [
      for (final a in state.items)
        if (a.id == id) a.copyWith(enabled: enabled) else a,
    ];
    await _persist(next);
  }

  Future<void> removeAutomation(String id) async {
    final next = state.items.where((a) => a.id != id).toList(growable: false);
    await _persist(next);
  }

  Future<void> _checkDueAutomations() async {
    final auth = ref.read(authProvider);
    if (!auth.isConnected) return;
    final now = DateTime.now();
    for (final item in state.items) {
      if (state.runningIds.contains(item.id)) continue;
      if (item.isDue(now)) {
        unawaited(runNow(item.id));
      }
    }
  }

  Future<void> runNow(String id) async {
    if (state.runningIds.contains(id)) return;
    final item = state.items.where((a) => a.id == id).firstOrNull;
    if (item == null) return;

    final auth = ref.read(authProvider);
    final client = auth.apiClient;
    final userId = auth.me?.userId;
    if (client == null || userId == null) return;

    state = state.copyWith(runningIds: {...state.runningIds, id});
    final startedAt = DateTime.now();

    try {
      final session = await client.createSession(
        agent: item.agentName,
        userId: userId,
      );

      // Unattended scheduled runs are restricted to read-only local tools.
      final lt = ref.read(localToolsProvider);
      final clientTools = (lt.enabled && lt.activeAgentName == item.agentName)
          ? lt.readOnlyDeclarations
          : const <ClientToolDeclaration>[];

      final buffer = StringBuffer();
      String? waitingApprovalTool;
      var parts = <Map<String, dynamic>>[
        {'text': item.prompt},
      ];

      for (var round = 0; round < 6; round++) {
        final pendingCalls = <String, FunctionCallPart>{};
        await for (final event in client.runSse(
          appName: item.agentName,
          userId: userId,
          sessionId: session.id,
          parts: parts,
          clientTools: clientTools,
        )) {
          if (event.text.isNotEmpty) {
            if (event.isPartial) {
              buffer.write(event.text);
            } else if (buffer.isEmpty) {
              buffer.write(event.text);
            }
          }
          for (final conf in event.confirmationCalls) {
            final parsed = parseConfirmationCall(conf);
            waitingApprovalTool ??= parsed.toolName;
          }
          for (final fc in event.functionCalls) {
            if (fc.name != 'adk_request_confirmation' &&
                event.longRunningToolIds.contains(fc.id)) {
              pendingCalls[fc.id] = fc;
            }
          }
        }

        if (waitingApprovalTool != null) break;
        if (pendingCalls.isEmpty) break;
        final responses = <Map<String, dynamic>>[];
        for (final call in pendingCalls.values) {
          final res = await ref
              .read(localToolsProvider.notifier)
              .executeWithApproval(
                sessionId: session.id,
                call: call,
                unattended: true,
              );
          responses.add({
            'function_response': {
              'id': call.id,
              'name': call.name,
              'response': res,
            },
          });
        }
        parts = responses;
      }

      // Generate session title best-effort
      unawaited(
        client
            .generateSessionTitle(
              agent: item.agentName,
              userId: userId,
              sessionId: session.id,
            )
            .catchError((_) => item.name),
      );

      final isWaitingApproval = waitingApprovalTool != null;
      final summary = buffer.toString().trim();
      final shortSummary = isWaitingApproval
          ? 'Waiting for approval: $waitingApprovalTool'
          : (summary.length > 240
              ? '${summary.substring(0, 240)}…'
              : (summary.isEmpty ? 'Completed.' : summary));

      final updated = [
        for (final a in state.items)
          if (a.id == id)
            a.copyWith(
              lastRunAt: startedAt,
              lastSummary: shortSummary,
              lastSessionId: session.id,
              waitingApprovalTool: waitingApprovalTool,
              clearWaitingApproval: !isWaitingApproval,
              clearError: true,
            )
          else
            a,
      ];
      await _persist(updated);

      if (item.notifyOnComplete || isWaitingApproval) {
        await _showNotification(
          id: id.hashCode & 0x7fffffff,
          title: isWaitingApproval
              ? 'MATE Automation · Waiting for approval (${item.name})'
              : 'MATE Automation · ${item.name}',
          body: shortSummary.replaceAll('\n', ' '),
          payload: '${item.agentName}::${session.id}',
        );
      }
    } catch (e) {
      final updated = [
        for (final a in state.items)
          if (a.id == id)
            a.copyWith(
              lastRunAt: startedAt,
              lastError: e.toString(),
              clearWaitingApproval: true,
            )
          else
            a,
      ];
      await _persist(updated);
    } finally {
      state = state.copyWith(
        runningIds: state.runningIds.where((x) => x != id).toSet(),
      );
    }
  }
}

final automationsProvider =
    NotifierProvider<AutomationsNotifier, AutomationsState>(
  AutomationsNotifier.new,
);
