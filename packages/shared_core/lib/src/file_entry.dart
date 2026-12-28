import 'file_types.dart';
import 'relative_path.dart';

/// One file or folder inside the shared folder.
class FileEntry {
  const FileEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    required this.size,
    required this.modified,
    this.mimeType,
    this.extension = '',
    FileKind? kind,
  }) : kind = kind ?? FileKind.other;

  /// POSIX-style path relative to the shared folder. Empty for the root.
  final String path;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime modified;
  final String? mimeType;
  final String extension;
  final FileKind kind;

  String get previewKind =>
      isDirectory ? PreviewKind.none.name : FileTypes.previewKindFor(name).name;

  Map<String, dynamic> toJson() => {
    'path': path,
    'name': name,
    'isDirectory': isDirectory,
    'size': size,
    'modified': modified.toUtc().toIso8601String(),
    'mimeType': mimeType,
    'extension': extension,
    'kind': kind.wire,
  };

  factory FileEntry.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String?) ?? '';
    final isDir = json['isDirectory'] as bool? ?? false;
    return FileEntry(
      path: (json['path'] as String?) ?? '',
      name: name,
      isDirectory: isDir,
      size: (json['size'] as num?)?.toInt() ?? 0,
      modified:
          DateTime.tryParse((json['modified'] as String?) ?? '')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      mimeType: json['mimeType'] as String?,
      extension: (json['extension'] as String?) ?? FileTypes.extensionOf(name),
      kind: FileKind.fromWire(json['kind'] as String?),
    );
  }

  /// Parent relative path, or empty when this entry is at the root.
  String get parentPath {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i);
  }

  /// Builds an entry from a relative path without touching the filesystem.
  factory FileEntry.synthetic({
    required String path,
    required bool isDirectory,
    required int size,
    required DateTime modified,
  }) {
    final name = relativeBasename(path);
    return FileEntry(
      path: path,
      name: name,
      isDirectory: isDirectory,
      size: isDirectory ? 0 : size,
      modified: modified,
      mimeType: isDirectory ? null : FileTypes.mimeFor(name),
      extension: isDirectory ? '' : FileTypes.extensionOf(name),
      kind: FileTypes.kindFor(name, isDirectory: isDirectory),
    );
  }

  @override
  String toString() => 'FileEntry($path, dir=$isDirectory, size=$size)';
}
