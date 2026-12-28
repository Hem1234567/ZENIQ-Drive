import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:zeniq_authentication/authentication.dart';
import 'package:zeniq_file_management/file_management.dart';
import 'package:zeniq_file_transfer/file_transfer.dart';
import 'package:zeniq_local_store/local_store.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';

/// A complete in-process server stack for tests: real HTTPS, real WebSocket,
/// real filesystem watcher and a real SQLite database (in memory).
class TestStack {
  TestStack._({
    required this.rootDir,
    required this.tempDir,
    required this.db,
    required this.files,
    required this.transfers,
    required this.downloads,
    required this.uploads,
    required this.pairing,
    required this.tokens,
    required this.identity,
    required this.server,
  });

  final Directory rootDir;
  final Directory tempDir;
  final ZeniqDatabase db;
  final FileManagementService files;
  final TransferManager transfers;
  final DownloadService downloads;
  final UploadService uploads;
  final PairingService pairing;
  final TokenService tokens;
  final TlsIdentity identity;
  final ApiServer server;

  _Flag uploadsFlag = _Flag();

  bool get uploadsEnabled => uploadsFlag.value;
  set uploadsEnabled(bool value) => uploadsFlag.value = value;

  /// Files written by the watcher logs, for assertions.
  final List<FileChangeEvent> fileEvents = [];
  final List<String> logs = [];

  StreamSubscription<FileChangeEvent>? _eventSub;

  static Future<TestStack> start({
    Map<String, String> rootFiles = const {'hello.txt': 'hello world'},
    Duration reconcileInterval = const Duration(seconds: 30),
  }) async {
    final base = Directory.systemTemp.createTempSync('zeniq_test_');
    final root = Directory('${base.path}${Platform.pathSeparator}shared')
      ..createSync(recursive: true);
    final temp = Directory('${base.path}${Platform.pathSeparator}identity')
      ..createSync(recursive: true);
    for (final entry in rootFiles.entries) {
      final file = File('${root.path}${Platform.pathSeparator}${entry.key}');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }

    final db = ZeniqDatabase.inMemory();
    final files = FileManagementService(
      rootPath: root.path,
      reconcileInterval: reconcileInterval,
      onIndexPersist: db.replaceIndex,
    );
    final transfers = TransferManager();
    final downloads = DownloadService(files: files, transfers: transfers);
    final uploads = UploadService(files: files, transfers: transfers);
    final tokens = TokenService(db);
    final pairing = PairingService(store: db, tokenService: tokens);
    final identity = TlsIdentity.generate(
      commonName: 'Test Computer',
      dnsNames: ['localhost'],
      ipAddresses: ['127.0.0.1'],
    );
    final logs = <String>[];
    final uploadsFlag = _Flag();
    late final ApiServer server;
    late final TestStack stack;
    server = ApiServer(
      files: files,
      transfers: transfers,
      downloads: downloads,
      uploads: uploads,
      pairing: pairing,
      devices: db,
      tokens: tokens,
      identity: identity,
      serverId: 'test-server-id',
      serverName: () => 'Test Computer',
      uploadsEnabled: () => uploadsFlag.value,
      adminSecret: 'test-admin-secret',
      onLog: (level, message) {
        final line = '$level: $message';
        logs.add(line);
        stack.logs.add(line);
      },
    );
    stack = TestStack._(
      rootDir: root,
      tempDir: temp,
      db: db,
      files: files,
      transfers: transfers,
      downloads: downloads,
      uploads: uploads,
      pairing: pairing,
      tokens: tokens,
      identity: identity,
      server: server,
    );
    stack.uploadsFlag = uploadsFlag;
    await files.start();
    stack._eventSub = files.changes.listen(stack.fileEvents.add);
    await server.start(address: InternetAddress.loopbackIPv4, port: 0);
    return stack;
  }

  int get port => server.boundPort;
  String get fingerprint => identity.fingerprint;

  ZeniqClient newClient({String? token}) => ZeniqClient(
    host: '127.0.0.1',
    port: port,
    fingerprint: fingerprint,
    token: token,
  );

  /// Runs the full QR pairing flow and returns an authenticated client.
  Future<({ZeniqClient client, PairGrant grant})> pair({
    String deviceName = 'Test Phone',
    PermissionSet? permissions,
    bool approve = true,
  }) async {
    final session = pairing.createSession();
    final client = newClient();
    final start = await client.requestPairing(
      secret: session.secret,
      deviceName: deviceName,
      deviceType: 'phone',
      platform: 'android',
    );
    if (approve) {
      await server.approvePairing(start.requestId, permissions: permissions);
    }
    PairRequestPoll poll;
    var attempts = 0;
    do {
      poll = await client.pollPairing(start.requestId, start.pollKey);
      attempts++;
      if (poll.state == PairRequestState.pending) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } while (poll.state == PairRequestState.pending && attempts < 100);
    if (poll.state != PairRequestState.approved || poll.grant == null) {
      throw StateError('Pairing did not complete: ${poll.state.name}');
    }
    client.token = poll.grant!.token;
    return (client: client, grant: poll.grant!);
  }

  Future<void> dispose() async {
    await _eventSub?.cancel();
    await server.dispose();
    await pairing.dispose();
    files.stop();
    await files.dispose();
    await uploads.dispose();
    await transfers.dispose();
    db.close();
    try {
      if (rootDir.parent.existsSync()) {
        rootDir.parent.deleteSync(recursive: true);
      }
    } catch (_) {}
  }
}

/// Waits until [condition] is true or the timeout expires.
Future<void> waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
  Duration step = const Duration(milliseconds: 40),
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > timeout) {
      throw TimeoutException('Condition was not met within $timeout');
    }
    await Future<void>.delayed(step);
  }
}

/// Waits for the first event that matches [predicate].
Future<Map<String, dynamic>> waitForEvent(
  List<Map<String, dynamic>> events,
  bool Function(Map<String, dynamic>) predicate, {
  Duration timeout = const Duration(seconds: 8),
  int fromIndex = 0,
}) async {
  final watch = Stopwatch()..start();
  while (true) {
    for (var i = fromIndex; i < events.length; i++) {
      if (predicate(events[i])) return events[i];
    }
    if (watch.elapsed > timeout) {
      throw TimeoutException('Event was not received within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
}

/// A 1x1 transparent PNG used for image tests.
final List<int> kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

class _Flag {
  bool value = true;
}
