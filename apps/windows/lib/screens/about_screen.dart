import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../widgets/common.dart';

/// App identity and privacy notes.
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return PageBody(
      maxWidth: 760,
      children: [
        const SizedBox(height: 8),
        const ZeniqLogo(size: 76, showWordmark: true),
        const SizedBox(height: 18),
        Text(
          ZeniqProtocol.tagline,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        ZeniqCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const InfoRow(label: 'Product', value: ZeniqProtocol.appName),
              const InfoRow(label: 'Version', value: '1.0.0'),
              const InfoRow(
                label: 'API version',
                value: ZeniqProtocol.apiVersion,
              ),
              const InfoRow(
                label: 'Platforms',
                value:
                    'Windows 10 and 11 (server), Android 10 and newer (client)',
              ),
              InfoRow(
                label: 'Default port',
                value: '${ZeniqProtocol.defaultPort}',
              ),
              const InfoRow(label: 'License', value: 'MIT'),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SectionHeader(title: 'Your files stay yours'),
        const SizedBox(height: 10),
        ZeniqCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Point(
                icon: Icons.wifi_tethering_rounded,
                text: 'Files move directly between your computer and your Android device. No cloud service is in the middle.',
              ),
              _Point(
                icon: Icons.lock_outline_rounded,
                text: 'The connection uses TLS. The Android app accepts only the certificate fingerprint from the pairing QR code.',
              ),
              _Point(
                icon: Icons.visibility_off_outlined,
                text: 'There are no ads, no analytics and no telemetry. The app has no internet sync feature.',
              ),
              _Point(
                icon: Icons.key_off_outlined,
                text: 'Device tokens are stored as SHA-256 hashes. Pairing secrets and tokens are never written to logs.',
              ),
              _Point(
                icon: Icons.shield_outlined,
                text: 'Only the shared folder is visible. Path traversal, links that leave the folder and hidden system files are blocked.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Read README.md and SECURITY.md in the project for setup steps and the security model.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text});
  final IconData icon;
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
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
