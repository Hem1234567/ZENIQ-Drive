/// Direction of a transfer as seen from the computer.
enum TransferDirection {
  download('download'), // computer -> phone
  upload('upload'); // phone -> computer

  const TransferDirection(this.wire);
  final String wire;

  static TransferDirection fromWire(String? w) =>
      w == 'upload' ? TransferDirection.upload : TransferDirection.download;
}

enum TransferStatus {
  queued('queued'),
  running('running'),
  paused('paused'),
  completed('completed'),
  failed('failed'),
  cancelled('cancelled');

  const TransferStatus(this.wire);
  final String wire;

  bool get isActive => this == queued || this == running || this == paused;

  static TransferStatus fromWire(String? w) {
    for (final s in TransferStatus.values) {
      if (s.wire == w) return s;
    }
    return TransferStatus.failed;
  }
}

/// Snapshot of one download or upload.
class TransferSnapshot {
  const TransferSnapshot({
    required this.id,
    required this.name,
    required this.remotePath,
    required this.direction,
    required this.status,
    required this.totalBytes,
    required this.transferredBytes,
    required this.speedBytesPerSecond,
    this.deviceId,
    this.deviceName,
    this.error,
    this.startedAt,
    this.finishedAt,
  });

  final String id;
  final String name;
  final String remotePath;
  final TransferDirection direction;
  final TransferStatus status;
  final int totalBytes;
  final int transferredBytes;
  final double speedBytesPerSecond;
  final String? deviceId;
  final String? deviceName;
  final String? error;
  final DateTime? startedAt;
  final DateTime? finishedAt;

  double get progress {
    if (totalBytes <= 0) return 0;
    return (transferredBytes / totalBytes).clamp(0.0, 1.0);
  }

  /// Estimated seconds remaining, or null when it cannot be estimated.
  int? get etaSeconds {
    if (speedBytesPerSecond <= 0 || totalBytes <= 0) return null;
    final remaining = totalBytes - transferredBytes;
    if (remaining <= 0) return 0;
    return (remaining / speedBytesPerSecond).ceil();
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'remotePath': remotePath,
    'direction': direction.wire,
    'status': status.wire,
    'totalBytes': totalBytes,
    'transferredBytes': transferredBytes,
    'speedBytesPerSecond': speedBytesPerSecond,
    if (deviceId != null) 'deviceId': deviceId,
    if (deviceName != null) 'deviceName': deviceName,
    if (error != null) 'error': error,
    if (startedAt != null) 'startedAt': startedAt!.toUtc().toIso8601String(),
    if (finishedAt != null) 'finishedAt': finishedAt!.toUtc().toIso8601String(),
  };

  factory TransferSnapshot.fromJson(Map<String, dynamic> json) =>
      TransferSnapshot(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        remotePath: (json['remotePath'] as String?) ?? '',
        direction: TransferDirection.fromWire(json['direction'] as String?),
        status: TransferStatus.fromWire(json['status'] as String?),
        totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
        transferredBytes: (json['transferredBytes'] as num?)?.toInt() ?? 0,
        speedBytesPerSecond:
            (json['speedBytesPerSecond'] as num?)?.toDouble() ?? 0,
        deviceId: json['deviceId'] as String?,
        deviceName: json['deviceName'] as String?,
        error: json['error'] as String?,
        startedAt: DateTime.tryParse((json['startedAt'] as String?) ?? ''),
        finishedAt: DateTime.tryParse((json['finishedAt'] as String?) ?? ''),
      );

  TransferSnapshot copyWith({
    TransferStatus? status,
    int? totalBytes,
    int? transferredBytes,
    double? speedBytesPerSecond,
    String? error,
    DateTime? finishedAt,
  }) {
    return TransferSnapshot(
      id: id,
      name: name,
      remotePath: remotePath,
      direction: direction,
      status: status ?? this.status,
      totalBytes: totalBytes ?? this.totalBytes,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      speedBytesPerSecond: speedBytesPerSecond ?? this.speedBytesPerSecond,
      deviceId: deviceId,
      deviceName: deviceName,
      error: error ?? this.error,
      startedAt: startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
    );
  }
}
