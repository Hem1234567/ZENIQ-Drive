import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';
import 'package:zeniq_authentication/authentication.dart';
import 'package:zeniq_shared_core/shared_core.dart';

/// One activity log entry.
class ActivityLogEntry {
  const ActivityLogEntry({
    required this.id,
    required this.time,
    required this.level,
    required this.message,
  });

  final int id;
  final DateTime time;
  final String level;
  final String message;

  Map<String, dynamic> toJson() => {
    'id': id,
    'time': time.toUtc().toIso8601String(),
    'level': level,
    'message': message,
  };
}

/// Local SQLite database of the Windows app: settings, devices, logs,
/// transfer history and the cached file index.
class ZeniqDatabase implements DeviceStore {
  ZeniqDatabase._(this._db);

  final Database _db;

  /// Opens (or creates) the database file.
  factory ZeniqDatabase.open(String path) {
    final db = sqlite3.open(path);
    _init(db, persistent: true);
    return ZeniqDatabase._(db);
  }

  /// In-memory database, used by tests.
  factory ZeniqDatabase.inMemory() {
    final db = sqlite3.openInMemory();
    _init(db, persistent: false);
    return ZeniqDatabase._(db);
  }

  static void _init(Database db, {required bool persistent}) {
    if (persistent) {
      db.execute('PRAGMA journal_mode=WAL');
      db.execute('PRAGMA synchronous=NORMAL');
    }
    db.execute('PRAGMA foreign_keys=ON');
    db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS devices (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        device_type TEXT NOT NULL,
        platform TEXT NOT NULL,
        ip_address TEXT,
        paired_at TEXT NOT NULL,
        last_connected_at TEXT,
        permissions TEXT NOT NULL,
        revoked INTEGER NOT NULL DEFAULT 0,
        token_hash TEXT NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS activity_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        time TEXT NOT NULL,
        level TEXT NOT NULL,
        message TEXT NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS transfers (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        remote_path TEXT NOT NULL,
        direction TEXT NOT NULL,
        status TEXT NOT NULL,
        total_bytes INTEGER NOT NULL,
        transferred_bytes INTEGER NOT NULL,
        device_id TEXT,
        device_name TEXT,
        error TEXT,
        started_at TEXT,
        finished_at TEXT
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS file_index (
        path TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        is_directory INTEGER NOT NULL,
        size INTEGER NOT NULL,
        modified TEXT NOT NULL,
        kind TEXT NOT NULL
      )
    ''');
  }

  void close() {
    if (_open) {
      _open = false;
      _db.close();
    }
  }

  bool _open = true;

  void _checkOpen() {
    if (!_open) throw StateError('Database is closed.');
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  String? getSetting(String key) {
    _checkOpen();
    final rows = _db.select('SELECT value FROM settings WHERE key = ?', [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  void setSetting(String key, String value) {
    _checkOpen();
    _db.execute(
      'INSERT INTO settings(key, value) VALUES(?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      [key, value],
    );
  }

  Map<String, String> allSettings() {
    _checkOpen();
    final rows = _db.select('SELECT key, value FROM settings');
    return {
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
  }

  void deleteSetting(String key) {
    _checkOpen();
    _db.execute('DELETE FROM settings WHERE key = ?', [key]);
  }

  /// Removes all settings. Device pairings and logs are kept unless the
  /// caller clears them separately.
  void clearSettings() {
    _checkOpen();
    _db.execute('DELETE FROM settings');
  }

  // ---------------------------------------------------------------------------
  // DeviceStore
  // ---------------------------------------------------------------------------

  @override
  Future<void> upsert(DeviceRecord record) async {
    _checkOpen();
    final d = record.device;
    _db.execute(
      'INSERT INTO devices(id, name, device_type, platform, ip_address, '
      'paired_at, last_connected_at, permissions, revoked, token_hash) '
      'VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET name = excluded.name, '
      'device_type = excluded.device_type, platform = excluded.platform, '
      'ip_address = excluded.ip_address, paired_at = excluded.paired_at, '
      'last_connected_at = excluded.last_connected_at, '
      'permissions = excluded.permissions, revoked = excluded.revoked, '
      'token_hash = excluded.token_hash',
      [
        d.id,
        d.name,
        d.deviceType,
        d.platform,
        d.ipAddress,
        d.pairedAt.toUtc().toIso8601String(),
        d.lastConnectedAt?.toUtc().toIso8601String(),
        jsonEncode(d.permissions.toJson()),
        d.revoked ? 1 : 0,
        record.tokenHash,
      ],
    );
  }

  @override
  Future<DeviceRecord?> findById(String id) async {
    _checkOpen();
    final rows = _db.select('SELECT * FROM devices WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    return _recordFromRow(rows.first);
  }

  @override
  Future<List<DeviceRecord>> list() async {
    _checkOpen();
    final rows = _db.select('SELECT * FROM devices ORDER BY paired_at DESC');
    return rows.map(_recordFromRow).toList();
  }

  DeviceRecord _recordFromRow(Row row) {
    final permissions = _decodePermissions(row['permissions'] as String?);
    final device = PairedDevice(
      id: row['id'] as String,
      name: row['name'] as String,
      deviceType: row['device_type'] as String,
      platform: row['platform'] as String,
      ipAddress: row['ip_address'] as String?,
      pairedAt:
          DateTime.tryParse(row['paired_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastConnectedAt: DateTime.tryParse(
        row['last_connected_at'] as String? ?? '',
      ),
      permissions: permissions,
      revoked: (row['revoked'] as int? ?? 0) != 0,
    );
    return DeviceRecord(device: device, tokenHash: row['token_hash'] as String);
  }

  PermissionSet _decodePermissions(String? raw) {
    if (raw == null || raw.isEmpty) return PermissionSet.readOnly;
    try {
      return PermissionSet.fromJson(jsonDecode(raw));
    } catch (_) {
      return PermissionSet.readOnly;
    }
  }

  @override
  Future<void> setRevoked(String id, bool revoked) async {
    _checkOpen();
    _db.execute('UPDATE devices SET revoked = ? WHERE id = ?', [
      revoked ? 1 : 0,
      id,
    ]);
  }

  @override
  Future<void> remove(String id) async {
    _checkOpen();
    _db.execute('DELETE FROM devices WHERE id = ?', [id]);
  }

  @override
  Future<void> removeAll() async {
    _checkOpen();
    _db.execute('DELETE FROM devices');
  }

  @override
  Future<void> updateLastConnected(
    String id, {
    required DateTime time,
    String? ipAddress,
  }) async {
    _checkOpen();
    if (ipAddress != null) {
      _db.execute(
        'UPDATE devices SET last_connected_at = ?, ip_address = ? WHERE id = ?',
        [time.toUtc().toIso8601String(), ipAddress, id],
      );
    } else {
      _db.execute('UPDATE devices SET last_connected_at = ? WHERE id = ?', [
        time.toUtc().toIso8601String(),
        id,
      ]);
    }
  }

  @override
  Future<void> updatePermissions(String id, PermissionSet permissions) async {
    _checkOpen();
    _db.execute('UPDATE devices SET permissions = ? WHERE id = ?', [
      jsonEncode(permissions.toJson()),
      id,
    ]);
  }

  @override
  Future<void> updateName(String id, String name) async {
    _checkOpen();
    _db.execute('UPDATE devices SET name = ? WHERE id = ?', [name, id]);
  }

  // ---------------------------------------------------------------------------
  // Activity logs
  // ---------------------------------------------------------------------------

  void addLog(String level, String message) {
    _checkOpen();
    final safeLevel = level == 'error' || level == 'warning' ? level : 'info';
    final safeMessage = message.length > 500
        ? message.substring(0, 500)
        : message;
    _db.execute(
      'INSERT INTO activity_logs(time, level, message) VALUES(?, ?, ?)',
      [DateTime.now().toUtc().toIso8601String(), safeLevel, safeMessage],
    );
    // Keep the log bounded.
    _db.execute(
      'DELETE FROM activity_logs WHERE id NOT IN '
      '(SELECT id FROM activity_logs ORDER BY id DESC LIMIT 2000)',
    );
  }

  List<ActivityLogEntry> logs({int limit = 200, int offset = 0}) {
    _checkOpen();
    final rows = _db.select(
      'SELECT * FROM activity_logs ORDER BY id DESC LIMIT ? OFFSET ?',
      [limit.clamp(1, 1000), offset],
    );
    return rows
        .map(
          (r) => ActivityLogEntry(
            id: r['id'] as int,
            time:
                DateTime.tryParse(r['time'] as String? ?? '')?.toLocal() ??
                DateTime.fromMillisecondsSinceEpoch(0),
            level: r['level'] as String? ?? 'info',
            message: r['message'] as String? ?? '',
          ),
        )
        .toList();
  }

  void clearLogs() {
    _checkOpen();
    _db.execute('DELETE FROM activity_logs');
  }

  // ---------------------------------------------------------------------------
  // Transfer history
  // ---------------------------------------------------------------------------

  void saveTransfer(TransferSnapshot t) {
    _checkOpen();
    _db.execute(
      'INSERT INTO transfers(id, name, remote_path, direction, status, '
      'total_bytes, transferred_bytes, device_id, device_name, error, '
      'started_at, finished_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET status = excluded.status, '
      'total_bytes = excluded.total_bytes, '
      'transferred_bytes = excluded.transferred_bytes, error = excluded.error, '
      'finished_at = excluded.finished_at',
      [
        t.id,
        t.name,
        t.remotePath,
        t.direction.wire,
        t.status.wire,
        t.totalBytes,
        t.transferredBytes,
        t.deviceId,
        t.deviceName,
        t.error,
        t.startedAt?.toUtc().toIso8601String(),
        t.finishedAt?.toUtc().toIso8601String(),
      ],
    );
  }

  List<TransferSnapshot> recentTransfers({int limit = 100}) {
    _checkOpen();
    final rows = _db.select(
      'SELECT * FROM transfers ORDER BY COALESCE(finished_at, started_at) DESC '
      'LIMIT ?',
      [limit.clamp(1, 500)],
    );
    return rows
        .map(
          (r) => TransferSnapshot(
            id: r['id'] as String,
            name: r['name'] as String,
            remotePath: r['remote_path'] as String,
            direction: TransferDirection.fromWire(r['direction'] as String?),
            status: TransferStatus.fromWire(r['status'] as String?),
            totalBytes: r['total_bytes'] as int? ?? 0,
            transferredBytes: r['transferred_bytes'] as int? ?? 0,
            speedBytesPerSecond: 0,
            deviceId: r['device_id'] as String?,
            deviceName: r['device_name'] as String?,
            error: r['error'] as String?,
            startedAt: DateTime.tryParse(r['started_at'] as String? ?? ''),
            finishedAt: DateTime.tryParse(r['finished_at'] as String? ?? ''),
          ),
        )
        .toList();
  }

  void clearTransfers() {
    _checkOpen();
    _db.execute('DELETE FROM transfers');
  }

  // ---------------------------------------------------------------------------
  // File index cache
  // ---------------------------------------------------------------------------

  void replaceIndex(List<FileEntry> entries) {
    _checkOpen();
    _db.execute('BEGIN IMMEDIATE');
    try {
      _db.execute('DELETE FROM file_index');
      final stmt = _db.prepare(
        'INSERT INTO file_index(path, name, is_directory, size, modified, kind) '
        'VALUES(?, ?, ?, ?, ?, ?)',
      );
      try {
        for (final e in entries) {
          stmt.execute([
            e.path,
            e.name,
            e.isDirectory ? 1 : 0,
            e.size,
            e.modified.toUtc().toIso8601String(),
            e.kind.wire,
          ]);
        }
      } finally {
        stmt.close();
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  List<FileEntry> loadIndex() {
    _checkOpen();
    final rows = _db.select('SELECT * FROM file_index');
    return rows.map((r) {
      final name = r['name'] as String;
      final isDir = (r['is_directory'] as int? ?? 0) != 0;
      return FileEntry(
        path: r['path'] as String,
        name: name,
        isDirectory: isDir,
        size: r['size'] as int? ?? 0,
        modified:
            DateTime.tryParse(r['modified'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        mimeType: isDir ? null : FileTypes.mimeFor(name),
        extension: isDir ? '' : FileTypes.extensionOf(name),
        kind: isDir ? FileKind.folder : FileKind.fromWire(r['kind'] as String?),
      );
    }).toList();
  }

  void clearIndex() {
    _checkOpen();
    _db.execute('DELETE FROM file_index');
  }
}
