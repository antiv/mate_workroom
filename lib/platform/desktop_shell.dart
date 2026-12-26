import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../core/models/approval_models.dart';
import '../core/storage/local_settings_storage.dart';

class DesktopShell with WindowListener, TrayListener {
  DesktopShell._(this._settings);

  static DesktopShell? _instance;

  final LocalSettingsStorage _settings;
  Timer? _saveDebounce;
  bool _trayInitialized = false;
  void Function(int id, String decision)? _onTrayApprovalDecision;

  static bool get isDesktop =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  static Future<void> initialize(LocalSettingsStorage settings) async {
    if (!isDesktop) return;

    await windowManager.ensureInitialized();
    final savedBounds = await settings.getWindowBounds();

    const defaultSize = Size(1220, 780);
    const minSize = Size(860, 560);

    final options = WindowOptions(
      size: savedBounds != null
          ? Size(
              savedBounds.width.clamp(minSize.width, 4096),
              savedBounds.height.clamp(minSize.height, 4096),
            )
          : defaultSize,
      minimumSize: minSize,
      center: savedBounds == null,
      title: 'MATE Workroom',
    );

    await windowManager.waitUntilReadyToShow(options, () async {
      if (savedBounds != null) {
        await windowManager.setBounds(
          Rect.fromLTWH(
            savedBounds.left,
            savedBounds.top,
            savedBounds.width.clamp(minSize.width, 4096),
            savedBounds.height.clamp(minSize.height, 4096),
          ),
        );
      }
      await windowManager.show();
      await windowManager.focus();
    });

    final shell = DesktopShell._(settings);
    _instance = shell;
    windowManager.addListener(shell);
  }

  /// Initializes the system tray AFTER `runApp` so it never blocks the first frame.
  static void initializeTrayAsync() {
    if (!isDesktop) return;
    final shell = _instance;
    if (shell == null) return;
    unawaited(shell._initTray());
  }

  Future<void> _initTray() async {
    try {
      trayManager.addListener(this);
      await trayManager
          .setIcon(
            Platform.isWindows
                ? 'windows/runner/resources/app_icon.ico'
                : 'assets/icons/mate_icon.png',
          )
          .timeout(const Duration(seconds: 3));
      await trayManager
          .setToolTip('MATE Workroom')
          .timeout(const Duration(seconds: 2));
      await trayManager
          .setContextMenu(
            Menu(
              items: [
                MenuItem(key: 'show', label: 'Show MATE Workroom'),
                MenuItem.separator(),
                MenuItem(key: 'quit', label: 'Quit MATE Workroom'),
              ],
            ),
          )
          .timeout(const Duration(seconds: 2));
      _trayInitialized = true;
    } catch (_) {
      // Tray initialization is best-effort and must never block the UI.
    }
  }

  /// Updates the System Tray menu with up to 3 pending approvals for Quick-Approve/Reject.
  static void updateTrayApprovals({
    required List<ApprovalRequestItem> pending,
    required bool canDecide,
    required void Function(int id, String decision) onDecision,
  }) {
    if (!isDesktop) return;
    final shell = _instance;
    if (shell == null || !shell._trayInitialized) return;
    shell._onTrayApprovalDecision = onDecision;
    unawaited(shell._rebuildTrayMenu(pending: pending, canDecide: canDecide));
  }

  Future<void> _rebuildTrayMenu({
    required List<ApprovalRequestItem> pending,
    required bool canDecide,
  }) async {
    try {
      final items = <MenuItem>[
        MenuItem(key: 'show', label: 'Show MATE Workroom'),
      ];
      if (pending.isNotEmpty) {
        items.add(MenuItem.separator());
        items.add(
          MenuItem(
            key: 'approvals_header',
            label: 'Pending Approvals (${pending.length})',
            disabled: true,
          ),
        );
        for (final req in pending.take(3)) {
          final title = '${req.agentName}: ${req.toolName} (#${req.id})';
          if (canDecide) {
            items.add(
              MenuItem.submenu(
                key: 'approval_${req.id}',
                label: title,
                submenu: Menu(
                  items: [
                    MenuItem(
                      key: 'approve:${req.id}',
                      label: 'Approve',
                    ),
                    MenuItem(
                      key: 'reject:${req.id}',
                      label: 'Reject',
                    ),
                  ],
                ),
              ),
            );
          } else {
            items.add(
              MenuItem(
                key: 'show',
                label: title,
              ),
            );
          }
        }
      }
      items.add(MenuItem.separator());
      items.add(MenuItem(key: 'quit', label: 'Quit MATE Workroom'));

      final firstReason = pending
          .map((r) => r.reason)
          .whereType<String>()
          .where((r) => r.isNotEmpty)
          .firstOrNull;
      final tooltipText = pending.isEmpty
          ? 'MATE Workroom'
          : (firstReason != null
              ? 'MATE Workroom (${pending.length} pending — $firstReason)'
              : 'MATE Workroom (${pending.length} pending)');
      await trayManager
          .setToolTip(tooltipText)
          .timeout(const Duration(seconds: 2));
      await trayManager
          .setContextMenu(Menu(items: items))
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // Best-effort tray update.
    }
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(_showWindow());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key ?? '';
    if (key == 'show') {
      unawaited(_showWindow());
    } else if (key == 'quit') {
      exit(0);
    } else if (key.startsWith('approve:')) {
      final id = int.tryParse(key.substring('approve:'.length));
      if (id != null) _onTrayApprovalDecision?.call(id, 'approve');
    } else if (key.startsWith('reject:')) {
      final id = int.tryParse(key.substring('reject:'.length));
      if (id != null) _onTrayApprovalDecision?.call(id, 'reject');
    }
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onWindowMoved() => _scheduleSave();

  @override
  void onWindowResized() => _scheduleSave();

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final isMinimized = await windowManager.isMinimized();
        final isFullScreen = await windowManager.isFullScreen();
        if (isMinimized || isFullScreen) return;
        final bounds = await windowManager.getBounds();
        await _settings.setWindowBounds(bounds);
      } catch (_) {}
    });
  }

  static void dispose() {
    final inst = _instance;
    if (inst != null) {
      inst._saveDebounce?.cancel();
      windowManager.removeListener(inst);
      trayManager.removeListener(inst);
      _instance = null;
    }
  }
}
