import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mate_desktop/features/local_tools/code_executor_service.dart';
import 'package:mate_desktop/features/terminal/terminal_provider.dart';

void main() {
  group('TerminalNotifier', () {
    test('detectAvailableShells returns at least one shell option', () {
      final shells = TerminalNotifier.detectAvailableShells();
      expect(shells, isNotEmpty);
      if (Platform.isWindows) {
        expect(shells.map((s) => s.id), containsAll(['powershell', 'cmd']));
      } else {
        expect(shells.first.executable, isNotEmpty);
      }
    });

    test('recordAgentExecution writes output to terminal buffer and increments count', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(terminalProvider.notifier);
      notifier.recordAgentExecution(
        language: 'bash',
        code: 'echo hello_terminal',
        workingDirectory: '/tmp',
        result: const CodeExecutionResult(
          exitCode: 0,
          stdout: 'hello_terminal\n',
          stderr: '',
          durationMs: 42,
        ),
      );

      final state = container.read(terminalProvider);
      expect(state.agentExecutionCount, 1);

      final extracted = notifier.extractTextForChat();
      expect(extracted, contains('[MATE Agent · bash]'));
      expect(extracted, contains('echo hello_terminal'));
      expect(extracted, contains('hello_terminal'));
      expect(extracted, contains('[exit 0 · 42ms]'));
    });

    test('clear resets visible terminal text', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(terminalProvider.notifier);
      notifier.recordAgentExecution(
        language: 'python',
        code: 'print(123)',
        result: const CodeExecutionResult(
          exitCode: 0,
          stdout: '123\n',
          stderr: '',
          durationMs: 10,
        ),
      );
      expect(notifier.extractTextForChat(), isNotEmpty);

      notifier.clear();
      expect(notifier.extractTextForChat(), isEmpty);
    });

    test('multi-tab management adds, switches, and closes tabs up to maxTabs', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(terminalProvider.notifier);
      expect(container.read(terminalProvider).tabs.length, 1);
      final firstId = container.read(terminalProvider).activeTabId;

      final secondId = notifier.addTab(autoStart: false);
      expect(container.read(terminalProvider).tabs.length, 2);
      expect(container.read(terminalProvider).activeTabId, secondId);

      notifier.selectTab(firstId);
      expect(container.read(terminalProvider).activeTabId, firstId);

      notifier.closeTab(secondId);
      expect(container.read(terminalProvider).tabs.length, 1);
      expect(container.read(terminalProvider).activeTabId, firstId);
    });

    test('unreadAgentCount increments when closed and resets when panel opens', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(terminalProvider.notifier);
      expect(container.read(terminalProvider).unreadAgentCount, 0);

      notifier.recordAgentExecution(
        language: 'bash',
        code: 'ls',
        result: const CodeExecutionResult(
          exitCode: 0,
          stdout: 'README.md\n',
          stderr: '',
          durationMs: 5,
        ),
      );
      expect(container.read(terminalProvider).unreadAgentCount, 1);

      notifier.setPanelOpen(true);
      expect(container.read(terminalProvider).unreadAgentCount, 0);

      notifier.recordAgentExecution(
        language: 'bash',
        code: 'pwd',
        result: const CodeExecutionResult(
          exitCode: 0,
          stdout: '/tmp\n',
          stderr: '',
          durationMs: 4,
        ),
      );
      expect(container.read(terminalProvider).unreadAgentCount, 0);
    });
  });

  group('CodeExecutorService cmd support', () {
    test('tool descriptor includes cmd in language enum', () {
      final descriptor = CodeExecutorService.buildToolDescriptor();
      final props = descriptor.declaration.parameters['properties']
          as Map<String, dynamic>;
      final langProp = props['language'] as Map<String, dynamic>;
      final allowed = (langProp['enum'] as List).cast<String>();
      expect(allowed, containsAll(['python', 'node', 'dart', 'bash', 'powershell', 'cmd']));
    });

    test('isRunnableFile accepts .bat and .cmd files', () {
      expect(CodeExecutorService.isRunnableFile('/tmp/build.bat'), isTrue);
      expect(CodeExecutorService.isRunnableFile('/tmp/deploy.cmd'), isTrue);
      expect(CodeExecutorService.isRunnableFile('/tmp/readme.txt'), isFalse);
    });

    test('executeSnippet with cmd returns Windows-only error on non-Windows', () async {
      if (Platform.isWindows) return;
      final res = await CodeExecutorService.executeSnippet(
        language: 'cmd',
        code: 'echo hi',
      );
      expect(res.exitCode, -1);
      expect(res.stderr, contains('only available on Windows'));
    });
  });
}
