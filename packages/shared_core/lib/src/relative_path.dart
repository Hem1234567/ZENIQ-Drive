/// Validation and normalisation of client supplied relative paths.
///
/// The rules are deliberately the same on every platform. They reject every
/// path form that Windows could interpret in an unexpected way, even when the
/// server runs for tests on another system.
library;

class PathValidationException implements Exception {
  const PathValidationException(this.reason);
  final String reason;

  @override
  String toString() => 'PathValidationException($reason)';
}

/// Internal staging folder name inside the shared folder. It is never listed
/// and clients may not address it.
const String kTempFolderName = '.zeniq-tmp';

const Set<String> _reservedNames = {
  'con',
  'prn',
  'aux',
  'nul',
  'com1',
  'com2',
  'com3',
  'com4',
  'com5',
  'com6',
  'com7',
  'com8',
  'com9',
  'lpt1',
  'lpt2',
  'lpt3',
  'lpt4',
  'lpt5',
  'lpt6',
  'lpt7',
  'lpt8',
  'lpt9',
};

const Set<String> _badChars = {'<', '>', ':', '"', '|', '?', '*'};

const Set<String> _reservedTopLevel = {kTempFolderName, '.zeniq'};

/// Validates a single file or folder name (not a path).
/// Returns the cleaned name or throws [PathValidationException].
String validateFileName(String input) {
  if (input.isEmpty) throw const PathValidationException('Name is empty.');
  if (input.length > 200) {
    throw const PathValidationException('Name is too long.');
  }
  if (input == '.' || input == '..') {
    throw const PathValidationException('Name is not allowed.');
  }
  if (input.trim() != input) {
    throw const PathValidationException(
      'Name cannot start or end with a space.',
    );
  }
  if (input.endsWith('.')) {
    throw const PathValidationException('Name cannot end with a dot.');
  }
  for (final rune in input.runes) {
    if (rune < 0x20 || rune == 0x7f) {
      throw const PathValidationException('Name has control characters.');
    }
    if (_badChars.contains(String.fromCharCode(rune))) {
      throw const PathValidationException(
        'Name has a character that is not allowed.',
      );
    }
  }
  final stem = input.split('.').first.toLowerCase();
  if (_reservedNames.contains(stem)) {
    throw const PathValidationException('Name is reserved by Windows.');
  }
  return input;
}

/// Normalises a client path (`a/b/c`, `a\b\c`, empty for the root) to a
/// POSIX relative path. Throws [PathValidationException] for anything unsafe:
/// absolute paths, drive letters, UNC paths, `..`, ADS colons, reserved names
/// and the internal staging folder.
String normalizeRelativePath(String? input, {bool allowEmpty = true}) {
  var raw = input ?? '';
  if (raw.contains('\u0000')) {
    throw const PathValidationException('Path contains a null character.');
  }
  raw = raw.replaceAll('\\', '/');
  if (raw.isEmpty) {
    if (allowEmpty) return '';
    throw const PathValidationException('Path is required.');
  }
  if (raw.startsWith('/')) {
    throw const PathValidationException('Absolute paths are not allowed.');
  }
  // Drive letter (C:) or any colon (alternate data stream).
  if (RegExp(r'^[A-Za-z]:').hasMatch(raw) || raw.contains(':')) {
    throw const PathValidationException(
      'Drive letters and colons are not allowed.',
    );
  }
  if (raw.length > 1024) {
    throw const PathValidationException('Path is too long.');
  }
  // Trailing slashes are harmless for folders.
  while (raw.endsWith('/')) {
    raw = raw.substring(0, raw.length - 1);
  }
  if (raw.isEmpty) {
    if (allowEmpty) return '';
    throw const PathValidationException('Path is required.');
  }
  final segments = raw.split('/');
  final out = <String>[];
  for (final seg in segments) {
    if (seg.isEmpty) {
      throw const PathValidationException('Path contains an empty segment.');
    }
    validateFileName(seg);
    if (out.isEmpty && _reservedTopLevel.contains(seg.toLowerCase())) {
      throw const PathValidationException('Path is reserved by ZENIQ Drive.');
    }
    out.add(seg);
  }
  return out.join('/');
}

/// Joins a validated relative directory and a validated name.
String joinRelative(String dir, String name) {
  if (dir.isEmpty) return name;
  return '$dir/$name';
}

/// Returns the final segment of a relative path.
String relativeBasename(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? path : path.substring(i + 1);
}

/// Returns the parent of a relative path, or empty when at the root.
String relativeParent(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// True when [path] equals [prefix] or is inside it. Both must be normalised.
bool isSameOrInside(String path, String prefix) {
  if (prefix.isEmpty) return true;
  return path == prefix || path.startsWith('$prefix/');
}

/// True when [a] is the same path, an ancestor of [b], or a descendant of [b].
bool pathsOverlap(String a, String b) =>
    isSameOrInside(a, b) || isSameOrInside(b, a);
