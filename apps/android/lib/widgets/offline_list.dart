import 'dart:io';

import 'package:flutter/material.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/models.dart';
import '../screens/preview_screen.dart';

/// Builds a FileEntry for a downloaded task so it can be previewed locally.
FileEntry entryFromTask(DownloadTask task) => FileEntry.synthetic(
  path: task.remotePath,
  isDirectory: false,
  size: task.totalBytes,
  modified: task.serverModified ?? task.completedAt ?? task.createdAt,
);

/// List of offline copies that can be opened without the computer.
class OfflineList extends StatelessWidget {
  const OfflineList({
    super.key,
    required this.tasks,
    this.computer,
    this.outdated = const {},
    this.onRemove,
    this.emptyMessage = 'Files you download are saved here for offline use.',
  });

  final List<DownloadTask> tasks;
  final TrustedComputer? computer;

  /// Remote paths that changed on the computer since they were downloaded.
  final Set<String> outdated;
  final void Function(DownloadTask task)? onRemove;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) {
      return ZeniqEmptyState(
        compact: true,
        icon: Icons.offline_pin_outlined,
        title: 'No offline files',
        message: emptyMessage,
      );
    }
    return Column(
      children: [
        for (final task in tasks)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ZeniqCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              onTap: () {
                if (!File(task.localPath).existsSync()) return;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PreviewScreen(
                      entry: entryFromTask(task),
                      localPath: task.localPath,
                      computer: computer,
                    ),
                  ),
                );
              },
              child: Row(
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
                          'Offline · ${formatBytes(task.totalBytes)} · saved ${formatRelativeTime(task.completedAt)}'
                          '${outdated.contains(task.remotePath) ? ' · Outdated' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: outdated.contains(task.remotePath)
                                    ? ZeniqColors.warning
                                    : Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                  if (outdated.contains(task.remotePath))
                    const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.sync_problem_rounded,
                        size: 16,
                        color: ZeniqColors.warning,
                      ),
                    ),
                  if (onRemove != null)
                    IconButton(
                      tooltip: 'Remove offline copy',
                      onPressed: () => onRemove!(task),
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                    )
                  else
                    const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
