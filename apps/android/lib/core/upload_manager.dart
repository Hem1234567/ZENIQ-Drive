import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'app_services.dart';
import 'models.dart';

/// Uploads files to the shared folder with chunked, resumable requests.
class UploadManager extends ChangeNotifier {
  UploadManager(this._services);

  // Kept for future transfer settings; not read today.
  // ignore: unused_field
  final AppServices _services;
  static const int chunkSize = 1024 * 1024; // 1 MiB per request
  static const int maxRetries = 5;

  final List<UploadTask> _tasks = [];
  final Map<String, _UploadControl> _controls = {};
  bool _disposed = false;

  List<UploadTask> get tasks => List.unmodifiable(_tasks);
  List<UploadTask> get active => _tasks.where((t) => t.isActive).toList();

  int get activeCount => active.length;

  double get totalSpeed =>
      active.fold(0.0, (sum, t) => sum + t.speedBytesPerSecond);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void cancel(String id) {
    final control = _controls[id];
    control?.cancelled = true;
  }

  void dismiss(String id) {
    final task = _find(id);
    if (task == null || task.isActive) return;
    _tasks.removeWhere((t) => t.id == id);
    _notify();
  }

  /// Uploads [files] into [targetDir]. Each file is sent in chunks so a
  /// network drop can continue from the last confirmed offset.
  Future<void> uploadFiles({
    required ZeniqClient client,
    required String serverId,
    required String targetDir,
    required List<File> files,
  }) async {
    if (files.isEmpty) return;
    Set<String> existing;
    try {
      final listing = await client.list(path: targetDir, limit: 500);
      existing = listing.entries.map((e) => e.name.toLowerCase()).toSet();
    } catch (_) {
      existing = <String>{};
    }
    for (final file in files) {
      final name = _uniqueName(p.basename(file.path), existing);
      existing.add(name.toLowerCase());
      final task = UploadTask(
        id: 'u${DateTime.now().microsecondsSinceEpoch}-${_tasks.length}',
        serverId: serverId,
        remotePath: targetDir.isEmpty ? name : '$targetDir/$name',
        name: name,
        localPath: file.path,
        size: file.lengthSync(),
      );
      _tasks.insert(0, task);
      _notify();
      unawaited(_run(task, client));
    }
  }

  String _uniqueName(String original, Set<String> existing) {
    if (!existing.contains(original.toLowerCase())) return original;
    final ext = p.extension(original);
    final base = p.basenameWithoutExtension(original);
    var i = 1;
    while (existing.contains('$base ($i)$ext'.toLowerCase())) {
      i++;
    }
    return '$base ($i)$ext';
  }

  Future<void> _run(UploadTask task, ZeniqClient client) async {
    final control = _UploadControl();
    _controls[task.id] = control;
    task.status = UploadStatus.running;
    task.error = null;
    _notify();

    String? uploadId;
    try {
      final file = File(task.localPath);
      if (!file.existsSync()) {
        throw ZeniqException(
          ZeniqErrorCode.notFound,
          'The selected file is no longer available.',
          statusCode: 404,
        );
      }
      final init = await client.uploadInit(
        path: task.remotePath,
        size: task.size,
        overwrite: false,
      );
      uploadId = init.uploadId;
      task.sent = init.offset;

      var knownOffset = task.sent;
      var attempts = 0;
      var lastTick = DateTime.now();
      var lastSentSample = knownOffset;

      while (knownOffset < task.size) {
        if (control.cancelled) {
          throw ZeniqException(
            ZeniqErrorCode.cancelled,
            'The upload was cancelled.',
            statusCode: 0,
          );
        }
        final end = (knownOffset + chunkSize) > task.size
            ? task.size
            : knownOffset + chunkSize;
        final length = end - knownOffset;
        try {
          final result = await client.uploadAppend(
            uploadId: uploadId,
            offset: knownOffset,
            body: file.openRead(knownOffset, end),
            contentLength: length,
            isCancelled: () => control.cancelled,
            onProgress: (sentInChunk) {
              task.sent = knownOffset + sentInChunk;
              final now = DateTime.now();
              final elapsed = now.difference(lastTick).inMilliseconds;
              if (elapsed >= 250) {
                final instant = (task.sent - lastSentSample) * 1000 / elapsed;
                task.speedBytesPerSecond = task.speedBytesPerSecond == 0
                    ? instant
                    : task.speedBytesPerSecond * 0.6 + instant * 0.4;
                lastTick = now;
                lastSentSample = task.sent;
                _notify();
              }
            },
          );
          knownOffset = result.received;
          task.sent = knownOffset;
          lastSentSample = knownOffset;
          lastTick = DateTime.now();
          attempts = 0;
          _notify();
        } on ZeniqException catch (e) {
          if (e.code == ZeniqErrorCode.cancelled) rethrow;
          if (e.code == ZeniqErrorCode.network ||
              e.code == ZeniqErrorCode.timeout) {
            attempts++;
            if (attempts > maxRetries) {
              throw ZeniqException(
                ZeniqErrorCode.network,
                'The upload was interrupted. Check the connection and upload the file again.',
                statusCode: 0,
              );
            }
            task.error = 'Connection lost. Retrying ($attempts/$maxRetries)...';
            task.speedBytesPerSecond = 0;
            _notify();
            await Future<void>.delayed(
              Duration(milliseconds: 500 * (1 << (attempts - 1)).clamp(1, 8)),
            );
            // Ask the computer how many bytes it really has.
            try {
              final status = await client.uploadStatus(uploadId);
              knownOffset = status.received;
              task.sent = knownOffset;
            } catch (_) {
              // Keep the local offset and retry the same chunk.
            }
            continue;
          }
          rethrow;
        }
      }

      final entry = await client.uploadComplete(uploadId);
      task.sent = task.size;
      task.status = UploadStatus.completed;
      task.speedBytesPerSecond = 0;
      task.error = null;
      task.remotePath = entry.path;
      _notify();
    } on ZeniqException catch (e) {
      if (e.code == ZeniqErrorCode.cancelled || control.cancelled) {
        task.status = UploadStatus.cancelled;
        task.error = null;
        if (uploadId != null) {
          try {
            await client.uploadCancel(uploadId);
          } catch (_) {}
        }
      } else {
        task.status = UploadStatus.failed;
        task.error = e.message;
      }
      task.speedBytesPerSecond = 0;
      _notify();
    } catch (_) {
      task.status = control.cancelled
          ? UploadStatus.cancelled
          : UploadStatus.failed;
      task.speedBytesPerSecond = 0;
      task.error = control.cancelled
          ? null
          : 'The upload failed. Check the connection and try again.';
      _notify();
    } finally {
      _controls.remove(task.id);
    }
  }

  UploadTask? _find(String id) {
    for (final t in _tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final c in _controls.values) {
      c.cancelled = true;
    }
    super.dispose();
  }
}

class _UploadControl {
  bool cancelled = false;
}
