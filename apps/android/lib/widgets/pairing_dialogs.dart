import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_device_discovery/device_discovery.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/connection_controller.dart';
import '../core/providers.dart';
import '../screens/scan_screen.dart';
import 'common.dart';

/// Opens the QR scanner and runs the pairing flow.
Future<void> startQrPairing(BuildContext context, WidgetRef ref) async {
  final raw = await Navigator.of(
    context,
  ).push<String>(MaterialPageRoute(builder: (_) => const ScanScreen()));
  if (raw == null || !context.mounted) return;
  final payload = PairingPayload.tryDecode(raw);
  if (payload == null) {
    await showPairingError(
      context,
      'This QR code is not a ZENIQ Drive pairing code.\n\nOn the computer open Connection > Pair new device and scan the new code.',
    );
    return;
  }
  final services = ref.read(appServicesProvider);
  await runPairing(
    context,
    ref,
    hint: payload.serverName,
    action: () => ref
        .read(connectionProvider.notifier)
        .pairWithQr(
          raw,
          deviceName: services.deviceName,
          deviceType: services.deviceType,
        ),
  );
}

/// Shows the waiting dialog while a pairing request is pending.
Future<void> runPairing(
  BuildContext context,
  WidgetRef ref, {
  required String hint,
  required Future<String?> Function() action,
}) async {
  final rootNavigator = Navigator.of(context, rootNavigator: true);
  final closed = Completer<void>();
  final resultFuture = action();
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PairingDialog(
        hint: hint,
        onClosed: () {
          if (!closed.isCompleted) closed.complete();
        },
      ),
    ).whenComplete(() {
      if (!closed.isCompleted) closed.complete();
    }),
  );
  final result = await resultFuture;
  await closed.future.timeout(
    const Duration(milliseconds: 1500),
    onTimeout: () {
      if (rootNavigator.canPop()) rootNavigator.pop();
    },
  );
  await Future<void>.delayed(const Duration(milliseconds: 80));
  if (!context.mounted) return;
  if (result != null) {
    await showPairingError(context, result);
  }
}

Future<void> showPairingError(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Could not pair'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: const TextStyle(height: 1.45)),
            const SizedBox(height: 12),
            Text(
              'Tips:\n• Keep the ZENIQ Drive window open on the computer.\n• Put both devices on the same Wi-Fi, or connect both to Tailscale.\n• Create a new QR code if the old one expired (codes last 5 minutes).',
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

class _PairingDialog extends ConsumerWidget {
  const _PairingDialog({required this.hint, required this.onClosed});

  final String hint;
  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pairing = ref.watch(connectionProvider.select((s) => s.pairing));
    ref.listen<bool>(connectionProvider.select((s) => s.pairing), (
      previous,
      next,
    ) {
      if (!next) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          onClosed();
          if (context.mounted) Navigator.of(context).maybePop();
        });
      }
    });
    if (!pairing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onClosed();
        if (context.mounted) Navigator.of(context).maybePop();
      });
    }
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ZeniqLogo(size: 56),
              const SizedBox(height: 18),
              Text(
                'Approve this phone',
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                'Look at the ZENIQ Drive window on "$hint" and tap Approve for this phone.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 2.6),
              ),
              const SizedBox(height: 10),
              Text(
                'Waiting for approval...',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 18),
              TextButton(
                onPressed: () {
                  ref.read(connectionProvider.notifier).cancelPairing();
                },
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Discovers computers and then asks for the 6 digit code from the computer.
Future<void> showNearbyComputers(BuildContext context, WidgetRef ref) async {
  final selected = await showModalBottomSheet<DiscoveredComputer>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _NearbySheet(),
  );
  if (selected == null || !context.mounted) return;
  final address = selected.bestAddress;
  if (address == null) {
    showSnack(
      context,
      'This computer has no usable network address.',
      error: true,
    );
    return;
  }
  await showManualConnection(
    context,
    ref,
    initialHost: address,
    initialPort: selected.port,
    hintName: selected.name,
  );
}

class _NearbySheet extends StatefulWidget {
  const _NearbySheet();

  @override
  State<_NearbySheet> createState() => _NearbySheetState();
}

class _NearbySheetState extends State<_NearbySheet> {
  static const MethodChannel _native = MethodChannel('zeniq/native');
  bool _loading = true;
  List<DiscoveredComputer> _results = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _discover();
  }

  Future<void> _discover() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _native.invokeMethod('acquireMulticastLock');
    } catch (_) {}
    try {
      final found = await DiscoveryService().discover(
        timeout: const Duration(seconds: 4),
      );
      if (!mounted) return;
      setState(() {
        _results = found;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not search the network.';
        _loading = false;
      });
    } finally {
      try {
        await _native.invokeMethod('releaseMulticastLock');
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.outline,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Nearby computers',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'On the computer, open Connection > Pair new device. Then pick it from this list.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          if (_loading) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: ZeniqSkeletonList(rows: 2),
            ),
            const SizedBox(height: 6),
            const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: Text(
                'Searching this network...',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 8),
          ] else if (_error != null)
            ZeniqErrorState(
              compact: true,
              title: 'Search failed',
              message: _error!,
              onRetry: _discover,
            )
          else if (_results.isEmpty)
            Column(
              children: [
                ZeniqEmptyState(
                  compact: true,
                  icon: Icons.wifi_find_rounded,
                  title: 'No computers found',
                  message:
                      'Make sure the computer is sharing, both devices use the same Wi-Fi, and the pairing window is open.\n\nSome routers block device discovery. Use Scan QR Code instead.',
                  actionLabel: 'Search again',
                  onAction: _discover,
                ),
              ],
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _results.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final c = _results[i];
                  return ZeniqCard(
                    padding: const EdgeInsets.all(14),
                    onTap: () => Navigator.of(context).pop(c),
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
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${c.bestAddress ?? c.host} · port ${c.port}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  );
                },
              ),
            ),
          if (_results.isNotEmpty) ...[
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: _discover,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Search again'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Manual connection: host, port, 6 digit code and identity confirmation.
Future<void> showManualConnection(
  BuildContext context,
  WidgetRef ref, {
  String? initialHost,
  int? initialPort,
  String? hintName,
}) async {
  final request = await showDialog<_ManualRequest>(
    context: context,
    builder: (_) => _ManualConnectDialog(
      initialHost: initialHost,
      initialPort: initialPort,
      hintName: hintName,
    ),
  );
  if (request == null || !context.mounted) return;
  final services = ref.read(appServicesProvider);
  await runPairing(
    context,
    ref,
    hint: request.probe.name,
    action: () => ref
        .read(connectionProvider.notifier)
        .pairManual(
          target: request.probe,
          code: request.code,
          deviceName: services.deviceName,
          deviceType: services.deviceType,
        ),
  );
}

class _ManualRequest {
  const _ManualRequest(this.probe, this.code);
  final ManualProbe probe;
  final String code;
}

class _ManualConnectDialog extends ConsumerStatefulWidget {
  const _ManualConnectDialog({
    this.initialHost,
    this.initialPort,
    this.hintName,
  });

  final String? initialHost;
  final int? initialPort;
  final String? hintName;

  @override
  ConsumerState<_ManualConnectDialog> createState() =>
      _ManualConnectDialogState();
}

class _ManualConnectDialogState extends ConsumerState<_ManualConnectDialog> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  final TextEditingController _code = TextEditingController();
  ManualProbe? _probe;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(text: widget.initialHost ?? '');
    _port = TextEditingController(
      text: '${widget.initialPort ?? ZeniqProtocol.defaultPort}',
    );
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _code.dispose();
    super.dispose();
  }

  String _cleanHost(String raw) {
    var value = raw.trim();
    value = value.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    final slash = value.indexOf('/');
    if (slash >= 0) value = value.substring(0, slash);
    if (value.startsWith('[') && value.endsWith(']')) {
      value = value.substring(1, value.length - 1);
    }
    return value;
  }

  Future<void> _verify() async {
    final host = _cleanHost(_host.text);
    final port = int.tryParse(_port.text.trim());
    final code = _code.text.trim();
    if (host.isEmpty || host.contains(' ')) {
      setState(() => _error = 'Enter the computer IP address or host name.');
      return;
    }
    if (port == null || port < 1 || port > 65535) {
      setState(() => _error = 'Enter a port number between 1 and 65535.');
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(
        () => _error = 'Enter the 6 digit pairing code shown on the computer.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final probe = await ref
          .read(connectionProvider.notifier)
          .probeManual(host: host, port: port);
      if (!mounted) return;
      setState(() => _probe = probe);
    } on ZeniqException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(
        () =>
            _error = 'Could not reach a ZENIQ Drive computer at this address.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final probe = _probe;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.keyboard_rounded),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      probe == null
                          ? 'Manual connection'
                          : 'Confirm this computer',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (probe == null) ...[
                if (widget.hintName != null) ...[
                  Text(
                    'Nearby computer: ${widget.hintName}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _host,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Computer IP address or host name',
                    hintText: '192.168.1.20',
                    prefixIcon: Icon(Icons.computer_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _port,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Port',
                    hintText: '47821',
                    prefixIcon: Icon(Icons.lan_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _code,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onSubmitted: (_) => _verify(),
                  decoration: const InputDecoration(
                    labelText: '6 digit pairing code',
                    hintText: '123456',
                    counterText: '',
                    prefixIcon: Icon(Icons.pin_rounded),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Find the IP address, port and code in the ZENIQ Drive window on the computer under Connection > Pair new device. Works on the same Wi-Fi or over Tailscale.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        probe.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${probe.host}:${probe.port}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Certificate fingerprint (SHA-256)',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        formatFingerprint(probe.fingerprint),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'The pairing code is sent only after you confirm. If this computer name or fingerprint is not what you expect, cancel and check the address.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: scheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurface, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            if (probe == null) {
                              Navigator.of(context).pop();
                            } else {
                              setState(() {
                                _probe = null;
                                _error = null;
                              });
                            }
                          },
                    child: Text(probe == null ? 'Cancel' : 'Back'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : probe == null
                        ? _verify
                        : () => Navigator.of(
                            context,
                          ).pop(_ManualRequest(probe, _code.text.trim())),
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : Text(
                            probe == null
                                ? 'Verify computer'
                                : 'This is my computer',
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
