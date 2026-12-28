import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'mdns_codec.dart';

/// Advertises this computer as `_zeniq-drive._tcp.local` over mDNS.
///
/// It joins the mDNS multicast group, answers PTR queries and sends a few
/// unsolicited announcements. When it receives a query with the unicast
/// response bit, or from a non-5353 source port, it replies directly to the
/// sender so Android devices do not need to bind port 5353.
class MdnsAdvertiser {
  MdnsAdvertiser({
    required this.config,
    this.port = 5353,
    this.bindAddress,
    this.onLog,
  });

  MdnsServiceConfig config;
  final int port;

  /// Overrides the bind address. Used by tests to bind loopback.
  final InternetAddress? bindAddress;
  final void Function(String message)? onLog;

  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _sub;
  Timer? _announceTimer;
  bool _running = false;

  bool get isRunning => _running;

  Future<void> start() async {
    if (_running) return;
    final bind = bindAddress ?? InternetAddress.anyIPv4;
    RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(
        bind,
        port,
        reuseAddress: true,
        reusePort: false,
      );
    } catch (e) {
      onLog?.call('mDNS advertiser could not bind port $port: $e');
      return;
    }
    _socket = socket;
    _running = true;
    socket.broadcastEnabled = true;
    if (bindAddress == null) {
      await _joinMulticast(socket);
    }
    _sub = socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        try {
          datagram = socket.receive();
        } catch (_) {
          return;
        }
        if (datagram == null) return;
        _handleDatagram(socket, datagram);
      },
      onError: (Object e) {
        onLog?.call('mDNS advertiser socket error: $e');
      },
      cancelOnError: false,
    );
    _announce();
    _announceTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _announce(),
    );
  }

  Future<void> _joinMulticast(RawDatagramSocket socket) async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        if (iface.addresses.isEmpty) continue;
        try {
          socket.joinMulticast(InternetAddress('224.0.0.251'), iface);
        } catch (_) {
          // Some adapters (VPN, virtual) do not support multicast. Ignore.
        }
      }
    } catch (e) {
      onLog?.call('mDNS multicast join failed: $e');
    }
  }

  void _handleDatagram(RawDatagramSocket socket, Datagram datagram) {
    final questions = MdnsCodec.decodeQuestions(datagram.data);
    if (questions.isEmpty) return;
    final wantsUs = questions.any(
      (q) => q.name == kZeniqServiceFqdn && q.type == 12,
    );
    if (!wantsUs) return;
    final unicast = questions.first.unicastResponse || datagram.port != port;
    final response = MdnsCodec.encodeResponse(config);
    try {
      if (unicast) {
        socket.send(response, datagram.address, datagram.port);
      } else {
        socket.send(response, InternetAddress('224.0.0.251'), port);
      }
    } catch (_) {
      // Sending can fail while the network changes. The next query retries.
    }
  }

  void _announce() {
    final socket = _socket;
    if (socket == null || bindAddress != null) return;
    try {
      socket.send(
        MdnsCodec.encodeResponse(config),
        InternetAddress('224.0.0.251'),
        port,
      );
    } catch (_) {
      // Ignore transient network errors.
    }
  }

  /// Updates the advertised details and sends a fresh announcement.
  void update(MdnsServiceConfig newConfig) {
    config = newConfig;
    _announce();
  }

  Future<void> stop() async {
    _running = false;
    _announceTimer?.cancel();
    _announceTimer = null;
    await _sub?.cancel();
    _sub = null;
    _socket?.close();
    _socket = null;
  }

  /// Builds a response for a raw query. Exposed for tests.
  static Uint8List? responseForQuery(
    Uint8List query,
    MdnsServiceConfig config,
  ) {
    final questions = MdnsCodec.decodeQuestions(query);
    if (!questions.any((q) => q.name == kZeniqServiceFqdn && q.type == 12)) {
      return null;
    }
    return MdnsCodec.encodeResponse(config);
  }
}
