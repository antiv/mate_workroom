import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/token_storage.dart';
import '../models/approval_models.dart';
import '../models/chat_models.dart';
import '../models/server_models.dart';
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
  }) async* {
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

    var tokens = await _requireTokens();
    var response = await _sendSseRequest(payload, tokens.accessToken);

    if (response.statusCode == 401) {
      // Drain the 401 body before retrying.
      await response.stream.drain<void>();
      tokens = await _refreshTokensSingleFlight(failedAccessToken: tokens.accessToken);
      response = await _sendSseRequest(payload, tokens.accessToken);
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

    yield* parseSseByteStream(response.stream);
  }

  Future<http.StreamedResponse> _sendSseRequest(
    Map<String, dynamic> payload,
    String accessToken,
  ) {
    final request = http.Request('POST', _resolve('/run_sse'))
      ..headers.addAll(_authHeaders(accessToken))
      ..headers['Accept'] = 'text/event-stream'
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(payload);
    return _httpClient.send(request);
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
