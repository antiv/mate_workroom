import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/mate_theme.dart';
import 'features/chat/chat_screen.dart';
import 'features/servers/connect_screen.dart';
import 'features/servers/server_providers.dart';

class MateDesktopApp extends ConsumerWidget {
  const MateDesktopApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'MATE Workroom',
      debugShowCheckedModeBanner: false,
      theme: MateTheme.light(),
      darkTheme: MateTheme.dark(),
      themeMode: themeMode,
      home: (auth.isConnected && !auth.showServerManager)
          ? const ChatScreen()
          : const ConnectScreen(),
    );
  }
}
