import 'dart:convert';

/// A computer the user paired with and trusts.
class TrustedComputer {
  const TrustedComputer({
    required this.serverId,
    required this.name,
    required this.host,
    required this.port,
    required this.fingerprint,
    this.lastConnectedAt,
    this.lastFolder,
  });

  final String serverId;
  final String name;
  final String host;
  final int port;
  final String fingerprint;
  final DateTime? lastConnectedAt;
  final String? lastFolder;

  TrustedComputer copyWith({
    String? name,
    String? host,
    int? port,
    String? fingerprint,
    DateTime? lastConnectedAt,
    String? lastFolder,
  }) {
    return TrustedComputer(
      serverId: serverId,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      fingerprint: fingerprint ?? this.fingerprint,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
      lastFolder: lastFolder ?? this.lastFolder,
    );
  }

  Map<String, dynamic> toJson() => {
    'serverId': serverId,
    'name': name,
    'host': host,
    'port': port,
    'fingerprint': fingerprint,
    'lastConnectedAt': lastConnectedAt?.toUtc().toIso8601String(),
    'lastFolder': lastFolder,
  };

  factory TrustedComputer.fromJson(Map<String, dynamic> json) =>
      TrustedComputer(
        serverId: (json['serverId'] as String?) ?? '',
        name: (json['name'] as String?) ?? 'Computer',
        host: (json['host'] as String?) ?? '',
        port: (json['port'] as num?)?.toInt() ?? 47821,
        fingerprint: (json['fingerprint'] as String?) ?? '',
        lastConnectedAt: DateTime.tryParse(
          (json['lastConnectedAt'] as String?) ?? '',
        ),
        lastFolder: json['lastFolder'] as String?,
      );

  String get addressLabel => '$host:$port';
}

/// App preferences stored on the device.
class AppSettings {
  const AppSettings({
    this.themeMode = 'system',
    this.autoReconnect = true,
    this.wifiOnly = false,
    this.mobileData = true,
    this.downloadLocation = 'app',
  });

  /// system, light or dark.
  final String themeMode;
  final bool autoReconnect;

  /// When true, transfers only run on Wi-Fi or Ethernet.
  final bool wifiOnly;

  /// Allows connections over mobile data.
  final bool mobileData;

  /// 'app' for app storage, or an absolute folder path.
  final String downloadLocation;

  AppSettings copyWith({
    String? themeMode,
    bool? autoReconnect,
    bool? wifiOnly,
    bool? mobileData,
    String? downloadLocation,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      autoReconnect: autoReconnect ?? this.autoReconnect,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      mobileData: mobileData ?? this.mobileData,
      downloadLocation: downloadLocation ?? this.downloadLocation,
    );
  }

  Map<String, dynamic> toJson() => {
    'themeMode': themeMode,
    'autoReconnect': autoReconnect,
    'wifiOnly': wifiOnly,
    'mobileData': mobileData,
    'downloadLocation': downloadLocation,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    themeMode: (json['themeMode'] as String?) ?? 'system',
    autoReconnect: json['autoReconnect'] as bool? ?? true,
    wifiOnly: json['wifiOnly'] as bool? ?? false,
    mobileData: json['mobileData'] as bool? ?? true,
    downloadLocation: (json['downloadLocation'] as String?) ?? 'app',
  );

  String encode() => jsonEncode(toJson());
  static AppSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return const AppSettings();
    try {
      return AppSettings.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const AppSettings();
    }
  }
}

enum DownloadStatus { queued, running, paused, completed, failed, cancelled }

enum UploadStatus { queued, running, completed, failed, cancelled }

/// One download. Completed downloads are also the offline copies.
class DownloadTask {
  DownloadTask({
    required this.id,
    required this.serverId,
    required this.remotePath,
    required this.name,
    required this.localPath,
    required this.totalBytes,
    this.receivedBytes = 0,
    this.status = DownloadStatus.queued,
    this.error,
    this.speedBytesPerSecond = 0,
    required this.createdAt,
    this.updatedAt,
    this.isOffline = true,
    this.sha256,
    this.etag,
    this.serverModified,
    this.completedAt,
    this.savedPath,
  });

  final String id;
  final String serverId;
  final String remotePath;
  final String name;
  final String localPath;
  int totalBytes;
  int receivedBytes;
  DownloadStatus status;
  String? error;
  double speedBytesPerSecond;
  final DateTime createdAt;
  DateTime? updatedAt;
  bool isOffline;
  String? sha256;
  String? etag;
  DateTime? serverModified;
  DateTime? completedAt;

  /// Visible phone path in Downloads/ZENIQ Drive after the file is exported.
  String? savedPath;

  String get partPath => '$localPath.part';

  double get progress {
    if (totalBytes <= 0) {
      return status == DownloadStatus.completed ? 1 : 0;
    }
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  int? get etaSeconds {
    if (speedBytesPerSecond <= 0 || totalBytes <= 0) return null;
    final remaining = totalBytes - receivedBytes;
    if (remaining <= 0) return 0;
    return (remaining / speedBytesPerSecond).ceil();
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'serverId': serverId,
    'remotePath': remotePath,
    'name': name,
    'localPath': localPath,
    'totalBytes': totalBytes,
    'receivedBytes': receivedBytes,
    'status': status.name,
    'error': error,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'isOffline': isOffline,
    'sha256': sha256,
    'etag': etag,
    'serverModified': serverModified?.toUtc().toIso8601String(),
    'completedAt': completedAt?.toUtc().toIso8601String(),
    'savedPath': savedPath,
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final status = DownloadStatus.values.firstWhere(
      (s) => s.name == json['status'],
      orElse: () => DownloadStatus.paused,
    );
    return DownloadTask(
      id: (json['id'] as String?) ?? '',
      serverId: (json['serverId'] as String?) ?? '',
      remotePath: (json['remotePath'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      localPath: (json['localPath'] as String?) ?? '',
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      receivedBytes: (json['receivedBytes'] as num?)?.toInt() ?? 0,
      // Anything that was active when the app closed becomes paused.
      status:
          status == DownloadStatus.running || status == DownloadStatus.queued
          ? DownloadStatus.paused
          : status,
      error: json['error'] as String?,
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? ''),
      isOffline: json['isOffline'] as bool? ?? true,
      sha256: json['sha256'] as String?,
      etag: json['etag'] as String?,
      serverModified: DateTime.tryParse(
        (json['serverModified'] as String?) ?? '',
      ),
      completedAt: DateTime.tryParse((json['completedAt'] as String?) ?? ''),
      savedPath: json['savedPath'] as String?,
    );
  }
}

/// One upload in progress or finished during this session.
class UploadTask {
  UploadTask({
    required this.id,
    required this.serverId,
    required this.remotePath,
    required this.name,
    required this.localPath,
    required this.size,
    this.sent = 0,
    this.status = UploadStatus.queued,
    this.error,
    this.speedBytesPerSecond = 0,
  });

  final String id;
  final String serverId;
  String remotePath;
  final String name;
  final String localPath;
  final int size;
  int sent;
  UploadStatus status;
  String? error;
  double speedBytesPerSecond;

  double get progress => size <= 0 ? 0 : (sent / size).clamp(0.0, 1.0);
  bool get isActive =>
      status == UploadStatus.queued || status == UploadStatus.running;
}
