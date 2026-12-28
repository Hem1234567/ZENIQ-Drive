import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_local_store/local_store.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../core/providers.dart';
import '../widgets/common.dart';

/// Overview of sharing, devices and recent activity.
class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.read(selectedPageProvider.notifier);
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        final online = c.devices.where((d) => d.isOnline).length;
        final port = c.server?.boundPort ?? c.settings.port;
        final addressText = c.addresses.isEmpty
            ? 'No network connection'
            : c.addresses.map((a) => '$a:$port').join('\n');
        return PageBody(
          children: [
            PageHeader(
              title: 'Dashboard',
              subtitle: ZeniqProtocol.tagline,
              actions: [
                OutlinedButton.icon(
                  onPressed: c.starting
                      ? null
                      : c.sharing
                      ? () => c.stopSharing()
                      : () => c.startSharing(),
                  icon: Icon(
                    c.sharing
                        ? Icons.stop_circle_outlined
                        : Icons.play_circle_outline_rounded,
                    size: 18,
                  ),
                  label: Text(
                    c.sharing
                        ? 'Stop sharing'
                        : c.starting
                        ? 'Starting...'
                        : 'Start sharing',
                  ),
                ),
                FilledButton.icon(
                  onPressed: c.sharing ? () => nav.select(4) : null,
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: const Text('Pair new device'),
                ),
              ],
            ),
            if (c.serverError != null) ...[
              const SizedBox(height: 18),
              ZeniqCard(
                color: scheme.error.withValues(alpha: 0.08),
                borderColor: scheme.error.withValues(alpha: 0.4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded, color: scheme.error),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sharing did not start',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(c.serverError!),
                          const SizedBox(height: 4),
                          Text(
                            'Open Settings to choose another port, or check the shared folder.',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (c.pending.isNotEmpty) ...[
              const SizedBox(height: 18),
              _PendingCard(),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: 250,
                  child: StatTile(
                    icon: Icons.devices_outlined,
                    label: 'Devices online',
                    value: '$online of ${c.devices.length}',
                    detail: 'Paired devices that are connected now',
                  ),
                ),
                SizedBox(
                  width: 250,
                  child: StatTile(
                    icon: Icons.insert_drive_file_outlined,
                    label: 'Files shared',
                    value: '${c.stats.files}',
                    detail: '${c.stats.folders} folders',
                  ),
                ),
                SizedBox(
                  width: 250,
                  child: StatTile(
                    icon: Icons.storage_rounded,
                    label: 'Total size',
                    value: formatBytes(c.stats.totalBytes),
                    detail: 'In the shared folder',
                  ),
                ),
                SizedBox(
                  width: 250,
                  child: StatTile(
                    icon: Icons.swap_vert_rounded,
                    label: 'Active transfers',
                    value: '${c.activeTransfers.length}',
                    detail: c.activeTransfers.isEmpty
                        ? 'No file moves now'
                        : formatSpeed(
                            c.transfers?.totalSpeedBytesPerSecond ?? 0,
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            ZeniqCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      StatusPill(
                        label: c.sharing ? 'Sharing is on' : 'Sharing is off',
                        color: c.sharing
                            ? ZeniqColors.online
                            : ZeniqColors.offline,
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: c.openSharedFolder,
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('Open shared folder'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  InfoRow(label: 'Computer name', value: c.settings.serverName),
                  InfoRow(label: 'Shared folder', value: c.settings.folderPath),
                  InfoRow(
                    label: 'Address for Android',
                    value: addressText,
                    mono: true,
                  ),
                  InfoRow(
                    label: 'Certificate fingerprint',
                    value: formatFingerprint(c.identity?.fingerprint ?? ''),
                    mono: true,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Use Pair new device to show a QR code. The code works for one device and expires after 5 minutes.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const SectionHeader(title: 'Recent transfers'),
            const SizedBox(height: 10),
            if (c.activeTransfers.isEmpty && c.transferHistory.isEmpty)
              ZeniqCard(
                child: Text(
                  'No transfers yet. Files that Android downloads or uploads appear here.',
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              )
            else
              ZeniqCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                child: Column(
                  children: [
                    for (final t in [
                      ...c.activeTransfers,
                      ...c.transferHistory,
                    ].take(5))
                      _TransferRow(transfer: t),
                  ],
                ),
              ),
            const SizedBox(height: 22),
            const SectionHeader(title: 'Recent activity'),
            const SizedBox(height: 10),
            ZeniqCard(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: c.logs.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'No activity yet.',
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    )
                  : Column(
                      children: [
                        for (final entry in c.logs.take(6))
                          _LogRow(entry: entry),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _PendingCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ControllerBuilder(
      builder: (context, c) {
        if (c.pending.isEmpty) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return ZeniqCard(
          color: ZeniqColors.warning.withValues(alpha: 0.08),
          borderColor: ZeniqColors.warning.withValues(alpha: 0.45),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.pending_actions_rounded,
                    color: ZeniqColors.warning,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      c.pending.length == 1
                          ? 'One device wants to pair'
                          : '${c.pending.length} devices want to pair',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final p in c.pending)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${p.deviceName} (${p.deviceType})',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              'From ${p.ipAddress}. Request ends in about ${_remaining(p.expiresAt)}.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => c.rejectPending(p.id),
                        child: const Text('Reject'),
                      ),
                      const SizedBox(width: 6),
                      FilledButton(
                        onPressed: () async {
                          await c.approvePending(p.id);
                          if (!context.mounted) return;
                          showAppSnack(
                            context,
                            'Device approved. It has read-only access.',
                          );
                        },
                        child: const Text('Approve'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  String _remaining(DateTime end) {
    final left = end.difference(DateTime.now());
    if (left.isNegative) return '0 seconds';
    if (left.inMinutes >= 1) return '${left.inMinutes} min';
    return '${left.inSeconds} seconds';
  }
}

class _TransferRow extends StatelessWidget {
  const _TransferRow({required this.transfer});
  final TransferSnapshot transfer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = transfer;
    final active = t.status.isActive;
    final progress = t.totalBytes > 0
        ? (t.transferredBytes / t.totalBytes).clamp(0.0, 1.0)
        : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(
            t.direction == TransferDirection.download
                ? Icons.download_rounded
                : Icons.upload_rounded,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                if (active)
                  ZeniqProgressBar(value: progress)
                else
                  Text(
                    '${transferStatusLabel(t.status)} - ${formatBytes(t.transferredBytes)} - ${t.deviceName ?? 'Unknown device'}',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            active
                ? '${formatPercent(progress)} - ${formatSpeed(t.speedBytesPerSecond)}'
                : formatRelativeTime(t.finishedAt ?? t.startedAt),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({required this.entry});
  final ActivityLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = entry.level == 'error'
        ? ZeniqColors.danger
        : entry.level == 'warning'
        ? ZeniqColors.warning
        : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              entry.message,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurface, height: 1.35),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            formatRelativeTime(entry.time),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
