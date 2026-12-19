import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/core/api/api_exceptions.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/api/sse_client.dart';
import 'package:mate_desktop/core/auth/loopback_auth_flow.dart';
import 'package:mate_desktop/core/auth/pkce.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/approval_models.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/core/models/server_models.dart';
import 'package:mate_desktop/core/storage/local_settings_storage.dart';
import 'package:mate_desktop/core/update/update_checker.dart';
import 'package:mate_desktop/features/approvals/approvals_inbox_view.dart';
import 'package:mate_desktop/features/chat/chat_providers.dart';
import 'package:mate_desktop/features/chat/chat_screen.dart';
import 'package:mate_desktop/features/notifications/notifications_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('PkcePair', () {
    test('matches RFC 7636 Appendix B S256 test vector', () {
      const verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
      const expected = 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM';
      expect(PkcePair.computeS256Challenge(verifier), expected);
    });

    test('generates valid verifier length and alphabet', () {
      final pair = PkcePair.generate();
      expect(pair.verifier.length, 64);
      expect(
        RegExp(r'^[A-Za-z0-9\-._~]+$').hasMatch(pair.verifier),
        isTrue,
      );
      expect(pair.challenge.contains('='), isFalse);
      expect(pair.state.length, 32);
    });
  });

  group('MateApiClient', () {
    test('throws UnsupportedServerException on 404 from /api/client/info',
        () async {
      final mockHttp = MockClient((request) async {
        expect(request.url.path, '/api/client/info');
        return http.Response('Not Found', 404);
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://127.0.0.1:8000'),
        tokenStorage: InMemoryTokenStorage(),
        httpClient: mockHttp,
      );

      await expectLater(
        client.getClientInfo(),
        throwsA(isA<UnsupportedServerException>()),
      );
    });

    test('single-flight refresh executes only once for parallel 401 responses',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(
          accessToken: 'mate_at_old',
          refreshToken: 'mate_rt_old',
        ),
      );

      var refreshCount = 0;
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/auth/app/token') {
          refreshCount++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['grant_type'], 'refresh_token');
          expect(body['refresh_token'], 'mate_rt_old');
          return http.Response(
            jsonEncode({
              'access_token': 'mate_at_new',
              'refresh_token': 'mate_rt_new',
              'token_type': 'Bearer',
              'expires_in': 3600,
            }),
            200,
          );
        }

        if (request.headers['Authorization'] == 'Bearer mate_at_old') {
          return http.Response('{"detail": "expired"}', 401);
        }

        expect(request.headers['Authorization'], 'Bearer mate_at_new');
        expect(request.headers['X-MATE-Workspace'], '7');
        return http.Response(
          jsonEncode({
            'user_id': 'ana@corp.com',
            'workspace_id': 7,
            'workspace_role': 'member',
            'is_admin': false,
            'is_platform_admin': false,
          }),
          200,
        );
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://127.0.0.1:8000'),
        workspaceId: 7,
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final results = await Future.wait([
        client.getMe(),
        client.getMe(),
        client.getMe(),
      ]);

      expect(refreshCount, 1);
      expect(results.every((m) => m.userId == 'ana@corp.com'), isTrue);
      final saved = await storage.read('test');
      expect(saved?.accessToken, 'mate_at_new');
      expect(saved?.refreshToken, 'mate_rt_new');
    });
  });

  group('SSE parser', () {
    test('parses partial deltas, final text, and longRunningToolIds', () async {
      final ssePayload = [
        ': keep-alive\n\n',
        'data: ${jsonEncode({
          'id': 'e1',
          'author': 'bot',
          'partial': true,
          'content': {
            'role': 'model',
            'parts': [
              {'text': 'Hello '}
            ]
          }
        })}\n\n',
        'data: ${jsonEncode({
          'id': 'e2',
          'author': 'bot',
          'partial': false,
          'longRunningToolIds': ['call_1'],
          'content': {
            'role': 'model',
            'parts': [
              {
                'functionCall': {
                  'id': 'call_1',
                  'name': 'get_local_time',
                  'args': <String, dynamic>{},
                }
              }
            ]
          }
        })}\n\n',
        'data: [DONE]\n\n',
      ];

      final byteStream = Stream<List<int>>.fromIterable(
        ssePayload.map(utf8.encode),
      );
      final events = await parseSseByteStream(byteStream).toList();

      expect(events.length, 2);
      expect(events[0].isPartial, isTrue);
      expect(events[0].text, 'Hello ');
      expect(events[1].pendingClientToolCalls.length, 1);
      expect(events[1].pendingClientToolCalls.first.id, 'call_1');
      expect(events[1].pendingClientToolCalls.first.name, 'get_local_time');
    });
  });

  group('LoopbackAuthFlow', () {
    test('completes PKCE loopback callback and code exchange', () async {
      String? capturedChallenge;
      String? capturedRedirectUri;

      final mockHttp = MockClient((request) async {
        expect(request.url.path, '/auth/app/token');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['grant_type'], 'authorization_code');
        expect(body['code'], 'auth_code_123');
        expect(body['redirect_uri'], capturedRedirectUri);
        expect(
          PkcePair.computeS256Challenge(body['code_verifier'] as String),
          capturedChallenge,
        );
        return http.Response(
          jsonEncode({
            'access_token': 'mate_at_abc',
            'refresh_token': 'mate_rt_xyz',
            'token_type': 'Bearer',
            'expires_in': 3600,
          }),
          200,
        );
      });

      final flow = LoopbackAuthFlow(
        httpClient: mockHttp,
        launchBrowser: (authorizeUri) async {
          expect(authorizeUri.path, '/auth/app/authorize');
          expect(authorizeUri.queryParameters['code_challenge_method'], 'S256');
          capturedChallenge = authorizeUri.queryParameters['code_challenge'];
          capturedRedirectUri = authorizeUri.queryParameters['redirect_uri'];
          final state = authorizeUri.queryParameters['state']!;
          expect(
            capturedRedirectUri!.startsWith('http://127.0.0.1:'),
            isTrue,
          );

          // Simulate the browser following the 303 redirect to our loopback server.
          final callbackUri = Uri.parse(capturedRedirectUri!).replace(
            queryParameters: {'code': 'auth_code_123', 'state': state},
          );
          final client = HttpClient();
          try {
            final req = await client.getUrl(callbackUri);
            final resp = await req.close();
            expect(resp.statusCode, HttpStatus.ok);
            await resp.drain<void>();
          } finally {
            client.close(force: true);
          }
          return true;
        },
      );

      final tokens = await flow.signIn(
        baseUri: Uri.parse('http://127.0.0.1:8000'),
      );
      expect(tokens.accessToken, 'mate_at_abc');
      expect(tokens.refreshToken, 'mate_rt_xyz');
    });
  });

  group('Phase 1: Artifacts, Approvals & Notifications', () {
    test('downloads artifact bytes and handles 409 approval conflict',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'mate_at_ok', refreshToken: 'mate_rt_ok'),
      );

      final mockHttp = MockClient((request) async {
        if (request.url.path ==
            '/api/widget/artifacts/bot/ana%40corp.com/s1/chart.png/0') {
          return http.Response(
            jsonEncode({
              'inlineData': {
                'mimeType': 'image/png',
                'data': base64Encode([1, 2, 3, 4]),
              }
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/approvals/42/decide') {
          return http.Response('{"detail": "Already decided"}', 409);
        }
        return http.Response('{}', 200);
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://localhost:8000'),
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final artifact = await client.getArtifact(
        agent: 'bot',
        userId: 'ana@corp.com',
        sessionId: 's1',
        name: 'chart.png',
        version: 0,
      );
      expect(artifact.mimeType, 'image/png');
      expect(artifact.isImage, isTrue);
      expect(artifact.bytes, [1, 2, 3, 4]);

      await expectLater(
        client.decideApproval(id: 42, decision: 'approve'),
        throwsA(isA<ConflictException>()),
      );
    });

    test('NotificationDeduplicator deduplicates overlapping windows', () {
      final dedup = NotificationDeduplicator();
      const a1 = ApprovalRequestItem(
        id: 12,
        agentName: 'bot',
        toolName: 'send_invoice',
        toolArgs: {},
        status: 'pending',
      );
      const s1 = NotificationSessionItem(
        id: 'sess_1',
        agent: 'bot',
        title: 'Today',
        updatedAt: '2026-12-05T10:00:00Z',
      );
      const s1Updated = NotificationSessionItem(
        id: 'sess_1',
        agent: 'bot',
        title: 'Today',
        updatedAt: '2026-12-05T10:05:00Z',
      );

      expect(dedup.filterNewApprovals([a1]).length, 1);
      expect(dedup.filterNewApprovals([a1]), isEmpty);

      expect(dedup.filterNewSessions([s1]).length, 1);
      expect(dedup.filterNewSessions([s1]), isEmpty);
      expect(dedup.filterNewSessions([s1Updated]).length, 1);
    });

    test('migrates legacy single server URL without recursion', () async {
      SharedPreferences.setMockInitialValues({
        'mate_active_server_url': 'http://localhost:8000',
        'mate_active_workspace_id': 2,
        'mate_last_selected_agent': 'bot',
      });
      final settings = LocalSettingsStorage();
      final profiles = await settings.getServerProfiles();
      expect(profiles.length, 1);
      expect(profiles.first.id, 'http://localhost:8000');
      expect(profiles.first.lastWorkspaceId, 2);
      expect(profiles.first.lastAgentName, 'bot');
    });

    test('v1.2: parses ConnectedApp, UsageLogsResponse, and approval countdown', () {
      final app = ConnectedApp.fromJson({
        'id': 7,
        'client_id': 'mate-desktop',
        'device_name': 'MacBook Pro',
        'created_at': '2026-12-06T08:00:00+00:00',
        'last_used_at': '2026-12-06T09:30:00+00:00',
      });
      expect(app.id, 7);
      expect(app.deviceName, 'MacBook Pro');
      expect(app.lastUsedAt, isNotNull);

      final usage = UsageLogsResponse.fromJson({
        'logs': [
          {
            'id': 1,
            'agent_name': 'bot',
            'model_name': 'gemini-2.5-flash',
            'prompt_tokens': 1200,
            'response_tokens': 300,
            'cost_usd': 0.0025,
          },
          {
            'id': 2,
            'agent_name': 'bot',
            'model_name': 'gemini-2.5-pro',
            'prompt_tokens': 500,
            'response_tokens': 500,
            'cost_usd': 0.0125,
          },
        ],
        'pagination': {'total_count': 2, 'page': 1, 'total_pages': 1},
      });
      expect(usage.totalCount, 2);
      expect(usage.totalTokens, 2500);
      expect(usage.totalCostUsd, closeTo(0.015, 0.0001));

      final now = DateTime.utc(2026, 12, 6, 10, 0, 0);
      final urgent = formatApprovalCountdown(
        '2026-12-06T10:01:15Z',
        now: now,
      );
      expect(urgent?.label, 'Expires in 1m 15s');
      expect(urgent?.isUrgent, isTrue);
      expect(urgent?.isExpired, isFalse);

      final expired = formatApprovalCountdown(
        '2026-12-06T09:59:00Z',
        now: now,
      );
      expect(expired?.label, 'Expired');
      expect(expired?.isExpired, isTrue);
    });

    test('v1.3: pickDefaultAgent prefers mate_desktop_showcase then desktop_assistant',
        () {
      const a1 = AgentInfo(name: 'alpha_bot', description: '', project: 'Default');
      const a2 = AgentInfo(name: 'desktop_assistant_root', description: '', project: 'Default');
      const a3 = AgentInfo(name: 'mate_desktop_showcase_root', description: '', project: 'Default');

      // Saved preference wins if still present
      expect(
        pickDefaultAgent(const [a1, a2, a3], preferredName: 'alpha_bot')?.name,
        'alpha_bot',
      );
      // Otherwise mate_desktop_showcase* wins
      expect(
        pickDefaultAgent(const [a1, a2, a3])?.name,
        'mate_desktop_showcase_root',
      );
      // Without showcase, desktop_assistant* wins
      expect(
        pickDefaultAgent(const [a1, a2])?.name,
        'desktop_assistant_root',
      );
      // Otherwise first agent
      expect(
        pickDefaultAgent(const [a1])?.name,
        'alpha_bot',
      );
    });

    test('v1.5: isNewerVersion, guardrailStatus, and sessionArtifacts dedup', () {
      expect(isNewerVersion('v1.5.1', '1.5.0'), isTrue);
      expect(isNewerVersion('1.6.0', '1.5.9'), isTrue);
      expect(isNewerVersion('v1.5.0', '1.5.0'), isFalse);
      expect(isNewerVersion('1.4.9', '1.5.0'), isFalse);

      const blockedMsg = ChatMessageItem(
        id: 'm1',
        role: 'model',
        text: 'I cannot process this request. Guardrail triggered: PII policy',
      );
      const redactedMsg = ChatMessageItem(
        id: 'm2',
        role: 'model',
        text: 'Returned result: [REDACTED_EMAIL]',
      );
      expect(blockedMsg.guardrailStatus, 'blocked');
      expect(redactedMsg.guardrailStatus, 'redacted');

      const state = ChatState(
        messages: [
          ChatMessageItem(
            id: 'm3',
            role: 'model',
            text: 'v0',
            artifacts: [ArtifactRef(name: 'report.pdf', version: 0)],
          ),
          ChatMessageItem(
            id: 'm4',
            role: 'model',
            text: 'v1',
            artifacts: [
              ArtifactRef(name: 'report.pdf', version: 1),
              ArtifactRef(name: 'chart.png', version: 0),
            ],
          ),
        ],
      );
      expect(state.sessionArtifacts.length, 2);
      expect(
        state.sessionArtifacts.firstWhere((a) => a.name == 'report.pdf').version,
        1,
      );
    });

    test('v1.6: UsageLogsResponse.filterByDuration filters 24h / 7d / 30d windows', () {
      final now = DateTime.utc(2026, 12, 12, 18, 0, 0);
      final resp = UsageLogsResponse(
        logs: [
          UsageLogEntry(
            id: 1,
            agentName: 'root',
            modelName: 'gemini-2.5-pro',
            promptTokens: 100,
            responseTokens: 50,
            thoughtsTokens: 0,
            costUsd: 0.01,
            timestamp: now.subtract(const Duration(hours: 3)),
          ),
          UsageLogEntry(
            id: 2,
            agentName: 'root',
            modelName: 'gemini-2.5-pro',
            promptTokens: 200,
            responseTokens: 100,
            thoughtsTokens: 0,
            costUsd: 0.02,
            timestamp: now.subtract(const Duration(days: 3)),
          ),
          UsageLogEntry(
            id: 3,
            agentName: 'root',
            modelName: 'gemini-2.5-flash',
            promptTokens: 400,
            responseTokens: 200,
            thoughtsTokens: 0,
            costUsd: 0.05,
            timestamp: now.subtract(const Duration(days: 15)),
          ),
        ],
        totalCount: 3,
        page: 1,
        totalPages: 1,
      );

      final last24h = resp.filterByDuration(const Duration(hours: 24), now: now);
      expect(last24h.logs.length, 1);
      expect(last24h.totalCount, 1);
      expect(last24h.totalTokens, 150);
      expect(last24h.totalCostUsd, closeTo(0.01, 0.0001));

      final last7d = resp.filterByDuration(const Duration(hours: 168), now: now);
      expect(last7d.logs.length, 2);
      expect(last7d.totalCount, 2);
      expect(last7d.totalTokens, 450);

      final last30d = resp.filterByDuration(const Duration(hours: 720), now: now);
      expect(last30d.logs.length, 3);
      expect(last30d.totalCount, 3);
      expect(last30d.totalTokens, 1050);
    });

    test('v1.6: getUserRateLimitStatus fetches user config and usage snapshot',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'srv',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );
      final mockHttp = MockClient((req) async {
        if (req.url.path == '/dashboard/api/rate-limits' &&
            req.url.queryParameters['scope'] == 'user') {
          return http.Response(
            jsonEncode({
              'configs': [
                {
                  'scope': 'user',
                  'scope_id': 'ivan@corp.com',
                  'requests_per_minute': 20,
                  'tokens_per_day': 100000,
                  'usd_per_day': 5.0,
                  'action_on_limit': 'block',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/dashboard/api/rate-limits/usage' &&
            req.url.queryParameters['user_id'] == 'ivan@corp.com') {
          return http.Response(
            jsonEncode({
              'requests_last_min': 4,
              'tokens_last_day': 25000,
              'usd_last_day': 1.25,
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final client = MateApiClient(
        serverId: 'srv',
        baseUri: Uri.parse('http://localhost:8000'),
        workspaceId: 1,
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final status = await client.getUserRateLimitStatus('ivan@corp.com');
      expect(status, isNotNull);
      expect(status!.config.requestsPerMinute, 20);
      expect(status.config.tokensPerDay, 100000);
      expect(status.config.usdPerDay, 5.0);
      expect(status.usage.requestsLastMin, 4);
      expect(status.usage.tokensLastDay, 25000);
      expect(status.usage.usdLastDay, closeTo(1.25, 0.001));

      // Unknown user returns null gracefully
      final none = await client.getUserRateLimitStatus('other@corp.com');
      expect(none, isNull);
    });

    test('v1.6: getUserRateLimitStatus returns null gracefully on 403',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'srv',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );
      final mockHttp = MockClient((_) async => http.Response('{"detail":"Admin access required"}', 403));
      final client = MateApiClient(
        serverId: 'srv',
        baseUri: Uri.parse('http://localhost:8000'),
        workspaceId: 1,
        tokenStorage: storage,
        httpClient: mockHttp,
      );
      expect(await client.getUserRateLimitStatus('member@corp.com'), isNull);
    });

    test('parseSseByteStream cancels immediately on a stalled stream',
        () async {
      final rawBytes = StreamController<List<int>>();
      var upstreamCancelled = false;
      rawBytes.onCancel = () {
        upstreamCancelled = true;
      };

      final received = <ChatEvent>[];
      final sub = parseSseByteStream(rawBytes.stream).listen(received.add);

      rawBytes.add(utf8.encode(
        'data: {"content":{"role":"model","parts":[{"text":"hi"}]},"partial":true}\n\n',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(received, hasLength(1));
      expect(received.first.text, 'hi');

      // Cancel while the server is silent/stalled — must complete promptly.
      await sub.cancel().timeout(const Duration(milliseconds: 200));
      expect(upstreamCancelled, isTrue);
    });

    test('linkifyMarkdownUrls converts bare/bold/inline-code localhost URLs',
        () {
      expect(
        linkifyMarkdownUrls('Server: Pokrenut na **http://localhost:5173/**'),
        'Server: Pokrenut na **[http://localhost:5173/](http://localhost:5173/)**',
      );
      expect(
        linkifyMarkdownUrls('Open `http://127.0.0.1:8000/api` now.'),
        'Open [`http://127.0.0.1:8000/api`](http://127.0.0.1:8000/api) now.',
      );
      expect(
        linkifyMarkdownUrls('Visit http://localhost:5173/docs.'),
        'Visit [http://localhost:5173/docs](http://localhost:5173/docs).',
      );
      // Existing markdown links and fenced code blocks stay untouched.
      expect(
        linkifyMarkdownUrls('[App](http://localhost:5173/)'),
        '[App](http://localhost:5173/)',
      );
      const fenced = '```bash\ncurl -s http://localhost:5173/\n```';
      expect(linkifyMarkdownUrls(fenced), fenced);
    });
  });
}
