import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../widgets/common.dart';

/// Built-in preview. Untrusted file content is only ever rendered as data:
/// images as bitmaps, HTML/SVG/scripts as plain text, and media through local
/// copies.
class PreviewScreen extends ConsumerStatefulWidget {
  const PreviewScreen({
    super.key,
    required this.entry,
    this.client,
    this.localPath,
    this.computer,
  });

  final FileEntry entry;
  final ZeniqClient? client;
  final String? localPath;
  final TrustedComputer? computer;

  @override
  ConsumerState<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends ConsumerState<PreviewScreen> {
  static const int _maxTextBytes = 768 * 1024;

  late PreviewKind _kind;
  bool _loading = true;
  bool _immersive = false;
  String? _error;
  String? _hint;
  Uint8List? _bytes;
  String? _localFile;
  double _progress = 0;
  bool _truncated = false;

  @override
  void initState() {
    super.initState();
    _kind = FileTypes.previewKindFor(widget.entry.name);
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  @override
  void dispose() {
    if (_immersive) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  Future<void> _prepare() async {
    final entry = widget.entry;
    if (entry.isDirectory || _kind == PreviewKind.none) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _hint = null;
        _bytes = null;
        _localFile = null;
        _truncated = false;
        _progress = 0;
      });
    }
    try {
      final local = widget.localPath;
      if (local != null && File(local).existsSync()) {
        if (_kind == PreviewKind.image) {
          final data = await File(local).readAsBytes();
          if (!mounted) return;
          setState(() => _bytes = data);
        } else if (_kind == PreviewKind.text || _kind == PreviewKind.code) {
          final raf = await File(local).open();
          try {
            final length = await raf.length();
            final read = await raf.read(
              length > _maxTextBytes ? _maxTextBytes : length,
            );
            if (!mounted) return;
            setState(() {
              _bytes = read;
              _truncated = length > _maxTextBytes;
            });
          } finally {
            await raf.close();
          }
        } else {
          if (!mounted) return;
          setState(() => _localFile = local);
        }
        return;
      }

      final client = widget.client;
      if (client == null) {
        throw ZeniqException(
          ZeniqErrorCode.serverUnavailable,
          'Connect to the computer or download this file to view it.',
          statusCode: 0,
        );
      }

      if (_kind == PreviewKind.image ||
          _kind == PreviewKind.text ||
          _kind == PreviewKind.code) {
        final maxBytes = _kind == PreviewKind.image
            ? 30 * 1024 * 1024
            : _maxTextBytes;
        Uint8List data;
        try {
          data = await client.fetchBytes(
            entry.path,
            preview: true,
            maxBytes: maxBytes,
          );
        } on ZeniqException catch (e) {
          if (e.code == ZeniqErrorCode.payloadTooLarge &&
              _kind != PreviewKind.image) {
            // Large text file: read the first part with a range request.
            final stream = await client.openPreview(
              entry.path,
              range: 'bytes=0-${_maxTextBytes - 1}',
            );
            final builder = BytesBuilder(copy: false);
            await for (final chunk in stream.stream) {
              builder.add(chunk);
              if (builder.length >= _maxTextBytes) {
                await stream.abort();
                break;
              }
            }
            data = builder.takeBytes();
            _truncated = true;
          } else {
            rethrow;
          }
        }
        if (!mounted) return;
        setState(() {
          _bytes = data;
          if (_kind != PreviewKind.image && data.length >= _maxTextBytes) {
            _truncated = true;
          }
        });
        return;
      }

      // PDF, video and audio: stream into a temporary file, then play locally.
      final file = await _downloadToTemp(entry, client, preview: true);
      if (!mounted) return;
      setState(() {
        _localFile = file.path;
        _progress = 1;
      });
    } on ZeniqException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _hint = recoveryHintFor(e.code);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'This file could not be opened.';
        _hint = 'Try downloading it and opening it with another app.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<File> _downloadToTemp(
    FileEntry entry,
    ZeniqClient client, {
    required bool preview,
  }) async {
    final tempDir = Directory(
      p.join((await getTemporaryDirectory()).path, 'zeniq_preview'),
    );
    if (!tempDir.existsSync()) tempDir.createSync(recursive: true);
    final safeName = entry.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final tag = entry.path.hashCode.toUnsigned(32).toRadixString(16);
    final file = File(p.join(tempDir.path, '$tag-$safeName'));
    final stream = preview
        ? await client.openPreview(entry.path)
        : await client.openDownload(entry.path);
    final total = stream.contentLength;
    if (file.existsSync() && total > 0 && file.lengthSync() == total) {
      await stream.abort();
      return file;
    }
    final sink = file.openWrite();
    var received = 0;
    var lastTick = 0;
    try {
      await for (final chunk in stream.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastTick > 120) {
            lastTick = now;
            if (mounted) setState(() => _progress = received / total);
          }
        }
      }
      await sink.flush();
      await sink.close();
    } catch (e) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      rethrow;
    }
    return file;
  }

  Future<String?> _ensureLocalFile() async {
    final existing = _localFile;
    if (existing != null && File(existing).existsSync()) return existing;
    final local = widget.localPath;
    if (local != null && File(local).existsSync()) return local;
    final tempFiles = Directory(
      p.join((await getTemporaryDirectory()).path, 'preview_export'),
    );
    if (tempFiles.existsSync()) {
      for (final f in tempFiles.listSync()) {
        if (f is File && f.path.endsWith('-${widget.entry.name}')) {
          return f.path;
        }
      }
    }
    final entry = widget.entry;
    if (_bytes != null &&
        _kind != PreviewKind.pdf &&
        _kind != PreviewKind.video &&
        _kind != PreviewKind.audio &&
        _kind != PreviewKind.none) {
      if (!tempFiles.existsSync()) tempFiles.createSync(recursive: true);
      final file = File(
        p.join(
          tempFiles.path,
          '${entry.path.hashCode.toUnsigned(32).toRadixString(16)}-${entry.name}',
        ),
      );
      await file.writeAsBytes(_bytes!, flush: true);
      return file.path;
    }
    final client = widget.client;
    if (client == null) return null;
    if (!tempFiles.existsSync()) tempFiles.createSync(recursive: true);
    final file = File(
      p.join(
        tempFiles.path,
        '${entry.path.hashCode.toUnsigned(32).toRadixString(16)}-${entry.name}',
      ),
    );
    final stream = await client.openDownload(entry.path);
    final sink = file.openWrite();
    var received = 0;
    final total = stream.contentLength;
    try {
      await for (final chunk in stream.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0 && mounted) {
          setState(() => _progress = received / total);
        }
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    }
    return file.path;
  }

  Future<void> _openWithOtherApp() async {
    try {
      if (mounted) setState(() => _error = null);
      final path = await _ensureLocalFile();
      if (path == null) {
        if (mounted) {
          setState(() {
            _error = 'Connect to the computer to download this file first.';
            _hint = recoveryHintFor(ZeniqErrorCode.network);
          });
        }
        return;
      }
      final result = await OpenFilex.open(path);
      if (result.type != ResultType.done && mounted) {
        showSnack(
          context,
          'No app on this phone can open this file type. You can share it to another device.',
          error: true,
        );
      }
    } on ZeniqException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _hint = recoveryHintFor(e.code);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not open this file with another app.';
          _hint = 'Check that the file is downloaded and try again.';
        });
      }
    }
  }

  Future<void> _share() async {
    try {
      final path = await _ensureLocalFile();
      if (path == null) {
        if (mounted) {
          showSnack(
            context,
            'Connect to the computer or download the file to share it.',
            error: true,
          );
        }
        return;
      }
      await SharePlus.instance.share(
        ShareParams(files: [XFile(path)], text: widget.entry.name),
      );
    } catch (_) {
      if (mounted) {
        showSnack(context, 'Sharing is not available right now.', error: true);
      }
    }
  }

  Future<void> _startDownload() async {
    final client = widget.client;
    final computer = widget.computer;
    final services = ref.read(appServicesProvider);
    if (client == null || computer == null) {
      showSnack(
        context,
        'Connect to the computer to download this file.',
        error: true,
      );
      return;
    }
    try {
      await services.downloads.start(computer, widget.entry, client: client);
      if (mounted) {
        showSnack(
          context,
          'Download started: ${widget.entry.name}. It is saved in Downloads/ZENIQ Drive.',
        );
      }
    } on ZeniqException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  void _toggleImmersive() {
    setState(() => _immersive = !_immersive);
    SystemChrome.setEnabledSystemUIMode(
      _immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final canFullscreen =
        _kind == PreviewKind.image ||
        _kind == PreviewKind.pdf ||
        _kind == PreviewKind.video;
    return Scaffold(
      backgroundColor: _kind == PreviewKind.image || _kind == PreviewKind.video
          ? Colors.black
          : null,
      appBar: _immersive
          ? null
          : AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    _subtitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              actions: [
                if (canFullscreen)
                  IconButton(
                    tooltip: _immersive ? 'Exit full screen' : 'Full screen',
                    onPressed: _toggleImmersive,
                    icon: Icon(
                      _immersive
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                    ),
                  ),
                IconButton(
                  tooltip: 'Share',
                  onPressed: _share,
                  icon: const Icon(Icons.ios_share_rounded),
                ),
                IconButton(
                  tooltip: 'Download to phone',
                  onPressed: _startDownload,
                  icon: const Icon(Icons.download_rounded),
                ),
              ],
            ),
      body: SafeArea(
        top: !_immersive,
        bottom: !_immersive,
        child: _buildBody(context, scheme),
      ),
    );
  }

  String _subtitle() {
    final entry = widget.entry;
    final offline = widget.localPath != null || _localFile != null;
    return '${formatBytes(entry.size)} · ${shortDate(entry.modified)}${offline ? ' · offline' : ''}';
  }

  Widget _buildBody(BuildContext context, ColorScheme scheme) {
    if (_loading) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ZeniqLogo(size: 52),
              const SizedBox(height: 20),
              Text(
                _kind == PreviewKind.pdf ||
                        _kind == PreviewKind.video ||
                        _kind == PreviewKind.audio
                    ? 'Preparing preview... ${(_progress * 100).round()}%'
                    : 'Loading preview...',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: 220,
                child: _progress > 0
                    ? ZeniqProgressBar(value: _progress)
                    : const LinearProgressIndicator(minHeight: 4),
              ),
              const SizedBox(height: 10),
              Text(
                'The file is fetched only for this preview.',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return ZeniqErrorState(
        title: 'Preview not available',
        message: _error!,
        hint: _hint,
        onRetry: _prepare,
        retryLabel: 'Try again',
      );
    }

    switch (_kind) {
      case PreviewKind.none:
        return _UnsupportedView(
          entry: widget.entry,
          hint: _unsupportedHint(),
          onOpenWith: _openWithOtherApp,
          onDownload: _startDownload,
        );
      case PreviewKind.image:
        final bytes = _bytes;
        if (bytes == null) {
          return const ZeniqEmptyState(
            icon: Icons.broken_image_outlined,
            title: 'Image could not be shown',
            message: 'The image file is empty or damaged.',
          );
        }
        return Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 6,
                child: Center(
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const Center(
                      child: Text(
                        'This image cannot be decoded.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_immersive)
              Positioned(
                top: 12,
                right: 12,
                child: SafeArea(
                  child: _RoundIconButton(
                    icon: Icons.fullscreen_exit_rounded,
                    onTap: _toggleImmersive,
                  ),
                ),
              ),
          ],
        );
      case PreviewKind.text:
      case PreviewKind.code:
        final bytes = _bytes;
        if (bytes == null) {
          return const ZeniqEmptyState(
            icon: Icons.article_outlined,
            title: 'Text could not be shown',
            message: 'The file is empty.',
          );
        }
        final text = _decodeText(bytes);
        return Column(
          children: [
            if (_truncated)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: NoticeBanner(
                  icon: Icons.info_outline_rounded,
                  message:
                      'Showing the first part of this large file. Download it to see everything.',
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText.rich(
                  TextSpan(
                    children: _highlight(text, widget.entry.extension, scheme),
                  ),
                  style: TextStyle(
                    fontFamily:
                        widget.entry.extension == 'json' ||
                            widget.entry.kind == FileKind.code
                        ? 'monospace'
                        : null,
                    fontFamilyFallback: const ['monospace'],
                    fontSize: widget.entry.kind == FileKind.code ? 12.5 : 14.5,
                    height: 1.55,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
          ],
        );
      case PreviewKind.pdf:
        final path = _localFile;
        if (path == null) {
          return const ZeniqEmptyState(
            icon: Icons.picture_as_pdf_outlined,
            title: 'PDF could not be opened',
            message:
                'Try downloading the file and opening it with another app.',
          );
        }
        return PdfViewer.file(
          path,
          params: const PdfViewerParams(backgroundColor: Color(0xFF101013)),
        );
      case PreviewKind.video:
        final path = _localFile;
        if (path == null) {
          return const ZeniqEmptyState(
            icon: Icons.movie_outlined,
            title: 'Video could not be opened',
            message:
                'Try downloading the file and opening it with another app.',
          );
        }
        return _VideoPreview(path: path);
      case PreviewKind.audio:
        final path = _localFile;
        if (path == null) {
          return const ZeniqEmptyState(
            icon: Icons.audiotrack_rounded,
            title: 'Audio could not be opened',
            message:
                'Try downloading the file and opening it with another app.',
          );
        }
        return _AudioPreview(path: path, title: widget.entry.name);
    }
  }

  String _unsupportedHint() {
    final ext = widget.entry.extension.toLowerCase();
    if (['apk', 'exe', 'msi', 'bat', 'cmd', 'dll'].contains(ext)) {
      return 'For safety, apps and executable files are never run automatically. You can save the file or share it.';
    }
    if (['doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'].contains(ext)) {
      return 'Open it with a document app on your phone. You can also download it to keep it offline.';
    }
    if (['zip', 'rar', '7z', 'tar', 'gz'].contains(ext)) {
      return 'Open it with a file manager or archive app on your phone.';
    }
    if (['mkv', 'mov', 'avi', '3gp'].contains(ext)) {
      return 'This video format is not supported by the built-in player. Open it with another video app.';
    }
    return 'This file type cannot be previewed inside the app. Download it or open it with a compatible app.';
  }

  String _decodeText(Uint8List bytes) {
    var text = const Utf8Decoder(allowMalformed: true).convert(bytes);
    if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
      text = text.substring(1);
    }
    return text;
  }

  /// Small safe syntax colouring for code and JSON. It only produces styled
  /// spans; nothing is executed.
  List<InlineSpan> _highlight(String source, String ext, ColorScheme scheme) {
    final isStructured = {
      'json',
      'xml',
      'yaml',
      'yml',
      'html',
      'htm',
      'svg',
      'dart',
      'py',
      'java',
      'kt',
      'js',
      'ts',
      'css',
      'sql',
      'sh',
      'c',
      'cpp',
      'cs',
      'go',
      'rs',
    }.contains(ext.toLowerCase());
    if (!isStructured) {
      return [TextSpan(text: source)];
    }
    final keywordColor = scheme.brightness == Brightness.dark
        ? const Color(0xFFC792EA)
        : const Color(0xFF8839EF);
    final stringColor = scheme.brightness == Brightness.dark
        ? const Color(0xFFA6E3A1)
        : const Color(0xFF2E7D32);
    final numberColor = scheme.brightness == Brightness.dark
        ? const Color(0xFFF9A825)
        : const Color(0xFFB26A00);
    final keyColor = scheme.brightness == Brightness.dark
        ? const Color(0xFF89B4FA)
        : const Color(0xFF1565C0);
    final commentColor = scheme.brightness == Brightness.dark
        ? const Color(0xFF7F849C)
        : const Color(0xFF75757D);

    const keywords = {
      'true',
      'false',
      'null',
      'if',
      'else',
      'for',
      'while',
      'return',
      'class',
      'final',
      'const',
      'var',
      'void',
      'import',
      'function',
      'def',
      'let',
      'new',
      'async',
      'await',
      'try',
      'catch',
      'switch',
      'case',
      'break',
      'continue',
      'public',
      'private',
      'static',
      'extends',
      'implements',
      'package',
      'fn',
      'func',
      'struct',
      'enum',
      'interface',
      'type',
    };
    final token = RegExp(
      r'("(?:\\.|[^"\\])*"|\x27(?:\\.|[^\x27\\])*\x27|//.*$|#.*$|/\*.*?\*/|/\*.*|\b\d+(?:\.\d+)?\b|\b[A-Za-z_][A-Za-z0-9_]*\b)',
      multiLine: true,
      dotAll: true,
    );
    final spans = <InlineSpan>[];
    var index = 0;
    for (final match in token.allMatches(source)) {
      if (match.start > index) {
        spans.add(TextSpan(text: source.substring(index, match.start)));
      }
      final value = match.group(1)!;
      Color? color;
      if (value.startsWith('//') ||
          value.startsWith('#') ||
          value.startsWith('/*')) {
        color = commentColor;
      } else if (value.startsWith('"') || value.startsWith("'")) {
        color = stringColor;
      } else if (RegExp(r'^\d').hasMatch(value)) {
        color = numberColor;
      } else if (keywords.contains(value)) {
        color = keywordColor;
      } else if (match.end < source.length &&
          source.substring(match.end).trimLeft().startsWith(':')) {
        color = keyColor;
      }
      spans.add(
        TextSpan(
          text: value,
          style: color == null ? null : TextStyle(color: color),
        ),
      );
      index = match.end;
    }
    if (index < source.length) {
      spans.add(TextSpan(text: source.substring(index)));
    }
    return spans;
  }
}

class _UnsupportedView extends StatelessWidget {
  const _UnsupportedView({
    required this.entry,
    required this.hint,
    required this.onOpenWith,
    required this.onDownload,
  });

  final FileEntry entry;
  final String hint;
  final VoidCallback onOpenWith;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FileTypeAvatar(kind: entry.kind, size: 84),
              const SizedBox(height: 18),
              Text(
                entry.name,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                '${formatBytes(entry.size)} · ${shortDate(entry.modified)}',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onOpenWith,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Open with another app'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: onDownload,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Download to phone'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}

class _VideoPreview extends StatefulWidget {
  const _VideoPreview({required this.path});
  final String path;

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<_VideoPreview> {
  late final VideoPlayerController _controller;
  bool _ready = false;
  bool _error = false;
  bool _muted = false;
  bool _controls = true;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.path));
    _controller.addListener(_onUpdate);
    _controller
        .initialize()
        .then((_) {
          if (!mounted) return;
          setState(() => _ready = true);
          _controller.setLooping(false);
        })
        .catchError((Object _) {
          if (mounted) setState(() => _error = true);
        });
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onUpdate);
    _controller.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    if (_error) {
      return const ZeniqEmptyState(
        icon: Icons.videocam_off_outlined,
        title: 'Video cannot be played',
        message:
            'This video codec is not supported by the built-in player. Use "Open with another app".',
      );
    }
    if (!_ready) {
      return const Center(child: CircularProgressIndicator());
    }
    final duration = _controller.value.duration;
    final position = _controller.value.position;
    return GestureDetector(
      onTap: () => setState(() => _controls = !_controls),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: _controller.value.aspectRatio == 0
                    ? 16 / 9
                    : _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
            ),
            if (_controls)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 24, 12, 12),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.75),
                      ],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: () {
                              if (_controller.value.isPlaying) {
                                _controller.pause();
                              } else {
                                _controller.play();
                              }
                            },
                            icon: Icon(
                              _controller.value.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 30,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: position.inMilliseconds
                                  .clamp(0, duration.inMilliseconds)
                                  .toDouble(),
                              max: duration.inMilliseconds <= 0
                                  ? 1
                                  : duration.inMilliseconds.toDouble(),
                              onChanged: (value) {
                                _controller.seekTo(
                                  Duration(milliseconds: value.round()),
                                );
                              },
                            ),
                          ),
                          Text(
                            '${_fmt(position)} / ${_fmt(duration)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              _controller.setVolume(_muted ? 1 : 0);
                              setState(() => _muted = !_muted);
                            },
                            icon: Icon(
                              _muted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (_controls && !_controller.value.isPlaying)
              IgnorePointer(
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 44,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AudioPreview extends StatefulWidget {
  const _AudioPreview({required this.path, required this.title});
  final String path;
  final String title;

  @override
  State<_AudioPreview> createState() => _AudioPreviewState();
}

class _AudioPreviewState extends State<_AudioPreview> {
  late final ja.AudioPlayer _player;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _player = ja.AudioPlayer();
    _player.setFilePath(widget.path).catchError((Object _) {
      if (mounted) setState(() => _error = true);
      return null;
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    if (_error) {
      return const ZeniqEmptyState(
        icon: Icons.music_off_outlined,
        title: 'Audio cannot be played',
        message:
            'This audio format is not supported by the built-in player. Use "Open with another app".',
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      scheme.surfaceContainerHighest,
                      scheme.surfaceContainer,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(36),
                  border: Border.all(color: scheme.outline),
                ),
                child: Icon(
                  Icons.audiotrack_rounded,
                  size: 62,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                widget.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 24),
              StreamBuilder<Duration>(
                stream: _player.positionStream,
                builder: (context, posSnap) {
                  final position = posSnap.data ?? Duration.zero;
                  return StreamBuilder<Duration?>(
                    stream: _player.durationStream,
                    builder: (context, durSnap) {
                      final duration = durSnap.data ?? Duration.zero;
                      final maxMs = duration.inMilliseconds <= 0
                          ? 1.0
                          : duration.inMilliseconds.toDouble();
                      final posMs = position.inMilliseconds
                          .clamp(
                            0,
                            duration.inMilliseconds <= 0
                                ? 0
                                : duration.inMilliseconds,
                          )
                          .toDouble();
                      return Column(
                        children: [
                          Slider(
                            value: posMs,
                            max: maxMs,
                            onChanged: (value) {
                              _player.seek(
                                Duration(milliseconds: value.round()),
                              );
                            },
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  _fmt(position),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                Text(
                                  _fmt(duration),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 12),
              StreamBuilder<ja.PlayerState>(
                stream: _player.playerStateStream,
                builder: (context, snapshot) {
                  final playing = snapshot.data?.playing ?? false;
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Back 10 seconds',
                        iconSize: 30,
                        onPressed: () async {
                          final pos =
                              _player.position - const Duration(seconds: 10);
                          await _player.seek(
                            pos < Duration.zero ? Duration.zero : pos,
                          );
                        },
                        icon: const Icon(Icons.replay_10_rounded),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: () {
                          if (playing) {
                            _player.pause();
                          } else {
                            _player.play();
                          }
                        },
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(18),
                        ),
                        child: Icon(
                          playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 32,
                        ),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        tooltip: 'Forward 10 seconds',
                        iconSize: 30,
                        onPressed: () async {
                          await _player.seek(
                            _player.position + const Duration(seconds: 10),
                          );
                        },
                        icon: const Icon(Icons.forward_10_rounded),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
