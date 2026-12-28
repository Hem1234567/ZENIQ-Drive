/// Stable machine readable error codes shared by server and client.
class ZeniqErrorCode {
  ZeniqErrorCode._();

  static const unauthorized = 'unauthorized';
  static const forbidden = 'forbidden';
  static const notFound = 'not_found';
  static const conflict = 'conflict';
  static const invalidRequest = 'invalid_request';
  static const payloadTooLarge = 'payload_too_large';
  static const rangeNotSatisfiable = 'range_not_satisfiable';
  static const rateLimited = 'rate_limited';
  static const pairingExpired = 'pairing_expired';
  static const pairingInvalid = 'pairing_invalid';
  static const pairingRejected = 'pairing_rejected';
  static const deviceRevoked = 'device_revoked';
  static const unsupportedMedia = 'unsupported_media';
  static const notSharedFolder = 'not_shared_folder';
  static const pathRejected = 'path_rejected';
  static const fileLocked = 'file_locked';
  static const internal = 'internal_error';
  static const network = 'network_error';
  static const serverUnavailable = 'server_unavailable';
  static const certificateMismatch = 'certificate_mismatch';
  static const timeout = 'timeout';
  static const cancelled = 'cancelled';
}

/// An error that is safe to show to a user. Raw exception text is never put
/// in [message]; it goes to logs only.
class ZeniqException implements Exception {
  ZeniqException(this.code, this.message, {this.statusCode = 400, this.detail});

  final String code;
  final String message;
  final int statusCode;

  /// Technical detail for logs. Never send this to a client.
  final String? detail;

  @override
  String toString() => 'ZeniqException($code, $statusCode): $message';
}

/// Human readable recovery hint for an error code.
String recoveryHintFor(String code) {
  switch (code) {
    case ZeniqErrorCode.unauthorized:
      return 'Pair this computer again from Windows: Connection > Pair new device.';
    case ZeniqErrorCode.deviceRevoked:
      return 'This device was revoked on the computer. Pair it again to get access.';
    case ZeniqErrorCode.certificateMismatch:
      return 'The computer identity does not match the saved one. Pair it again only if you trust the change.';
    case ZeniqErrorCode.serverUnavailable:
    case ZeniqErrorCode.network:
      return 'Check that the computer is on, ZENIQ Drive is sharing, and both devices use the same Wi-Fi.';
    case ZeniqErrorCode.pairingExpired:
      return 'Create a new pairing QR code on the computer and scan it again.';
    case ZeniqErrorCode.pairingInvalid:
      return 'Scan a new QR code from the computer or enter a new pairing code.';
    case ZeniqErrorCode.pairingRejected:
      return 'The computer owner rejected the request. Ask them to approve it next time.';
    case ZeniqErrorCode.rateLimited:
      return 'Too many attempts. Wait a few minutes and try again.';
    case ZeniqErrorCode.unsupportedMedia:
      return 'This file type cannot be previewed here. Download it or open it with another app.';
    case ZeniqErrorCode.fileLocked:
      return 'Another program is using this file. Close it on the computer and try again.';
    case ZeniqErrorCode.notSharedFolder:
      return 'The shared folder is not available. Check the folder on the computer.';
    case ZeniqErrorCode.forbidden:
      return 'This device does not have the needed permission. Enable it on the computer.';
    case ZeniqErrorCode.timeout:
      return 'The computer did not answer in time. Check the connection and try again.';
    default:
      return 'Try again. If it still fails, restart sharing on the computer.';
  }
}
