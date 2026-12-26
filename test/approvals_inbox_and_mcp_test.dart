import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/core/models/server_models.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/approvals/approvals_inbox_view.dart';
import 'package:mate_desktop/features/approvals/approvals_providers.dart';
import 'package:mate_desktop/features/chat/chat_event_parser.dart';
import 'package:mate_desktop/features/local_tools/local_tools_models.dart';
import 'package:mate_desktop/features/servers/server_providers.dart';
import 'package:material_ui/material_ui.dart';

class _TestAuthNotifier extends AuthNotifier {
  _TestAuthNotifier(this._client);

  final MateApiClient _client;

  @override
  AuthState build() {
    return AuthState(
      status: ConnectionStatus.connected,
      serverUrl: 'http://localhost:8000',
      activeServerId: 'test',
      serverInfo: const ServerInfo(
        server: 'mate',
        version: '2.6.0',
        contract: 1,
        features: ['app_sign_in', 'client_tool_rules', 'notifications'],
      ),
      me: const ClientMe(
        userId: 'boss@corp.com',
        workspaceId: 1,
        workspaceRole: 'admin',
        isAdmin: true,
        isPlatformAdmin: false,
      ),
      apiClient: _client,
    );
  }
}

void main() {
  group('ApprovalsInboxView widget tests (#6)', () {
    testWidgets('displays pending approval with rule reason and submits approve with note',
        (tester) async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      String? decidedDecision;
      String? decidedNote;
      var decided = false;

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/approvals') {
          return http.Response(
            jsonEncode({
              'requests': decided
                  ? <dynamic>[]
                  : [
                      {
                        'id': 42,
                        'agent_name': 'finance_agent',
                        'tool_name': 'refund_payment',
                        'tool_args': {'amount': 250},
                        'status': 'pending',
                        'reason': 'Refunds require manager approval',
                        'expires_at': DateTime.now()
                            .toUtc()
                            .add(const Duration(minutes: 10))
                            .toIso8601String(),
                      },
                    ],
              'total': decided ? 0 : 1,
              'can_decide': true,
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/approvals/42/decide') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          decidedDecision = body['decision'] as String?;
          decidedNote = body['note'] as String?;
          decided = true;
          return http.Response(
            jsonEncode({
              'id': 42,
              'status': 'approved',
              'resume_status': 'resumed',
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://localhost:8000'),
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tokenStorageProvider.overrideWithValue(storage),
            authProvider.overrideWith(() => _TestAuthNotifier(client)),
          ],
          child: MaterialApp(
            theme: MateTheme.light(),
            home: const Scaffold(body: ApprovalsInboxView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('finance_agent'), findsOneWidget);
      expect(find.text('refund_payment'), findsOneWidget);
      expect(
        find.text('Rule: Refunds require manager approval'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), 'Looks good');
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();

      expect(decidedDecision, 'approve');
      expect(decidedNote, 'Looks good');
      expect(find.text('No pending approvals'), findsOneWidget);
    });

    testWidgets('hides Approve/Reject buttons when can_decide is false',
        (tester) async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/approvals') {
          return http.Response(
            jsonEncode({
              'requests': [
                {
                  'id': 5,
                  'agent_name': 'ops_agent',
                  'tool_name': 'restart_db',
                  'tool_args': {'env': 'prod'},
                  'status': 'pending',
                },
              ],
              'total': 1,
              'can_decide': false,
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://localhost:8000'),
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tokenStorageProvider.overrideWithValue(storage),
            authProvider.overrideWith(() => _TestAuthNotifier(client)),
          ],
          child: MaterialApp(
            theme: MateTheme.light(),
            home: const Scaffold(body: ApprovalsInboxView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('restart_db'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);
      expect(find.text('Reject'), findsNothing);
      // Clean up provider state
      final element = tester.element(find.byType(ApprovalsInboxView));
      expect(ProviderScope.containerOf(element).read(approvalsProvider).canDecide,
          isFalse);
    });
  });

  group('MCP Studio models & ChatEventParser edge cases (#6)', () {
    test('McpServerConfig round-trips stdio env and HTTP bearer token', () {
      const stdio = McpServerConfig(
        id: 'gh',
        name: 'GitHub',
        transportType: McpTransportType.stdio,
        command: 'npx',
        args: ['-y', '@modelcontextprotocol/server-github'],
        env: {'GITHUB_PERSONAL_ACCESS_TOKEN': 'tok_123'},
      );
      final restoredStdio = McpServerConfig.fromJson(stdio.toJson());
      expect(restoredStdio.command, 'npx');
      expect(restoredStdio.args, stdio.args);
      expect(restoredStdio.env['GITHUB_PERSONAL_ACCESS_TOKEN'], 'tok_123');

      const remote = McpServerConfig(
        id: 'rm',
        name: 'Remote MCP',
        transportType: McpTransportType.http,
        url: 'https://mcp.example.com/mcp',
        bearerToken: 'tok_abc',
      );
      final restoredRemote = McpServerConfig.fromJson(remote.toJson());
      expect(restoredRemote.transportType, McpTransportType.http);
      expect(restoredRemote.url, 'https://mcp.example.com/mcp');
      expect(restoredRemote.bearerToken, 'tok_abc');
    });

    test('eventsToMessages resolves confirmations, formats skill badges, and preserves ratings',
        () {
      var seq = 0;
      final events = [
        ChatEvent.fromJson({
          'id': 'e_user',
          'author': 'user',
          'content': {
            'role': 'user',
            'parts': [
              {'text': 'Analyze report.pdf'},
            ],
          },
        }),
        ChatEvent.fromJson({
          'id': 'e_skill',
          'author': 'bot',
          'content': {
            'role': 'model',
            'parts': [
              {
                'functionCall': {
                  'id': 'fc_skill',
                  'name': 'load_skill',
                  'args': {'name': 'pdf-tools'},
                },
              },
            ],
          },
        }),
        ChatEvent.fromJson({
          'id': 'e_conf',
          'author': 'bot',
          'content': {
            'role': 'model',
            'parts': [
              {
                'functionCall': {
                  'id': 'conf_1',
                  'name': 'adk_request_confirmation',
                  'args': {
                    'originalFunctionCall': {
                      'name': 'write_file',
                      'args': {'path': 'secret.txt'},
                    },
                    'toolConfirmation': {
                      'payload': {
                        'mateAsk': {'by': 'rule', 'undecided': true},
                      },
                    },
                  },
                },
              },
            ],
          },
        }),
        ChatEvent.fromJson({
          'id': 'e_conf_resp',
          'author': 'user',
          'content': {
            'role': 'user',
            'parts': [
              {
                'functionResponse': {
                  'id': 'conf_1',
                  'name': 'adk_request_confirmation',
                  'response': {'confirmed': true},
                },
              },
            ],
          },
        }),
        ChatEvent.fromJson({
          'id': 'e_final',
          'author': 'bot',
          'content': {
            'role': 'model',
            'parts': [
              {'text': 'Done!'},
            ],
          },
        }),
      ];

      final msgs = eventsToMessages(
        events,
        nextId: () => 'm_${++seq}',
        ratings: const {'e_final': 'up'},
      );
      expect(msgs.any((m) => m.text == 'Used skill: pdf-tools' && m.alwaysShowToolEvent), isTrue);
      final approval = msgs.firstWhere((m) => m.inlineApproval != null);
      expect(approval.inlineApproval!.status, 'approved');
      expect(approval.inlineApproval!.askUndecided, isTrue);
      final answer = msgs.firstWhere((m) => m.id == 'e_final');
      expect(answer.rating, 'up');
    });
  });
}
