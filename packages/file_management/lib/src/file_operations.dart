import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:zeniq_shared_core/shared_core.dart';

import 'folder_index.dart';
import 'folder_watcher.dart';
import 'path_guard.dart';
import 'windows_reparse.dart';

/// The core of the Windows file server: owns the current shared folder, its
/// index, the filesystem watcher and all file operations.
class FileManagementService {
  FileManagementService({
    required String rootPath,
    this.reconcileInterval = const Duration(seconds: 45),
    this.onIndexPersist,
  }) : _guard = PathGuard(rootPath);

  final PathGuard _guard;
  final FolderIndex index = FolderIndex();
  final Duration reconcileInterval;

  /// Called with a fresh snapshot so the app can persist it in SQLite.
  final void Function(List<FileEntry> entries)? onIndexPersist;

  FolderWatcher? _watcher;
  StreamSubscription<FileChangeEvent>? _watchSub;
  Timer? _reconcileTimer;
  bool _running = false;
  bool _reconciling = false;
  bool _reconcileQueued = false;
  int _generation = 0;
  Future<void> _scanChain = Future.value();

  final StreamController<FileChangeEvent> _changes =
      StreamController<FileChangeEvent>.broadcast();
  final StreamController<FolderChangeNotice> _folderNotices =
      StreamController<FolderChangeNotice>.broadcast();

  /// Debounced change events, ready to forward to connected devices.
  Stream<FileChangeEvent> get changes => _changes.stream;

  /// Emitted when the shared folder is switched or removed.
  Stream<FolderChangeNotice> get folderNotices => _folderNotices.stream;

  String get rootPath => _guard.root;
  String get folderName => _guard.rootName;
  int get revision => index.revision;

  /// Incremented on every folder switch or stop. Active streams compare this
  /// value to drop access to a previous folder immediately.
  int get generation => _generation;
  bool get isRunning => _running;
  bool get isAvailable {
    try {
      return Directory(_guard.root).existsSync();
    } catch (_) {
      return false;
    }
  }

  /// Starts watching and indexing the current folder.
  Future<void> start() async {
    if (_running) return;
    _running = true;
    _generation++;
    _startWatcher();
    await _rebuildIndex();
    _reconcileTimer?.cancel();
    if (reconcileInterval > Duration.zero) {
      _reconcileTimer = Timer.periodic(
        reconcileInterval,
        (_) => scheduleReconcile(),
      );
    }
  }

  /// Stops watching and cancels timers. The index is kept for fast restart.
  void stop() {
    _running = false;
    _generation++;
    _reconcileTimer?.cancel();
    _reconcileTimer = null;
    _watchSub?.cancel();
    _watchSub = null;
    _watcher?.stop();
    _watcher = null;
  }

  Future<void> dispose() async {
    stop();
    await _watcher?.dispose();
    await _changes.close();
    await _folderNotices.close();
  }

  void _startWatcher() {
    _watchSub?.cancel();
    _watcher?.stop();
    final watcher = FolderWatcher(guard: _guard);
    _watcher = watcher;
    final generation = _generation;
    _watchSub = watcher.events.listen((event) {
      if (generation != _generation || !_running) return;
      _onWatcherEvent(event);
    });
    watcher.start();
  }

  /// Switches the shared folder without touching device pairings.
  Future<void> switchFolder(String newPath) async {
    _generation++;
    _reconcileTimer?.cancel();
    _watchSub?.cancel();
    _watchSub = null;
    _watcher?.stop();
    _watcher = null;

    _guard.updateRoot(newPath);
    index.clear();
    _scanChain = Future.value();
    if (!_running) {
      _running = true;
    }
    _startWatcher();
    await _rebuildIndex();
    _reconcileTimer?.cancel();
    if (reconcileInterval > Duration.zero) {
      _reconcileTimer = Timer.periodic(
        reconcileInterval,
        (_) => scheduleReconcile(),
      );
    }
    final notice = FolderChangeNotice(
      reason: 'switched',
      folderName: folderName,
      available: isAvailable,
      revision: index.revision,
    );
    if (!_folderNotices.isClosed) _folderNotices.add(notice);
    _emit(
      FileChangeEvent(
        type: FileChangeType.resync,
        path: '',
        time: DateTime.now(),
        revision: index.revision,
      ),
    );
  }

  Future<void> _rebuildIndex() async {
    final generation = _generation;
    _scanChain = _scanChain.then((_) async {
      if (generation != _generation) return;
      final root = rootPath;
      List<FileEntry> entries;
      try {
        entries = await scanFolderAsync(root);
      } catch (_) {
        entries = const [];
      }
      if (generation != _generation) return;
      final changed = index.replaceAll(entries);
      if (changed) onIndexPersist?.call(entries);
    });
    await _scanChain;
  }

  void _onWatcherEvent(FileChangeEvent event) {
    if (event.type == FileChangeType.resync) {
      scheduleReconcile();
      return;
    }
    final now = event.time;
    switch (event.type) {
      case FileChangeType.deleted:
      case FileChangeType.folderDeleted:
        index.apply(event);
      case FileChangeType.renamed:
      case FileChangeType.moved:
      case FileChangeType.folderRenamed:
      case FileChangeType.folderMoved:
        index.apply(event);
        _refreshEntry(event.path, isDirectory: event.isDirectory);
      default:
        _refreshEntry(event.path, isDirectory: event.isDirectory);
    }
    _emit(
      FileChangeEvent(
        type: event.type,
        path: event.path,
        oldPath: event.oldPath,
        isDirectory: event.isDirectory,
        time: now,
        revision: index.revision,
      ),
    );
  }

  FileEntry? _refreshEntry(String rel, {required bool isDirectory}) {
    if (rel.isEmpty) return null;
    try {
      final abs = _guard.resolve(rel, allowEmpty: false, mustExist: true);
      final type = FileSystemEntity.typeSync(abs, followLinks: false);
      if (type != FileSystemEntityType.file &&
          type != FileSystemEntityType.directory) {
        return null;
      }
      final stat = FileStat.statSync(abs);
      final entry = FileEntry(
        path: rel,
        name: relativeBasename(rel),
        isDirectory: type == FileSystemEntityType.directory,
        size: type == FileSystemEntityType.directory ? 0 : stat.size,
        modified: stat.modified,
        mimeType: type == FileSystemEntityType.directory
            ? null
            : FileTypes.mimeFor(rel),
        extension: type == FileSystemEntityType.directory
            ? ''
            : FileTypes.extensionOf(rel),
        kind: FileTypes.kindFor(
          rel,
          isDirectory: type == FileSystemEntityType.directory,
        ),
      );
      index.upsertFresh(entry);
      return entry;
    } catch (_) {
      return null;
    }
  }

  void _emit(FileChangeEvent event) {
    if (!_changes.isClosed) _changes.add(event);
  }

  /// Records a change made by the server itself (for example a finished
  /// upload) so the index and clients learn about it without waiting for the
  /// filesystem watcher.
  void markChanged(
    String relative,
    FileChangeType type, {
    bool isDirectory = false,
  }) {
    if (type == FileChangeType.deleted ||
        type == FileChangeType.folderDeleted) {
      index.apply(
        FileChangeEvent(
          type: type,
          path: relative,
          isDirectory: isDirectory,
          time: DateTime.now(),
        ),
      );
    } else {
      _refreshEntry(relative, isDirectory: isDirectory);
    }
    _emit(
      FileChangeEvent(
        type: type,
        path: relative,
        isDirectory: isDirectory,
        time: DateTime.now(),
        revision: index.revision,
      ),
    );
  }

  /// Schedules a full reconciliation against disk. Cheap to call often; at
  /// most one scan runs at a time and one extra scan is queued.
  void scheduleReconcile() {
    if (!_running) return;
    if (_reconciling) {
      _reconcileQueued = true;
      return;
    }
    unawaited(_reconcile());
  }

  Future<void> _reconcile() async {
    if (_reconciling) return;
    _reconciling = true;
    final generation = _generation;
    try {
      final root = rootPath;
      List<FileEntry> fresh;
      try {
        fresh = await scanFolderAsync(root);
      } catch (_) {
        fresh = const [];
      }
      if (generation != _generation || !_running) return;
      final revisionBefore = index.revision;
      final events = index.reconcile(fresh);
      if (generation != _generation) return;
      if (events.isNotEmpty || revisionBefore != index.revision) {
        onIndexPersist?.call(fresh);
      }
      for (final e in events) {
        _emit(
          FileChangeEvent(
            type: e.type,
            path: e.path,
            oldPath: e.oldPath,
            isDirectory: e.isDirectory,
            time: e.time,
            revision: index.revision,
          ),
        );
      }
    } finally {
      _reconciling = false;
      if (_reconcileQueued) {
        _reconcileQueued = false;
        if (_running) unawaited(_reconcile());
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Query operations
  // ---------------------------------------------------------------------------

  FolderInfo info() {
    final stats = index.stats();
    final available = isAvailable;
    return FolderInfo(
      name: folderName,
      available: available,
      fileCount: stats.files,
      folderCount: stats.folders,
      totalSize: stats.totalBytes,
      revision: index.revision,
      error: available ? null : 'The shared folder is not available.',
    );
  }

  String _requireAvailable() {
    if (!isAvailable) {
      throw ZeniqException(
        ZeniqErrorCode.notSharedFolder,
        'The shared folder is not available on the computer.',
        statusCode: 404,
      );
    }
    return rootPath;
  }

  /// Validates and resolves a directory path for listing.
  String resolveDirectory(String? relative, {bool allowEmpty = true}) {
    _requireAvailable();
    final abs = _guard.resolve(
      relative,
      allowEmpty: allowEmpty,
      mustExist: true,
    );
    final type = FileSystemEntity.typeSync(abs, followLinks: false);
    if (type != FileSystemEntityType.directory) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The requested path is not a folder.',
        statusCode: 400,
      );
    }
    return abs;
  }

  ListPage list({String? path, ListOptions options = const ListOptions()}) {
    final abs = resolveDirectory(path);
    final rel = _guard.toRelative(abs) ?? '';
    final offset = options.offset < 0 ? 0 : options.offset;
    final limit = options.limit.clamp(1, ListOptions.maxLimit);
    final page = index.list(
      rel,
      ListOptions(
        offset: offset,
        limit: limit,
        sort: options.sort,
        descending: options.descending,
        kind: options.kind,
      ),
    );
    return page;
  }

  ListPage search({
    required String query,
    FileKind? kind,
    int offset = 0,
    int limit = 100,
  }) {
    _requireAvailable();
    return index.search(query, kind: kind, offset: offset, limit: limit);
  }

  List<FileEntry> recent({int limit = 30}) {
    _requireAvailable();
    return index.recent(limit: limit);
  }

  FileEntry meta(String? relative) {
    _requireAvailable();
    final rel = validateRelative(relative, allowEmpty: false);
    final abs = _guard.resolve(rel, allowEmpty: false, mustExist: true);
    final type = FileSystemEntity.typeSync(abs, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The file or folder does not exist.',
        statusCode: 404,
      );
    }
    final stat = FileStat.statSync(abs);
    final isDir = type == FileSystemEntityType.directory;
    final entry = FileEntry(
      path: rel,
      name: relativeBasename(rel),
      isDirectory: isDir,
      size: isDir ? 0 : stat.size,
      modified: stat.modified,
      mimeType: isDir ? null : FileTypes.mimeFor(rel),
      extension: isDir ? '' : FileTypes.extensionOf(rel),
      kind: FileTypes.kindFor(rel, isDirectory: isDir),
    );
    index.upsertFresh(entry);
    return entry;
  }

  /// Resolves a path for reading. The final entry must exist.
  String resolveForRead(String? relative, {bool allowEmpty = false}) {
    _requireAvailable();
    final abs = _guard.resolve(
      relative,
      allowEmpty: allowEmpty,
      mustExist: true,
    );
    final type = FileSystemEntity.typeSync(abs, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The file or folder does not exist.',
        statusCode: 404,
      );
    }
    return abs;
  }

  /// Resolves a target path for creation or upload. Parent folders must
  /// exist and contain no links.
  String resolveForWrite(String? relative) {
    _requireAvailable();
    final rel = validateRelative(relative, allowEmpty: false);
    return _guard.resolve(rel, allowEmpty: false, mustExist: false);
  }

  String relativeOf(String absolutePath) =>
      _guard.toRelative(absolutePath) ?? '';

  /// Validates a relative path and returns its normalised form, throwing a
  /// [ZeniqException] on bad input.
  String validateRelative(String? relative, {bool allowEmpty = true}) {
    try {
      return normalizeRelativePath(relative, allowEmpty: allowEmpty);
    } on PathValidationException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.pathRejected,
        'The requested path is not allowed: ${e.reason}',
        statusCode: 400,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Mutating operations. Each checks that the target stays inside the root.
  // ---------------------------------------------------------------------------

  Future<FileEntry> createFolder(String? dirRelative, String name) async {
    final cleanName = _validateName(name);
    final parentAbs = resolveDirectory(dirRelative);
    final target = p.join(parentAbs, cleanName);
    _guard.ensureNotLink(parentAbs);
    if (_existsNoFollow(target)) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'A file or folder with this name already exists.',
        statusCode: 409,
      );
    }
    try {
      await Directory(target).create();
    } on FileSystemException catch (e) {
      throw _mapFsError(e, 'The folder could not be created.');
    }
    final rel = relativeOf(target);
    await _afterMutation(rel, isDirectory: true);
    return index[rel] ?? meta(rel);
  }

  Future<FileEntry> rename(String? relative, String newName) async {
    final rel = validateRelative(relative, allowEmpty: false);
    final cleanName = _validateName(newName);
    final srcAbs = resolveForRead(rel);
    final srcStat = FileStat.statSync(srcAbs);
    final isDir = srcStat.type == FileSystemEntityType.directory;
    final currentName = p.basename(srcAbs);
    if (cleanName == currentName) return meta(rel);

    final parentAbs = p.dirname(srcAbs);
    final targetAbs = p.join(parentAbs, cleanName);
    _guard.ensureNotLink(parentAbs);
    if (!_samePathIgnoringCase(targetAbs, srcAbs) &&
        _existsNoFollow(targetAbs)) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'A file or folder with this name already exists.',
        statusCode: 409,
      );
    }
    try {
      if (isDir) {
        await Directory(srcAbs).rename(targetAbs);
      } else {
        await File(srcAbs).rename(targetAbs);
      }
    } on FileSystemException catch (e) {
      throw _mapFsError(e, 'The item could not be renamed.');
    }
    final parentRel = relativeParent(rel);
    final newRel = joinRelative(parentRel, cleanName);
    index.apply(
      FileChangeEvent(
        type: isDir ? FileChangeType.folderRenamed : FileChangeType.renamed,
        path: newRel,
        oldPath: rel,
        isDirectory: isDir,
        time: DateTime.now(),
      ),
    );
    await _afterMutation(newRel, isDirectory: isDir);
    _emit(
      FileChangeEvent(
        type: isDir ? FileChangeType.folderRenamed : FileChangeType.renamed,
        path: newRel,
        oldPath: rel,
        isDirectory: isDir,
        time: DateTime.now(),
        revision: index.revision,
      ),
    );
    return index[newRel] ?? meta(newRel);
  }

  Future<FileEntry> move(String? relative, String? destinationDir) async {
    final rel = validateRelative(relative, allowEmpty: false);
    final destRel = validateRelative(destinationDir, allowEmpty: true);
    final srcAbs = resolveForRead(rel);
    final destAbs = resolveDirectory(destRel);
    final srcStat = FileStat.statSync(srcAbs);
    final isDir = srcStat.type == FileSystemEntityType.directory;

    // Moving a folder into itself or one of its descendants would create a
    // loop or move the folder out of the shared tree.
    if (isDir) {
      final srcRel = relativeOf(srcAbs);
      if (isSameOrInside(destRel, srcRel)) {
        throw ZeniqException(
          ZeniqErrorCode.conflict,
          'A folder cannot be moved into itself.',
          statusCode: 409,
        );
      }
    }
    final name = p.basename(srcAbs);
    final targetAbs = p.join(destAbs, name);
    if (_samePathIgnoringCase(targetAbs, srcAbs)) {
      return meta(rel);
    }
    _guard.ensureNotLink(destAbs);
    if (_existsNoFollow(targetAbs)) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'The destination already has an item with this name.',
        statusCode: 409,
      );
    }
    try {
      if (isDir) {
        await Directory(srcAbs).rename(targetAbs);
      } else {
        await File(srcAbs).rename(targetAbs);
      }
    } on FileSystemException catch (e) {
      throw _mapFsError(
        e,
        'The item could not be moved. It may be open in another program.',
      );
    }
    final newRel = joinRelative(destRel, name);
    index.apply(
      FileChangeEvent(
        type: isDir ? FileChangeType.folderMoved : FileChangeType.moved,
        path: newRel,
        oldPath: rel,
        isDirectory: isDir,
        time: DateTime.now(),
      ),
    );
    await _afterMutation(newRel, isDirectory: isDir);
    _emit(
      FileChangeEvent(
        type: isDir ? FileChangeType.folderMoved : FileChangeType.moved,
        path: newRel,
        oldPath: rel,
        isDirectory: isDir,
        time: DateTime.now(),
        revision: index.revision,
      ),
    );
    return index[newRel] ?? meta(newRel);
  }

  Future<void> delete(String? relative, {bool recursive = false}) async {
    final rel = validateRelative(relative, allowEmpty: false);
    final abs = resolveForRead(rel);
    final type = FileSystemEntity.typeSync(abs, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      final dir = Directory(abs);
      bool empty;
      try {
        empty = dir.listSync(followLinks: false).isEmpty;
      } on FileSystemException catch (e) {
        throw _mapFsError(e, 'The folder could not be read.');
      }
      if (!empty && !recursive) {
        throw ZeniqException(
          ZeniqErrorCode.conflict,
          'The folder is not empty.',
          statusCode: 409,
        );
      }
      if (recursive) {
        _rejectLinksInSubtree(dir);
      }
      try {
        await dir.delete(recursive: recursive);
      } on FileSystemException catch (e) {
        throw _mapFsError(
          e,
          'The folder could not be deleted. A file inside may be open.',
        );
      }
      index.apply(
        FileChangeEvent(
          type: FileChangeType.folderDeleted,
          path: rel,
          isDirectory: true,
          time: DateTime.now(),
        ),
      );
      _emit(
        FileChangeEvent(
          type: FileChangeType.folderDeleted,
          path: rel,
          isDirectory: true,
          time: DateTime.now(),
          revision: index.revision,
        ),
      );
      return;
    }
    try {
      await File(abs).delete();
    } on FileSystemException catch (e) {
      throw _mapFsError(
        e,
        'The file could not be deleted. It may be open in another program.',
      );
    }
    index.apply(
      FileChangeEvent(
        type: FileChangeType.deleted,
        path: rel,
        time: DateTime.now(),
      ),
    );
    _emit(
      FileChangeEvent(
        type: FileChangeType.deleted,
        path: rel,
        time: DateTime.now(),
        revision: index.revision,
      ),
    );
  }

  /// Recursive delete must never follow a link out of the shared folder.
  void _rejectLinksInSubtree(Directory dir) {
    final stack = <Directory>[dir];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      List<FileSystemEntity> children;
      try {
        children = current.listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }
      for (final child in children) {
        final type = FileSystemEntity.typeSync(child.path, followLinks: false);
        if (type == FileSystemEntityType.link ||
            WindowsReparse.isReparsePoint(child.path)) {
          throw ZeniqException(
            ZeniqErrorCode.pathRejected,
            'This folder contains links. Remove them on the computer before deleting the folder.',
            statusCode: 409,
          );
        }
        if (type == FileSystemEntityType.directory) {
          stack.add(Directory(child.path));
        }
      }
    }
  }

  Future<void> _afterMutation(String rel, {required bool isDirectory}) async {
    _refreshEntry(rel, isDirectory: isDirectory);
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  String _validateName(String name) {
    try {
      return validateFileName(name.trim());
    } on PathValidationException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The name is not valid: ${e.reason}',
        statusCode: 400,
      );
    }
  }

  bool _existsNoFollow(String abs) {
    return FileSystemEntity.typeSync(abs, followLinks: false) !=
        FileSystemEntityType.notFound;
  }

  bool _samePathIgnoringCase(String a, String b) {
    if (Platform.isWindows) {
      return p.normalize(a).toLowerCase() == p.normalize(b).toLowerCase();
    }
    return p.normalize(a) == p.normalize(b);
  }

  ZeniqException _mapFsError(FileSystemException e, String fallback) {
    final code = e.osError?.errorCode;
    // Windows: 5 access denied, 32 sharing violation, 33 lock violation,
    // 2/3 not found, 80/183 already exists, 112 disk full, 206 too long.
    if (code == 32 || code == 33) {
      return ZeniqException(
        ZeniqErrorCode.fileLocked,
        'The file is open in another program on the computer.',
        statusCode: 423,
        detail: e.message,
      );
    }
    if (code == 2 || code == 3) {
      return ZeniqException(
        ZeniqErrorCode.notFound,
        'The file or folder no longer exists.',
        statusCode: 404,
        detail: e.message,
      );
    }
    if (code == 80 || code == 183) {
      return ZeniqException(
        ZeniqErrorCode.conflict,
        'A file or folder with this name already exists.',
        statusCode: 409,
        detail: e.message,
      );
    }
    if (code == 112) {
      return ZeniqException(
        ZeniqErrorCode.conflict,
        'The computer does not have enough free space.',
        statusCode: 507,
        detail: e.message,
      );
    }
    if (code == 5) {
      return ZeniqException(
        ZeniqErrorCode.forbidden,
        'Windows denied access to this file or folder.',
        statusCode: 403,
        detail: e.message,
      );
    }
    return ZeniqException(
      ZeniqErrorCode.internal,
      fallback,
      statusCode: 500,
      detail: e.message,
    );
  }
}
