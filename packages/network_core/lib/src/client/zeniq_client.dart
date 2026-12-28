import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:zeniq_shared_core/shared_core.dart';

import '../tls_identity.dart';

/// Identity of a computer obtained during manual pairing, before the user
/// confirms it.
class ProbedIdentity {
  const ProbedIdentity({
    required this.serverId,
    required this.name,
    required this.fingerprint,
  });

  final String serverId;
  final String name;
  final String fingerprint;
}

/// Result of starting a pairing request.
class PairStart {
  const PairStart({
    required this.requestId,
    required this.pollKey,
    required this.expiresAt,
  });

  final String requestId;
  final String pollKey;
  final DateTime expiresAt;
}

/// An open streaming HTTP response (download or preview).
class ApiStream {
  ApiStream({required this.response, required this.request});

  final HttpClientResponse response;
  final HttpClientRequest request;

  int get statusCode => response.statusCode;
  int get contentLength => response.contentLength;
  HttpHeaders get headers => response.headers;
  Stream<List<int>> get stream => response;

  /// Stops the transfer and closes the underlying connection.
  Future<void> abort() async {
    try {
      request.abort();
    } catch (_) {}
  }
}

/// Client for the ZENIQ Drive HTTPS API.
///
/// Every connection pins the server certificate fingerprint. A different
/// certificate is rejected, even if it is otherwise valid.
class ZeniqClient {
  ZeniqClient({
    required this.host,
    required this.port,
    required String fingerprint,
    this.token,
    HttpClient? httpClient,
    this.requestTimeout = const Duration(seconds: 20),
  }) : fingerprint = fingerprint.toLowerCase() {
    _ownsClient = httpClient == null;
    _http =
        httpClient ??
        createPinnedHttpClient(
          expectedFingerprint: this.fingerprint,
          onMismatch: () => _sawCertificateMismatch = true,
        );
  }

  final String host;
  final int port;
  final String fingerprint;
  String? token;
  final Duration requestTimeout;

  late final HttpClient _http;
  late final bool _ownsClient;
  bool _sawCertificateMismatch = false;

  /// The base URL, useful for display and logs.
  String get baseUrl {
    final h = host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    return 'https://$h:$port';
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final h = host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    final cleanQuery = <String, String>{};
    query?.forEach((key, value) {
      if (value.isNotEmpty) cleanQuery[key] = value;
    });
    return Uri(
      scheme: 'https',
      host: h.startsWith('[') ? h.substring(1, h.length - 1) : h,
      port: port,
      path: '${ZeniqProtocol.apiBase}$path',
      queryParameters: cleanQuery.isEmpty ? null : cleanQuery,
    );
  }

  Map<String, String> _headers({bool authenticated = true}) => {
    'accept': 'application/json',
    ZeniqProtocol.clientHeader: 'zeniq-drive-app',
    if (authenticated && token != null) 'authorization': 'Bearer $token',
  };

  Future<HttpClientRequest> _open(
    String method,
    Uri uri,
    Map<String, String> headers, {
    Duration? timeout,
  }) async {
    try {
      final request = await _http
          .openUrl(method, uri)
          .timeout(timeout ?? requestTimeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      return request;
    } on TimeoutException {
      throw ZeniqException(
        ZeniqErrorCode.timeout,
        'The computer did not answer in time.',
        statusCode: 0,
      );
    } on HandshakeException catch (e) {
      if (_sawCertificateMismatch) {
        throw ZeniqException(
          ZeniqErrorCode.certificateMismatch,
          'The computer identity changed or does not match the saved one.',
          statusCode: 0,
          detail: e.message,
        );
      }
      throw ZeniqException(
        ZeniqErrorCode.serverUnavailable,
        'Could not establish a secure connection to the computer.',
        statusCode: 0,
        detail: e.message,
      );
    } on SocketException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'Cannot reach the computer. Check that sharing is on and both devices use the same network.',
        statusCode: 0,
        detail: e.message,
      );
    } on HttpException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection to the computer was interrupted.',
        statusCode: 0,
        detail: e.message,
      );
    }
  }

  ZeniqException _errorFrom(int status, String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final err = decoded['error'] as Map;
        final code = (err['code'] as String?) ?? ZeniqErrorCode.internal;
        final message = (err['message'] as String?) ?? 'The request failed.';
        return ZeniqException(code, message, statusCode: status);
      }
    } catch (_) {
      // Fall through to a generic message.
    }
    final fallbackCode = switch (status) {
      401 => ZeniqErrorCode.unauthorized,
      403 => ZeniqErrorCode.forbidden,
      404 => ZeniqErrorCode.notFound,
      409 => ZeniqErrorCode.conflict,
      413 => ZeniqErrorCode.payloadTooLarge,
      415 => ZeniqErrorCode.unsupportedMedia,
      416 => ZeniqErrorCode.rangeNotSatisfiable,
      429 => ZeniqErrorCode.rateLimited,
      _ => ZeniqErrorCode.internal,
    };
    final message = switch (status) {
      401 => 'This device is not allowed to access the computer.',
      403 => 'This action is not allowed.',
      404 => 'The item was not found on the computer.',
      409 =>
        'The computer could not complete the request because of a conflict.',
      413 => 'The file is too large.',
      415 => 'This file type is not supported here.',
      429 => 'Too many attempts. Wait a few minutes.',
      _ => 'The computer could not complete the request.',
    };
    return ZeniqException(fallbackCode, message, statusCode: status);
  }

  Future<Map<String, dynamic>> _jsonRequest(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool authenticated = true,
    Duration? timeout,
  }) async {
    final uri = _uri(path, query);
    final request = await _open(method, uri, {
      ..._headers(authenticated: authenticated),
      if (body != null) 'content-type': 'application/json; charset=utf-8',
    }, timeout: timeout);
    try {
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(timeout ?? requestTimeout);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout ?? requestTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (text.isEmpty) return <String, dynamic>{};
        final decoded = jsonDecode(text);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
        return {'data': decoded};
      }
      throw _errorFrom(response.statusCode, text);
    } on ZeniqException {
      rethrow;
    } on TimeoutException {
      try {
        request.abort();
      } catch (_) {}
      throw ZeniqException(
        ZeniqErrorCode.timeout,
        'The computer did not answer in time.',
        statusCode: 0,
      );
    } on SocketException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection to the computer was interrupted.',
        statusCode: 0,
        detail: e.message,
      );
    } on HttpException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection to the computer was interrupted.',
        statusCode: 0,
        detail: e.message,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Public / pairing
  // ---------------------------------------------------------------------------

  Future<ServerInfo> info() async {
    final json = await _jsonRequest(
      'GET',
      ZeniqProtocol.info,
      authenticated: false,
    );
    return ServerInfo.fromJson(json);
  }

  Future<bool> health() async {
    final json = await _jsonRequest(
      'GET',
      ZeniqProtocol.health,
      authenticated: false,
      timeout: const Duration(seconds: 5),
    );
    return json['status'] == 'ok';
  }

  Future<PairStart> requestPairing({
    String? secret,
    String? code,
    required String deviceName,
    String deviceType = 'phone',
    String platform = 'android',
  }) async {
    final json = await _jsonRequest(
      'POST',
      ZeniqProtocol.pairRequest,
      authenticated: false,
      body: {
        if (secret != null && secret.isNotEmpty) 'secret': secret,
        if (code != null && code.isNotEmpty) 'code': code,
        'deviceName': deviceName,
        'deviceType': deviceType,
        'platform': platform,
      },
    );
    return PairStart(
      requestId: (json['requestId'] as String?) ?? '',
      pollKey: (json['pollKey'] as String?) ?? '',
      expiresAt:
          DateTime.tryParse((json['expiresAt'] as String?) ?? '')?.toLocal() ??
          DateTime.now().add(const Duration(minutes: 3)),
    );
  }

  Future<PairRequestPoll> pollPairing(String requestId, String pollKey) async {
    final json = await _jsonRequest(
      'GET',
      '${ZeniqProtocol.pairStatus}/$requestId',
      query: {'key': pollKey},
      authenticated: false,
    );
    final poll = PairRequestPoll.fromJson(json);
    if (poll.state == PairRequestState.approved && poll.grant != null) {
      if (poll.grant!.fingerprint.toLowerCase() != fingerprint) {
        throw ZeniqException(
          ZeniqErrorCode.certificateMismatch,
          'The computer identity does not match the pairing code.',
          statusCode: 0,
        );
      }
    }
    return poll;
  }

  /// Reads the public `/info` endpoint and the TLS certificate fingerprint
  /// for manual pairing.
  ///
  /// This is the only request that runs before a fingerprint is known. It
  /// sends no secret and grants no access. The fingerprint it returns is
  /// shown to the user for confirmation and is pinned for every later
  /// request, including the pairing code exchange and the token poll.
  static Future<ProbedIdentity> probeIdentity(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final http = HttpClient()
      ..connectionTimeout = timeout
      // Scoped to this identity probe only. The server proves possession of
      // the key by completing the handshake; /info must report the same
      // fingerprint as the certificate that was actually presented.
      ..badCertificateCallback = (cert, h, p) => true;
    final h = host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    final uri = Uri(
      scheme: 'https',
      host: h.startsWith('[') ? h.substring(1, h.length - 1) : h,
      port: port,
      path: '${ZeniqProtocol.apiBase}${ZeniqProtocol.info}',
    );
    try {
      final request = await http.getUrl(uri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      if (response.statusCode != 200) {
        throw ZeniqException(
          ZeniqErrorCode.serverUnavailable,
          'This address does not look like a ZENIQ Drive computer.',
          statusCode: response.statusCode,
        );
      }
      final cert = response.certificate;
      if (cert == null) {
        throw ZeniqException(
          ZeniqErrorCode.certificateMismatch,
          'Could not verify the computer identity.',
          statusCode: 0,
        );
      }
      final certFingerprint = TlsIdentity.fingerprintFromDer(cert.der);
      final info = ServerInfo.fromJson(
        Map<String, dynamic>.from(jsonDecode(text) as Map),
      );
      if (info.fingerprint.toLowerCase() != certFingerprint) {
        throw ZeniqException(
          ZeniqErrorCode.certificateMismatch,
          'The computer identity does not match its certificate.',
          statusCode: 0,
        );
      }
      return ProbedIdentity(
        serverId: info.serverId,
        name: info.name,
        fingerprint: certFingerprint,
      );
    } on ZeniqException {
      rethrow;
    } on TimeoutException {
      throw ZeniqException(
        ZeniqErrorCode.timeout,
        'The computer did not answer in time.',
        statusCode: 0,
      );
    } on HandshakeException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.serverUnavailable,
        'Could not establish a secure connection to the computer.',
        statusCode: 0,
        detail: e.message,
      );
    } on SocketException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'Cannot reach the computer at this address. Check the IP address, port and Wi-Fi.',
        statusCode: 0,
        detail: e.message,
      );
    } catch (_) {
      throw ZeniqException(
        ZeniqErrorCode.serverUnavailable,
        'This address does not look like a ZENIQ Drive computer.',
        statusCode: 0,
      );
    } finally {
      http.close(force: true);
    }
  }

  Future<ServerInfo> verify() async {
    final json = await _jsonRequest('GET', ZeniqProtocol.authVerify);
    return ServerInfo.fromJson(json);
  }

  // ---------------------------------------------------------------------------
  // Files
  // ---------------------------------------------------------------------------

  Future<FolderInfo> folderInfo() async =>
      FolderInfo.fromJson(await _jsonRequest('GET', ZeniqProtocol.folder));

  Future<ListPage> list({
    String path = '',
    int offset = 0,
    int limit = 200,
    FileSortField sort = FileSortField.name,
    bool descending = false,
    FileKind? kind,
  }) async {
    final json = await _jsonRequest(
      'GET',
      ZeniqProtocol.filesList,
      query: {
        'path': path,
        'offset': '$offset',
        'limit': '$limit',
        'sort': sort.wire,
        'order': descending ? 'desc' : 'asc',
        if (kind != null) 'kind': kind.wire,
      },
    );
    return ListPage.fromJson(json);
  }

  Future<ListPage> search({
    required String query,
    FileKind? kind,
    int offset = 0,
    int limit = 100,
  }) async {
    final json = await _jsonRequest(
      'GET',
      ZeniqProtocol.filesSearch,
      query: {
        'q': query,
        'offset': '$offset',
        'limit': '$limit',
        if (kind != null) 'kind': kind.wire,
      },
    );
    return ListPage.fromJson(json);
  }

  Future<FileEntry> meta(String path) async {
    final json = await _jsonRequest(
      'GET',
      ZeniqProtocol.filesMeta,
      query: {'path': path},
    );
    return FileEntry.fromJson(json);
  }

  /// Recently modified files across the shared folder.
  Future<List<FileEntry>> recent({int limit = 20}) async {
    final json = await _jsonRequest(
      'GET',
      ZeniqProtocol.filesRecent,
      query: {'limit': '$limit'},
    );
    return ((json['entries'] as List?) ?? [])
        .whereType<Map>()
        .map((m) => FileEntry.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<FileEntry> createFolder({
    required String parent,
    required String name,
  }) async {
    final json = await _jsonRequest(
      'POST',
      ZeniqProtocol.filesFolder,
      body: {'path': parent, 'name': name},
    );
    return FileEntry.fromJson(json);
  }

  Future<FileEntry> rename({
    required String path,
    required String newName,
  }) async {
    final json = await _jsonRequest(
      'POST',
      ZeniqProtocol.filesRename,
      body: {'path': path, 'newName': newName},
    );
    return FileEntry.fromJson(json);
  }

  Future<FileEntry> move({
    required String path,
    required String destination,
  }) async {
    final json = await _jsonRequest(
      'POST',
      ZeniqProtocol.filesMove,
      body: {'path': path, 'destination': destination},
    );
    return FileEntry.fromJson(json);
  }

  Future<void> delete(String path, {bool recursive = false}) async {
    await _jsonRequest(
      'DELETE',
      ZeniqProtocol.filesDelete,
      query: {'path': path, if (recursive) 'recursive': 'true'},
    );
  }

  /// Opens a preview stream (inline safe types only).
  Future<ApiStream> openPreview(String path, {String? range}) =>
      _openFile(ZeniqProtocol.filesPreview, path, range: range);

  /// Opens a download stream. Pass [range] as `bytes=start-` to resume.
  Future<ApiStream> openDownload(String path, {String? range}) =>
      _openFile(ZeniqProtocol.filesDownload, path, range: range);

  Future<ApiStream> _openFile(
    String endpoint,
    String path, {
    String? range,
  }) async {
    final uri = _uri(endpoint, {'path': path});
    final request = await _open('GET', uri, {
      ..._headers(),
      if (range != null) ZeniqProtocol.rangeHeader: range,
    });
    try {
      final response = await request.close().timeout(requestTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiStream(response: response, request: request);
      }
      final text = await response.transform(utf8.decoder).join();
      throw _errorFrom(response.statusCode, text);
    } on ZeniqException {
      rethrow;
    } on TimeoutException {
      try {
        request.abort();
      } catch (_) {}
      throw ZeniqException(
        ZeniqErrorCode.timeout,
        'The computer did not answer in time.',
        statusCode: 0,
      );
    } on SocketException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection to the computer was interrupted.',
        statusCode: 0,
        detail: e.message,
      );
    }
  }

  /// Downloads a small resource fully into memory (thumbnails, text preview).
  Future<Uint8List> fetchBytes(
    String path, {
    bool preview = true,
    int maxBytes = 8 * 1024 * 1024,
  }) async {
    final stream = preview ? await openPreview(path) : await openDownload(path);
    final builder = BytesBuilder(copy: false);
    try {
      await for (final chunk in stream.stream) {
        if (builder.length + chunk.length > maxBytes) {
          await stream.abort();
          throw ZeniqException(
            ZeniqErrorCode.payloadTooLarge,
            'The file is too large to load in memory.',
            statusCode: 413,
          );
        }
        builder.add(chunk);
      }
    } on SocketException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection was interrupted while reading the file.',
        statusCode: 0,
        detail: e.message,
      );
    } on HttpException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection was interrupted while reading the file.',
        statusCode: 0,
        detail: e.message,
      );
    }
    return builder.takeBytes();
  }

  Future<Uint8List> thumbnail(String path) =>
      fetchBytes(path, preview: true, maxBytes: 25 * 1024 * 1024);

  // ---------------------------------------------------------------------------
  // Uploads
  // ---------------------------------------------------------------------------

  Future<({String uploadId, int offset, int totalSize})> uploadInit({
    required String path,
    required int size,
    bool overwrite = false,
  }) async {
    final json = await _jsonRequest(
      'POST',
      ZeniqProtocol.uploadInit,
      body: {'path': path, 'size': size, 'overwrite': overwrite},
    );
    return (
      uploadId: (json['uploadId'] as String?) ?? '',
      offset: (json['offset'] as num?)?.toInt() ?? 0,
      totalSize: (json['totalSize'] as num?)?.toInt() ?? size,
    );
  }

  Future<({int received, int totalSize})> uploadAppend({
    required String uploadId,
    required int offset,
    required Stream<List<int>> body,
    int? contentLength,
    void Function(int sent)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final uri = _uri('${ZeniqProtocol.uploads}/$uploadId', {
      'offset': '$offset',
    });
    final request = await _open('PUT', uri, {
      ..._headers(),
      'content-type': 'application/octet-stream',
    }, timeout: const Duration(seconds: 30));
    if (contentLength != null) request.contentLength = contentLength;
    var sent = 0;
    try {
      final counted = body.map((chunk) {
        if (isCancelled?.call() ?? false) {
          throw const _UploadCancelled();
        }
        sent += chunk.length;
        onProgress?.call(sent);
        return chunk;
      });
      await request.addStream(counted);
      final response = await request.close().timeout(
        const Duration(minutes: 5),
      );
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final json = jsonDecode(text) as Map<String, dynamic>;
        return (
          received: (json['received'] as num?)?.toInt() ?? offset + sent,
          totalSize: (json['totalSize'] as num?)?.toInt() ?? 0,
        );
      }
      throw _errorFrom(response.statusCode, text);
    } on _UploadCancelled {
      try {
        request.abort();
      } catch (_) {}
      throw ZeniqException(
        ZeniqErrorCode.cancelled,
        'The upload was cancelled.',
        statusCode: 0,
      );
    } on ZeniqException {
      rethrow;
    } on SocketException catch (e) {
      try {
        request.abort();
      } catch (_) {}
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection was interrupted during the upload.',
        statusCode: 0,
        detail: e.message,
      );
    } on HttpException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.network,
        'The connection was interrupted during the upload.',
        statusCode: 0,
        detail: e.message,
      );
    } on TimeoutException {
      try {
        request.abort();
      } catch (_) {}
      throw ZeniqException(
        ZeniqErrorCode.timeout,
        'The computer did not answer in time.',
        statusCode: 0,
      );
    }
  }

  Future<({int received, int totalSize})> uploadStatus(String uploadId) async {
    final json = await _jsonRequest(
      'GET',
      '${ZeniqProtocol.uploads}/$uploadId',
    );
    return (
      received: (json['received'] as num?)?.toInt() ?? 0,
      totalSize: (json['totalSize'] as num?)?.toInt() ?? 0,
    );
  }

  Future<FileEntry> uploadComplete(String uploadId) async {
    final json = await _jsonRequest(
      'POST',
      '${ZeniqProtocol.uploads}/$uploadId/complete',
    );
    return FileEntry.fromJson(json);
  }

  Future<void> uploadCancel(String uploadId) async {
    await _jsonRequest('DELETE', '${ZeniqProtocol.uploads}/$uploadId');
  }

  /// Creates a WebSocket event connection for this client.
  ZeniqEventConnection createEventConnection({
    required void Function(Map<String, dynamic> event) onEvent,
    void Function(ZeniqEventConnectionState state)? onState,
    void Function(ZeniqException error)? onError,
    bool autoReconnect = true,
  }) {
    return ZeniqEventConnection(
      host: host,
      port: port,
      fingerprint: fingerprint,
      token: token ?? '',
      onEvent: onEvent,
      onState: onState,
      onError: onError,
      autoReconnect: autoReconnect,
    );
  }

  void close() {
    if (_ownsClient) _http.close(force: true);
  }
}

class _UploadCancelled implements Exception {
  const _UploadCancelled();
}

/// State of the real-time event connection.
enum ZeniqEventConnectionState {
  connecting,
  connected,
  reconnecting,
  disconnected,
  unauthorized,
}

/// Auto-reconnecting WebSocket connection with exponential backoff.
class ZeniqEventConnection {
  ZeniqEventConnection({
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.token,
    required this.onEvent,
    this.onState,
    this.onError,
    this.autoReconnect = true,
    this.minDelay = const Duration(seconds: 1),
    this.maxDelay = const Duration(seconds: 30),
  });

  final String host;
  final int port;
  final String fingerprint;
  final String token;
  final void Function(Map<String, dynamic> event) onEvent;
  final void Function(ZeniqEventConnectionState state)? onState;
  final void Function(ZeniqException error)? onError;
  final bool autoReconnect;
  final Duration minDelay;
  final Duration maxDelay;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _sub;
  Timer? _pingTimer;
  Timer? _retryTimer;
  int _attempt = 0;
  bool _stopped = false;
  bool _sawMismatch = false;
  ZeniqEventConnectionState _state = ZeniqEventConnectionState.disconnected;

  ZeniqEventConnectionState get state => _state;

  String get _url {
    final h = host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    return 'wss://$h:$port${ZeniqProtocol.apiBase}${ZeniqProtocol.ws}';
  }

  void start() {
    _stopped = false;
    _attempt = 0;
    unawaited(_connect());
  }

  void _setState(ZeniqEventConnectionState state) {
    if (_state == state) return;
    _state = state;
    onState?.call(state);
  }

  Future<void> _connect() async {
    if (_stopped) return;
    _setState(
      _attempt == 0
          ? ZeniqEventConnectionState.connecting
          : ZeniqEventConnectionState.reconnecting,
    );
    _sawMismatch = false;
    final httpClient = createPinnedHttpClient(
      expectedFingerprint: fingerprint,
      onMismatch: () => _sawMismatch = true,
    );
    try {
      final socket = await WebSocket.connect(
        _url,
        headers: {'authorization': 'Bearer $token'},
        customClient: httpClient,
      ).timeout(const Duration(seconds: 12));
      if (_stopped) {
        await socket.close();
        httpClient.close(force: true);
        return;
      }
      _socket = socket;
      _attempt = 0;
      _setState(ZeniqEventConnectionState.connected);
      _sub = socket.listen(
        (raw) {
          if (raw is! String || raw.length > 1024 * 1024) return;
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              onEvent(Map<String, dynamic>.from(decoded));
            }
          } catch (_) {
            // Ignore malformed messages.
          }
        },
        onDone: () => _onClosed(httpClient),
        onError: (_) => _onClosed(httpClient),
        cancelOnError: false,
      );
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        try {
          _socket?.add(jsonEncode({'type': ZeniqProtocol.wsPing}));
        } catch (_) {}
      });
    } on TimeoutException {
      httpClient.close(force: true);
      _scheduleRetry();
    } on WebSocketException catch (e) {
      httpClient.close(force: true);
      if (_sawMismatch) {
        _stopWithError(
          ZeniqErrorCode.certificateMismatch,
          'The computer identity changed. Automatic reconnection was stopped.',
        );
        return;
      }
      if (e.message.toLowerCase().contains('401') ||
          e.message.toLowerCase().contains('unauthorized')) {
        _stopWithError(
          ZeniqErrorCode.unauthorized,
          'This device is no longer allowed to access the computer.',
        );
        return;
      }
      _scheduleRetry();
    } on HandshakeException {
      httpClient.close(force: true);
      if (_sawMismatch) {
        _stopWithError(
          ZeniqErrorCode.certificateMismatch,
          'The computer identity changed. Automatic reconnection was stopped.',
        );
      } else {
        _scheduleRetry();
      }
    } on SocketException {
      httpClient.close(force: true);
      _scheduleRetry();
    } catch (_) {
      httpClient.close(force: true);
      _scheduleRetry();
    }
  }

  void _onClosed(HttpClient httpClient) {
    _pingTimer?.cancel();
    _pingTimer = null;
    _sub?.cancel();
    _sub = null;
    _socket = null;
    httpClient.close(force: true);
    if (_stopped) return;
    if (_state == ZeniqEventConnectionState.unauthorized) return;
    _scheduleRetry();
  }

  void _stopWithError(String code, String message) {
    _stopped = true;
    _setState(ZeniqEventConnectionState.unauthorized);
    onError?.call(ZeniqException(code, message, statusCode: 401));
  }

  void _scheduleRetry() {
    if (_stopped) return;
    if (!autoReconnect) {
      _setState(ZeniqEventConnectionState.disconnected);
      return;
    }
    _setState(ZeniqEventConnectionState.reconnecting);
    _attempt++;
    final millis = minDelay.inMilliseconds * (1 << (_attempt - 1).clamp(0, 5));
    final delay = Duration(
      milliseconds: millis.clamp(
        minDelay.inMilliseconds,
        maxDelay.inMilliseconds,
      ),
    );
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () => unawaited(_connect()));
  }

  /// Stops reconnecting and closes the socket.
  Future<void> close() async {
    _stopped = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    await _sub?.cancel();
    _sub = null;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close();
      } catch (_) {}
    }
    _setState(ZeniqEventConnectionState.disconnected);
  }
}
