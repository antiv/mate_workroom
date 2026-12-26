import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/auth/pkce.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/approval_models.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/features/chat/chat_event_parser.dart';
import 'package:mate_desktop/features/knowledge/knowledge_models.dart';
import 'package:mate_desktop/features/knowledge/local_knowledge_sync_service.dart';

/// End-to-end client-contract test against a real MATE server container seeded
/// with `shared.contract_test.fake_model` + `shared.contract_test.seed`.
///
/// Automatically skipped unless `MATE_E2E_URL` is set in the environment (e.g.
/// `MATE_E2E_URL=http://127.0.0.1:8000 MATE_E2E_PASSWORD=contract-test`).
void main() {
  final baseUrl = Platform.environment['MATE_E2E_URL'] ?? '';
  final username = Platform.environment['MATE_E2E_USERNAME'] ?? 'admin';
  final password = Platform.environment['MATE_E2E_PASSWORD'] ?? 'contract-test';

  group(
    'MATE server Docker contract E2E (#7)',
    skip: baseUrl.isEmpty
        ? 'Set MATE_E2E_URL to run live MATE server contract E2E tests'
        : false,
    () {
      late Uri baseUri;
      late InMemoryTokenStorage tokenStorage;
      late MateApiClient client;

      setUpAll(() async {
        baseUri = MateApiClient.normalizeBaseUrl(baseUrl);
        tokenStorage = InMemoryTokenStorage();
        client = MateApiClient(
          serverId: 'e2e',
          baseUri: baseUri,
          tokenStorage: tokenStorage,
        );
      });

      tearDownAll(() {
        client.dispose();
      });

      test('exercises PKCE sign-in, token refresh, /run_sse client_tools, approvals, and notifications',
          () async {
        // 1. Server discovery: GET /api/client/info
        final info = await client.getClientInfo();
        expect(info.server, 'mate');
        expect(info.contract, greaterThanOrEqualTo(1));
        expect(info.supportsAppSignIn, isTrue);
        expect(info.supportsClientTools, isTrue);
        expect(info.supportsNotifications, isTrue);

        // 2. Headless PKCE OAuth sign-in via /login + /auth/app/authorize + /auth/app/token
        final tokens = await _headlessPkceSignIn(
          baseUri: baseUri,
          username: username,
          password: password,
        );
        expect(tokens.accessToken, startsWith('mate_at_'));
        expect(tokens.refreshToken, startsWith('mate_rt_'));
        await tokenStorage.write('e2e', tokens);

        // 3. Verify token refresh rotation works end-to-end
        final refreshResp = await http.post(
          baseUri.replace(path: '/auth/app/token'),
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({
            'grant_type': 'refresh_token',
            'refresh_token': tokens.refreshToken,
            'client_id': 'mate-desktop',
          }),
        );
        expect(refreshResp.statusCode, 200, reason: refreshResp.body);
        final rotated = TokenPair.fromTokenResponse(
          jsonDecode(refreshResp.body) as Map<String, dynamic>,
        );
        expect(rotated.accessToken, isNot(tokens.accessToken));
        await tokenStorage.write('e2e', rotated);

        // 4. Identity, workspaces, palette
        final me = await client.getMe();
        expect(me.userId, isNotEmpty);
        final workspaces = await client.getWorkspaces();
        expect(workspaces.workspaces, isNotEmpty);
        final palette = await client.getPalette();
        expect(palette.agents.any((a) => a.name == 'contract_bot'), isTrue);

        // Wait until agent server finishes booting if needed (503 retry).
        SessionInfo? session;
        for (var attempt = 0; attempt < 20; attempt++) {
          try {
            session = await client.createSession(
              agent: 'contract_bot',
              userId: me.userId,
            );
            break;
          } catch (_) {
            if (attempt == 19) rethrow;
            await Future<void>.delayed(const Duration(seconds: 2));
          }
        }
        expect(session, isNotNull);
        final sessionId = session!.id;

        // 5. Plain /run_sse echo from scripted model
        final echoEvents = await client
            .runSse(
              appName: 'contract_bot',
              userId: me.userId,
              sessionId: sessionId,
              parts: const [
                {'text': 'hello contract'},
              ],
            )
            .toList();
        final echoText = echoEvents.map((e) => e.text).join();
        expect(echoText, contains('You said: hello contract'));

        // 6. Client tool round-trip (`write_file` on `notes.md`)
        const writeFileTool = ClientToolDeclaration(
          name: 'write_file',
          description: 'Write a file locally',
          parameters: {
            'type': 'object',
            'properties': {
              'path': {'type': 'string'},
            },
          },
        );
        final pauseEvents = await client
            .runSse(
              appName: 'contract_bot',
              userId: me.userId,
              sessionId: sessionId,
              parts: const [
                {'text': 'call write_file {"path": "notes.md"}'},
              ],
              clientTools: const [writeFileTool],
            )
            .toList();
        final pendingCalls = [
          for (final ev in pauseEvents) ...ev.pendingClientToolCalls,
        ];
        expect(pendingCalls, isNotEmpty);
        final call = pendingCalls.first;
        expect(call.name, 'write_file');

        final resumedEvents = await client
            .runSse(
              appName: 'contract_bot',
              userId: me.userId,
              sessionId: sessionId,
              parts: [
                {
                  'function_response': {
                    'id': call.id,
                    'name': call.name,
                    'response': {'status': 'saved', 'path': 'notes.md'},
                  },
                },
              ],
              clientTools: const [writeFileTool],
            )
            .toList();
        final resumedText = resumedEvents.map((e) => e.text).join();
        expect(resumedText, contains('Tool result:'));

        // 7. Rule refusal (`/etc/passwd` -> "Not that file")
        final refusedEvents = await client
            .runSse(
              appName: 'contract_bot',
              userId: me.userId,
              sessionId: sessionId,
              parts: const [
                {'text': 'call write_file {"path": "/etc/passwd"}'},
              ],
              clientTools: const [writeFileTool],
            )
            .toList();
        final refusedText = refusedEvents.map((e) => e.text).join();
        expect(refusedText, contains('Not that file'));

        // 8. Approval card (`secret.txt` -> adk_request_confirmation) + notifications poll
        final approvalEvents = await client
            .runSse(
              appName: 'contract_bot',
              userId: me.userId,
              sessionId: sessionId,
              parts: const [
                {'text': 'call write_file {"path": "secret.txt"}'},
              ],
              clientTools: const [writeFileTool],
            )
            .toList();
        final confCalls = [
          for (final ev in approvalEvents) ...ev.confirmationCalls,
        ];
        expect(confCalls, isNotEmpty);
        final parsedConf = parseConfirmationCall(confCalls.first);
        expect(parsedConf.toolName, 'write_file');

        final notifs = await client.getNotifications();
        expect(notifs.nextSince, isNotEmpty);

        // 9. Approvals inbox endpoint
        final inbox = await client.getInboxApprovals();
        expect(inbox.total, greaterThanOrEqualTo(0));

        // 10. Paged session list (#11)
        final paged = await client.listWorkroomSessions(
          agent: 'contract_bot',
          userId: me.userId,
          offset: 0,
          limit: 20,
        );
        expect(paged.total, greaterThanOrEqualTo(1));
        expect(paged.sessions.any((s) => s.id == sessionId), isTrue);

        // 11. Operator inbox & live SSE notification stream (#12)
        if (info.supportsOperatorInbox) {
          final handoffs = await client.listHandoffs(open: true);
          expect(handoffs.total, greaterThanOrEqualTo(0));
          final firstEvent = await client
              .streamNotifications()
              .first
              .timeout(const Duration(seconds: 10));
          expect(firstEvent, isA<NotificationsBatchEvent>());
        }

        // 12. Skills (#9) & Memories (#10)
        if (info.supportsSkills) {
          final skills = await client.getAgentSkills('contract_bot');
          expect(skills, isA<List>());
        }
        if (info.supportsMemories) {
          final memories = await client.listMemories(agent: 'contract_bot');
          expect(memories, isA<List>());
        }

        // 12b. Project Memory Blocks CRUD smoke test
        final agentConfigs = await client.listAgentConfigs();
        final mbAgent = agentConfigs
            .where((a) => a.toolConfig['memory_blocks'] == true)
            .firstOrNull;
        if (mbAgent != null) {
          await client.createMemoryBlock(
            mbAgent.name,
            label: 'e2e_policy_block',
            value: 'Always verify order number first.',
            description: 'E2E test block',
          );
          final listedBlocks = await client.listMemoryBlocks(mbAgent.name);
          final createdBlock = listedBlocks
              .where((b) => b.label == 'e2e_policy_block')
              .firstOrNull;
          expect(createdBlock, isNotNull);
          expect(createdBlock!.value, 'Always verify order number first.');
          await client.updateMemoryBlock(
            mbAgent.name,
            createdBlock.id,
            value: 'Always verify order number and email first.',
          );
          await client.deleteMemoryBlock(mbAgent.name, createdBlock.id);
        } else {
          // Seeded contract_bot has no memory_blocks tool; verify route responds cleanly.
          await expectLater(
            client.listMemoryBlocks('contract_bot'),
            throwsA(
              isA<Exception>().having(
                (e) => e.toString(),
                'message',
                contains('memory blocks'),
              ),
            ),
          );
        }

        // 13. Local folder knowledge source full manifest + upload + delete (#10)
        if (info.supportsLocalKnowledge) {
          final initialSources =
              await client.listLocalKnowledgeSources(agent: 'contract_bot');
          expect(initialSources.limits.batch, greaterThan(0));

          final created = await client.createLocalKnowledgeSource(
            agent: 'contract_bot',
            name: 'E2E Test Folder',
          );
          try {
            const docText = '# MATE E2E\nVerified local folder knowledge sync.';
            final hash = LocalKnowledgeSyncService.sha256Hex(docText);
            final manifestRes = await client.syncLocalKnowledgeManifest(
              created.id,
              [KnowledgeManifestEntry(path: 'readme.md', hash: hash)],
            );
            expect(manifestRes.send, contains('readme.md'));

            final uploadRes = await client.uploadLocalKnowledgeDocuments(
              created.id,
              [
                KnowledgeDocumentPayload(
                  path: 'readme.md',
                  title: 'readme.md',
                  text: docText,
                  hash: hash,
                ),
              ],
            );
            expect(uploadRes.written, 1);

            final shared = await client.setLocalKnowledgeSharing(
              created.id,
              share: true,
            );
            expect(shared.sharing, anyOf('requested', 'yes'));
          } finally {
            await client.deleteLocalKnowledgeSource(created.id);
          }
        }
      });
    },
  );
}

Future<TokenPair> _headlessPkceSignIn({
  required Uri baseUri,
  required String username,
  required String password,
}) async {
  final pkce = PkcePair.generate();
  const redirectUri = 'http://127.0.0.1:54321/callback';
  final ioClient = HttpClient()..autoUncompress = true;
  final cookies = <String, String>{};

  void storeCookies(HttpClientResponse resp) {
    for (final c in resp.cookies) {
      cookies[c.name] = c.value;
    }
  }

  String cookieHeader() =>
      cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  try {
    // Step A: Sign in via POST /auth/token (same as templates/login.html)
    // and attach the `auth_token` cookie for the dashboard session.
    final basic = base64Encode(utf8.encode('$username:$password'));
    final loginReq = await ioClient.postUrl(
      baseUri.replace(path: '/auth/token'),
    );
    loginReq.followRedirects = false;
    loginReq.headers.set(HttpHeaders.authorizationHeader, 'Basic $basic');
    final loginResp = await loginReq.close();
    storeCookies(loginResp);
    final loginBody = await utf8.decodeStream(loginResp);
    expect(
      loginResp.statusCode,
      200,
      reason: 'Expected POST /auth/token to succeed: $loginBody',
    );
    final loginJson = jsonDecode(loginBody) as Map<String, dynamic>;
    final sessionToken = loginJson['access_token'] as String?;
    expect(sessionToken, isNotNull);
    cookies['auth_token'] = sessionToken!;

    // Step B: Request /auth/app/authorize consent page
    final authUri = baseUri.replace(
      path: '/auth/app/authorize',
      queryParameters: {
        'response_type': 'code',
        'client_id': 'mate-desktop',
        'redirect_uri': redirectUri,
        'code_challenge': pkce.challenge,
        'code_challenge_method': 'S256',
        'state': pkce.state,
        'device_name': 'CI Contract Test',
      },
    );
    final authGet = await ioClient.getUrl(authUri);
    authGet.followRedirects = false;
    if (cookies.isNotEmpty) {
      authGet.headers.set(HttpHeaders.cookieHeader, cookieHeader());
    }
    final authGetResp = await authGet.close();
    storeCookies(authGetResp);
    final html = await utf8.decodeStream(authGetResp);
    expect(authGetResp.statusCode, 200, reason: 'Expected consent page HTML');

    final nonceMatch = RegExp(
      r'name="nonce"\s+value="([^"]+)"',
    ).firstMatch(html);
    expect(nonceMatch, isNotNull, reason: 'Consent page missing nonce input');
    final nonce = nonceMatch!.group(1)!;

    // Step C: Submit Allow on /auth/app/authorize
    final allowReq = await ioClient.postUrl(
      baseUri.replace(path: '/auth/app/authorize'),
    );
    allowReq.followRedirects = false;
    allowReq.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
    );
    allowReq.headers.set(HttpHeaders.cookieHeader, cookieHeader());
    allowReq.write(
      Uri(queryParameters: {'nonce': nonce, 'decision': 'allow'}).query,
    );
    final allowResp = await allowReq.close();
    await allowResp.drain<void>();
    expect(allowResp.statusCode, anyOf(302, 303));

    final location = allowResp.headers.value(HttpHeaders.locationHeader);
    expect(location, isNotNull);
    final redirected = Uri.parse(location!);
    expect(redirected.queryParameters['state'], pkce.state);
    final code = redirected.queryParameters['code'];
    expect(code, isNotNull);

    // Step D: Exchange authorization code + PKCE verifier at /auth/app/token
    final tokenResp = await http.post(
      baseUri.replace(path: '/auth/app/token'),
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirectUri,
        'client_id': 'mate-desktop',
        'code_verifier': pkce.verifier,
      }),
    );
    expect(tokenResp.statusCode, 200, reason: tokenResp.body);
    return TokenPair.fromTokenResponse(
      jsonDecode(tokenResp.body) as Map<String, dynamic>,
    );
  } finally {
    ioClient.close(force: true);
  }
}
