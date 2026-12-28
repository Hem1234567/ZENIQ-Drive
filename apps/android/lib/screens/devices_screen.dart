import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/connection_controller.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../widgets/common.dart';
import '../widgets/pairing_dialogs.dart';
import 'welcome_screen.dart';

/// Shows this phone, the connected computer and saved computers.
class DevicesScreen extends ConsumerWidget {
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conn = ref.watch(connectionProvider);
    final services = ref.watch(appServicesProvider);
    final current = conn.computer;
    final others = conn.computers
        .where((c) => c.serverId != current?.serverId)
        .toList();
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Devices'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () =>
                ref.read(connectionProvider.notifier).refreshComputers(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async =>
            ref.read(connectionProvider.notifier).refreshComputers(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
          children: [
            SectionHeader(title: 'This phone'),
            const SizedBox(height: 10),
            ZeniqCard(
              child: Row(
                children: [
                  InitialsAvatar(
                    name: services.deviceName,
                    icon: services.deviceType == 'tablet'
                        ? Icons.tablet_android_rounded
                        : Icons.phone_android_rounded,
                    size: 46,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          services.deviceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${services.deviceType == 'tablet' ? 'Tablet' : 'Phone'} · ${ZeniqProtocol.appName}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            if (conn.needsPairing && conn.error != null) ...[
              NoticeBanner(
                icon: Icons.gpp_maybe_outlined,
                color: scheme.error,
                message: conn.error!,
                actionLabel: 'Pair again',
                onAction: () => startQrPairing(context, ref),
              ),
              const SizedBox(height: 16),
            ],
            if (current != null) ...[
              const SectionHeader(title: 'Active computer'),
              const SizedBox(height: 10),
              _ComputerCard(computer: current, conn: conn, isCurrent: true),
              const SizedBox(height: 20),
            ],
            SectionHeader(
              title: 'Pair a new computer',
              subtitle:
                  'Pairing is approved on the computer. No account is needed.',
            ),
            const SizedBox(height: 10),
            ZeniqCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  _PairAction(
                    icon: Icons.qr_code_scanner_rounded,
                    title: 'Scan QR Code',
                    subtitle: 'Scan the code shown on the computer.',
                    primary: true,
                    onTap: () => startQrPairing(context, ref),
                  ),
                  const SizedBox(height: 8),
                  _PairAction(
                    icon: Icons.wifi_find_rounded,
                    title: 'Find Nearby Computers',
                    subtitle: 'Search the local network automatically.',
                    onTap: () => showNearbyComputers(context, ref),
                  ),
                  const SizedBox(height: 8),
                  _PairAction(
                    icon: Icons.keyboard_rounded,
                    title: 'Manual Connection',
                    subtitle: 'Use IP address, port and the 6 digit code.',
                    onTap: () => showManualConnection(context, ref),
                  ),
                ],
              ),
            ),
            if (others.isNotEmpty) ...[
              const SizedBox(height: 20),
              const SectionHeader(title: 'Saved computers'),
              const SizedBox(height: 10),
              ...others.map(
                (c) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _ComputerCard(
                    computer: c,
                    conn: conn,
                    isCurrent: false,
                  ),
                ),
              ),
            ],
            if (current != null && current.host.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Remote access: install Tailscale on the computer and this phone, then pair or connect using the computer\'s 100.x.y.z Tailscale address. No port forwarding is needed.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PairAction extends StatelessWidget {
  const _PairAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = primary ? scheme.onPrimary : scheme.onSurface;
    final subFg = primary
        ? scheme.onPrimary.withValues(alpha: 0.75)
        : scheme.onSurfaceVariant;
    return Material(
      color: primary ? scheme.primary : scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(icon, color: fg, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(color: subFg, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              Icon(Icons.arrow_forward_rounded, color: fg, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComputerCard extends ConsumerWidget {
  const _ComputerCard({
    required this.computer,
    required this.conn,
    required this.isCurrent,
  });

  final TrustedComputer computer;
  final ConnectionState conn;
  final bool isCurrent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final controller = ref.read(connectionProvider.notifier);
    final phase = isCurrent ? conn.phase : ConnectionPhase.idle;
    final info = isCurrent ? conn.info : null;

    final String statusLabel;
    final Color statusColor;
    switch (phase) {
      case ConnectionPhase.connected:
        statusLabel = 'Connected';
        statusColor = ZeniqColors.online;
      case ConnectionPhase.connecting:
        statusLabel = 'Connecting';
        statusColor = ZeniqColors.warning;
      case ConnectionPhase.reconnecting:
        statusLabel = 'Reconnecting';
        statusColor = ZeniqColors.warning;
      case ConnectionPhase.error:
        statusLabel = isCurrent && conn.needsPairing
            ? 'Pairing needed'
            : 'Offline';
        statusColor = isCurrent && conn.needsPairing
            ? scheme.error
            : ZeniqColors.offline;
      case ConnectionPhase.idle:
        statusLabel = 'Not connected';
        statusColor = ZeniqColors.offline;
    }

    final permissions = info?.permissions;
    return ZeniqCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InitialsAvatar(
                name: computer.name,
                icon: Icons.computer_rounded,
                size: 46,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      computer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${computer.host}:${computer.port}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              StatusPill(label: statusLabel, color: statusColor, dense: true),
            ],
          ),
          const SizedBox(height: 14),
          if (info != null) ...[
            _InfoRow(
              icon: Icons.folder_outlined,
              label: 'Shared folder',
              value: info.sharedFolderName,
            ),
            const SizedBox(height: 8),
            _InfoRow(
              icon: Icons.tune_rounded,
              label: 'Access',
              value: _permissionText(permissions),
            ),
            const SizedBox(height: 8),
          ],
          _InfoRow(
            icon: Icons.history_rounded,
            label: 'Last connected',
            value: formatRelativeTime(computer.lastConnectedAt),
          ),
          const SizedBox(height: 8),
          _InfoRow(
            icon: Icons.fingerprint_rounded,
            label: 'Fingerprint',
            value: formatFingerprint(computer.fingerprint).substring(0, 23),
          ),
          if (isCurrent &&
              conn.error != null &&
              conn.phase != ConnectionPhase.connected) ...[
            const SizedBox(height: 12),
            Text(
              conn.error!,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.error, height: 1.4),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (isCurrent &&
                  (phase == ConnectionPhase.connected ||
                      phase == ConnectionPhase.connecting ||
                      phase == ConnectionPhase.reconnecting))
                OutlinedButton.icon(
                  onPressed: () => controller.disconnect(),
                  icon: const Icon(Icons.link_off_rounded, size: 18),
                  label: const Text('Disconnect'),
                ),
              if (isCurrent && conn.needsPairing)
                FilledButton.icon(
                  onPressed: () => startQrPairing(context, ref),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  label: const Text('Pair again'),
                )
              else if ((!isCurrent ||
                      phase == ConnectionPhase.idle ||
                      phase == ConnectionPhase.error) &&
                  computer.host.isNotEmpty)
                FilledButton.icon(
                  onPressed: () async {
                    final error = await connectOrReport(ref, computer);
                    if (error != null && context.mounted) {
                      await showPairingError(context, error);
                    }
                  },
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('Connect'),
                ),
              TextButton.icon(
                onPressed: () => _forget(context, ref, computer),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Forget'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _permissionText(PermissionSet? permissions) {
    if (permissions == null) return 'Read only by default';
    if (permissions.isReadOnly) return 'Read only (browse, preview, download)';
    final labels = <String>[];
    for (final p in DevicePermission.values) {
      if (permissions.allows(p)) labels.add(p.label);
    }
    return labels.join(', ');
  }

  Future<void> _forget(
    BuildContext context,
    WidgetRef ref,
    TrustedComputer computer,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget this computer?'),
        content: Text(
          'The saved pairing for "${computer.name}" is removed from this phone. '
          'To use it again you must pair it with a new QR code. Offline copies stay on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(connectionProvider.notifier).forget(computer);
    }
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        SizedBox(
          width: 104,
          child: Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
