import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Cryptographic random helpers. Uses [Random.secure] only.
class SecureRandom {
  SecureRandom([Random? random]) : _random = random ?? Random.secure();

  final Random _random;

  Uint8List bytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _random.nextInt(256);
    }
    return out;
  }

  /// URL-safe random text without padding.
  String token([int byteLength = 32]) =>
      base64Url.encode(bytes(byteLength)).replaceAll('=', '');

  /// Lower-case hex string of [byteLength] random bytes.
  String hex([int byteLength = 16]) {
    final b = bytes(byteLength);
    final sb = StringBuffer();
    for (final v in b) {
      sb.write(v.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// Six digit numeric pairing code with a uniform distribution.
  String sixDigitCode() {
    final value = _random.nextInt(1000000);
    return value.toString().padLeft(6, '0');
  }
}

/// Compares two byte sequences without early exit.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Compares two strings in constant time over their UTF-8 bytes.
bool constantTimeStringEquals(String a, String b) =>
    constantTimeEquals(utf8.encode(a), utf8.encode(b));
