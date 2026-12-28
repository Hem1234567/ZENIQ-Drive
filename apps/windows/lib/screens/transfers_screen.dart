import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../widgets/common.dart';

/// Active transfers and transfer history.
class TransfersPage extends ConsumerWidget {
  const TransfersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        return PageBody(
          children: [
            PageHeader(
              title: 'File Transfers',
              subtitle: 'Downloads to Android devices and uploads from them. The list updates as files move.',
              actions: [
                OutlinedButton.icon(
                  onPressed: c.transferHistory.isEmpty
                      ? null
                      : () => _clearHistory(context, c),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Clear history'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            const SectionHeader(
              title: 'Active now',
              subtitle: 'Transfers in progress',
            ),
            const SizedBox(height: 10),
            if (c.activeTransfers.isEmpty)
              ZeniqCard(
                child: Text(
                  'No active transfers.',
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
                    for (final t in c.activeTransfers)
                      _TransferTile(transfer: t),
                  ],
                ),
              ),
            const SizedBox(height: 22),
            const SectionHeader(
              title: 'History',
              subtitle: 'Finished, failed and cancelled transfers',
            ),
            const SizedBox(height: 10),
            if (c.transferHistory.isEmpty)
              ZeniqCard(
                child: Text(
                  'No finished transfers yet.',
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
                    for (final t in c.transferHistory)
                      _TransferTile(transfer: t),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _clearHistory(BuildContext context, AppController c) async {
    final ok = await confirmAction(
      context,
      title: 'Clear transfer history?',
      message: 'The saved list of finished transfers is removed. Files on both devices are not changed.',
      confirmLabel: 'Clear history',
    );
    if (!ok) return;
    c.clearTransferHistory();
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.transfer});
  final TransferSnapshot transfer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = transfer;
    final active = t.status.isActive;
    final progress = t.totalBytes > 0
        ? (t.transferredBytes / t.totalBytes).clamp(0.0, 1.0)
        : 0.0;
    final statusColor = switch (t.status) {
      TransferStatus.completed => ZeniqColors.online,
      TransferStatus.failed => ZeniqColors.danger,
      TransferStatus.cancelled => ZeniqColors.offline,
      _ => scheme.onSurface,
    };
    final isDownload = t.direction == TransferDirection.download;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              isDownload ? Icons.download_rounded : Icons.upload_rounded,
              size: 19,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 10),
                    StatusPill(
                      label: transferStatusLabel(t.status),
                      color: statusColor,
                      dense: true,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${isDownload ? 'Download' : 'Upload'} - ${t.remotePath} - ${t.deviceName ?? 'Unknown device'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 7),
                if (active)
                  Row(
                    children: [
                      Expanded(child: ZeniqProgressBar(value: progress)),
                      const SizedBox(width: 10),
                      Text(
                        '${formatBytes(t.transferredBytes)} / ${formatBytes(t.totalBytes)} - ${formatSpeed(t.speedBytesPerSecond)}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  )
                else
                  Text(
                    t.error != null
                        ? '${formatBytes(t.transferredBytes)} of ${formatBytes(t.totalBytes)} - ${t.error}'
                        : '${formatBytes(t.transferredBytes)} of ${formatBytes(t.totalBytes)} - ${formatRelativeTime(t.finishedAt ?? t.startedAt)}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: t.status == TransferStatus.failed
                          ? ZeniqColors.danger
                          : scheme.onSurfaceVariant,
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
