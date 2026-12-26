import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exceptions.dart';
import '../../core/models/chat_models.dart';
import '../servers/server_providers.dart';
import 'handoff_models.dart';

class HandoffsState {
  const HandoffsState({
    this.canOperate = false,
    this.openOnly = true,
    this.isLoadingList = false,
    this.isLoadingDetail = false,
    this.isSubmitting = false,
    this.handoffs = const [],
    this.total = 0,
    this.selectedId,
    this.selectedDetail,
    this.errorMessage,
    this.deliveryWarning,
  });

  final bool canOperate;
  final bool openOnly;
  final bool isLoadingList;
  final bool isLoadingDetail;
  final bool isSubmitting;
  final List<HandoffItem> handoffs;
  final int total;
  final int? selectedId;
  final HandoffDetailResponse? selectedDetail;
  final String? errorMessage;
  final String? deliveryWarning;

  int get openCount => handoffs.where((h) => h.isOpen).length;
  int get waitingCount => handoffs.where((h) => h.isWaiting).length;

  HandoffsState copyWith({
    bool? canOperate,
    bool? openOnly,
    bool? isLoadingList,
    bool? isLoadingDetail,
    bool? isSubmitting,
    List<HandoffItem>? handoffs,
    int? total,
    int? selectedId,
    HandoffDetailResponse? selectedDetail,
    String? errorMessage,
    String? deliveryWarning,
    bool clearSelected = false,
    bool clearError = false,
    bool clearDeliveryWarning = false,
  }) {
    return HandoffsState(
      canOperate: canOperate ?? this.canOperate,
      openOnly: openOnly ?? this.openOnly,
      isLoadingList: isLoadingList ?? this.isLoadingList,
      isLoadingDetail: isLoadingDetail ?? this.isLoadingDetail,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      handoffs: handoffs ?? this.handoffs,
      total: total ?? this.total,
      selectedId: clearSelected ? null : (selectedId ?? this.selectedId),
      selectedDetail:
          clearSelected ? null : (selectedDetail ?? this.selectedDetail),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      deliveryWarning: clearDeliveryWarning
          ? null
          : (deliveryWarning ?? this.deliveryWarning),
    );
  }
}

/// Translates HTTP errors from `/dashboard/api/handoffs/*` into plain user-facing wording.
String formatHandoffError(Object error, {required String action}) {
  if (error is ConflictException) {
    return switch (action) {
      'take' =>
        'Someone else already took this conversation, or it has already ended.',
      'answer' =>
        'You must take this conversation before answering, or it has already ended.',
      _ => error.message.isNotEmpty
          ? error.message
          : 'This conversation changed state before your action completed.',
    };
  }
  if (error is ApiException && error.statusCode == 422) {
    final detail = error.message.trim();
    return detail.isNotEmpty
        ? 'A guardrail blocked this answer: $detail'
        : 'A guardrail blocked this answer, so nothing was sent.';
  }
  if (error is ApiException) {
    return error.message;
  }
  return error.toString();
}

class HandoffsNotifier extends Notifier<HandoffsState> {
  @override
  HandoffsState build() {
    final auth = ref.watch(authProvider);
    if (auth.isConnected && auth.serverInfo?.supportsOperatorInbox == true) {
      Future.microtask(refresh);
    }
    return const HandoffsState();
  }

  void clearMessages() {
    state = state.copyWith(clearError: true, clearDeliveryWarning: true);
  }

  Future<void> setOpenOnly(bool openOnly) async {
    if (state.openOnly == openOnly) return;
    state = state.copyWith(openOnly: openOnly);
    await refresh();
  }

  Future<void> refresh({bool preserveError = false}) async {
    final auth = ref.read(authProvider);
    final client = auth.apiClient;
    if (client == null || auth.serverInfo?.supportsOperatorInbox != true) {
      if (ref.mounted) state = const HandoffsState();
      return;
    }

    state = state.copyWith(
      isLoadingList: true,
      clearError: !preserveError,
    );
    try {
      final resp = await client.listHandoffs(open: state.openOnly);
      if (!ref.mounted) return;
      state = state.copyWith(
        canOperate: resp.canOperate,
        isLoadingList: false,
        handoffs: resp.handoffs,
        total: resp.total,
      );
      final currentId = state.selectedId;
      if (currentId != null) {
        unawaited(selectHandoff(currentId, silent: true));
      }
    } on NotFoundException {
      if (!ref.mounted) return;
      state = state.copyWith(
        canOperate: false,
        isLoadingList: false,
        handoffs: const [],
        total: 0,
      );
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoadingList: false,
        errorMessage: formatHandoffError(e, action: 'list'),
      );
    }
  }

  Future<void> selectHandoff(int id, {bool silent = false}) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    state = state.copyWith(
      selectedId: id,
      isLoadingDetail: !silent,
      clearError: !silent,
      clearDeliveryWarning: !silent,
    );
    try {
      final detail = await client.getHandoff(id);
      if (!ref.mounted || state.selectedId != id) return;
      state = state.copyWith(
        isLoadingDetail: false,
        selectedDetail: detail,
        handoffs: _replaceItem(state.handoffs, detail.handoff),
      );
    } catch (e) {
      if (!ref.mounted || state.selectedId != id) return;
      state = state.copyWith(
        isLoadingDetail: false,
        errorMessage: formatHandoffError(e, action: 'detail'),
      );
    }
  }

  Future<void> take(int id) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isSubmitting) return;
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearDeliveryWarning: true,
    );
    try {
      final updated = await client.takeHandoff(id);
      state = state.copyWith(
        isSubmitting: false,
        handoffs: _replaceItem(state.handoffs, updated),
        selectedDetail: state.selectedDetail?.handoff.id == id
            ? HandoffDetailResponse(
                handoff: updated,
                events: state.selectedDetail!.events,
              )
            : state.selectedDetail,
      );
      unawaited(selectHandoff(id, silent: true));
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: formatHandoffError(e, action: 'take'),
      );
      unawaited(refresh(preserveError: true));
    }
  }

  /// Sends an operator reply. Returns `true` if accepted by the server.
  Future<bool> answer(int id, String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty) return false;
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isSubmitting) return false;

    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearDeliveryWarning: true,
    );
    try {
      final resp = await client.answerHandoff(id, text);
      final currentDetail = state.selectedDetail;
      List<ChatEvent>? nextEvents = currentDetail?.events;
      if (resp.event != null && currentDetail?.handoff.id == id) {
        nextEvents = [...(currentDetail!.events ?? const []), resp.event!];
      }
      state = state.copyWith(
        isSubmitting: false,
        handoffs: _replaceItem(state.handoffs, resp.handoff),
        selectedDetail: currentDetail?.handoff.id == id
            ? HandoffDetailResponse(
                handoff: resp.handoff,
                events: nextEvents,
              )
            : currentDetail,
        deliveryWarning: resp.notDelivered != null
            ? 'Your answer was saved in the conversation, but the chat platform refused to deliver it: ${resp.notDelivered}'
            : null,
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: formatHandoffError(e, action: 'answer'),
      );
      return false;
    }
  }

  Future<void> handBack(int id) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isSubmitting) return;
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearDeliveryWarning: true,
    );
    try {
      final closed = await client.handBackHandoff(id);
      final nextList = state.openOnly
          ? state.handoffs.where((h) => h.id != id).toList(growable: false)
          : _replaceItem(state.handoffs, closed);
      state = state.copyWith(
        isSubmitting: false,
        handoffs: nextList,
        selectedDetail: state.selectedDetail?.handoff.id == id
            ? HandoffDetailResponse(
                handoff: closed,
                events: state.selectedDetail!.events,
              )
            : state.selectedDetail,
      );
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: formatHandoffError(e, action: 'hand_back'),
      );
    }
  }

  List<HandoffItem> _replaceItem(List<HandoffItem> list, HandoffItem updated) {
    var found = false;
    final next = [
      for (final item in list)
        if (item.id == updated.id)
          () {
            found = true;
            return updated;
          }()
        else
          item,
    ];
    if (!found && (!state.openOnly || updated.isOpen)) {
      next.add(updated);
    }
    return next;
  }
}

final handoffsProvider = NotifierProvider<HandoffsNotifier, HandoffsState>(
  HandoffsNotifier.new,
);
