import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exceptions.dart';
import '../../core/models/approval_models.dart';
import '../approvals/approvals_providers.dart';
import '../handoffs/handoffs_provider.dart';
import '../servers/server_providers.dart';

typedef NotificationDisplayCallback = Future<void> Function({
  required int id,
  required String title,
  required String body,
});

/// Deduplicates notification items returned by `/api/client/notifications`
/// (and `/api/client/notifications/stream`) across overlapping `next_since` windows.
class NotificationDeduplicator {
  final Set<int> _seenApprovals = {};
  final Set<int> _seenDecisions = {};
  final Map<String, String> _seenSessionUpdates = {};
  final Map<int, ({String status, int newMessages})> _seenHandoffs = {};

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

  /// Returns handoffs that are newly waiting or received additional messages.
  List<NotificationHandoffItem> filterNewHandoffs(
    List<NotificationHandoffItem> items,
  ) {
    final fresh = <NotificationHandoffItem>[];
    final currentIds = <int>{};
    for (final item in items) {
      currentIds.add(item.id);
      final prev = _seenHandoffs[item.id];
      final current = (status: item.status, newMessages: item.newMessages);
      if (prev == null ||
          prev.status != current.status ||
          current.newMessages > prev.newMessages) {
        _seenHandoffs[item.id] = current;
        fresh.add(item);
      }
    }
    _seenHandoffs.removeWhere((id, _) => !currentIds.contains(id));
    return fresh;
  }

  void reset() {
    _seenApprovals.clear();
    _seenDecisions.clear();
    _seenSessionUpdates.clear();
    _seenHandoffs.clear();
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
    this.pendingHandoffsCount = 0,
    this.unreadSessionIds = const {},
    this.isStreamingLive = false,
  });

  final int pendingApprovalsCount;
  final int pendingHandoffsCount;
  final Set<String> unreadSessionIds;
  final bool isStreamingLive;

  NotificationsState copyWith({
    int? pendingApprovalsCount,
    int? pendingHandoffsCount,
    Set<String>? unreadSessionIds,
    bool? isStreamingLive,
  }) {
    return NotificationsState(
      pendingApprovalsCount:
          pendingApprovalsCount ?? this.pendingApprovalsCount,
      pendingHandoffsCount: pendingHandoffsCount ?? this.pendingHandoffsCount,
      unreadSessionIds: unreadSessionIds ?? this.unreadSessionIds,
      isStreamingLive: isStreamingLive ?? this.isStreamingLive,
    );
  }
}

class NotificationsPoller extends Notifier<NotificationsState> {
  NotificationsPoller({this.onDisplayNotification});

  final NotificationDisplayCallback? onDisplayNotification;
  Timer? _timer;
  Timer? _streamRetryTimer;
  StreamSubscription<NotificationStreamEvent>? _streamSub;
  String? _since;
  bool _hasReceivedBatch = false;
  bool _stopped = true;
  int _generation = 0;
  final _dedup = NotificationDeduplicator();
  int _notifSeq = 1000;

  @override
  NotificationsState build() {
    final auth = ref.watch(authProvider);
    ref.onDispose(_stop);

    if (auth.isConnected && auth.serverInfo?.supportsNotifications == true) {
      final useStream = auth.serverInfo?.supportsOperatorInbox == true;
      _start(useStream: useStream);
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

  void _start({required bool useStream}) {
    _stop();
    _stopped = false;
    _since = null;
    _hasReceivedBatch = false;
    _dedup.reset();
    final gen = ++_generation;

    if (useStream) {
      Future.microtask(() => _openStream(gen));
    } else {
      _startPolling();
    }
  }

  void _startPolling() {
    _timer?.cancel();
    Future.microtask(pollNow);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => pollNow());
  }

  void _stop() {
    _stopped = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _streamRetryTimer?.cancel();
    _streamRetryTimer = null;
    final sub = _streamSub;
    _streamSub = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }
  }

  void _openStream(int gen) {
    if (_stopped || gen != _generation) return;
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;

    _timer?.cancel();
    _timer = null;
    _streamRetryTimer?.cancel();
    _streamRetryTimer = null;

    final prevSub = _streamSub;
    _streamSub = null;
    if (prevSub != null) {
      unawaited(prevSub.cancel().catchError((_) {}));
    }

    var sawEndEvent = false;
    state = state.copyWith(isStreamingLive: true);

    _streamSub = client.streamNotifications(since: _since).listen(
      (event) {
        if (_stopped || gen != _generation) return;
        switch (event) {
          case NotificationsBatchEvent(:final payload):
            _handleBatch(payload);
          case NotificationsStreamEndEvent(:final nextSince):
            sawEndEvent = true;
            if (nextSince.isNotEmpty) {
              _since = nextSince;
            }
            // Server closes cleanly after ~10 minutes; reopen immediately with `next_since`.
            Future.microtask(() => _openStream(gen));
        }
      },
      onError: (Object error, StackTrace _) {
        if (_stopped || gen != _generation) return;
        _fallbackToPolling(gen, isRateLimited: error is ApiException && error.statusCode == 429);
      },
      onDone: () {
        if (_stopped || gen != _generation || sawEndEvent) return;
        // Unexpected EOF without `event: end` -> fall back to polling and retry stream later.
        _fallbackToPolling(gen, isRateLimited: false);
      },
      cancelOnError: true,
    );
  }

  void _fallbackToPolling(int gen, {required bool isRateLimited}) {
    if (_stopped || gen != _generation) return;
    state = state.copyWith(isStreamingLive: false);
    _startPolling();
    _streamRetryTimer?.cancel();
    // Retry opening the live SSE stream after cooldown (longer on 429).
    final retryDelay =
        isRateLimited ? const Duration(minutes: 3) : const Duration(seconds: 60);
    _streamRetryTimer = Timer(retryDelay, () {
      if (!_stopped && gen == _generation) {
        _openStream(gen);
      }
    });
  }

  Future<void> pollNow() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;

    try {
      final resp = await client.getNotifications(since: _since);
      _handleBatch(resp);
    } catch (_) {
      // Transient network errors shouldn't disrupt the user.
    }
  }

  void _handleBatch(ClientNotificationsResponse resp) {
    final isFirstBatch = !_hasReceivedBatch;
    _hasReceivedBatch = true;
    if (resp.nextSince.isNotEmpty) {
      _since = resp.nextSince;
    }

    final newApprovals = _dedup.filterNewApprovals(resp.approvals);
    final newDecisions = _dedup.filterNewDecisions(resp.decisions);
    final newSessions = _dedup.filterNewSessions(resp.sessions);
    final newHandoffs = _dedup.filterNewHandoffs(resp.handoffs);

    final nextUnread = Set<String>.from(state.unreadSessionIds);
    if (!isFirstBatch) {
      for (final s in newSessions) {
        if (s.id.isNotEmpty) nextUnread.add(s.id);
      }
    }
    state = state.copyWith(
      pendingApprovalsCount: resp.approvals.length,
      pendingHandoffsCount: resp.handoffs.length,
      unreadSessionIds: nextUnread,
    );

    if (newApprovals.isNotEmpty) {
      unawaited(ref.read(approvalsProvider.notifier).refresh());
    }
    if (newHandoffs.isNotEmpty) {
      unawaited(ref.read(handoffsProvider.notifier).refresh());
    }

    if (!isFirstBatch) {
      for (final approval in newApprovals) {
        _notify(
          title: 'Approval needed · ${approval.agentName}',
          body: approval.reason?.isNotEmpty == true
              ? 'Tool "${approval.toolName}": ${approval.reason}'
              : 'Tool "${approval.toolName}" is waiting for your decision.',
        );
      }
      for (final decision in newDecisions) {
        _notify(
          title: 'Approval ${decision.status} · ${decision.agentName}',
          body:
              'Tool "${decision.toolName}" was ${decision.status}${decision.decidedBy != null ? ' by ${decision.decidedBy}' : ''}.',
        );
      }
      for (final session in newSessions) {
        _notify(
          title: 'Session updated · ${session.agent}',
          body: session.title.isNotEmpty
              ? session.title
              : 'Your session has a new update.',
        );
      }
      for (final handoff in newHandoffs) {
        final body = handoff.newMessages > 0
            ? '${handoff.newMessages} new message(s) in handed-over conversation #${handoff.id}.'
            : 'Conversation #${handoff.id} (${handoff.channel.isNotEmpty ? handoff.channel : 'chat'}) is waiting for an operator.';
        _notify(
          title: 'Handed over · ${handoff.agentName}',
          body: body,
        );
      }
    }
  }

  void _notify({required String title, required String body}) {
    final id = ++_notifSeq;
    final cb = onDisplayNotification;
    if (cb != null) {
      unawaited(cb(id: id, title: title, body: body));
      return;
    }
    unawaited(DesktopLocalNotifications.show(id: id, title: title, body: body));
  }
}

final notificationsPollerProvider =
    NotifierProvider<NotificationsPoller, NotificationsState>(
  NotificationsPoller.new,
);
