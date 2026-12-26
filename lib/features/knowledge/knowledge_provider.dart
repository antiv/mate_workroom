import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exceptions.dart';
import '../servers/server_providers.dart';
import 'knowledge_models.dart';
import 'local_knowledge_sync_service.dart';

class LocalKnowledgeState {
  const LocalKnowledgeState({
    this.isLoading = false,
    this.sources = const [],
    this.limits = const LocalKnowledgeLimits(),
    this.folderBindings = const {},
    this.syncingSourceId,
    this.syncProgressText,
    this.lastSyncBySourceId = const {},
    this.errorMessage,
  });

  final bool isLoading;
  final List<LocalKnowledgeSource> sources;
  final LocalKnowledgeLimits limits;
  final Map<int, String> folderBindings;
  final int? syncingSourceId;
  final String? syncProgressText;
  final Map<int, KnowledgeSyncSummary> lastSyncBySourceId;
  final String? errorMessage;

  bool get isSyncing => syncingSourceId != null;

  LocalKnowledgeState copyWith({
    bool? isLoading,
    List<LocalKnowledgeSource>? sources,
    LocalKnowledgeLimits? limits,
    Map<int, String>? folderBindings,
    int? syncingSourceId,
    String? syncProgressText,
    Map<int, KnowledgeSyncSummary>? lastSyncBySourceId,
    String? errorMessage,
    bool clearSyncing = false,
    bool clearError = false,
  }) {
    return LocalKnowledgeState(
      isLoading: isLoading ?? this.isLoading,
      sources: sources ?? this.sources,
      limits: limits ?? this.limits,
      folderBindings: folderBindings ?? this.folderBindings,
      syncingSourceId:
          clearSyncing ? null : (syncingSourceId ?? this.syncingSourceId),
      syncProgressText:
          clearSyncing ? null : (syncProgressText ?? this.syncProgressText),
      lastSyncBySourceId: lastSyncBySourceId ?? this.lastSyncBySourceId,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class LocalKnowledgeNotifier extends Notifier<LocalKnowledgeState> {
  @override
  LocalKnowledgeState build() {
    ref.watch(authProvider);
    return const LocalKnowledgeState();
  }

  String _bindingKey(int sourceId) {
    final serverId = ref.read(authProvider).activeServerId ?? 'default';
    return '$serverId::$sourceId';
  }

  Future<void> refresh({String? agent}) async {
    final auth = ref.read(authProvider);
    final client = auth.apiClient;
    if (client == null) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final resp = await client.listLocalKnowledgeSources(agent: agent);
      final rawBindings =
          await ref.read(localSettingsProvider).getLocalKnowledgeFolders();
      final serverId = auth.activeServerId ?? 'default';
      final prefix = '$serverId::';
      final parsedBindings = <int, String>{};
      for (final entry in rawBindings.entries) {
        if (entry.key.startsWith(prefix)) {
          final id = int.tryParse(entry.key.substring(prefix.length));
          if (id != null) {
            parsedBindings[id] = entry.value;
          }
        }
      }
      state = state.copyWith(
        isLoading: false,
        sources: resp.sources,
        limits: resp.limits,
        folderBindings: parsedBindings,
      );
    } on NotFoundException {
      state = state.copyWith(
        isLoading: false,
        sources: const [],
        errorMessage:
            'This MATE server does not support local folder knowledge sources.',
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load knowledge sources: $e',
      );
    }
  }

  Future<LocalKnowledgeSource?> createAndSyncFolder({
    required String agent,
    required String name,
    required FolderScanSummary scan,
  }) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null || state.isSyncing) return null;
    state = state.copyWith(clearError: true);
    try {
      final created = await client.createLocalKnowledgeSource(
        agent: agent,
        name: name,
      );
      await ref
          .read(localSettingsProvider)
          .setLocalKnowledgeFolder(_bindingKey(created.id), scan.folderPath);
      state = state.copyWith(
        sources: [...state.sources, created],
        folderBindings: {...state.folderBindings, created.id: scan.folderPath},
      );
      await syncSourceWithScan(created.id, scan, agentForRefresh: agent);
      return created;
    } on ConflictException catch (e) {
      state = state.copyWith(
        errorMessage:
            'Folder limit reached (${state.limits.sourcesPerProject} per project): ${e.message}',
      );
      return null;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to create folder source: $e');
      return null;
    }
  }

  Future<void> bindFolder(int sourceId, String folderPath) async {
    await ref
        .read(localSettingsProvider)
        .setLocalKnowledgeFolder(_bindingKey(sourceId), folderPath);
    state = state.copyWith(
      folderBindings: {...state.folderBindings, sourceId: folderPath},
    );
  }

  Future<KnowledgeSyncSummary?> syncSource(
    int sourceId, {
    String? agentForRefresh,
  }) async {
    final folderPath = state.folderBindings[sourceId];
    if (folderPath == null || folderPath.isEmpty) {
      state = state.copyWith(
        errorMessage:
            'No local folder is linked to this source on this device. Bind a folder first.',
      );
      return null;
    }
    state = state.copyWith(
      syncingSourceId: sourceId,
      syncProgressText: 'Scanning folder…',
      clearError: true,
    );
    try {
      final scan = await LocalKnowledgeSyncService.scanFolder(
        folderPath,
        limits: state.limits,
      );
      return await syncSourceWithScan(
        sourceId,
        scan,
        agentForRefresh: agentForRefresh,
      );
    } catch (e) {
      state = state.copyWith(
        clearSyncing: true,
        errorMessage: 'Folder scan failed: $e',
      );
      return null;
    }
  }

  Future<KnowledgeSyncSummary?> syncSourceWithScan(
    int sourceId,
    FolderScanSummary scan, {
    String? agentForRefresh,
  }) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return null;

    state = state.copyWith(
      syncingSourceId: sourceId,
      syncProgressText:
          'Sending manifest (${scan.files.length} file${scan.files.length == 1 ? '' : 's'})…',
      clearError: true,
    );

    try {
      final manifest = scan.files
          .map((f) => f.toManifestEntry())
          .toList(growable: false);
      final manifestRes =
          await client.syncLocalKnowledgeManifest(sourceId, manifest);

      final byPath = {for (final f in scan.files) f.relativePath: f};
      final toUpload = [
        for (final path in manifestRes.send)
          if (byPath[path] != null) byPath[path]!.toDocumentPayload(),
      ];

      final batches = LocalKnowledgeSyncService.chunkDocumentsForUpload(
        toUpload,
        maxBatchCount: state.limits.batch,
      );

      var written = 0;
      var unchanged = 0;
      for (var i = 0; i < batches.length; i++) {
        state = state.copyWith(
          syncProgressText:
              'Uploading batch ${i + 1}/${batches.length} (${toUpload.length} files)…',
        );
        final res =
            await client.uploadLocalKnowledgeDocuments(sourceId, batches[i]);
        written += res.written;
        unchanged += res.unchanged;
      }

      final summary = KnowledgeSyncSummary(
        written: written,
        unchanged: unchanged,
        kept: manifestRes.kept,
        deleted: manifestRes.deleted,
        skippedCount: scan.skipped.length,
      );

      state = state.copyWith(
        clearSyncing: true,
        lastSyncBySourceId: {...state.lastSyncBySourceId, sourceId: summary},
      );
      await refresh(agent: agentForRefresh);
      return summary;
    } on PayloadTooLargeException catch (e) {
      state = state.copyWith(
        clearSyncing: true,
        errorMessage: 'Server limit exceeded: ${e.message}',
      );
      return null;
    } catch (e) {
      state = state.copyWith(
        clearSyncing: true,
        errorMessage: 'Sync failed: $e',
      );
      return null;
    }
  }

  Future<void> setSharing(
    int sourceId, {
    required bool share,
  }) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    state = state.copyWith(clearError: true);
    try {
      final updated =
          await client.setLocalKnowledgeSharing(sourceId, share: share);
      state = state.copyWith(
        sources: [
          for (final s in state.sources)
            if (s.id == sourceId) updated else s,
        ],
      );
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Failed to update sharing: $e',
      );
    }
  }

  Future<void> deleteSource(int sourceId) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    state = state.copyWith(clearError: true);
    try {
      await client.deleteLocalKnowledgeSource(sourceId);
      await ref
          .read(localSettingsProvider)
          .removeLocalKnowledgeFolder(_bindingKey(sourceId));
      final nextBindings = Map<int, String>.from(state.folderBindings)
        ..remove(sourceId);
      state = state.copyWith(
        sources: state.sources.where((s) => s.id != sourceId).toList(),
        folderBindings: nextBindings,
      );
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Failed to delete folder source: $e',
      );
    }
  }
}

final localKnowledgeProvider =
    NotifierProvider<LocalKnowledgeNotifier, LocalKnowledgeState>(
  LocalKnowledgeNotifier.new,
);
