import 'package:zeniq_shared_core/shared_core.dart';

/// Persisted device row including the hashed long-lived token.
class DeviceRecord {
  const DeviceRecord({required this.device, required this.tokenHash});

  final PairedDevice device;

  /// Hex SHA-256 of the token secret. The token itself is never stored.
  final String tokenHash;

  DeviceRecord copyWith({PairedDevice? device, String? tokenHash}) =>
      DeviceRecord(
        device: device ?? this.device,
        tokenHash: tokenHash ?? this.tokenHash,
      );
}

/// Persistence boundary for paired devices. The Windows app implements this
/// with SQLite; tests use [InMemoryDeviceStore].
abstract class DeviceStore {
  Future<void> upsert(DeviceRecord record);
  Future<DeviceRecord?> findById(String id);
  Future<List<DeviceRecord>> list();
  Future<void> setRevoked(String id, bool revoked);
  Future<void> remove(String id);
  Future<void> removeAll();
  Future<void> updateLastConnected(
    String id, {
    required DateTime time,
    String? ipAddress,
  });
  Future<void> updatePermissions(String id, PermissionSet permissions);
  Future<void> updateName(String id, String name);
}
