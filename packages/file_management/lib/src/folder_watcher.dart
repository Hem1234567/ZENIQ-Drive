import 'dart:async';
import 'dart:io';

import 'package:zeniq_shared_core/shared_core.dart';

import 'path_guard.dart';

/// Watches the shared folder recursively and converts native filesystem
/// events into debounced, coalesced [FileChangeEvent]s.
///
/// On Windows this uses ReadDirectoryChangesW through `Directory.watch`.
/// The watcher restarts itself if the folder is recreated, and reports a
/// `resync` event when changes may have been missed.
class FolderWatcher {
  FolderWatcher({
    required PathGuard guard,
    this.debounce = const Duration(milliseconds: 180),
  }) : _guard = guard;

  final PathGuard _guard;
  final Duration debounce;

  StreamSubscription<FileSystemEvent>? _sub;
  Timer? _flushTimer;
  final Map<String, _Pending> _pending = {};
  final StreamController<FileChangeEvent> _controller =
      StreamController.broadcast();

  bool _running = false;
  bool _resyncNeeded = false;
  int _generation = 0;
  String? _watchedRoot;

  Stream<FileChangeEvent> get events => _controller.stream;
  bool get isRunning => _running;

  /// Starts watching the current root of [PathGuard].
  void start() {
    stop();
    _running = true;
    _watchCurrent();
  }

  void _watchCurrent() {
    final root = _guard.root;
    _watchedRoot = root;
    final generation = _generation;
    try {
      final dir = Directory(root);
      if (!dir.existsSync()) {
        _scheduleResync();
        _scheduleRestart(generation);
        return;
      }
      _sub = dir
          .watch(recursive: true)
          .listen(
            (event) => _onEvent(event, generation),
            onError: (_) => _onWatchError(generation),
            onDone: () => _onWatchDone(generation),
            cancelOnError: false,
          );
    } catch (_) {
      _onWatchError(generation);
    }
  }

  void _onEvent(FileSystemEvent event, int generation) {
    if (!_running || generation != _generation) return;
    final root = _watchedRoot;
    if (root == null) return;

    if (event is FileSystemMoveEvent && event.destination != null) {
      final oldRel = _guard.toRelative(event.path);
      final newRel = _guard.toRelative(event.destination!);
      if (oldRel == null || _isInternal(oldRel)) return;
      final isDir = event.isDirectory;
      if (newRel != null && !_isInternal(newRel)) {
        final type = oldRel == newRel
            ? (isDir ? FileChangeType.folderRenamed : FileChangeType.renamed)
            : (isDir ? FileChangeType.folderMoved : FileChangeType.moved);
        _enqueue(
          newRel,
          _Pending(
            path: newRel,
            oldPath: oldRel == newRel ? null : oldRel,
            type: type,
            isDirectory: isDir,
          ),
        );
      } else {
        _enqueue(
          oldRel,
          _Pending(
            path: oldRel,
            type: isDir ? FileChangeType.folderDeleted : FileChangeType.deleted,
            isDirectory: isDir,
          ),
        );
      }
      return;
    }

    final rel = _guard.toRelative(event.path);
    if (rel == null || rel.isEmpty || _isInternal(rel)) return;
    final isDir = event.isDirectory;
    final FileChangeType type;
    switch (event.type) {
      case FileSystemEvent.create:
        type = isDir ? FileChangeType.folderCreated : FileChangeType.created;
      case FileSystemEvent.modify:
      case FileSystemEvent.move:
        type = FileChangeType.modified;
      case FileSystemEvent.delete:
        type = isDir ? FileChangeType.folderDeleted : FileChangeType.deleted;
      default:
        type = FileChangeType.modified;
    }
    _enqueue(rel, _Pending(path: rel, type: type, isDirectory: isDir));
  }

  bool _isInternal(String rel) {
    final first = rel.split('/').first.toLowerCase();
    return first == kTempFolderName;
  }

  void _enqueue(String key, _Pending incoming) {
    final existing = _pending[key];
    _pending[key] = existing == null ? incoming : _coalesce(existing, incoming);
    _flushTimer?.cancel();
    _flushTimer = Timer(debounce, _flush);
  }

  _Pending _coalesce(_Pending a, _Pending b) {
    // Delete followed by create is a replacement (atomic save).
    if (a.type == FileChangeType.deleted && b.type == FileChangeType.created) {
      return _Pending(
        path: b.path,
        type: FileChangeType.modified,
        isDirectory: b.isDirectory,
      );
    }
    if (a.type == FileChangeType.folderDeleted &&
        b.type == FileChangeType.folderCreated) {
      return _Pending(
        path: b.path,
        type: FileChangeType.folderCreated,
        isDirectory: true,
      );
    }
    // Create followed by modify stays a create.
    if (a.type == FileChangeType.created && b.type == FileChangeType.modified) {
      return a;
    }
    if (a.type == FileChangeType.folderCreated &&
        b.type == FileChangeType.modified) {
      return a;
    }
    // Rename/move information must be kept when later modify events arrive.
    if ((a.type == FileChangeType.renamed ||
            a.type == FileChangeType.moved ||
            a.type == FileChangeType.folderRenamed ||
            a.type == FileChangeType.folderMoved) &&
        b.type == FileChangeType.modified) {
      return _Pending(
        path: b.path,
        oldPath: a.oldPath,
        type: a.type,
        isDirectory: a.isDirectory,
      );
    }
    return b;
  }

  void _flush() {
    if (_pending.isEmpty) return;
    final now = DateTime.now();
    final items = _pending.values.toList()
      ..sort((a, b) {
        // Emit folders before their children so clients create parents first;
        // deletions go last so children are removed before the parent.
        final aDelete =
            a.type == FileChangeType.deleted ||
            a.type == FileChangeType.folderDeleted;
        final bDelete =
            b.type == FileChangeType.deleted ||
            b.type == FileChangeType.folderDeleted;
        if (aDelete != bDelete) return aDelete ? 1 : -1;
        return a.path.split('/').length.compareTo(b.path.split('/').length);
      });
    _pending.clear();
    for (final p in items) {
      if (!_controller.isClosed) {
        _controller.add(
          FileChangeEvent(
            type: p.type,
            path: p.path,
            oldPath: p.oldPath,
            isDirectory: p.isDirectory,
            time: now,
          ),
        );
      }
    }
  }

  void _onWatchError(int generation) {
    if (!_running || generation != _generation) return;
    _scheduleResync();
    _scheduleRestart(generation);
  }

  void _onWatchDone(int generation) {
    if (!_running || generation != _generation) return;
    _scheduleResync();
    _scheduleRestart(generation);
  }

  void _scheduleResync() {
    _resyncNeeded = true;
    _flushTimer?.cancel();
    _flushTimer = Timer(debounce, () {
      if (!_resyncNeeded) return;
      _resyncNeeded = false;
      if (!_controller.isClosed) {
        _controller.add(
          FileChangeEvent(
            type: FileChangeType.resync,
            path: '',
            time: DateTime.now(),
          ),
        );
      }
    });
  }

  void _scheduleRestart(int generation) {
    Timer(const Duration(seconds: 2), () {
      if (!_running || generation != _generation) return;
      _sub?.cancel();
      _sub = null;
      _watchCurrent();
    });
  }

  /// Stops watching and drops pending events. Safe to call repeatedly.
  void stop() {
    _running = false;
    _generation++;
    _sub?.cancel();
    _sub = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _pending.clear();
    _resyncNeeded = false;
  }

  Future<void> dispose() async {
    stop();
    await _controller.close();
  }
}

class _Pending {
  const _Pending({
    required this.path,
    required this.type,
    required this.isDirectory,
    this.oldPath,
  });

  final String path;
  final String? oldPath;
  final FileChangeType type;
  final bool isDirectory;
}
