import 'dart:async';
import 'dart:io';

import 'mdns_codec.dart';

/// A computer found on the local network.
class DiscoveredComputer {
  const DiscoveredComputer({
    required this.deviceId,
    required this.name,
    required this.host,
    required this.port,
    required this.addresses,
    required this.fingerprint,
    required this.version,
  });

  final String deviceId;
  final String name;
  final String host;
  final int port;
  final List<String> addresses;
  final String fingerprint;
  final String version;

  /// Preferred address to connect to.
  String? get bestAddress {
    if (addresses.isEmpty) return null;
    for (final a in addresses) {
      if (!a.startsWith('169.254.')) return a;
    }
    return addresses.first;
  }
}

/// Discovers ZENIQ Drive computers on the local network using mDNS.
class DiscoveryService {
  DiscoveryService({this.onLog});

  final void Function(String message)? onLog;

  /// Sends PTR queries and collects responses for [timeout].
  ///
  /// [unicastTarget] is only used by tests to avoid multicast on CI.
  Future<List<DiscoveredComputer>> discover({
    Duration timeout = const Duration(seconds: 3),
    String? excludeDeviceId,
    InternetAddress? unicastTarget,
    int unicastPort = 5353,
  }) async {
    RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (e) {
      onLog?.call('Discovery socket failed: $e');
      return const [];
    }
    socket.broadcastEnabled = true;

    final services = <String, MdnsService>{};
    final collector = _Collector();
    final sub = socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        try {
          datagram = socket.receive();
        } catch (_) {
          return;
        }
        if (datagram == null) return;
        for (final service in MdnsCodec.decodeServices(datagram.data)) {
          final merged = collector.add(service, datagram.address.address);
          services[merged.deviceId] = merged;
        }
      },
      onError: (Object e) => onLog?.call('Discovery socket error: $e'),
      cancelOnError: false,
    );

    final query = MdnsCodec.encodeQuery(kZeniqServiceFqdn);
    void send() {
      try {
        if (unicastTarget != null) {
          socket.send(query, unicastTarget, unicastPort);
        } else {
          socket.send(query, InternetAddress('224.0.0.251'), 5353);
        }
      } catch (_) {
        // Multicast can fail on networks without it. QR and manual pairing
        // remain available.
      }
    }

    send();
    final resend1 = Timer(const Duration(milliseconds: 600), send);
    final resend2 = Timer(const Duration(milliseconds: 1400), send);
    await Future<void>.delayed(timeout);
    resend1.cancel();
    resend2.cancel();
    await sub.cancel();
    socket.close();

    final result = <DiscoveredComputer>[];
    for (final s in services.values) {
      if (excludeDeviceId != null && s.deviceId == excludeDeviceId) continue;
      if (s.addresses.isEmpty) continue;
      if (s.name.isEmpty || s.fingerprint.length != 64) continue;
      var addresses = s.addresses;
      if (unicastTarget != null && !addresses.contains(unicastTarget.address)) {
        addresses = [unicastTarget.address, ...addresses];
      }
      result.add(
        DiscoveredComputer(
          deviceId: s.deviceId,
          name: s.name,
          host: s.host,
          port: s.port,
          addresses: addresses,
          fingerprint: s.fingerprint,
          version: s.version,
        ),
      );
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }
}

class _Collector {
  final Map<String, MdnsService> _byId = {};

  MdnsService add(MdnsService service, String sourceAddress) {
    final existing = _byId[service.deviceId];
    if (existing == null) {
      final addresses = <String>{...service.addresses};
      if (service.addresses.isEmpty) addresses.add(sourceAddress);
      final merged = MdnsService(
        deviceId: service.deviceId,
        name: service.name,
        host: service.host,
        port: service.port,
        addresses: addresses.toList(),
        fingerprint: service.fingerprint,
        version: service.version,
      );
      _byId[service.deviceId] = merged;
      return merged;
    }
    final addresses = <String>{...existing.addresses, ...service.addresses};
    if (addresses.isEmpty) addresses.add(sourceAddress);
    final merged = MdnsService(
      deviceId: existing.deviceId,
      name: service.name.isEmpty ? existing.name : service.name,
      host: service.host.isEmpty ? existing.host : service.host,
      port: service.port != 0 ? service.port : existing.port,
      addresses: addresses.toList(),
      fingerprint: service.fingerprint,
      version: service.version,
    );
    _byId[service.deviceId] = merged;
    return merged;
  }
}
