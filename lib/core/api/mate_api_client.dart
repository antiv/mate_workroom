import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/token_storage.dart';
import '../models/approval_models.dart';
import '../models/chat_models.dart';
import '../models/server_models.dart';
import '../../features/handoffs/handoff_models.dart';
import '../../features/knowledge/knowledge_models.dart';
import '../../features/memories/memory_models.dart';
import 'api_exceptions.dart';
import 'sse_client.dart';

class MateApiClient {
  MateApiClient({
    required this.serverId,
    required this.baseUri,
    required this.tokenStorage,
    this.workspaceId,
    this.clientId = 'mate-desktop',
    this.onSessionExpired,
    http.Client? httpClient,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null;

  final String serverId;
  final Uri baseUri;
  final TokenStorage tokenStorage;
  final String clientId;
  final void Function()? onSessionExpired;
  final http.Client _httpClient;
  final bool _ownsClient;

  int? workspaceId;

  Completer<TokenPair>? _refreshCompleter;

  static Uri normalizeBaseUrl(String rawUrl) {
    var trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Server URL cannot be empty.');
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    final uri = Uri.parse(trimmed);
    if (!uri.hasAuthority || uri.host.isEmpty) {
      throw FormatException('Invalid server URL: $rawUrl');
    }
    return uri;
  }

  Uri _resolve(String path, [Map<String, String>? queryParameters]) {
    final cleanBase = baseUri.toString().replaceAll(RegExp(r'/+$'), '');
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$cleanBase$cleanPath');
    if (queryParameters == null || queryParameters.isEmpty) {
      return uri;
    }
    return uri.replace(queryParameters: queryParameters);
  }

  /// Unauthenticated server discovery: `GET /api/client/info`.
  Future<ServerInfo> getClientInfo() async {
    final response = await _httpClient.get(
      _resolve('/api/client/info'),
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode == 404) {
      throw const UnsupportedServerException(
        'This MATE server does not support /api/client/info (requires MATE 2.3+).',
      );
    }
    if (response.statusCode != 200) {
      throw _buildException(response.statusCode, response.body);
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return ServerInfo.fromJson(decoded);
  }

  Future<ClientMe> getMe() async {
    final json = await _sendJson('GET', '/api/client/me');
    return ClientMe.fromJson(json as Map<String, dynamic>);
  }

  Future<WorkspacesResponse> getWorkspaces() async {
    final json = await _sendJson('GET', '/dashboard/api/workspaces');
    return WorkspacesResponse.fromJson(json as Map<String, dynamic>);
  }

  Future<PaletteResponse> getPalette() async {
    final json = await _sendJson('GET', '/dashboard/api/palette');
    return PaletteResponse.fromJson(json as Map<String, dynamic>);
  }

  /// Lists only runnable root agents in the current workspace (`GET /list-apps`).
  Future<List<String>> listApps() async {
    final json = await _sendJson('GET', '/list-apps');
    if (json is List) {
      return json.map((e) => e.toString()).toList(growable: false);
    }
    return const [];
  }

  Future<SessionInfo> createSession({
    required String agent,
    required String userId,
  }) async {
    final path =
        '/apps/${Uri.encodeComponent(agent)}/users/${Uri.encodeComponent(userId)}/sessions';
    final json = await _sendJson('POST', path, body: const <String, dynamic>{});
    return SessionInfo.fromJson(json as Map<String, dynamic>);
  }

  Future<List<SessionInfo>> listSessions({
    required String agent,
    required String userId,
  }) async {
    final path =
        '/apps/${Uri.encodeComponent(agent)}/users/${Uri.encodeComponent(userId)}/sessions';
    final json = await _sendJson('GET', path);
    if (json is List) {
      return json
          .whereType<Map<String, dynamic>>()
          .map(SessionInfo.fromJson)
          .toList(growable: false);
    }
    return const [];
  }

  /// MATE 2.6+ paged session list:
  /// `GET /dashboard/api/workroom/sessions?agent=...&q=...&offset=0&limit=20`.
  /// Throws [NotFoundException] on servers predating 2.6.
  Future<PagedSessionsResponse> listWorkroomSessions({
    required String agent,
    String userId = '',
    String? query,
    int offset = 0,
    int limit = 20,
  }) async {
    final json = await _sendJson(
      'GET',
      '/dashboard/api/workroom/sessions',
      queryParameters: {
        'agent': agent,
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        'offset': '$offset',
        'limit': '$limit',
      },
    );
    if (json is! Map<String, dynamic> || json['sessions'] is! List) {
      throw const NotFoundException(
        message: 'Paged workroom sessions route is not supported by this server.',
      );
    }
    return PagedSessionsResponse.fromJson(
      json,
      agentName: agent,
      userId: userId,
    );
  }

  Future<SessionInfo> getSession({
    required String agent,
    required String userId,
    required String sessionId,
  }) async {
    final path =
        '/apps/${Uri.encodeComponent(agent)}/users/${Uri.encodeComponent(userId)}/sessions/${Uri.encodeComponent(sessionId)}';
    final json = await _sendJson('GET', path);
    return SessionInfo.fromJson(json as Map<String, dynamic>);
  }

  Future<void> deleteSession({
    required String agent,
    required String userId,
    required String sessionId,
  }) async {
    final path =
        '/apps/${Uri.encodeComponent(agent)}/users/${Uri.encodeComponent(userId)}/sessions/${Uri.encodeComponent(sessionId)}';
    await _sendRaw('DELETE', path);
  }

  Future<String> generateSessionTitle({
    required String agent,
    required String userId,
    required String sessionId,
  }) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/workroom/title',
      body: {
        'agent': agent,
        'user_id': userId,
        'session_id': sessionId,
      },
    );
    return ((json as Map<String, dynamic>)['title'] as String?) ?? '';
  }

  /// Downloads an agent-produced artifact from
  /// `GET /api/widget/artifacts/{agent}/{user_id}/{session_id}/{name}/{version}`.
  Future<ArtifactData> getArtifact({
    required String agent,
    required String userId,
    required String sessionId,
    required String name,
    required int version,
  }) async {
    final path =
        '/api/widget/artifacts/${Uri.encodeComponent(agent)}/${Uri.encodeComponent(userId)}/${Uri.encodeComponent(sessionId)}/${Uri.encodeComponent(name)}/$version';
    final json = await _sendJson('GET', path) as Map<String, dynamic>;
    final inline = (json['inlineData'] ?? json['inline_data'])
        as Map<String, dynamic>?;
    final mimeType = (inline?['mimeType'] as String?) ??
        (inline?['mime_type'] as String?) ??
        'application/octet-stream';
    final b64 = (inline?['data'] as String?) ?? '';
    return ArtifactData(
      name: name,
      version: version,
      mimeType: mimeType,
      bytes: base64Decode(b64),
    );
  }

  /// Inbox approvals waiting on the caller (`GET /dashboard/api/approvals`).
  Future<ApprovalsInboxResponse> getInboxApprovals({
    String status = 'pending',
    bool inbox = true,
  }) async {
    final json = await _sendJson(
      'GET',
      '/dashboard/api/approvals',
      queryParameters: {
        'status': status,
        'inbox': inbox.toString(),
      },
    ) as Map<String, dynamic>;
    return ApprovalsInboxResponse.fromJson(json);
  }

  /// Approves or rejects an inbox approval request
  /// (`POST /dashboard/api/approvals/{id}/decide`).
  Future<ApprovalDecisionResponse> decideApproval({
    required int id,
    required String decision, // 'approve' | 'reject'
    String? note,
  }) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/approvals/$id/decide',
      body: {
        'decision': decision,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      },
    ) as Map<String, dynamic>;
    return ApprovalDecisionResponse.fromJson(json);
  }

  /// Checks whether inline chat approval calls were decided from the inbox
  /// (`GET /dashboard/api/approvals/chat`).
  Future<Map<String, dynamic>> getChatApprovals({
    required String appName,
    required String sessionId,
    required List<String> callIds,
  }) async {
    final json = await _sendJson(
      'GET',
      '/dashboard/api/approvals/chat',
      queryParameters: {
        'app_name': appName,
        'session_id': sessionId,
        'calls': callIds.join(','),
      },
    );
    return (json as Map<String, dynamic>?) ?? const {};
  }

  /// Polls background notifications (`GET /api/client/notifications`).
  Future<ClientNotificationsResponse> getNotifications({String? since}) async {
    final json = await _sendJson(
      'GET',
      '/api/client/notifications',
      queryParameters: {
        if (since != null && since.isNotEmpty) 'since': since,
      },
    ) as Map<String, dynamic>;
    return ClientNotificationsResponse.fromJson(json);
  }

  /// Opens the live notifications SSE stream
  /// (`GET /api/client/notifications/stream?since=...`, requires `operator_inbox`).
  ///
  /// Yields [NotificationsBatchEvent] on `event: notifications` and
  /// [NotificationsStreamEndEvent] on `event: end` (with `next_since`).
  /// Throws [ApiException] (e.g. `429` when `MAX_STREAMS` is reached) on HTTP error.
  Stream<NotificationStreamEvent> streamNotifications({String? since}) {
    final controller = StreamController<NotificationStreamEvent>();
    StreamSubscription<SseFrame>? sseSub;
    http.Client? streamClient;
    var cancelled = false;

    void closeStreamClient() {
      final c = streamClient;
      streamClient = null;
      if (c != null) {
        try {
          c.close();
        } catch (_) {}
      }
    }

    Future<http.StreamedResponse> openRequest(
      String accessToken,
      http.Client client,
    ) {
      final uri = _resolve(
        '/api/client/notifications/stream',
        {if (since != null && since.isNotEmpty) 'since': since},
      );
      final req = http.Request('GET', uri)
        ..headers.addAll(_authHeaders(accessToken))
        ..headers['Accept'] = 'text/event-stream';
      return client.send(req);
    }

    Future<void> start() async {
      try {
        var tokens = await _requireTokens();
        if (cancelled) return;
        final activeClient = _ownsClient ? http.Client() : _httpClient;
        if (_ownsClient) {
          streamClient = activeClient;
        }

        var response = await openRequest(tokens.accessToken, activeClient);
        if (response.statusCode == 401) {
          await response.stream.drain<void>();
          tokens = await _refreshTokensSingleFlight(
            failedAccessToken: tokens.accessToken,
          );
          if (cancelled) {
            closeStreamClient();
            return;
          }
          response = await openRequest(tokens.accessToken, activeClient);
        }
        if (response.statusCode == 401) {
          final body = await response.stream.bytesToString();
          await _handleSessionExpired();
          throw UnauthorizedException(body: body);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          final body = await response.stream.bytesToString();
          throw _buildException(response.statusCode, body);
        }
        if (cancelled) {
          closeStreamClient();
          return;
        }

        sseSub = parseRawSseByteStream(response.stream).listen(
          (frame) {
            if (controller.isClosed) return;
            try {
              final decoded = jsonDecode(frame.data);
              if (decoded is! Map<String, dynamic>) return;
              if (frame.event == 'end') {
                final next = (decoded['next_since'] as String?) ?? '';
                controller.add(NotificationsStreamEndEvent(next));
              } else {
                controller.add(
                  NotificationsBatchEvent(
                    ClientNotificationsResponse.fromJson(decoded),
                  ),
                );
              }
            } catch (_) {
              // Ignore malformed notification frame.
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            closeStreamClient();
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
              controller.close();
            }
          },
          onDone: () {
            closeStreamClient();
            if (!controller.isClosed) {
              controller.close();
            }
          },
          cancelOnError: true,
        );
      } catch (error, stackTrace) {
        closeStreamClient();
        if (!controller.isClosed) {
          controller.addError(error, stackTrace);
          controller.close();
        }
      }
    }

    controller.onListen = () => unawaited(start());
    controller.onCancel = () {
      cancelled = true;
      final sub = sseSub;
      sseSub = null;
      if (sub != null) {
        unawaited(sub.cancel().catchError((_) {}));
      }
      closeStreamClient();
    };
    return controller.stream;
  }

  /// Lists handed-over conversations (`GET /dashboard/api/handoffs`).
  Future<HandoffsListResponse> listHandoffs({bool open = true}) async {
    final json = await _sendJson(
      'GET',
      '/dashboard/api/handoffs',
      queryParameters: {'open': open.toString()},
    ) as Map<String, dynamic>;
    return HandoffsListResponse.fromJson(json);
  }

  /// Loads one handed-over conversation and its events
  /// (`GET /dashboard/api/handoffs/{id}`).
  Future<HandoffDetailResponse> getHandoff(int id) async {
    final json = await _sendJson('GET', '/dashboard/api/handoffs/$id')
        as Map<String, dynamic>;
    return HandoffDetailResponse.fromJson(json);
  }

  /// Takes a waiting handed-over conversation
  /// (`POST /dashboard/api/handoffs/{id}/take`).
  Future<HandoffItem> takeHandoff(int id) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/handoffs/$id/take',
      body: const <String, dynamic>{},
    ) as Map<String, dynamic>;
    final raw = json['handoff'];
    return HandoffItem.fromJson(
      raw is Map<String, dynamic> ? raw : json,
    );
  }

  /// Sends an operator answer to a taken conversation
  /// (`POST /dashboard/api/handoffs/{id}/answer`).
  Future<HandoffAnswerResponse> answerHandoff(int id, String text) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/handoffs/$id/answer',
      body: {'text': text},
    ) as Map<String, dynamic>;
    return HandoffAnswerResponse.fromJson(json);
  }

  /// Hands a taken conversation back to the agent
  /// (`POST /dashboard/api/handoffs/{id}/hand-back`).
  Future<HandoffItem> handBackHandoff(int id) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/handoffs/$id/hand-back',
      body: const <String, dynamic>{},
    ) as Map<String, dynamic>;
    final raw = json['handoff'];
    return HandoffItem.fromJson(
      raw is Map<String, dynamic> ? raw : json,
    );
  }

  /// Lists the skills available to one root agent (`GET /api/client/skills?agent=`).
  Future<List<AgentSkillInfo>> getAgentSkills(String agent) async {
    if (agent.trim().isEmpty) return const [];
    try {
      final raw = await _sendJson(
        'GET',
        '/api/client/skills',
        queryParameters: {'agent': agent},
      );
      if (raw is Map<String, dynamic> && raw['skills'] is List) {
        return (raw['skills'] as List)
            .whereType<Map<String, dynamic>>()
            .map(AgentSkillInfo.fromJson)
            .toList(growable: false);
      }
      return const [];
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.statusCode == 403) return const [];
      return const [];
    } catch (_) {
      return const [];
    }
  }

  /// Lists stored agent memories for the signed-in user
  /// (`GET /api/client/memories[?agent=...]`).
  Future<List<AgentMemoryItem>> listMemories({String? agent}) async {
    final json = await _sendJson(
      'GET',
      '/api/client/memories',
      queryParameters: {
        if (agent != null && agent.trim().isNotEmpty) 'agent': agent.trim(),
      },
    ) as Map<String, dynamic>;
    final raw = json['memories'];
    if (raw is List) {
      return raw
          .whereType<Map<String, dynamic>>()
          .map(AgentMemoryItem.fromJson)
          .toList(growable: false);
    }
    return const [];
  }

  /// Deletes a single stored memory (`DELETE /api/client/memories/{id}`).
  Future<int> deleteMemory(int id) async {
    final json = await _sendJson('DELETE', '/api/client/memories/$id');
    if (json is Map<String, dynamic>) {
      return (json['deleted'] as num?)?.toInt() ?? 1;
    }
    return 1;
  }

  /// Deletes all memories for the signed-in user (optionally scoped to [agent])
  /// (`DELETE /api/client/memories[?agent=...]`).
  Future<int> deleteAllMemories({String? agent}) async {
    final json = await _sendJson(
      'DELETE',
      '/api/client/memories',
      queryParameters: {
        if (agent != null && agent.trim().isNotEmpty) 'agent': agent.trim(),
      },
    );
    if (json is Map<String, dynamic>) {
      return (json['deleted'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  /// Lists project Memory Blocks accessible to [agentName]
  /// (`GET /dashboard/api/agents/{agent_name}/memory-blocks`).
  Future<List<MemoryBlockItem>> listMemoryBlocks(
    String agentName, {
    String? labelSearch,
    String? valueSearch,
  }) async {
    final encoded = Uri.encodeComponent(agentName);
    final json = await _sendJson(
      'GET',
      '/dashboard/api/agents/$encoded/memory-blocks',
      queryParameters: {
        if (labelSearch != null && labelSearch.trim().isNotEmpty)
          'label_search': labelSearch.trim(),
        if (valueSearch != null && valueSearch.trim().isNotEmpty)
          'value_search': valueSearch.trim(),
      },
    );
    if (json is Map<String, dynamic>) {
      if (json['success'] == false) {
        final msg = (json['error'] as String?) ?? 'Failed to load memory blocks';
        throw ApiException(statusCode: 400, message: msg);
      }
      final raw = json['blocks'];
      if (raw is List) {
        return raw
            .whereType<Map<String, dynamic>>()
            .map((m) => MemoryBlockItem.fromJson(m, agentName: agentName))
            .toList(growable: false);
      }
    }
    return const [];
  }

  /// Creates a Memory Block in [agentName]'s project
  /// (`POST /dashboard/api/agents/{agent_name}/memory-blocks`).
  Future<void> createMemoryBlock(
    String agentName, {
    required String label,
    required String value,
    String? description,
    int? characterLimit,
    bool readOnly = false,
    bool preserveOnMigration = false,
  }) async {
    final encoded = Uri.encodeComponent(agentName);
    final resp = await _sendForm(
      'POST',
      '/dashboard/api/agents/$encoded/memory-blocks',
      fields: {
        'label': label.trim(),
        'value': value,
        if (description != null && description.trim().isNotEmpty)
          'description': description.trim(),
        if (characterLimit != null && characterLimit > 0)
          'character_limit': '$characterLimit',
        'read_only': readOnly.toString(),
        'preserve_on_migration': preserveOnMigration.toString(),
      },
    );
    if (resp.body.isNotEmpty) {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic> && decoded['success'] == false) {
        throw ApiException(
          statusCode: 400,
          message:
              (decoded['error'] as String?) ?? 'Failed to create memory block',
        );
      }
    }
  }

  /// Updates a Memory Block (`PUT /dashboard/api/agents/{agent_name}/memory-blocks/{block_id}`).
  Future<void> updateMemoryBlock(
    String agentName,
    String blockId, {
    required String value,
    String? description,
    int? characterLimit,
    bool readOnly = false,
    bool preserveOnMigration = false,
  }) async {
    final encodedAgent = Uri.encodeComponent(agentName);
    final encodedId = Uri.encodeComponent(blockId);
    final resp = await _sendForm(
      'PUT',
      '/dashboard/api/agents/$encodedAgent/memory-blocks/$encodedId',
      fields: {
        'value': value,
        if (description != null && description.trim().isNotEmpty)
          'description': description.trim(),
        if (characterLimit != null && characterLimit > 0)
          'character_limit': '$characterLimit',
        'read_only': readOnly.toString(),
        'preserve_on_migration': preserveOnMigration.toString(),
      },
    );
    if (resp.body.isNotEmpty) {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic> && decoded['success'] == false) {
        throw ApiException(
          statusCode: 400,
          message:
              (decoded['error'] as String?) ?? 'Failed to update memory block',
        );
      }
    }
  }

  /// Deletes a Memory Block (`DELETE /dashboard/api/agents/{agent_name}/memory-blocks/{block_id}`).
  Future<void> deleteMemoryBlock(String agentName, String blockId) async {
    final encodedAgent = Uri.encodeComponent(agentName);
    final encodedId = Uri.encodeComponent(blockId);
    final resp = await _sendRaw(
      'DELETE',
      '/dashboard/api/agents/$encodedAgent/memory-blocks/$encodedId',
    );
    if (resp.body.isNotEmpty) {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic> && decoded['success'] == false) {
        throw ApiException(
          statusCode: 400,
          message:
              (decoded['error'] as String?) ?? 'Failed to delete memory block',
        );
      }
    }
  }

  /// Lists the user's own local-folder knowledge sources
  /// (`GET /api/client/knowledge/sources[?agent=...]`).
  Future<LocalKnowledgeSourcesResponse> listLocalKnowledgeSources({
    String? agent,
  }) async {
    final json = await _sendJson(
      'GET',
      '/api/client/knowledge/sources',
      queryParameters: {
        if (agent != null && agent.trim().isNotEmpty) 'agent': agent.trim(),
      },
    ) as Map<String, dynamic>;
    return LocalKnowledgeSourcesResponse.fromJson(json);
  }

  /// Creates a local-folder knowledge source in [agent]'s project
  /// (`POST /api/client/knowledge/sources`).
  Future<LocalKnowledgeSource> createLocalKnowledgeSource({
    required String agent,
    required String name,
  }) async {
    final json = await _sendJson(
      'POST',
      '/api/client/knowledge/sources',
      body: {
        'agent': agent,
        'name': name,
      },
    ) as Map<String, dynamic>;
    return LocalKnowledgeSource.fromJson(json);
  }

  /// Deletes a local-folder knowledge source
  /// (`DELETE /api/client/knowledge/sources/{id}`).
  Future<void> deleteLocalKnowledgeSource(int id) async {
    await _sendRaw('DELETE', '/api/client/knowledge/sources/$id');
  }

  /// Sends the full folder manifest (`path` + sha256 `hash`) to compute diffs
  /// (`POST /api/client/knowledge/sources/{id}/manifest`).
  Future<KnowledgeManifestResult> syncLocalKnowledgeManifest(
    int id,
    List<KnowledgeManifestEntry> documents,
  ) async {
    final json = await _sendJson(
      'POST',
      '/api/client/knowledge/sources/$id/manifest',
      body: {
        'documents': documents.map((d) => d.toJson()).toList(growable: false),
      },
    ) as Map<String, dynamic>;
    return KnowledgeManifestResult.fromJson(json);
  }

  /// Uploads a batch of changed/new documents (at most 20 per call)
  /// (`PUT /api/client/knowledge/sources/{id}/documents`).
  Future<KnowledgeDocumentsUploadResult> uploadLocalKnowledgeDocuments(
    int id,
    List<KnowledgeDocumentPayload> documents,
  ) async {
    final json = await _sendJson(
      'PUT',
      '/api/client/knowledge/sources/$id/documents',
      body: {
        'documents': documents.map((d) => d.toJson()).toList(growable: false),
      },
    ) as Map<String, dynamic>;
    return KnowledgeDocumentsUploadResult.fromJson(json);
  }

  /// Requests sharing a folder source with the project or makes it private again
  /// (`PUT /api/client/knowledge/sources/{id}/sharing`).
  Future<LocalKnowledgeSource> setLocalKnowledgeSharing(
    int id, {
    required bool share,
  }) async {
    final json = await _sendJson(
      'PUT',
      '/api/client/knowledge/sources/$id/sharing',
      body: {'share': share},
    ) as Map<String, dynamic>;
    return LocalKnowledgeSource.fromJson(json);
  }

  /// Fetches an agent's model, context window, compaction/cache config, and
  /// setup token breakdown (`GET /api/client/context?agent=<name>`).
  /// Returns `null` on 404/403 (older servers without `session_context` or
  /// non-root agents).
  Future<AgentContextInfo?> getAgentContext(String agent) async {
    if (agent.trim().isEmpty) return null;
    try {
      final raw = await _sendJson(
        'GET',
        '/api/client/context',
        queryParameters: {'agent': agent},
      );
      if (raw is Map<String, dynamic>) {
        return AgentContextInfo.fromJson(raw);
      }
      return null;
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.statusCode == 403) return null;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Searches the caller's sessions for an agent by message content
  /// (`GET /dashboard/api/workroom/sessions/search`).
  Future<List<Map<String, dynamic>>> searchSessions({
    required String agent,
    required String query,
  }) async {
    final json = await _sendJson(
      'GET',
      '/dashboard/api/workroom/sessions/search',
      queryParameters: {
        'agent': agent,
        'q': query,
      },
    ) as Map<String, dynamic>;
    final raw = json['sessions'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList(growable: false);
    }
    return const [];
  }

  /// Submits a thumbs up/down rating on a chat message
  /// (`POST /dashboard/api/feedback`).
  Future<void> submitFeedback({
    required String sessionId,
    required String messageId,
    required String rating, // 'up' | 'down'
    required String agentName,
    required String userId,
  }) async {
    await _sendJson(
      'POST',
      '/dashboard/api/feedback',
      body: {
        'session_id': sessionId,
        'message_id': messageId,
        'rating': rating,
        'agent_name': agentName,
        'user_id': userId,
      },
    );
  }

  /// Fetches existing ratings for a session (`GET /dashboard/api/feedback`).
  Future<Map<String, String>> getSessionFeedback(String sessionId) async {
    final json = await _sendJson(
      'GET',
      '/dashboard/api/feedback',
      queryParameters: {'session_id': sessionId},
    ) as Map<String, dynamic>;
    final raw = json['ratings'];
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return const {};
  }

  /// `GET /dashboard/api/apps` — lists the signed-in user's connected apps/devices.
  Future<List<ConnectedApp>> listConnectedApps() async {
    final json = await _sendJson('GET', '/dashboard/api/apps')
        as Map<String, dynamic>;
    final raw = json['apps'];
    if (raw is List) {
      return raw
          .whereType<Map<String, dynamic>>()
          .map(ConnectedApp.fromJson)
          .toList(growable: false);
    }
    return const [];
  }

  /// `DELETE /dashboard/api/apps/{app_id}` — revokes a connected app/device.
  Future<void> revokeConnectedApp(int appId) async {
    await _sendRaw('DELETE', '/dashboard/api/apps/$appId');
  }

  /// `GET /dashboard/api/skills` — lists the workspace's skills (admin/owner).
  Future<List<WorkspaceSkillSummary>> listSkills() async {
    final json = await _sendJson('GET', '/dashboard/api/skills')
        as Map<String, dynamic>;
    final raw = json['skills'];
    if (raw is List) {
      return raw
          .whereType<Map<String, dynamic>>()
          .map(WorkspaceSkillSummary.fromJson)
          .toList(growable: false);
    }
    return const [];
  }

  /// `GET /dashboard/api/skills/catalog` — lists MATE's built-in skill catalog.
  Future<List<SkillCatalogItem>> getSkillCatalog() async {
    final json = await _sendJson('GET', '/dashboard/api/skills/catalog')
        as Map<String, dynamic>;
    final raw = json['skills'];
    if (raw is List) {
      return raw
          .whereType<Map<String, dynamic>>()
          .map(SkillCatalogItem.fromJson)
          .toList(growable: false);
    }
    return const [];
  }

  /// `GET /dashboard/api/skills/{id}` — loads a skill's full `SKILL.md` and files.
  Future<WorkspaceSkillDetail> getSkill(int skillId) async {
    final json = await _sendJson('GET', '/dashboard/api/skills/$skillId')
        as Map<String, dynamic>;
    final raw = json['skill'] as Map<String, dynamic>? ?? json;
    return WorkspaceSkillDetail.fromJson(raw);
  }

  /// `POST /dashboard/api/skills` — creates a new skill in the workspace.
  Future<WorkspaceSkillDetail> createSkill({
    required String skillMd,
    Map<String, String> files = const {},
  }) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/skills',
      body: {
        'skill_md': skillMd,
        'files': files,
      },
    ) as Map<String, dynamic>;
    final raw = json['skill'] as Map<String, dynamic>? ?? json;
    return WorkspaceSkillDetail.fromJson(raw);
  }

  /// `PUT /dashboard/api/skills/{id}` — updates a skill and reloads agents using it.
  Future<WorkspaceSkillDetail> updateSkill(
    int skillId, {
    required String skillMd,
    Map<String, String> files = const {},
  }) async {
    final json = await _sendJson(
      'PUT',
      '/dashboard/api/skills/$skillId',
      body: {
        'skill_md': skillMd,
        'files': files,
      },
    ) as Map<String, dynamic>;
    final raw = json['skill'] as Map<String, dynamic>? ?? json;
    return WorkspaceSkillDetail.fromJson(raw);
  }

  /// `DELETE /dashboard/api/skills/{id}` — deletes a skill (409 if in use).
  Future<void> deleteSkill(int skillId) async {
    await _sendRaw('DELETE', '/dashboard/api/skills/$skillId');
  }

  /// `POST /dashboard/api/skills/generate` — drafts a skill using the server's model.
  Future<GeneratedSkillDraft> generateSkill(String request) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/skills/generate',
      body: {'request': request},
    ) as Map<String, dynamic>;
    return GeneratedSkillDraft.fromJson(json);
  }

  /// `GET /dashboard/api/agents` — lists workspace agent configs (admin/owner).
  Future<List<DashboardAgentConfig>> listAgentConfigs() async {
    final json = await _sendJson('GET', '/dashboard/api/agents')
        as Map<String, dynamic>;
    final raw = json['configs'];
    if (raw is List) {
      return raw
          .whereType<Map<String, dynamic>>()
          .map(DashboardAgentConfig.fromJson)
          .where((a) => a.id > 0 && a.name.isNotEmpty)
          .toList(growable: false);
    }
    return const [];
  }

  /// Updates an agent's `tool_config.skills` via `PUT /dashboard/api/agents/{id}`
  /// (`application/x-www-form-urlencoded`), preserving all other fields verbatim.
  Future<void> setAgentSkills(
    DashboardAgentConfig agent,
    List<String> skills,
  ) async {
    final raw = agent.raw;
    Map<String, dynamic> toolMap = <String, dynamic>{};
    final rawToolCfg = raw['tool_config'];
    if (rawToolCfg is Map<String, dynamic>) {
      toolMap = Map<String, dynamic>.from(rawToolCfg);
    } else if (rawToolCfg is String && rawToolCfg.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawToolCfg);
        if (decoded is Map<String, dynamic>) {
          toolMap = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    if (skills.isEmpty) {
      toolMap.remove('skills');
    } else {
      toolMap['skills'] = skills;
    }

    String jsonStrField(dynamic v) {
      if (v == null) return '';
      if (v is String) return v;
      return jsonEncode(v);
    }

    String strField(dynamic v) => v == null ? '' : v.toString();

    final fields = <String, String>{
      'name': strField(raw['name'] ?? agent.name),
      'type': strField(raw['type'] ?? agent.type),
      'project_id': strField(raw['project_id']),
      if (raw['model_name'] != null) 'model_name': strField(raw['model_name']),
      if (raw['model_base_url'] != null)
        'model_base_url': strField(raw['model_base_url']),
      if (raw['model_api_key'] != null)
        'model_api_key': strField(raw['model_api_key']),
      if (raw['fallback_model'] != null)
        'fallback_model': strField(raw['fallback_model']),
      if (raw['ai_disclosure'] != null)
        'ai_disclosure': strField(raw['ai_disclosure']),
      if (raw['ai_disclosure_waiver'] != null)
        'ai_disclosure_waiver': strField(raw['ai_disclosure_waiver']),
      'description': strField(raw['description'] ?? agent.description),
      'instruction': strField(raw['instruction']),
      'parent_agents': jsonStrField(raw['parent_agents'] ?? const []),
      if (raw['allowed_for_roles'] != null)
        'allowed_for_roles': jsonStrField(raw['allowed_for_roles']),
      'tool_config': toolMap.isEmpty ? '' : jsonEncode(toolMap),
      'mcp_servers_config': jsonStrField(raw['mcp_servers_config']),
      'planner_config': jsonStrField(raw['planner_config']),
      'generate_content_config': jsonStrField(raw['generate_content_config']),
      'input_schema': jsonStrField(raw['input_schema']),
      'output_schema': jsonStrField(raw['output_schema']),
      'include_contents': strField(raw['include_contents']),
      'guardrail_config': jsonStrField(raw['guardrail_config']),
      'max_iterations': strField(raw['max_iterations']),
      'disabled': (raw['disabled'] == true).toString(),
      'hardcoded': (raw['hardcoded'] == true).toString(),
      'expose_as_model': (raw['expose_as_model'] == true).toString(),
      'debug_mode': (raw['debug_mode'] == true).toString(),
    };

    await _sendForm('PUT', '/dashboard/api/agents/${agent.id}', fields: fields);
  }

  /// `GET /dashboard/api/projects` — lists projects in the current workspace.
  Future<List<DashboardProject>> listProjects() async {
    final json = await _sendJson('GET', '/dashboard/api/projects')
        as Map<String, dynamic>;
    final raw = json['projects'];
    if (raw is List) {
      return raw
          .whereType<Map<String, dynamic>>()
          .map(DashboardProject.fromJson)
          .where((p) => p.id > 0 && p.name.isNotEmpty)
          .toList(growable: false);
    }
    return const [];
  }

  /// `POST /dashboard/api/agents/generate` — drafts an agent config from a
  /// plain-language [prompt] using the server's generator model (admin-only).
  Future<GeneratedAgentDraft> generateAgent({
    required String prompt,
    int? projectId,
  }) async {
    final json = await _sendJson(
      'POST',
      '/dashboard/api/agents/generate',
      body: {
        'prompt': prompt,
        'project_id': ?projectId,
      },
    ) as Map<String, dynamic>;
    return GeneratedAgentDraft.fromJson(json);
  }

  /// `POST /dashboard/api/agents` — creates a new agent config (form-encoded).
  Future<void> createAgent({
    required String name,
    String type = 'llm',
    required int projectId,
    String? modelName,
    required String description,
    required String instruction,
    Map<String, dynamic> toolConfig = const {},
    List<String> parentAgents = const [],
    String? allowedForRoles,
    bool exposeAsModel = false,
    bool debugMode = false,
  }) async {
    final fields = <String, String>{
      'name': name.trim(),
      'type': type.trim().isEmpty ? 'llm' : type.trim(),
      'project_id': '$projectId',
      if (modelName != null && modelName.trim().isNotEmpty)
        'model_name': modelName.trim(),
      'description': description.trim(),
      'instruction': instruction.trim(),
      'parent_agents': jsonEncode(parentAgents),
      if (allowedForRoles != null && allowedForRoles.trim().isNotEmpty)
        'allowed_for_roles': allowedForRoles.trim(),
      'tool_config': toolConfig.isEmpty ? '' : jsonEncode(toolConfig),
      'mcp_servers_config': '',
      'planner_config': '',
      'generate_content_config': '',
      'input_schema': '',
      'output_schema': '',
      'include_contents': '',
      'guardrail_config': '',
      'max_iterations': '',
      'disabled': 'false',
      'hardcoded': 'false',
      'expose_as_model': exposeAsModel.toString(),
      'debug_mode': debugMode.toString(),
    };
    await _sendForm('POST', '/dashboard/api/agents', fields: fields);
  }

  /// `PUT /dashboard/api/agents/{id}` — updates an existing agent's core
  /// fields while preserving untouched config fields and stored secret
  /// sentinels verbatim.
  Future<void> updateAgentConfig(
    DashboardAgentConfig existing, {
    required String name,
    required int projectId,
    String? modelName,
    required String description,
    required String instruction,
    required Map<String, dynamic> toolConfig,
  }) async {
    final raw = existing.raw;

    String jsonStrField(dynamic v) {
      if (v == null) return '';
      if (v is String) return v;
      return jsonEncode(v);
    }

    String strField(dynamic v) => v == null ? '' : v.toString();

    final fields = <String, String>{
      'name': name.trim(),
      'type': strField(raw['type'] ?? existing.type),
      'project_id': '$projectId',
      if (modelName != null && modelName.trim().isNotEmpty)
        'model_name': modelName.trim()
      else if (raw['model_name'] != null)
        'model_name': strField(raw['model_name']),
      if (raw['model_base_url'] != null)
        'model_base_url': strField(raw['model_base_url']),
      if (raw['model_api_key'] != null)
        'model_api_key': strField(raw['model_api_key']),
      if (raw['fallback_model'] != null)
        'fallback_model': strField(raw['fallback_model']),
      if (raw['ai_disclosure'] != null)
        'ai_disclosure': strField(raw['ai_disclosure']),
      if (raw['ai_disclosure_waiver'] != null)
        'ai_disclosure_waiver': strField(raw['ai_disclosure_waiver']),
      'description': description.trim(),
      'instruction': instruction.trim(),
      'parent_agents': jsonStrField(raw['parent_agents'] ?? const []),
      if (raw['allowed_for_roles'] != null)
        'allowed_for_roles': jsonStrField(raw['allowed_for_roles']),
      'tool_config': toolConfig.isEmpty ? '' : jsonEncode(toolConfig),
      'mcp_servers_config': jsonStrField(raw['mcp_servers_config']),
      'planner_config': jsonStrField(raw['planner_config']),
      'generate_content_config': jsonStrField(raw['generate_content_config']),
      'input_schema': jsonStrField(raw['input_schema']),
      'output_schema': jsonStrField(raw['output_schema']),
      'include_contents': strField(raw['include_contents']),
      'guardrail_config': jsonStrField(raw['guardrail_config']),
      'max_iterations': strField(raw['max_iterations']),
      'disabled': (raw['disabled'] == true).toString(),
      'hardcoded': (raw['hardcoded'] == true).toString(),
      'expose_as_model': (raw['expose_as_model'] == true).toString(),
      'debug_mode': (raw['debug_mode'] == true).toString(),
    };
    await _sendForm('PUT', '/dashboard/api/agents/${existing.id}',
        fields: fields);
  }

  /// `POST /dashboard/api/agents/{agent_name}/create-folder` — materializes
  /// `agents/{agent_name}/` from the server template so ADK can load a newly
  /// created root agent without restarting.
  Future<void> createAgentFolder(String agentName) async {
    await _sendJson(
      'POST',
      '/dashboard/api/agents/${Uri.encodeComponent(agentName)}/create-folder',
    );
  }

  /// `POST /dashboard/api/agents/{agent_name}/reinitialize` — live-reloads
  /// the agent on the ADK runtime without restarting the server.
  Future<void> reinitializeAgent(String agentName) async {
    await _sendJson(
      'POST',
      '/dashboard/api/agents/${Uri.encodeComponent(agentName)}/reinitialize',
    );
  }

  /// `DELETE /dashboard/api/agents/{config_id}` — deletes an agent config
  /// and optionally its template folder on the server (skipped if hardcoded).
  Future<void> deleteAgent(
    int configId, {
    bool deleteFolder = false,
  }) async {
    await _sendRaw(
      'DELETE',
      '/dashboard/api/agents/$configId',
      queryParameters: {
        'delete_folder': deleteFolder.toString(),
      },
    );
  }

  /// `GET /dashboard/api/usage/logs` — fetches paginated token usage & cost logs.
  Future<UsageLogsResponse> listUsageLogs({
    int hours = 24,
    int limit = 200,
    int page = 1,
    String? agentName,
  }) async {
    final json = await _sendJson(
      'GET',
      '/dashboard/api/usage/logs',
      queryParameters: {
        'hours': '$hours',
        'limit': '$limit',
        'page': '$page',
        if (agentName != null && agentName.isNotEmpty) 'agent_name': agentName,
      },
    ) as Map<String, dynamic>;
    return UsageLogsResponse.fromJson(json);
  }

  /// Fetches all paginated usage logs across the requested [hours] window
  /// (using `limit: 1000` per page, up to [maxPages] pages in parallel) so
  /// totals and model breakdowns match the full period rather than page 1 only.
  Future<UsageLogsResponse> listAllUsageLogs({
    int hours = 24,
    int pageSize = 1000,
    int maxPages = 15,
    String? agentName,
  }) async {
    final first = await listUsageLogs(
      hours: hours,
      limit: pageSize,
      page: 1,
      agentName: agentName,
    );
    if (first.totalPages <= 1) return first;

    final lastPage = first.totalPages > maxPages ? maxPages : first.totalPages;
    final remaining = await Future.wait([
      for (var p = 2; p <= lastPage; p++)
        listUsageLogs(
          hours: hours,
          limit: pageSize,
          page: p,
          agentName: agentName,
        ),
    ]);
    final allLogs = <UsageLogEntry>[
      ...first.logs,
      for (final r in remaining) ...r.logs,
    ];
    return UsageLogsResponse(
      logs: allLogs,
      totalCount: first.totalCount,
      page: 1,
      totalPages: first.totalPages,
    );
  }

  /// `GET /dashboard/api/rate-limits?scope=user` + `/dashboard/api/rate-limits/usage`
  /// — fetches the connected user's configured rate limits & current usage.
  /// Returns `null` when no user rate limit is configured or when the caller
  /// does not have permission (e.g. non-admin 403 on older MATE servers).
  Future<UserRateLimitStatus?> getUserRateLimitStatus(String userId) async {
    if (userId.trim().isEmpty) return null;
    try {
      final raw = await _sendJson(
        'GET',
        '/dashboard/api/rate-limits',
        queryParameters: const {'scope': 'user'},
      );
      if (raw is! Map<String, dynamic>) return null;
      final configs = raw['configs'];
      if (configs is! List) return null;

      UserRateLimitConfig? matched;
      for (final item in configs.whereType<Map<String, dynamic>>()) {
        final cfg = UserRateLimitConfig.fromJson(item);
        if (cfg.scope == 'user' && cfg.scopeId == userId) {
          matched = cfg;
          break;
        }
      }
      if (matched == null || !matched.hasAnyLimit) return null;

      final usageRaw = await _sendJson(
        'GET',
        '/dashboard/api/rate-limits/usage',
        queryParameters: {'user_id': userId},
      );
      final usage = usageRaw is Map<String, dynamic>
          ? RateLimitUsageSnapshot.fromJson(usageRaw)
          : const RateLimitUsageSnapshot();
      return UserRateLimitStatus(config: matched, usage: usage);
    } on ApiException catch (e) {
      if (e.statusCode == 403 || e.statusCode == 404) return null;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Streams chat events from `POST /run_sse`, supporting both text messages
  /// and `function_response` continuations with optional `client_tools`.
  Stream<ChatEvent> runSse({
    required String appName,
    required String userId,
    required String sessionId,
    required List<Map<String, dynamic>> parts,
    List<ClientToolDeclaration>? clientTools,
    bool streaming = true,
  }) {
    final payload = <String, dynamic>{
      'app_name': appName,
      'user_id': userId,
      'session_id': sessionId,
      'new_message': {
        'role': 'user',
        'parts': parts,
      },
      'streaming': streaming,
      if (clientTools != null && clientTools.isNotEmpty)
        'client_tools': clientTools.map((t) => t.toJson()).toList(growable: false),
    };

    final controller = StreamController<ChatEvent>();
    // Use a dedicated HTTP client per SSE request (when not using an injected
    // test client) so cancelling the stream immediately closes the TCP socket
    // instead of blocking until the server emits another chunk.
    final sseClient = _ownsClient ? http.Client() : _httpClient;
    final closeSseClient = _ownsClient;
    var cancelled = false;
    var clientClosed = false;
    StreamSubscription<ChatEvent>? innerSub;

    void closeDedicatedClient() {
      if (closeSseClient && !clientClosed) {
        clientClosed = true;
        sseClient.close();
      }
    }

    controller.onListen = () {
      () async {
        try {
          var tokens = await _requireTokens();
          if (cancelled) return;
          var response =
              await _sendSseRequest(payload, tokens.accessToken, client: sseClient);
          if (cancelled) return;

          if (response.statusCode == 401) {
            await response.stream.drain<void>();
            if (cancelled) return;
            tokens = await _refreshTokensSingleFlight(
              failedAccessToken: tokens.accessToken,
            );
            if (cancelled) return;
            response = await _sendSseRequest(
              payload,
              tokens.accessToken,
              client: sseClient,
            );
            if (cancelled) return;
          }

          if (response.statusCode == 401) {
            final body = await response.stream.bytesToString();
            await _handleSessionExpired();
            throw UnauthorizedException(body: body);
          }

          if (response.statusCode < 200 || response.statusCode >= 300) {
            final body = await response.stream.bytesToString();
            throw _buildException(response.statusCode, body);
          }

          innerSub = parseSseByteStream(response.stream).listen(
            (event) {
              if (!cancelled && !controller.isClosed) {
                controller.add(event);
              }
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!cancelled && !controller.isClosed) {
                controller.addError(error, stackTrace);
              }
            },
            onDone: () {
              closeDedicatedClient();
              if (!controller.isClosed) {
                controller.close();
              }
            },
            cancelOnError: true,
          );
        } catch (error, stackTrace) {
          closeDedicatedClient();
          if (!cancelled && !controller.isClosed) {
            controller.addError(error, stackTrace);
            await controller.close();
          }
        }
      }();
    };

    controller.onCancel = () {
      cancelled = true;
      final sub = innerSub;
      innerSub = null;
      if (sub != null) {
        unawaited(sub.cancel().catchError((_) {}));
      }
      closeDedicatedClient();
    };

    return controller.stream;
  }

  Future<http.StreamedResponse> _sendSseRequest(
    Map<String, dynamic> payload,
    String accessToken, {
    http.Client? client,
  }) {
    final request = http.Request('POST', _resolve('/run_sse'))
      ..headers.addAll(_authHeaders(accessToken))
      ..headers['Accept'] = 'text/event-stream'
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(payload);
    return (client ?? _httpClient).send(request);
  }

  Future<void> revokeToken() async {
    final tokens = await tokenStorage.read(serverId);
    if (tokens != null) {
      try {
        await _httpClient.post(
          _resolve('/auth/app/revoke'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'token': tokens.refreshToken}),
        );
      } catch (_) {
        // Best-effort revoke; always clear local tokens.
      }
    }
    await tokenStorage.delete(serverId);
  }

  Future<dynamic> _sendJson(
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Object? body,
  }) async {
    final response = await _sendRaw(
      method,
      path,
      queryParameters: queryParameters,
      body: body,
    );
    if (response.body.isEmpty) return null;
    return jsonDecode(response.body);
  }

  Future<http.Response> _sendForm(
    String method,
    String path, {
    required Map<String, String> fields,
  }) async {
    var tokens = await _requireTokens();
    Future<http.Response> exec(String accessToken) async {
      final request = http.Request(method, _resolve(path))
        ..headers.addAll(_authHeaders(accessToken))
        ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
        ..bodyFields = fields;
      final streamed = await _httpClient.send(request);
      return http.Response.fromStream(streamed);
    }

    var response = await exec(tokens.accessToken);
    if (response.statusCode == 401) {
      tokens = await _refreshTokensSingleFlight(
        failedAccessToken: tokens.accessToken,
      );
      response = await exec(tokens.accessToken);
    }
    if (response.statusCode == 401) {
      await _handleSessionExpired();
      throw UnauthorizedException(body: response.body);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _buildException(response.statusCode, response.body);
    }
    return response;
  }

  Future<http.Response> _sendRaw(
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Object? body,
  }) async {
    var tokens = await _requireTokens();
    var response = await _executeRequest(
      method,
      path,
      accessToken: tokens.accessToken,
      queryParameters: queryParameters,
      body: body,
    );

    if (response.statusCode == 401) {
      tokens = await _refreshTokensSingleFlight(
        failedAccessToken: tokens.accessToken,
      );
      response = await _executeRequest(
        method,
        path,
        accessToken: tokens.accessToken,
        queryParameters: queryParameters,
        body: body,
      );
    }

    if (response.statusCode == 401) {
      await _handleSessionExpired();
      throw UnauthorizedException(body: response.body);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _buildException(response.statusCode, response.body);
    }

    return response;
  }

  Future<http.Response> _executeRequest(
    String method,
    String path, {
    required String accessToken,
    Map<String, String>? queryParameters,
    Object? body,
  }) async {
    final uri = _resolve(path, queryParameters);
    final request = http.Request(method, uri)
      ..headers.addAll(_authHeaders(accessToken));
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final streamed = await _httpClient.send(request);
    return http.Response.fromStream(streamed);
  }

  Map<String, String> _authHeaders(String accessToken) => {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
        if (workspaceId != null) 'X-MATE-Workspace': workspaceId.toString(),
      };

  Future<TokenPair> _requireTokens() async {
    final tokens = await tokenStorage.read(serverId);
    if (tokens == null) {
      throw const UnauthorizedException(message: 'Not signed in.');
    }
    return tokens;
  }

  /// Single-flight token refresh lock so parallel 401s never trigger
  /// refresh-token reuse revocation on the MATE server.
  Future<TokenPair> _refreshTokensSingleFlight({
    required String failedAccessToken,
  }) async {
    final existing = _refreshCompleter;
    if (existing != null) {
      return existing.future;
    }

    final completer = Completer<TokenPair>();
    _refreshCompleter = completer;

    try {
      // Check if another request already rotated the tokens before we acquired the lock.
      final latest = await tokenStorage.read(serverId);
      if (latest == null) {
        await _handleSessionExpired();
        throw const UnauthorizedException(message: 'Not signed in.');
      }
      if (latest.accessToken != failedAccessToken) {
        completer.complete(latest);
        return latest;
      }

      final response = await _httpClient.post(
        _resolve('/auth/app/token'),
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({
          'grant_type': 'refresh_token',
          'refresh_token': latest.refreshToken,
          'client_id': clientId,
        }),
      );

      if (response.statusCode != 200) {
        await _handleSessionExpired();
        String? errorCode;
        String message = 'Token refresh failed (${response.statusCode}).';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map<String, dynamic>) {
            errorCode = decoded['error'] as String?;
            message = (decoded['error_description'] as String?) ??
                errorCode ??
                message;
          }
        } catch (_) {}
        throw UnauthorizedException(
          message: message,
          errorCode: errorCode,
          body: response.body,
        );
      }

      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final rotated = TokenPair.fromTokenResponse(decoded);
      await tokenStorage.write(serverId, rotated);
      completer.complete(rotated);
      return rotated;
    } catch (error, stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
      rethrow;
    } finally {
      if (identical(_refreshCompleter, completer)) {
        _refreshCompleter = null;
      }
    }
  }

  Future<void> _handleSessionExpired() async {
    await tokenStorage.delete(serverId);
    onSessionExpired?.call();
  }

  ApiException _buildException(int statusCode, String body) {
    String? errorCode;
    String message = 'Request failed with status $statusCode';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        errorCode = decoded['error'] as String?;
        message = (decoded['detail'] as String?) ??
            (decoded['error_description'] as String?) ??
            (decoded['message'] as String?) ??
            errorCode ??
            message;
      }
    } catch (_) {
      if (body.trim().isNotEmpty && body.length < 240) {
        message = body.trim();
      }
    }

    switch (statusCode) {
      case 401:
        return UnauthorizedException(
          message: message,
          errorCode: errorCode,
          body: body,
        );
      case 403:
        return ForbiddenException(
          message: message,
          errorCode: errorCode,
          body: body,
        );
      case 404:
        return NotFoundException(
          message: message,
          errorCode: errorCode,
          body: body,
        );
      case 409:
        return ConflictException(
          message: message,
          errorCode: errorCode,
          body: body,
        );
      case 413:
        return PayloadTooLargeException(
          message: message,
          errorCode: errorCode,
          body: body,
        );
      default:
        return ApiException(
          statusCode: statusCode,
          message: message,
          errorCode: errorCode,
          body: body,
        );
    }
  }

  void dispose() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }
}
