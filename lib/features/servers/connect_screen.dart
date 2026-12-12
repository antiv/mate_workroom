import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/theme/mate_theme.dart';
import 'server_providers.dart';

class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  late final TextEditingController _urlController;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(
      text: ref.read(authProvider).serverUrl,
    );
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final notifier = ref.read(authProvider.notifier);
    final themeMode = ref.watch(themeModeProvider);
    final themeNotifier = ref.read(themeModeProvider.notifier);
    final mate = context.mate;
    final theme = Theme.of(context);

    final isBusy = auth.status == ConnectionStatus.checkingServer ||
        auth.status == ConnectionStatus.awaitingBrowserAuth ||
        auth.status == ConnectionStatus.initializing;

    final themeIcon = switch (themeMode) {
      ThemeMode.light => Icons.light_mode_outlined,
      ThemeMode.dark => Icons.dark_mode_outlined,
      ThemeMode.system => Icons.brightness_auto_outlined,
    };
    final themeLabel = switch (themeMode) {
      ThemeMode.light => 'Light',
      ThemeMode.dark => 'Dark',
      ThemeMode.system => 'System',
    };

    return CallbackShortcuts(
      bindings: {
        if (auth.isConnected && auth.showServerManager)
          const SingleActivator(LogicalKeyboardKey.escape):
              notifier.closeServerManager,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Stack(
            children: [
              if (auth.isConnected && auth.showServerManager)
                Positioned(
                  top: 16,
                  left: 20,
                  child: OutlinedButton.icon(
                    onPressed: isBusy ? null : notifier.closeServerManager,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                    label: const Text('Back'),
                  ),
                ),
              Positioned(
                top: 16,
                right: 20,
            child: Tooltip(
              message: 'Theme: $themeLabel (click to switch)',
              child: OutlinedButton.icon(
                onPressed: themeNotifier.cycle,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
                icon: Icon(themeIcon, size: 16),
                label: Text(themeLabel),
              ),
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Container(
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: mate.bgSurface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: mate.border),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.asset(
                              'assets/icons/mate_icon.png',
                              width: 40,
                              height: 40,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'MATE Workroom',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: mate.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Sign in to your MATE workspace · v$kAppVersion',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: mate.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (auth.servers.isNotEmpty) ...[
                        const SizedBox(height: 22),
                        Text(
                          'Saved servers',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: mate.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final server in auth.servers)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Material(
                              color: mate.bgSurface2,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: isBusy
                                    ? null
                                    : () => notifier.switchServer(server),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: mate.border),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.dns_outlined,
                                        size: 16,
                                        color: mate.accent,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              server.name,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: mate.textPrimary,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            if (server.lastUserId != null)
                                              Text(
                                                server.lastUserId!,
                                                style: theme
                                                    .textTheme.labelSmall
                                                    ?.copyWith(
                                                  color: mate.textTertiary,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Remove server',
                                        iconSize: 15,
                                        constraints:
                                            const BoxConstraints.tightFor(
                                          width: 28,
                                          height: 28,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: Icon(
                                          Icons.close_rounded,
                                          color: mate.textTertiary,
                                        ),
                                        onPressed: isBusy
                                            ? null
                                            : () => notifier
                                                .removeServer(server.id),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                      const SizedBox(height: 20),
                      Text(
                        'Server URL',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: mate.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _urlController,
                        enabled: !isBusy,
                        decoration: const InputDecoration(
                          hintText: 'http://localhost:8000',
                          prefixIcon: Icon(Icons.dns_outlined, size: 18),
                        ),
                        onSubmitted: (_) {
                          if (!isBusy) {
                            notifier.signIn(_urlController.text);
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                      if (auth.serverInfo != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: mate.bgSurface2,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: mate.border),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.check_circle_outline,
                                size: 18,
                                color: mate.accent2,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'MATE v${auth.serverInfo!.version} (contract ${auth.serverInfo!.contract})',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: mate.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      auth.serverInfo!.features.join(' · '),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                        color: mate.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (auth.errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: mate.dangerSoft,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: mate.danger.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            auth.errorMessage!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: mate.danger,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (auth.status ==
                          ConnectionStatus.awaitingBrowserAuth) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: mate.accentSoft.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: mate.accent,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Complete sign-in in your browser...',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: mate.textPrimary,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: notifier.cancelSignIn,
                                child: const Text('Cancel'),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        Row(
                          children: [
                            OutlinedButton(
                              onPressed: isBusy
                                  ? null
                                  : () => notifier
                                      .checkServer(_urlController.text),
                              child: const Text('Check'),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: isBusy
                                    ? null
                                    : () =>
                                        notifier.signIn(_urlController.text),
                                icon: const Icon(Icons.open_in_new, size: 16),
                                label: const Text('Sign in via Browser'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    ),
    );
  }
}
