import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'app_services.dart';
import 'models.dart';
import 'phone_storage.dart';

/// Downloads files with pause, resume, retry, integrity checks and offline
/// copies. Completed downloads are kept in app storage and can be opened
/// without the computer.
class DownloadManager extends ChangeNotifier {
  DownloadManager(this._services);

  final AppServices _services;
  static const String _tasksKey = 'download_tasks_v1';

  final List<DownloadTask> _tasks = [];
  final Map<String, _RunControl> _controls = {};
  bool _disposed = false;

  /// Set by the connection controller so queued tasks can resume.
  ZeniqClient? Function()? clientProvider;

  List<DownloadTask> get tasks => List.unmodifiable(_tasks);

  List<DownloadTask> get active => _tasks
      .where(
        (t) =>
            t.status == DownloadStatus.running ||
            t.status == DownloadStatus.queued,
      )
      .toList();

  List<DownloadTask> get completed =>
      _tasks.where((t) => t.status == DownloadStatus.completed).toList();

  List<DownloadTask> get offline => completed
      .where((t) => t.isOffline && File(t.localPath).existsSync())
      .toList();

  int get activeCount => active.length;

  double get totalSpeed =>
      active.fold(0.0, (sum, t) => sum + t.speedBytesPerSecond);

  int get downloadedBytes => completed.fold(0, (sum, t) => sum + t.totalBytes);

  int get offlineBytes => offline.fold(0, (sum, t) => sum + t.totalBytes);

  int get historyCount => _tasks
      .where(
        (t) =>
            t.status == DownloadStatus.completed ||
            t.status == DownloadStatus.failed ||
            t.status == DownloadStatus.cancelled,
      )
      .length;

  Future<void> init() async {
    final raw = _services.prefs.getString(_tasksKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded.whereType<Map>()) {
            final task = DownloadTask.fromJson(Map<String, dynamic>.from(item));
            if (task.id.isEmpty || task.localPath.isEmpty) continue;
            // Recover interrupted downloads as paused tasks.
            if (task.status == DownloadStatus.paused &&
                File(task.partPath).existsSync()) {
              final partSize = File(task.partPath).lengthSync();
              task.receivedBytes = partSize;
            }
            _tasks.add(task);
          }
        }
      } catch (_) {
        // Ignore a damaged history file.
      }
    }
    _sortTasks();
  }

  void _sortTasks() {
    _tasks.sort((a, b) => (b.createdAt).compareTo(a.createdAt));
  }

  Future<void> _persist() async {
    // Running/queued tasks are saved as paused so an app restart can resume.
    final snapshot = _tasks.map((t) {
      final json = t.toJson();
      if (t.status == DownloadStatus.running ||
          t.status == DownloadStatus.queued) {
        json['status'] = DownloadStatus.paused.name;
      }
      return json;
    }).toList();
    await _services.prefs.setString(_tasksKey, jsonEncode(snapshot));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<String?> _networkBlockReason() async {
    final settings = _services.settings;
    List<ConnectivityResult> results;
    try {
      results = await Connectivity().checkConnectivity();
    } catch (_) {
      return null;
    }
    final hasWifi =
        results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet);
    final hasMobile = results.contains(ConnectivityResult.mobile);
    if (hasWifi) return null;
    if (hasMobile) {
      if (settings.wifiOnly) {
        return 'Wi-Fi only transfers is on. Connect to Wi-Fi to continue.';
      }
      if (!settings.mobileData) {
        return 'Mobile data is turned off in Settings.';
      }
    }
    return null;
  }

  String _sanitizeSegment(String segment) {
    final cleaned = segment
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') return '_';
    return cleaned;
  }

  /// Builds a local path that mirrors the remote folder structure.
  String _localPathFor(TrustedComputer computer, String remotePath) {
    final root = Directory(_services.downloadRoot());
    final safeServer = computer.serverId.replaceAll(
      RegExp(r'[^a-zA-Z0-9_-]'),
      '',
    );
    final shortId = safeServer.length > 8
        ? safeServer.substring(0, 8)
        : safeServer;
    final segments = remotePath
        .split('/')
        .where((s) => s.isNotEmpty)
        .map(_sanitizeSegment)
        .toList();
    if (segments.isEmpty) segments.add('file');
    var candidate = p.joinAll([root.path, shortId, ...segments]);
    // Duplicate file names that already exist on disk get a suffix.
    if (File(candidate).existsSync() &&
        !_tasks.any((t) => t.localPath == candidate)) {
      final dir = p.dirname(candidate);
      final ext = p.extension(candidate);
      final base = p.basenameWithoutExtension(candidate);
      var i = 1;
      while (File(p.join(dir, '$base ($i)$ext')).existsSync()) {
        i++;
      }
      candidate = p.join(dir, '$base ($i)$ext');
    }
    return candidate;
  }

  /// Starts a download for [entry]. Returns the created task id.
  Future<String> start(
    TrustedComputer computer,
    FileEntry entry, {
    ZeniqClient? client,
    bool offline = true,
  }) async {
    if (entry.isDirectory) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'Only files can be downloaded.',
        statusCode: 400,
      );
    }
    final existing = _tasks.where(
      (t) =>
          t.serverId == computer.serverId &&
          t.remotePath == entry.path &&
          t.status == DownloadStatus.completed &&
          File(t.localPath).existsSync(),
    );
    if (existing.isNotEmpty) {
      final task = existing.first;
      if (offline && !task.isOffline) {
        task.isOffline = true;
        await _persist();
        _notify();
      }
      return task.id;
    }
    final now = DateTime.now();
    final task = DownloadTask(
      id: 'd${now.microsecondsSinceEpoch}',
      serverId: computer.serverId,
      remotePath: entry.path,
      name: entry.name,
      localPath: _localPathFor(computer, entry.path),
      totalBytes: entry.size,
      createdAt: now,
      serverModified: entry.modified,
      isOffline: offline,
    );
    _tasks.insert(0, task);
    await _persist();
    _notify();
    final activeClient = client ?? clientProvider?.call();
    if (activeClient != null) {
      unawaited(_run(task, activeClient));
    } else {
      task.status = DownloadStatus.paused;
      task.error = 'Connect to the computer to start this download.';
      _notify();
    }
    return task.id;
  }

  /// Starts multiple downloads one after another in the background.
  Future<void> startBatch(
    TrustedComputer computer,
    List<FileEntry> entries, {
    ZeniqClient? client,
  }) async {
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      await start(computer, entry, client: client);
    }
  }

  void pause(String id) {
    final task = _find(id);
    if (task == null) return;
    if (task.status == DownloadStatus.running ||
        task.status == DownloadStatus.queued) {
      final control = _controls[task.id];
      control?.abort = true;
      final stream = control?.stream;
      if (stream != null) unawaited(stream.abort());
      task.status = DownloadStatus.paused;
      task.speedBytesPerSecond = 0;
      task.error = null;
      _notify();
      unawaited(_persist());
    }
  }

  Future<void> resume(String id, {ZeniqClient? client}) async {
    final task = _find(id);
    if (task == null) return;
    if (task.status != DownloadStatus.paused &&
        task.status != DownloadStatus.failed) {
      return;
    }
    final activeClient = client ?? clientProvider?.call();
    if (activeClient == null) {
      task.status = DownloadStatus.paused;
      task.error = 'Reconnect to the computer to continue.';
      _notify();
      return;
    }
    task.error = null;
    task.status = DownloadStatus.queued;
    _notify();
    await _run(task, activeClient);
  }

  Future<void> retry(String id, {ZeniqClient? client}) =>
      resume(id, client: client);

  Future<void> cancel(String id) async {
    final task = _find(id);
    if (task == null) return;
    final control = _controls[task.id];
    control?.abort = true;
    control?.cancelled = true;
    final stream = control?.stream;
    if (stream != null) unawaited(stream.abort());
    task.status = DownloadStatus.cancelled;
    task.speedBytesPerSecond = 0;
    task.error = null;
    try {
      final part = File(task.partPath);
      if (part.existsSync()) part.deleteSync();
    } catch (_) {}
    _notify();
    await _persist();
  }

  /// Removes a finished/history entry. Keeps the downloaded file on disk.
  Future<void> remove(String id) async {
    final task = _find(id);
    if (task == null) return;
    if (task.status == DownloadStatus.running ||
        task.status == DownloadStatus.queued) {
      await cancel(id);
    }
    _tasks.removeWhere((t) => t.id == id);
    _notify();
    await _persist();
  }

  /// Deletes an offline copy from the phone and removes its task.
  Future<void> deleteOfflineCopy(String id) async {
    final task = _find(id);
    if (task == null) return;
    try {
      final file = File(task.localPath);
      if (file.existsSync()) file.deleteSync();
      final part = File(task.partPath);
      if (part.existsSync()) part.deleteSync();
    } catch (_) {}
    _tasks.removeWhere((t) => t.id == id);
    _notify();
    await _persist();
  }

  /// Copies a completed download to the phone's public Downloads folder.
  /// Returns the visible path, or null when saving failed.
  Future<String?> saveToPhone(String id) async {
    final task = _find(id);
    if (task == null || task.status != DownloadStatus.completed) return null;
    if (!File(task.localPath).existsSync()) return null;
    final saved = await PhoneStorage.saveToDownloads(
      task.localPath,
      task.name,
    );
    if (saved != null) {
      task.savedPath = saved;
      _notify();
      await _persist();
    }
    return saved;
  }

  Future<void> setOffline(String id, bool value) async {
    final task = _find(id);
    if (task == null || task.status != DownloadStatus.completed) return;
    task.isOffline = value;
    _notify();
    await _persist();
  }

  Future<void> clearHistory() async {
    _tasks.removeWhere(
      (t) =>
          t.status == DownloadStatus.completed && !t.isOffline ||
          t.status == DownloadStatus.failed ||
          t.status == DownloadStatus.cancelled,
    );
    _notify();
    await _persist();
  }

  /// Finds a completed local copy for a remote path.
  DownloadTask? completedFor(String serverId, String remotePath) {
    for (final t in _tasks) {
      if (t.serverId == serverId &&
          t.remotePath == remotePath &&
          t.status == DownloadStatus.completed &&
          File(t.localPath).existsSync()) {
        return t;
      }
    }
    return null;
  }

  /// True when the remote file is newer or has a different size than the
  /// offline copy.
  bool isOutdated(DownloadTask task, FileEntry remote) {
    if (task.status != DownloadStatus.completed) return false;
    if (remote.size != task.totalBytes) return true;
    final remoteModified = remote.modified.toUtc();
    final saved = task.serverModified?.toUtc();
    if (saved == null) return false;
    final diff = remoteModified.difference(saved).inSeconds.abs();
    return diff > 2;
  }

  DownloadTask? _find(String id) {
    for (final t in _tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  Future<void> _run(DownloadTask task, ZeniqClient client) async {
    if (_controls.containsKey(task.id)) return;
    final blockReason = await _networkBlockReason();
    if (blockReason != null) {
      task.status = DownloadStatus.paused;
      task.error = blockReason;
      _notify();
      await _persist();
      return;
    }
    final control = _RunControl();
    _controls[task.id] = control;
    task.status = DownloadStatus.running;
    task.error = null;
    task.speedBytesPerSecond = 0;
    _notify();

    IOSink? sink;
    try {
      final part = File(task.partPath);
      await part.parent.create(recursive: true);
      var offset = 0;
      var append = false;
      if (part.existsSync() && task.receivedBytes > 0) {
        final partLength = part.lengthSync();
        if (partLength >= task.receivedBytes) {
          offset = task.receivedBytes;
          append = true;
        } else {
          task.receivedBytes = 0;
        }
      }

      ApiStream stream;
      try {
        stream = await client.openDownload(
          task.remotePath,
          range: offset > 0 ? 'bytes=$offset-' : null,
        );
      } on ZeniqException catch (e) {
        if (e.code == ZeniqErrorCode.rangeNotSatisfiable && offset > 0) {
          // The file changed or was replaced. Start again from the beginning.
          offset = 0;
          append = false;
          task.receivedBytes = 0;
          stream = await client.openDownload(task.remotePath);
        } else {
          rethrow;
        }
      }
      control.stream = stream;
      if (control.abort) {
        await stream.abort();
        _finishAborted(task, control);
        return;
      }

      final etag = stream.headers.value('etag');
      final contentRange = stream.headers.value('content-range');
      if (offset > 0) {
        // Resume only when the server confirmed the same file version.
        final sameVersion =
            stream.statusCode == 206 && task.etag != null && etag == task.etag;
        if (!sameVersion) {
          await stream.abort();
          offset = 0;
          append = false;
          task.receivedBytes = 0;
          stream = await client.openDownload(task.remotePath);
          control.stream = stream;
        }
      }
      if (offset == 0) {
        task.etag = stream.headers.value('etag');
        final totalHeader = stream.headers.value('content-length');
        final total = int.tryParse(totalHeader ?? '');
        if (total != null && total >= 0) task.totalBytes = total;
      } else if (contentRange != null) {
        final total = int.tryParse(contentRange.split('/').last);
        if (total != null && total > 0) task.totalBytes = total;
      }

      sink = part.openWrite(mode: append ? FileMode.append : FileMode.write);
      var lastTick = DateTime.now();
      var bytesSinceTick = 0;
      final hasher = _HashingSink();
      final hashSink = sha256.startChunkedConversion(hasher);

      await for (final chunk in stream.stream) {
        if (control.abort) break;
        sink.add(chunk);
        hashSink.add(chunk);
        task.receivedBytes += chunk.length;
        bytesSinceTick += chunk.length;
        final now = DateTime.now();
        final elapsed = now.difference(lastTick).inMilliseconds;
        if (elapsed >= 250) {
          final instant = bytesSinceTick * 1000 / elapsed;
          task.speedBytesPerSecond = task.speedBytesPerSecond == 0
              ? instant
              : task.speedBytesPerSecond * 0.6 + instant * 0.4;
          lastTick = now;
          bytesSinceTick = 0;
          _notify();
        }
      }

      if (control.abort) {
        await sink.flush();
        await sink.close();
        sink = null;
        hashSink.close();
        if (control.cancelled) {
          task.status = DownloadStatus.cancelled;
          task.speedBytesPerSecond = 0;
          task.error = null;
          _deleteQuietly(part);
        } else {
          task.status = DownloadStatus.paused;
          task.speedBytesPerSecond = 0;
          task.error = null;
        }
        _notify();
        await _persist();
        return;
      }

      await sink.flush();
      await sink.close();
      sink = null;
      hashSink.close();
      task.sha256 = hasher.value.toString();

      if (task.totalBytes > 0 && task.receivedBytes != task.totalBytes) {
        throw ZeniqException(
          ZeniqErrorCode.network,
          'The download was interrupted before all bytes arrived. Tap Resume to continue.',
          statusCode: 0,
        );
      }
      final target = File(task.localPath);
      if (target.existsSync()) target.deleteSync();
      await part.rename(task.localPath);
      task.status = DownloadStatus.completed;
      task.speedBytesPerSecond = 0;
      task.completedAt = DateTime.now();
      task.updatedAt = DateTime.now();
      task.error = null;
      _notify();
      await _persist();
      // Make the finished file visible in the phone's Downloads folder.
      if (task.savedPath == null) {
        final saved = await PhoneStorage.saveToDownloads(
          task.localPath,
          task.name,
        );
        if (saved != null) {
          task.savedPath = saved;
          _notify();
          await _persist();
        }
      }
    } on ZeniqException catch (e) {
      if (control.abort) {
        if (control.cancelled) {
          task.status = DownloadStatus.cancelled;
        } else {
          task.status = DownloadStatus.paused;
        }
        task.speedBytesPerSecond = 0;
        task.error = null;
      } else {
        task.status = DownloadStatus.failed;
        task.speedBytesPerSecond = 0;
        task.error = e.message;
      }
      _notify();
      await _persist();
    } catch (_) {
      task.status = control.abort
          ? DownloadStatus.paused
          : DownloadStatus.failed;
      task.speedBytesPerSecond = 0;
      task.error = control.abort
          ? null
          : 'The download stopped unexpectedly. Tap Retry to continue.';
      _notify();
      await _persist();
    } finally {
      try {
        await sink?.flush();
        await sink?.close();
      } catch (_) {}
      _controls.remove(task.id);
    }
  }

  void _finishAborted(DownloadTask task, _RunControl control) {
    if (control.cancelled) {
      task.status = DownloadStatus.cancelled;
      _deleteQuietly(File(task.partPath));
    } else {
      task.status = DownloadStatus.paused;
    }
    task.speedBytesPerSecond = 0;
    _notify();
    unawaited(_persist());
  }

  void _deleteQuietly(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    for (final c in _controls.values) {
      c.abort = true;
    }
    super.dispose();
  }
}

class _RunControl {
  bool abort = false;
  bool cancelled = false;
  ApiStream? stream;
}

class _HashingSink implements Sink<Digest> {
  Digest? _value;
  Digest get value => _value ?? sha256.convert(const []);

  @override
  void add(Digest data) {
    _value = data;
  }

  @override
  void close() {}
}
