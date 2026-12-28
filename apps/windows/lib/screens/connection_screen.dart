import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:zeniq_device_discovery/device_discovery.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../widgets/common.dart';

/// QR pairing, pending requests, manual connection details and firewall help.
class ConnectionPage extends ConsumerWidget {
  const ConnectionPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        return PageBody(
          children: [
            const PageHeader(
              title: 'Connection',
              subtitle: 'Pair an Android device with a QR code. Devices on the same Wi-Fi can also find this computer.',
            ),
            const SizedBox(height: 18),
            const _PairingCard(),
            if (c.pending.isNotEmpty) ...[
              const SizedBox(height: 14),
              _PendingList(),
            ],
            const SizedBox(height: 22),
            const SectionHeader(
              title: 'Manual connection',
              subtitle:
                  'Use these values when the camera cannot read the QR code.',
            ),
            const SizedBox(height: 10),
            ZeniqCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InfoRow(
                    label: 'Address and port',
                    value: c.addresses.isEmpty
                        ? 'No network connection'
                        : c.addresses
                              .map(
                                (a) =>
                                    '$a:${c.server?.boundPort ?? c.settings.port}',
                              )
                              .join('\n'),
                    mono: true,
                  ),
                  InfoRow(label: 'Computer name', value: c.settings.serverName),
                  InfoRow(
                    label: 'Certificate fingerprint',
                    value: formatFingerprint(c.identity?.fingerprint ?? ''),
                    mono: true,
                    trailing: IconButton(
                      tooltip: 'Copy fingerprint',
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: c.identity?.fingerprint ?? ''),
                        );
                        if (!context.mounted) return;
                        showAppSnack(context, 'Fingerprint copied.');
                      },
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'The Android app checks this fingerprint before it sends anything. It never skips certificate checks.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            SectionHeader(
              title: 'Nearby discovery',
              subtitle: 'This computer announces itself on the local network with mDNS.',
              trailing: OutlinedButton.icon(
                onPressed: () => _discover(context, c),
                icon: const Icon(Icons.radar_rounded, size: 18),
                label: const Text('Check now'),
              ),
            ),
            const SizedBox(height: 10),
            _DiscoveryCard(controller: c),
            const SizedBox(height: 22),
            const SectionHeader(
              title: 'Firewall and private networks',
              subtitle: 'Windows can block incoming connections. Allow only private networks.',
            ),
            const SizedBox(height: 10),
            ZeniqCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.shield_outlined, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Allow port ${c.server?.boundPort ?? c.settings.port} in Windows Firewall',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: c.addFirewallRule,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Add rule'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Windows shows an approval prompt. The rule allows TCP port ${c.server?.boundPort ?? c.settings.port} on private and domain networks only. To remove it later, open Windows Defender Firewall and delete the rule named ZENIQ Drive.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
                  ),
                  if (c.firewallMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(c.firewallMessage!),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(height: 1, color: scheme.outline),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Icon(
                        Icons.lan_outlined,
                        size: 20,
                        color: c.hasTailscale
                            ? ZeniqColors.online
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          c.hasTailscale
                              ? 'Tailscale is active on this computer. Its 100.x address is listed above. Both devices can connect over Tailscale from different networks.'
                              : 'Tailscale is not detected. Install Tailscale on both devices to connect from different networks. Never open this port on the internet.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.4,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Do not forward this port on your router. Use the same Wi-Fi or a private VPN such as Tailscale.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _discover(BuildContext context, AppController c) async {
    showAppSnack(context, 'Looking for computers on this network...');
    final found = await DiscoveryService().discover(
      timeout: const Duration(seconds: 3),
      excludeDeviceId: c.serverId,
    );
    if (!context.mounted) return;
    c.nearbyResults = found;
    c.notifyNearbyChanged();
    showAppSnack(
      context,
      found.isEmpty
          ? 'No other computers answered. Local discovery can be blocked on some networks. QR pairing still works.'
          : '${found.length} computer${found.length == 1 ? '' : 's'} found nearby.',
    );
  }
}

class _PairingCard extends StatefulWidget {
  const _PairingCard();

  @override
  State<_PairingCard> createState() => _PairingCardState();
}

class _PairingCardState extends State<_PairingCard> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        final payload = c.activePairingPayload;
        if (!c.sharing) {
          return ZeniqCard(
            child: Row(
              children: [
                Icon(Icons.wifi_off_rounded, color: scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Sharing is off. Start sharing before you pair a device.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                FilledButton(
                  onPressed: c.starting ? null : c.startSharing,
                  child: const Text('Start sharing'),
                ),
              ],
            ),
          );
        }
        if (payload == null) {
          return ZeniqCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Icon(Icons.qr_code_2_rounded, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pair a new device',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Show a QR code here, then scan it with ZENIQ Drive on Android. The code is single use and expires after 5 minutes. You approve the device before it gets access.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                FilledButton.icon(
                  onPressed: c.startPairingSession,
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: const Text('Show QR code'),
                ),
              ],
            ),
          );
        }

        final session = c.pairing?.activeSession;
        var remaining = 0;
        if (session != null) {
          remaining = session.expiresAt.difference(DateTime.now()).inSeconds;
          if (remaining < 0) remaining = 0;
        }
        final minutes = remaining ~/ 60;
        final seconds = remaining % 60;
        final timeText = '$minutes:${seconds.toString().padLeft(2, '0')}';
        return ZeniqCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: QrImageView(
                  data: payload.encode(),
                  version: QrVersions.auto,
                  size: 232,
                  backgroundColor: Colors.white,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Colors.black,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Colors.black,
                  ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Scan this code with ZENIQ Drive',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'On Android: open ZENIQ Drive, choose Scan QR code, and point the camera here. Then approve the request on this screen.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _Field(
                            label: 'Manual pairing code',
                            value:
                                '${payload.code.substring(0, 3)} ${payload.code.substring(3)}',
                            mono: true,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Field(
                            label: 'Time left',
                            value: timeText,
                            mono: true,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _Field(
                      label: 'Address in this code',
                      value: '${payload.host}:${payload.port}',
                      mono: true,
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        StatusPill(
                          label: '$timeText left',
                          color: remaining < 30
                              ? ZeniqColors.warning
                              : ZeniqColors.online,
                          icon: Icons.timer_outlined,
                        ),
                        const Spacer(),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await c.startPairingSession();
                            if (!context.mounted) return;
                            showAppSnack(context, 'A new QR code is ready.');
                          },
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('New code'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: c.cancelPairingSession,
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Only share this code with the device you want to pair. A code can be used by one device.',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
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
}

class _PendingList extends StatelessWidget {
  const _PendingList();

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
              Text(
                'Pairing requests',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                'Approve only devices that you know. Approved devices start with read-only access.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              for (final p in c.pending)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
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
                              'From ${p.ipAddress}',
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
                        onPressed: () => c.approvePending(p.id),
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
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value, this.mono = false});
  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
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
          SelectableText(
            value,
            style: mono
                ? TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  )
                : Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _DiscoveryCard extends StatelessWidget {
  const _DiscoveryCard({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        final found = c.nearbyResults;
        if (found == null) {
          return ZeniqCard(
            child: Text(
              'Choose Check now to send a local discovery request and list computers that answer.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          );
        }
        if (found.isEmpty) {
          return ZeniqCard(
            child: Text(
              'No other computers answered. This is normal when only this computer runs ZENIQ Drive, or when the network blocks multicast. Android can still find this computer, and QR pairing always works.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
            ),
          );
        }
        return ZeniqCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Column(
            children: [
              for (final d in found)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.computer_rounded, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d.name,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              '${d.bestAddress ?? d.host}:${d.port} - ${shortFingerprint(d.fingerprint)}',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        'Version ${d.version}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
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
}
