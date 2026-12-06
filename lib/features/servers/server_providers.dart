import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exceptions.dart';
import '../../core/api/mate_api_client.dart';
import '../../core/auth/loopback_auth_flow.dart';
import '../../core/auth/token_storage.dart';
import '../../core/models/server_models.dart';
import '../../core/storage/local_settings_storage.dart';

final tokenStorageProvider = Provider<TokenStorage>((ref) {
  return SecureTokenStorage();
});

final localSettingsProvider = Provider<LocalSettingsStorage>((ref) {
  return LocalSettingsStorage();
});

final loopbackAuthFlowProvider = Provider<LoopbackAuthFlow>((ref) {
  final flow = LoopbackAuthFlow();
  ref.onDispose(flow.dispose);
  return flow;
});

enum ConnectionStatus {
  initializing,
  disconnected,
  checkingServer,
  awaitingBrowserAuth,
  connected,
}

class AuthState {
  const AuthState({
    this.status = ConnectionStatus.initializing,
    this.serverUrl = 'http://localhost:8000',
    this.servers = const [],
    this.activeServerId,
    this.serverInfo,
    this.me,
    this.workspaces = const [],
    this.activeWorkspaceId,
    this.apiClient,
    this.showServerManager = false,
    this.errorMessage,
  });

  final ConnectionStatus status;
  final String serverUrl;
  final List<ServerProfile> servers;
  final String? activeServerId;
  final ServerInfo? serverInfo;
  final ClientMe? me;
  final List<Workspace> workspaces;
  final int? activeWorkspaceId;
  final MateApiClient? apiClient;
  final bool showServerManager;
  final String? errorMessage;

  bool get isConnected =>
      status == ConnectionStatus.connected && apiClient != null && me != null;

  ServerProfile? get activeServer {
    if (activeServerId == null) return null;
    for (final s in servers) {
      if (s.id == activeServerId) return s;
    }
    return null;
  }

  AuthState copyWith({
    ConnectionStatus? status,
    String? serverUrl,
    List<ServerProfile>? servers,
    String? activeServerId,
    ServerInfo? serverInfo,
    ClientMe? me,
    List<Workspace>? workspaces,
    int? activeWorkspaceId,
    MateApiClient? apiClient,
    bool? showServerManager,
    String? errorMessage,
    bool clearError = false,
    bool clearSession = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      serverUrl: serverUrl ?? this.serverUrl,
      servers: servers ?? this.servers,
      activeServerId:
          clearSession ? null : (activeServerId ?? this.activeServerId),
      serverInfo: clearSession ? null : (serverInfo ?? this.serverInfo),
      me: clearSession ? null : (me ?? this.me),
      workspaces: clearSession ? const [] : (workspaces ?? this.workspaces),
      activeWorkspaceId:
          clearSession ? null : (activeWorkspaceId ?? this.activeWorkspaceId),
      apiClient: clearSession ? null : (apiClient ?? this.apiClient),
      showServerManager:
          clearSession ? false : (showServerManager ?? this.showServerManager),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AuthNotifier extends Notifier<AuthState> {
  @override
  AuthState build() {
    Future.microtask(_restoreSession);
    return const AuthState();
  }

  String _serverIdFor(Uri uri) => uri.origin.toLowerCase();

  Future<void> _restoreSession() async {
    final settings = ref.read(localSettingsProvider);
    final profiles = await settings.getServerProfiles();
    final activeId = await settings.getActiveServerId();

    ServerProfile? target;
    if (activeId != null) {
      for (final p in profiles) {
        if (p.id == activeId) {
          target = p;
          break;
        }
      }
    }
    target ??= profiles.isNotEmpty ? profiles.first : null;

    if (target == null) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        servers: profiles,
        serverUrl: 'http://localhost:8000',
        clearError: true,
      );
      return;
    }

    try {
      final baseUri = MateApiClient.normalizeBaseUrl(target.url);
      final tokens = await ref.read(tokenStorageProvider).read(target.id);
      if (tokens == null) {
        state = state.copyWith(
          status: ConnectionStatus.disconnected,
          servers: profiles,
          serverUrl: target.url,
          clearError: true,
        );
        return;
      }

      await _establishSession(
        baseUri: baseUri,
        workspaceId: target.lastWorkspaceId,
        profiles: profiles,
      );
    } catch (_) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        servers: profiles,
        serverUrl: target.url,
        clearSession: true,
      );
    }
  }

  Future<ServerInfo?> checkServer(String rawUrl) async {
    state = state.copyWith(
      status: ConnectionStatus.checkingServer,
      serverUrl: rawUrl.trim(),
      clearError: true,
    );

    try {
      final baseUri = MateApiClient.normalizeBaseUrl(rawUrl);
      final client = MateApiClient(
        serverId: _serverIdFor(baseUri),
        baseUri: baseUri,
        tokenStorage: ref.read(tokenStorageProvider),
      );
      try {
        final info = await client.getClientInfo();
        state = state.copyWith(
          status: ConnectionStatus.disconnected,
          serverUrl: baseUri.toString(),
          serverInfo: info,
          clearError: true,
        );
        return info;
      } finally {
        client.dispose();
      }
    } on UnsupportedServerException catch (e) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        errorMessage: e.message,
      );
      return null;
    } catch (e) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        errorMessage: 'Failed to reach server: $e',
      );
      return null;
    }
  }

  Future<void> signIn(String rawUrl) async {
    final info = await checkServer(rawUrl);
    if (info == null) return;

    if (!info.supportsAppSignIn) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        errorMessage:
            'Server ${info.version} does not advertise app_sign_in feature.',
      );
      return;
    }

    final baseUri = MateApiClient.normalizeBaseUrl(rawUrl);
    final serverId = _serverIdFor(baseUri);
    state = state.copyWith(
      status: ConnectionStatus.awaitingBrowserAuth,
      serverUrl: baseUri.toString(),
      serverInfo: info,
      clearError: true,
    );

    try {
      final tokens = await ref.read(loopbackAuthFlowProvider).signIn(
            baseUri: baseUri,
          );
      await ref.read(tokenStorageProvider).write(serverId, tokens);
      await ref.read(localSettingsProvider).setServerUrl(baseUri.toString());
      await _establishSession(baseUri: baseUri, preloadedInfo: info);
    } on AuthFlowException catch (e) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        errorMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        errorMessage: 'Sign-in failed: $e',
      );
    }
  }

  Future<void> cancelSignIn() async {
    await ref.read(loopbackAuthFlowProvider).cancel();
    state = state.copyWith(
      status: ConnectionStatus.disconnected,
      errorMessage: 'Sign-in cancelled.',
    );
  }

  Future<void> switchServer(ServerProfile profile) async {
    if (state.isConnected && state.activeServerId == profile.id) {
      closeServerManager();
      return;
    }

    final baseUri = MateApiClient.normalizeBaseUrl(profile.url);
    final tokens = await ref.read(tokenStorageProvider).read(profile.id);
    if (tokens == null) {
      state.apiClient?.dispose();
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        serverUrl: profile.url,
        clearSession: true,
        clearError: true,
      );
      await signIn(profile.url);
      return;
    }

    state = state.copyWith(
      status: ConnectionStatus.checkingServer,
      serverUrl: profile.url,
      clearError: true,
    );

    try {
      await _establishSession(
        baseUri: baseUri,
        workspaceId: profile.lastWorkspaceId,
      );
    } on UnauthorizedException {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        serverUrl: profile.url,
        clearSession: true,
        errorMessage:
            'Session for ${profile.name} expired. Please sign in again.',
      );
    } catch (e) {
      state = state.copyWith(
        status: ConnectionStatus.disconnected,
        serverUrl: profile.url,
        clearSession: true,
        errorMessage: 'Could not connect to ${profile.name}: $e',
      );
    }
  }

  /// Opens the ConnectScreen overlay to add or manage servers without closing
  /// the active session, so the user can return cleanly with Back/Esc.
  void openServerManager() {
    state = state.copyWith(
      showServerManager: true,
      clearError: true,
    );
  }

  void closeServerManager() {
    if (!state.isConnected) return;
    state = state.copyWith(
      showServerManager: false,
      clearError: true,
    );
  }

  Future<void> removeServer(String serverId) async {
    final settings = ref.read(localSettingsProvider);
    final isCurrent = state.activeServerId == serverId;

    if (isCurrent && state.apiClient != null) {
      await state.apiClient!.revokeToken();
      state.apiClient!.dispose();
    } else {
      await ref.read(tokenStorageProvider).delete(serverId);
    }

    await settings.removeServerProfile(serverId);
    final updated = await settings.getServerProfiles();

    if (isCurrent) {
      state = AuthState(
        status: ConnectionStatus.disconnected,
        serverUrl:
            updated.isNotEmpty ? updated.first.url : 'http://localhost:8000',
        servers: updated,
      );
    } else {
      state = state.copyWith(servers: updated);
    }
  }

  Future<void> _establishSession({
    required Uri baseUri,
    int? workspaceId,
    ServerInfo? preloadedInfo,
    List<ServerProfile>? profiles,
  }) async {
    state.apiClient?.dispose();

    final settings = ref.read(localSettingsProvider);
    final serverId = _serverIdFor(baseUri);
    final client = MateApiClient(
      serverId: serverId,
      baseUri: baseUri,
      workspaceId: workspaceId,
      tokenStorage: ref.read(tokenStorageProvider),
      onSessionExpired: () => _onSessionExpired(serverId),
    );

    try {
      final info = preloadedInfo ?? await client.getClientInfo();
      final me = await client.getMe();
      final workspacesResp = await client.getWorkspaces();
      final activeWs = workspaceId ?? workspacesResp.current;
      client.workspaceId = activeWs;

      final existingProfiles = profiles ?? await settings.getServerProfiles();
      ServerProfile? existing;
      for (final p in existingProfiles) {
        if (p.id == serverId) {
          existing = p;
          break;
        }
      }

      final updatedProfile = (existing ??
              ServerProfile(
                id: serverId,
                url: baseUri.toString(),
                name: ServerProfile.defaultNameFor(baseUri),
              ))
          .copyWith(
        lastWorkspaceId: activeWs,
        lastUserId: me.userId,
      );

      await settings.saveServerProfile(updatedProfile);
      await settings.setActiveServerId(serverId);
      await settings.setServerUrl(baseUri.toString());
      await settings.setWorkspaceId(activeWs);

      final refreshedProfiles = await settings.getServerProfiles();

      state = AuthState(
        status: ConnectionStatus.connected,
        serverUrl: baseUri.toString(),
        servers: refreshedProfiles,
        activeServerId: serverId,
        serverInfo: info,
        me: me,
        workspaces: workspacesResp.workspaces,
        activeWorkspaceId: activeWs,
        apiClient: client,
      );
    } catch (e) {
      client.dispose();
      rethrow;
    }
  }

  Future<void> switchWorkspace(int workspaceId) async {
    final client = state.apiClient;
    if (client == null || state.activeWorkspaceId == workspaceId) return;

    client.workspaceId = workspaceId;
    final settings = ref.read(localSettingsProvider);
    await settings.setWorkspaceId(workspaceId);
    final active = state.activeServer;
    if (active != null) {
      await settings.saveServerProfile(
        active.copyWith(lastWorkspaceId: workspaceId),
      );
    }

    try {
      final me = await client.getMe();
      final refreshedProfiles = await settings.getServerProfiles();
      state = state.copyWith(
        servers: refreshedProfiles,
        activeWorkspaceId: workspaceId,
        me: me,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to switch workspace: $e');
    }
  }

  Future<void> signOut() async {
    final client = state.apiClient;
    if (client != null) {
      await client.revokeToken();
      client.dispose();
    }
    await ref.read(localSettingsProvider).setWorkspaceId(null);
    state = AuthState(
      status: ConnectionStatus.disconnected,
      serverUrl: state.serverUrl,
      servers: state.servers,
    );
  }

  void _onSessionExpired(String serverId) {
    if (state.activeServerId != serverId) return;
    state.apiClient?.dispose();
    state = AuthState(
      status: ConnectionStatus.disconnected,
      serverUrl: state.serverUrl,
      servers: state.servers,
      errorMessage: 'Your session expired or was revoked. Please sign in again.',
    );
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);
