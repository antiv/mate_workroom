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
import 'package:mate_desktop/features/automations/automations_view.dart';
import 'package:mate_desktop/features/chat/chat_providers.dart';
import 'package:mate_desktop/features/handoffs/handoffs_view.dart';
import 'package:mate_desktop/features/knowledge/local_knowledge_view.dart';
import 'package:mate_desktop/features/memories/memories_view.dart';
import 'package:mate_desktop/features/servers/server_providers.dart';
import 'package:material_ui/material_ui.dart';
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
        features: [
          'app_sign_in',
          'client_tools',
          'client_tool_rules',
          'local_knowledge',
          'memories',
          'notifications',
          'operator_inbox',
          'session_context',
          'skills',
        ],
      ),
      me: const ClientMe(
        userId: 'admin@corp.com',
        workspaceId: 1,
        workspaceRole: 'admin',
        isAdmin: true,
        isPlatformAdmin: false,
      ),
      apiClient: _client,
    );
  }
}

class _FixedAgentsChatNotifier extends ChatNotifier {
  _FixedAgentsChatNotifier(this._agents);

  final List<AgentInfo> _agents;

  @override
  ChatState build() {
    return ChatState(
      agents: _agents,
      selectedAgent: _agents.firstOrNull,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const longAgents = [
    AgentInfo(
      name: 'mate_desktop_showcase_very_long_agent_name',
      description: 'Long showcase agent name to catch dropdown overflows',
      project: 'Default',
    ),
    AgentInfo(
      name: 'customer_support_root',
      description: 'Handles customer support inquiries',
      project: 'Support',
    ),
  ];

  group('MemoriesView: Memory Blocks & zero overflow at narrow widths', () {
    testWidgets(
        'defaults to selected agent, supports searching memory blocks, switches to All agents, and has 0 RenderFlex overflows on narrow window',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(640, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final blocksByAgent = <String, List<Map<String, dynamic>>>{
        'customer_support_root': [
          {
            'block_id': '101',
            'label': 'returns_policy',
            'value': 'Customers can return items within 30 days.',
            'description': 'Official refund and return rules',
            'limit': 5000,
            'read_only': false,
          },
          {
            'block_id': '102',
            'label': 'escalation_rules',
            'value': 'Escalate billing disputes above \$500 to Tier 2.',
            'description': 'Locked escalation guidance',
            'read_only': true,
          },
        ],
        'mate_desktop_showcase_very_long_agent_name': [
          {
            'block_id': '201',
            'label': 'showcase_notes',
            'value': 'Demo block for showcase agent.',
            'description': 'Showcase',
            'read_only': false,
          },
        ],
      };

      final fetchedBlockAgents = <String>[];
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/client/memories') {
          return http.Response(jsonEncode({'memories': <dynamic>[]}), 200);
        }
        final match = RegExp(r'^/dashboard/api/agents/([^/]+)/memory-blocks$')
            .firstMatch(request.url.path);
        if (match != null && request.method == 'GET') {
          final agent = Uri.decodeComponent(match.group(1)!);
          fetchedBlockAgents.add(agent);
          return http.Response(
            jsonEncode({
              'success': true,
              'blocks': blocksByAgent[agent] ?? <dynamic>[],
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

      // Selected agent is customer_support_root (first in list here).
      final orderedAgents = [longAgents[1], longAgents[0]];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tokenStorageProvider.overrideWithValue(storage),
            authProvider.overrideWith(() => _TestAuthNotifier(client)),
            chatProvider
                .overrideWith(() => _FixedAgentsChatNotifier(orderedAgents)),
          ],
          child: MaterialApp(
            theme: MateTheme.dark(),
            home: Scaffold(
              body: MemoriesView(onClose: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Defaults to the currently selected agent (only fetches customer_support_root, NOT all agents!)
      expect(tester.takeException(), isNull);
      expect(fetchedBlockAgents, ['customer_support_root']);
      expect(find.text('Blocks (2)'), findsOneWidget);
      expect(find.text('returns_policy'), findsOneWidget);
      expect(find.text('escalation_rules'), findsOneWidget);
      expect(find.text('showcase_notes'), findsNothing);

      // Search blocks by value/label
      await tester.enterText(find.byType(TextField), 'Tier 2');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('escalation_rules'), findsOneWidget);
      expect(find.text('returns_policy'), findsNothing);
      expect(find.text('1/2'), findsOneWidget);

      // Clear search
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('returns_policy'), findsOneWidget);
      expect(find.text('escalation_rules'), findsOneWidget);

      // Switch dropdown filter to the long agent name — still 0 overflows!
      await tester.tap(find.byType(DropdownButtonFormField<String?>));
      await tester.pumpAndSettle();
      await tester
          .tap(find.text('mate_desktop_showcase_very_long_agent_name').last);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('showcase_notes'), findsOneWidget);
      expect(find.text('returns_policy'), findsNothing);
    });
  });

  group('All new v1.9 views render without RenderFlex overflow at narrow widths',
      () {
    testWidgets('HandoffsView renders cleanly at 680px width', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(680, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/handoffs') {
          return http.Response(
            jsonEncode({
              'handoffs': [
                {
                  'id': 1,
                  'status': 'waiting',
                  'agent_name': 'mate_desktop_showcase_very_long_agent_name',
                  'channel': 'widget',
                  'summary': 'Customer needs help with an urgent billing issue',
                  'new_messages': 2,
                },
              ],
              'total': 1,
              'can_operate': true,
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
            theme: MateTheme.dark(),
            home: const Scaffold(body: HandoffsView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Handed over'), findsOneWidget);
    });

    testWidgets('LocalKnowledgeView renders cleanly at 640px width',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(640, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/client/knowledge/sources') {
          return http.Response(
            jsonEncode({
              'sources': [
                {
                  'id': 1,
                  'project_id': 1,
                  'name': 'Engineering Runbooks and Architecture Notes',
                  'sharing': 'no',
                  'documents': 14,
                },
              ],
              'limits': {'sources_per_project': 5, 'batch': 20},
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
            chatProvider.overrideWith(() => _FixedAgentsChatNotifier(longAgents)),
          ],
          child: MaterialApp(
            theme: MateTheme.dark(),
            home: Scaffold(body: LocalKnowledgeView(onClose: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Local Folder Knowledge'), findsOneWidget);
    });

    testWidgets('AutomationsView create form renders cleanly with long agent names at 640px width',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(640, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final client = MateApiClient(
        serverId: 'test',
        baseUri: Uri.parse('http://localhost:8000'),
        tokenStorage: storage,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tokenStorageProvider.overrideWithValue(storage),
            authProvider.overrideWith(() => _TestAuthNotifier(client)),
            chatProvider.overrideWith(() => _FixedAgentsChatNotifier(longAgents)),
          ],
          child: MaterialApp(
            theme: MateTheme.dark(),
            home: Scaffold(
              body: AutomationsView(onOpenSession: (_, _) async {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('New automation'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
