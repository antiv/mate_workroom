import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_pty/flutter_pty.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm/xterm.dart';

import '../../platform/platform_capabilities.dart';
import '../local_tools/code_executor_service.dart';
import '../local_tools/mcp_manager.dart';

/// Represents a selectable shell executable for the embedded terminal.
class TerminalShellOption {
  const TerminalShellOption({
    required this.id,
    required this.label,
    required this.executable,
    this.arguments = const [],
  });

  final String id;
  final String label;
  final String executable;
  final List<String> arguments;
}

/// Immutable snapshot of a single terminal tab's UI state.
class TerminalTabInfo {
  const TerminalTabInfo({
    required this.id,
    required this.title,
    required this.selectedShellId,
    this.workingDirectory,
    this.isRunning = false,
    this.hasStarted = false,
    this.lastExitCode,
    this.error,
  });

  final String id;
  final String title;
  final String selectedShellId;
  final String? workingDirectory;
  final bool isRunning;
  final bool hasStarted;
  final int? lastExitCode;
  final String? error;

  TerminalTabInfo copyWith({
    String? title,
    String? selectedShellId,
    String? workingDirectory,
    bool? isRunning,
    bool? hasStarted,
    int? lastExitCode,
    bool clearLastExitCode = false,
    String? error,
    bool clearError = false,
  }) {
    return TerminalTabInfo(
      id: id,
      title: title ?? this.title,
      selectedShellId: selectedShellId ?? this.selectedShellId,
      workingDirectory: workingDirectory ?? this.workingDirectory,
      isRunning: isRunning ?? this.isRunning,
      hasStarted: hasStarted ?? this.hasStarted,
      lastExitCode:
          clearLastExitCode ? null : (lastExitCode ?? this.lastExitCode),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class _TerminalTabRuntime {
  _TerminalTabRuntime({required this.id})
      : terminal = Terminal(maxLines: 10000),
        controller = TerminalController();

  final String id;
  final Terminal terminal;
  final TerminalController controller;
  Pty? pty;
  StreamSubscription<Uint8List>? outputSub;
  int cols = 80;
  int rows = 24;

  void stopPty() {
    final activePty = pty;
    pty = null;
    outputSub?.cancel();
    outputSub = null;
    if (activePty != null) {
      try {
        activePty.kill();
      } catch (_) {}
    }
  }

  void dispose() {
    stopPty();
    controller.dispose();
  }
}

class TerminalState {
  const TerminalState({
    required this.tabs,
    required this.activeTabId,
    required this.availableShells,
    this.isPanelOpen = false,
    this.agentExecutionCount = 0,
    this.unreadAgentCount = 0,
  });

  final List<TerminalTabInfo> tabs;
  final String activeTabId;
  final List<TerminalShellOption> availableShells;
  final bool isPanelOpen;
  final int agentExecutionCount;
  final int unreadAgentCount;

  TerminalTabInfo get activeTab {
    for (final t in tabs) {
      if (t.id == activeTabId) return t;
    }
    return tabs.first;
  }

  String get selectedShellId => activeTab.selectedShellId;
  String? get workingDirectory => activeTab.workingDirectory;
  bool get isRunning => activeTab.isRunning;
  bool get hasStarted => activeTab.hasStarted;
  int? get lastExitCode => activeTab.lastExitCode;
  String? get error => activeTab.error;

  TerminalShellOption get selectedShell {
    final targetId = activeTab.selectedShellId;
    for (final s in availableShells) {
      if (s.id == targetId) return s;
    }
    return availableShells.first;
  }

  TerminalState copyWith({
    List<TerminalTabInfo>? tabs,
    String? activeTabId,
    List<TerminalShellOption>? availableShells,
    bool? isPanelOpen,
    int? agentExecutionCount,
    int? unreadAgentCount,
  }) {
    return TerminalState(
      tabs: tabs ?? this.tabs,
      activeTabId: activeTabId ?? this.activeTabId,
      availableShells: availableShells ?? this.availableShells,
      isPanelOpen: isPanelOpen ?? this.isPanelOpen,
      agentExecutionCount: agentExecutionCount ?? this.agentExecutionCount,
      unreadAgentCount: unreadAgentCount ?? this.unreadAgentCount,
    );
  }
}

class TerminalNotifier extends Notifier<TerminalState> {
  static const int maxTabs = 6;

  final Map<String, _TerminalTabRuntime> _runtimes = {};
  int _nextTabNumber = 1;

  static bool get isSupported => PlatformCapabilities.isDesktop;

  Terminal get terminal => _runtimeFor(state.activeTabId).terminal;
  TerminalController get controller => _runtimeFor(state.activeTabId).controller;

  Terminal terminalForTab(String tabId) => _runtimeFor(tabId).terminal;
  TerminalController controllerForTab(String tabId) =>
      _runtimeFor(tabId).controller;

  static List<TerminalShellOption> detectAvailableShells() {
    if (Platform.isWindows) {
      return const [
        TerminalShellOption(
          id: 'powershell',
          label: 'PowerShell',
          executable: 'powershell.exe',
          arguments: ['-NoLogo'],
        ),
        TerminalShellOption(
          id: 'cmd',
          label: 'CMD',
          executable: 'cmd.exe',
        ),
      ];
    }

    final options = <TerminalShellOption>[];
    final envShell = Platform.environment['SHELL']?.trim();

    if (Platform.isMacOS) {
      if (envShell != null && envShell.isNotEmpty) {
        final name = envShell.split('/').last;
        options.add(
          TerminalShellOption(
            id: 'default',
            label: name,
            executable: envShell,
            arguments: const ['-l'],
          ),
        );
      }
      if (!options.any((o) => o.executable.endsWith('/zsh'))) {
        options.add(
          const TerminalShellOption(
            id: 'zsh',
            label: 'zsh',
            executable: '/bin/zsh',
            arguments: ['-l'],
          ),
        );
      }
      if (!options.any((o) => o.executable.endsWith('/bash'))) {
        options.add(
          const TerminalShellOption(
            id: 'bash',
            label: 'bash',
            executable: '/bin/bash',
            arguments: ['-l'],
          ),
        );
      }
      return options;
    }

    // Linux / other POSIX
    if (envShell != null && envShell.isNotEmpty) {
      final name = envShell.split('/').last;
      options.add(
        TerminalShellOption(
          id: 'default',
          label: name,
          executable: envShell,
        ),
      );
    }
    if (!options.any((o) => o.executable.endsWith('/bash'))) {
      options.add(
        const TerminalShellOption(
          id: 'bash',
          label: 'bash',
          executable: '/bin/bash',
        ),
      );
    }
    if (!options.any((o) => o.executable.endsWith('/sh'))) {
      options.add(
        const TerminalShellOption(
          id: 'sh',
          label: 'sh',
          executable: '/bin/sh',
        ),
      );
    }
    return options;
  }

  static String? defaultWorkingDirectory({
    List<String> allowedFolders = const [],
  }) {
    for (final folder in allowedFolders) {
      if (folder.trim().isNotEmpty && Directory(folder).existsSync()) {
        return folder;
      }
    }
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home != null && home.isNotEmpty && Directory(home).existsSync()) {
      return home;
    }
    return Directory.current.path;
  }

  @override
  TerminalState build() {
    final shells = detectAvailableShells();
    final firstId = _allocateTabId();
    _createRuntime(firstId);

    ref.onDispose(() {
      for (final rt in _runtimes.values) {
        rt.dispose();
      }
      _runtimes.clear();
    });

    return TerminalState(
      tabs: [
        TerminalTabInfo(
          id: firstId,
          title: 'Terminal 1',
          selectedShellId: shells.first.id,
        ),
      ],
      activeTabId: firstId,
      availableShells: shells,
    );
  }

  String _allocateTabId() => 'term_${_nextTabNumber++}';

  _TerminalTabRuntime _createRuntime(String tabId) {
    final rt = _TerminalTabRuntime(id: tabId);
    rt.terminal.onOutput = (data) {
      final pty = rt.pty;
      if (pty == null) return;
      pty.write(Uint8List.fromList(utf8.encode(data)));
    };
    rt.terminal.onResize = (width, height, pixelWidth, pixelHeight) {
      rt.cols = width.clamp(20, 500);
      rt.rows = height.clamp(5, 200);
      rt.pty?.resize(rt.rows, rt.cols);
    };
    _runtimes[tabId] = rt;
    return rt;
  }

  _TerminalTabRuntime _runtimeFor(String tabId) {
    return _runtimes[tabId] ?? _runtimes.values.first;
  }

  void _updateTab(
    String tabId,
    TerminalTabInfo Function(TerminalTabInfo tab) updater,
  ) {
    final nextTabs = [
      for (final t in state.tabs)
        if (t.id == tabId) updater(t) else t,
    ];
    state = state.copyWith(tabs: nextTabs);
  }

  /// Tracks whether the TerminalPanel is currently visible so unread agent
  /// execution badges stay accurate.
  void setPanelOpen(bool open) {
    if (state.isPanelOpen == open && (!open || state.unreadAgentCount == 0)) {
      return;
    }
    state = state.copyWith(
      isPanelOpen: open,
      unreadAgentCount: open ? 0 : state.unreadAgentCount,
    );
  }

  /// Adds a new terminal tab and switches to it.
  String addTab({
    List<String> allowedFolders = const [],
    String? workingDirectory,
    bool autoStart = true,
  }) {
    if (state.tabs.length >= maxTabs) {
      return state.activeTabId;
    }
    final num = _nextTabNumber;
    final id = _allocateTabId();
    _createRuntime(id);
    final workDir = workingDirectory ??
        state.activeTab.workingDirectory ??
        defaultWorkingDirectory(allowedFolders: allowedFolders);
    final newTab = TerminalTabInfo(
      id: id,
      title: 'Terminal $num',
      selectedShellId: state.availableShells.first.id,
      workingDirectory: workDir,
    );
    state = state.copyWith(
      tabs: [...state.tabs, newTab],
      activeTabId: id,
    );
    if (autoStart && isSupported) {
      startSession(tabId: id, workingDirectory: workDir);
    }
    return id;
  }

  void selectTab(String tabId) {
    if (tabId == state.activeTabId) return;
    if (!state.tabs.any((t) => t.id == tabId)) return;
    state = state.copyWith(activeTabId: tabId);
  }

  void closeTab(String tabId) {
    if (state.tabs.length <= 1) {
      // Closing the last tab restarts it cleanly.
      restart(tabId: tabId);
      return;
    }
    final idx = state.tabs.indexWhere((t) => t.id == tabId);
    if (idx < 0) return;

    _runtimes.remove(tabId)?.dispose();
    final remaining = state.tabs.where((t) => t.id != tabId).toList();
    final nextActive = state.activeTabId == tabId
        ? remaining[(idx - 1).clamp(0, remaining.length - 1)].id
        : state.activeTabId;
    state = state.copyWith(
      tabs: remaining,
      activeTabId: nextActive,
    );
  }

  /// Lazily starts a PTY session for the active tab if not already running.
  void ensureStarted({List<String> allowedFolders = const []}) {
    if (!isSupported) return;
    final tab = state.activeTab;
    final rt = _runtimeFor(tab.id);
    if (tab.isRunning && rt.pty != null) return;
    final workDir = tab.workingDirectory ??
        defaultWorkingDirectory(allowedFolders: allowedFolders);
    startSession(tabId: tab.id, workingDirectory: workDir);
  }

  /// Starts (or restarts) the interactive PTY shell for [tabId] (defaults to active).
  void startSession({
    String? tabId,
    String? shellId,
    String? workingDirectory,
  }) {
    if (!isSupported) return;
    final targetTabId = tabId ?? state.activeTabId;
    final tab = state.tabs.firstWhere(
      (t) => t.id == targetTabId,
      orElse: () => state.activeTab,
    );
    final rt = _runtimeFor(tab.id);
    rt.stopPty();

    final targetShellId = shellId ?? tab.selectedShellId;
    final shell = state.availableShells.firstWhere(
      (s) => s.id == targetShellId,
      orElse: () => state.availableShells.first,
    );
    final workDir = workingDirectory ??
        tab.workingDirectory ??
        defaultWorkingDirectory();

    final env = McpManager.buildProcessEnvironment();
    env['TERM'] = 'xterm-256color';
    env['COLORTERM'] = 'truecolor';

    try {
      final pty = Pty.start(
        shell.executable,
        arguments: shell.arguments,
        workingDirectory: workDir,
        environment: env,
        rows: rt.rows,
        columns: rt.cols,
      );
      rt.pty = pty;

      rt.outputSub = pty.output.listen(
        (bytes) {
          rt.terminal.write(utf8.decode(bytes, allowMalformed: true));
        },
        onError: (Object err) {
          rt.terminal
              .write('\r\n\x1b[31m[Terminal stream error: $err]\x1b[0m\r\n');
        },
      );

      unawaited(
        pty.exitCode.then((code) {
          if (rt.pty != pty) return;
          rt.pty = null;
          rt.outputSub?.cancel();
          rt.outputSub = null;
          rt.terminal.write(
            '\r\n\x1b[90m[Process exited with code $code]\x1b[0m\r\n',
          );
          if (_runtimes.containsKey(tab.id)) {
            _updateTab(
              tab.id,
              (t) => t.copyWith(isRunning: false, lastExitCode: code),
            );
          }
        }),
      );

      _updateTab(
        tab.id,
        (t) => t.copyWith(
          selectedShellId: shell.id,
          workingDirectory: workDir,
          isRunning: true,
          hasStarted: true,
          clearLastExitCode: true,
          clearError: true,
        ),
      );
    } catch (e) {
      rt.terminal.write(
        '\r\n\x1b[31m[Failed to start ${shell.executable}: $e]\x1b[0m\r\n',
      );
      _updateTab(
        tab.id,
        (t) => t.copyWith(
          selectedShellId: shell.id,
          workingDirectory: workDir,
          isRunning: false,
          hasStarted: true,
          error: 'Failed to start ${shell.label}: $e',
        ),
      );
    }
  }

  void switchShell(String shellId) {
    final tab = state.activeTab;
    if (shellId == tab.selectedShellId && tab.isRunning) return;
    _runtimeFor(tab.id)
        .terminal
        .write('\r\n\x1b[36m--- Switching shell ---\x1b[0m\r\n');
    startSession(tabId: tab.id, shellId: shellId);
  }

  /// Changes the active tab's working directory (sends `cd` if running,
  /// otherwise restarts the shell in that directory).
  void changeDirectory(String directory) {
    final trimmed = directory.trim();
    if (trimmed.isEmpty) return;
    final tab = state.activeTab;
    final rt = _runtimeFor(tab.id);
    _updateTab(tab.id, (t) => t.copyWith(workingDirectory: trimmed));

    if (tab.isRunning && rt.pty != null) {
      final escaped = trimmed.replaceAll('"', '\\"');
      final cmd = Platform.isWindows && tab.selectedShellId == 'cmd'
          ? 'cd /d "$escaped"'
          : 'cd "$escaped"';
      sendCommand(cmd);
    } else {
      startSession(tabId: tab.id, workingDirectory: trimmed);
    }
  }

  void restart({String? tabId, String? workingDirectory}) {
    final targetId = tabId ?? state.activeTabId;
    _runtimeFor(targetId)
        .terminal
        .write('\r\n\x1b[36m--- Restarting shell ---\x1b[0m\r\n');
    startSession(tabId: targetId, workingDirectory: workingDirectory);
  }

  void clear() {
    terminal.write('\x1b[2J\x1b[H');
  }

  /// Writes a command directly into the active tab's running PTY stdin.
  void sendCommand(String command, {List<String> allowedFolders = const []}) {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return;
    final tab = state.activeTab;
    final rt = _runtimeFor(tab.id);
    if (!tab.isRunning || rt.pty == null) {
      ensureStarted(allowedFolders: allowedFolders);
    }
    final pty = _runtimeFor(state.activeTabId).pty;
    if (pty == null) return;
    final lineEnding = Platform.isWindows ? '\r\n' : '\n';
    pty.write(Uint8List.fromList(utf8.encode('$trimmed$lineEnding')));
  }

  /// Mirrors an agent's `local_run_code` execution into the active terminal
  /// view so the user can inspect command activity and output in real time.
  void recordAgentExecution({
    required String language,
    required String code,
    required CodeExecutionResult result,
    String? workingDirectory,
  }) {
    final normalizedCode = code.trim();
    final firstLine = normalizedCode.split('\n').first;
    final preview = normalizedCode.contains('\n')
        ? '$firstLine  (+${normalizedCode.split('\n').length - 1} lines)'
        : firstLine;

    final buf = StringBuffer();
    buf.write('\r\n');
    buf.write('\x1b[1;36m[MATE Agent · $language]\x1b[0m');
    if (workingDirectory != null && workingDirectory.isNotEmpty) {
      buf.write(' \x1b[90m($workingDirectory)\x1b[0m');
    }
    buf.write('\r\n');
    buf.write('\x1b[33m\$ $preview\x1b[0m\r\n');

    if (result.stdout.isNotEmpty) {
      buf.write(_toCrlf(result.stdout));
      if (!result.stdout.endsWith('\n')) buf.write('\r\n');
    }
    if (result.stderr.isNotEmpty) {
      buf.write('\x1b[31m${_toCrlf(result.stderr)}\x1b[0m');
      if (!result.stderr.endsWith('\n')) buf.write('\r\n');
    }

    final statusColor = result.exitCode == 0 ? '\x1b[32m' : '\x1b[31m';
    final timeoutTag = result.timedOut ? ' · TIMED OUT' : '';
    buf.write(
      '$statusColor[exit ${result.exitCode} · ${result.durationMs}ms$timeoutTag]\x1b[0m\r\n',
    );

    terminal.write(buf.toString());
    state = state.copyWith(
      agentExecutionCount: state.agentExecutionCount + 1,
      unreadAgentCount: state.isPanelOpen ? 0 : state.unreadAgentCount + 1,
    );
  }

  /// Extracts either the current selection or the last [maxLines] non-empty
  /// lines from the active terminal buffer for pasting/sending to chat.
  String extractTextForChat({int maxLines = 40}) {
    final selection = controller.selection;
    if (selection != null) {
      final selected = terminal.buffer.getText(selection).trim();
      if (selected.isNotEmpty) return selected;
    }

    final all = terminal.buffer.getText();
    final lines = all.split('\n').map((l) => l.trimRight()).toList();
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    if (lines.isEmpty) return '';
    final start = lines.length > maxLines ? lines.length - maxLines : 0;
    return lines.sublist(start).join('\n').trim();
  }

  static String _toCrlf(String input) {
    return input.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');
  }
}

final terminalProvider = NotifierProvider<TerminalNotifier, TerminalState>(
  TerminalNotifier.new,
);
