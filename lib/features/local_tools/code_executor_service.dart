import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'local_tools_limits.dart';
import 'local_tools_models.dart';
import 'mcp_manager.dart';

class CodeExecutionResult {
  const CodeExecutionResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.durationMs,
    this.timedOut = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final int durationMs;
  final bool timedOut;

  Map<String, dynamic> toJson() => {
        'exit_code': exitCode,
        'stdout': stdout,
        'stderr': stderr,
        'duration_ms': durationMs,
        if (timedOut) 'timed_out': true,
      };
}

/// Opt-in local code executor for Python, Node.js, Dart, and Shell scripts.
/// Disabled by default; always runs with a strict timeout and captures stdout/stderr.
class CodeExecutorService {
  static const String runCodeToolName = 'local_run_code';
  static const String runCommandToolName = 'local_run_command';
  static const int maxTimeoutSeconds = 30;
  static const int maxCommandTimeoutSeconds = 120;
  static const int _maxOutputChars = 32000;

  static LocalToolDescriptor buildRunCommandToolDescriptor() {
    return LocalToolDescriptor(
      sourceLabel: 'Local Shell',
      declaration: makeClientToolDeclaration(
        name: runCommandToolName,
        description:
            'Runs a shell command (e.g. git status, flutter test, npm run build, pytest, mvn test) inside an allowed folder with a timeout (max 120s) and returns stdout, stderr, and exit_code. Output is mirrored to the built-in Terminal panel.',
        parameters: const {
          'type': 'object',
          'properties': {
            'command': {
              'type': 'string',
              'description': 'Shell command to execute.',
            },
            'working_dir': {
              'type': 'string',
              'description':
                  'Optional working directory inside an allowed folder. Defaults to the first allowed folder.',
            },
            'timeout_seconds': {
              'type': 'integer',
              'description': 'Optional timeout in seconds (1-120, default 30).',
            },
          },
          'required': ['command'],
        },
      ),
    );
  }

  static LocalToolDescriptor buildToolDescriptor() {
    return LocalToolDescriptor(
      sourceLabel: 'Local Code Executor',
      declaration: makeClientToolDeclaration(
        name: runCodeToolName,
        description:
            'Executes a Python, Node.js, Dart, Bash, PowerShell, or Windows CMD snippet locally inside an allowed folder with a timeout (max 30s) and returns stdout, stderr, and exit_code. Output is also mirrored to the built-in Terminal panel.',
        parameters: {
          'type': 'object',
          'properties': {
            'language': {
              'type': 'string',
              'enum': ['python', 'node', 'dart', 'bash', 'powershell', 'cmd'],
              'description':
                  'Runtime language: python, node, dart, bash, powershell, or cmd (Windows Command Prompt).',
            },
            'code': {
              'type': 'string',
              'description': 'Source code to execute.',
            },
            'working_dir': {
              'type': 'string',
              'description':
                  'Optional working directory inside an allowed folder. Defaults to the first allowed folder.',
            },
            'timeout_seconds': {
              'type': 'integer',
              'description': 'Optional timeout in seconds (1-30, default 15).',
            },
          },
          'required': ['language', 'code'],
        },
      ),
    );
  }

  static bool isRunnableFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return const {
      '.py',
      '.js',
      '.mjs',
      '.dart',
      '.sh',
      '.bash',
      '.ps1',
      '.bat',
      '.cmd',
    }.contains(ext);
  }

  static String get _pythonCommand => Platform.isWindows ? 'python' : 'python3';
  static String get _powershellCommand =>
      Platform.isWindows ? 'powershell.exe' : 'pwsh';

  static Future<CodeExecutionResult> executeSnippet({
    required String language,
    required String code,
    String? workingDirectory,
    int timeoutSeconds = 15,
  }) async {
    final lang = language.trim().toLowerCase();
    if (lang == 'cmd' || lang == 'bat' || lang == 'batch') {
      if (!Platform.isWindows) {
        return const CodeExecutionResult(
          exitCode: -1,
          stdout: '',
          stderr:
              'Windows CMD ("cmd") is only available on Windows. Use "bash" or "powershell" on this OS.',
          durationMs: 0,
        );
      }
    }
    final (cmdName, ext) = switch (lang) {
      'python' || 'python3' || 'py' => (_pythonCommand, '.py'),
      'node' || 'js' || 'javascript' => ('node', '.mjs'),
      'dart' => ('dart', '.dart'),
      'bash' || 'sh' || 'shell' => ('bash', '.sh'),
      'powershell' || 'ps1' || 'pwsh' => (_powershellCommand, '.ps1'),
      'cmd' || 'bat' || 'batch' => ('cmd.exe', '.bat'),
      _ => ('', ''),
    };
    if (cmdName.isEmpty) {
      return CodeExecutionResult(
        exitCode: -1,
        stdout: '',
        stderr:
            'Unsupported language "$language". Supported: python, node, dart, bash, powershell, cmd.',
        durationMs: 0,
      );
    }

    final tmpDir = await Directory.systemTemp.createTemp('mate_exec_');
    final scriptFile = File(p.join(tmpDir.path, 'snippet$ext'));
    await scriptFile.writeAsString(code);
    try {
      final args = switch (ext) {
        '.dart' => ['run', scriptFile.path],
        '.ps1' => Platform.isWindows
            ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptFile.path]
            : ['-NoProfile', '-File', scriptFile.path],
        '.bat' => ['/d', '/c', scriptFile.path],
        _ => [scriptFile.path],
      };
      return await _runProcess(
        commandName: cmdName,
        args: args,
        workingDirectory: workingDirectory,
        timeoutSeconds: timeoutSeconds,
      );
    } finally {
      try {
        await tmpDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  static Future<CodeExecutionResult> executeFile(
    String filePath, {
    int timeoutSeconds = 20,
  }) async {
    final ext = p.extension(filePath).toLowerCase();
    final (cmdName, args) = switch (ext) {
      '.py' => (_pythonCommand, [filePath]),
      '.js' || '.mjs' => ('node', [filePath]),
      '.dart' => ('dart', ['run', filePath]),
      '.sh' || '.bash' => ('bash', [filePath]),
      '.ps1' => (
          _powershellCommand,
          Platform.isWindows
              ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', filePath]
              : ['-NoProfile', '-File', filePath],
        ),
      '.bat' || '.cmd' => Platform.isWindows
          ? ('cmd.exe', ['/d', '/c', filePath])
          : ('', const <String>[]),
      _ => ('', const <String>[]),
    };
    if (cmdName.isEmpty) {
      return CodeExecutionResult(
        exitCode: -1,
        stdout: '',
        stderr: 'File type "$ext" is not runnable.',
        durationMs: 0,
      );
    }
    return _runProcess(
      commandName: cmdName,
      args: args,
      workingDirectory: p.dirname(filePath),
      timeoutSeconds: timeoutSeconds,
    );
  }

  static Future<CodeExecutionResult> _runProcess({
    required String commandName,
    required List<String> args,
    String? workingDirectory,
    required int timeoutSeconds,
    int maxTimeout = maxTimeoutSeconds,
  }) async {
    final clampedTimeout = timeoutSeconds.clamp(1, maxTimeout);
    final env = McpManager.buildProcessEnvironment();
    final resolvedCmd = McpManager.resolveCommand(commandName, env);
    final sw = Stopwatch()..start();

    try {
      final process = await Process.start(
        resolvedCmd,
        args,
        workingDirectory: workingDirectory,
        environment: env,
      );

      final stdoutBuf = StringBuffer();
      final stderrBuf = StringBuffer();
      final outSub = process.stdout
          .transform(utf8.decoder)
          .listen((chunk) => _appendCapped(stdoutBuf, chunk));
      final errSub = process.stderr
          .transform(utf8.decoder)
          .listen((chunk) => _appendCapped(stderrBuf, chunk));

      var timedOut = false;
      int exitCode;
      try {
        exitCode = await process.exitCode
            .timeout(Duration(seconds: clampedTimeout));
      } on TimeoutException {
        timedOut = true;
        process.kill(ProcessSignal.sigkill);
        exitCode = -1;
      }

      if (timedOut) {
        await Future.wait([outSub.cancel(), errSub.cancel()]);
      } else {
        await Future.wait([
          outSub.asFuture<void>().timeout(
                const Duration(seconds: 2),
                onTimeout: () => outSub.cancel(),
              ),
          errSub.asFuture<void>().timeout(
                const Duration(seconds: 2),
                onTimeout: () => errSub.cancel(),
              ),
        ]);
      }
      sw.stop();

      return CodeExecutionResult(
        exitCode: exitCode,
        stdout: stdoutBuf.toString(),
        stderr: timedOut
            ? '${stderrBuf.toString()}\n[Timed out after ${clampedTimeout}s]'
                .trim()
            : stderrBuf.toString(),
        durationMs: sw.elapsedMilliseconds,
        timedOut: timedOut,
      );
    } catch (e) {
      sw.stop();
      return CodeExecutionResult(
        exitCode: -1,
        stdout: '',
        stderr: 'Failed to launch "$commandName": $e',
        durationMs: sw.elapsedMilliseconds,
      );
    }
  }

  /// Runs a shell command in [workingDirectory] (for build, test, git, etc.).
  static Future<CodeExecutionResult> executeCommand({
    required String command,
    String? workingDirectory,
    int timeoutSeconds = 30,
  }) async {
    final trimmed = command.trim();
    if (trimmed.isEmpty) {
      return const CodeExecutionResult(
        exitCode: -1,
        stdout: '',
        stderr: 'Command cannot be empty.',
        durationMs: 0,
      );
    }
    if (Platform.isWindows) {
      return _runProcess(
        commandName: 'cmd.exe',
        args: ['/c', trimmed],
        workingDirectory: workingDirectory,
        timeoutSeconds: timeoutSeconds,
        maxTimeout: maxCommandTimeoutSeconds,
      );
    }
    final shell = Platform.isMacOS ? '/bin/zsh' : '/bin/bash';
    return _runProcess(
      commandName: shell,
      args: ['-lc', trimmed],
      workingDirectory: workingDirectory,
      timeoutSeconds: timeoutSeconds,
      maxTimeout: maxCommandTimeoutSeconds,
    );
  }

  static void _appendCapped(StringBuffer buf, String chunk) {
    if (buf.length >= _maxOutputChars) return;
    final remaining = _maxOutputChars - buf.length;
    if (chunk.length <= remaining) {
      buf.write(chunk);
    } else {
      buf.write(chunk.substring(0, remaining));
      buf.write('\n...[truncated]');
    }
  }
}
