import 'permissions.dart';

/// A device that completed pairing with this computer.
class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.name,
    required this.deviceType,
    required this.platform,
    required this.pairedAt,
    required this.permissions,
    this.ipAddress,
    this.lastConnectedAt,
    this.revoked = false,
    this.connected = false,
    this.activeTransfers = 0,
  });

  final String id;
  final String name;

  /// phone, tablet or computer.
  final String deviceType;

  /// android, windows, linux, macos, other.
  final String platform;
  final String? ipAddress;
  final DateTime pairedAt;
  final DateTime? lastConnectedAt;
  final PermissionSet permissions;
  final bool revoked;
  final bool connected;
  final int activeTransfers;

  bool get isOnline => connected && !revoked;

  String get displayType => switch (deviceType) {
    'tablet' => 'Tablet',
    'computer' => 'Computer',
    'phone' => 'Phone',
    _ => 'Device',
  };

  PairedDevice copyWith({
    String? name,
    String? ipAddress,
    DateTime? lastConnectedAt,
    PermissionSet? permissions,
    bool? revoked,
    bool? connected,
    int? activeTransfers,
  }) {
    return PairedDevice(
      id: id,
      name: name ?? this.name,
      deviceType: deviceType,
      platform: platform,
      ipAddress: ipAddress ?? this.ipAddress,
      pairedAt: pairedAt,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
      permissions: permissions ?? this.permissions,
      revoked: revoked ?? this.revoked,
      connected: connected ?? this.connected,
      activeTransfers: activeTransfers ?? this.activeTransfers,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'deviceType': deviceType,
    'platform': platform,
    'ipAddress': ipAddress,
    'pairedAt': pairedAt.toUtc().toIso8601String(),
    'lastConnectedAt': lastConnectedAt?.toUtc().toIso8601String(),
    'permissions': permissions.toJson(),
    'revoked': revoked,
    'connected': connected,
    'activeTransfers': activeTransfers,
  };

  factory PairedDevice.fromJson(Map<String, dynamic> json) {
    return PairedDevice(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Unknown device',
      deviceType: (json['deviceType'] as String?) ?? 'phone',
      platform: (json['platform'] as String?) ?? 'unknown',
      ipAddress: json['ipAddress'] as String?,
      pairedAt:
          DateTime.tryParse((json['pairedAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastConnectedAt: DateTime.tryParse(
        (json['lastConnectedAt'] as String?) ?? '',
      ),
      permissions: PermissionSet.fromJson(json['permissions']),
      revoked: json['revoked'] as bool? ?? false,
      connected: json['connected'] as bool? ?? false,
      activeTransfers: (json['activeTransfers'] as num?)?.toInt() ?? 0,
    );
  }
}

/// A device that scanned the pairing QR code and waits for approval.
class PendingPairRequest {
  const PendingPairRequest({
    required this.id,
    required this.deviceName,
    required this.deviceType,
    required this.platform,
    required this.ipAddress,
    required this.requestedAt,
    required this.expiresAt,
  });

  final String id;
  final String deviceName;
  final String deviceType;
  final String platform;
  final String ipAddress;
  final DateTime requestedAt;
  final DateTime expiresAt;

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);
}
