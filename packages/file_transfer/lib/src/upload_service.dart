import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:zeniq_file_management/file_management.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'transfer_manager.dart';

/// Active resumable upload session.
class UploadSession {
  UploadSession({
    required this.id,
    required this.targetRelative,
    required this.totalSize,
    required this.overwrite,
    required this.tempPath,
    required this.rootAtStart,
    required this.generation,
    required this.createdAt,
    required this.deviceId,
    required this.deviceName,
  });

  final String id;
  final String targetRelative;
  final int totalSize;
  final bool overwrite;
  final String tempPath;
  final String rootAtStart;
  final int generation;
  final DateTime createdAt;
  final String deviceId;
  final String deviceName;

  int received = 0;
  String? transferId;
  bool completed = false;
}

/// Result of writing a chunk.
class UploadAppendResult {
  const UploadAppendResult({required this.received, required this.totalSize});
  final int received;
  final int totalSize;
}

/// Handles resumable uploads into the shared folder.
///
/// Bytes go to a staging folder inside the shared folder (`.zeniq-tmp`) so
/// the final move is atomic on the same volume. Clients can only address the
/// final relative path; the staging folder is hidden and reserved.
class UploadService {
  UploadService({
    required FileManagementService files,
    required TransferManager transfers,
    this.maxUploadBytes = ZeniqProtocol.defaultMaxUploadBytes,
    DateTime Function()? now,
  }) : _files = files,
       _transfers = transfers,
       _now = now ?? DateTime.now;

  final FileManagementService _files;
  final TransferManager _transfers;
  final int maxUploadBytes;
  final DateTime Function() _now;

  final Map<String, UploadSession> _sessions = {};
  Timer? _cleanupTimer;
  int _counter = 0;

  int get maxUploadSize => maxUploadBytes;

  /// Removes abandoned sessions. Call periodically (every few minutes).
  void cleanupExpired() {
    final now = _now();
    final expired = _sessions.values
        .where(
          (s) =>
              !s.completed &&
              now.difference(s.createdAt) > const Duration(hours: 12),
        )
        .map((s) => s.id)
        .toList();
    for (final id in expired) {
      cancel(id);
    }
  }

  UploadSession? session(String id) => _sessions[id];

  /// Creates a new upload session for [relativePath].
  UploadSession init({
    required String relativePath,
    required int size,
    required bool overwrite,
    required String deviceId,
    required String deviceName,
  }) {
    if (size < 0) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The upload size is not valid.',
        statusCode: 400,
      );
    }
    if (size > maxUploadBytes) {
      throw ZeniqException(
        ZeniqErrorCode.payloadTooLarge,
        'The file is larger than the upload limit.',
        statusCode: 413,
      );
    }
    final rel = _files.validateRelative(relativePath, allowEmpty: false);
    final abs = _files.resolveForWrite(rel);
    final type = FileSystemEntity.typeSync(abs, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'A folder with this name already exists.',
        statusCode: 409,
      );
    }
    if (type != FileSystemEntityType.notFound && !overwrite) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'A file with this name already exists.',
        statusCode: 409,
      );
    }
    final parent = p.dirname(abs);
    final parentType = FileSystemEntity.typeSync(parent, followLinks: false);
    if (parentType != FileSystemEntityType.directory) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The destination folder does not exist.',
        statusCode: 404,
      );
    }

    final root = _files.rootPath;
    final stagingDir = Directory(p.join(root, kTempFolderName, 'uploads'));
    try {
      stagingDir.createSync(recursive: true);
    } on FileSystemException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.internal,
        'The upload could not be prepared on the computer.',
        statusCode: 500,
        detail: e.message,
      );
    }
    final id = 'u${_now().microsecondsSinceEpoch}-${_counter++}';
    final tempPath = p.join(stagingDir.path, '$id.part');
    final session = UploadSession(
      id: id,
      targetRelative: rel,
      totalSize: size,
      overwrite: overwrite,
      tempPath: tempPath,
      rootAtStart: root,
      generation: _files.generation,
      createdAt: _now(),
      deviceId: deviceId,
      deviceName: deviceName,
    );
    _sessions[id] = session;
    _cleanupTimer?.cancel();
    return session;
  }

  /// Appends a chunk at [offset]. The offset must equal the number of bytes
  /// already received; otherwise the client should query [session] and retry.
  ///
  /// Enforces the declared total size while streaming. On any error the file
  /// is truncated back to the previous offset so a retry stays consistent.
  Future<UploadAppendResult> append({
    required String uploadId,
    required int offset,
    required Stream<List<int>> body,
  }) async {
    final session = _sessions[uploadId];
    if (session == null || session.completed) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The upload session does not exist or already finished.',
        statusCode: 404,
      );
    }
    _ensureSameTarget(session);
    if (offset != session.received) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'Upload offset mismatch. Expected ${session.received}.',
        statusCode: 409,
      );
    }
    final startOffset = session.received;
    session.transferId ??= _transfers.start(
      name: relativeBasename(session.targetRelative),
      remotePath: session.targetRelative,
      direction: TransferDirection.upload,
      totalBytes: session.totalSize,
      deviceId: session.deviceId,
      deviceName: session.deviceName,
    );

    RandomAccessFile? raf;
    try {
      raf = await File(session.tempPath).open(mode: FileMode.append);
      await raf.truncate(startOffset);
      await raf.setPosition(startOffset);
      await for (final chunk in body) {
        if (chunk.isEmpty) continue;
        if (session.received + chunk.length > session.totalSize) {
          throw ZeniqException(
            ZeniqErrorCode.payloadTooLarge,
            'The upload is larger than the declared size.',
            statusCode: 413,
          );
        }
        await raf.writeFrom(chunk);
        session.received += chunk.length;
        _transfers.update(
          session.transferId!,
          transferredBytes: session.received,
        );
      }
      await raf.flush();
      return UploadAppendResult(
        received: session.received,
        totalSize: session.totalSize,
      );
    } on ZeniqException {
      await _rollback(raf, startOffset);
      session.received = startOffset;
      throw ZeniqException(
        ZeniqErrorCode.payloadTooLarge,
        'The upload is larger than the declared size.',
        statusCode: 413,
      );
    } on FileSystemException catch (e) {
      await _rollback(raf, startOffset);
      session.received = startOffset;
      if (!_files.isAvailable || _files.generation != session.generation) {
        _transfers.fail(
          session.transferId!,
          'The shared folder changed during the upload.',
        );
        throw ZeniqException(
          ZeniqErrorCode.notSharedFolder,
          'The shared folder changed during the upload. Start the upload again.',
          statusCode: 409,
          detail: e.message,
        );
      }
      _transfers.fail(session.transferId!, 'The upload was interrupted.');
      session.transferId = null;
      throw ZeniqException(
        ZeniqErrorCode.internal,
        'The upload was interrupted. Retry to continue.',
        statusCode: 500,
        detail: e.message,
      );
    } finally {
      await raf?.close();
    }
  }

  Future<void> _rollback(RandomAccessFile? raf, int offset) async {
    if (raf == null) return;
    try {
      await raf.truncate(offset);
      await raf.flush();
    } catch (_) {
      // Best effort. The next append truncates to the recorded offset again.
    }
  }

  /// Finalises the upload and moves the file into place.
  Future<FileEntry> complete(String uploadId) async {
    final session = _sessions[uploadId];
    if (session == null || session.completed) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The upload session does not exist or already finished.',
        statusCode: 404,
      );
    }
    _ensureSameTarget(session);
    if (session.received != session.totalSize) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'The upload is not complete yet.',
        statusCode: 409,
      );
    }
    final rel = session.targetRelative;
    final targetAbs = _files.resolveForWrite(rel);
    final existingType = FileSystemEntity.typeSync(
      targetAbs,
      followLinks: false,
    );
    if (existingType == FileSystemEntityType.directory) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'A folder with this name already exists.',
        statusCode: 409,
      );
    }
    if (existingType != FileSystemEntityType.notFound && !session.overwrite) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'A file with this name already exists.',
        statusCode: 409,
      );
    }
    try {
      final source = File(session.tempPath);
      if (existingType != FileSystemEntityType.notFound) {
        await File(targetAbs).delete();
      }
      await source.rename(targetAbs);
    } on FileSystemException catch (e) {
      if (session.transferId != null) {
        _transfers.fail(session.transferId!, 'The upload could not be saved.');
      }
      throw ZeniqException(
        ZeniqErrorCode.internal,
        'The uploaded file could not be saved. It may be open in another program.',
        statusCode: 500,
        detail: e.message,
      );
    }
    session.completed = true;
    _sessions.remove(uploadId);
    if (session.transferId != null) {
      _transfers.complete(session.transferId!);
    }
    _files.markChanged(rel, FileChangeType.created);
    final entry = _files.meta(rel);
    return entry;
  }

  /// Cancels an upload and deletes its temporary file.
  void cancel(String uploadId) {
    final session = _sessions.remove(uploadId);
    if (session == null) return;
    if (session.transferId != null) {
      _transfers.cancel(session.transferId!);
    }
    try {
      final f = File(session.tempPath);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {
      // A later cleanup will remove the staging folder.
    }
  }

  void _ensureSameTarget(UploadSession session) {
    if (!_files.isAvailable ||
        _files.rootPath != session.rootAtStart ||
        _files.generation != session.generation) {
      if (session.transferId != null) {
        _transfers.fail(
          session.transferId!,
          'The shared folder changed during the upload.',
        );
        session.transferId = null;
      }
      throw ZeniqException(
        ZeniqErrorCode.notSharedFolder,
        'The shared folder changed during the upload. Start the upload again.',
        statusCode: 409,
      );
    }
  }

  /// Deletes staging files that are no longer referenced by a session.
  void cleanupStaging() {
    final roots = <String>{_files.rootPath};
    final dir = Directory(p.join(roots.first, kTempFolderName, 'uploads'));
    if (!dir.existsSync()) return;
    try {
      for (final f in dir.listSync(followLinks: false)) {
        if (f is File && !_sessions.values.any((s) => s.tempPath == f.path)) {
          f.deleteSync();
        }
      }
    } catch (_) {
      // Ignore files that are still in use.
    }
  }

  Future<void> dispose() async {
    _cleanupTimer?.cancel();
    for (final id in _sessions.keys.toList()) {
      cancel(id);
    }
  }
}
