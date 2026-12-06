import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mate_desktop/core/models/chat_models.dart';
import 'package:mate_desktop/features/local_tools/allowed_folders_service.dart';
import 'package:mate_desktop/features/local_tools/code_executor_service.dart';
import 'package:mate_desktop/features/local_tools/local_tools_models.dart';
import 'package:mate_desktop/features/local_tools/local_tools_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tempAllowed;
  late Directory tempOutside;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempAllowed = await Directory.systemTemp.createTemp('mate_allowed_');
    tempOutside = await Directory.systemTemp.createTemp('mate_outside_');
  });

  tearDown(() async {
    if (tempAllowed.existsSync()) await tempAllowed.delete(recursive: true);
    if (tempOutside.existsSync()) await tempOutside.delete(recursive: true);
  });

  Future<ProviderContainer> createConfiguredContainer({
    ToolApprovalMode mode = ToolApprovalMode.turbo,
  }) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(localToolsProvider.notifier);
    // Allow microtask _loadSaved() to settle.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await notifier.setActiveAgent(serverId: 'srv1', agentName: 'agent1');
    notifier.setEnabled(true);
    notifier.setCodeExecutorEnabled(true);
    await notifier.addAllowedFolder(tempAllowed.path);
    notifier.setApprovalMode(mode);
    return container;
  }

  test('Turbo mode still requires explicit approval for local_run_code',
      () async {
    final container = await createConfiguredContainer(
      mode: ToolApprovalMode.turbo,
    );
    final notifier = container.read(localToolsProvider.notifier);

    final future = notifier.executeWithApproval(
      sessionId: 'sess-1',
      call: const FunctionCallPart(
        id: 'call-1',
        name: CodeExecutorService.runCodeToolName,
        args: {'language': 'python', 'code': 'print("hi")'},
      ),
    );

    await Future<void>.delayed(const Duration(milliseconds: 10));
    final prompt = container.read(localToolsProvider).pendingPrompt;
    expect(prompt, isNotNull);
    expect(prompt!.toolName, CodeExecutorService.runCodeToolName);

    notifier.resolvePrompt(LocalToolApprovalDecision.reject);
    final result = await future;
    expect(result['error'], contains('rejected'));
  });

  test('local_run_code cannot be session-approved even if alwaysForSession sent',
      () async {
    final container = await createConfiguredContainer(
      mode: ToolApprovalMode.ask,
    );
    final notifier = container.read(localToolsProvider.notifier);

    // First call: resolve with alwaysForSession, but mock-safe rejected second
    // call proves it still prompts again on the second invocation.
    final first = notifier.executeWithApproval(
      sessionId: 'sess-2',
      call: const FunctionCallPart(
        id: 'call-a',
        name: CodeExecutorService.runCodeToolName,
        args: {'language': 'unsupported_lang', 'code': 'x'},
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(container.read(localToolsProvider).pendingPrompt, isNotNull);
    notifier.resolvePrompt(LocalToolApprovalDecision.alwaysForSession);
    await first;

    // Session approved set must NOT contain local_run_code.
    final approved =
        container.read(localToolsProvider).sessionApprovedTools['sess-2'] ??
            const <String>{};
    expect(approved.contains(CodeExecutorService.runCodeToolName), isFalse);

    // Second call must prompt again.
    final second = notifier.executeWithApproval(
      sessionId: 'sess-2',
      call: const FunctionCallPart(
        id: 'call-b',
        name: CodeExecutorService.runCodeToolName,
        args: {'language': 'unsupported_lang', 'code': 'x'},
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(container.read(localToolsProvider).pendingPrompt, isNotNull);
    notifier.resolvePrompt(LocalToolApprovalDecision.reject);
    final res = await second;
    expect(res['error'], contains('rejected'));
  });

  test('Turbo mode auto-approves built-in get_local_time without prompting',
      () async {
    final container = await createConfiguredContainer(
      mode: ToolApprovalMode.turbo,
    );
    final notifier = container.read(localToolsProvider.notifier);

    final result = await notifier.executeWithApproval(
      sessionId: 'sess-3',
      call: const FunctionCallPart(
        id: 'call-time',
        name: 'get_local_time',
        args: {},
      ),
    );

    expect(container.read(localToolsProvider).pendingPrompt, isNull);
    expect(result['iso'], isA<String>());
  });

  test('Unattended automations expose only read-only declarations and block writes/code',
      () async {
    final container = await createConfiguredContainer(
      mode: ToolApprovalMode.turbo,
    );
    final state = container.read(localToolsProvider);
    final readOnlyNames =
        state.readOnlyDeclarations.map((d) => d.name).toSet();

    expect(readOnlyNames, contains('get_local_time'));
    expect(readOnlyNames, contains(AllowedFoldersService.listDirToolName));
    expect(readOnlyNames, contains(AllowedFoldersService.readFileToolName));
    expect(
      readOnlyNames,
      isNot(contains(AllowedFoldersService.writeFileToolName)),
    );
    expect(
      readOnlyNames,
      isNot(contains(CodeExecutorService.runCodeToolName)),
    );

    final notifier = container.read(localToolsProvider.notifier);

    final codeRes = await notifier.executeWithApproval(
      sessionId: 'auto-1',
      unattended: true,
      call: const FunctionCallPart(
        id: 'call-auto-code',
        name: CodeExecutorService.runCodeToolName,
        args: {'language': 'python', 'code': 'print(1)'},
      ),
    );
    expect(codeRes['error'], contains('read-only'));
    expect(container.read(localToolsProvider).pendingPrompt, isNull);

    final writeRes = await notifier.executeWithApproval(
      sessionId: 'auto-1',
      unattended: true,
      call: FunctionCallPart(
        id: 'call-auto-write',
        name: AllowedFoldersService.writeFileToolName,
        args: {'path': '${tempAllowed.path}/out.txt', 'content': 'hello'},
      ),
    );
    expect(writeRes['error'], contains('read-only'));
    expect(File('${tempAllowed.path}/out.txt').existsSync(), isFalse);

    final timeRes = await notifier.executeWithApproval(
      sessionId: 'auto-1',
      unattended: true,
      call: const FunctionCallPart(
        id: 'call-auto-time',
        name: 'get_local_time',
        args: {},
      ),
    );
    expect(timeRes['iso'], isA<String>());
  });

  test('local_write_file outside allowed folders is strictly rejected',
      () async {
    final outsidePath = '${tempOutside.path}/escape.txt';
    final res = await AllowedFoldersService.executeFolderTool(
      toolName: AllowedFoldersService.writeFileToolName,
      args: {'path': outsidePath, 'content': 'nope'},
      allowedRoots: [tempAllowed.path],
    );

    expect(res['error'], isNotNull);
    expect(File(outsidePath).existsSync(), isFalse);
  });
}
