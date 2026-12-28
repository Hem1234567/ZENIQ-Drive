/// Broad file categories used for icons, filters and preview decisions.
enum FileKind {
  folder('folder'),
  image('image'),
  pdf('pdf'),
  text('text'),
  code('code'),
  video('video'),
  audio('audio'),
  word('word'),
  excel('excel'),
  powerpoint('powerpoint'),
  archive('archive'),
  apk('apk'),
  executable('executable'),
  other('other');

  const FileKind(this.wire);
  final String wire;

  static FileKind fromWire(String? wire) {
    for (final k in FileKind.values) {
      if (k.wire == wire) return k;
    }
    return FileKind.other;
  }
}

/// How the Android client should preview a file.
enum PreviewKind { none, image, pdf, text, code, audio, video }

/// Extension based classification shared by server and client.
class FileTypes {
  FileTypes._();

  static const Map<String, String> _mime = {
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx':
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'txt': 'text/plain; charset=utf-8',
    'log': 'text/plain; charset=utf-8',
    'md': 'text/markdown; charset=utf-8',
    'csv': 'text/csv; charset=utf-8',
    'tsv': 'text/tab-separated-values; charset=utf-8',
    'json': 'application/json; charset=utf-8',
    'xml': 'application/xml; charset=utf-8',
    'yaml': 'text/yaml; charset=utf-8',
    'yml': 'text/yaml; charset=utf-8',
    'ini': 'text/plain; charset=utf-8',
    'html': 'text/html; charset=utf-8',
    'htm': 'text/html; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'scss': 'text/x-scss; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'ts': 'text/plain; charset=utf-8',
    'jsx': 'text/plain; charset=utf-8',
    'tsx': 'text/plain; charset=utf-8',
    'dart': 'text/x-dart; charset=utf-8',
    'py': 'text/x-python; charset=utf-8',
    'java': 'text/x-java; charset=utf-8',
    'kt': 'text/x-kotlin; charset=utf-8',
    'kts': 'text/x-kotlin; charset=utf-8',
    'c': 'text/x-c; charset=utf-8',
    'h': 'text/x-c; charset=utf-8',
    'cpp': 'text/x-c++; charset=utf-8',
    'cc': 'text/x-c++; charset=utf-8',
    'hpp': 'text/x-c++; charset=utf-8',
    'cs': 'text/plain; charset=utf-8',
    'go': 'text/plain; charset=utf-8',
    'rs': 'text/plain; charset=utf-8',
    'rb': 'text/x-ruby; charset=utf-8',
    'php': 'text/plain; charset=utf-8',
    'swift': 'text/plain; charset=utf-8',
    'sh': 'text/x-shellscript; charset=utf-8',
    'bat': 'text/plain; charset=utf-8',
    'ps1': 'text/plain; charset=utf-8',
    'sql': 'text/x-sql; charset=utf-8',
    'gradle': 'text/plain; charset=utf-8',
    'properties': 'text/plain; charset=utf-8',
    'jpeg': 'image/jpeg',
    'jpg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'gif': 'image/gif',
    'bmp': 'image/bmp',
    'svg': 'image/svg+xml',
    'ico': 'image/x-icon',
    'tif': 'image/tiff',
    'tiff': 'image/tiff',
    'heic': 'image/heic',
    'mp4': 'video/mp4',
    'm4v': 'video/mp4',
    'mkv': 'video/x-matroska',
    'mov': 'video/quicktime',
    'webm': 'video/webm',
    'avi': 'video/x-msvideo',
    '3gp': 'video/3gpp',
    'mp3': 'audio/mpeg',
    'wav': 'audio/wav',
    'm4a': 'audio/mp4',
    'aac': 'audio/aac',
    'flac': 'audio/flac',
    'ogg': 'audio/ogg',
    'opus': 'audio/opus',
    'zip': 'application/zip',
    'rar': 'application/vnd.rar',
    '7z': 'application/x-7z-compressed',
    'tar': 'application/x-tar',
    'gz': 'application/gzip',
    'bz2': 'application/x-bzip2',
    'xz': 'application/x-xz',
    'apk': 'application/vnd.android.package-archive',
    'exe': 'application/vnd.microsoft.portable-executable',
    'msi': 'application/x-msi',
    'dll': 'application/x-msdownload',
    'iso': 'application/x-iso9660-image',
  };

  static const Set<String> _rasterImages = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
  };

  static const Set<String> _codeExt = {
    'dart',
    'py',
    'java',
    'kt',
    'kts',
    'c',
    'h',
    'cpp',
    'cc',
    'hpp',
    'cs',
    'go',
    'rs',
    'rb',
    'php',
    'swift',
    'js',
    'mjs',
    'jsx',
    'ts',
    'tsx',
    'json',
    'xml',
    'yaml',
    'yml',
    'html',
    'htm',
    'css',
    'scss',
    'sql',
    'sh',
    'bat',
    'ps1',
    'gradle',
    'properties',
  };

  static const Set<String> _textExt = {
    'txt',
    'log',
    'md',
    'csv',
    'tsv',
    'ini',
    'svg',
  };

  /// Lower-case extension without the leading dot. Files without a dot
  /// (for example `Makefile`) use the whole name when it has no spaces.
  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  static String mimeFor(String name) {
    final ext = extensionOf(name);
    return _mime[ext] ?? 'application/octet-stream';
  }

  static FileKind kindFor(String name, {bool isDirectory = false}) {
    if (isDirectory) return FileKind.folder;
    final ext = extensionOf(name);
    if (_rasterImages.contains(ext) || ext == 'svg') return FileKind.image;
    if (ext == 'pdf') return FileKind.pdf;
    if (ext == 'doc' || ext == 'docx' || ext == 'odt' || ext == 'rtf') {
      return FileKind.word;
    }
    if (ext == 'xls' || ext == 'xlsx' || ext == 'ods') return FileKind.excel;
    if (ext == 'ppt' || ext == 'pptx' || ext == 'odp') {
      return FileKind.powerpoint;
    }
    if (ext == 'mp4' ||
        ext == 'm4v' ||
        ext == 'mkv' ||
        ext == 'mov' ||
        ext == 'webm' ||
        ext == 'avi' ||
        ext == '3gp') {
      return FileKind.video;
    }
    if (ext == 'mp3' ||
        ext == 'wav' ||
        ext == 'm4a' ||
        ext == 'aac' ||
        ext == 'flac' ||
        ext == 'ogg' ||
        ext == 'opus') {
      return FileKind.audio;
    }
    if (ext == 'zip' ||
        ext == 'rar' ||
        ext == '7z' ||
        ext == 'tar' ||
        ext == 'gz' ||
        ext == 'bz2' ||
        ext == 'xz') {
      return FileKind.archive;
    }
    if (ext == 'apk') return FileKind.apk;
    if (ext == 'exe' ||
        ext == 'msi' ||
        ext == 'dll' ||
        ext == 'bat' ||
        ext == 'cmd') {
      return FileKind.executable;
    }
    if (_codeExt.contains(ext)) return FileKind.code;
    if (_textExt.contains(ext)) return FileKind.text;
    return FileKind.other;
  }

  /// MIME type used for safe inline previews, or null when preview is not
  /// supported internally. HTML, SVG and scripts are never served as active
  /// content: they are downgraded to plain text.
  static String? previewMimeFor(String name) {
    final ext = extensionOf(name);
    if (_rasterImages.contains(ext)) return _mime[ext];
    if (ext == 'pdf') return 'application/pdf';
    if (ext == 'mp4' || ext == 'm4v') return 'video/mp4';
    if (ext == 'webm') return 'video/webm';
    if (ext == 'mp3') return 'audio/mpeg';
    if (ext == 'wav') return 'audio/wav';
    if (ext == 'm4a' || ext == 'aac') return 'audio/mp4';
    if (ext == 'flac') return 'audio/flac';
    if (ext == 'ogg' || ext == 'opus') return 'audio/ogg';
    if (_textExt.contains(ext) || _codeExt.contains(ext)) {
      return 'text/plain; charset=utf-8';
    }
    return null;
  }

  static PreviewKind previewKindFor(String name) {
    final ext = extensionOf(name);
    if (_rasterImages.contains(ext)) return PreviewKind.image;
    if (ext == 'pdf') return PreviewKind.pdf;
    if (['mp4', 'm4v', 'webm'].contains(ext)) {
      return PreviewKind.video;
    }
    if (['mp3', 'wav', 'm4a', 'aac', 'flac', 'ogg', 'opus'].contains(ext)) {
      return PreviewKind.audio;
    }
    if (ext == 'json' ||
        ext == 'xml' ||
        ext == 'yaml' ||
        ext == 'yml' ||
        ext == 'csv' ||
        ext == 'html' ||
        ext == 'htm' ||
        ext == 'svg' ||
        _codeExt.contains(ext)) {
      return PreviewKind.code;
    }
    if (_textExt.contains(ext)) return PreviewKind.text;
    return PreviewKind.none;
  }

  /// Files that can be thumbnailed on the server. SVG is excluded on purpose
  /// because it can contain active content.
  static bool supportsThumbnail(String name) =>
      _rasterImages.contains(extensionOf(name));

  /// Text-ish files that should be treated as text for size limits.
  static bool isText(String name) {
    final ext = extensionOf(name);
    return _textExt.contains(ext) || _codeExt.contains(ext);
  }

  static bool isImageRaster(String name) =>
      _rasterImages.contains(extensionOf(name));
}
