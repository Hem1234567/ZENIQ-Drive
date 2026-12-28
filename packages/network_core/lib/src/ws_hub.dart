import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

/// Keeps track of authenticated WebSocket connections per device.
class WebSocketHub {
  final Map<String, Set<WebSocketChannel>> _channels = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  Stream<void> get onChange => _changes.stream;

  int get connectionCount =>
      _channels.values.fold(0, (sum, set) => sum + set.length);

  Set<String> get connectedDeviceIds => _channels.entries
      .where((e) => e.value.isNotEmpty)
      .map((e) => e.key)
      .toSet();

  bool isConnected(String deviceId) =>
      (_channels[deviceId]?.isNotEmpty ?? false);

  void add(String deviceId, WebSocketChannel channel) {
    _channels.putIfAbsent(deviceId, () => {}).add(channel);
    _emitChange();
  }

  void remove(String deviceId, WebSocketChannel channel) {
    final set = _channels[deviceId];
    if (set == null) return;
    final removed = set.remove(channel);
    if (set.isEmpty) _channels.remove(deviceId);
    if (removed) _emitChange();
  }

  /// Sends a JSON message to all connections of one device.
  void sendToDevice(String deviceId, Map<String, dynamic> message) {
    final set = _channels[deviceId];
    if (set == null) return;
    final text = jsonEncode(message);
    for (final channel in set.toList()) {
      try {
        channel.sink.add(text);
      } catch (_) {
        // The connection is going away; the stream done handler cleans up.
      }
    }
  }

  /// Sends a JSON message to every connected device.
  void broadcast(Map<String, dynamic> message) {
    if (_channels.isEmpty) return;
    final text = jsonEncode(message);
    for (final set in _channels.values) {
      for (final channel in set.toList()) {
        try {
          channel.sink.add(text);
        } catch (_) {
          // Ignore broken connections.
        }
      }
    }
  }

  /// Sends an optional final message and closes every connection of a device.
  Future<void> disconnectDevice(
    String deviceId, {
    Map<String, dynamic>? finalMessage,
    int closeCode = 4001,
    String closeReason = 'revoked',
  }) async {
    final set = _channels.remove(deviceId);
    if (set == null || set.isEmpty) return;
    final text = finalMessage == null ? null : jsonEncode(finalMessage);
    for (final channel in set.toList()) {
      try {
        if (text != null) channel.sink.add(text);
      } catch (_) {}
      try {
        await channel.sink.close(closeCode, closeReason);
      } catch (_) {}
    }
    _emitChange();
  }

  /// Closes all connections (server stop).
  Future<void> closeAll() async {
    final all = _channels.values.expand((s) => s.toList()).toList();
    _channels.clear();
    for (final channel in all) {
      try {
        await channel.sink.close(1000, 'server stopped');
      } catch (_) {}
    }
    _emitChange();
  }

  void _emitChange() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() async {
    await closeAll();
    await _changes.close();
  }
}
