import 'dart:io';

/// One IPv4 address on this machine, classified for selection.
class NetworkEndpoint {
  const NetworkEndpoint({
    required this.interfaceName,
    required this.address,
    required this.isLoopback,
    required this.isTailscale,
    required this.isPrivateLan,
  });

  final String interfaceName;
  final String address;
  final bool isLoopback;
  final bool isTailscale;
  final bool isPrivateLan;

  String get label {
    if (isTailscale) return 'Tailscale ($address)';
    if (isPrivateLan) return 'Wi-Fi / LAN ($address)';
    if (isLoopback) return 'This device only ($address)';
    return '$interfaceName ($address)';
  }
}

/// Detects usable network addresses, including Tailscale interfaces.
///
/// Tailscale assigns addresses in the 100.64.0.0/10 range. Detecting that
/// range needs no Tailscale installation and no extra permissions.
class NetworkEndpoints {
  NetworkEndpoints._();

  static const String _lanLabel = 'lan';

  static bool isTailscaleAddress(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final first = int.tryParse(parts[0]);
    final second = int.tryParse(parts[1]);
    if (first != 100 || second == null) return false;
    return second >= 64 && second <= 127;
  }

  static bool isPrivateLanAddress(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final first = int.tryParse(parts[0]);
    final second = int.tryParse(parts[1]);
    if (first == null || second == null) return false;
    if (first == 10) return true;
    if (first == 192 && second == 168) return true;
    if (first == 172 && second >= 16 && second <= 31) return true;
    return false;
  }

  static bool isLinkLocal(String ip) => ip.startsWith('169.254.');

  /// Lists IPv4 endpoints, best candidates first.
  static Future<List<NetworkEndpoint>> list() async {
    final result = <NetworkEndpoint>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: true,
      );
      for (final iface in interfaces) {
        for (final address in iface.addresses) {
          final ip = address.address;
          result.add(
            NetworkEndpoint(
              interfaceName: iface.name,
              address: ip,
              isLoopback: address.isLoopback,
              isTailscale: isTailscaleAddress(ip),
              isPrivateLan: isPrivateLanAddress(ip),
            ),
          );
        }
      }
    } catch (_) {
      // Return what we have; callers handle an empty list.
    }
    int score(NetworkEndpoint e) {
      if (e.isLoopback) return 4;
      if (isLinkLocal(e.address)) return 3;
      if (e.isPrivateLan) return 0;
      if (e.isTailscale) return 1;
      return 2;
    }

    result.sort((a, b) {
      final s = score(a).compareTo(score(b));
      if (s != 0) return s;
      return a.address.compareTo(b.address);
    });
    return result;
  }

  /// Best address for QR pairing. Prefers the local Wi-Fi/LAN address,
  /// then Tailscale, then anything else except loopback and link-local.
  static Future<NetworkEndpoint?> preferred() async {
    final all = await list();
    for (final e in all) {
      if (!e.isLoopback && !isLinkLocal(e.address) && e.isPrivateLan) return e;
    }
    for (final e in all) {
      if (e.isTailscale) return e;
    }
    for (final e in all) {
      if (!e.isLoopback && !isLinkLocal(e.address)) return e;
    }
    return all.isEmpty ? null : all.first;
  }

  /// Addresses to announce over mDNS and bind the server for.
  static Future<List<String>> localAddresses() async {
    final all = await list();
    final out = <String>[];
    for (final e in all) {
      if (e.isLoopback || isLinkLocal(e.address)) continue;
      out.add(e.address);
    }
    return out;
  }

  static Future<List<NetworkEndpoint>> tailscaleEndpoints() async {
    final all = await list();
    return all.where((e) => e.isTailscale).toList();
  }

  static Future<bool> hasTailscale() async =>
      (await tailscaleEndpoints()).isNotEmpty;

  static String get lanKey => _lanLabel;
}
