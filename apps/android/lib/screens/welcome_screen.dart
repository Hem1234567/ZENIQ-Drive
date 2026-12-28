import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/connection_controller.dart';
import '../core/models.dart';
import '../widgets/pairing_dialogs.dart';

/// First screen when no computer is paired yet.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conn = ref.watch(connectionProvider);
    final computers = conn.computers;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 720;
            return Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 48 : 22,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: wide
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      const SizedBox(height: 12),
                      ZeniqLogo(size: 84, onDark: dark),
                      const SizedBox(height: 20),
                      Text(
                        'ZENIQ Drive',
                        textAlign: wide ? TextAlign.start : TextAlign.center,
                        style: Theme.of(context).textTheme.headlineLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        ZeniqProtocol.tagline,
                        textAlign: wide ? TextAlign.start : TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Open the folders you choose on your Windows computer, right from this phone. '
                        'Pair once, then reconnect automatically on your Wi-Fi, or from anywhere with Tailscale.',
                        textAlign: wide ? TextAlign.start : TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 28),
                      if (wide)
                        Row(
                          children: [
                            Expanded(
                              child: _MethodButton(
                                icon: Icons.qr_code_scanner_rounded,
                                title: 'Scan QR Code',
                                subtitle:
                                    'Fastest. Scan the code on your computer.',
                                primary: true,
                                onTap: () => startQrPairing(context, ref),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: _MethodButton(
                                icon: Icons.wifi_find_rounded,
                                title: 'Find Nearby Computers',
                                subtitle:
                                    'Look for ZENIQ Drive on this network.',
                                onTap: () => showNearbyComputers(context, ref),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: _MethodButton(
                                icon: Icons.keyboard_rounded,
                                title: 'Manual Connection',
                                subtitle: 'Enter IP address, port and code.',
                                onTap: () => showManualConnection(context, ref),
                              ),
                            ),
                          ],
                        )
                      else ...[
                        _MethodButton(
                          icon: Icons.qr_code_scanner_rounded,
                          title: 'Scan QR Code',
                          subtitle: 'Fastest. Scan the code on your computer.',
                          primary: true,
                          onTap: () => startQrPairing(context, ref),
                        ),
                        const SizedBox(height: 12),
                        _MethodButton(
                          icon: Icons.wifi_find_rounded,
                          title: 'Find Nearby Computers',
                          subtitle: 'Look for ZENIQ Drive on this network.',
                          onTap: () => showNearbyComputers(context, ref),
                        ),
                        const SizedBox(height: 12),
                        _MethodButton(
                          icon: Icons.keyboard_rounded,
                          title: 'Manual Connection',
                          subtitle: 'Enter IP address, port and code.',
                          onTap: () => showManualConnection(context, ref),
                        ),
                      ],
                      const SizedBox(height: 28),
                      if (computers.isNotEmpty) ...[
                        SectionHeader(
                          title: 'Previously connected computers',
                          subtitle: 'Tap a computer to reconnect.',
                        ),
                        const SizedBox(height: 10),
                        ...computers.map(
                          (c) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: ZeniqCard(
                              padding: const EdgeInsets.all(14),
                              onTap: () async {
                                final error = await connectOrReport(ref, c);
                                if (error != null && context.mounted) {
                                  showPairingError(context, error);
                                }
                              },
                              child: Row(
                                children: [
                                  InitialsAvatar(
                                    name: c.name,
                                    icon: Icons.computer_rounded,
                                    size: 44,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleSmall,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${c.addressLabel} · Last used ${formatRelativeTime(c.lastConnectedAt)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(Icons.chevron_right_rounded),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ] else ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: scheme.outline),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.lock_outline_rounded,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Private by design',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelLarge,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'No account, no cloud, no subscription. Files travel directly between your phone and your computer over an encrypted connection.',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                      height: 1.5,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Center(
                        child: Text(
                          'Before you start, open ZENIQ Drive on Windows, choose a folder and start sharing.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Attempts to connect and returns a user-facing error, if any.
Future<String?> connectOrReport(WidgetRef ref, TrustedComputer computer) async {
  final controller = ref.read(connectionProvider.notifier);
  final result = controller.connectTo(computer);
  final start = DateTime.now();
  // Wait briefly for the first settled state so immediate errors are shown.
  while (DateTime.now().difference(start) < const Duration(seconds: 6)) {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final state = ref.read(connectionProvider);
    if (state.isConnected) return null;
    if (state.errorCode == ZeniqErrorCode.certificateMismatch ||
        state.errorCode == ZeniqErrorCode.unauthorized ||
        state.errorCode == ZeniqErrorCode.deviceRevoked) {
      return state.error ?? 'This computer could not be connected.';
    }
  }
  await result;
  return null;
}

class _MethodButton extends StatelessWidget {
  const _MethodButton({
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
        ? scheme.onPrimary.withValues(alpha: 0.72)
        : scheme.onSurfaceVariant;
    return Material(
      color: primary ? scheme.primary : scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: primary ? scheme.primary : scheme.outline,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: primary
                      ? scheme.onPrimary.withValues(alpha: 0.14)
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: fg, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(color: subFg, fontSize: 13, height: 1.3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.arrow_forward_rounded, color: fg, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps the dart:io import useful for platform checks in this file.
bool get isAndroidPlatform => Platform.isAndroid;
