/// Kinds of changes the server reports to connected clients.
enum FileChangeType {
  created('created'),
  modified('modified'),
  deleted('deleted'),
  renamed('renamed'),
  moved('moved'),
  folderCreated('folder_created'),
  folderDeleted('folder_deleted'),
  folderMoved('folder_moved'),
  folderRenamed('folder_renamed'),
  resync('resync');

  const FileChangeType(this.wire);
  final String wire;

  bool get isDirectoryEvent =>
      this == folderCreated ||
      this == folderDeleted ||
      this == folderMoved ||
      this == folderRenamed;

  static FileChangeType? fromWire(String? wire) {
    for (final t in FileChangeType.values) {
      if (t.wire == wire) return t;
    }
    return null;
  }
}

/// A single filesystem change event. Paths are relative and POSIX-style.
class FileChangeEvent {
  const FileChangeEvent({
    required this.type,
    required this.path,
    this.oldPath,
    this.isDirectory = false,
    required this.time,
    this.revision,
  });

  final FileChangeType type;
  final String path;
  final String? oldPath;
  final bool isDirectory;
  final DateTime time;
  final int? revision;

  Map<String, dynamic> toJson() => {
    'type': type.wire,
    'path': path,
    if (oldPath != null) 'oldPath': oldPath,
    'isDirectory': isDirectory,
    'time': time.toUtc().toIso8601String(),
    if (revision != null) 'revision': revision,
  };

  factory FileChangeEvent.fromJson(Map<String, dynamic> json) {
    return FileChangeEvent(
      type:
          FileChangeType.fromWire(json['type'] as String?) ??
          FileChangeType.resync,
      path: (json['path'] as String?) ?? '',
      oldPath: json['oldPath'] as String?,
      isDirectory: json['isDirectory'] as bool? ?? false,
      time:
          DateTime.tryParse((json['time'] as String?) ?? '') ??
          DateTime.now().toUtc(),
      revision: (json['revision'] as num?)?.toInt(),
    );
  }

  @override
  String toString() => 'FileChangeEvent(${type.wire}, $path)';
}

/// Notification that the shared folder itself changed (switch, unavailable).
class FolderChangeNotice {
  const FolderChangeNotice({
    required this.reason,
    required this.folderName,
    required this.available,
    required this.revision,
  });

  /// `switched`, `removed` or `unavailable`.
  final String reason;
  final String folderName;
  final bool available;
  final int revision;

  Map<String, dynamic> toJson() => {
    'reason': reason,
    'folderName': folderName,
    'available': available,
    'revision': revision,
  };

  factory FolderChangeNotice.fromJson(Map<String, dynamic> json) =>
      FolderChangeNotice(
        reason: (json['reason'] as String?) ?? 'switched',
        folderName: (json['folderName'] as String?) ?? '',
        available: json['available'] as bool? ?? true,
        revision: (json['revision'] as num?)?.toInt() ?? 0,
      );
}
