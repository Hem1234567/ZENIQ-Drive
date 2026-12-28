import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// The server's self-signed TLS identity and its SHA-256 fingerprint.
///
/// The fingerprint is the value placed in the pairing QR code and pinned by
/// clients. No certificate authority is involved, so clients never rely on a
/// system trust store or on a certificate validation bypass.
class TlsIdentity {
  const TlsIdentity({
    required this.certificatePem,
    required this.privateKeyPem,
    required this.fingerprint,
  });

  final String certificatePem;
  final String privateKeyPem;

  /// Lower-case hex SHA-256 of the DER encoded certificate.
  final String fingerprint;

  SecurityContext createServerContext() {
    final context = SecurityContext();
    context.useCertificateChainBytes(utf8.encode(certificatePem));
    context.usePrivateKeyBytes(utf8.encode(privateKeyPem));
    return context;
  }

  /// Computes the SHA-256 fingerprint of a PEM certificate.
  static String fingerprintFromCertificatePem(String pem) {
    final body = pem
        .replaceAll(RegExp(r'-----[A-Z ]+-----'), '')
        .replaceAll(RegExp(r'\s'), '');
    final der = base64.decode(body);
    return fingerprintFromDer(der);
  }

  static String fingerprintFromDer(List<int> der) =>
      sha256.convert(der).toString();

  static bool isFingerprint(String value) =>
      RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

  /// Generates a new EC P-256 key and self-signed certificate.
  static TlsIdentity generate({
    required String commonName,
    required List<String> dnsNames,
    required List<String> ipAddresses,
    int validityDays = 3650,
  }) {
    final keyPair = CryptoUtils.generateEcKeyPair(curve: 'prime256v1');
    final privateKey = keyPair.privateKey as ECPrivateKey;
    final publicKey = keyPair.publicKey as ECPublicKey;

    final sans = <String>{
      'localhost',
      if (commonName.trim().isNotEmpty) commonName.trim(),
      'zeniq-drive.local',
      ...dnsNames,
      ...ipAddresses,
    }.toList();

    final csr = X509Utils.generateEccCsrPem(
      {
        'CN': commonName.trim().isEmpty ? 'ZENIQ Drive' : commonName.trim(),
        'O': 'ZENIQ Drive',
      },
      privateKey,
      publicKey,
      san: sans,
    );

    final random = Random.secure();
    final serialBytes = List<int>.generate(12, (_) => random.nextInt(256));
    var serial = BigInt.parse(
      serialBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      radix: 16,
    );
    if (serial == BigInt.zero) serial = BigInt.one;

    final notBefore = DateTime.now().subtract(const Duration(days: 1));
    final certificatePem = X509Utils.generateSelfSignedCertificate(
      privateKey,
      csr,
      validityDays,
      sans: sans,
      serialNumber: serial.toString(),
      notBefore: notBefore,
    );
    final keyPem = CryptoUtils.encodeEcPrivateKeyToPem(privateKey);
    return TlsIdentity(
      certificatePem: certificatePem,
      privateKeyPem: keyPem,
      fingerprint: fingerprintFromCertificatePem(certificatePem),
    );
  }

  /// Loads `cert.pem` and `key.pem` from [directory], or creates them.
  static Future<TlsIdentity> loadOrCreate(
    String directory, {
    required String commonName,
    required List<String> dnsNames,
    required List<String> ipAddresses,
  }) async {
    final dir = Directory(directory);
    final certFile = File(p.join(dir.path, 'cert.pem'));
    final keyFile = File(p.join(dir.path, 'key.pem'));
    if (certFile.existsSync() && keyFile.existsSync()) {
      final cert = await certFile.readAsString();
      final key = await keyFile.readAsString();
      if (cert.contains('BEGIN CERTIFICATE') && key.contains('PRIVATE KEY')) {
        try {
          final fingerprint = fingerprintFromCertificatePem(cert);
          return TlsIdentity(
            certificatePem: cert,
            privateKeyPem: key,
            fingerprint: fingerprint,
          );
        } catch (_) {
          // Corrupt identity files are replaced below.
        }
      }
    }
    final identity = generate(
      commonName: commonName,
      dnsNames: dnsNames,
      ipAddresses: ipAddresses,
    );
    await dir.create(recursive: true);
    await certFile.writeAsString(identity.certificatePem, flush: true);
    await keyFile.writeAsString(identity.privateKeyPem, flush: true);
    return identity;
  }
}

/// Creates an [HttpClient] that accepts exactly one server certificate,
/// identified by its pinned SHA-256 fingerprint.
///
/// Any other certificate, including a valid public certificate or another
/// self-signed certificate, is rejected. The callback is scoped to this
/// client instance; it is not a global bypass.
HttpClient createPinnedHttpClient({
  required String expectedFingerprint,
  Duration timeout = const Duration(seconds: 15),
  void Function()? onMismatch,
}) {
  final expected = expectedFingerprint.toLowerCase();
  if (!TlsIdentity.isFingerprint(expected)) {
    throw ArgumentError.value(
      expectedFingerprint,
      'expectedFingerprint',
      'Must be a 64 character hex SHA-256 fingerprint',
    );
  }
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..idleTimeout = const Duration(seconds: 15);
  client.badCertificateCallback = (cert, host, port) {
    final actual = TlsIdentity.fingerprintFromDer(cert.der);
    final now = DateTime.now();
    final valid =
        !now.isBefore(cert.startValidity) && !now.isAfter(cert.endValidity);
    if (actual == expected && valid) return true;
    onMismatch?.call();
    return false;
  };
  return client;
}
