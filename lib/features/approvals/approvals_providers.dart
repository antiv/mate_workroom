import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exceptions.dart';
import '../../core/models/approval_models.dart';
import '../../platform/desktop_shell.dart';
import '../servers/server_providers.dart';

class ApprovalsState {
  const ApprovalsState({
    this.isLoading = false,
    this.requests = const [],
    this.canDecide = false,
    this.decidingIds = const {},
    this.errorMessage,
  });

  final bool isLoading;
  final List<ApprovalRequestItem> requests;
  final bool canDecide;
  final Set<int> decidingIds;
  final String? errorMessage;

  int get pendingCount => requests.length;

  ApprovalsState copyWith({
    bool? isLoading,
    List<ApprovalRequestItem>? requests,
    bool? canDecide,
    Set<int>? decidingIds,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ApprovalsState(
      isLoading: isLoading ?? this.isLoading,
      requests: requests ?? this.requests,
      canDecide: canDecide ?? this.canDecide,
      decidingIds: decidingIds ?? this.decidingIds,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class ApprovalsNotifier extends Notifier<ApprovalsState> {
  @override
  ApprovalsState build() {
    final auth = ref.watch(authProvider);
    if (auth.isConnected) {
      Future.microtask(refresh);
    }
    return const ApprovalsState();
  }

  Future<void> refresh() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final resp = await client.getInboxApprovals(status: 'pending', inbox: true);
      state = state.copyWith(
        isLoading: false,
        requests: resp.requests,
        canDecide: resp.canDecide,
      );
      _syncTray();
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load approvals: $e',
      );
    }
  }

  Future<void> decide({
    required int id,
    required String decision, // 'approve' | 'reject'
    String? note,
  }) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;

    state = state.copyWith(
      decidingIds: {...state.decidingIds, id},
      clearError: true,
    );

    try {
      await client.decideApproval(id: id, decision: decision, note: note);
      state = state.copyWith(
        requests: state.requests.where((r) => r.id != id).toList(),
        decidingIds: state.decidingIds.where((x) => x != id).toSet(),
      );
      _syncTray();
    } on ConflictException {
      // Already decided elsewhere; remove from pending inbox.
      state = state.copyWith(
        requests: state.requests.where((r) => r.id != id).toList(),
        decidingIds: state.decidingIds.where((x) => x != id).toSet(),
        errorMessage: 'Request #$id was already decided.',
      );
      _syncTray();
    } catch (e) {
      state = state.copyWith(
        decidingIds: state.decidingIds.where((x) => x != id).toSet(),
        errorMessage: 'Failed to submit decision: $e',
      );
    }
  }

  void _syncTray() {
    DesktopShell.updateTrayApprovals(
      pending: state.requests,
      canDecide: state.canDecide,
      onDecision: (id, decision) {
        decide(id: id, decision: decision);
      },
    );
  }
}

final approvalsProvider = NotifierProvider<ApprovalsNotifier, ApprovalsState>(
  ApprovalsNotifier.new,
);
