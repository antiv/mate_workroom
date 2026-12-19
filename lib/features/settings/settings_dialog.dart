import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_info.dart';
import '../../core/models/server_models.dart';
import '../../core/theme/mate_theme.dart';
import '../../core/update/update_checker.dart';
import '../approvals/approvals_providers.dart';
import '../chat/chat_providers.dart' show chatProvider;
import '../servers/server_providers.dart';

Future<void> showSettingsDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _SettingsDialog(),
  );
}

enum _SettingsTab { general, apps, usage }

class _SettingsDialog extends ConsumerStatefulWidget {
  const _SettingsDialog();

  @override
  ConsumerState<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends ConsumerState<_SettingsDialog> {
  _SettingsTab _tab = _SettingsTab.general;

  // Connected apps state
  bool _loadingApps = false;
  String? _appsError;
  List<ConnectedApp> _apps = const [];
  int? _revokingAppId;

  // Usage state
  int _usageHours = 24;
  int _usageRequestSeq = 0;
  bool _loadingUsage = false;
  String? _usageError;
  UsageLogsResponse? _usage;
  UserRateLimitStatus? _rateLimitStatus;

  Future<void> _loadApps() async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    setState(() {
      _loadingApps = true;
      _appsError = null;
    });
    try {
      final list = await client.listConnectedApps();
      if (!mounted) return;
      setState(() {
        _apps = list;
        _loadingApps = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _appsError = e.toString();
        _loadingApps = false;
      });
    }
  }

  Future<void> _revokeApp(ConnectedApp app) async {
    final client = ref.read(authProvider).apiClient;
    if (client == null) return;
    setState(() => _revokingAppId = app.id);
    try {
      await client.revokeConnectedApp(app.id);
      if (!mounted) return;
      setState(() {
        _apps = _apps.where((a) => a.id != app.id).toList(growable: false);
        _revokingAppId = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _appsError = 'Failed to sign out device: $e';
        _revokingAppId = null;
      });
    }
  }

  Future<void> _loadUsage([int? hours]) async {
    final auth = ref.read(authProvider);
    final client = auth.apiClient;
    if (client == null) return;
    final targetHours = hours ?? _usageHours;
    final seq = ++_usageRequestSeq;
    setState(() {
      _usageHours = targetHours;
      _loadingUsage = true;
      _usageError = null;
    });
    try {
      final userId = auth.me?.userId ?? '';
      final results = await Future.wait([
        client.listAllUsageLogs(hours: targetHours),
        if (userId.isNotEmpty)
          client.getUserRateLimitStatus(userId)
        else
          Future<UserRateLimitStatus?>.value(null),
      ]);
      if (!mounted || seq != _usageRequestSeq) return;
      final resp = results[0] as UsageLogsResponse;
      final limits = results[1] as UserRateLimitStatus?;
      final filtered = resp.filterByDuration(
        Duration(hours: targetHours),
        userId: userId.isNotEmpty ? userId : null,
      );
      setState(() {
        _usage = filtered;
        _rateLimitStatus = limits;
        _loadingUsage = false;
      });
    } catch (e) {
      if (!mounted || seq != _usageRequestSeq) return;
      setState(() {
        _usageError = e.toString();
        _loadingUsage = false;
      });
    }
  }

  void _selectTab(_SettingsTab tab) {
    setState(() => _tab = tab);
    if (tab == _SettingsTab.apps && _apps.isEmpty && !_loadingApps) {
      _loadApps();
    } else if (tab == _SettingsTab.usage && _usage == null && !_loadingUsage) {
      _loadUsage();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return Dialog(
      backgroundColor: mate.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: mate.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 660),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 12, 12),
              child: Row(
                children: [
                  Icon(Icons.settings_outlined, size: 20, color: mate.accent),
                  const SizedBox(width: 10),
                  Text(
                    'Settings',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: mate.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Tab bar
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
              child: SegmentedButton<_SettingsTab>(
                segments: const [
                  ButtonSegment(
                    value: _SettingsTab.general,
                    icon: Icon(Icons.tune_rounded, size: 15),
                    label: Text('General'),
                  ),
                  ButtonSegment(
                    value: _SettingsTab.apps,
                    icon: Icon(Icons.devices_rounded, size: 15),
                    label: Text('Connected Apps'),
                  ),
                  ButtonSegment(
                    value: _SettingsTab.usage,
                    icon: Icon(Icons.bar_chart_rounded, size: 15),
                    label: Text('Usage & Cost'),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: (set) {
                  if (set.isNotEmpty) _selectTab(set.first);
                },
              ),
            ),
            Divider(height: 1, color: mate.border),

            // Body
            Flexible(
              child: switch (_tab) {
                _SettingsTab.general => _buildGeneralTab(context),
                _SettingsTab.apps => _buildConnectedAppsTab(context),
                _SettingsTab.usage => _buildUsageTab(context),
              },
            ),

            // Footer
            Divider(height: 1, color: mate.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Builder(
                builder: (ctx) {
                  final upd = ref.watch(updateCheckerProvider);
                  final updNotifier = ref.read(updateCheckerProvider.notifier);
                  return Row(
                    children: [
                      Text(
                        'MATE Workroom v$kAppVersion',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textTertiary,
                        ),
                      ),
                      const Spacer(),
                      if (upd.isChecking)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else if (upd.isBusyUpdating)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              upd.progressLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: mate.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        )
                      else if (upd.availableUpdate != null)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton.icon(
                              onPressed: () {
                                final info = upd.availableUpdate!;
                                if (info.canAutoInstall) {
                                  updNotifier.downloadAndInstallUpdate();
                                } else {
                                  final uri = Uri.tryParse(info.releaseUrl);
                                  if (uri != null) {
                                    launchUrl(
                                      uri,
                                      mode: LaunchMode.externalApplication,
                                    );
                                  }
                                }
                              },
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: const Icon(Icons.system_update_alt_rounded,
                                  size: 14),
                              label: Text(
                                upd.availableUpdate!.canAutoInstall
                                    ? 'Install v${upd.availableUpdate!.latestVersion}'
                                    : 'Update v${upd.availableUpdate!.latestVersion}',
                              ),
                            ),
                            IconButton(
                              tooltip: 'Open release on GitHub',
                              constraints: const BoxConstraints.tightFor(
                                width: 24,
                                height: 24,
                              ),
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                Icons.open_in_new_rounded,
                                size: 13,
                                color: mate.textTertiary,
                              ),
                              onPressed: () {
                                final uri = Uri.tryParse(
                                    upd.availableUpdate!.releaseUrl);
                                if (uri != null) {
                                  launchUrl(
                                    uri,
                                    mode: LaunchMode.externalApplication,
                                  );
                                }
                              },
                            ),
                          ],
                        )
                      else
                        TextButton(
                          onPressed: () =>
                              updNotifier.checkForUpdates(silent: false),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            upd.errorMessage != null
                                ? 'Retry update check'
                                : upd.checkedOnce
                                    ? 'Up to date · Check again'
                                    : 'Check for updates',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGeneralTab(BuildContext context) {
    final auth = ref.watch(authProvider);
    final authNotifier = ref.read(authProvider.notifier);
    final chat = ref.watch(chatProvider);
    final chatNotifier = ref.read(chatProvider.notifier);
    final themeMode = ref.watch(themeModeProvider);
    final themeNotifier = ref.read(themeModeProvider.notifier);
    final mate = context.mate;
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SectionLabel('ACCOUNT'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: mate.bgSurface2,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: mate.border),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: mate.accentSoft,
                  child: Text(
                    (auth.me?.userId.isNotEmpty == true
                            ? auth.me!.userId[0]
                            : 'U')
                        .toUpperCase(),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: mate.accent,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        auth.me?.userId ?? 'Signed in',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: mate.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Role: ${auth.me?.workspaceRole ?? 'member'}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(context).pop();
                    await authNotifier.signOut();
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: mate.danger,
                    side: BorderSide(
                      color: mate.danger.withValues(alpha: 0.45),
                    ),
                  ),
                  icon: const Icon(Icons.logout_rounded, size: 15),
                  label: const Text('Sign out'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const _SectionLabel('SERVER & WORKSPACE'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: mate.bgSurface2,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: mate.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.dns_outlined, size: 17, color: mate.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.activeServer?.name ?? auth.serverUrl,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: mate.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${auth.serverUrl}'
                            '${auth.serverInfo != null ? ' · MATE v${auth.serverInfo!.version}' : ''}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textSecondary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (auth.workspaces.length > 1) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: auth.activeWorkspaceId,
                    isDense: true,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Workspace',
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                    items: [
                      for (final ws in auth.workspaces)
                        DropdownMenuItem(
                          value: ws.id,
                          child: Text(
                            '${ws.name} (${ws.role})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (wsId) async {
                      if (wsId == null) return;
                      await authNotifier.switchWorkspace(wsId);
                      await chatNotifier.loadPalette();
                      await ref.read(approvalsProvider.notifier).refresh();
                    },
                  ),
                ],
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    authNotifier.openServerManager();
                  },
                  icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                  label: const Text('Switch / Manage Servers'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const _SectionLabel('APPEARANCE'),
          const SizedBox(height: 8),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(
                value: ThemeMode.system,
                icon: Icon(Icons.brightness_auto_outlined, size: 16),
                label: Text('System'),
              ),
              ButtonSegment(
                value: ThemeMode.light,
                icon: Icon(Icons.light_mode_outlined, size: 16),
                label: Text('Light'),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                icon: Icon(Icons.dark_mode_outlined, size: 16),
                label: Text('Dark'),
              ),
            ],
            selected: {themeMode},
            onSelectionChanged: (set) {
              if (set.isNotEmpty) {
                themeNotifier.setThemeMode(set.first);
              }
            },
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: mate.bgSurface2,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: mate.border),
            ),
            child: Row(
              children: [
                Icon(Icons.terminal_rounded, size: 16, color: mate.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Show tool calls in chat',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: mate.textPrimary,
                        ),
                      ),
                      Text(
                        'Display agent and local tool invocations in conversation history',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: mate.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: chat.showToolCalls,
                  onChanged: chatNotifier.setShowToolCalls,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectedAppsTab(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _SectionLabel('SIGNED-IN DEVICES & APPS'),
              const Spacer(),
              IconButton(
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh_rounded, size: 17),
                onPressed: _loadingApps ? null : _loadApps,
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_loadingApps)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_appsError != null)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: mate.dangerSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _appsError!,
                style: theme.textTheme.bodySmall?.copyWith(color: mate.danger),
              ),
            )
          else if (_apps.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'No connected apps found.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mate.textSecondary,
                  ),
                ),
              ),
            )
          else
            for (final app in _apps) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: mate.bgSurface2,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: mate.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.laptop_mac_rounded, size: 20, color: mate.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            app.deviceName,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: mate.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${app.clientId} · Last used: ${_formatRelative(app.lastUsedAt ?? app.createdAt)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textSecondary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _revokingAppId == app.id
                          ? null
                          : () => _revokeApp(app),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: mate.danger,
                        side: BorderSide(
                          color: mate.danger.withValues(alpha: 0.4),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                      ),
                      child: _revokingAppId == app.id
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Revoke'),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildUsageTab(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final usage = _usage;

    // Group by model
    final byModel = <String, ({int calls, int tokens, double cost})>{};
    if (usage != null) {
      for (final log in usage.logs) {
        final prev = byModel[log.modelName] ?? (calls: 0, tokens: 0, cost: 0.0);
        byModel[log.modelName] = (
          calls: prev.calls + 1,
          tokens: prev.tokens + log.totalTokens,
          cost: prev.cost + (log.costUsd ?? 0),
        );
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _SectionLabel('MY USAGE & COST'),
              const Spacer(),
              SegmentedButton<int>(
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: const [
                  ButtonSegment(value: 24, label: Text('24h')),
                  ButtonSegment(value: 168, label: Text('7d')),
                  ButtonSegment(value: 720, label: Text('30d')),
                ],
                selected: {_usageHours},
                onSelectionChanged: (set) {
                  if (set.isNotEmpty) _loadUsage(set.first);
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_loadingUsage)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_usageError != null)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: mate.dangerSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _usageError!,
                style: theme.textTheme.bodySmall?.copyWith(color: mate.danger),
              ),
            )
          else ...[
            if (_rateLimitStatus != null) ...[
              _buildRateLimitsCard(context, _rateLimitStatus!),
              const SizedBox(height: 18),
            ],
            if (usage == null || usage.logs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'No usage logs recorded in this period.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mate.textSecondary,
                    ),
                  ),
                ),
              )
            else ...[
            Row(
              children: [
                Expanded(
                  child: _MetricCard(
                    label: 'Calls',
                    value: '${usage.totalCount}',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _MetricCard(
                    label: 'Tokens',
                    value: _formatCompactInt(usage.totalTokens),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _MetricCard(
                    label: 'Cost (USD)',
                    value: '\$${usage.totalCostUsd.toStringAsFixed(4)}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            const _SectionLabel('BY MODEL'),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: mate.bgSurface2,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: mate.border),
              ),
              child: Column(
                children: [
                  for (final entry in byModel.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.key,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: mate.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${entry.value.calls}× · ${_formatCompactInt(entry.value.tokens)} tok · \$${entry.value.cost.toStringAsFixed(4)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            const _SectionLabel('RECENT REQUESTS'),
            const SizedBox(height: 8),
            for (final log in usage.logs.take(12))
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: mate.bgSurface2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: mate.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${log.agentName} · ${log.modelName}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: mate.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            _formatRelative(log.timestamp),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mate.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${_formatCompactInt(log.totalTokens)} tok'
                      '${log.costUsd != null ? ' · \$${log.costUsd!.toStringAsFixed(4)}' : ''}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mate.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildRateLimitsCard(
    BuildContext context,
    UserRateLimitStatus status,
  ) {
    final mate = context.mate;
    final theme = Theme.of(context);
    final cfg = status.config;
    final u = status.usage;

    final rows = <({String label, String valueLabel, double ratio})>[];
    if (cfg.requestsPerMinute != null && cfg.requestsPerMinute! > 0) {
      rows.add((
        label: 'Requests / min',
        valueLabel: '${u.requestsLastMin} / ${cfg.requestsPerMinute}',
        ratio: u.requestsLastMin / cfg.requestsPerMinute!,
      ));
    }
    if (cfg.tokensPerHour != null && cfg.tokensPerHour! > 0) {
      rows.add((
        label: 'Tokens / hour',
        valueLabel:
            '${_formatCompactInt(u.tokensLastHour)} / ${_formatCompactInt(cfg.tokensPerHour!)}',
        ratio: u.tokensLastHour / cfg.tokensPerHour!,
      ));
    }
    if (cfg.tokensPerDay != null && cfg.tokensPerDay! > 0) {
      rows.add((
        label: 'Tokens / day',
        valueLabel:
            '${_formatCompactInt(u.tokensLastDay)} / ${_formatCompactInt(cfg.tokensPerDay!)}',
        ratio: u.tokensLastDay / cfg.tokensPerDay!,
      ));
    }
    if (cfg.tokensPerMonth != null && cfg.tokensPerMonth! > 0) {
      rows.add((
        label: 'Tokens / month',
        valueLabel:
            '${_formatCompactInt(u.tokensLastMonth)} / ${_formatCompactInt(cfg.tokensPerMonth!)}',
        ratio: u.tokensLastMonth / cfg.tokensPerMonth!,
      ));
    }
    if (cfg.usdPerDay != null && cfg.usdPerDay! > 0) {
      rows.add((
        label: 'Budget / day',
        valueLabel:
            '\$${u.usdLastDay.toStringAsFixed(2)} / \$${cfg.usdPerDay!.toStringAsFixed(2)}',
        ratio: u.usdLastDay / cfg.usdPerDay!,
      ));
    }
    if (cfg.usdPerMonth != null && cfg.usdPerMonth! > 0) {
      rows.add((
        label: 'Budget / month',
        valueLabel:
            '\$${u.usdLastMonth.toStringAsFixed(2)} / \$${cfg.usdPerMonth!.toStringAsFixed(2)}',
        ratio: u.usdLastMonth / cfg.usdPerMonth!,
      ));
    }

    final actionLabel = switch (cfg.actionOnLimit.toLowerCase()) {
      'warn' => 'Warn only',
      'throttle' => 'Throttle',
      _ => 'Block on limit',
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: mate.bgSurface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: mate.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.speed_rounded, size: 15, color: mate.accent),
              const SizedBox(width: 6),
              const _SectionLabel('ACTIVE RATE LIMITS'),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: mate.bgSurface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: mate.border),
                ),
                child: Text(
                  actionLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: mate.textSecondary,
                    fontSize: 10.5,
                  ),
                ),
              ),
            ],
          ),
          if (rows.isNotEmpty) const SizedBox(height: 12),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Builder(
              builder: (_) {
                final r = rows[i];
                final pct = (r.ratio * 100).round();
                final barColor = r.ratio >= 1.0
                    ? mate.danger
                    : (r.ratio >= 0.8 ? const Color(0xFFD29922) : mate.accent);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          r.label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: mate.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${r.valueLabel} ($pct%)',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: r.ratio >= 1.0
                                ? mate.danger
                                : mate.textSecondary,
                            fontFamily: 'Menlo',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: r.ratio.clamp(0.0, 1.0),
                        minHeight: 5,
                        backgroundColor: mate.bgSurface,
                        valueColor: AlwaysStoppedAnimation<Color>(barColor),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
          if (cfg.maxTokensPerRequest != null &&
              cfg.maxTokensPerRequest! > 0) ...[
            const SizedBox(height: 10),
            Text(
              'Max tokens per request: ${_formatCompactInt(cfg.maxTokensPerRequest!)}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: mate.textTertiary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatCompactInt(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(2)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '$n';
  }

  static String _formatRelative(DateTime? dt) {
    if (dt == null) return '—';
    final diff = DateTime.now().difference(dt.toLocal());
    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mate.bgSurface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mate.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: mate.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: mate.textPrimary,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final mate = context.mate;
    return Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
            letterSpacing: 0.8,
            fontWeight: FontWeight.w700,
            color: mate.textTertiary,
          ),
    );
  }
}
