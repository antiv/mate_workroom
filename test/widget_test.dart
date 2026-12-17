import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/app.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/server_models.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/chat/chat_screen.dart';
import 'package:mate_desktop/features/servers/server_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ConnectedAuthNotifier extends AuthNotifier {
  _ConnectedAuthNotifier(this._client);

  final MateApiClient _client;

  @override
  AuthState build() {
    return AuthState(
      status: ConnectionStatus.connected,
      serverUrl: 'http://localhost:8000',
      me: const ClientMe(
        userId: 'ivan@corp.com',
        workspaceId: 1,
        workspaceRole: 'admin',
        isAdmin: true,
        isPlatformAdmin: true,
      ),
      workspaces: const [
        Workspace(id: 1, name: 'Default', role: 'admin'),
      ],
      activeWorkspaceId: 1,
      apiClient: _client,
    );
  }
}

void main() {
  testWidgets('renders ConnectScreen and toggles theme when not signed in',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'mate_has_seen_onboarding': true,
    });
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        ],
        child: const MateDesktopApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('MATE Workroom'), findsOneWidget);
    expect(find.text('Sign in via Browser'), findsOneWidget);
    expect(find.text('System'), findsOneWidget);

    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(find.text('Light'), findsOneWidget);

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(find.text('Dark'), findsOneWidget);
  });

  testWidgets(
      'ChatScreen restores last selected agent, filters agents, and renders cleanly',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'mate_last_selected_agent': 'billing_helper',
      'mate_has_seen_onboarding': true,
    });
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final storage = InMemoryTokenStorage();
    await storage.write(
      'test',
      const TokenPair(accessToken: 'mate_at_ok', refreshToken: 'mate_rt_ok'),
    );

    final mockHttp = MockClient((request) async {
      if (request.url.path == '/dashboard/api/palette') {
        return http.Response(
          jsonEncode({
            'agents': [
              {
                'name': 'root_assistant',
                'description': 'Main root agent',
                'project': 'Default',
              },
              {
                'name': 'billing_helper',
                'description': 'Handles invoices',
                'project': 'Finance',
              },
              {
                'name': 'hidden_sub_agent',
                'description': 'Sub-agent only visible to admin in palette',
                'project': 'Default',
              },
            ],
            'sessions': <dynamic>[],
          }),
          200,
        );
      }
      if (request.url.path == '/list-apps') {
        return http.Response(
          jsonEncode(['root_assistant', 'billing_helper']),
          200,
        );
      }
      if (request.url.path == '/dashboard/api/approvals') {
        return http.Response(
          jsonEncode({
            'requests': [
              {
                'id': 7,
                'agent_name': 'billing_helper',
                'tool_name': 'send_invoice',
                'tool_args': {'amount': 120},
                'status': 'pending',
              }
            ],
            'total': 1,
            'can_decide': true,
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/sessions')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'sess_1',
              'appName': 'billing_helper',
              'userId': 'ivan@corp.com',
              'state': {'_title': 'Invoice review'},
              'events': <dynamic>[],
            }
          ]),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final client = MateApiClient(
      serverId: 'test',
      baseUri: Uri.parse('http://localhost:8000'),
      workspaceId: 1,
      tokenStorage: storage,
      httpClient: mockHttp,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tokenStorageProvider.overrideWithValue(storage),
          authProvider.overrideWith(() => _ConnectedAuthNotifier(client)),
        ],
        child: MaterialApp(
          theme: MateTheme.light(),
          darkTheme: MateTheme.dark(),
          themeMode: ThemeMode.dark,
          home: const ChatScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Sub-agent filtered out, last selected agent preselected
    expect(find.text('hidden_sub_agent'), findsNothing);
    expect(find.text('Invoice review'), findsOneWidget);
    expect(find.text('Message billing_helper...'), findsOneWidget);

    // Search/filter agents list
    await tester.enterText(
      find.widgetWithText(TextField, 'Filter agents...'),
      'root',
    );
    await tester.pumpAndSettle();
    expect(find.text('root_assistant'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ChatScreen adapts to mobile/compact width with Drawer',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'mate_has_seen_onboarding': true,
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final storage = InMemoryTokenStorage();
    await storage.write(
      'test',
      const TokenPair(accessToken: 'mate_at_ok', refreshToken: 'mate_rt_ok'),
    );

    final mockHttp = MockClient((request) async {
      if (request.url.path == '/dashboard/api/palette') {
        return http.Response(
          jsonEncode({
            'agents': [
              {
                'name': 'mobile_agent',
                'description': 'Helpful assistant',
                'project': 'Default',
              }
            ],
            'sessions': <dynamic>[],
          }),
          200,
        );
      }
      if (request.url.path == '/list-apps') {
        return http.Response(jsonEncode(['mobile_agent']), 200);
      }
      if (request.url.path == '/dashboard/api/approvals') {
        return http.Response(
          jsonEncode({'requests': <dynamic>[], 'total': 0, 'can_decide': true}),
          200,
        );
      }
      if (request.url.path.endsWith('/sessions')) {
        return http.Response(jsonEncode(<dynamic>[]), 200);
      }
      return http.Response('{}', 200);
    });

    final client = MateApiClient(
      serverId: 'test',
      baseUri: Uri.parse('http://localhost:8000'),
      workspaceId: 1,
      tokenStorage: storage,
      httpClient: mockHttp,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tokenStorageProvider.overrideWithValue(storage),
          authProvider.overrideWith(() => _ConnectedAuthNotifier(client)),
        ],
        child: MaterialApp(
          theme: MateTheme.light(),
          darkTheme: MateTheme.dark(),
          themeMode: ThemeMode.dark,
          home: const ChatScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Hamburger menu button appears on compact width; tapping opens drawer.
    expect(find.byTooltip('Open menu'), findsOneWidget);
    await tester.tap(find.byTooltip('Open menu'));
    await tester.pumpAndSettle();
    expect(find.text('Approvals Inbox'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ChatScreen top bar does not overflow on narrow desktop with Context panel open',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'mate_has_seen_onboarding': true,
    });
    tester.view.physicalSize = const Size(860, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final storage = InMemoryTokenStorage();
    await storage.write(
      'test',
      const TokenPair(accessToken: 'mate_at_ok', refreshToken: 'mate_rt_ok'),
    );

    final mockHttp = MockClient((request) async {
      if (request.url.path == '/dashboard/api/palette') {
        return http.Response(
          jsonEncode({
            'agents': [
              {
                'name': 'mate_desktop_showcase',
                'description': 'Helpful assistant',
                'project': 'Default',
              }
            ],
            'sessions': <dynamic>[],
          }),
          200,
        );
      }
      if (request.url.path == '/list-apps') {
        return http.Response(jsonEncode(['mate_desktop_showcase']), 200);
      }
      if (request.url.path == '/dashboard/api/approvals') {
        return http.Response(
          jsonEncode({'requests': <dynamic>[], 'total': 0, 'can_decide': true}),
          200,
        );
      }
      if (request.url.path.endsWith('/sessions')) {
        return http.Response(jsonEncode(<dynamic>[]), 200);
      }
      return http.Response('{}', 200);
    });

    final client = MateApiClient(
      serverId: 'test',
      baseUri: Uri.parse('http://localhost:8000'),
      workspaceId: 1,
      tokenStorage: storage,
      httpClient: mockHttp,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tokenStorageProvider.overrideWithValue(storage),
          authProvider.overrideWith(() => _ConnectedAuthNotifier(client)),
        ],
        child: MaterialApp(
          theme: MateTheme.light(),
          darkTheme: MateTheme.dark(),
          themeMode: ThemeMode.dark,
          home: const ChatScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Context Inspector panel on narrow desktop width (sidebar + panel both open).
    await tester.tap(find.text('0'));
    await tester.pumpAndSettle();

    expect(find.text('Context'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
