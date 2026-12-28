import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../core/providers.dart';
import '../widgets/common.dart';

/// Paired devices with permissions and removal controls.
class DevicesPage extends ConsumerWidget {
  const DevicesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        return PageBody(
          children: [
            PageHeader(
              title: 'Connected Devices',
              subtitle: 'Devices that completed pairing with this computer. New devices start with read-only access.',
              actions: [
                OutlinedButton.icon(
                  onPressed: c.refreshDevices,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Refresh'),
                ),
                if (c.devices.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => _removeAll(context, c),
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: const Text('Remove all'),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            if (c.devices.isEmpty)
              ZeniqCard(
                child: ZeniqEmptyState(
                  icon: Icons.devices_other_rounded,
                  title: 'No paired devices yet',
                  message: 'Open Connection, choose Pair new device, and scan the QR code with the ZENIQ Drive app on Android.',
                  actionLabel: c.sharing ? 'Pair new device' : null,
                  onAction: c.sharing
                      ? () => ref.read(selectedPageProvider.notifier).select(4)
                      : null,
                ),
              )
            else
              for (final d in c.devices)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _DeviceCard(device: d, controller: c),
                ),
            const SizedBox(height: 10),
            Text(
              'Revoke access closes open sessions at once and blocks the device token. Remove also deletes the pairing record.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        );
      },
    );
  }

  Future<void> _removeAll(BuildContext context, AppController c) async {
    final ok = await confirmAction(
      context,
      title: 'Remove all paired devices?',
      message: 'Every device loses access now. Their open sessions close. To connect again, each device must pair with a new QR code.',
      confirmLabel: 'Remove all',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await c.removeAllDevices();
    if (!context.mounted) return;
    showAppSnack(context, 'All paired devices were removed.');
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.device, required this.controller});

  final PairedDevice device;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = device;
    final statusColor = d.revoked
        ? ZeniqColors.danger
        : d.connected
        ? ZeniqColors.online
        : ZeniqColors.offline;
    final statusLabel = d.revoked
        ? 'Revoked'
        : d.connected
        ? 'Online'
        : 'Offline';
    return ZeniqCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InitialsAvatar(
                name: d.name,
                size: 46,
                icon: d.deviceType == 'computer'
                    ? Icons.computer_rounded
                    : d.deviceType == 'tablet'
                    ? Icons.tablet_android_rounded
                    : Icons.smartphone_rounded,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            d.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(width: 10),
                        StatusPill(label: statusLabel, color: statusColor),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${d.displayType} - ${_platformLabel(d.platform)} - ${permissionSummary(d.permissions)}',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Paired ${formatDateTime(d.pairedAt)}'
                      '${d.lastConnectedAt != null ? ' - Last seen ${formatRelativeTime(d.lastConnectedAt)}' : ''}'
                      '${d.ipAddress != null ? ' - ${d.ipAddress}' : ''}',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (d.activeTransfers > 0) ...[
                      const SizedBox(height: 3),
                      Text(
                        '${d.activeTransfers} active transfer${d.activeTransfers == 1 ? '' : 's'}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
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
                onPressed: () => _rename(context, d),
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('Rename'),
              ),
              OutlinedButton.icon(
                onPressed: d.revoked
                    ? null
                    : () => _editPermissions(context, d),
                icon: const Icon(Icons.tune_rounded, size: 17),
                label: const Text('Permissions'),
              ),
              if (d.connected && !d.revoked)
                OutlinedButton.icon(
                  onPressed: () => _disconnect(context, d),
                  icon: const Icon(Icons.link_off_rounded, size: 17),
                  label: const Text('Disconnect'),
                ),
              if (d.revoked)
                OutlinedButton.icon(
                  onPressed: () => _restore(context, d),
                  icon: const Icon(Icons.lock_open_rounded, size: 17),
                  label: const Text('Restore access'),
                )
              else
                OutlinedButton.icon(
                  onPressed: () => _revoke(context, d),
                  icon: const Icon(Icons.block_rounded, size: 17),
                  label: const Text('Revoke access'),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.error,
                  side: BorderSide(color: scheme.error.withValues(alpha: 0.5)),
                ),
                onPressed: () => _remove(context, d),
                icon: const Icon(Icons.delete_outline_rounded, size: 17),
                label: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _platformLabel(String platform) {
    switch (platform) {
      case 'android':
        return 'Android';
      case 'windows':
        return 'Windows';
      case 'linux':
        return 'Linux';
      case 'macos':
        return 'macOS';
      case 'ios':
        return 'iOS';
      default:
        return 'Other';
    }
  }

  Future<void> _rename(BuildContext context, PairedDevice d) async {
    final name = await promptText(
      context,
      title: 'Rename device',
      message: 'This name is shown only on this computer.',
      initialValue: d.name,
      hint: 'Device name',
    );
    if (name == null) return;
    await controller.renameDevice(d, name);
    if (!context.mounted) return;
    showAppSnack(context, 'Device renamed.');
  }

  Future<void> _editPermissions(BuildContext context, PairedDevice d) async {
    final next = await showDialog<PermissionSet>(
      context: context,
      builder: (_) => _PermissionsDialog(device: d),
    );
    if (next == null) return;
    await controller.updatePermissions(d, next);
    if (!context.mounted) return;
    showAppSnack(context, 'Permissions saved for ${d.name}.');
  }

  Future<void> _disconnect(BuildContext context, PairedDevice d) async {
    await controller.disconnectDevice(d);
    if (!context.mounted) return;
    showAppSnack(context, '${d.name} was disconnected. The pairing is kept.');
  }

  Future<void> _revoke(BuildContext context, PairedDevice d) async {
    final ok = await confirmAction(
      context,
      title: 'Revoke ${d.name}?',
      message: 'Open sessions close now and the device token stops working. You can restore access later or remove the device fully.',
      confirmLabel: 'Revoke access',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await controller.revokeDevice(d);
    if (!context.mounted) return;
    showAppSnack(context, '${d.name} was revoked.');
  }

  Future<void> _restore(BuildContext context, PairedDevice d) async {
    await controller.restoreDevice(d);
    if (!context.mounted) return;
    showAppSnack(context, '${d.name} can connect again.');
  }

  Future<void> _remove(BuildContext context, PairedDevice d) async {
    final ok = await confirmAction(
      context,
      title: 'Remove ${d.name}?',
      message: 'The device loses access now and the pairing is deleted. To connect again, the device must pair with a new QR code.',
      confirmLabel: 'Remove device',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await controller.removeDevice(d);
    if (!context.mounted) return;
    showAppSnack(context, '${d.name} was removed.');
  }
}

class _PermissionsDialog extends StatefulWidget {
  const _PermissionsDialog({required this.device});
  final PairedDevice device;

  @override
  State<_PermissionsDialog> createState() => _PermissionsDialogState();
}

class _PermissionsDialogState extends State<_PermissionsDialog> {
  late Set<DevicePermission> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<DevicePermission>.of(widget.device.permissions.granted);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('Permissions for ${widget.device.name}'),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Changes apply the next time the device acts. Read-only access is the safest choice.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              for (final p in DevicePermission.values)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _selected.contains(p),
                  title: Text(p.label),
                  subtitle: Text(
                    p.description,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  onChanged: (value) {
                    setState(() {
                      if (value == true) {
                        _selected.add(p);
                      } else {
                        _selected.remove(p);
                      }
                    });
                  },
                ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => setState(
                      () => _selected = Set<DevicePermission>.of(
                        PermissionSet.readOnly.granted,
                      ),
                    ),
                    child: const Text('Read only'),
                  ),
                  TextButton(
                    onPressed: () => setState(
                      () => _selected = Set<DevicePermission>.of(
                        PermissionSet.everything.granted,
                      ),
                    ),
                    child: const Text('Full access'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context)
                  .pop(PermissionSet(Set.unmodifiable(_selected))),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
