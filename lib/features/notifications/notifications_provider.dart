import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/approval_models.dart';
import '../approvals/approvals_providers.dart';
import '../servers/server_providers.dart';

typedef NotificationDisplayCallback = Future<void> Function({
  required int id,
  required String title,
  required String body,
});

/// Deduplicates notification items returned by `/api/client/notifications`
/// across overlapping `next_since` windows.
class NotificationDeduplicator {
  final Set<int> _seenApprovals = {};
  final Set<int> _seenDecisions = {};
  final Map<String, String> _seenSessionUpdates = {};

  List<ApprovalRequestItem> filterNewApprovals(
    List<ApprovalRequestItem> items,
  ) {
    final fresh = <ApprovalRequestItem>[];
    for (final item in items) {
      if (_seenApprovals.add(item.id)) {
        fresh.add(item);
      }
    }
    return fresh;
  }

  List<ApprovalRequestItem> filterNewDecisions(
    List<ApprovalRequestItem> items,
  ) {
    final fresh = <ApprovalRequestItem>[];
    for (final item in items) {
      if (_seenDecisions.add(item.id)) {
        fresh.add(item);
      }
    }
    return fresh;
  }

  List<NotificationSessionItem> filterNewSessions(
    List<NotificationSessionItem> items,
  ) {
    final fresh = <NotificationSessionItem>[];
    for (final item in items) {
      if (_seenSessionUpdates[item.id] != item.updatedAt) {
        _seenSessionUpdates[item.id] = item.updatedAt;
        fresh.add(item);
      }
    }
    return fresh;
  }

  void reset() {
    _seenApprovals.clear();
    _seenDecisions.clear();
    _seenSessionUpdates.clear();
  }
}

class DesktopLocalNotifications {
  DesktopLocalNotifications._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  static Future<void> ensureInitialized() async {
    if (_initialized) return;
    if (!Platform.isMacOS && !Platform.isLinux && !Platform.isWindows) return;

    const darwin = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const linux = LinuxInitializationSettings(
      defaultActionName: 'Open MATE Workroom',
    );
    const settings = InitializationSettings(
      macOS: darwin,
      linux: linux,
    );
    try {
      await _plugin.initialize(settings: settings);
      _initialized = true;
    } catch (_) {
      // Non-fatal in headless / test environments.
    }
  }

  static Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {
    await ensureInitialized();
    if (!_initialized) return;
    const details = NotificationDetails(
      macOS: DarwinNotificationDetails(),
      linux: LinuxNotificationDetails(),
    );
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
      );
    } catch (_) {}
  }
}

class NotificationsState {
  const NotificationsState({
    this.pendingApprovalsCount = 0,
    this.unreadSessionIds = const {},
  });

  final int pendingApprovalsCount;
  final Set<String> unreadSessionIds;

  NotificationsState copyWith({
    int? pendingApprovalsCount,
    Set<String>? unreadSessionIds,
  }) {
    return NotificationsState(
      pendingApprovalsCount:
          pendingApprovalsCount ?? this.pendingApprovalsCount,
      unreadSessionIds: unreadSessionIds ?? this.unreadSessionIds,
    );
  }
}

class NotificationsPoller extends Notifier<NotificationsState> {
  Timer? _timer;
  String? _since;
  final _dedup = NotificationDeduplicator();
  int _notifSeq = 1000;

  @override
  NotificationsState build() {
    final auth = ref.watch(authProvider);
    ref.onDispose(_stop);

    if (auth.isConnected && auth.serverInfo?.supportsNotifications == true) {
      _start();
    } else {
      _stop();
    }
    return const NotificationsState();
  }

  void markSessionRead(String sessionId) {
    if (!state.unreadSessionIds.contains(sessionId)) return;
    final next = Set<String>.from(state.unreadSessionIds)..remove(sessionId);
    state = state.copyWith(unreadSessionIds: next);
  }

  void _start() {
    _stop();
    _since = null;
    _dedup.reset();
    Future.microtask(pollNow);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => pollNow());
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> pollNow() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;

    try {
      final resp = await client.getNotifications(since: _since);
      final isFirstPoll = _since == null;
      if (resp.nextSince.isNotEmpty) {
        _since = resp.nextSince;
      }

      final newApprovals = _dedup.filterNewApprovals(resp.approvals);
      final newDecisions = _dedup.filterNewDecisions(resp.decisions);
      final newSessions = _dedup.filterNewSessions(resp.sessions);

      final nextUnread = Set<String>.from(state.unreadSessionIds);
      if (!isFirstPoll) {
        for (final s in newSessions) {
          if (s.id.isNotEmpty) nextUnread.add(s.id);
        }
      }
      state = state.copyWith(
        pendingApprovalsCount: resp.approvals.length,
        unreadSessionIds: nextUnread,
      );

      if (newApprovals.isNotEmpty) {
        unawaited(ref.read(approvalsProvider.notifier).refresh());
      }

      // Avoid spamming notifications on the very first poll; only notify on
      // subsequent deltas (except pending approvals on first poll if desired).
      if (!isFirstPoll) {
        for (final approval in newApprovals) {
          unawaited(
            DesktopLocalNotifications.show(
              id: ++_notifSeq,
              title: 'Approval needed · ${approval.agentName}',
              body: 'Tool "${approval.toolName}" is waiting for your decision.',
            ),
          );
        }
        for (final decision in newDecisions) {
          unawaited(
            DesktopLocalNotifications.show(
              id: ++_notifSeq,
              title: 'Approval ${decision.status} · ${decision.agentName}',
              body:
                  'Tool "${decision.toolName}" was ${decision.status}${decision.decidedBy != null ? ' by ${decision.decidedBy}' : ''}.',
            ),
          );
        }
        for (final session in newSessions) {
          unawaited(
            DesktopLocalNotifications.show(
              id: ++_notifSeq,
              title: 'Session updated · ${session.agent}',
              body: session.title.isNotEmpty
                  ? session.title
                  : 'Your session has a new update.',
            ),
          );
        }
      }
    } catch (_) {
      // Transient network errors shouldn't disrupt the user.
    }
  }
}

final notificationsPollerProvider =
    NotifierProvider<NotificationsPoller, NotificationsState>(
  NotificationsPoller.new,
);
