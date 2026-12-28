import 'package:zeniq_shared_core/shared_core.dart';

import 'device_store.dart';

/// In-memory [DeviceStore]. Used by tests and non-persistent scenarios.
class InMemoryDeviceStore implements DeviceStore {
  final Map<String, DeviceRecord> _records = {};

  @override
  Future<void> upsert(DeviceRecord record) async {
    _records[record.device.id] = record;
  }

  @override
  Future<DeviceRecord?> findById(String id) async => _records[id];

  @override
  Future<List<DeviceRecord>> list() async => _records.values.toList();

  @override
  Future<void> setRevoked(String id, bool revoked) async {
    final r = _records[id];
    if (r == null) return;
    _records[id] = r.copyWith(device: r.device.copyWith(revoked: revoked));
  }

  @override
  Future<void> remove(String id) async {
    _records.remove(id);
  }

  @override
  Future<void> removeAll() async {
    _records.clear();
  }

  @override
  Future<void> updateLastConnected(
    String id, {
    required DateTime time,
    String? ipAddress,
  }) async {
    final r = _records[id];
    if (r == null) return;
    _records[id] = r.copyWith(
      device: r.device.copyWith(lastConnectedAt: time, ipAddress: ipAddress),
    );
  }

  @override
  Future<void> updatePermissions(String id, PermissionSet permissions) async {
    final r = _records[id];
    if (r == null) return;
    _records[id] = r.copyWith(
      device: r.device.copyWith(permissions: permissions),
    );
  }

  @override
  Future<void> updateName(String id, String name) async {
    final r = _records[id];
    if (r == null) return;
    _records[id] = r.copyWith(device: r.device.copyWith(name: name));
  }
}
