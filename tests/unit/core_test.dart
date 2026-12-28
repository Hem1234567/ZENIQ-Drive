import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:zeniq_authentication/authentication.dart';
import 'package:zeniq_device_discovery/device_discovery.dart';
import 'package:zeniq_file_transfer/file_transfer.dart';
import 'package:zeniq_local_store/local_store.dart';
import 'package:zeniq_shared_core/shared_core.dart';

void main() {
  group('relative path validation', () {
    test('accepts safe relative paths', () {
      expect(normalizeRelativePath(''), '');
      expect(normalizeRelativePath('a/b/c.txt'), 'a/b/c.txt');
      expect(normalizeRelativePath(r'a\b\c.txt'), 'a/b/c.txt');
      expect(normalizeRelativePath('folder/'), 'folder');
      expect(
        normalizeRelativePath('My Photos/2026/Beach.JPG'),
        'My Photos/2026/Beach.JPG',
      );
      expect(relativeBasename('a/b/c.txt'), 'c.txt');
      expect(relativeParent('a/b/c.txt'), 'a/b');
      expect(relativeParent('c.txt'), '');
      expect(joinRelative('a/b', 'c.txt'), 'a/b/c.txt');
      expect(joinRelative('', 'c.txt'), 'c.txt');
    });

    test('rejects traversal, absolute paths, ADS and reserved names', () {
      final bad = <String>[
        '../secret.txt',
        'a/../../b.txt',
        '..',
        '/etc/passwd',
        r'\windows\system32\cmd.exe',
        'C:/Windows/win.ini',
        r'C:\Users\me',
        r'\\server\share\file',
        'file.txt:stream',
        'a/b:c',
        'con',
        'CON.txt',
        'a/nul.txt',
        'a/com1',
        'a/lpt9.log',
        '.zeniq-tmp',
        '.zeniq',
        'a//b',
        'bad<name',
        'bad>name',
        'bad|name',
        'bad?name',
        'bad*name',
        'bad"name',
        'trailing.',
        ' leading',
        'trailing ',
        'has\u0000null',
        'has\u0007bell',
      ];
      for (final path in bad) {
        expect(
          () => normalizeRelativePath(path),
          throwsA(isA<PathValidationException>()),
          reason: 'Should reject: $path',
        );
      }
      expect(
        () => normalizeRelativePath('', allowEmpty: false),
        throwsA(isA<PathValidationException>()),
      );
    });

    test('validateFileName checks single names', () {
      expect(validateFileName('report.pdf'), 'report.pdf');
      expect(
        () => validateFileName(''),
        throwsA(isA<PathValidationException>()),
      );
      expect(
        () => validateFileName('.'),
        throwsA(isA<PathValidationException>()),
      );
      expect(
        () => validateFileName('..'),
        throwsA(isA<PathValidationException>()),
      );
      expect(
        () => validateFileName('a' * 201),
        throwsA(isA<PathValidationException>()),
      );
      expect(
        () => validateFileName('prn'),
        throwsA(isA<PathValidationException>()),
      );
    });

    test('overlap helpers are correct', () {
      expect(isSameOrInside('a/b', 'a'), isTrue);
      expect(isSameOrInside('a', 'a'), isTrue);
      expect(isSameOrInside('ab', 'a'), isFalse);
      expect(isSameOrInside('a', ''), isTrue);
      expect(pathsOverlap('a', 'a/b'), isTrue);
      expect(pathsOverlap('a/b', 'a/c'), isFalse);
    });
  });

  group('pairing payload', () {
    PairingPayload sample() => PairingPayload(
      deviceId: '0123456789abcdef0123456789abcdef',
      host: '192.168.1.20',
      port: 47821,
      fingerprint: 'a' * 64,
      secret: 'secret-value-1234567890',
      code: '123456',
      serverName: 'My Computer',
    );

    test('encodes and decodes a round trip', () {
      final payload = sample();
      final encoded = payload.encode();
      expect(encoded.startsWith(PairingPayload.prefix), isTrue);
      final decoded = PairingPayload.decode(encoded);
      expect(decoded.deviceId, payload.deviceId);
      expect(decoded.host, payload.host);
      expect(decoded.port, payload.port);
      expect(decoded.fingerprint, payload.fingerprint);
      expect(decoded.secret, payload.secret);
      expect(decoded.code, payload.code);
      expect(decoded.serverName, payload.serverName);
    });

    test('rejects damaged and foreign codes', () {
      expect(PairingPayload.tryDecode('hello world'), isNull);
      expect(PairingPayload.tryDecode('ZENIQ1:not-base64!!'), isNull);
      expect(
        PairingPayload.tryDecode(
          'ZENIQ1:${base64Url.encode(utf8.encode('{}'))}',
        ),
        isNull,
      );

      Map<String, dynamic> base() => {
        'v': 1,
        'id': 'device-1',
        'h': '192.168.1.5',
        'p': 47821,
        'f': 'b' * 64,
        's': 'a-very-long-secret-value',
        'c': '654321',
        'n': 'PC',
      };
      String encodeMap(Map<String, dynamic> m) =>
          'ZENIQ1:${base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '')}';

      expect(PairingPayload.decode(encodeMap(base())).host, '192.168.1.5');
      expect(
        () => PairingPayload.decode(encodeMap(base()..['v'] = 2)),
        throwsFormatException,
      );
      expect(
        () => PairingPayload.decode(encodeMap(base()..['p'] = 0)),
        throwsFormatException,
      );
      expect(
        () => PairingPayload.decode(encodeMap(base()..['f'] = 'short')),
        throwsFormatException,
      );
      expect(
        () => PairingPayload.decode(encodeMap(base()..['c'] = '12')),
        throwsFormatException,
      );
      expect(
        () => PairingPayload.decode(encodeMap(base()..['s'] = 'short')),
        throwsFormatException,
      );
    });
  });

  group('permissions', () {
    test('read-only set has no changing permission', () {
      expect(PermissionSet.readOnly.isReadOnly, isTrue);
      expect(PermissionSet.readOnly.allows(DevicePermission.browse), isTrue);
      expect(PermissionSet.readOnly.allows(DevicePermission.upload), isFalse);
      expect(PermissionSet.everything.isReadOnly, isFalse);
      expect(PermissionSet.none.isEmpty, isTrue);
    });

    test('JSON round trip preserves permissions', () {
      final set = PermissionSet.readOnly
          .withPermission(DevicePermission.upload, true)
          .withPermission(DevicePermission.rename, true);
      final json = set.toJson();
      expect(json, ['browse', 'download', 'preview', 'rename', 'upload']);
      final decoded = PermissionSet.fromJson(json);
      expect(decoded, set);
      expect(decoded.allows(DevicePermission.upload), isTrue);
      expect(decoded.allows(DevicePermission.delete), isFalse);
      expect(PermissionSet.fromJson('garbage'), PermissionSet.readOnly);
      expect(PermissionSet.fromJson(['browse', 'unknown']).granted, {
        DevicePermission.browse,
      });
    });
  });

  group('byte ranges and ETags', () {
    test('parses valid ranges', () {
      final a = parseRangeHeader('bytes=0-4', 10)!;
      expect(a.start, 0);
      expect(a.end, 4);
      expect(a.length, 5);
      expect(a.contentRange, 'bytes 0-4/10');

      final b = parseRangeHeader('bytes=5-', 10)!;
      expect(b.start, 5);
      expect(b.end, 9);
      expect(b.length, 5);

      final c = parseRangeHeader('bytes=-3', 10)!;
      expect(c.start, 7);
      expect(c.end, 9);

      final d = parseRangeHeader('bytes=8-100', 10)!;
      expect(d.end, 9);

      final e = parseRangeHeader('bytes=-500', 10)!;
      expect(e.start, 0);
      expect(e.end, 9);
    });

    test('handles missing, malformed and unsatisfiable ranges', () {
      expect(parseRangeHeader(null, 10), isNull);
      expect(parseRangeHeader('', 10), isNull);
      expect(parseRangeHeader('items=0-5', 10), isNull);
      expect(parseRangeHeader('bytes=abc', 10), isNull);
      expect(parseRangeHeader('bytes=5-2', 10), isNull);
      expect(
        () => parseRangeHeader('bytes=10-', 10),
        throwsA(isA<RangeNotSatisfiable>()),
      );
      expect(
        () => parseRangeHeader('bytes=0-0', 0),
        throwsA(isA<RangeNotSatisfiable>()),
      );
    });

    test('builds and matches ETags', () {
      final etag = buildEtag(1024, DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(etag.startsWith('"'), isTrue);
      expect(etagMatches(null, etag), isFalse);
      expect(etagMatches('', etag), isFalse);
      expect(etagMatches(etag, etag), isTrue);
      expect(etagMatches('W/$etag', etag), isTrue);
      expect(etagMatches('"other", $etag', etag), isTrue);
      expect(etagMatches('*', etag), isTrue);
      expect(etagMatches('"other"', etag), isFalse);
    });
  });

  group('file types', () {
    test('classifies common kinds', () {
      expect(FileTypes.kindFor('photo.JPG'), FileKind.image);
      expect(FileTypes.kindFor('report.pdf'), FileKind.pdf);
      expect(FileTypes.kindFor('notes.txt'), FileKind.text);
      expect(FileTypes.kindFor('main.dart'), FileKind.code);
      expect(FileTypes.kindFor('letter.docx'), FileKind.word);
      expect(FileTypes.kindFor('sheet.xlsx'), FileKind.excel);
      expect(FileTypes.kindFor('slides.pptx'), FileKind.powerpoint);
      expect(FileTypes.kindFor('bundle.zip'), FileKind.archive);
      expect(FileTypes.kindFor('app.apk'), FileKind.apk);
      expect(FileTypes.kindFor('setup.exe'), FileKind.executable);
      expect(FileTypes.kindFor('folder', isDirectory: true), FileKind.folder);
    });

    test('preview kinds are safe', () {
      expect(FileTypes.previewKindFor('photo.png'), PreviewKind.image);
      expect(FileTypes.previewKindFor('report.pdf'), PreviewKind.pdf);
      expect(FileTypes.previewKindFor('clip.mp4'), PreviewKind.video);
      expect(FileTypes.previewKindFor('clip.mkv'), PreviewKind.none);
      expect(FileTypes.previewKindFor('song.mp3'), PreviewKind.audio);
      expect(FileTypes.previewKindFor('notes.txt'), PreviewKind.text);
      expect(FileTypes.previewKindFor('page.html'), PreviewKind.code);
      expect(FileTypes.previewKindFor('icon.svg'), PreviewKind.code);
      expect(FileTypes.previewKindFor('app.apk'), PreviewKind.none);
      expect(FileTypes.previewKindFor('setup.exe'), PreviewKind.none);
      expect(FileTypes.supportsThumbnail('photo.jpg'), isTrue);
      expect(FileTypes.supportsThumbnail('icon.svg'), isFalse);
      expect(
        FileTypes.previewMimeFor('page.html'),
        'text/plain; charset=utf-8',
      );
      expect(FileTypes.previewMimeFor('setup.exe'), isNull);
    });

    test('error codes have recovery hints', () {
      for (final code in [
        ZeniqErrorCode.unauthorized,
        ZeniqErrorCode.forbidden,
        ZeniqErrorCode.deviceRevoked,
        ZeniqErrorCode.certificateMismatch,
        ZeniqErrorCode.serverUnavailable,
        ZeniqErrorCode.pairingExpired,
        ZeniqErrorCode.pairingInvalid,
        ZeniqErrorCode.rateLimited,
        ZeniqErrorCode.unsupportedMedia,
        ZeniqErrorCode.fileLocked,
        ZeniqErrorCode.timeout,
      ]) {
        expect(recoveryHintFor(code), isNotEmpty, reason: code);
      }
    });
  });

  group('mDNS codec', () {
    MdnsServiceConfig config() => MdnsServiceConfig(
      name: 'Office PC',
      deviceId: '0123456789abcdef0123456789abcdef',
      port: 47821,
      fingerprint: 'c' * 64,
      addresses: const ['192.168.1.40'],
    );

    test('query round trip', () {
      final query = MdnsCodec.encodeQuery(kZeniqServiceFqdn);
      final questions = MdnsCodec.decodeQuestions(query);
      expect(questions, hasLength(1));
      expect(questions.first.name, kZeniqServiceFqdn);
      expect(questions.first.type, 12);
      expect(questions.first.unicastResponse, isTrue);
    });

    test('response carries service details', () {
      final response = MdnsCodec.encodeResponse(config());
      final services = MdnsCodec.decodeServices(response);
      expect(services, isNotEmpty);
      final s = services.first;
      expect(s.deviceId, '0123456789abcdef0123456789abcdef');
      expect(s.name, 'Office PC');
      expect(s.port, 47821);
      expect(s.fingerprint, 'c' * 64);
      expect(s.addresses, contains('192.168.1.40'));
      expect(s.version, '1');
    });

    test('service label is DNS safe', () {
      expect(MdnsServiceConfig.serviceLabel('My PC!'), 'My-PC');
      expect(MdnsServiceConfig.serviceLabel('???'), 'ZENIQ-Drive');
      expect(config().hostName.startsWith('zeniq-'), isTrue);
      expect(config().hostName.endsWith('.local'), isTrue);
    });

    test('network address classification', () {
      expect(NetworkEndpoints.isTailscaleAddress('100.100.1.2'), isTrue);
      expect(NetworkEndpoints.isTailscaleAddress('100.63.1.2'), isFalse);
      expect(NetworkEndpoints.isTailscaleAddress('192.168.1.2'), isFalse);
      expect(NetworkEndpoints.isPrivateLanAddress('192.168.1.2'), isTrue);
      expect(NetworkEndpoints.isPrivateLanAddress('10.0.0.5'), isTrue);
      expect(NetworkEndpoints.isPrivateLanAddress('172.20.1.1'), isTrue);
      expect(NetworkEndpoints.isPrivateLanAddress('172.32.1.1'), isFalse);
      expect(NetworkEndpoints.isPrivateLanAddress('8.8.8.8'), isFalse);
      expect(NetworkEndpoints.isLinkLocal('169.254.10.1'), isTrue);
    });
  });

  group('transfer manager', () {
    test('tracks progress, speed and completion', () async {
      final tm = TransferManager();
      final events = <TransferSnapshot>[];
      final sub = tm.events.listen(events.add);
      final id = tm.start(
        name: 'photo.jpg',
        remotePath: 'photos/photo.jpg',
        direction: TransferDirection.download,
        totalBytes: 1000,
        deviceId: 'device-1',
        deviceName: 'Pixel',
      );
      expect(tm.activeCount, 1);
      tm.update(id, transferredBytes: 500);
      expect(tm.byId(id)!.transferredBytes, 500);
      expect(tm.byId(id)!.progress, 0.5);
      tm.complete(id);
      expect(tm.activeCount, 0);
      expect(tm.recent, hasLength(1));
      expect(tm.recent.first.status, TransferStatus.completed);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(events, isNotEmpty);
      expect(events.last.status, TransferStatus.completed);
      await sub.cancel();
      await tm.dispose();
    });

    test('failAll fails active transfers', () async {
      final tm = TransferManager();
      final id = tm.start(
        name: 'a.bin',
        remotePath: 'a.bin',
        direction: TransferDirection.upload,
        totalBytes: 10,
      );
      expect(tm.activeCount, 1);
      tm.failAll('server stopped');
      expect(tm.activeCount, 0);
      expect(tm.recent.first.status, TransferStatus.failed);
      expect(tm.recent.first.error, 'server stopped');
      expect(tm.byId(id), isNull);
      await tm.dispose();
    });
  });

  group('SQLite store', () {
    late ZeniqDatabase db;

    setUp(() => db = ZeniqDatabase.inMemory());
    tearDown(() => db.close());

    test('settings round trip', () {
      expect(db.getSetting('missing'), isNull);
      db.setSetting('serverName', 'Home PC');
      db.setSetting('port', '47821');
      expect(db.getSetting('serverName'), 'Home PC');
      expect(db.allSettings(), {'serverName': 'Home PC', 'port': '47821'});
      db.setSetting('serverName', 'Office PC');
      expect(db.getSetting('serverName'), 'Office PC');
      db.deleteSetting('port');
      expect(db.getSetting('port'), isNull);
      db.clearSettings();
      expect(db.allSettings(), isEmpty);
    });

    test('device store keeps hashed tokens and permissions', () async {
      final device = PairedDevice(
        id: '0123456789abcdef0123456789abcdef',
        name: 'Pixel 8',
        deviceType: 'phone',
        platform: 'android',
        ipAddress: '192.168.1.9',
        pairedAt: DateTime.utc(2026, 1, 1),
        lastConnectedAt: DateTime.utc(2026, 1, 2),
        permissions: PermissionSet.readOnly,
      );
      await db.upsert(DeviceRecord(device: device, tokenHash: 'hash-1'));
      final stored = await db.findById(device.id);
      expect(stored, isNotNull);
      expect(stored!.device.name, 'Pixel 8');
      expect(stored.tokenHash, 'hash-1');
      expect(stored.device.permissions, PermissionSet.readOnly);
      expect(await db.list(), hasLength(1));

      await db.updateName(device.id, 'My Phone');
      await db.updatePermissions(
        device.id,
        PermissionSet.readOnly.withPermission(DevicePermission.upload, true),
      );
      await db.updateLastConnected(
        device.id,
        time: DateTime.utc(2026, 2, 1),
        ipAddress: '192.168.1.10',
      );
      await db.setRevoked(device.id, true);
      final updated = (await db.findById(device.id))!;
      expect(updated.device.name, 'My Phone');
      expect(
        updated.device.permissions.allows(DevicePermission.upload),
        isTrue,
      );
      expect(updated.device.ipAddress, '192.168.1.10');
      expect(updated.device.revoked, isTrue);

      await db.remove(device.id);
      expect(await db.findById(device.id), isNull);
      await db.upsert(DeviceRecord(device: device, tokenHash: 'hash-2'));
      await db.upsert(
        DeviceRecord(
          device: device.copyWith(name: 'B'),
          tokenHash: 'h',
        ),
      );
      await db.removeAll();
      expect(await db.list(), isEmpty);
    });

    test('logs are bounded and ordered newest first', () {
      for (var i = 0; i < 10; i++) {
        db.addLog(i.isEven ? 'info' : 'error', 'message $i');
      }
      final logs = db.logs(limit: 5);
      expect(logs, hasLength(5));
      expect(logs.first.message, 'message 9');
      expect(logs.first.level, 'error');
      expect(db.logs(limit: 100).length, 10);
      db.clearLogs();
      expect(db.logs(), isEmpty);
    });

    test('transfer history round trip', () {
      db.saveTransfer(
        TransferSnapshot(
          id: 't1',
          name: 'file.bin',
          remotePath: 'file.bin',
          direction: TransferDirection.upload,
          status: TransferStatus.running,
          totalBytes: 100,
          transferredBytes: 10,
          speedBytesPerSecond: 0,
          deviceId: 'd1',
          deviceName: 'Phone',
          startedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      db.saveTransfer(
        TransferSnapshot(
          id: 't1',
          name: 'file.bin',
          remotePath: 'file.bin',
          direction: TransferDirection.upload,
          status: TransferStatus.completed,
          totalBytes: 100,
          transferredBytes: 100,
          speedBytesPerSecond: 0,
          deviceId: 'd1',
          deviceName: 'Phone',
          startedAt: DateTime.utc(2026, 1, 1),
          finishedAt: DateTime.utc(2026, 1, 1, 0, 1),
        ),
      );
      final recent = db.recentTransfers();
      expect(recent, hasLength(1));
      expect(recent.first.status, TransferStatus.completed);
      expect(recent.first.transferredBytes, 100);
      db.clearTransfers();
      expect(db.recentTransfers(), isEmpty);
    });

    test('file index cache round trip', () {
      db.replaceIndex([
        FileEntry(
          path: 'docs/readme.md',
          name: 'readme.md',
          isDirectory: false,
          size: 12,
          modified: DateTime.utc(2026, 1, 1),
          kind: FileKind.text,
        ),
        FileEntry(
          path: 'docs',
          name: 'docs',
          isDirectory: true,
          size: 0,
          modified: DateTime.utc(2026, 1, 1),
          kind: FileKind.folder,
        ),
      ]);
      final loaded = db.loadIndex();
      expect(loaded, hasLength(2));
      final file = loaded.firstWhere((e) => e.name == 'readme.md');
      expect(file.kind, FileKind.text);
      expect(file.size, 12);
      final dir = loaded.firstWhere((e) => e.isDirectory);
      expect(dir.path, 'docs');
      db.clearIndex();
      expect(db.loadIndex(), isEmpty);
    });
  });

  group('authentication services', () {
    test('tokens are hashed and revoked devices are rejected', () async {
      final store = ZeniqDatabase.inMemory();
      final tokens = TokenService(store);
      final device = PairedDevice(
        id: '0123456789abcdef0123456789abcdef',
        name: 'Pixel',
        deviceType: 'phone',
        platform: 'android',
        pairedAt: DateTime.utc(2026, 1, 1),
        permissions: PermissionSet.readOnly,
      );
      final issue = await tokens.issue(device.id);
      await store.upsert(DeviceRecord(device: device, tokenHash: issue.hash));
      final auth = await tokens.authenticate(issue.token);
      expect(auth.device.id, '0123456789abcdef0123456789abcdef');

      await expectLater(
        tokens.authenticate('zq.bad.token'),
        throwsA(isA<ZeniqException>()),
      );
      await expectLater(
        tokens.authenticate(null),
        throwsA(isA<ZeniqException>()),
      );

      await store.setRevoked('0123456789abcdef0123456789abcdef', true);
      try {
        await tokens.authenticate(issue.token);
        fail('revoked token must be rejected');
      } on ZeniqException catch (e) {
        expect(e.code, ZeniqErrorCode.deviceRevoked);
      }
      store.close();
    });

    test('pairing session is single use and expires', () async {
      final store = ZeniqDatabase.inMemory();
      var now = DateTime.utc(2026, 1, 1, 12);
      final pairing = PairingService(
        store: store,
        now: () => now,
        sessionTtl: const Duration(seconds: 60),
      );
      final session = pairing.createSession();
      expect(session.code, matches(RegExp(r'^\d{6}$')));
      expect(session.secret.length, greaterThanOrEqualTo(16));
      final request = pairing.submitRequest(
        secret: session.secret,
        deviceName: 'Pixel',
        deviceType: 'phone',
        platform: 'android',
        ipAddress: '192.168.1.9',
      );
      // A session can be consumed once.
      expect(
        () => pairing.submitRequest(
          secret: session.secret,
          deviceName: 'Other',
          deviceType: 'phone',
          platform: 'android',
          ipAddress: '192.168.1.9',
        ),
        throwsA(isA<ZeniqException>()),
      );
      await pairing.approve(request.requestId);
      final poll = pairing.poll(request.requestId, request.pollKey);
      expect(poll.state, PairRequestState.approved);
      expect(poll.grant!.token, startsWith('zq.'));

      final session2 = pairing.createSession();
      now = now.add(const Duration(seconds: 61));
      expect(pairing.activeSession, isNull);
      expect(
        () => pairing.submitRequest(
          code: session2.code,
          deviceName: 'Late',
          deviceType: 'phone',
          platform: 'android',
          ipAddress: '192.168.1.9',
        ),
        throwsA(isA<ZeniqException>()),
      );
      await pairing.dispose();
      store.close();
    });
  });
}
