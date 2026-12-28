import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import '../support/test_stack.dart';

Matcher throwsZeniq(String code) =>
    throwsA(isA<ZeniqException>().having((e) => e.code, 'code', code));

void main() {
  late TestStack stack;

  setUp(() async {
    stack = await TestStack.start(
      rootFiles: {
        'hello.txt': 'hello world',
        'page.html': '<script>alert(1)</script><h1>Hi</h1>',
        'icon.svg': '<svg onload="alert(1)"></svg>',
      },
    );
  });

  tearDown(() async {
    await stack.dispose();
  });

  Future<({int status, String body})> rawGet(
    String path, {
    Map<String, String> headers = const {},
  }) async {
    final client = createPinnedHttpClient(
      expectedFingerprint: stack.fingerprint,
    );
    try {
      final request = await client.getUrl(
        Uri.parse('https://127.0.0.1:${stack.port}$path'),
      );
      headers.forEach(request.headers.set);
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      return (status: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }

  group('certificate pinning', () {
    test('a client with the wrong fingerprint is rejected', () async {
      final wrong = ZeniqClient(
        host: '127.0.0.1',
        port: stack.port,
        fingerprint: 'f' * 64,
      );
      await expectLater(
        wrong.info(),
        throwsZeniq(ZeniqErrorCode.certificateMismatch),
      );
      wrong.close();
    });

    test('a client with the right fingerprint connects', () async {
      final ok = stack.newClient();
      final info = await ok.info();
      expect(info.fingerprint, stack.fingerprint);
      ok.close();
    });

    test('there is no global certificate validation bypass', () async {
      // A plain HttpClient must reject the self-signed server certificate.
      final plain = HttpClient();
      try {
        await expectLater(() async {
          final request = await plain.getUrl(
            Uri.parse('https://127.0.0.1:${stack.port}/api/v1/info'),
          );
          final response = await request.close();
          await response.drain<void>();
        }(), throwsA(isA<HandshakeException>()));
      } finally {
        plain.close(force: true);
      }
    });

    test('createPinnedHttpClient validates the fingerprint format', () {
      expect(
        () => createPinnedHttpClient(expectedFingerprint: 'not-hex'),
        throwsArgumentError,
      );
    });
  });

  group('authentication on protected endpoints', () {
    test('requests without a token are rejected', () async {
      final anon = stack.newClient();
      await expectLater(anon.list(), throwsZeniq(ZeniqErrorCode.unauthorized));
      await expectLater(
        anon.search(query: 'hello'),
        throwsZeniq(ZeniqErrorCode.unauthorized),
      );
      await expectLater(
        anon.meta('hello.txt'),
        throwsZeniq(ZeniqErrorCode.unauthorized),
      );
      await expectLater(
        anon.recent(),
        throwsZeniq(ZeniqErrorCode.unauthorized),
      );
      await expectLater(
        anon.delete('hello.txt'),
        throwsZeniq(ZeniqErrorCode.unauthorized),
      );
      await expectLater(
        anon.openDownload('hello.txt'),
        throwsZeniq(ZeniqErrorCode.unauthorized),
      );
      anon.close();
    });

    test('a forged or truncated token is rejected', () async {
      final client = stack.newClient(
        token: 'zq.0123456789abcdef0123456789abcdef.${'a' * 43}',
      );
      await expectLater(
        client.verify(),
        throwsZeniq(ZeniqErrorCode.unauthorized),
      );
      client.close();
    });

    test('a revoked device loses access at once', () async {
      final paired = await stack.pair();
      expect(
        (await paired.client.verify()).pairedDeviceId,
        paired.grant.deviceId,
      );
      await stack.server.revokeDevice(paired.grant.deviceId);
      await expectLater(
        paired.client.verify(),
        throwsZeniq(ZeniqErrorCode.deviceRevoked),
      );
      await expectLater(
        paired.client.list(),
        throwsZeniq(ZeniqErrorCode.deviceRevoked),
      );
      paired.client.close();
    });

    test('a removed device loses access at once', () async {
      final paired = await stack.pair();
      await stack.server.revokeDevice(paired.grant.deviceId, remove: true);
      await expectLater(
        paired.client.verify(),
        throwsZeniq(ZeniqErrorCode.unauthorized),
      );
      paired.client.close();
    });

    test('read-only devices cannot change files or upload', () async {
      stack.uploadsEnabled = true;
      final paired = await stack.pair(permissions: PermissionSet.readOnly);
      final c = paired.client;
      await expectLater(
        c.createFolder(parent: '', name: 'new'),
        throwsZeniq(ZeniqErrorCode.forbidden),
      );
      await expectLater(
        c.rename(path: 'hello.txt', newName: 'renamed.txt'),
        throwsZeniq(ZeniqErrorCode.forbidden),
      );
      await expectLater(
        c.delete('hello.txt'),
        throwsZeniq(ZeniqErrorCode.forbidden),
      );
      await expectLater(
        c.uploadInit(path: 'up.bin', size: 4),
        throwsZeniq(ZeniqErrorCode.forbidden),
      );
      c.close();
    });

    test('admin endpoints demand the admin secret', () async {
      const path = '/api/v1/admin/devices';
      final noSecret = await rawGet(path);
      expect(noSecret.status, 403);
      final wrongSecret = await rawGet(
        path,
        headers: {ZeniqProtocol.adminHeader: 'wrong'},
      );
      expect(wrongSecret.status, 403);
      final good = await rawGet(
        path,
        headers: {ZeniqProtocol.adminHeader: 'test-admin-secret'},
      );
      expect(good.status, 200);
      expect(good.body, contains('devices'));
    });
  });

  group('pairing abuse protection', () {
    test('wrong pairing secrets are rate limited after 12 tries', () async {
      stack.pairing.createSession();
      final client = stack.newClient();
      final codes = <String>[];
      for (var i = 0; i < 15; i++) {
        try {
          await client.requestPairing(
            secret: 'wrong-secret-$i-0123456789',
            deviceName: 'Attacker',
          );
          codes.add('unexpected-success');
        } on ZeniqException catch (e) {
          codes.add(e.code);
        }
      }
      expect(codes.where((c) => c == ZeniqErrorCode.pairingInvalid).length, 12);
      expect(codes.last, ZeniqErrorCode.rateLimited);
      client.close();
    });

    test('pairing codes expire and can be used once', () async {
      final session = stack.pairing.createSession();
      final first = stack.newClient();
      await first.requestPairing(secret: session.secret, deviceName: 'First');
      final second = stack.newClient();
      await expectLater(
        second.requestPairing(secret: session.secret, deviceName: 'Second'),
        throwsZeniq(ZeniqErrorCode.pairingExpired),
      );
      first.close();
      second.close();
      stack.pairing.cancelSession();
      final third = stack.newClient();
      await expectLater(
        third.requestPairing(code: session.code, deviceName: 'Third'),
        throwsZeniq(ZeniqErrorCode.pairingExpired),
      );
      third.close();
    });
  });

  group('path safety over the API', () {
    test(
      'traversal, absolute paths and alternate data streams are rejected',
      () async {
        final paired = await stack.pair(permissions: PermissionSet.everything);
        final c = paired.client;
        for (final bad in [
          '../outside.txt',
          'a/../../outside.txt',
          '/etc/passwd',
          r'C:\Windows\win.ini',
          r'\\server\share\file',
          'hello.txt:stream',
          'CON',
          '.zeniq-tmp/uploads/x.part',
        ]) {
          await expectLater(
            c.meta(bad),
            throwsZeniq(ZeniqErrorCode.pathRejected),
            reason: 'meta($bad)',
          );
          await expectLater(
            c.list(path: bad),
            throwsZeniq(ZeniqErrorCode.pathRejected),
            reason: 'list($bad)',
          );
          await expectLater(
            c.delete(bad),
            throwsZeniq(ZeniqErrorCode.pathRejected),
            reason: 'delete($bad)',
          );
        }
        await expectLater(
          c.uploadInit(path: '../evil.bin', size: 4),
          throwsZeniq(ZeniqErrorCode.pathRejected),
        );
        await expectLater(
          c.uploadInit(path: 'evil.bin:stream', size: 4),
          throwsZeniq(ZeniqErrorCode.pathRejected),
        );
        await expectLater(
          c.uploadInit(path: '.zeniq-tmp/evil.bin', size: 4),
          throwsZeniq(ZeniqErrorCode.pathRejected),
        );
        c.close();
      },
    );

    test('the staging folder is not listed or searched', () async {
      final paired = await stack.pair();
      final c = paired.client;
      final root = await c.list();
      expect(root.entries.any((e) => e.name == kTempFolderName), isFalse);
      final search = await c.search(query: 'zeniq-tmp');
      expect(search.entries, isEmpty);
      c.close();
    });

    test('symlinks and junctions cannot escape the shared folder', () async {
      if (!Platform.isWindows) {
        return;
      }
      final outside = Directory.systemTemp.createTempSync('zeniq_outside_');
      try {
        File('${outside.path}\\secret.txt').writeAsStringSync('top secret');
        final junction = '${stack.rootDir.path}\\escape';
        final result = await Process.run('cmd', [
          '/c',
          'mklink',
          '/J',
          junction,
          outside.path,
        ]);
        expect(
          result.exitCode,
          0,
          reason: 'junction creation failed: ${result.stderr}',
        );

        stack.files.scheduleReconcile();
        await Future<void>.delayed(const Duration(milliseconds: 300));

        final paired = await stack.pair(permissions: PermissionSet.everything);
        final c = paired.client;
        final root = await c.list();
        expect(root.entries.any((e) => e.name == 'escape'), isFalse);
        await expectLater(
          c.list(path: 'escape'),
          throwsZeniq(ZeniqErrorCode.pathRejected),
        );
        await expectLater(
          c.meta('escape/secret.txt'),
          throwsZeniq(ZeniqErrorCode.pathRejected),
        );
        await expectLater(
          c.openDownload('escape/secret.txt'),
          throwsZeniq(ZeniqErrorCode.pathRejected),
        );
        await expectLater(
          c.uploadInit(path: 'escape/new.txt', size: 4),
          throwsZeniq(ZeniqErrorCode.pathRejected),
        );
        c.close();
      } finally {
        try {
          await Process.run('cmd', [
            '/c',
            'rmdir',
            '${stack.rootDir.path}\\escape',
          ]);
        } catch (_) {}
        try {
          outside.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('HTML and SVG previews are downgraded to plain text', () async {
      final paired = await stack.pair();
      final c = paired.client;
      for (final name in ['page.html', 'icon.svg']) {
        final stream = await c.openPreview(name);
        try {
          final type = stream.response.headers.contentType;
          expect(type?.mimeType, 'text/plain', reason: name);
          expect(type?.charset, 'utf-8', reason: name);
        } finally {
          await stream.stream.drain<void>();
          await stream.abort();
        }
      }
      c.close();
    });
  });

  group('upload limits', () {
    test('an upload larger than the limit is refused', () async {
      stack.uploadsEnabled = true;
      final paired = await stack.pair(permissions: PermissionSet.everything);
      final c = paired.client;
      await expectLater(
        c.uploadInit(
          path: 'huge.bin',
          size: ZeniqProtocol.defaultMaxUploadBytes + 1,
        ),
        throwsZeniq(ZeniqErrorCode.payloadTooLarge),
      );
      c.close();
    });

    test('uploads are refused when uploads are disabled', () async {
      stack.uploadsEnabled = false;
      final paired = await stack.pair(permissions: PermissionSet.everything);
      final c = paired.client;
      await expectLater(
        c.uploadInit(path: 'small.bin', size: 4),
        throwsZeniq(ZeniqErrorCode.forbidden),
      );
      c.close();
    });
  });

  group('secrets never reach logs', () {
    test('logs do not contain pairing secrets or tokens', () async {
      final paired = await stack.pair();
      await paired.client.list();
      final session = stack.pairing.createSession();
      final c = stack.newClient();
      await c.requestPairing(secret: session.secret, deviceName: 'Logged');
      await c.info();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final all = stack.logs.join('\n');
      expect(all, isNotEmpty);
      expect(all, isNot(contains(session.secret)));
      expect(all, isNot(contains(session.code)));
      expect(all, isNot(contains(paired.grant.token)));
      expect(all, isNot(contains('test-admin-secret')));
      c.close();
      paired.client.close();
    });
  });
}
