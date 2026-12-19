import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mate_desktop/core/api/mate_api_client.dart';
import 'package:mate_desktop/core/auth/token_storage.dart';
import 'package:mate_desktop/core/theme/mate_theme.dart';
import 'package:mate_desktop/features/chat/changes_panel.dart';
import 'package:mate_desktop/features/chat/file_diff_utils.dart';
import 'package:mate_desktop/features/local_tools/allowed_folders_service.dart';
import 'package:mate_desktop/features/local_tools/code_executor_service.dart';
import 'package:mate_desktop/features/local_tools/local_tools_provider.dart';
import 'package:mate_desktop/features/local_tools/project_rules_service.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmpDir;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('mate_coding_tools_');
    FileDiffStore.instance.clearAll();
  });

  tearDown(() {
    FileDiffStore.instance.clearAll();
    if (tmpDir.existsSync()) {
      tmpDir.deleteSync(recursive: true);
    }
  });

  test('local_read_file supports start_line and end_line slices', () async {
    final file = File(p.join(tmpDir.path, 'sample.dart'))
      ..writeAsStringSync('line1\nline2\nline3\nline4\nline5');

    final res = await AllowedFoldersService.executeFolderTool(
      toolName: AllowedFoldersService.readFileToolName,
      args: {'path': file.path, 'start_line': 2, 'end_line': 4},
      allowedRoots: [tmpDir.path],
    );

    expect(res['error'], isNull);
    expect(res['start_line'], 2);
    expect(res['end_line'], 4);
    expect(res['total_lines'], 5);
    expect(res['content'], '2: line2\n3: line3\n4: line4\n');
  });

  test('local_edit_file edits uniquely, rejects ambiguous target, and records FileDiffStore baseline',
      () async {
    final file = File(p.join(tmpDir.path, 'app.dart'))
      ..writeAsStringSync('const a = 1;\nconst b = 1;\nconst c = 2;\n');

    // Ambiguous target fails without replace_all.
    final ambig = await AllowedFoldersService.executeFolderTool(
      toolName: AllowedFoldersService.editFileToolName,
      args: {'path': file.path, 'target': '= 1;', 'replacement': '= 9;'},
      allowedRoots: [tmpDir.path],
    );
    expect(ambig['error'], contains('matched 2 times'));

    // Unique edit succeeds and saves baseline.
    final ok = await AllowedFoldersService.executeFolderTool(
      toolName: AllowedFoldersService.editFileToolName,
      args: {
        'path': file.path,
        'target': 'const b = 1;',
        'replacement': 'const b = 42;',
      },
      allowedRoots: [tmpDir.path],
    );
    expect(ok['error'], isNull);
    expect(ok['status'], 'edited');
    expect(ok['replacements'], 1);
    expect(ok['added_lines'], 1);
    expect(ok['removed_lines'], 1);
    expect(file.readAsStringSync(), 'const a = 1;\nconst b = 42;\nconst c = 2;\n');
    expect(
      FileDiffStore.instance.getBaseline(file.resolveSymbolicLinksSync())?.originalContent,
      'const a = 1;\nconst b = 1;\nconst c = 2;\n',
    );
  });

  test('local_grep searches recursively, filters by extension, and skips .git/build',
      () async {
    Directory(p.join(tmpDir.path, 'lib')).createSync();
    Directory(p.join(tmpDir.path, '.git')).createSync();
    Directory(p.join(tmpDir.path, 'build')).createSync();

    File(p.join(tmpDir.path, 'lib', 'main.dart'))
        .writeAsStringSync('void runAgent() {}\n// TODO: polish\n');
    File(p.join(tmpDir.path, 'lib', 'notes.md'))
        .writeAsStringSync('# TODO: docs\n');
    File(p.join(tmpDir.path, '.git', 'config'))
        .writeAsStringSync('TODO ignored\n');
    File(p.join(tmpDir.path, 'build', 'out.dart'))
        .writeAsStringSync('TODO ignored\n');

    final dartOnly = await AllowedFoldersService.executeFolderTool(
      toolName: AllowedFoldersService.grepToolName,
      args: {'query': 'TODO', 'file_extension': 'dart'},
      allowedRoots: [tmpDir.path],
    );
    expect(dartOnly['error'], isNull);
    expect(dartOnly['match_count'], 1);
    final matches = dartOnly['matches'] as List<dynamic>;
    expect((matches.single as Map)['line'], 2);
    expect((matches.single as Map)['path'], endsWith('main.dart'));
  });

  test('local_find_files matches globs and skips ignored directories', () async {
    Directory(p.join(tmpDir.path, 'lib', 'core')).createSync(recursive: true);
    Directory(p.join(tmpDir.path, 'node_modules', 'pkg')).createSync(recursive: true);
    File(p.join(tmpDir.path, 'lib', 'core', 'client.dart')).writeAsStringSync('');
    File(p.join(tmpDir.path, 'lib', 'readme.md')).writeAsStringSync('');
    File(p.join(tmpDir.path, 'node_modules', 'pkg', 'x.dart')).writeAsStringSync('');

    final res = await AllowedFoldersService.executeFolderTool(
      toolName: AllowedFoldersService.findFilesToolName,
      args: {'pattern': '*.dart'},
      allowedRoots: [tmpDir.path],
    );
    expect(res['error'], isNull);
    expect(res['count'], 1);
    expect((res['files'] as List).single.toString(), endsWith('client.dart'));
  });

  test('local_run_command executes shell command in working_dir and respects read-only classification',
      () async {
    final res = await CodeExecutorService.executeCommand(
      command: 'echo hello_mate_workroom',
      workingDirectory: tmpDir.path,
      timeoutSeconds: 10,
    );
    expect(res.exitCode, 0);
    expect(res.stdout.trim(), 'hello_mate_workroom');

    expect(LocalToolsNotifier.isReadOnlyLocalTool(AllowedFoldersService.grepToolName), isTrue);
    expect(LocalToolsNotifier.isReadOnlyLocalTool(AllowedFoldersService.findFilesToolName), isTrue);
    expect(LocalToolsNotifier.isReadOnlyLocalTool(AllowedFoldersService.editFileToolName), isFalse);
    expect(LocalToolsNotifier.isReadOnlyLocalTool(CodeExecutorService.runCommandToolName), isFalse);
  });

  test('ProjectRulesService discovers AGENTS.md and indexes project files skipping .git',
      () {
    Directory(p.join(tmpDir.path, '.git')).createSync();
    Directory(p.join(tmpDir.path, 'lib')).createSync();
    File(p.join(tmpDir.path, 'AGENTS.md'))
        .writeAsStringSync('# Project Rules\nAlways run flutter test.\n');
    File(p.join(tmpDir.path, 'lib', 'app.dart')).writeAsStringSync('void main() {}');
    File(p.join(tmpDir.path, '.git', 'HEAD')).writeAsStringSync('ref: refs/heads/main');

    final rules = ProjectRulesService.discoverSync([tmpDir.path]);
    expect(rules, isNotNull);
    expect(rules!.fileName, 'AGENTS.md');
    expect(rules.estimatedTokens, greaterThan(0));

    final indexed = ProjectRulesService.indexFilesSync([tmpDir.path]);
    expect(indexed.any((e) => e.endsWith('app.dart')), isTrue);
    expect(indexed.any((e) => e.contains('.git')), isFalse);
  });

  testWidgets('ChangesPanel lists session edits with +N/-M and opens diff on tap',
      (tester) async {
    final file = File(p.join(tmpDir.path, 'script.sh'))
      ..writeAsStringSync('echo "v2"\necho "extra"\n');
    FileDiffStore.instance.recordBeforeWrite(
      filePath: file.path,
      existedBefore: true,
      originalContent: 'echo "v1"\n',
    );

    String? openedPath;
    await tester.pumpWidget(
      MaterialApp(
        theme: MateTheme.dark(),
        home: Scaffold(
          body: ChangesPanel(
            allowedFolders: const [],
            onOpenFileDiff: (path, {bool showDiff = true}) {
              openedPath = path;
            },
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Changes (1)'), findsOneWidget);
    expect(find.text('script.sh'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    expect(find.text('-1'), findsOneWidget);
    expect(find.text('Keep all'), findsOneWidget);
    expect(find.text('Discard all'), findsOneWidget);

    await tester.tap(find.text('script.sh'));
    await tester.pump();
    expect(openedPath, file.path);
  });

  test('MateApiClient lists, generates, and creates workspace skills', () async {
    final storage = InMemoryTokenStorage();
    await storage.write(
      'srv',
      const TokenPair(accessToken: 'at', refreshToken: 'rt'),
    );
    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/dashboard/api/skills') {
        return http.Response(
          jsonEncode({
            'skills': [
              {
                'id': 7,
                'name': 'spring-testing',
                'description': 'Write focused unit tests',
                'version': 2,
                'agents': ['coder'],
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'GET' && req.url.path == '/dashboard/api/skills/catalog') {
        return http.Response(
          jsonEncode({
            'skills': [
              {
                'name': 'code-review',
                'description': 'Structured code review checklist',
                'skill_md': '---\nname: code-review\n---\n',
                'files': <String, String>{},
                'in_workspace': false,
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'POST' && req.url.path == '/dashboard/api/skills/generate') {
        return http.Response(
          jsonEncode({
            'model': 'gemini-2.5-flash',
            'check': {
              'skill_md': '---\nname: generated-skill\n---\nBody',
              'files': <String, String>{},
              'errors': <String>[],
              'notes': ['Written by gemini-2.5-flash'],
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final client = MateApiClient(
      serverId: 'srv',
      baseUri: Uri.parse('http://localhost:8000'),
      tokenStorage: storage,
      httpClient: mockHttp,
    );

    final skills = await client.listSkills();
    expect(skills.single.name, 'spring-testing');
    expect(skills.single.version, 2);
    expect(skills.single.agentsUsing, ['coder']);

    final catalog = await client.getSkillCatalog();
    expect(catalog.single.name, 'code-review');
    expect(catalog.single.inWorkspace, isFalse);

    final draft = await client.generateSkill('Write unit tests');
    expect(draft.model, 'gemini-2.5-flash');
    expect(draft.skillMd, contains('generated-skill'));
  });

  test('MateApiClient.setAgentSkills updates tool_config.skills via form PUT preserving secrets',
      () async {
    final storage = InMemoryTokenStorage();
    await storage.write(
      'srv',
      const TokenPair(accessToken: 'at', refreshToken: 'rt'),
    );
    Map<String, String>? capturedFields;
    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/dashboard/api/agents') {
        return http.Response(
          jsonEncode({
            'configs': [
              {
                'id': 42,
                'name': 'mate_desktop_showcase',
                'type': 'llm',
                'project_id': 1,
                'model_name': 'gemini/gemini-2.5-flash',
                'model_api_key': '__STORED_SECRET__',
                'description': 'Flagship assistant',
                'instruction': 'Be helpful',
                'parent_agents': <String>[],
                'tool_config': {'client_tools': true, 'skills': ['old-skill']},
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'PUT' && req.url.path == '/dashboard/api/agents/42') {
        capturedFields = Uri.splitQueryString(req.body);
        return http.Response(jsonEncode({'status': 'ok'}), 200);
      }
      return http.Response('{}', 404);
    });

    final client = MateApiClient(
      serverId: 'srv',
      baseUri: Uri.parse('http://localhost:8000'),
      tokenStorage: storage,
      httpClient: mockHttp,
    );

    final agents = await client.listAgentConfigs();
    expect(agents.single.skills, ['old-skill']);

    await client.setAgentSkills(agents.single, ['old-skill', 'new-skill']);
    expect(capturedFields, isNotNull);
    expect(capturedFields!['model_api_key'], '__STORED_SECRET__');
    final sentToolCfg =
        jsonDecode(capturedFields!['tool_config']!) as Map<String, dynamic>;
    expect(sentToolCfg['client_tools'], isTrue);
    expect(sentToolCfg['skills'], ['old-skill', 'new-skill']);
  });
}
