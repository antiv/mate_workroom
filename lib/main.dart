import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/storage/local_settings_storage.dart';
import 'core/theme/mate_theme.dart';
import 'platform/desktop_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = LocalSettingsStorage();
  final savedThemeMode = await settings.getThemeMode();
  await DesktopShell.initialize(settings);

  runApp(
    ProviderScope(
      overrides: [
        initialThemeModeProvider.overrideWithValue(savedThemeMode),
      ],
      child: const MateDesktopApp(),
    ),
  );

  // Initialize system tray after the first frame is scheduled so it never
  // blocks app startup on macOS merged UI/platform thread.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    DesktopShell.initializeTrayAsync();
  });
}
