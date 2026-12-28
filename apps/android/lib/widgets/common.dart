import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

/// Shows a short message at the bottom of the screen.
void showSnack(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      backgroundColor: error ? const Color(0xFF7A1F1A) : null,
      content: Row(
        children: [
          Icon(
            error
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
            size: 18,
            color: Colors.white,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    ),
  );
}

String basenameOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? path : path.substring(i + 1);
}

String parentOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// Formats a file modification time for list subtitles.
String shortDate(DateTime time) {
  final l = time.toLocal();
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final sameYear = l.year == now.year;
  final date = sameYear
      ? '${two(l.day)}/${two(l.month)}'
      : '${two(l.day)}/${two(l.month)}/${l.year}';
  return '$date ${two(l.hour)}:${two(l.minute)}';
}

/// A thin offline/connection banner shown above content.
class NoticeBanner extends StatelessWidget {
  const NoticeBanner({
    super.key,
    required this.icon,
    required this.message,
    this.color,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String message;
  final Color? color;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: c),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurface,
                height: 1.35,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

/// Remote image thumbnail with a small in-memory cache.
class ThumbnailCache {
  static final Map<String, Uint8List> _cache = {};
  static const int _maxEntries = 120;

  static Future<Uint8List?> load(
    ZeniqClient client,
    String path,
    String fingerprint,
  ) async {
    final key = '$fingerprint:$path';
    final hit = _cache[key];
    if (hit != null) return hit;
    try {
      final bytes = await client.thumbnail(path);
      if (_cache.length >= _maxEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static void clear() => _cache.clear();
}

class RemoteThumbnail extends StatefulWidget {
  const RemoteThumbnail({
    super.key,
    required this.client,
    required this.entry,
    required this.size,
  });

  final ZeniqClient client;
  final FileEntry entry;
  final double size;

  @override
  State<RemoteThumbnail> createState() => _RemoteThumbnailState();
}

class _RemoteThumbnailState extends State<RemoteThumbnail> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _future = ThumbnailCache.load(
      widget.client,
      widget.entry.path,
      widget.entry.path.hashCode.toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.size * 0.28),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: FutureBuilder<Uint8List?>(
          future: _future,
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (bytes != null) {
              return Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) =>
                    FileTypeAvatar(kind: widget.entry.kind, size: widget.size),
              );
            }
            return FileTypeAvatar(kind: widget.entry.kind, size: widget.size);
          },
        ),
      ),
    );
  }
}

/// Formats bytes/sec with the shared formatter (small wrapper for imports).
String speedLabel(double bytesPerSecond) {
  if (bytesPerSecond <= 0) return '0 B/s';
  return '${formatBytes(bytesPerSecond.round())}/s';
}
