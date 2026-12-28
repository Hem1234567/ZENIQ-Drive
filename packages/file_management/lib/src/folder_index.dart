import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:zeniq_shared_core/shared_core.dart';

import 'windows_reparse.dart';

/// Scans [root] recursively without following links and returns all entries
/// with POSIX relative paths. Inaccessible folders are skipped silently.
/// Runs as a top-level function so it can be moved to an isolate.
List<FileEntry> scanFolderSync(String root) {
  final result = <FileEntry>[];
  final stack = <String>[''];
  while (stack.isNotEmpty) {
    final relDir = stack.removeLast();
    final absDir = relDir.isEmpty
        ? root
        : p.joinAll([root, ...relDir.split('/')]);
    final dir = Directory(absDir);
    List<FileSystemEntity> children;
    try {
      children = dir.listSync(followLinks: false);
    } on FileSystemException {
      continue;
    }
    for (final child in children) {
      final name = p.basename(child.path);
      if (relDir.isEmpty && name.toLowerCase() == kTempFolderName) continue;
      final rel = relDir.isEmpty ? name : '$relDir/$name';
      FileSystemEntityType type;
      try {
        type = FileSystemEntity.typeSync(child.path, followLinks: false);
      } on FileSystemException {
        continue;
      }
      if (type == FileSystemEntityType.link) continue;
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.file) {
        continue;
      }
      if (WindowsReparse.isReparsePoint(child.path)) continue;
      FileStat stat;
      try {
        stat = child.statSync();
      } on FileSystemException {
        continue;
      }
      final isDir = type == FileSystemEntityType.directory;
      result.add(
        FileEntry.synthetic(
          path: rel,
          isDirectory: isDir,
          size: isDir ? 0 : stat.size,
          modified: stat.modified,
        ),
      );
      if (isDir) stack.add(rel);
    }
  }
  return result;
}

/// Runs [scanFolderSync] in a background isolate to keep the UI responsive.
Future<List<FileEntry>> scanFolderAsync(String root) =>
    Isolate.run(() => scanFolderSync(root));

/// In-memory index of the shared folder. It is rebuilt by a background scan
/// and kept current by watcher events and periodic reconciliation.
class FolderIndex {
  final Map<String, FileEntry> _entries = {};

  /// Incremented whenever the visible content changes.
  int revision = 0;
  bool loaded = false;

  Map<String, FileEntry> get raw => _entries;
  int get length => _entries.length;

  void clear() {
    _entries.clear();
    loaded = false;
    revision++;
  }

  /// Replaces the whole index with [entries]. Returns true when the content
  /// differs from the previous index.
  bool replaceAll(List<FileEntry> entries) {
    final next = <String, FileEntry>{for (final e in entries) e.path: e};
    final changed = !_sameContent(next);
    _entries
      ..clear()
      ..addAll(next);
    loaded = true;
    if (changed) revision++;
    return changed;
  }

  bool _sameContent(Map<String, FileEntry> next) {
    if (next.length != _entries.length) return false;
    for (final entry in next.entries) {
      final old = _entries[entry.key];
      if (old == null) return false;
      if (old.isDirectory != entry.value.isDirectory ||
          old.size != entry.value.size ||
          old.modified != entry.value.modified) {
        return false;
      }
    }
    return true;
  }

  /// Inserts or refreshes one entry from a fresh filesystem stat.
  bool upsertFresh(FileEntry entry) {
    if (entry.path.isEmpty) return false;
    final old = _entries[entry.path];
    final changed =
        old == null ||
        old.isDirectory != entry.isDirectory ||
        old.size != entry.size ||
        old.modified != entry.modified;
    _entries[entry.path] = entry;
    if (changed) revision++;
    return changed;
  }

  /// Applies one event. Returns true when the index changed.
  bool apply(FileChangeEvent event) {
    switch (event.type) {
      case FileChangeType.resync:
        return false;
      case FileChangeType.deleted:
      case FileChangeType.folderDeleted:
        return _removeSubtree(event.path);
      case FileChangeType.renamed:
      case FileChangeType.moved:
      case FileChangeType.folderRenamed:
      case FileChangeType.folderMoved:
        final oldPath = event.oldPath;
        if (oldPath == null || oldPath.isEmpty) return false;
        var changed = _renameSubtree(oldPath, event.path);
        // Update metadata of the moved entry if the caller knows it.
        changed = _upsertFromEvent(event) || changed;
        return changed;
      case FileChangeType.created:
      case FileChangeType.modified:
      case FileChangeType.folderCreated:
        return _upsertFromEvent(event);
    }
  }

  bool _upsertFromEvent(FileChangeEvent event) {
    final rel = event.path;
    if (rel.isEmpty) return false;
    final existing = _entries[rel];
    FileEntry entry;
    if (existing != null &&
        (existing.isDirectory == event.isDirectory ||
            event.type.isDirectoryEvent)) {
      entry = existing;
    } else {
      entry = FileEntry.synthetic(
        path: rel,
        isDirectory: event.isDirectory || event.type.isDirectoryEvent,
        size: 0,
        modified: event.time,
      );
      _entries[rel] = entry;
      revision++;
      return true;
    }
    return false;
  }

  bool _removeSubtree(String path) {
    final before = _entries.length;
    _entries.removeWhere((key, _) => isSameOrInside(key, path));
    if (_entries.length != before) {
      revision++;
      return true;
    }
    return false;
  }

  bool _renameSubtree(String oldPath, String newPath) {
    final moved = <String, FileEntry>{};
    _entries.removeWhere((key, entry) {
      if (!isSameOrInside(key, oldPath)) return false;
      final suffix = key.substring(oldPath.length);
      final target = '$newPath$suffix';
      final name = relativeBasename(target);
      moved[target] = FileEntry(
        path: target,
        name: name,
        isDirectory: entry.isDirectory,
        size: entry.size,
        modified: entry.modified,
        mimeType: entry.isDirectory ? null : FileTypes.mimeFor(name),
        extension: entry.isDirectory ? '' : FileTypes.extensionOf(name),
        kind: FileTypes.kindFor(name, isDirectory: entry.isDirectory),
      );
      return true;
    });
    // Remove anything that would collide with the new paths.
    for (final key in moved.keys) {
      _entries.remove(key);
    }
    _entries.addAll(moved);
    if (moved.isNotEmpty) {
      revision++;
      return true;
    }
    return false;
  }

  FileEntry? meta(String relativePath) => _entries[relativePath];
  FileEntry? operator [](String relativePath) => _entries[relativePath];

  /// Entries directly inside [dir].
  List<FileEntry> children(String dir) {
    final out = <FileEntry>[];
    for (final e in _entries.values) {
      if (e.parentPath == dir) out.add(e);
    }
    return out;
  }

  ListPage list(String dir, ListOptions options) {
    var list = children(dir);
    if (options.kind != null) {
      list = list.where((e) => e.kind == options.kind).toList();
    }
    list.sort((a, b) => _compare(a, b, options.sort, options.descending));
    final total = list.length;
    final offset = options.offset.clamp(0, total);
    final limit = options.limit.clamp(1, ListOptions.maxLimit);
    final page = list.skip(offset).take(limit).toList();
    return ListPage(
      path: dir,
      entries: page,
      total: total,
      offset: offset,
      limit: limit,
      revision: revision,
      folderAvailable: true,
    );
  }

  int _compare(FileEntry a, FileEntry b, FileSortField sort, bool desc) {
    // Folders stay above files.
    if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
    int c;
    switch (sort) {
      case FileSortField.name:
        c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (c == 0) c = a.name.compareTo(b.name);
      case FileSortField.modified:
        c = a.modified.compareTo(b.modified);
        if (c == 0) c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case FileSortField.size:
        c = a.size.compareTo(b.size);
        if (c == 0) c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case FileSortField.kind:
        c = a.kind.index.compareTo(b.kind.index);
        if (c == 0) c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }
    return desc ? -c : c;
  }

  /// Searches names. The query is matched case-insensitively.
  ListPage search(
    String query, {
    FileKind? kind,
    int offset = 0,
    int limit = 100,
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return ListPage(
        path: '',
        entries: const [],
        total: 0,
        offset: 0,
        limit: limit,
        revision: revision,
        folderAvailable: true,
      );
    }
    final matches = _entries.values.where((e) {
      if (kind != null && e.kind != kind) return false;
      return e.name.toLowerCase().contains(q);
    }).toList();
    matches.sort((a, b) {
      final aStarts = a.name.toLowerCase().startsWith(q) ? 0 : 1;
      final bStarts = b.name.toLowerCase().startsWith(q) ? 0 : 1;
      if (aStarts != bStarts) return aStarts.compareTo(bStarts);
      final depth = a.path
          .split('/')
          .length
          .compareTo(b.path.split('/').length);
      if (depth != 0) return depth;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    final total = matches.length;
    final safeLimit = limit.clamp(1, 200);
    final page = matches.skip(offset.clamp(0, total)).take(safeLimit).toList();
    return ListPage(
      path: '',
      entries: page,
      total: total,
      offset: offset.clamp(0, total),
      limit: safeLimit,
      revision: revision,
      folderAvailable: true,
    );
  }

  /// Recently modified files across the whole shared folder.
  List<FileEntry> recent({int limit = 30}) {
    final files = _entries.values.where((e) => !e.isDirectory).toList()
      ..sort((a, b) => b.modified.compareTo(a.modified));
    return files.take(limit.clamp(1, 100)).toList();
  }

  /// File and folder statistics for the shared folder.
  ({int files, int folders, int totalBytes}) stats() {
    var files = 0;
    var folders = 0;
    var bytes = 0;
    for (final e in _entries.values) {
      if (e.isDirectory) {
        folders++;
      } else {
        files++;
        bytes += e.size;
      }
    }
    return (files: files, folders: folders, totalBytes: bytes);
  }

  /// Compares a fresh scan against the index and returns the events needed
  /// to bring the index up to date, then updates the index.
  List<FileChangeEvent> reconcile(List<FileEntry> fresh, {DateTime? now}) {
    final time = now ?? DateTime.now();
    final next = <String, FileEntry>{for (final e in fresh) e.path: e};
    final events = <FileChangeEvent>[];
    for (final old in _entries.entries) {
      if (!next.containsKey(old.key)) {
        events.add(
          FileChangeEvent(
            type: old.value.isDirectory
                ? FileChangeType.folderDeleted
                : FileChangeType.deleted,
            path: old.key,
            isDirectory: old.value.isDirectory,
            time: time,
          ),
        );
      }
    }
    for (final entry in next.entries) {
      final old = _entries[entry.key];
      if (old == null) {
        events.add(
          FileChangeEvent(
            type: entry.value.isDirectory
                ? FileChangeType.folderCreated
                : FileChangeType.created,
            path: entry.key,
            isDirectory: entry.value.isDirectory,
            time: time,
          ),
        );
      } else if (old.isDirectory != entry.value.isDirectory ||
          old.size != entry.value.size ||
          old.modified != entry.value.modified) {
        events.add(
          FileChangeEvent(
            type: FileChangeType.modified,
            path: entry.key,
            isDirectory: entry.value.isDirectory,
            time: time,
          ),
        );
      }
    }
    _entries
      ..clear()
      ..addAll(next);
    loaded = true;
    if (events.isNotEmpty) {
      revision++;
      final rev = revision;
      return [for (final e in events) _withRevision(e, rev)];
    }
    return const [];
  }

  static FileChangeEvent _withRevision(FileChangeEvent e, int revision) =>
      FileChangeEvent(
        type: e.type,
        path: e.path,
        oldPath: e.oldPath,
        isDirectory: e.isDirectory,
        time: e.time,
        revision: revision,
      );
}

/// Applies an absolute-path stat to the index (helper used by operations).
FileEntry buildEntryFromStat({
  required String root,
  required String relativePath,
  required bool isDirectory,
  required int size,
  required DateTime modified,
}) {
  final abs = p.joinAll([root, ...relativePath.split('/')]);
  final stat = FileStat.statSync(abs);
  final name = relativeBasename(relativePath);
  return FileEntry(
    path: relativePath,
    name: name,
    isDirectory: isDirectory,
    size: isDirectory ? 0 : stat.size,
    modified: stat.modified,
    mimeType: isDirectory ? null : FileTypes.mimeFor(name),
    extension: isDirectory ? '' : FileTypes.extensionOf(name),
    kind: FileTypes.kindFor(name, isDirectory: isDirectory),
  );
}
