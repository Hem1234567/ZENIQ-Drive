import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_local_store/local_store.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../widgets/common.dart';

/// Activity log of the computer. Secrets and tokens are never written here.
class LogsPage extends ConsumerWidget {
  const LogsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        return PageBody(
          children: [
            PageHeader(
              title: 'Activity Logs',
              subtitle: 'Recent events on this computer. Passwords, pairing secrets and tokens are never logged.',
              actions: [
                OutlinedButton.icon(
                  onPressed: c.clearLogs,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Clear logs'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (c.logs.isEmpty)
              ZeniqCard(
                child: ZeniqEmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: 'No activity yet',
                  message:
                      'Start sharing and connect a device. Events appear here.',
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
                    for (final entry in c.logs) _LogTile(entry: entry),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(
              'The newest events are on top. The log keeps the last 2000 entries.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        );
      },
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile({required this.entry});
  final ActivityLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final level = entry.level;
    final color = level == 'error'
        ? ZeniqColors.danger
        : level == 'warning'
        ? ZeniqColors.warning
        : ZeniqColors.offline;
    final label = level == 'error'
        ? 'Error'
        : level == 'warning'
        ? 'Warning'
        : 'Info';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              formatDateTime(entry.time),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          SizedBox(
            width: 82,
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(label: label, color: color, dense: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              entry.message,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurface, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
