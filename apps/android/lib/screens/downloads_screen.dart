import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/connection_controller.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../widgets/common.dart';
import '../widgets/offline_list.dart';
import 'preview_screen.dart';

/// Downloads and offline copies with progress, pause, resume and retry.
class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conn = ref.watch(connectionProvider);
    final services = ref.watch(appServicesProvider);
    final downloads = services.downloads;
    final client = conn.client;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Downloads'),
        actions: [
          ListenableBuilder(
            listenable: downloads,
            builder: (context, _) => PopupMenuButton<String>(
              tooltip: 'Downloads menu',
              onSelected: (value) async {
                if (value == 'clear') {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Clear finished history?'),
                      content: const Text(
                        'Finished, failed and cancelled entries are removed from this list. Offline copies you kept stay on the phone.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(true),
                          child: const Text('Clear'),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await downloads.clearHistory();
                    if (context.mounted) {
                      showSnack(context, 'Download history cleared.');
                    }
                  }
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'clear',
                  child: Text('Clear finished history'),
                ),
              ],
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: downloads,
        builder: (context, _) {
          final tasks = downloads.tasks;
          final active = tasks
              .where(
                (t) =>
                    t.status == DownloadStatus.running ||
                    t.status == DownloadStatus.queued ||
                    t.status == DownloadStatus.paused ||
                    t.status == DownloadStatus.failed,
              )
              .toList();
          final completed = tasks
              .where((t) => t.status == DownloadStatus.completed)
              .toList();
          final history = tasks
              .where((t) => t.status == DownloadStatus.cancelled)
              .toList();

          return RefreshIndicator(
            onRefresh: () async {},
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
              children: [
                ZeniqCard(
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(Icons.offline_pin_outlined, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Offline copies',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${downloads.offline.length} files · ${formatBytes(downloads.offlineBytes)}',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      StatusPill(
                        label: active.isEmpty
                            ? 'Idle'
                            : '${active.length} active',
                        color: active.isEmpty
                            ? ZeniqColors.offline
                            : ZeniqColors.online,
                        dense: true,
                      ),
                    ],
                  ),
                ),
                if (tasks.isEmpty) ...[
                  const SizedBox(height: 30),
                  const ZeniqEmptyState(
                    icon: Icons.download_for_offline_outlined,
                    title: 'No downloads yet',
                    message:
                        'Open Files, pick a file and tap Download. It is saved on this phone and works offline.',
                  ),
                ],
                if (active.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Active and paused'),
                  const SizedBox(height: 10),
                  for (final t in active)
                    _DownloadCard(
                      task: t,
                      client: client,
                      downloads: downloads,
                      onResume: () => downloads.resume(t.id, client: client),
                    ),
                ],
                if (completed.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Offline and completed',
                    subtitle: 'Tap a file to open it from this phone.',
                  ),
                  const SizedBox(height: 10),
                  for (final t in completed)
                    _DownloadCard(
                      task: t,
                      client: client,
                      downloads: downloads,
                      onResume: () => downloads.resume(t.id, client: client),
                    ),
                ],
                if (history.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Cancelled'),
                  const SizedBox(height: 10),
                  for (final t in history)
                    _DownloadCard(
                      task: t,
                      client: client,
                      downloads: downloads,
                      onResume: () => downloads.resume(t.id, client: client),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({
    required this.task,
    required this.client,
    required this.downloads,
    required this.onResume,
  });

  final DownloadTask task;
  final ZeniqClient? client;
  final dynamic downloads;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final exists = File(task.localPath).existsSync();

    String statusLine;
    Color? statusColor;
    switch (task.status) {
      case DownloadStatus.running:
        statusLine =
            '${speedLabel(task.speedBytesPerSecond)} · ${formatDuration(task.etaSeconds)} left · ${formatBytes(task.receivedBytes)} of ${formatBytes(task.totalBytes)}';
      case DownloadStatus.queued:
        statusLine = 'Starting...';
      case DownloadStatus.paused:
        statusLine =
            task.error ??
            'Paused at ${formatPercent(task.progress)} · ${formatBytes(task.receivedBytes)} of ${formatBytes(task.totalBytes)}';
        statusColor = scheme.onSurfaceVariant;
      case DownloadStatus.failed:
        statusLine = task.error ?? 'Download failed';
        statusColor = scheme.error;
      case DownloadStatus.completed:
        statusLine =
            '${formatBytes(task.totalBytes)} · saved ${formatRelativeTime(task.completedAt)}'
            '${task.sha256 != null ? ' · verified' : ''}'
            '${task.savedPath != null ? '\nIn phone: ${task.savedPath}' : ''}';
        statusColor = ZeniqColors.online;
      case DownloadStatus.cancelled:
        statusLine = 'Cancelled';
        statusColor = scheme.onSurfaceVariant;
    }

    final showProgress =
        task.status == DownloadStatus.running ||
        task.status == DownloadStatus.paused ||
        task.status == DownloadStatus.failed ||
        task.status == DownloadStatus.queued;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ZeniqCard(
        padding: const EdgeInsets.all(14),
        onTap: task.status == DownloadStatus.completed && exists
            ? () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PreviewScreen(
                      entry: entryFromTask(task),
                      localPath: task.localPath,
                    ),
                  ),
                );
              }
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FileTypeAvatar(kind: FileTypes.kindFor(task.name), size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        task.remotePath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (task.status == DownloadStatus.completed && task.isOffline)
                  const Tooltip(
                    message: 'Available offline',
                    child: Icon(
                      Icons.offline_pin_rounded,
                      size: 20,
                      color: ZeniqColors.online,
                    ),
                  ),
              ],
            ),
            if (showProgress) ...[
              const SizedBox(height: 10),
              ZeniqProgressBar(
                value: task.progress,
                color: task.status == DownloadStatus.failed
                    ? scheme.error
                    : null,
              ),
            ],
            const SizedBox(height: 8),
            Text(
              statusLine,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: statusColor ?? scheme.onSurfaceVariant,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (task.status == DownloadStatus.running) ...[
                  _ActionChip(
                    icon: Icons.pause_rounded,
                    label: 'Pause',
                    onTap: () => downloads.pause(task.id),
                  ),
                  _ActionChip(
                    icon: Icons.close_rounded,
                    label: 'Cancel',
                    onTap: () => downloads.cancel(task.id),
                  ),
                ],
                if (task.status == DownloadStatus.paused ||
                    task.status == DownloadStatus.failed) ...[
                  _ActionChip(
                    icon: Icons.play_arrow_rounded,
                    label: 'Resume',
                    onTap: onResume,
                  ),
                  _ActionChip(
                    icon: Icons.close_rounded,
                    label: 'Cancel',
                    onTap: () => downloads.cancel(task.id),
                  ),
                ],
                if (task.status == DownloadStatus.completed) ...[
                  if (exists)
                    _ActionChip(
                      icon: Icons.save_alt_rounded,
                      label: task.savedPath == null
                          ? 'Save to phone'
                          : 'Save again',
                      onTap: () async {
                        final saved = await downloads.saveToPhone(task.id);
                        if (!context.mounted) return;
                        showSnack(
                          context,
                          saved == null
                              ? 'The file could not be saved to Downloads.'
                              : 'Saved in $saved',
                          error: saved == null,
                        );
                      },
                    ),
                  if (exists)
                    _ActionChip(
                      icon: Icons.visibility_outlined,
                      label: 'Open',
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => PreviewScreen(
                              entry: entryFromTask(task),
                              localPath: task.localPath,
                            ),
                          ),
                        );
                      },
                    ),
                  if (exists)
                    _ActionChip(
                      icon: Icons.ios_share_rounded,
                      label: 'Share',
                      onTap: () async {
                        try {
                          await SharePlus.instance.share(
                            ShareParams(
                              files: [XFile(task.localPath)],
                              text: task.name,
                            ),
                          );
                        } catch (_) {
                          if (context.mounted) {
                            showSnack(
                              context,
                              'Sharing is not available on this device.',
                              error: true,
                            );
                          }
                        }
                      },
                    ),
                  if (!exists)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        'File was removed from phone storage',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  _ActionChip(
                    icon: Icons.delete_outline_rounded,
                    label: 'Delete from phone',
                    onTap: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Delete offline copy?'),
                          content: Text(
                            '"${task.name}" is removed from this phone. The file on the computer is not changed.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) {
                        await downloads.deleteOfflineCopy(task.id);
                      }
                    },
                  ),
                ],
                if (task.status == DownloadStatus.cancelled)
                  _ActionChip(
                    icon: Icons.delete_outline_rounded,
                    label: 'Remove',
                    onTap: () => downloads.remove(task.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        visualDensity: VisualDensity.compact,
      ),
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
