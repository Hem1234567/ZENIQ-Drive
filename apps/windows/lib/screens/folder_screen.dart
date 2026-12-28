import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../core/platform_actions.dart';
import '../widgets/common.dart';

/// Shows and changes the shared folder.
class FolderPage extends ConsumerWidget {
  const FolderPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        final stats = c.stats;
        return PageBody(
          children: [
            PageHeader(
              title: 'Shared Folder',
              subtitle:
                  'Android devices can see only the files inside this folder.',
              actions: [
                OutlinedButton.icon(
                  onPressed: c.openSharedFolder,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('Open in Explorer'),
                ),
                FilledButton.icon(
                  onPressed: () => _changeFolder(context, c),
                  icon: const Icon(Icons.drive_folder_upload_rounded, size: 18),
                  label: const Text('Change folder'),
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
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.folder_rounded,
                          color: Color(0xFFF5B942),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.files?.folderName ?? 'Shared folder',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            SelectableText(
                              c.settings.folderPath,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      StatusPill(
                        label: c.files?.isAvailable == true
                            ? 'Folder available'
                            : 'Folder not available',
                        color: c.files?.isAvailable == true
                            ? ZeniqColors.online
                            : ZeniqColors.warning,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 14,
                    runSpacing: 14,
                    children: [
                      _MiniStat(label: 'Files', value: '${stats.files}'),
                      _MiniStat(label: 'Folders', value: '${stats.folders}'),
                      _MiniStat(
                        label: 'Total size',
                        value: formatBytes(stats.totalBytes),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (c.files?.isAvailable == false) ...[
              const SizedBox(height: 14),
              ZeniqCard(
                color: ZeniqColors.warning.withValues(alpha: 0.08),
                borderColor: ZeniqColors.warning.withValues(alpha: 0.4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: ZeniqColors.warning,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'The shared folder cannot be opened now. It may be on a drive that is not connected. Reconnect the drive, or choose another folder.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            const SectionHeader(title: 'Folder rules'),
            const SizedBox(height: 10),
            ZeniqCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Rule(
                    icon: Icons.swap_horiz_rounded,
                    title: 'Changing the folder keeps your devices',
                    text: 'Paired devices stay connected. They refresh their file list and see the new folder.',
                  ),
                  _Rule(
                    icon: Icons.block_rounded,
                    title: 'Some folders are not allowed',
                    text: 'A whole drive, the Windows folder and your whole user profile cannot be shared. Installed program folders need a confirmation.',
                  ),
                  _Rule(
                    icon: Icons.link_off_rounded,
                    title: 'Links cannot leave the folder',
                    text: 'Symbolic links, junctions and other reparse points that point outside the shared folder are blocked.',
                  ),
                  _Rule(
                    icon: Icons.visibility_off_outlined,
                    title: 'Temporary upload folder is hidden',
                    text: 'Unfinished uploads stay in a hidden folder and are never listed to devices.',
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _changeFolder(BuildContext context, AppController c) async {
    final path = await pickFolder(initialDirectory: c.settings.folderPath);
    if (path == null || !context.mounted) return;
    final safety = c.assessFolder(path);
    if (safety.isBlocked) {
      showAppSnack(context, safety.reason, error: true);
      return;
    }
    if (safety.needsConfirmation) {
      final ok = await confirmAction(
        context,
        title: 'Share this folder?',
        message: '${safety.reason}\n\nFolder: $path',
        confirmLabel: 'Share folder',
      );
      if (!ok || !context.mounted) return;
    }
    final error = await c.changeFolder(path);
    if (!context.mounted) return;
    if (error != null) {
      showAppSnack(context, error, error: true);
    } else {
      showAppSnack(context, 'Folder changed. Paired devices are kept.');
    }
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 150,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
