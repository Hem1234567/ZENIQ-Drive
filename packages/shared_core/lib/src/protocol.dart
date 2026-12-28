/// Versioned HTTP and WebSocket protocol constants.
class ZeniqProtocol {
  ZeniqProtocol._();

  static const String apiVersion = 'v1';
  static const String apiBase = '/api/$apiVersion';
  static const String serverVersion = '1.0.0';
  static const String appName = 'ZENIQ Drive';
  static const String tagline = 'Your Computer. Your Files. Your Connection.';

  static const String authHeader = 'authorization';
  static const String adminHeader = 'x-zeniq-admin';
  static const String uploadOffsetHeader = 'x-zeniq-offset';
  static const String clientHeader = 'x-zeniq-client';
  static const String rangeHeader = 'range';
  static const String contentRangeHeader = 'content-range';

  /// mDNS service type used for nearby discovery.
  static const String mdnsService = '_zeniq-drive._tcp.local';

  static const int defaultPort = 47821;
  static const int maxJsonBodyBytes = 64 * 1024;
  static const int maxTextPreviewBytes = 512 * 1024;
  static const int defaultMaxUploadBytes = 8 * 1024 * 1024 * 1024; // 8 GiB
  static const int pairingTtlSeconds = 300;
  static const int pairingRequestTtlSeconds = 180;

  static const int wsHeartbeatSeconds = 25;

  // HTTP endpoints, all relative to [apiBase].
  static const String info = '/info';
  static const String health = '/health';
  static const String pairRequest = '/pair/request';
  static const String pairStatus = '/pair/status'; // + /{requestId}
  static const String authVerify = '/auth/verify';
  static const String folder = '/folder';
  static const String filesList = '/files/list';
  static const String filesSearch = '/files/search';
  static const String filesMeta = '/files/meta';
  static const String filesRecent = '/files/recent';
  static const String filesThumbnail = '/files/thumbnail';
  static const String filesPreview = '/files/preview';
  static const String filesDownload = '/files/download';
  static const String filesFolder = '/files/folder';
  static const String filesRename = '/files/rename';
  static const String filesMove = '/files/move';
  static const String filesDelete = '/files';
  static const String uploadInit = '/uploads/init';
  static const String uploads = '/uploads'; // + /{id}, /{id}/complete
  static const String ws = '/ws';

  // Admin endpoints (loopback only, local Windows app).
  static const String adminDevices = '/admin/devices';
  static const String adminPairingApprove = '/admin/pairing/approve';
  static const String adminPairingReject = '/admin/pairing/reject';
  static const String adminPairingPending = '/admin/pairing/pending';

  // WebSocket message types (server to client).
  static const String wsHello = 'hello';
  static const String wsFileChanges = 'file_changes';
  static const String wsFolderChanged = 'folder_changed';
  static const String wsRevoked = 'revoked';
  static const String wsPong = 'pong';
  static const String wsPing = 'ping';
  static const String wsTransfer = 'transfer';
}

/// Sort fields accepted by the listing endpoint.
enum FileSortField {
  name('name'),
  modified('modified'),
  size('size'),
  kind('kind');

  const FileSortField(this.wire);
  final String wire;

  static FileSortField fromWire(String? value) {
    for (final f in FileSortField.values) {
      if (f.wire == value) return f;
    }
    return FileSortField.name;
  }
}
