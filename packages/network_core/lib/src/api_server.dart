import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:zeniq_authentication/authentication.dart';
import 'package:zeniq_file_management/file_management.dart';
import 'package:zeniq_file_transfer/file_transfer.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'tls_identity.dart';
import 'ws_hub.dart';

typedef ServerLog = void Function(String level, String message);

/// Embedded HTTPS + WebSocket server for ZENIQ Drive.
class ApiServer {
  ApiServer({
    required this.files,
    required this.transfers,
    required this.downloads,
    required this.uploads,
    required this.pairing,
    required this.devices,
    required this.tokens,
    required this.identity,
    required this.serverId,
    required this.serverName,
    required this.uploadsEnabled,
    this.adminSecret,
    this.port = ZeniqProtocol.defaultPort,
    this.bindAddress,
    this.onLog,
  }) : _pairLimiter = RateLimiter(
         maxAttempts: 12,
         window: const Duration(minutes: 1),
         lockout: const Duration(minutes: 5),
       ),
       _pollLimiter = RateLimiter(
         maxAttempts: 240,
         window: const Duration(minutes: 1),
         lockout: const Duration(minutes: 1),
       ),
       _authLimiter = RateLimiter(
         maxAttempts: 30,
         window: const Duration(minutes: 1),
         lockout: const Duration(minutes: 5),
       );

  final FileManagementService files;
  final TransferManager transfers;
  final DownloadService downloads;
  final UploadService uploads;
  final PairingService pairing;
  final DeviceStore devices;
  final TokenService tokens;
  final TlsIdentity identity;

  /// Stable random id of this computer.
  final String serverId;

  /// Current display name of this computer (can change in settings).
  final String Function() serverName;
  final bool Function() uploadsEnabled;

  /// Secret for loopback-only admin endpoints. When null the endpoints are
  /// disabled. The Windows app generates one at startup.
  final String? adminSecret;

  final int port;
  final InternetAddress? bindAddress;
  final ServerLog? onLog;

  final WebSocketHub _hub = WebSocketHub();
  final RateLimiter _pairLimiter;
  final RateLimiter _pollLimiter;
  final RateLimiter _authLimiter;

  HttpServer? _server;
  int _boundPort = 0;

  StreamSubscription<FileChangeEvent>? _fileSub;
  StreamSubscription<FolderChangeNotice>? _folderSub;
  StreamSubscription<TransferSnapshot>? _transferSub;
  Timer? _housekeeping;

  final List<FileChangeEvent> _pendingEvents = [];
  Timer? _eventFlush;
  bool _eventOverflow = false;

  final StreamController<void> _devicesChanged =
      StreamController<void>.broadcast();
  StreamSubscription<void>? _hubSub;

  bool get isRunning => _server != null;
  int get boundPort => _boundPort;
  InternetAddress? get address => _server?.address;

  /// Fires when a device connects, disconnects or changes.
  Stream<void> get onDevicesChanged => _devicesChanged.stream;

  WebSocketHub get hub => _hub;

  bool isDeviceConnected(String deviceId) => _hub.isConnected(deviceId);

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  Future<void> start({
    InternetAddress? address,
    int? port,
    TlsIdentity? identityOverride,
  }) async {
    if (_server != null) return;
    final bind = address ?? bindAddress ?? InternetAddress.anyIPv4;
    final context = (identityOverride ?? identity).createServerContext();
    final handler = const shelf.Pipeline()
        .addMiddleware(_errorMiddleware())
        .addMiddleware(_securityHeaders())
        .addMiddleware(_loggingMiddleware())
        .addHandler(_router().call);

    HttpServer server;
    try {
      server = await shelf_io.serve(
        handler,
        bind,
        port ?? this.port,
        securityContext: context,
        shared: false,
      );
    } on SocketException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'Port ${port ?? this.port} is already in use. Choose another port in Settings.',
        statusCode: 409,
        detail: e.message,
      );
    }
    server.autoCompress = false;
    _server = server;
    _boundPort = server.port;
    _wireStreams();
    _log(
      'info',
      'HTTPS server listening on ${server.address.address}:$_boundPort',
    );
  }

  void _wireStreams() {
    _fileSub = files.changes.listen(_onFileChanged);
    _folderSub = files.folderNotices.listen(_onFolderChanged);
    _transferSub = transfers.events.listen(_onTransfer);
    _hubSub = _hub.onChange.listen((_) {
      _notifyDevicesChanged();
      final rev = _revision();
      for (final id in _hub.connectedDeviceIds) {
        _hub.sendToDevice(id, {
          'type': 'presence',
          'connectedDevices': _hub.connectedDeviceIds.length,
          'revision': rev,
        });
      }
    });
    _housekeeping?.cancel();
    _housekeeping = Timer.periodic(const Duration(seconds: 30), (_) {
      pairing.expireOld();
      _pairLimiter.prune();
      _pollLimiter.prune();
      _authLimiter.prune();
      uploads.cleanupExpired();
      uploads.cleanupStaging();
    });
  }

  int _revision() => files.revision;

  Future<void> stop() async {
    if (_server == null) return;
    _housekeeping?.cancel();
    _housekeeping = null;
    await _fileSub?.cancel();
    await _folderSub?.cancel();
    await _transferSub?.cancel();
    await _hubSub?.cancel();
    _fileSub = _folderSub = _transferSub = _hubSub = null;
    _eventFlush?.cancel();
    _eventFlush = null;
    _pendingEvents.clear();
    _eventOverflow = false;
    transfers.failAll('Sharing stopped.');
    await uploads.dispose();
    await _hub.closeAll();
    final server = _server;
    _server = null;
    await server?.close(force: true);
    _log('info', 'HTTPS server stopped.');
  }

  Future<void> dispose() async {
    await stop();
    await _hub.dispose();
    await _devicesChanged.close();
  }

  // ---------------------------------------------------------------------------
  // Event fan-out
  // ---------------------------------------------------------------------------

  void _onFileChanged(FileChangeEvent event) {
    if (event.type == FileChangeType.resync) {
      _pendingEvents
        ..clear()
        ..add(event);
      _eventOverflow = false;
    } else if (!_eventOverflow) {
      _pendingEvents.add(event);
      if (_pendingEvents.length > 2000) {
        _eventOverflow = true;
        _pendingEvents
          ..clear()
          ..add(
            FileChangeEvent(
              type: FileChangeType.resync,
              path: '',
              time: DateTime.now(),
            ),
          );
      }
    }
    _eventFlush ??= Timer(const Duration(milliseconds: 80), _flushEvents);
  }

  void _flushEvents() {
    _eventFlush = null;
    if (_pendingEvents.isEmpty) return;
    final batch = List<FileChangeEvent>.of(_pendingEvents);
    _pendingEvents.clear();
    _eventOverflow = false;
    _hub.broadcast({
      'type': ZeniqProtocol.wsFileChanges,
      'events': batch.map((e) => e.toJson()).toList(),
      'revision': _revision(),
    });
  }

  void _onFolderChanged(FolderChangeNotice notice) {
    _hub.broadcast({
      'type': ZeniqProtocol.wsFolderChanged,
      'notice': notice.toJson(),
    });
  }

  void _onTransfer(TransferSnapshot snapshot) {
    if (snapshot.status.isActive) {
      _hub.broadcast({
        'type': ZeniqProtocol.wsTransfer,
        'transfer': snapshot.toJson(),
      });
    } else {
      _hub.broadcast({
        'type': ZeniqProtocol.wsTransfer,
        'transfer': snapshot.toJson(),
      });
    }
  }

  void _notifyDevicesChanged() {
    if (!_devicesChanged.isClosed) _devicesChanged.add(null);
  }

  // ---------------------------------------------------------------------------
  // Windows-side operations (also exposed through loopback admin endpoints)
  // ---------------------------------------------------------------------------

  PairGrant _enrichGrant(PairGrant g) => PairGrant(
    deviceId: g.deviceId,
    token: g.token,
    serverId: serverId,
    serverName: serverName(),
    fingerprint: identity.fingerprint,
    sharedFolderName: files.folderName,
    permissions: g.permissions,
  );

  List<PendingPairRequest> pendingPairingRequests() =>
      pairing.pendingRequests();

  Future<PairGrant> approvePairing(
    String requestId, {
    PermissionSet? permissions,
  }) async {
    final grant = await pairing.approve(requestId, permissions: permissions);
    _notifyDevicesChanged();
    _log('info', 'Pairing approved. Device id: ${grant.deviceId}');
    return _enrichGrant(grant);
  }

  void rejectPairing(String requestId) {
    pairing.reject(requestId);
    _log('info', 'Pairing rejected.');
  }

  Future<List<PairedDevice>> listDevices() async {
    final records = await devices.list();
    final result = <PairedDevice>[];
    for (final r in records) {
      final active = transfers.active
          .where((t) => t.deviceId == r.device.id)
          .length;
      result.add(
        r.device.copyWith(
          connected: _hub.isConnected(r.device.id),
          activeTransfers: active,
        ),
      );
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  /// Closes the live sessions of a device but keeps its pairing.
  Future<void> disconnectDevice(String deviceId) async {
    await _hub.disconnectDevice(
      deviceId,
      closeCode: 4000,
      closeReason: 'disconnected',
    );
    _notifyDevicesChanged();
    _log('info', 'Device disconnected: $deviceId');
  }

  Future<void> revokeDevice(String deviceId, {bool remove = false}) async {
    await _hub.disconnectDevice(
      deviceId,
      finalMessage: {
        'type': ZeniqProtocol.wsRevoked,
        'message': 'This device was revoked by the computer owner.',
      },
    );
    if (remove) {
      await devices.remove(deviceId);
    } else {
      await devices.setRevoked(deviceId, true);
    }
    _notifyDevicesChanged();
    _log('info', 'Device revoked: $deviceId');
  }

  Future<void> restoreDevice(String deviceId) async {
    await devices.setRevoked(deviceId, false);
    _notifyDevicesChanged();
  }

  Future<void> renameDevice(String deviceId, String newName) async {
    final name = _cleanDeviceName(newName);
    if ((await devices.findById(deviceId)) == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Device not found.',
        statusCode: 404,
      );
    }
    await devices.updateName(deviceId, name);
    _notifyDevicesChanged();
  }

  Future<void> updateDevicePermissions(
    String deviceId,
    PermissionSet permissions,
  ) async {
    if ((await devices.findById(deviceId)) == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Device not found.',
        statusCode: 404,
      );
    }
    await devices.updatePermissions(deviceId, permissions);
    _notifyDevicesChanged();
  }

  Future<void> removeAllDevices() async {
    final records = await devices.list();
    for (final r in records) {
      await _hub.disconnectDevice(
        r.device.id,
        finalMessage: {
          'type': ZeniqProtocol.wsRevoked,
          'message': 'This device was removed by the computer owner.',
        },
      );
    }
    await devices.removeAll();
    _notifyDevicesChanged();
    _log('info', 'All paired devices removed.');
  }

  // ---------------------------------------------------------------------------
  // HTTP plumbing
  // ---------------------------------------------------------------------------

  Router _router() {
    final r = Router(
      notFoundHandler: (request) => _errorResponse(
        ZeniqException(
          ZeniqErrorCode.notFound,
          'Endpoint not found.',
          statusCode: 404,
        ),
      ),
    );

    r.get('${ZeniqProtocol.apiBase}${ZeniqProtocol.info}', _info);
    r.get('${ZeniqProtocol.apiBase}${ZeniqProtocol.health}', _health);
    r.post(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.pairRequest}',
      _pairRequest,
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.pairStatus}/<requestId>',
      _pairStatus,
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.authVerify}',
      _authedAny(_verify),
    );
    r.get('${ZeniqProtocol.apiBase}${ZeniqProtocol.ws}', _ws);

    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.folder}',
      _authed(DevicePermission.browse, (req, auth) async {
        return _json(200, files.info().toJson());
      }),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesList}',
      _authed(DevicePermission.browse, _filesList),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesSearch}',
      _authed(DevicePermission.browse, _filesSearch),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesMeta}',
      _authed(DevicePermission.browse, _filesMeta),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesRecent}',
      _authed(DevicePermission.browse, (req, auth) async {
        final limit = _intParam(req, 'limit', fallback: 20, min: 1, max: 100);
        return _json(200, {
          'entries': files.recent(limit: limit).map((e) => e.toJson()).toList(),
          'revision': _revision(),
        });
      }),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesThumbnail}',
      _authed(DevicePermission.preview, _filesThumbnail),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesPreview}',
      _authed(DevicePermission.preview, _filesPreview),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesDownload}',
      _authed(DevicePermission.download, _filesDownload),
    );
    r.post(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesFolder}',
      _authed(DevicePermission.createFolder, _filesFolder),
    );
    r.post(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesRename}',
      _authed(DevicePermission.rename, _filesRename),
    );
    r.post(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesMove}',
      _authed(DevicePermission.move, _filesMove),
    );
    r.delete(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.filesDelete}',
      _authed(DevicePermission.delete, _filesDelete),
    );

    r.post(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.uploadInit}',
      _authed(DevicePermission.upload, _uploadInit),
    );
    r.put(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.uploads}/<id>',
      _authed(DevicePermission.upload, _uploadAppend),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.uploads}/<id>',
      _authed(DevicePermission.upload, _uploadStatus),
    );
    r.post(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.uploads}/<id>/complete',
      _authed(DevicePermission.upload, _uploadComplete),
    );
    r.delete(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.uploads}/<id>',
      _authed(DevicePermission.upload, _uploadCancel),
    );

    // Loopback-only admin API.
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.adminDevices}',
      _admin(_adminListDevices),
    );
    r.delete(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.adminDevices}',
      _admin(_adminRemoveAll),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.adminDevices}/<id>',
      _admin(_adminGetDevice),
    );
    r.patch(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.adminDevices}/<id>',
      _admin(_adminPatchDevice),
    );
    r.delete(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.adminDevices}/<id>',
      _admin(_adminDeleteDevice),
    );
    r.post(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.adminDevices}/<id>/revoke',
      _admin(_adminRevokeDevice),
    );
    r.get(
      '${ZeniqProtocol.apiBase}${ZeniqProtocol.adminPairingPending}',
      _admin(_adminPairingPending),
    );
    r.post(
      '${ZeniqProtocol.apiBase}/admin/pairing/<id>/approve',
      _admin(_adminPairingApprove),
    );
    r.post(
      '${ZeniqProtocol.apiBase}/admin/pairing/<id>/reject',
      _admin(_adminPairingReject),
    );
    return r;
  }

  shelf.Middleware _errorMiddleware() =>
      (inner) => (request) async {
        try {
          return await inner(request);
        } on shelf.HijackException {
          // WebSocket upgrade: shelf_io handles the hijacked socket itself.
          rethrow;
        } on ZeniqException catch (e) {
          if (e.statusCode >= 500) {
            _log(
              'error',
              '${request.method} ${request.url.path} failed: ${e.detail ?? e.code}',
            );
          }
          return _errorResponse(e);
        } on FormatException {
          return _errorResponse(
            ZeniqException(
              ZeniqErrorCode.invalidRequest,
              'The request data is not valid.',
              statusCode: 400,
            ),
          );
        } catch (e) {
          _log(
            'error',
            'Unhandled error on ${request.method} ${request.url.path}: $e',
          );
          return _errorResponse(
            ZeniqException(
              ZeniqErrorCode.internal,
              'Something went wrong on the computer.',
              statusCode: 500,
            ),
          );
        }
      };

  shelf.Middleware _securityHeaders() =>
      (inner) => (request) async {
        final response = await inner(request);
        final headers = <String, String>{
          'x-content-type-options': 'nosniff',
          'x-frame-options': 'DENY',
          'referrer-policy': 'no-referrer',
          if (response.headers['cache-control'] == null)
            'cache-control': 'no-store',
        };
        return response.change(headers: headers);
      };

  shelf.Middleware _loggingMiddleware() =>
      (inner) => (request) async {
        final watch = Stopwatch()..start();
        final response = await inner(request);
        watch.stop();
        // Never log query strings: they can contain pairing keys.
        _log(
          'info',
          '${request.method} ${request.url.path} ${response.statusCode} ${watch.elapsedMilliseconds}ms',
        );
        return response;
      };

  shelf.Response _json(int status, Object data) => shelf.Response(
    status,
    body: jsonEncode(data),
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );

  shelf.Response _errorResponse(ZeniqException e) => shelf.Response(
    e.statusCode,
    body: jsonEncode({
      'error': {'code': e.code, 'message': e.message},
    }),
    headers: const {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
    },
  );

  String _clientIp(shelf.Request request) {
    final info = request.context['shelf.io.connection_info'];
    if (info is HttpConnectionInfo) return info.remoteAddress.address;
    return 'unknown';
  }

  bool _isLoopback(shelf.Request request) {
    final info = request.context['shelf.io.connection_info'];
    if (info is HttpConnectionInfo) return info.remoteAddress.isLoopback;
    return false;
  }

  // ---------------------------------------------------------------------------
  // Authentication helpers
  // ---------------------------------------------------------------------------

  shelf.Handler _authed(
    DevicePermission permission,
    Future<shelf.Response> Function(shelf.Request, AuthContext) inner,
  ) {
    return (request) async {
      final auth = await _authenticate(request);
      if (!auth.device.permissions.allows(permission)) {
        throw ZeniqException(
          ZeniqErrorCode.forbidden,
          'This device does not have the "${permission.label}" permission.',
          statusCode: 403,
        );
      }
      return inner(request, auth);
    };
  }

  shelf.Handler _authedAny(
    Future<shelf.Response> Function(shelf.Request, AuthContext) inner,
  ) {
    return (request) async {
      final auth = await _authenticate(request);
      return inner(request, auth);
    };
  }

  shelf.Handler _admin(Future<shelf.Response> Function(shelf.Request) inner) {
    return (request) async {
      final secret = adminSecret;
      if (secret == null || !_isLoopback(request)) {
        throw ZeniqException(
          ZeniqErrorCode.notFound,
          'Endpoint not found.',
          statusCode: 404,
        );
      }
      final provided = request.headers[ZeniqProtocol.adminHeader] ?? '';
      if (!constantTimeStringEquals(provided, secret)) {
        throw ZeniqException(
          ZeniqErrorCode.forbidden,
          'Admin access is required.',
          statusCode: 403,
        );
      }
      return inner(request);
    };
  }

  Future<AuthContext> _authenticate(shelf.Request request) async {
    final ip = _clientIp(request);
    if (_authLimiter.isBlocked(ip)) {
      throw ZeniqException(
        ZeniqErrorCode.rateLimited,
        'Too many failed attempts. Wait a few minutes and try again.',
        statusCode: 429,
      );
    }
    final header = request.headers[ZeniqProtocol.authHeader];
    String? token;
    if (header != null && header.toLowerCase().startsWith('bearer ')) {
      token = header.substring(7).trim();
    }
    try {
      final auth = await tokens.authenticate(token);
      _authLimiter.reset(ip);
      return auth;
    } on ZeniqException {
      _authLimiter.recordFailure(ip);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _readJson(shelf.Request request) async {
    final declared = request.contentLength;
    if (declared != null && declared > ZeniqProtocol.maxJsonBodyBytes) {
      throw ZeniqException(
        ZeniqErrorCode.payloadTooLarge,
        'The request is too large.',
        statusCode: 413,
      );
    }
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in request.read()) {
      total += chunk.length;
      if (total > ZeniqProtocol.maxJsonBodyBytes) {
        throw ZeniqException(
          ZeniqErrorCode.payloadTooLarge,
          'The request is too large.',
          statusCode: 413,
        );
      }
      builder.add(chunk);
    }
    if (total == 0) return <String, dynamic>{};
    final text = utf8.decode(builder.takeBytes());
    final decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The request body must be a JSON object.',
        statusCode: 400,
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  static String? _optString(dynamic value, int maxLength) {
    if (value == null) return null;
    if (value is! String || value.length > maxLength) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'A request field has an invalid value.',
        statusCode: 400,
      );
    }
    return value;
  }

  static String _requiredString(dynamic value, int maxLength, String field) {
    final s = _optString(value, maxLength);
    if (s == null || s.trim().isEmpty) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The "$field" field is required.',
        statusCode: 400,
      );
    }
    return s;
  }

  static int _intParam(
    shelf.Request request,
    String name, {
    required int fallback,
    required int min,
    required int max,
  }) {
    final raw = request.url.queryParameters[name];
    if (raw == null || raw.isEmpty) return fallback;
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < min) return fallback;
    return parsed > max ? max : parsed;
  }

  // ---------------------------------------------------------------------------
  // Public endpoints
  // ---------------------------------------------------------------------------

  shelf.Response _info(shelf.Request request) {
    final info = ServerInfo(
      serverId: serverId,
      name: serverName(),
      platform: 'windows',
      fingerprint: identity.fingerprint,
      apiVersion: ZeniqProtocol.apiVersion,
      serverVersion: ZeniqProtocol.serverVersion,
      sharedFolderName: files.folderName,
      uploadsEnabled: uploadsEnabled(),
      revision: _revision(),
    );
    return _json(200, info.toJson());
  }

  shelf.Response _health(shelf.Request request) => _json(200, {
    'status': 'ok',
    'time': DateTime.now().toUtc().toIso8601String(),
    'version': ZeniqProtocol.serverVersion,
    'apiVersion': ZeniqProtocol.apiVersion,
    'folderAvailable': files.isAvailable,
  });

  Future<shelf.Response> _pairRequest(shelf.Request request) async {
    final ip = _clientIp(request);
    if (!_pairLimiter.tryAcquire(ip)) {
      throw ZeniqException(
        ZeniqErrorCode.rateLimited,
        'Too many pairing attempts. Wait a few minutes and try again.',
        statusCode: 429,
      );
    }
    final body = await _readJson(request);
    final secret = _optString(body['secret'], 200);
    final code = _optString(body['code'], 16);
    final deviceName = _optString(body['deviceName'], 80) ?? 'Android device';
    final deviceType = _optString(body['deviceType'], 16) ?? 'phone';
    final platform = _optString(body['platform'], 16) ?? 'android';
    if ((secret == null || secret.isEmpty) && (code == null || code.isEmpty)) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'A pairing secret or code is required.',
        statusCode: 400,
      );
    }
    final result = pairing.submitRequest(
      secret: secret,
      code: code,
      deviceName: deviceName,
      deviceType: deviceType,
      platform: platform,
      ipAddress: ip,
    );
    _log('info', 'Pairing request received from $ip.');
    return _json(202, {
      'requestId': result.requestId,
      'pollKey': result.pollKey,
      'state': PairRequestState.pending.name,
      'expiresAt': result.expiresAt.toUtc().toIso8601String(),
    });
  }

  Future<shelf.Response> _pairStatus(shelf.Request request) async {
    final ip = _clientIp(request);
    if (!_pollLimiter.tryAcquire(ip)) {
      throw ZeniqException(
        ZeniqErrorCode.rateLimited,
        'Too many status checks. Slow down and try again.',
        statusCode: 429,
      );
    }
    final requestId = request.params['requestId'] ?? '';
    final key = request.url.queryParameters['key'] ?? '';
    if (requestId.isEmpty || requestId.length > 64 || key.isEmpty) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The pairing request id and key are required.',
        statusCode: 400,
      );
    }
    final poll = pairing.poll(requestId, key, enrichGrant: _enrichGrant);
    return _json(200, poll.toJson());
  }

  Future<shelf.Response> _verify(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final ip = _clientIp(request);
    await devices.updateLastConnected(
      auth.device.id,
      time: DateTime.now(),
      ipAddress: ip,
    );
    final record = await devices.findById(auth.device.id);
    final device = record?.device ?? auth.device;
    final info = ServerInfo(
      serverId: serverId,
      name: serverName(),
      platform: 'windows',
      fingerprint: identity.fingerprint,
      apiVersion: ZeniqProtocol.apiVersion,
      serverVersion: ZeniqProtocol.serverVersion,
      sharedFolderName: files.folderName,
      uploadsEnabled: uploadsEnabled(),
      pairedDeviceId: device.id,
      permissions: device.permissions,
      revision: _revision(),
    );
    return _json(200, info.toJson());
  }

  // ---------------------------------------------------------------------------
  // File endpoints
  // ---------------------------------------------------------------------------

  Future<shelf.Response> _filesList(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final q = request.url.queryParameters;
    final options = ListOptions(
      offset: _intParam(request, 'offset', fallback: 0, min: 0, max: 100000000),
      limit: _intParam(request, 'limit', fallback: 200, min: 1, max: 500),
      sort: FileSortField.fromWire(q['sort']),
      descending: (q['order'] ?? 'asc') == 'desc',
      kind: q['kind'] == null || q['kind']!.isEmpty
          ? null
          : FileKind.fromWire(q['kind']),
    );
    final page = files.list(path: q['path'] ?? '', options: options);
    return _json(200, page.toJson());
  }

  Future<shelf.Response> _filesSearch(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final q = request.url.queryParameters;
    final query = (q['q'] ?? '').trim();
    if (query.isEmpty || query.length > 100) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'Enter a search text between 1 and 100 characters.',
        statusCode: 400,
      );
    }
    final page = files.search(
      query: query,
      kind: q['kind'] == null || q['kind']!.isEmpty
          ? null
          : FileKind.fromWire(q['kind']),
      offset: _intParam(request, 'offset', fallback: 0, min: 0, max: 100000000),
      limit: _intParam(request, 'limit', fallback: 100, min: 1, max: 200),
    );
    return _json(200, page.toJson());
  }

  Future<shelf.Response> _filesMeta(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final path = request.url.queryParameters['path'] ?? '';
    return _json(200, files.meta(path).toJson());
  }

  Future<shelf.Response> _filesThumbnail(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final path = request.url.queryParameters['path'] ?? '';
    final rel = files.validateRelative(path, allowEmpty: false);
    final name = relativeBasename(rel);
    if (!FileTypes.supportsThumbnail(name)) {
      throw ZeniqException(
        ZeniqErrorCode.unsupportedMedia,
        'Thumbnails are not available for this file type.',
        statusCode: 415,
      );
    }
    final abs = files.resolveForRead(rel);
    final stat = File(abs).statSync();
    if (stat.size > 25 * 1024 * 1024) {
      throw ZeniqException(
        ZeniqErrorCode.payloadTooLarge,
        'The image is too large for a thumbnail.',
        statusCode: 413,
      );
    }
    final plan = await downloads.open(
      relativePath: rel,
      preview: true,
      deviceId: auth.device.id,
      deviceName: auth.device.name,
    );
    return shelf.Response(
      plan.statusCode,
      body: plan.stream,
      headers: {...plan.headers, 'cache-control': 'private, max-age=60'},
    );
  }

  Future<shelf.Response> _filesPreview(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final path = request.url.queryParameters['path'] ?? '';
    final plan = await downloads.open(
      relativePath: path,
      preview: true,
      rangeHeader: request.headers[ZeniqProtocol.rangeHeader],
      ifNoneMatch: request.headers['if-none-match'],
      deviceId: auth.device.id,
      deviceName: auth.device.name,
    );
    return shelf.Response(
      plan.statusCode,
      body: plan.notModified ? null : plan.stream,
      headers: plan.headers,
    );
  }

  Future<shelf.Response> _filesDownload(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final path = request.url.queryParameters['path'] ?? '';
    final plan = await downloads.open(
      relativePath: path,
      preview: false,
      rangeHeader: request.headers[ZeniqProtocol.rangeHeader],
      ifNoneMatch: request.headers['if-none-match'],
      deviceId: auth.device.id,
      deviceName: auth.device.name,
    );
    return shelf.Response(
      plan.statusCode,
      body: plan.notModified ? null : plan.stream,
      headers: plan.headers,
    );
  }

  Future<shelf.Response> _filesFolder(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final body = await _readJson(request);
    final parent = _optString(body['path'], 1024) ?? '';
    final name = _requiredString(body['name'], 200, 'name');
    final entry = await files.createFolder(parent, name);
    return _json(201, entry.toJson());
  }

  Future<shelf.Response> _filesRename(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final body = await _readJson(request);
    final path = _requiredString(body['path'], 1024, 'path');
    final newName = _requiredString(body['newName'], 200, 'newName');
    final entry = await files.rename(path, newName);
    return _json(200, entry.toJson());
  }

  Future<shelf.Response> _filesMove(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final body = await _readJson(request);
    final path = _requiredString(body['path'], 1024, 'path');
    final destination = _optString(body['destination'], 1024) ?? '';
    final entry = await files.move(path, destination);
    return _json(200, entry.toJson());
  }

  Future<shelf.Response> _filesDelete(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final q = request.url.queryParameters;
    final path = q['path'] ?? '';
    final recursive = q['recursive'] == 'true';
    await files.delete(path, recursive: recursive);
    return shelf.Response(204);
  }

  // ---------------------------------------------------------------------------
  // Upload endpoints
  // ---------------------------------------------------------------------------

  void _requireUploadsEnabled() {
    if (!uploadsEnabled()) {
      throw ZeniqException(
        ZeniqErrorCode.forbidden,
        'Uploads are disabled on the computer.',
        statusCode: 403,
      );
    }
  }

  Future<shelf.Response> _uploadInit(
    shelf.Request request,
    AuthContext auth,
  ) async {
    _requireUploadsEnabled();
    final body = await _readJson(request);
    final path = _requiredString(body['path'], 1024, 'path');
    final size = body['size'];
    if (size is! int && size is! num) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The "size" field must be a number.',
        statusCode: 400,
      );
    }
    final overwrite = body['overwrite'] == true;
    final session = uploads.init(
      relativePath: path,
      size: (size as num).toInt(),
      overwrite: overwrite,
      deviceId: auth.device.id,
      deviceName: auth.device.name,
    );
    return _json(201, {
      'uploadId': session.id,
      'offset': 0,
      'totalSize': session.totalSize,
    });
  }

  AuthContext _uploadOwner(
    shelf.Request request,
    AuthContext auth,
    String uploadId,
  ) {
    final session = uploads.session(uploadId);
    if (session == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The upload session does not exist or already finished.',
        statusCode: 404,
      );
    }
    if (session.deviceId != auth.device.id) {
      throw ZeniqException(
        ZeniqErrorCode.forbidden,
        'This upload belongs to another device.',
        statusCode: 403,
      );
    }
    return auth;
  }

  Future<shelf.Response> _uploadAppend(
    shelf.Request request,
    AuthContext auth,
  ) async {
    _requireUploadsEnabled();
    final id = request.params['id'] ?? '';
    _uploadOwner(request, auth, id);
    final session = uploads.session(id)!;
    final offsetRaw = request.url.queryParameters['offset'];
    final offset = offsetRaw == null
        ? session.received
        : int.tryParse(offsetRaw);
    if (offset == null || offset < 0) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The upload offset is not valid.',
        statusCode: 400,
      );
    }
    final remaining = session.totalSize - offset;
    final uploadLength = request.contentLength;
    if (uploadLength != null && uploadLength >= 0 && uploadLength > remaining) {
      throw ZeniqException(
        ZeniqErrorCode.payloadTooLarge,
        'The upload is larger than the declared size.',
        statusCode: 413,
      );
    }
    final result = await uploads.append(
      uploadId: id,
      offset: offset,
      body: request.read(),
    );
    return _json(200, {
      'received': result.received,
      'totalSize': result.totalSize,
    });
  }

  Future<shelf.Response> _uploadStatus(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final id = request.params['id'] ?? '';
    _uploadOwner(request, auth, id);
    final session = uploads.session(id)!;
    return _json(200, {
      'uploadId': id,
      'received': session.received,
      'totalSize': session.totalSize,
    });
  }

  Future<shelf.Response> _uploadComplete(
    shelf.Request request,
    AuthContext auth,
  ) async {
    _requireUploadsEnabled();
    final id = request.params['id'] ?? '';
    _uploadOwner(request, auth, id);
    final entry = await uploads.complete(id);
    return _json(201, entry.toJson());
  }

  Future<shelf.Response> _uploadCancel(
    shelf.Request request,
    AuthContext auth,
  ) async {
    final id = request.params['id'] ?? '';
    _uploadOwner(request, auth, id);
    uploads.cancel(id);
    return shelf.Response(204);
  }

  // ---------------------------------------------------------------------------
  // WebSocket endpoint
  // ---------------------------------------------------------------------------

  Future<shelf.Response> _ws(shelf.Request request) async {
    final auth = await _authenticate(request);
    final handler = webSocketHandler((
      WebSocketChannel channel,
      String? protocol,
    ) {
      _onWsConnection(channel, auth, _clientIp(request));
    }, pingInterval: const Duration(seconds: ZeniqProtocol.wsHeartbeatSeconds));
    return handler(request);
  }

  Future<void> _onWsConnection(
    WebSocketChannel channel,
    AuthContext auth,
    String ip,
  ) async {
    final deviceId = auth.device.id;
    _hub.add(deviceId, channel);
    var closed = false;
    void cleanup() {
      if (closed) return;
      closed = true;
      _hub.remove(deviceId, channel);
    }

    channel.stream.listen(
      (raw) {
        if (raw is! String || raw.length > 4096) return;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map && decoded['type'] == ZeniqProtocol.wsPing) {
            channel.sink.add(jsonEncode({'type': ZeniqProtocol.wsPong}));
          }
        } catch (_) {
          // Ignore malformed client messages.
        }
      },
      onDone: cleanup,
      onError: (_) => cleanup(),
      cancelOnError: false,
    );

    try {
      final record = await devices.findById(deviceId);
      final device = record?.device ?? auth.device;
      if (device.revoked) {
        channel.sink.add(
          jsonEncode({
            'type': ZeniqProtocol.wsRevoked,
            'message': 'This device was revoked by the computer owner.',
          }),
        );
        await channel.sink.close(4001, 'revoked');
        cleanup();
        return;
      }
      await devices.updateLastConnected(
        deviceId,
        time: DateTime.now(),
        ipAddress: ip,
      );
      final info = ServerInfo(
        serverId: serverId,
        name: serverName(),
        platform: 'windows',
        fingerprint: identity.fingerprint,
        apiVersion: ZeniqProtocol.apiVersion,
        serverVersion: ZeniqProtocol.serverVersion,
        sharedFolderName: files.folderName,
        uploadsEnabled: uploadsEnabled(),
        pairedDeviceId: device.id,
        permissions: device.permissions,
        revision: _revision(),
      );
      channel.sink.add(
        jsonEncode({
          'type': ZeniqProtocol.wsHello,
          'server': info.toJson(),
          'folder': files.info().toJson(),
          'revision': _revision(),
          'connectedDevices': _hub.connectionCount,
        }),
      );
      _notifyDevicesChanged();
    } catch (_) {
      cleanup();
    }
  }

  // ---------------------------------------------------------------------------
  // Admin endpoints (loopback only)
  // ---------------------------------------------------------------------------

  Map<String, dynamic> _deviceJson(PairedDevice device) {
    final active = transfers.active
        .where((t) => t.deviceId == device.id)
        .length;
    return device
        .copyWith(
          connected: _hub.isConnected(device.id),
          activeTransfers: active,
        )
        .toJson();
  }

  Future<shelf.Response> _adminListDevices(shelf.Request request) async {
    final list = await listDevices();
    return _json(200, {'devices': list.map(_deviceJson).toList()});
  }

  Future<shelf.Response> _adminGetDevice(shelf.Request request) async {
    final id = request.params['id'] ?? '';
    final record = await devices.findById(id);
    if (record == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Device not found.',
        statusCode: 404,
      );
    }
    return _json(200, _deviceJson(record.device));
  }

  Future<shelf.Response> _adminPatchDevice(shelf.Request request) async {
    final id = request.params['id'] ?? '';
    final record = await devices.findById(id);
    if (record == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Device not found.',
        statusCode: 404,
      );
    }
    final body = await _readJson(request);
    if (body.containsKey('name')) {
      await renameDevice(id, _requiredString(body['name'], 64, 'name'));
    }
    if (body.containsKey('permissions')) {
      await updateDevicePermissions(
        id,
        PermissionSet.fromJson(body['permissions']),
      );
    }
    if (body['revoked'] == true) {
      await revokeDevice(id);
    } else if (body['revoked'] == false) {
      await restoreDevice(id);
    }
    final updated = await devices.findById(id);
    if (updated == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Device not found.',
        statusCode: 404,
      );
    }
    return _json(200, _deviceJson(updated.device));
  }

  Future<shelf.Response> _adminDeleteDevice(shelf.Request request) async {
    final id = request.params['id'] ?? '';
    if ((await devices.findById(id)) == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Device not found.',
        statusCode: 404,
      );
    }
    await revokeDevice(id, remove: true);
    return shelf.Response(204);
  }

  Future<shelf.Response> _adminRevokeDevice(shelf.Request request) async {
    final id = request.params['id'] ?? '';
    if ((await devices.findById(id)) == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Device not found.',
        statusCode: 404,
      );
    }
    await revokeDevice(id);
    return shelf.Response(204);
  }

  Future<shelf.Response> _adminRemoveAll(shelf.Request request) async {
    await removeAllDevices();
    return shelf.Response(204);
  }

  Future<shelf.Response> _adminPairingPending(shelf.Request request) async {
    final pending = pairing.pendingRequests();
    return _json(200, {
      'requests': pending
          .map(
            (r) => {
              'id': r.id,
              'deviceName': r.deviceName,
              'deviceType': r.deviceType,
              'platform': r.platform,
              'ipAddress': r.ipAddress,
              'requestedAt': r.requestedAt.toUtc().toIso8601String(),
              'expiresAt': r.expiresAt.toUtc().toIso8601String(),
            },
          )
          .toList(),
    });
  }

  Future<shelf.Response> _adminPairingApprove(shelf.Request request) async {
    final id = request.params['id'] ?? '';
    final body = await _readJson(request);
    final permissions = body.containsKey('permissions')
        ? PermissionSet.fromJson(body['permissions'])
        : null;
    final grant = await approvePairing(id, permissions: permissions);
    // The token is only returned to the device that polls with its key.
    return _json(200, {
      'deviceId': grant.deviceId,
      'permissions': grant.permissions.toJson(),
    });
  }

  Future<shelf.Response> _adminPairingReject(shelf.Request request) async {
    final id = request.params['id'] ?? '';
    rejectPairing(id);
    return shelf.Response(204);
  }

  // ---------------------------------------------------------------------------
  // Utilities
  // ---------------------------------------------------------------------------

  static String _cleanDeviceName(String value) {
    final cleaned = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
    if (cleaned.isEmpty) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The device name cannot be empty.',
        statusCode: 400,
      );
    }
    if (cleaned.length > 64) {
      throw ZeniqException(
        ZeniqErrorCode.invalidRequest,
        'The device name is too long.',
        statusCode: 400,
      );
    }
    return cleaned;
  }

  void _log(String level, String message) {
    onLog?.call(level, message);
  }
}
