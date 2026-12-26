import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/server_models.dart';
import 'package:mate_desktop/features/automations/automation_models.dart';
import 'package:mate_desktop/features/automations/automations_provider.dart';
import 'package:mate_desktop/features/servers/server_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
        features: ['app_sign_in', 'client_tools', 'notifications'],
      ),
      me: const ClientMe(
        userId: 'ana@corp.com',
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
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AutomationsNotifier (#13 approval waiting)', () {
    test('reports Waiting for approval with tool name and notifies when adk_request_confirmation is emitted',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at_1', refreshToken: 'rt_1'),
      );

      final ssePayload = [
        'data: ${jsonEncode({
          'id': 'ev_1',
          'author': 'billing_agent',
          'content': {
            'role': 'model',
            'parts': [
              {
                'functionCall': {
                  'id': 'conf_call_1',
                  'name': 'adk_request_confirmation',
                  'args': {
                    'originalFunctionCall': {
                      'id': 'orig_1',
                      'name': 'send_wire_transfer',
                      'args': {'amount': 5000},
                    },
                    'toolConfirmation': {
                      'payload': {
                        'mateAsk': {
                          'by': 'rule',
                          'reason': 'Requires finance sign-off',
                        },
                      },
                    },
                  },
                },
              },
            ],
          },
          'longRunningToolIds': ['conf_call_1'],
        })}',
        '',
        '',
      ].join('\n');

      final mockHttp = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('/sessions')) {
          final body = jsonEncode({
            'id': 'sess_auto_42',
            'appName': 'billing_agent',
            'userId': 'ana@corp.com',
            'state': <String, dynamic>{},
            'events': <dynamic>[],
          });
          return http.StreamedResponse(
            Stream.value(utf8.encode(body)),
            200,
          );
        }
        if (request.url.path == '/run_sse') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(ssePayload)),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        if (request.url.path == '/dashboard/api/workroom/title') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'title': 'Wire check'}))),
            200,
          );
        }
        return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://localhost:8000'),
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final sentNotifications = <({String title, String body, String? payload})>[];
      final container = ProviderContainer(
        overrides: [
          tokenStorageProvider.overrideWithValue(storage),
          authProvider.overrideWith(() => _TestAuthNotifier(client)),
          automationsProvider.overrideWith(
            () => AutomationsNotifier(
              onNotify: ({
                required int id,
                required String title,
                required String body,
                String? payload,
              }) async {
                sentNotifications.add((
                  title: title,
                  body: body,
                  payload: payload,
                ));
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(automationsProvider.notifier);
      // Wait for initial _init microtask.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      await notifier.addAutomation(
        name: 'Daily Payouts',
        agentName: 'billing_agent',
        prompt: 'Process pending wire transfers',
        scheduleType: AutomationScheduleType.daily,
      );
      final id = container.read(automationsProvider).items.single.id;

      await notifier.runNow(id);

      final updated = container.read(automationsProvider).items.single;
      expect(updated.isWaitingForApproval, isTrue);
      expect(updated.waitingApprovalTool, 'send_wire_transfer');
      expect(updated.lastSummary, 'Waiting for approval: send_wire_transfer');
      expect(updated.lastSessionId, 'sess_auto_42');
      expect(updated.lastError, isNull);

      expect(sentNotifications, hasLength(1));
      expect(sentNotifications.single.title, contains('Waiting for approval'));
      expect(sentNotifications.single.body, contains('send_wire_transfer'));
      expect(sentNotifications.single.payload, 'billing_agent::sess_auto_42');
    });

    test('clears waitingApprovalTool and records summary on normal completion',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at_1', refreshToken: 'rt_1'),
      );

      final ssePayload = [
        'data: ${jsonEncode({
          'id': 'ev_2',
          'author': 'ops_agent',
          'content': {
            'role': 'model',
            'parts': [
              {'text': 'All disks below 50%.'},
            ],
          },
        })}',
        '',
        '',
      ].join('\n');

      final mockHttp = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('/sessions')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'id': 'sess_ok_1',
              'appName': 'ops_agent',
              'userId': 'ana@corp.com',
              'state': <String, dynamic>{},
              'events': <dynamic>[],
            }))),
            200,
          );
        }
        if (request.url.path == '/run_sse') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(ssePayload)),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://localhost:8000'),
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final container = ProviderContainer(
        overrides: [
          tokenStorageProvider.overrideWithValue(storage),
          authProvider.overrideWith(() => _TestAuthNotifier(client)),
          automationsProvider.overrideWith(
            () => AutomationsNotifier(
              onNotify: ({
                required int id,
                required String title,
                required String body,
                String? payload,
              }) async {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(automationsProvider.notifier);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await notifier.addAutomation(
        name: 'Disk Check',
        agentName: 'ops_agent',
        prompt: 'Check disk',
        scheduleType: AutomationScheduleType.interval,
      );
      final id = container.read(automationsProvider).items.single.id;
      await notifier.runNow(id);

      final updated = container.read(automationsProvider).items.single;
      expect(updated.isWaitingForApproval, isFalse);
      expect(updated.waitingApprovalTool, isNull);
      expect(updated.lastSummary, 'All disks below 50%.');
      expect(updated.lastSessionId, 'sess_ok_1');
    });

    test('ScheduledAutomation JSON round-trips waiting_approval_tool', () {
      const original = ScheduledAutomation(
        id: 'a1',
        name: 'Check',
        agentName: 'bot',
        prompt: 'Run',
        waitingApprovalTool: 'refund_order',
        lastSessionId: 's9',
      );
      final restored = ScheduledAutomation.fromJson(original.toJson());
      expect(restored.isWaitingForApproval, isTrue);
      expect(restored.waitingApprovalTool, 'refund_order');
      expect(restored.lastSessionId, 's9');
    });
  });
}
