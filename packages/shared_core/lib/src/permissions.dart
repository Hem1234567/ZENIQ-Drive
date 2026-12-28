/// File-system permissions that can be granted to a paired device.
enum DevicePermission {
  browse('browse', 'Browse files', 'View folders and file lists'),
  preview('preview', 'Preview files', 'Open safe inline previews'),
  download('download', 'Download files', 'Copy files to the phone'),
  upload('upload', 'Upload files', 'Send files to the computer'),
  createFolder('create_folder', 'Create folders', 'Create new folders'),
  rename('rename', 'Rename files', 'Rename files and folders'),
  move('move', 'Move files', 'Move files and folders'),
  delete('delete', 'Delete files', 'Delete files and folders');

  const DevicePermission(this.wire, this.label, this.description);

  final String wire;
  final String label;
  final String description;

  static DevicePermission? fromWire(String wire) {
    for (final p in DevicePermission.values) {
      if (p.wire == wire) return p;
    }
    return null;
  }
}

/// An immutable set of granted permissions.
class PermissionSet {
  const PermissionSet(this.granted);

  final Set<DevicePermission> granted;

  /// Default access for a newly paired device. Never allows modification.
  static const PermissionSet readOnly = PermissionSet({
    DevicePermission.browse,
    DevicePermission.preview,
    DevicePermission.download,
  });

  static const PermissionSet everything = PermissionSet({
    DevicePermission.browse,
    DevicePermission.preview,
    DevicePermission.download,
    DevicePermission.upload,
    DevicePermission.createFolder,
    DevicePermission.rename,
    DevicePermission.move,
    DevicePermission.delete,
  });

  static const PermissionSet none = PermissionSet({});

  bool allows(DevicePermission permission) => granted.contains(permission);

  bool get isEmpty => granted.isEmpty;
  bool get isReadOnly => !granted.any(
    (p) => !const {
      DevicePermission.browse,
      DevicePermission.preview,
      DevicePermission.download,
    }.contains(p),
  );

  PermissionSet withPermission(DevicePermission permission, bool enabled) {
    final next = Set<DevicePermission>.of(granted);
    if (enabled) {
      next.add(permission);
    } else {
      next.remove(permission);
    }
    return PermissionSet(Set.unmodifiable(next));
  }

  List<String> toJson() {
    final list = granted.map((p) => p.wire).toList()..sort();
    return list;
  }

  factory PermissionSet.fromJson(dynamic json) {
    if (json is! List) return readOnly;
    final result = <DevicePermission>{};
    for (final item in json) {
      final p = item is String ? DevicePermission.fromWire(item) : null;
      if (p != null) result.add(p);
    }
    return PermissionSet(Set.unmodifiable(result));
  }

  Map<String, bool> toMap() => {
    for (final p in DevicePermission.values) p.wire: granted.contains(p),
  };

  @override
  bool operator ==(Object other) =>
      other is PermissionSet &&
      other.granted.length == granted.length &&
      other.granted.containsAll(granted);

  @override
  int get hashCode => Object.hashAllUnordered(granted);
}
