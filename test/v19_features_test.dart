import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/core/models/server_models.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/chat/chat_providers.dart';
import 'package:mate_desktop/features/chat/widgets/chat_composer.dart';
import 'package:mate_desktop/features/chat/widgets/chat_message_row.dart';
import 'package:mate_desktop/features/knowledge/knowledge_models.dart';
import 'package:mate_desktop/features/knowledge/knowledge_provider.dart';
import 'package:mate_desktop/features/knowledge/local_knowledge_sync_service.dart';
import 'package:mate_desktop/features/memories/memories_provider.dart';
import 'package:mate_desktop/features/servers/server_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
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
        userId: 'ana@corp.com',
        workspaceId: 1,
        workspaceRole: 'member',
        isAdmin: false,
        isPlatformAdmin: false,
      ),
      apiClient: _client,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('#11 Paged session list & 404 fallback', () {
    test('loads 20 sessions, loads next page on loadMoreSessions, and does not reload on openSession',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      var pagedCalls = 0;
      final offsets = <String?>[];
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/palette') {
          return http.Response(
            jsonEncode({
              'agents': [
                {'name': 'bot', 'description': 'Bot', 'project': 'Default'},
              ],
              'sessions': <dynamic>[],
            }),
            200,
          );
        }
        if (request.url.path == '/list-apps') {
          return http.Response(jsonEncode(['bot']), 200);
        }
        if (request.url.path == '/dashboard/api/workroom/sessions') {
          pagedCalls++;
          final offsetStr = request.url.queryParameters['offset'];
          offsets.add(offsetStr);
          final offset = int.tryParse(offsetStr ?? '0') ?? 0;
          final pageItems = [
            for (var i = offset; i < offset + 20 && i < 25; i++)
              {
                'id': 's_$i',
                'title': 'Chat $i',
                'updated_at': '2026-12-25T10:00:00Z',
              },
          ];
          return http.Response(
            jsonEncode({'sessions': pageItems, 'total': 25}),
            200,
          );
        }
        if (request.url.path == '/apps/bot/users/ana%40corp.com/sessions/s_1') {
          return http.Response(
            jsonEncode({
              'id': 's_1',
              'appName': 'bot',
              'userId': 'ana@corp.com',
              'state': {'_title': 'Chat 1'},
              'events': <dynamic>[],
            }),
            200,
          );
        }
        if (request.url.path == '/api/client/skills') {
          return http.Response(
            jsonEncode({
              'agent': 'bot',
              'skills': [
                {'name': 'pdf-tools', 'description': 'Reads PDFs.'},
              ],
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

      final notifier = container.read(chatProvider.notifier);
      await notifier.loadPalette();

      var s = container.read(chatProvider);
      expect(s.sessions, hasLength(20));
      expect(s.sessionsTotal, 25);
      expect(s.hasMoreSessions, isTrue);
      expect(offsets, ['0']);
      expect(s.agentSkills.map((k) => k.name), ['pdf-tools']);

      await notifier.loadMoreSessions();
      s = container.read(chatProvider);
      expect(s.sessions, hasLength(25));
      expect(s.hasMoreSessions, isFalse);
      expect(offsets, ['0', '20']);

      final callsBeforeOpen = pagedCalls;
      await notifier.openSession('s_1');
      expect(pagedCalls, callsBeforeOpen);
      expect(container.read(chatProvider).selectedSession?.id, 's_1');
    });

    test('falls back to legacy listSessions on 404 from pre-2.6 server',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      var legacyCalls = 0;
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/dashboard/api/palette') {
          return http.Response(
            jsonEncode({
              'agents': [
                {'name': 'bot', 'description': 'Bot', 'project': 'Default'},
              ],
              'sessions': <dynamic>[],
            }),
            200,
          );
        }
        if (request.url.path == '/list-apps') {
          return http.Response(jsonEncode(['bot']), 200);
        }
        if (request.url.path == '/dashboard/api/workroom/sessions') {
          return http.Response('Not Found', 404);
        }
        if (request.url.path == '/apps/bot/users/ana%40corp.com/sessions') {
          legacyCalls++;
          return http.Response(
            jsonEncode([
              {
                'id': 'legacy_1',
                'appName': 'bot',
                'userId': 'ana@corp.com',
                'state': {'_title': 'Legacy chat'},
                'events': <dynamic>[],
              },
            ]),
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

      await container.read(chatProvider.notifier).loadPalette();
      final s = container.read(chatProvider);
      expect(legacyCalls, 1);
      expect(s.sessions.single.id, 'legacy_1');
      expect(s.sessions.single.title, 'Legacy chat');
      expect(s.hasMoreSessions, isFalse);
    });
  });

  group('#9 /skill autocomplete & mateAsk approval reason', () {
    test('matchSkillAutocomplete matches /, /skill, and filtered skill names',
        () {
      const skills = [
        AgentSkillInfo(name: 'pdf-tools', description: 'Reads PDFs'),
        AgentSkillInfo(name: 'git-review', description: 'Reviews diffs'),
      ];

      final onSlash = matchSkillAutocomplete('/', 1, skills);
      expect(onSlash, isNotNull);
      expect(onSlash!.startOffset, 0);
      expect(onSlash.matches, hasLength(2));

      final onPrefix = matchSkillAutocomplete('Please use /skill pdf', 21, skills);
      expect(onPrefix, isNotNull);
      expect(onPrefix!.startOffset, 11);
      expect(onPrefix.matches.single.name, 'pdf-tools');

      final onNoMatch = matchSkillAutocomplete('Hello world', 11, skills);
      expect(onNoMatch, isNull);
    });

    testWidgets('parseConfirmationCall extracts mateAsk rule reason and renders on card',
        (tester) async {
      final call = FunctionCallPart.fromJson({
        'id': 'c1',
        'name': 'adk_request_confirmation',
        'args': {
          'originalFunctionCall': {
            'name': 'local_run_command',
            'args': {'command': 'rm -rf tmp'},
          },
          'toolConfirmation': {
            'hint': 'Code runs on your computer',
            'payload': {
              'mateAsk': {
                'by': 'rule',
                'reason': 'Code runs on your computer',
              },
            },
          },
        },
      });
      final parsed = parseConfirmationCall(call);
      expect(parsed.askBy, 'rule');
      expect(parsed.askReason, 'Code runs on your computer');
      expect(parsed.askUndecided, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          theme: MateTheme.light(),
          home: Scaffold(
            body: ChatMessageRow(
              message: ChatMessageItem(
                id: 'm1',
                role: 'approval',
                text: '',
                inlineApproval: parsed,
              ),
              rootAgentName: 'bot',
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

      expect(find.text('Rule: Code runs on your computer'), findsOneWidget);
      expect(find.text('Confirmation required: local_run_command'), findsOneWidget);
    });
  });

  group('#10 Memories & Local Folder Knowledge Source', () {
    test('MemoriesNotifier lists, deletes one, and clears all memories',
        () async {
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final deletedIds = <int>[];
      var clearedAll = false;
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/client/memories' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'memories': [
                {
                  'id': 7,
                  'agent': 'bot',
                  'kind': 'memory',
                  'content': 'Works from Belgrade.',
                  'updated_at': '2026-12-20T10:00:00Z',
                },
                {
                  'id': 8,
                  'agent': 'bot',
                  'kind': 'profile',
                  'content': 'Prefers concise answers.',
                  'updated_at': '2026-12-21T10:00:00Z',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/api/client/memories/7' &&
            request.method == 'DELETE') {
          deletedIds.add(7);
          return http.Response(jsonEncode({'deleted': 1}), 200);
        }
        if (request.url.path == '/api/client/memories' &&
            request.method == 'DELETE') {
          clearedAll = true;
          return http.Response(jsonEncode({'deleted': 1}), 200);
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

      final notifier = container.read(memoriesProvider.notifier);
      await notifier.refresh();
      expect(container.read(memoriesProvider).memories, hasLength(2));
      expect(container.read(memoriesProvider).memories[1].isProfile, isTrue);

      await notifier.deleteMemory(7);
      expect(deletedIds, [7]);
      expect(container.read(memoriesProvider).memories, hasLength(1));

      final count = await notifier.deleteAll();
      expect(clearedAll, isTrue);
      expect(count, 1);
      expect(container.read(memoriesProvider).memories, isEmpty);
    });

    test('LocalKnowledgeSyncService scans folder, skips .git & escaping symlinks, and chunks batches',
        () async {
      final tmp = await Directory.systemTemp.createTemp('mate_lk_test_');
      final outside = await Directory.systemTemp.createTemp('mate_lk_out_');
      addTearDown(() async {
        await tmp.delete(recursive: true);
        await outside.delete(recursive: true);
      });

      await File(p.join(tmp.path, 'notes.md')).writeAsString('# Notes\nHello');
      await Directory(p.join(tmp.path, '.git')).create();
      await File(p.join(tmp.path, '.git', 'HEAD')).writeAsString('ref: main');
      final secretFile = File(p.join(outside.path, 'secret.txt'));
      await secretFile.writeAsString('top secret');
      await Link(p.join(tmp.path, 'escape.txt')).create(secretFile.path);

      final scan = await LocalKnowledgeSyncService.scanFolder(tmp.path);
      expect(scan.files.map((f) => f.relativePath), ['notes.md']);
      expect(
        scan.files.single.hash,
        LocalKnowledgeSyncService.sha256Hex('# Notes\nHello'),
      );
      expect(
        scan.skipped.any((s) => s.relativePath == 'escape.txt'),
        isTrue,
      );

      // Batch chunking by count AND byte size
      final docs = [
        for (var i = 0; i < 25; i++)
          KnowledgeDocumentPayload(
            path: 'f_$i.txt',
            title: 'f_$i.txt',
            text: 'hello $i',
            hash: LocalKnowledgeSyncService.sha256Hex('hello $i'),
          ),
      ];
      final batches = LocalKnowledgeSyncService.chunkDocumentsForUpload(
        docs,
        maxBatchCount: 20,
      );
      expect(batches, hasLength(2));
      expect(batches[0], hasLength(20));
      expect(batches[1], hasLength(5));

      final byteBatches = LocalKnowledgeSyncService.chunkDocumentsForUpload(
        docs.take(4).toList(),
        maxBatchCount: 20,
        maxBatchBytes: 300,
      );
      expect(byteBatches.length, greaterThan(1));
    });

    test('LocalKnowledgeNotifier runs create -> manifest -> upload -> share -> delete',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = InMemoryTokenStorage();
      await storage.write(
        'test',
        const TokenPair(accessToken: 'at', refreshToken: 'rt'),
      );

      final tmp = await Directory.systemTemp.createTemp('mate_lk_sync_');
      addTearDown(() async => tmp.delete(recursive: true));
      await File(p.join(tmp.path, 'a.md')).writeAsString('Alpha content');

      var manifestCalled = false;
      var uploadedCount = 0;
      var currentSharing = 'no';
      var deleted = false;

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/client/knowledge/sources' &&
            request.method == 'POST') {
          return http.Response(
            jsonEncode({
              'id': 3,
              'project_id': 1,
              'name': 'Notes',
              'sharing': 'no',
              'documents': 0,
            }),
            200,
          );
        }
        if (request.url.path == '/api/client/knowledge/sources/3/manifest') {
          manifestCalled = true;
          return http.Response(
            jsonEncode({'send': ['a.md'], 'deleted': 0, 'kept': 0}),
            200,
          );
        }
        if (request.url.path == '/api/client/knowledge/sources/3/documents') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          uploadedCount += (body['documents'] as List).length;
          return http.Response(
            jsonEncode({'written': 1, 'unchanged': 0}),
            200,
          );
        }
        if (request.url.path == '/api/client/knowledge/sources/3/sharing') {
          currentSharing = 'requested';
          return http.Response(
            jsonEncode({
              'id': 3,
              'project_id': 1,
              'name': 'Notes',
              'sharing': 'requested',
              'documents': 1,
            }),
            200,
          );
        }
        if (request.url.path == '/api/client/knowledge/sources/3' &&
            request.method == 'DELETE') {
          deleted = true;
          return http.Response('', 204);
        }
        if (request.url.path == '/api/client/knowledge/sources' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'sources': deleted
                  ? <dynamic>[]
                  : [
                      {
                        'id': 3,
                        'project_id': 1,
                        'name': 'Notes',
                        'sharing': currentSharing,
                        'documents': uploadedCount,
                      },
                    ],
              'limits': {
                'sources_per_project': 5,
                'documents': 2000,
                'document_chars': 1000000,
                'source_chars': 50000000,
                'batch': 20,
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

      final scan = await LocalKnowledgeSyncService.scanFolder(tmp.path);
      final notifier = container.read(localKnowledgeProvider.notifier);
      final created = await notifier.createAndSyncFolder(
        agent: 'bot',
        name: 'Notes',
        scan: scan,
      );
      expect(created?.id, 3);
      expect(manifestCalled, isTrue);
      expect(uploadedCount, 1);

      await notifier.setSharing(3, share: true);
      expect(
        container.read(localKnowledgeProvider).sources.single.sharing,
        'requested',
      );

      await notifier.deleteSource(3);
      expect(deleted, isTrue);
      expect(container.read(localKnowledgeProvider).sources, isEmpty);
    });
  });
}
