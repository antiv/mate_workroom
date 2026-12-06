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
  static const int maxTimeoutSeconds = 30;
  static const int _maxOutputChars = 32000;

  static LocalToolDescriptor buildToolDescriptor() {
    return LocalToolDescriptor(
      sourceLabel: 'Local Code Executor',
      declaration: makeClientToolDeclaration(
        name: runCodeToolName,
        description:
            'Executes a Python, Node.js, Dart, or Bash code snippet locally inside an allowed folder with a timeout (max 30s) and returns stdout, stderr, and exit_code.',
        parameters: {
          'type': 'object',
          'properties': {
            'language': {
              'type': 'string',
              'enum': ['python', 'node', 'dart', 'bash'],
              'description': 'Runtime language: python, node, dart, or bash.',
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
    return const {'.py', '.js', '.mjs', '.dart', '.sh', '.bash'}.contains(ext);
  }

  static Future<CodeExecutionResult> executeSnippet({
    required String language,
    required String code,
    String? workingDirectory,
    int timeoutSeconds = 15,
  }) async {
    final lang = language.trim().toLowerCase();
    final (cmdName, ext) = switch (lang) {
      'python' || 'python3' || 'py' => ('python3', '.py'),
      'node' || 'js' || 'javascript' => ('node', '.mjs'),
      'dart' => ('dart', '.dart'),
      'bash' || 'sh' || 'shell' => ('bash', '.sh'),
      _ => ('', ''),
    };
    if (cmdName.isEmpty) {
      return CodeExecutionResult(
        exitCode: -1,
        stdout: '',
        stderr: 'Unsupported language "$language". Supported: python, node, dart, bash.',
        durationMs: 0,
      );
    }

    final tmpDir = await Directory.systemTemp.createTemp('mate_exec_');
    final scriptFile = File(p.join(tmpDir.path, 'snippet$ext'));
    await scriptFile.writeAsString(code);
    try {
      return await _runProcess(
        commandName: cmdName,
        args: lang == 'dart' ? ['run', scriptFile.path] : [scriptFile.path],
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
      '.py' => ('python3', [filePath]),
      '.js' || '.mjs' => ('node', [filePath]),
      '.dart' => ('dart', ['run', filePath]),
      '.sh' || '.bash' => ('bash', [filePath]),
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
  }) async {
    final clampedTimeout = timeoutSeconds.clamp(1, maxTimeoutSeconds);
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
