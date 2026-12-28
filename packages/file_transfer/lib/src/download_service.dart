import 'dart:async';
import 'dart:io';

import 'package:zeniq_file_management/file_management.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'byte_range.dart';
import 'transfer_manager.dart';

/// Everything the HTTP layer needs to answer a download or preview request.
class DownloadPlan {
  DownloadPlan({
    required this.statusCode,
    required this.headers,
    required this.stream,
    required this.transferId,
    this.file,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Stream<List<int>> stream;
  final String? transferId;
  final File? file;

  bool get notModified => statusCode == 304;
}

/// Serves files and previews from the shared folder with Range support and
/// transfer tracking.
class DownloadService {
  DownloadService({
    required FileManagementService files,
    required TransferManager transfers,
    this.maxTextPreviewBytes = ZeniqProtocol.maxTextPreviewBytes,
  }) : _files = files,
       _transfers = transfers;

  final FileManagementService _files;
  final TransferManager _transfers;
  final int maxTextPreviewBytes;

  /// Opens a file for download or inline preview.
  ///
  /// [preview] selects inline safe preview rules: only safe types are served,
  /// active types (HTML, SVG, scripts, executables, APK) are downgraded to
  /// plain text or rejected. Throws [ZeniqException] on failure.
  Future<DownloadPlan> open({
    required String relativePath,
    required bool preview,
    String? rangeHeader,
    String? ifNoneMatch,
    required String deviceId,
    String? deviceName,
  }) async {
    final rel = _files.validateRelative(relativePath, allowEmpty: false);
    final abs = _files.resolveForRead(rel);
    final type = FileSystemEntity.typeSync(abs, followLinks: false);
    if (type != FileSystemEntityType.file) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The requested file does not exist.',
        statusCode: 404,
      );
    }
    final file = File(abs);
    final FileStat stat;
    try {
      stat = file.statSync();
    } on FileSystemException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.internal,
        'The file cannot be read right now.',
        statusCode: 500,
        detail: e.message,
      );
    }
    if (stat.type != FileSystemEntityType.file) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'The requested file does not exist.',
        statusCode: 404,
      );
    }

    final total = stat.size;
    final etag = buildEtag(total, stat.modified);
    final name = relativeBasename(rel);
    var mime = FileTypes.mimeFor(name);
    if (preview) {
      final previewMime = FileTypes.previewMimeFor(name);
      if (previewMime == null) {
        throw ZeniqException(
          ZeniqErrorCode.unsupportedMedia,
          'This file type cannot be previewed inside the app.',
          statusCode: 415,
        );
      }
      mime = previewMime;
    }

    if (etagMatches(ifNoneMatch, etag)) {
      return DownloadPlan(
        statusCode: 304,
        headers: {'etag': etag, 'accept-ranges': 'bytes'},
        stream: const Stream.empty(),
        transferId: null,
        file: file,
      );
    }

    ParsedRange? range;
    try {
      range = parseRangeHeader(rangeHeader, total);
    } on RangeNotSatisfiable {
      throw ZeniqException(
        ZeniqErrorCode.rangeNotSatisfiable,
        'The requested range is outside the file.',
        statusCode: 416,
      );
    }

    final start = range?.start ?? 0;
    final end = range?.end ?? (total > 0 ? total - 1 : -1);
    final length = total == 0 ? 0 : end - start + 1;
    final status = range != null ? 206 : 200;

    final headers = <String, String>{
      'content-type': mime,
      'content-length': '$length',
      'accept-ranges': 'bytes',
      'etag': etag,
      'cache-control': preview ? 'private, max-age=30' : 'private, no-store',
      'x-content-type-options': 'nosniff',
      'content-disposition':
          '${preview ? 'inline' : 'attachment'}; filename*=UTF-8\'\'${Uri.encodeComponent(name)}',
      if (range != null) 'content-range': range.contentRange,
    };

    final transferId = _transfers.start(
      name: name,
      remotePath: rel,
      direction: TransferDirection.download,
      totalBytes: total,
      deviceId: deviceId,
      deviceName: deviceName,
    );

    final generation = _files.generation;
    final stream = _trackedFileStream(
      file: file,
      start: start,
      endInclusive: end,
      total: total,
      transferId: transferId,
      generation: generation,
    );
    return DownloadPlan(
      statusCode: status,
      headers: headers,
      stream: stream,
      transferId: transferId,
      file: file,
    );
  }

  /// Streams [file] with backpressure and stops if the shared folder changes.
  Stream<List<int>> _trackedFileStream({
    required File file,
    required int start,
    required int endInclusive,
    required int total,
    required String transferId,
    required int generation,
  }) {
    StreamSubscription<List<int>>? sub;
    late StreamController<List<int>> controller;
    var sent = 0;
    var finished = false;

    void cleanup({bool cancelTransfer = false}) {
      if (finished) return;
      finished = true;
      final s = sub;
      sub = null;
      if (s != null) {
        unawaited(s.cancel());
      }
      if (cancelTransfer) _transfers.cancel(transferId);
    }

    controller = StreamController<List<int>>(
      onListen: () {
        if (total == 0 || endInclusive < start) {
          _transfers.complete(transferId);
          finished = true;
          controller.close();
          return;
        }
        try {
          final s = file
              .openRead(start, endInclusive + 1)
              .listen(
                (chunk) {
                  if (finished) return;
                  if (_files.generation != generation) {
                    cleanup(cancelTransfer: true);
                    controller.addError(
                      ZeniqException(
                        ZeniqErrorCode.notSharedFolder,
                        'The shared folder changed during the transfer.',
                        statusCode: 409,
                      ),
                    );
                    controller.close();
                    return;
                  }
                  sent += chunk.length;
                  _transfers.update(transferId, transferredBytes: sent);
                  controller.add(chunk);
                },
                onError: (Object error, StackTrace stack) {
                  if (finished) return;
                  cleanup();
                  _transfers.fail(
                    transferId,
                    'The file could not be read. It may be locked or deleted.',
                  );
                  controller.addError(
                    ZeniqException(
                      ZeniqErrorCode.fileLocked,
                      'The file is locked or was removed on the computer.',
                      statusCode: 423,
                    ),
                  );
                  controller.close();
                },
                onDone: () {
                  if (finished) return;
                  finished = true;
                  sub = null;
                  _transfers.complete(transferId);
                  controller.close();
                },
                cancelOnError: false,
              );
          sub = s;
        } on FileSystemException {
          cleanup();
          _transfers.fail(
            transferId,
            'The file could not be opened. It may be locked.',
          );
          controller.addError(
            ZeniqException(
              ZeniqErrorCode.fileLocked,
              'The file is open in another program on the computer.',
              statusCode: 423,
            ),
          );
          controller.close();
        }
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () {
        cleanup(cancelTransfer: true);
      },
    );
    return controller.stream;
  }
}
