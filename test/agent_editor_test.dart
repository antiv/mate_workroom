import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/server_models.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/agents/agent_editor_dialog.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Agent CRUD & AI Generator API', () {
    test('generateAgent, createAgent, createAgentFolder, and reinitializeAgent',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'srv',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final calls = <String>[];
      Map<String, String>? createdForm;

      final mockHttp = MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path == '/dashboard/api/projects') {
          return http.Response(
            jsonEncode({
              'projects': [
                {'id': 3, 'name': 'Mobile Apps', 'description': 'Flutter apps'},
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/agents/generate') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['prompt'], 'Review Flutter code');
          expect(body['project_id'], 3);
          return http.Response(
            jsonEncode({
              'name': 'flutter_reviewer',
              'type': 'llm',
              'description': 'Reviews Flutter PRs.',
              'instruction': 'Check widgets and state management.',
              'model_name': 'gemini-2.5-flash',
              'skills': ['dart-style'],
              'tool_config': {
                'skills': ['dart-style'],
              },
              'generator_model': 'openai/gpt-4o',
              'notes': ['Written by openai/gpt-4o from your description.'],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/agents' &&
            request.method == 'POST') {
          createdForm = Uri.splitQueryString(request.body);
          return http.Response(
            jsonEncode({'success': true, 'message': 'Agent created'}),
            200,
          );
        }
        if (request.url.path ==
            '/dashboard/api/agents/flutter_reviewer/create-folder') {
          return http.Response(
            jsonEncode({'success': true, 'skipped': false}),
            200,
          );
        }
        if (request.url.path ==
            '/dashboard/api/agents/flutter_reviewer/reinitialize') {
          return http.Response(
            jsonEncode({'success': true}),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final client = MateApiClient(
        serverId: 'srv',
        baseUri: Uri.parse('http://localhost:8000'),
        workspaceId: 1,
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final projects = await client.listProjects();
      expect(projects, hasLength(1));
      expect(projects.first.id, 3);
      expect(projects.first.name, 'Mobile Apps');

      final draft = await client.generateAgent(
        prompt: 'Review Flutter code',
        projectId: 3,
      );
      expect(draft.name, 'flutter_reviewer');
      expect(draft.type, 'llm');
      expect(draft.skills, ['dart-style']);
      expect(draft.notes, hasLength(1));

      await client.createAgent(
        name: draft.name,
        projectId: 3,
        modelName: draft.modelName,
        description: draft.description,
        instruction: draft.instruction,
        toolConfig: {
          'skills': draft.skills,
          'client_tools': true,
        },
      );
      await client.createAgentFolder(draft.name);
      await client.reinitializeAgent(draft.name);

      expect(createdForm, isNotNull);
      expect(createdForm!['name'], 'flutter_reviewer');
      expect(createdForm!['type'], 'llm');
      expect(createdForm!['project_id'], '3');
      final decodedToolCfg =
          jsonDecode(createdForm!['tool_config']!) as Map<String, dynamic>;
      expect(decodedToolCfg['client_tools'], isTrue);
      expect(decodedToolCfg['skills'], ['dart-style']);
      expect(calls, [
        'GET /dashboard/api/projects',
        'POST /dashboard/api/agents/generate',
        'POST /dashboard/api/agents',
        'POST /dashboard/api/agents/flutter_reviewer/create-folder',
        'POST /dashboard/api/agents/flutter_reviewer/reinitialize',
      ]);
    });

    test('updateAgentConfig preserves stored secret sentinel and extra fields',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'srv',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      Map<String, String>? putForm;
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/agents/42' &&
            request.method == 'PUT') {
          putForm = Uri.splitQueryString(request.body);
          return http.Response(jsonEncode({'success': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final client = MateApiClient(
        serverId: 'srv',
        baseUri: Uri.parse('http://localhost:8000'),
        workspaceId: 1,
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final existing = DashboardAgentConfig.fromJson({
        'id': 42,
        'name': 'coder_root',
        'type': 'llm',
        'project_id': 2,
        'model_name': 'gemini-2.5-flash',
        'model_api_key': '__STORED_SECRET__',
        'description': 'Old desc',
        'instruction': 'Old instr',
        'tool_config': {'web_search': true, 'skills': ['old-skill']},
        'parent_agents': <String>[],
      });

      await client.updateAgentConfig(
        existing,
        name: 'coder_root',
        projectId: 2,
        modelName: 'openrouter/qwen/qwen3-coder-next',
        description: 'New desc',
        instruction: 'New instr',
        toolConfig: {'web_search': true, 'client_tools': true},
      );

      expect(putForm, isNotNull);
      expect(putForm!['model_api_key'], '__STORED_SECRET__');
      expect(putForm!['model_name'], 'openrouter/qwen/qwen3-coder-next');
      expect(putForm!['description'], 'New desc');
      final decodedToolCfg =
          jsonDecode(putForm!['tool_config']!) as Map<String, dynamic>;
      expect(decodedToolCfg['web_search'], isTrue);
      expect(decodedToolCfg['client_tools'], isTrue);
    });
  });

  group('AgentEditorDialog widget', () {
    testWidgets('generates draft with AI, creates & activates agent cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = InMemoryTokenStorage();
      await storage.write(
        'srv',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final requests = <String>[];
      final mockHttp = MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        if (request.url.path == '/dashboard/api/projects') {
          return http.Response(
            jsonEncode({
              'projects': [
                {'id': 1, 'name': 'Default Project'},
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/skills') {
          return http.Response(
            jsonEncode({
              'skills': [
                {
                  'id': 1,
                  'name': 'dart-style',
                  'description': 'Dart style guide',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/agents' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'configs': [
                {
                  'id': 1,
                  'name': 'existing_agent',
                  'model_name': 'gemini-2.5-flash',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/agents/generate') {
          return http.Response(
            jsonEncode({
              'name': 'qa_helper',
              'type': 'llm',
              'description': 'Writes clean unit tests.',
              'instruction': 'Always verify edge cases.',
              'model_name': 'gemini-2.5-flash',
              'skills': ['dart-style'],
              'tool_config': {
                'skills': ['dart-style'],
              },
              'notes': ['Written by gemini-2.5-flash from your description.'],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/agents' &&
            request.method == 'POST') {
          return http.Response(jsonEncode({'success': true}), 200);
        }
        if (request.url.path ==
                '/dashboard/api/agents/qa_helper/create-folder' ||
            request.url.path ==
                '/dashboard/api/agents/qa_helper/reinitialize') {
          return http.Response(jsonEncode({'success': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final client = MateApiClient(
        serverId: 'srv',
        baseUri: Uri.parse('http://localhost:8000'),
        workspaceId: 1,
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      AgentEditorResult? dialogResult;
      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  dialogResult = await showAgentEditorDialog(
                    context,
                    client: client,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('AI Agent Helper'), findsOneWidget);
      expect(find.text('dart-style'), findsOneWidget);

      // Fill AI prompt and generate.
      await tester.enterText(
        find.byType(TextField).first,
        'Help write Flutter unit tests',
      );
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();

      expect(find.text('qa_helper'), findsOneWidget);
      expect(
        find.text('Written by gemini-2.5-flash from your description.'),
        findsOneWidget,
      );

      // Save & Activate.
      await tester.tap(find.text('Create & Activate'));
      await tester.pumpAndSettle();

      expect(dialogResult, isNotNull);
      expect(dialogResult!.agentName, 'qa_helper');
      expect(dialogResult!.created, isTrue);
      expect(
        requests,
        containsAll([
          'POST /dashboard/api/agents/generate',
          'POST /dashboard/api/agents',
          'POST /dashboard/api/agents/qa_helper/create-folder',
          'POST /dashboard/api/agents/qa_helper/reinitialize',
        ]),
      );
    });

    testWidgets('deletes existing agent with confirmation and delete_folder',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final storage = InMemoryTokenStorage();
      await storage.write(
        'srv',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      Uri? deletedUri;
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/projects') {
          return http.Response(
            jsonEncode({
              'projects': [
                {'id': 1, 'name': 'Default Project'},
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/dashboard/api/skills') {
          return http.Response(jsonEncode({'skills': []}), 200);
        }
        if (request.url.path == '/dashboard/api/agents' &&
            request.method == 'GET') {
          return http.Response(jsonEncode({'configs': []}), 200);
        }
        if (request.url.path == '/dashboard/api/agents/99' &&
            request.method == 'DELETE') {
          deletedUri = request.url;
          return http.Response(jsonEncode({'success': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final client = MateApiClient(
        serverId: 'srv',
        baseUri: Uri.parse('http://localhost:8000'),
        workspaceId: 1,
        tokenStorage: storage,
        httpClient: mockHttp,
      );

      final existing = DashboardAgentConfig.fromJson({
        'id': 99,
        'name': 'temp_agent',
        'type': 'llm',
        'project_id': 1,
        'model_name': 'gemini-2.5-flash',
        'description': 'Temp',
        'instruction': 'Temp instruction',
        'hardcoded': false,
      });

      AgentEditorResult? dialogResult;
      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  dialogResult = await showAgentEditorDialog(
                    context,
                    client: client,
                    existing: existing,
                  );
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Delete agent?'), findsOneWidget);
      expect(find.text('Also delete agent folder on server'), findsOneWidget);

      await tester.tap(find.text('Delete agent'));
      await tester.pumpAndSettle();

      expect(dialogResult, isNotNull);
      expect(dialogResult!.deleted, isTrue);
      expect(dialogResult!.agentName, 'temp_agent');
      expect(deletedUri, isNotNull);
      expect(deletedUri!.queryParameters['delete_folder'], 'true');
    });
  });
}
