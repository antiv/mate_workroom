import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/api/sse_client.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/core/models/server_models.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/chat/chat_event_parser.dart';
import 'package:mate_desktop/features/chat/widgets/chat_message_row.dart';
import 'package:mate_desktop/features/handoffs/handoffs_provider.dart';
import 'package:mate_desktop/features/notifications/notifications_provider.dart';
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
        features: ['notifications', 'operator_inbox'],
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
  group('SSE notifications stream & fallback (#12)', () {
    test('parseRawSseByteStream parses named events and ignores : alive comments',
        () async {
      const raw = ': alive\n\n'
          'event: notifications\n'
          'data: {"next_since":"t1","approvals":[],"decisions":[],"sessions":[],"handoffs":[{"id":4,"agent_name":"support","status":"waiting","channel":"widget","new_messages":0}]}\n\n'
          'event: end\n'
          'data: {"next_since":"t2"}\n\n';
      final frames = await parseRawSseByteStream(
        Stream.value(utf8.encode(raw)),
      ).toList();
      expect(frames, hasLength(2));
      expect(frames[0].event, 'notifications');
      expect(frames[1].event, 'end');
      expect(jsonDecode(frames[1].data)['next_since'], 't2');
    });

    test('NotificationsPoller reconnects with next_since on event: end and counts handoffs',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at_1', refreshToken: 'rt_1'),
      );

      final seenSince = <String?>[];
      final secondStreamCompleter = Completer<void>();

      final mockHttp = MockClient.streaming((request, _) async {
        if (request.url.path == '/api/client/notifications/stream') {
          seenSince.add(request.url.queryParameters['since']);
          if (seenSince.length == 1) {
            const first = 'event: notifications\n'
                'data: {"next_since":"t1","approvals":[],"decisions":[],"sessions":[],"handoffs":[{"id":4,"agent_name":"support","status":"waiting","channel":"widget","new_messages":0}]}\n\n'
                'event: end\n'
                'data: {"next_since":"t2"}\n\n';
            return http.StreamedResponse(
              Stream.value(utf8.encode(first)),
              200,
              headers: {'content-type': 'text/event-stream'},
            );
          }
          // Second connection: send a new message on handoff #4 and keep open briefly
          final ctrl = StreamController<List<int>>();
          ctrl.add(utf8.encode(
            'event: notifications\n'
            'data: {"next_since":"t3","approvals":[],"decisions":[],"sessions":[],"handoffs":[{"id":4,"agent_name":"support","status":"taken","channel":"widget","new_messages":2}]}\n\n',
          ));
          if (!secondStreamCompleter.isCompleted) {
            secondStreamCompleter.complete();
          }
          return http.StreamedResponse(
            ctrl.stream,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'handoffs': <dynamic>[],
            'total': 0,
            'can_operate': true,
          }))),
          200,
        );
      });

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://localhost:8000'),
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final notifications = <({String title, String body})>[];
      final container = ProviderContainer(
        overrides: [
          tokenStorageProvider.overrideWithValue(storage),
          authProvider.overrideWith(() => _TestAuthNotifier(client)),
          notificationsPollerProvider.overrideWith(
            () => NotificationsPoller(
              onDisplayNotification: ({
                required int id,
                required String title,
                required String body,
              }) async {
                notifications.add((title: title, body: body));
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(notificationsPollerProvider);
      await secondStreamCompleter.future.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(seenSince.length, greaterThanOrEqualTo(2));
      expect(seenSince[0], isNull);
      expect(seenSince[1], 't2');

      final notifState = container.read(notificationsPollerProvider);
      expect(notifState.isStreamingLive, isTrue);
      expect(notifState.pendingHandoffsCount, 1);
      expect(notifications, isNotEmpty);
      expect(notifications.last.title, contains('Handed over'));
      expect(notifications.last.body, contains('2 new message'));
    });

    test('NotificationsPoller falls back to polling when stream answers 429',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at_1', refreshToken: 'rt_1'),
      );

      final polled = Completer<void>();
      final mockHttp = MockClient.streaming((request, _) async {
        if (request.url.path == '/api/client/notifications/stream') {
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"detail":"Too many streams"}')),
            429,
          );
        }
        if (request.url.path == '/api/client/notifications') {
          if (!polled.isCompleted) polled.complete();
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'next_since': 'p1',
              'approvals': <dynamic>[],
              'decisions': <dynamic>[],
              'sessions': <dynamic>[],
              'handoffs': [
                {
                  'id': 9,
                  'agent_name': 'sales',
                  'status': 'waiting',
                  'channel': 'slack',
                  'new_messages': 0,
                }
              ],
            }))),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'handoffs': <dynamic>[],
            'total': 0,
            'can_operate': true,
          }))),
          200,
        );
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
          notificationsPollerProvider.overrideWith(
            () => NotificationsPoller(
              onDisplayNotification: ({
                required int id,
                required String title,
                required String body,
              }) async {},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(notificationsPollerProvider);
      await polled.future.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final state = container.read(notificationsPollerProvider);
      expect(state.isStreamingLive, isFalse);
      expect(state.pendingHandoffsCount, 1);
    });
  });

  group('HandoffsNotifier & operator chat rendering (#12)', () {
    test('handles list, take 409, answer 422, not_delivered, and hand-back',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at_1', refreshToken: 'rt_1'),
      );

      var takeReturns409 = true;
      var answerMode = '422'; // '422' | 'not_delivered'

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/handoffs') {
          return http.Response(
            jsonEncode({
              'handoffs': [
                {
                  'id': 11,
                  'status': 'waiting',
                  'agent_name': 'support_bot',
                  'channel': 'whatsapp',
                  'summary': 'Customer asks about refund',
                  'new_messages': 1,
                }
              ],
              'total': 1,
              'can_operate': true,
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/handoffs/11') {
          return http.Response(
            jsonEncode({
              'handoff': {
                'id': 11,
                'status': takeReturns409 ? 'waiting' : 'taken',
                'agent_name': 'support_bot',
                'channel': 'whatsapp',
                'operator': takeReturns409 ? null : 'ana@corp.com',
              },
              'events': [
                {
                  'id': 'e1',
                  'author': 'user',
                  'content': {
                    'role': 'user',
                    'parts': [
                      {'text': 'Need help with order #12'},
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/handoffs/11/take') {
          if (takeReturns409) {
            return http.Response(
              jsonEncode({'detail': 'Already taken'}),
              409,
            );
          }
          return http.Response(
            jsonEncode({
              'handoff': {
                'id': 11,
                'status': 'taken',
                'agent_name': 'support_bot',
                'channel': 'whatsapp',
                'operator': 'ana@corp.com',
              },
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/handoffs/11/answer') {
          if (answerMode == '422') {
            return http.Response(
              jsonEncode({'detail': 'PII detected in reply'}),
              422,
            );
          }
          return http.Response(
            jsonEncode({
              'handoff': {
                'id': 11,
                'status': 'taken',
                'agent_name': 'support_bot',
                'channel': 'whatsapp',
                'operator': 'ana@corp.com',
              },
              'event': {
                'id': 'e2',
                'author': 'operator',
                'customMetadata': {'mate_operator': 'Ana'},
                'content': {
                  'role': 'model',
                  'parts': [
                    {'text': 'We refunded your order.'},
                  ],
                },
              },
              'not_delivered': 'Outside WhatsApp 24-hour window',
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/handoffs/11/hand-back') {
          return http.Response(
            jsonEncode({
              'handoff': {
                'id': 11,
                'status': 'closed',
                'agent_name': 'support_bot',
                'channel': 'whatsapp',
              },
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

      final container = ProviderContainer(
        overrides: [
          tokenStorageProvider.overrideWithValue(storage),
          authProvider.overrideWith(() => _TestAuthNotifier(client)),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(handoffsProvider.notifier);
      await notifier.refresh();
      expect(container.read(handoffsProvider).canOperate, isTrue);
      expect(container.read(handoffsProvider).handoffs, hasLength(1));

      await notifier.selectHandoff(11);
      // 409 on take
      await notifier.take(11);
      expect(
        container.read(handoffsProvider).errorMessage,
        contains('Someone else already took'),
      );

      // Successful take
      takeReturns409 = false;
      await notifier.take(11);
      expect(container.read(handoffsProvider).selectedDetail!.handoff.isTaken,
          isTrue);

      // 422 guardrail block on answer
      final blockedOk = await notifier.answer(11, 'SSN 123-45-6789');
      expect(blockedOk, isFalse);
      expect(
        container.read(handoffsProvider).errorMessage,
        contains('guardrail blocked'),
      );
      expect(
        container.read(handoffsProvider).errorMessage,
        contains('PII detected'),
      );

      // not_delivered warning on answer
      answerMode = 'not_delivered';
      final ok = await notifier.answer(11, 'We refunded your order.');
      expect(ok, isTrue);
      expect(
        container.read(handoffsProvider).deliveryWarning,
        contains('Outside WhatsApp 24-hour window'),
      );
      expect(
        container.read(handoffsProvider).selectedDetail!.events!.last.operatorName,
        'Ana',
      );

      // Hand back to agent
      await notifier.handBack(11);
      expect(
        container.read(handoffsProvider).selectedDetail!.handoff.status,
        'closed',
      );
    });

    testWidgets('operator event renders mate_operator badge distinctly in chat',
        (tester) async {
      final event = ChatEvent.fromJson({
        'id': 'op_1',
        'author': 'operator',
        'customMetadata': {'mate_operator': 'Maja Petrovic'},
        'content': {
          'role': 'model',
          'parts': [
            {'text': 'Hi! I am taking over to help you.'},
          ],
        },
      });
      expect(event.isOperatorEvent, isTrue);
      expect(event.operatorName, 'Maja Petrovic');

      var seq = 0;
      final msgs = eventsToMessages([event], nextId: () => 'm_${++seq}');
      expect(msgs.single.isOperator, isTrue);
      expect(msgs.single.operatorName, 'Maja Petrovic');

      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.light(),
          home: Scaffold(
            body: ChatMessageRow(
              message: msgs.single,
              rootAgentName: 'support_bot',
              allowedFolders: const [],
              onArtifactTap: (_) {},
              onLocalFileTap: (_) {},
              onOpenWebUrl: (_) {},
              onPreviewHtml: (_, _) {},
              onFeedback: (_, _) {},
              onDecideInlineApproval: (_, _) {},
            ),
          ),
        ),
      );
      expect(find.text('Maja Petrovic'), findsOneWidget);
      expect(find.text('Human operator'), findsOneWidget);
      expect(find.text('Hi! I am taking over to help you.'), findsOneWidget);
    });
  });
}
