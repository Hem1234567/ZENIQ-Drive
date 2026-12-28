import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:zeniq_shared_core/shared_core.dart';

import 'windows_reparse.dart';

/// Resolves client supplied relative paths safely inside the shared folder.
///
/// Every access goes through this class: directory listing, preview,
/// download, upload, rename, move and delete. It rejects traversal, absolute
/// paths, alternate data streams, reserved names, symlinks, Windows junctions
/// and other reparse points.
class PathGuard {
  PathGuard(String rootPath) : _root = _canonicalRoot(rootPath);

  String _root;

  String get root => _root;

  static bool get _caseInsensitive => Platform.isWindows;

  static String _canonicalRoot(String path) {
    final abs = p.normalize(p.absolute(path));
    try {
      final dir = Directory(abs);
      if (dir.existsSync()) {
        return _stripLongPrefix(p.normalize(dir.resolveSymbolicLinksSync()));
      }
    } catch (_) {
      // Keep the normalized path if the folder cannot be resolved.
    }
    return abs;
  }

  static String _stripLongPrefix(String path) {
    if (path.startsWith(r'\\?\')) return path.substring(4);
    return path;
  }

  /// Updates the root after the folder was switched.
  void updateRoot(String rootPath) {
    _root = _canonicalRoot(rootPath);
  }

  bool _equals(String a, String b) =>
      _caseInsensitive ? a.toLowerCase() == b.toLowerCase() : a == b;

  bool _inside(String child, String parent) {
    final c = _caseInsensitive ? child.toLowerCase() : child;
    final par = _caseInsensitive ? parent.toLowerCase() : parent;
    if (c == par) return true;
    final prefix = par.endsWith(p.separator) ? par : '$par${p.separator}';
    return c.startsWith(prefix);
  }

  /// Converts an absolute path to a POSIX relative path. Returns null when
  /// the path is outside the shared folder.
  String? toRelative(String absolutePath) {
    final abs = p.normalize(p.absolute(_stripLongPrefix(absolutePath)));
    if (!_inside(abs, _root)) return null;
    if (_equals(abs, _root)) return '';
    final rel = p.relative(abs, from: _root);
    return rel.split(p.separator).join('/');
  }

  /// Resolves a relative path to an absolute path inside the root.
  ///
  /// [mustExist] makes a missing final component an error. [checkFinalLink]
  /// controls whether the final component itself is checked for links; set
  /// it to false only for operations that create or delete the link target
  /// path itself (the parent chain is always checked).
  String resolve(
    String? relative, {
    bool allowEmpty = true,
    bool mustExist = false,
    bool checkFinalLink = true,
  }) {
    final String normalized;
    try {
      normalized = normalizeRelativePath(relative, allowEmpty: allowEmpty);
    } on PathValidationException catch (e) {
      throw ZeniqException(
        ZeniqErrorCode.pathRejected,
        'The requested path is not allowed: ${e.reason}',
        statusCode: 400,
      );
    }
    final segments = normalized.isEmpty ? <String>[] : normalized.split('/');
    var current = _root;
    var missing = false;
    for (var i = 0; i < segments.length; i++) {
      current = p.join(current, segments[i]);
      if (!_inside(current, _root)) {
        throw ZeniqException(
          ZeniqErrorCode.pathRejected,
          'The requested path leaves the shared folder.',
          statusCode: 400,
        );
      }
      if (missing) {
        // Nothing exists below the first missing component, so no link can
        // hide there. Keep joining so the full target path is returned.
        continue;
      }
      final isFinal = i == segments.length - 1;
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type == FileSystemEntityType.link) {
        throw ZeniqException(
          ZeniqErrorCode.pathRejected,
          'Links are not allowed inside the shared folder.',
          statusCode: 403,
        );
      }
      if (type == FileSystemEntityType.notFound) {
        if (mustExist) {
          throw ZeniqException(
            ZeniqErrorCode.notFound,
            'The file or folder does not exist.',
            statusCode: 404,
          );
        }
        missing = true;
        continue;
      }
      if (isFinal && !checkFinalLink) continue;
      // Reparse points include junctions and mount points. The root itself
      // was canonicalised, so only children are checked here.
      if (WindowsReparse.isReparsePoint(current)) {
        throw ZeniqException(
          ZeniqErrorCode.pathRejected,
          'Junctions and reparse points are not allowed inside the shared folder.',
          statusCode: 403,
        );
      }
    }
    return current;
  }

  /// Throws [ZeniqException] when [absolutePath] exists as a link.
  void ensureNotLink(String absolutePath) {
    final type = FileSystemEntity.typeSync(absolutePath, followLinks: false);
    if (type == FileSystemEntityType.link ||
        WindowsReparse.isReparsePoint(absolutePath)) {
      throw ZeniqException(
        ZeniqErrorCode.pathRejected,
        'Links are not allowed inside the shared folder.',
        statusCode: 403,
      );
    }
  }

  /// Lists the root folder name for display.
  String get rootName => p.basename(_root);
}
