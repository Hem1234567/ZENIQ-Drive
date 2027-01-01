import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/connection_controller.dart';
import '../core/providers.dart';
import '../widgets/common.dart';
import '../widgets/pairing_dialogs.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final controller = ref.read(settingsProvider.notifier);
    final services = ref.watch(appServicesProvider);
    final conn = ref.watch(connectionProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
        children: [
          const _Heading('Appearance'),
          ZeniqCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Theme', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: 'system',
                      label: Text('System'),
                      icon: Icon(Icons.brightness_auto_rounded),
                    ),
                    ButtonSegment(
                      value: 'light',
                      label: Text('Light'),
                      icon: Icon(Icons.light_mode_outlined),
                    ),
                    ButtonSegment(
                      value: 'dark',
                      label: Text('Dark'),
                      icon: Icon(Icons.dark_mode_outlined),
                    ),
                  ],
                  selected: {settings.themeMode},
                  onSelectionChanged: (value) =>
                      controller.setTheme(value.first),
                ),
              ],
            ),
          ),
          const _Heading('Connection'),
          ZeniqCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                SwitchListTile(
                  value: settings.autoReconnect,
                  onChanged: (v) => controller.setAutoReconnect(v),
                  title: const Text('Automatic reconnection'),
                  subtitle: const Text(
                    'Reconnect when the app opens, Wi-Fi returns or the computer restarts.',
                  ),
                ),
                const Divider(indent: 16, endIndent: 16),
                SwitchListTile(
                  value: settings.wifiOnly,
                  onChanged: (v) async {
                    await controller.setWifiOnly(v);
                    if (v && !settings.mobileData) {
                      await controller.setMobileData(true);
                    }
                  },
                  title: const Text('Wi-Fi only transfers'),
                  subtitle: const Text(
                    'Download and upload only on Wi-Fi or Ethernet.',
                  ),
                ),
                const Divider(indent: 16, endIndent: 16),
                SwitchListTile(
                  value: settings.mobileData && !settings.wifiOnly,
                  onChanged: settings.wifiOnly
                      ? null
                      : (v) => controller.setMobileData(v),
                  title: const Text('Allow mobile data'),
                  subtitle: Text(
                    settings.wifiOnly
                        ? 'Turn off Wi-Fi only transfers to use mobile data.'
                        : 'Connect over 4G/5G when no Wi-Fi is available (for example with Tailscale).',
                  ),
                ),
              ],
            ),
          ),
          const _Heading('Storage'),
          ZeniqCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.download_outlined,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Download location',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            settings.downloadLocation == 'app'
                                ? 'App storage (private). Finished files are also copied to phone Downloads/ZENIQ Drive.'
                                : '${settings.downloadLocation}/ZENIQ Drive',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          // ignore: deprecated_member_use
                          final picked = await FilePicker.getDirectoryPath(
                            dialogTitle: 'Choose download folder',
                          );
                          if (picked == null || picked.isEmpty) {
                            if (context.mounted) {
                              showSnack(context, 'No folder selected.');
                            }
                            return;
                          }
                          await controller.setDownloadLocation(picked);
                          if (context.mounted) {
                            showSnack(
                              context,
                              'New downloads will be saved in $picked/ZENIQ Drive',
                            );
                          }
                        } catch (_) {
                          if (context.mounted) {
                            showSnack(
                              context,
                              'This folder cannot be opened for writing. Choose another folder or keep app storage.',
                              error: true,
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: const Text('Choose folder'),
                    ),
                    if (settings.downloadLocation != 'app')
                      TextButton(
                        onPressed: () => controller.setDownloadLocation('app'),
                        child: const Text('Use app storage'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: services.downloads,
            builder: (context, _) {
              final offline = services.downloads.offline;
              final bytes = services.downloads.offlineBytes;
              return ZeniqCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.offline_pin_outlined,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Offline files',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        StatusPill(
                          label: '${offline.length} · ${formatBytes(bytes)}',
                          color: scheme.onSurfaceVariant,
                          dense: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Offline copies stay on this phone and open without the computer.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    if (offline.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      TextButton.icon(
                        onPressed: () async {
                          final ok = await _confirm(
                            context,
                            title: 'Remove all offline copies?',
                            message:
                                '${offline.length} downloaded files (${formatBytes(bytes)}) are deleted from this phone. Files on the computer are not affected.',
                            confirmLabel: 'Remove',
                          );
                          if (ok && context.mounted) {
                            for (final t in List.of(offline)) {
                              await services.downloads.deleteOfflineCopy(t.id);
                            }
                            if (context.mounted) {
                              showSnack(context, 'Offline copies removed.');
                            }
                          }
                        },
                        icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                        label: const Text('Remove all offline copies'),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          FutureBuilder<int>(
            future: services.cacheSize(),
            builder: (context, snapshot) {
              final size = snapshot.data ?? 0;
              return ZeniqCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.cached_rounded,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Cache',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        StatusPill(
                          label: formatBytes(size),
                          color: scheme.onSurfaceVariant,
                          dense: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Temporary previews and thumbnails. Safe to clear at any time.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            final freed = await services.clearCache();
                            ThumbnailCache.clear();
                            if (context.mounted) {
                              showSnack(
                                context,
                                'Cleared ${formatBytes(freed)} of cache.',
                              );
                            }
                          },
                          icon: const Icon(
                            Icons.cleaning_services_outlined,
                            size: 18,
                          ),
                          label: const Text('Clear cache'),
                        ),
                        TextButton(
                          onPressed: () {
                            services.downloads.clearHistory();
                            showSnack(context, 'Download history cleared.');
                          },
                          child: const Text('Clear download history'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
          const _Heading('Paired computers'),
          ZeniqCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                if (conn.computers.isEmpty)
                  const ListTile(
                    leading: Icon(Icons.computer_rounded),
                    title: Text('No saved computers'),
                    subtitle: Text('Pair a computer to see it here.'),
                  )
                else
                  for (final computer in conn.computers)
                    ListTile(
                      leading: const Icon(Icons.computer_rounded),
                      title: Text(
                        computer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text('${computer.host}:${computer.port}'),
                      trailing: IconButton(
                        tooltip: 'Forget',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () async {
                          final ok = await _confirm(
                            context,
                            title: 'Forget ${computer.name}?',
                            message:
                                'The saved pairing is removed from this phone. Offline copies stay available.',
                            confirmLabel: 'Forget',
                          );
                          if (ok) {
                            await ref
                                .read(connectionProvider.notifier)
                                .forget(computer);
                          }
                        },
                      ),
                    ),
                if (conn.computers.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: () async {
                            final ok = await _confirm(
                              context,
                              title: 'Forget all computers?',
                              message:
                                  'All saved pairings are removed from this phone. You will need to scan a QR code again.',
                              confirmLabel: 'Forget all',
                            );
                            if (ok) {
                              await ref
                                  .read(connectionProvider.notifier)
                                  .forgetAll();
                            }
                          },
                          child: const Text('Forget all'),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () => startQrPairing(context, ref),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Pair new'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const _Heading('About'),
          ZeniqCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const ZeniqLogo(size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${ZeniqProtocol.appName} for Android',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          Text(
                            'Version ${ZeniqProtocol.serverVersion} · ${ZeniqProtocol.tagline}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Private file access between your phone and your own computer. '
                  'No account, no ads, no telemetry. Connections are encrypted with TLS and pinned to your computer\'s certificate.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
      child: Text(
        text.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          letterSpacing: 1.1,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message, style: const TextStyle(height: 1.45)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result == true;
}
