import 'package:flutter/material.dart';
import 'package:zeniq_shared_core/shared_core.dart';

/// Standard rounded surface used across both apps.
class ZeniqCard extends StatelessWidget {
  const ZeniqCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.onTap,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(20);
    final content = Padding(padding: padding, child: child);
    final decorated = DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? scheme.surfaceContainer,
        borderRadius: radius,
        border: Border.all(
          color: borderColor ?? scheme.outline.withValues(alpha: 0.8),
        ),
      ),
      child: content,
    );
    if (onTap == null) return decorated;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, borderRadius: radius, child: decorated),
    );
  }
}

/// Small status label with a dot or icon.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.dense = false,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 8 : 10,
        vertical: dense ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Icon(icon, size: dense ? 12 : 14, color: color)
          else
            Container(
              width: dense ? 7 : 8,
              height: dense ? 7 : 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: dense ? 11 : 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Friendly empty state with an optional action.
class ZeniqEmptyState extends StatelessWidget {
  const ZeniqEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? 20 : 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: compact ? 56 : 76,
                height: compact ? 56 : 76,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: compact ? 26 : 34,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              SizedBox(height: compact ? 12 : 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Friendly error state with recovery hint and retry.
class ZeniqErrorState extends StatelessWidget {
  const ZeniqErrorState({
    super.key,
    required this.title,
    required this.message,
    this.hint,
    this.onRetry,
    this.retryLabel = 'Try again',
    this.compact = false,
  });

  final String title;
  final String message;
  final String? hint;
  final VoidCallback? onRetry;
  final String retryLabel;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? 20 : 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: compact ? 56 : 76,
                height: compact ? 56 : 76,
                decoration: BoxDecoration(
                  color: scheme.error.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.wifi_tethering_error_rounded,
                  size: compact ? 26 : 34,
                  color: scheme.error,
                ),
              ),
              SizedBox(height: compact ? 12 : 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lightbulb_outline_rounded,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hint!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.4,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (onRetry != null) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(retryLabel),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Pulsing placeholder block for skeleton loading states.
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({super.key, this.width, this.height = 14, this.radius = 8});

  final double? width;
  final double height;
  final double radius;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = 0.35 + _controller.value * 0.4;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: t),
            borderRadius: BorderRadius.circular(widget.radius),
          ),
        );
      },
    );
  }
}

/// Skeleton list for file lists and device lists.
class ZeniqSkeletonList extends StatelessWidget {
  const ZeniqSkeletonList({super.key, this.rows = 6});

  final int rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < rows; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            child: Row(
              children: [
                const SkeletonBox(width: 40, height: 40, radius: 12),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 120 + (i % 3) * 40, height: 12),
                      const SizedBox(height: 8),
                      SkeletonBox(width: 70 + (i % 2) * 30, height: 10),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Icon and accent colour for a file kind.
class FileKindStyle {
  const FileKindStyle(this.icon, this.color);
  final IconData icon;
  final Color color;
}

FileKindStyle styleForKind(FileKind kind, {bool isDirectory = false}) {
  if (isDirectory) {
    return const FileKindStyle(Icons.folder_rounded, Color(0xFFF5B942));
  }
  switch (kind) {
    case FileKind.folder:
      return const FileKindStyle(Icons.folder_rounded, Color(0xFFF5B942));
    case FileKind.image:
      return const FileKindStyle(Icons.image_outlined, Color(0xFF5AC8FA));
    case FileKind.pdf:
      return const FileKindStyle(
        Icons.picture_as_pdf_outlined,
        Color(0xFFFF6B6B),
      );
    case FileKind.video:
      return const FileKindStyle(Icons.movie_outlined, Color(0xFFBF5AF2));
    case FileKind.audio:
      return const FileKindStyle(Icons.audiotrack_rounded, Color(0xFFFF9F0A));
    case FileKind.word:
      return const FileKindStyle(Icons.description_outlined, Color(0xFF4F8CFF));
    case FileKind.excel:
      return const FileKindStyle(Icons.table_chart_outlined, Color(0xFF34C759));
    case FileKind.powerpoint:
      return const FileKindStyle(Icons.slideshow_outlined, Color(0xFFFF7A45));
    case FileKind.archive:
      return const FileKindStyle(Icons.folder_zip_outlined, Color(0xFFC7A76C));
    case FileKind.apk:
    case FileKind.executable:
      return const FileKindStyle(Icons.memory_rounded, Color(0xFF9AA0AA));
    case FileKind.code:
      return const FileKindStyle(Icons.code_rounded, Color(0xFF64D2FF));
    case FileKind.text:
      return const FileKindStyle(Icons.article_outlined, Color(0xFFB8B8C0));
    case FileKind.other:
      return const FileKindStyle(
        Icons.insert_drive_file_outlined,
        Color(0xFF9AA0AA),
      );
  }
}

/// Rounded file icon with a tinted background.
class FileTypeAvatar extends StatelessWidget {
  const FileTypeAvatar({
    super.key,
    required this.kind,
    this.isDirectory = false,
    this.size = 42,
  });

  final FileKind kind;
  final bool isDirectory;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = styleForKind(kind, isDirectory: isDirectory);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Icon(style.icon, color: style.color, size: size * 0.52),
    );
  }
}

/// Section title with optional trailing action.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// Thin rounded progress bar.
class ZeniqProgressBar extends StatelessWidget {
  const ZeniqProgressBar({super.key, required this.value, this.color});

  final double value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: LinearProgressIndicator(
        value: value.clamp(0.0, 1.0),
        minHeight: 6,
        color: color ?? scheme.primary,
        backgroundColor: scheme.surfaceContainerHighest,
      ),
    );
  }
}

/// Circular avatar with initials for a device or computer.
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar({
    super.key,
    required this.name,
    this.size = 42,
    this.icon,
  });

  final String name;
  final double size;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final trimmed = name.trim();
    final initials = trimmed.isEmpty
        ? '?'
        : trimmed
              .split(RegExp(r'\s+'))
              .take(2)
              .map((w) => w.isEmpty ? '' : w[0].toUpperCase())
              .join();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(color: scheme.outline),
      ),
      child: icon != null
          ? Icon(icon, size: size * 0.5, color: scheme.onSurface)
          : Text(
              initials,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: size * 0.36,
                color: scheme.onSurface,
              ),
            ),
    );
  }
}
