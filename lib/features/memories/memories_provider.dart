import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exceptions.dart';
import '../chat/chat_providers.dart';
import '../servers/server_providers.dart';
import 'memory_models.dart';

class MemoriesState {
  const MemoriesState({
    this.isLoading = false,
    this.isSaving = false,
    this.isDeleting = false,
    this.memories = const [],
    this.memoryBlocks = const [],
    this.memoryBlocksForbidden = false,
    this.agentFilter,
    this.errorMessage,
  });

  final bool isLoading;
  final bool isSaving;
  final bool isDeleting;
  final List<AgentMemoryItem> memories;
  final List<MemoryBlockItem> memoryBlocks;
  final bool memoryBlocksForbidden;
  final String? agentFilter;
  final String? errorMessage;

  MemoriesState copyWith({
    bool? isLoading,
    bool? isSaving,
    bool? isDeleting,
    List<AgentMemoryItem>? memories,
    List<MemoryBlockItem>? memoryBlocks,
    bool? memoryBlocksForbidden,
    String? agentFilter,
    String? errorMessage,
    bool clearAgentFilter = false,
    bool clearError = false,
  }) {
    return MemoriesState(
      isLoading: isLoading ?? this.isLoading,
      isSaving: isSaving ?? this.isSaving,
      isDeleting: isDeleting ?? this.isDeleting,
      memories: memories ?? this.memories,
      memoryBlocks: memoryBlocks ?? this.memoryBlocks,
      memoryBlocksForbidden:
          memoryBlocksForbidden ?? this.memoryBlocksForbidden,
      agentFilter: clearAgentFilter ? null : (agentFilter ?? this.agentFilter),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class MemoriesNotifier extends Notifier<MemoriesState> {
  @override
  MemoriesState build() {
    ref.watch(authProvider);
    return const MemoriesState();
  }

  Future<void> setAgentFilter(String? agent) async {
    final clean =
        (agent != null && agent.trim().isNotEmpty) ? agent.trim() : null;
    state = state.copyWith(
      agentFilter: clean,
      clearAgentFilter: clean == null,
    );
    await refresh();
  }

  /// Opens the Memories view defaulting to [activeAgent] when available.
  Future<void> openForAgent(String? activeAgent) async {
    final clean = (activeAgent != null && activeAgent.trim().isNotEmpty)
        ? activeAgent.trim()
        : null;
    state = state.copyWith(
      agentFilter: clean,
      clearAgentFilter: clean == null,
    );
    await refresh();
  }

  Future<void> refresh({List<String>? availableAgents}) async {
    final auth = ref.read(authProvider);
    final client = auth.apiClient;
    if (client == null) return;

    state = state.copyWith(isLoading: true, clearError: true);

    final filter = state.agentFilter;
    final supportsPersonal = auth.serverInfo?.supportsMemories ?? true;

    List<AgentMemoryItem> personalMemories = const [];
    String? personalError;
    if (supportsPersonal) {
      try {
        personalMemories = await client.listMemories(agent: filter);
      } on NotFoundException {
        personalMemories = const [];
      } catch (e) {
        personalError = 'Failed to load personal memories: $e';
      }
    }

    // Load Memory Blocks for the filtered agent or across workspace agents.
    final chatAgents = availableAgents ??
        ref.read(chatProvider).agents.map((a) => a.name).toList();
    final targetAgents = filter != null
        ? <String>[filter]
        : chatAgents;

    var blocksForbidden = false;
    final byBlockId = <String, MemoryBlockItem>{};
    if (targetAgents.isNotEmpty) {
      var anySucceeded = false;
      var sawForbidden = false;
      await Future.wait(
        targetAgents.map((agentName) async {
          try {
            final blocks = await client.listMemoryBlocks(agentName);
            anySucceeded = true;
            for (final block in blocks) {
              final existing = byBlockId[block.id];
              if (existing == null) {
                byBlockId[block.id] = block;
              } else if (!existing.displayAgents.contains(agentName)) {
                byBlockId[block.id] = existing.copyWith(
                  agents: [...existing.displayAgents, agentName],
                );
              }
            }
          } on ForbiddenException {
            sawForbidden = true;
          } on NotFoundException {
            // Agent may not have memory blocks enabled or server lacks route.
          } catch (_) {
            // Ignore per-agent fetch errors when aggregating across agents.
          }
        }),
      );
      blocksForbidden = sawForbidden && !anySucceeded;
    }

    final sortedBlocks = byBlockId.values.toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));

    if (!ref.mounted) return;
    state = state.copyWith(
      isLoading: false,
      memories: personalMemories,
      memoryBlocks: sortedBlocks,
      memoryBlocksForbidden: blocksForbidden,
      errorMessage: personalError,
    );
  }

  Future<void> deleteMemory(int id) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isDeleting) return;
    state = state.copyWith(isDeleting: true, clearError: true);
    try {
      await client.deleteMemory(id);
      if (!ref.mounted) return;
      state = state.copyWith(
        isDeleting: false,
        memories:
            state.memories.where((m) => m.id != id).toList(growable: false),
      );
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isDeleting: false,
        errorMessage: 'Failed to delete memory: $e',
      );
    }
  }

  Future<int> deleteAll() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isDeleting) return 0;
    state = state.copyWith(isDeleting: true, clearError: true);
    try {
      final deleted = await client.deleteAllMemories(agent: state.agentFilter);
      if (!ref.mounted) return deleted;
      state = state.copyWith(
        isDeleting: false,
        memories: const [],
      );
      return deleted;
    } catch (e) {
      if (!ref.mounted) return 0;
      state = state.copyWith(
        isDeleting: false,
        errorMessage: 'Failed to clear memories: $e',
      );
      return 0;
    }
  }

  Future<bool> createMemoryBlock({
    required String agentName,
    required String label,
    required String value,
    String? description,
    int? characterLimit,
    bool readOnly = false,
  }) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isSaving) return false;
    state = state.copyWith(isSaving: true, clearError: true);
    try {
      await client.createMemoryBlock(
        agentName,
        label: label,
        value: value,
        description: description,
        characterLimit: characterLimit,
        readOnly: readOnly,
      );
      if (!ref.mounted) return true;
      state = state.copyWith(isSaving: false);
      await refresh();
      return true;
    } catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isSaving: false,
        errorMessage: 'Failed to create memory block: $e',
      );
      return false;
    }
  }

  Future<bool> updateMemoryBlock({
    required MemoryBlockItem block,
    required String value,
    String? description,
    int? characterLimit,
    required bool readOnly,
  }) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isSaving) return false;
    state = state.copyWith(isSaving: true, clearError: true);
    try {
      await client.updateMemoryBlock(
        block.agentName,
        block.id,
        value: value,
        description: description,
        characterLimit: characterLimit,
        readOnly: readOnly,
        preserveOnMigration: block.preserveOnMigration,
      );
      if (!ref.mounted) return true;
      state = state.copyWith(isSaving: false);
      await refresh();
      return true;
    } catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isSaving: false,
        errorMessage: 'Failed to update memory block: $e',
      );
      return false;
    }
  }

  Future<void> deleteMemoryBlock(MemoryBlockItem block) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isDeleting) return;
    state = state.copyWith(isDeleting: true, clearError: true);
    try {
      await client.deleteMemoryBlock(block.agentName, block.id);
      if (!ref.mounted) return;
      state = state.copyWith(
        isDeleting: false,
        memoryBlocks: state.memoryBlocks
            .where((b) => b.id != block.id)
            .toList(growable: false),
      );
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isDeleting: false,
        errorMessage: 'Failed to delete memory block: $e',
      );
    }
  }
}

final memoriesProvider = NotifierProvider<MemoriesNotifier, MemoriesState>(
  MemoriesNotifier.new,
);
