import 'permissions.dart';

/// Public server identity returned by `GET /api/v1/info`.
class ServerInfo {
  const ServerInfo({
    required this.serverId,
    required this.name,
    required this.platform,
    required this.fingerprint,
    required this.apiVersion,
    required this.serverVersion,
    required this.sharedFolderName,
    required this.uploadsEnabled,
    this.pairedDeviceId,
    this.permissions,
    this.revision = 0,
  });

  final String serverId;
  final String name;
  final String platform;
  final String fingerprint;
  final String apiVersion;
  final String serverVersion;
  final String sharedFolderName;
  final bool uploadsEnabled;

  /// Filled in for authenticated callers only.
  final String? pairedDeviceId;
  final PermissionSet? permissions;
  final int revision;

  Map<String, dynamic> toJson() => {
    'serverId': serverId,
    'name': name,
    'platform': platform,
    'fingerprint': fingerprint,
    'apiVersion': apiVersion,
    'serverVersion': serverVersion,
    'sharedFolderName': sharedFolderName,
    'uploadsEnabled': uploadsEnabled,
    if (pairedDeviceId != null) 'pairedDeviceId': pairedDeviceId,
    if (permissions != null) 'permissions': permissions!.toJson(),
    'revision': revision,
  };

  factory ServerInfo.fromJson(Map<String, dynamic> json) => ServerInfo(
    serverId: (json['serverId'] as String?) ?? '',
    name: (json['name'] as String?) ?? 'Computer',
    platform: (json['platform'] as String?) ?? 'windows',
    fingerprint: (json['fingerprint'] as String?) ?? '',
    apiVersion: (json['apiVersion'] as String?) ?? 'v1',
    serverVersion: (json['serverVersion'] as String?) ?? '',
    sharedFolderName: (json['sharedFolderName'] as String?) ?? '',
    uploadsEnabled: json['uploadsEnabled'] as bool? ?? false,
    pairedDeviceId: json['pairedDeviceId'] as String?,
    permissions: json['permissions'] is List
        ? PermissionSet.fromJson(json['permissions'])
        : null,
    revision: (json['revision'] as num?)?.toInt() ?? 0,
  );
}

/// Metadata about the currently shared folder.
class FolderInfo {
  const FolderInfo({
    required this.name,
    required this.available,
    required this.fileCount,
    required this.folderCount,
    required this.totalSize,
    required this.revision,
    this.error,
  });

  final String name;
  final bool available;
  final int fileCount;
  final int folderCount;
  final int totalSize;
  final int revision;
  final String? error;

  Map<String, dynamic> toJson() => {
    'name': name,
    'available': available,
    'fileCount': fileCount,
    'folderCount': folderCount,
    'totalSize': totalSize,
    'revision': revision,
    if (error != null) 'error': error,
  };

  factory FolderInfo.fromJson(Map<String, dynamic> json) => FolderInfo(
    name: (json['name'] as String?) ?? '',
    available: json['available'] as bool? ?? false,
    fileCount: (json['fileCount'] as num?)?.toInt() ?? 0,
    folderCount: (json['folderCount'] as num?)?.toInt() ?? 0,
    totalSize: (json['totalSize'] as num?)?.toInt() ?? 0,
    revision: (json['revision'] as num?)?.toInt() ?? 0,
    error: json['error'] as String?,
  );
}

/// A page of directory listing results.
class DirectoryListing {
  const DirectoryListing({
    required this.path,
    required this.entries,
    required this.total,
    required this.offset,
    required this.limit,
    required this.revision,
    required this.folderAvailable,
  });

  final String path;
  final List<dynamic> entries;
  final int total;
  final int offset;
  final int limit;
  final int revision;
  final bool folderAvailable;
}
