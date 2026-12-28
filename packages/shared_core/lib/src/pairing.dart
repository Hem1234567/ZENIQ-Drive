import 'dart:convert';

import 'permissions.dart';

/// Contents of the pairing QR code.
///
/// The QR encodes `ZENIQ1:<base64url(json)>` with:
/// version, deviceId, host, port, fingerprint, secret, code and name.
class PairingPayload {
  const PairingPayload({
    required this.deviceId,
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.secret,
    required this.code,
    required this.serverName,
    this.version = currentVersion,
  });

  static const int currentVersion = 1;
  static const String prefix = 'ZENIQ1:';

  final int version;

  /// Stable random identity of the server.
  final String deviceId;

  /// Host name or IP address of the computer.
  final String host;
  final int port;

  /// Lower-case hex SHA-256 of the server certificate (DER).
  final String fingerprint;

  /// Short-lived, single-use pairing secret (base64url, 32 random bytes).
  final String secret;

  /// Six digit code for manual pairing, bound to the same pairing session.
  final String code;
  final String serverName;

  String encode() {
    final json = jsonEncode({
      'v': version,
      'id': deviceId,
      'h': host,
      'p': port,
      'f': fingerprint,
      's': secret,
      'c': code,
      'n': serverName,
    });
    return prefix + base64Url.encode(utf8.encode(json)).replaceAll('=', '');
  }

  Map<String, dynamic> toJson() => {
    'host': host,
    'port': port,
    'deviceId': deviceId,
    'fingerprint': fingerprint,
    'secret': secret,
    'code': code,
    'serverName': serverName,
  };

  /// Decodes a scanned QR string. Returns null when the data is not a valid
  /// ZENIQ Drive pairing payload.
  static PairingPayload? tryDecode(String raw) {
    try {
      return decode(raw);
    } on FormatException {
      return null;
    }
  }

  static PairingPayload decode(String raw) {
    final text = raw.trim();
    if (!text.startsWith(prefix)) {
      throw const FormatException('Not a ZENIQ Drive pairing code.');
    }
    final body = text.substring(prefix.length);
    String decoded;
    try {
      final padded = body.padRight((body.length + 3) ~/ 4 * 4, '=');
      decoded = utf8.decode(base64Url.decode(padded));
    } on FormatException {
      throw const FormatException('Pairing code is damaged.');
    }
    dynamic parsed;
    try {
      parsed = jsonDecode(decoded);
    } on FormatException {
      throw const FormatException('Pairing code is damaged.');
    }
    if (parsed is! Map) {
      throw const FormatException('Pairing code is damaged.');
    }
    final version = (parsed['v'] as num?)?.toInt() ?? 0;
    if (version != currentVersion) {
      throw const FormatException('Pairing code version is not supported.');
    }
    final host = parsed['h'];
    final port = (parsed['p'] as num?)?.toInt() ?? 0;
    final fingerprint = (parsed['f'] as String?)?.toLowerCase() ?? '';
    final secret = parsed['s'] as String? ?? '';
    final code = parsed['c'] as String? ?? '';
    final deviceId = parsed['id'] as String? ?? '';
    final serverName = parsed['n'] as String? ?? '';
    if (host is! String ||
        host.isEmpty ||
        host.length > 255 ||
        port < 1 ||
        port > 65535 ||
        !_isFingerprint(fingerprint) ||
        secret.length < 16 ||
        code.length != 6 ||
        deviceId.isEmpty ||
        deviceId.length > 128) {
      throw const FormatException('Pairing code is incomplete.');
    }
    return PairingPayload(
      version: version,
      deviceId: deviceId,
      host: host,
      port: port,
      fingerprint: fingerprint,
      secret: secret,
      code: code,
      serverName: serverName.isEmpty ? host : serverName,
    );
  }

  static final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

  static bool _isFingerprint(String s) => _hex64.hasMatch(s);
}

/// Result returned to the pairing client once the owner approved the device.
class PairGrant {
  const PairGrant({
    required this.deviceId,
    required this.token,
    required this.serverId,
    required this.serverName,
    required this.fingerprint,
    required this.sharedFolderName,
    required this.permissions,
  });

  final String deviceId;

  /// Long-lived bearer token for this device. Returned only once.
  final String token;
  final String serverId;
  final String serverName;
  final String fingerprint;
  final String sharedFolderName;
  final PermissionSet permissions;

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'token': token,
    'serverId': serverId,
    'serverName': serverName,
    'fingerprint': fingerprint,
    'sharedFolderName': sharedFolderName,
    'permissions': permissions.toJson(),
  };

  factory PairGrant.fromJson(Map<String, dynamic> json) => PairGrant(
    deviceId: (json['deviceId'] as String?) ?? '',
    token: (json['token'] as String?) ?? '',
    serverId: (json['serverId'] as String?) ?? '',
    serverName: (json['serverName'] as String?) ?? '',
    fingerprint: (json['fingerprint'] as String?) ?? '',
    sharedFolderName: (json['sharedFolderName'] as String?) ?? '',
    permissions: PermissionSet.fromJson(json['permissions']),
  );
}

/// State of a pairing request while the Android client polls for approval.
enum PairRequestState { pending, approved, rejected, expired }

class PairRequestPoll {
  const PairRequestPoll({required this.state, this.grant, this.message});

  final PairRequestState state;
  final PairGrant? grant;
  final String? message;

  Map<String, dynamic> toJson() => {
    'state': state.name,
    if (grant != null) 'grant': grant!.toJson(),
    if (message != null) 'message': message,
  };

  factory PairRequestPoll.fromJson(Map<String, dynamic> json) {
    final state = PairRequestState.values.firstWhere(
      (s) => s.name == json['state'],
      orElse: () => PairRequestState.expired,
    );
    return PairRequestPoll(
      state: state,
      grant: json['grant'] is Map
          ? PairGrant.fromJson(Map<String, dynamic>.from(json['grant'] as Map))
          : null,
      message: json['message'] as String?,
    );
  }
}
