import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'auth_context.dart';
import 'device_store.dart';
import 'secure_random.dart';

/// Issues and verifies long-lived device tokens.
///
/// Token format: `zq.<deviceId>.<secret>` where the secret is 32 random bytes
/// encoded as base64url. Only SHA-256(secret) is stored.
class TokenService {
  TokenService(this._store, {SecureRandom? random})
    : _random = random ?? SecureRandom();

  final DeviceStore _store;
  final SecureRandom _random;
  static const String _prefix = 'zq';

  static String _hashSecret(String secret) =>
      sha256.convert(utf8.encode(secret)).toString();

  /// Creates a new token for [deviceId] and returns `(token, tokenHash)`.
  Future<({String token, String hash})> issue(String deviceId) async {
    final secret = _random.token(32);
    final token = '$_prefix.$deviceId.$secret';
    return (token: token, hash: _hashSecret(secret));
  }

  /// Authenticates a bearer token. Throws [ZeniqException] on failure.
  Future<AuthContext> authenticate(String? token) async {
    final parts = _parseToken(token);
    if (parts == null) throw _unauthorized();
    final record = await _store.findById(parts.deviceId);
    if (record == null) throw _unauthorized();
    final expected = record.tokenHash;
    final actual = _hashSecret(parts.secret);
    if (!constantTimeStringEquals(expected, actual)) throw _unauthorized();
    if (record.device.revoked) {
      throw ZeniqException(
        ZeniqErrorCode.deviceRevoked,
        'This device was revoked by the computer owner.',
        statusCode: 401,
      );
    }
    return AuthContext(device: record.device, tokenId: actual.substring(0, 12));
  }

  ({String deviceId, String secret})? _parseToken(String? token) {
    if (token == null || token.length < 40 || token.length > 200) return null;
    if (token.contains('\n') || token.contains('\r')) return null;
    final parts = token.split('.');
    if (parts.length != 3 || parts[0] != _prefix) return null;
    final deviceId = parts[1];
    final secret = parts[2];
    if (!RegExp(r'^[a-f0-9]{24,64}$').hasMatch(deviceId)) return null;
    if (!RegExp(r'^[A-Za-z0-9_-]{40,64}$').hasMatch(secret)) return null;
    return (deviceId: deviceId, secret: secret);
  }

  ZeniqException _unauthorized() => ZeniqException(
    ZeniqErrorCode.unauthorized,
    'Device authentication failed.',
    statusCode: 401,
  );
}
