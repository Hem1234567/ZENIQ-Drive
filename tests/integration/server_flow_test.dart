import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import '../support/test_stack.dart';

void main() {
  late TestStack stack;

  setUp(() async {
    stack = await TestStack.start(
      rootFiles: {
        'hello.txt': 'hello world',
        'docs/readme.md': '# Read me',
        'docs/photo.png': '',
      },
    );
    File(
      '${stack.rootDir.path}${Platform.pathSeparator}docs${Platform.pathSeparator}photo.png',
    ).writeAsBytesSync(kTinyPng);
    // Refresh the index after adding the binary file.
    stack.files.scheduleReconcile();
    await waitUntil(() => stack.files.index.meta('docs/photo.png') != null);
  });

  tearDown(() async {
    await stack.dispose();
  });

  test('public info and health expose identity without secrets', () async {
    final client = stack.newClient();
    final info = await client.info();
    expect(info.serverId, 'test-server-id');
    expect(info.name, 'Test Computer');
    expect(info.fingerprint, stack.fingerprint);
    expect(info.apiVersion, 'v1');
    expect(info.sharedFolderName, 'shared');
    expect(info.uploadsEnabled, isTrue);
    expect(info.permissions, isNull);
    expect(await client.health(), isTrue);
    client.close();
  });

  test('pairing requires approval and returns a working token', () async {
    final session = stack.pairing.createSession();
    expect(session.code, matches(RegExp(r'^\d{6}$')));
    final client = stack.newClient();
    final start = await client.requestPairing(
      secret: session.secret,
      deviceName: 'Pixel 8',
      platform: 'android',
    );
    final pending = stack.server.pendingPairingRequests();
    expect(pending, hasLength(1));
    expect(pending.first.deviceName, 'Pixel 8');
    expect(pending.first.deviceType, 'phone');

    final poll1 = await client.pollPairing(start.requestId, start.pollKey);
    expect(poll1.state, PairRequestState.pending);
    expect(poll1.grant, isNull);

    await stack.server.approvePairing(start.requestId);
    final poll2 = await client.pollPairing(start.requestId, start.pollKey);
    expect(poll2.state, PairRequestState.approved);
    final grant = poll2.grant!;
    expect(grant.token, isNotEmpty);
    expect(grant.fingerprint, stack.fingerprint);
    expect(grant.serverName, 'Test Computer');
    expect(grant.permissions, PermissionSet.readOnly);

    client.token = grant.token;
    final info = await client.verify();
    expect(info.pairedDeviceId, grant.deviceId);
    expect(info.permissions, PermissionSet.readOnly);

    final devices = await stack.server.listDevices();
    expect(devices, hasLength(1));
    expect(devices.first.name, 'Pixel 8');
    client.close();
  });

  test('rejected pairing tells the device', () async {
    final session = stack.pairing.createSession();
    final client = stack.newClient();
    final start = await client.requestPairing(
      secret: session.secret,
      deviceName: 'Rejected Phone',
    );
    stack.server.rejectPairing(start.requestId);
    final poll = await client.pollPairing(start.requestId, start.pollKey);
    expect(poll.state, PairRequestState.rejected);
    expect(poll.grant, isNull);
    expect(await stack.server.listDevices(), isEmpty);
    client.close();
  });

  test('directory listing, search, meta and pagination work', () async {
    final paired = await stack.pair(permissions: PermissionSet.readOnly);
    final client = paired.client;
    final root = await client.list(path: '');
    expect(root.entries.map((e) => e.name), containsAll(['hello.txt', 'docs']));
    final docs = root.entries.firstWhere((e) => e.name == 'docs');
    expect(docs.isDirectory, isTrue);
    expect(docs.kind, FileKind.folder);

    final sub = await client.list(path: 'docs');
    expect(
      sub.entries.map((e) => e.name),
      containsAll(['readme.md', 'photo.png']),
    );

    final paged = await client.list(path: '', limit: 1);
    expect(paged.total, 2);
    expect(paged.entries, hasLength(1));
    expect(paged.offset, 0);

    final search = await client.search(query: 'read');
    expect(search.entries.single.path, 'docs/readme.md');
    expect(search.entries.single.kind, FileKind.text);

    final meta = await client.meta('hello.txt');
    expect(meta.size, 11);
    expect(meta.extension, 'txt');
    expect(meta.modified.year, greaterThan(2000));

    final folder = await client.folderInfo();
    expect(folder.fileCount, 3);
    expect(folder.folderCount, 1);
    expect(folder.totalSize, greaterThan(11));
    client.close();
  });

  test('download streams the file and supports Range requests', () async {
    final paired = await stack.pair();
    final client = paired.client;

    final full = await client.openDownload('hello.txt');
    expect(full.statusCode, 200);
    expect(full.headers.value('accept-ranges'), 'bytes');
    final bytes = await full.stream.fold<List<int>>([], (a, b) => a..addAll(b));
    expect(utf8.decode(bytes), 'hello world');

    final part = await client.openDownload('hello.txt', range: 'bytes=6-');
    expect(part.statusCode, 206);
    expect(part.headers.value('content-range'), 'bytes 6-10/11');
    final partBytes = await part.stream.fold<List<int>>(
      [],
      (a, b) => a..addAll(b),
    );
    expect(utf8.decode(partBytes), 'world');

    await expectLater(
      client.openDownload('hello.txt', range: 'bytes=50-'),
      throwsA(
        isA<ZeniqException>().having(
          (e) => e.code,
          'code',
          ZeniqErrorCode.rangeNotSatisfiable,
        ),
      ),
    );
    client.close();
  });

  test('preview serves safe types and rejects unsupported ones', () async {
    final paired = await stack.pair();
    final client = paired.client;

    final text = await client.fetchBytes('hello.txt');
    expect(utf8.decode(text), 'hello world');

    final png = await client.thumbnail('docs/photo.png');
    expect(png.sublist(0, 8), kTinyPng.sublist(0, 8));

    final exe = File('${stack.rootDir.path}${Platform.pathSeparator}tool.exe')
      ..writeAsBytesSync([1, 2, 3, 4]);
    await waitUntil(() => stack.files.index.meta('tool.exe') != null);
    await expectLater(
      client.openPreview('tool.exe'),
      throwsA(
        isA<ZeniqException>().having(
          (e) => e.code,
          'code',
          ZeniqErrorCode.unsupportedMedia,
        ),
      ),
    );
    exe.deleteSync();
    client.close();
  });

  test('websocket delivers hello, file changes and folder switch', () async {
    final paired = await stack.pair();
    final client = paired.client;
    final events = <Map<String, dynamic>>[];
    final connection = client.createEventConnection(onEvent: events.add);
    connection.start();
    final hello = await waitForEvent(events, (e) => e['type'] == 'hello');
    expect((hello['server'] as Map)['serverId'], 'test-server-id');
    expect((hello['folder'] as Map)['name'], 'shared');
    expect(connection.state, ZeniqEventConnectionState.connected);

    final marker = events.length;
    File(
      '${stack.rootDir.path}${Platform.pathSeparator}new.pdf',
    ).writeAsBytesSync([37, 80, 68, 70]);
    final created = await waitForEvent(
      events,
      (e) =>
          e['type'] == 'file_changes' &&
          (e['events'] as List).any(
            (ev) => ev['path'] == 'new.pdf' && ev['type'] == 'created',
          ),
      fromIndex: marker,
    );
    expect(created['revision'], isA<int>());
    await waitUntil(() => stack.files.index.meta('new.pdf') != null);

    final marker2 = events.length;
    final second = Directory(
      '${stack.rootDir.parent.path}${Platform.pathSeparator}second',
    )..createSync();
    File(
      '${second.path}${Platform.pathSeparator}other.txt',
    ).writeAsStringSync('other folder');
    await stack.files.switchFolder(second.path);
    final notice = await waitForEvent(
      events,
      (e) => e['type'] == 'folder_changed',
      fromIndex: marker2,
    );
    expect((notice['notice'] as Map)['reason'], 'switched');
    expect((notice['notice'] as Map)['folderName'], 'second');

    final listing = await client.list(path: '');
    expect(listing.entries.map((e) => e.name), ['other.txt']);

    // Previous folder content is no longer reachable.
    await expectLater(
      client.openDownload('new.pdf'),
      throwsA(isA<ZeniqException>()),
    );
    await expectLater(
      client.openDownload('../shared/hello.txt'),
      throwsA(
        isA<ZeniqException>().having(
          (e) => e.code,
          'code',
          ZeniqErrorCode.pathRejected,
        ),
      ),
    );

    // Same pairing still works after switching.
    final info = await client.verify();
    expect(info.sharedFolderName, 'second');
    await connection.close();
    client.close();
  });

  test('resumable upload stores the file and enforces permissions', () async {
    final full = await stack.pair(
      deviceName: 'Full Access Phone',
      permissions: PermissionSet.everything,
    );
    final client = full.client;
    final payload = Uint8List.fromList(
      List.generate(300 * 1024, (i) => i % 251),
    );

    // Uploading into a folder that does not exist is refused.
    await expectLater(
      client.uploadInit(path: 'missing/big.bin', size: 10),
      throwsA(isA<ZeniqException>().having((e) => e.statusCode, 'status', 404)),
    );
    final created = await client.createFolder(parent: '', name: 'uploads');
    expect(created.name, 'uploads');

    final init = await client.uploadInit(
      path: 'uploads/big.bin',
      size: payload.length,
    );
    expect(init.offset, 0);
    final firstChunk = payload.sublist(0, 100000);
    final r1 = await client.uploadAppend(
      uploadId: init.uploadId,
      offset: 0,
      body: Stream.value(firstChunk),
      contentLength: firstChunk.length,
    );
    expect(r1.received, 100000);

    final status = await client.uploadStatus(init.uploadId);
    expect(status.received, 100000);

    // Simulate a dropped connection: send the rest, but first retry with a
    // wrong offset and expect the server to refuse it.
    await expectLater(
      client.uploadAppend(
        uploadId: init.uploadId,
        offset: 0,
        body: Stream.value(firstChunk),
        contentLength: firstChunk.length,
      ),
      throwsA(isA<ZeniqException>()),
    );

    final rest = payload.sublist(100000);
    final r2 = await client.uploadAppend(
      uploadId: init.uploadId,
      offset: 100000,
      body: Stream.value(rest),
      contentLength: rest.length,
    );
    expect(r2.received, payload.length);
    final entry = await client.uploadComplete(init.uploadId);
    expect(entry.path, 'uploads/big.bin');
    expect(entry.size, payload.length);
    final onDisk = File(
      '${stack.rootDir.path}${Platform.pathSeparator}uploads${Platform.pathSeparator}big.bin',
    );
    expect(onDisk.readAsBytesSync(), payload);
    await waitUntil(() => stack.files.index.meta('uploads/big.bin') != null);

    // Overwrite protection: a second upload without overwrite is refused.
    await expectLater(
      client.uploadInit(path: 'uploads/big.bin', size: 1),
      throwsA(isA<ZeniqException>().having((e) => e.statusCode, 'status', 409)),
    );
    final over = await client.uploadInit(
      path: 'uploads/big.bin',
      size: 1,
      overwrite: true,
    );
    await client.uploadAppend(
      uploadId: over.uploadId,
      offset: 0,
      body: Stream.value([7]),
      contentLength: 1,
    );
    await client.uploadComplete(over.uploadId);
    expect(onDisk.readAsBytesSync(), [7]);
    client.close();

    // A read-only device cannot upload.
    final readOnly = await stack.pair(deviceName: 'Read Only Phone');
    await expectLater(
      readOnly.client.uploadInit(path: 'nope.txt', size: 1),
      throwsA(
        isA<ZeniqException>().having(
          (e) => e.code,
          'code',
          ZeniqErrorCode.forbidden,
        ),
      ),
    );
    readOnly.client.close();
  });

  test(
    'file mutations are permission checked and reflected in the index',
    () async {
      final readOnly = await stack.pair(deviceName: 'Read Only');
      final ro = readOnly.client;
      await expectLater(
        ro.createFolder(parent: '', name: 'new'),
        throwsA(
          isA<ZeniqException>().having((e) => e.statusCode, 'status', 403),
        ),
      );
      ro.close();

      final full = await stack.pair(
        deviceName: 'Full',
        permissions: PermissionSet.everything,
      );
      final client = full.client;

      final uploadsDir = await client.createFolder(parent: '', name: 'uploads');
      expect(uploadsDir.path, 'uploads');

      final folder = await client.createFolder(parent: '', name: 'Work');
      expect(folder.path, 'Work');
      expect(
        Directory(
          '${stack.rootDir.path}${Platform.pathSeparator}Work',
        ).existsSync(),
        isTrue,
      );

      final renamed = await client.rename(path: 'Work', newName: 'Projects');
      expect(renamed.path, 'Projects');

      final moved = await client.move(
        path: 'hello.txt',
        destination: 'Projects',
      );
      expect(moved.path, 'Projects/hello.txt');
      expect(
        File(
          '${stack.rootDir.path}${Platform.pathSeparator}Projects${Platform.pathSeparator}hello.txt',
        ).existsSync(),
        isTrue,
      );

      await client.delete('Projects/hello.txt');
      expect(
        File(
          '${stack.rootDir.path}${Platform.pathSeparator}Projects${Platform.pathSeparator}hello.txt',
        ).existsSync(),
        isFalse,
      );

      // Deleting a non-empty folder needs recursive=true.
      await client.createFolder(parent: 'Projects', name: 'Sub');
      await expectLater(
        client.delete('Projects'),
        throwsA(
          isA<ZeniqException>().having((e) => e.statusCode, 'status', 409),
        ),
      );
      await client.delete('Projects', recursive: true);
      expect(
        Directory(
          '${stack.rootDir.path}${Platform.pathSeparator}Projects',
        ).existsSync(),
        isFalse,
      );

      // Invalid names are rejected.
      await expectLater(
        client.createFolder(parent: '', name: '../escape'),
        throwsA(isA<ZeniqException>()),
      );
      await expectLater(
        client.rename(path: 'hello.txt', newName: 'CON'),
        throwsA(isA<ZeniqException>()),
      );
      client.close();
    },
  );

  test(
    'revoking a device invalidates its token and closes its socket',
    () async {
      final paired = await stack.pair(deviceName: 'Revoked Phone');
      final client = paired.client;
      final deviceId = paired.grant.deviceId;
      final events = <Map<String, dynamic>>[];
      final connection = client.createEventConnection(onEvent: events.add);
      connection.start();
      await waitForEvent(events, (e) => e['type'] == 'hello');
      await waitUntil(() => stack.server.isDeviceConnected(deviceId));

      await stack.server.revokeDevice(deviceId);
      final revoked = await waitForEvent(events, (e) => e['type'] == 'revoked');
      expect(revoked['message'], isNotEmpty);

      await waitUntil(() => !stack.server.isDeviceConnected(deviceId));
      final devices = await stack.server.listDevices();
      expect(devices.single.revoked, isTrue);

      await expectLater(
        client.verify(),
        throwsA(
          isA<ZeniqException>().having(
            (e) => e.code,
            'code',
            ZeniqErrorCode.deviceRevoked,
          ),
        ),
      );
      await expectLater(client.list(), throwsA(isA<ZeniqException>()));
      await connection.close();
      client.close();
    },
  );

  test('server restart keeps paired devices working', () async {
    final paired = await stack.pair();
    final client = paired.client;
    final port = stack.port;
    await stack.server.stop();
    await expectLater(client.verify(), throwsA(isA<ZeniqException>()));

    final db = stack.db;
    final files = stack.files;
    final transfers = stack.transfers;
    final uploads = stack.uploads;
    final restarted = ApiServer(
      files: files,
      transfers: transfers,
      downloads: stack.downloads,
      uploads: uploads,
      pairing: stack.pairing,
      devices: db,
      tokens: stack.tokens,
      identity: stack.identity,
      serverId: 'test-server-id',
      serverName: () => 'Test Computer',
      uploadsEnabled: () => true,
      adminSecret: 'test-admin-secret',
    );
    await restarted.start(address: InternetAddress.loopbackIPv4, port: port);
    final info = await client.verify();
    expect(info.pairedDeviceId, paired.grant.deviceId);
    await restarted.stop();
    client.close();
    // Prevent tearDown from stopping an already stopped server.
  });
}
