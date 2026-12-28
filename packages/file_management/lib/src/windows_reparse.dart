import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Detects Windows reparse points (junctions, mount points, symlinks and
/// other reparse tags) using `GetFileAttributesW`.
///
/// Dart reports symlinks and junctions as links, but not every reparse tag.
/// This check closes that gap. On other platforms it always returns false.
class WindowsReparse {
  WindowsReparse._();

  static const int _invalidFileAttributes = 0xFFFFFFFF;
  static const int _fileAttributeReparsePoint = 0x400;

  static final bool _supported = Platform.isWindows;

  static final DynamicLibrary? _kernel32 = _supported
      ? DynamicLibrary.open('kernel32.dll')
      : null;

  static final int Function(Pointer<Utf16>)? _getFileAttributesW = _kernel32
      ?.lookupFunction<
        Uint32 Function(Pointer<Utf16>),
        int Function(Pointer<Utf16>)
      >('GetFileAttributesW');

  /// True when [path] exists and has the reparse point attribute.
  /// Returns false on error or on systems other than Windows.
  static bool isReparsePoint(String path) {
    final fn = _getFileAttributesW;
    if (fn == null) return false;
    final absolute = _toAbsolute(path);
    final winPath = absolute.length >= 240 ? '\\\\?\\$absolute' : absolute;
    final ptr = winPath.toNativeUtf16();
    try {
      final attrs = fn(ptr);
      if (attrs == _invalidFileAttributes) return false;
      return (attrs & _fileAttributeReparsePoint) != 0;
    } catch (_) {
      return false;
    } finally {
      calloc.free(ptr);
    }
  }

  static String _toAbsolute(String path) {
    if (path.length >= 2 && path[1] == ':') return path;
    return File(path).absolute.path;
  }
}
