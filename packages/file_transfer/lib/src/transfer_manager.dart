import 'dart:async';

import 'package:zeniq_shared_core/shared_core.dart';

/// Tracks active and recent transfers for the Windows dashboard and devices.
class TransferManager {
  TransferManager({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Map<String, _Tracked> _active = {};
  final List<TransferSnapshot> _recent = [];
  final StreamController<TransferSnapshot> _events =
      StreamController<TransferSnapshot>.broadcast();
  int _counter = 0;

  static const int _recentLimit = 60;
  static const Duration _emitInterval = Duration(milliseconds: 250);

  Stream<TransferSnapshot> get events => _events.stream;

  List<TransferSnapshot> get active =>
      _active.values.map((t) => t.snapshot).toList(growable: false);

  /// Completed, failed and cancelled transfers, newest first.
  List<TransferSnapshot> get recent => List.unmodifiable(_recent);

  int get activeCount => _active.length;

  double get totalSpeedBytesPerSecond =>
      _active.values.fold(0.0, (sum, t) => sum + t.speed);

  TransferSnapshot? byId(String id) => _active[id]?.snapshot;

  /// Registers a new transfer and returns its id.
  String start({
    required String name,
    required String remotePath,
    required TransferDirection direction,
    required int totalBytes,
    String? deviceId,
    String? deviceName,
  }) {
    final id = 't${DateTime.now().microsecondsSinceEpoch}-${_counter++}';
    final tracked = _Tracked(
      TransferSnapshot(
        id: id,
        name: name,
        remotePath: remotePath,
        direction: direction,
        status: TransferStatus.running,
        totalBytes: totalBytes < 0 ? 0 : totalBytes,
        transferredBytes: 0,
        speedBytesPerSecond: 0,
        deviceId: deviceId,
        deviceName: deviceName,
        startedAt: _now(),
      ),
      _now(),
    );
    _active[id] = tracked;
    _publish(tracked, force: true);
    return id;
  }

  /// Updates progress. [transferredBytes] is an absolute byte count.
  void update(String id, {int? transferredBytes, int? totalBytes}) {
    final t = _active[id];
    if (t == null) return;
    var snapshot = t.snapshot;
    if (totalBytes != null && totalBytes >= 0) {
      snapshot = snapshot.copyWith(totalBytes: totalBytes);
    }
    if (transferredBytes != null) {
      final now = _now();
      final elapsedMs = now.difference(t.lastSampleTime).inMilliseconds;
      final delta = transferredBytes - snapshot.transferredBytes;
      if (elapsedMs > 0 && delta >= 0) {
        final instant = delta * 1000 / elapsedMs;
        // Exponential moving average keeps the speed readable.
        t.speed = t.speed == 0 ? instant : (t.speed * 0.65 + instant * 0.35);
      }
      t.lastSampleTime = now;
      snapshot = snapshot.copyWith(
        transferredBytes: transferredBytes,
        speedBytesPerSecond: t.speed,
      );
    }
    t.snapshot = snapshot;
    _publish(t, force: false);
  }

  void complete(String id) => _finish(id, TransferStatus.completed);

  void fail(String id, String message) =>
      _finish(id, TransferStatus.failed, error: message);

  void cancel(String id) => _finish(id, TransferStatus.cancelled);

  void _finish(String id, TransferStatus status, {String? error}) {
    final t = _active.remove(id);
    if (t == null) return;
    final finished = t.snapshot.copyWith(
      status: status,
      speedBytesPerSecond: 0,
      error: error,
      finishedAt: _now(),
      transferredBytes: status == TransferStatus.completed
          ? (t.snapshot.totalBytes > 0
                ? t.snapshot.totalBytes
                : t.snapshot.transferredBytes)
          : t.snapshot.transferredBytes,
    );
    t.snapshot = finished;
    t.lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
    _recent.insert(0, finished);
    if (_recent.length > _recentLimit)
      _recent.removeRange(_recentLimit, _recent.length);
    if (!_events.isClosed) _events.add(finished);
  }

  void _publish(_Tracked t, {required bool force}) {
    final now = _now();
    if (!force && now.difference(t.lastEmit) < _emitInterval) return;
    t.lastEmit = now;
    if (!_events.isClosed) _events.add(t.snapshot);
  }

  /// Marks interrupted active transfers as failed (server stop).
  void failAll(String message) {
    for (final id in _active.keys.toList()) {
      fail(id, message);
    }
  }

  Future<void> dispose() async {
    _active.clear();
    await _events.close();
  }
}

class _Tracked {
  _Tracked(this.snapshot, this.lastSampleTime)
    : lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

  TransferSnapshot snapshot;
  DateTime lastSampleTime;
  DateTime lastEmit;
  double speed = 0;
}
