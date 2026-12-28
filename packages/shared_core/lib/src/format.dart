/// Small formatting helpers shared by both apps.
String formatBytes(num bytes, {int decimals = 1}) {
  if (bytes < 0) return '0 B';
  if (bytes < 1024) return '${bytes.round()} B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  double value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100 || decimals == 0
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(decimals);
  return '$text ${units[unit]}';
}

String formatSpeed(num bytesPerSecond) {
  if (bytesPerSecond <= 0) return '0 B/s';
  return '${formatBytes(bytesPerSecond)}/s';
}

String formatDuration(int? seconds) {
  if (seconds == null) return '--';
  if (seconds < 1) return '< 1s';
  if (seconds < 60) return '${seconds}s';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  if (m < 60) return '${m}m ${s}s';
  final h = m ~/ 60;
  return '${h}h ${m % 60}m';
}

String formatRelativeTime(DateTime? time, {DateTime? now}) {
  if (time == null) return 'Never';
  final current = now ?? DateTime.now();
  final diff = current.difference(time);
  if (diff.isNegative) return 'Just now';
  if (diff.inSeconds < 45) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays < 7) return '${diff.inDays} d ago';
  return '${time.day.toString().padLeft(2, '0')}/'
      '${time.month.toString().padLeft(2, '0')}/${time.year}';
}

String formatDateTime(DateTime? time) {
  if (time == null) return '--';
  final l = time.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// Percent (0..100) as a whole number string.
String formatPercent(double fraction) =>
    '${(fraction.clamp(0.0, 1.0) * 100).round()}%';
