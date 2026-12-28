/// A parsed single HTTP byte range with inclusive start and end.
class ParsedRange {
  const ParsedRange({
    required this.start,
    required this.end,
    required this.total,
  });

  final int start;
  final int end;
  final int total;

  int get length => end - start + 1;

  /// `Content-Range` value for a 206 response.
  String get contentRange => 'bytes $start-$end/$total';
}

/// Thrown when a syntactically valid range cannot be satisfied.
class RangeNotSatisfiable implements Exception {
  const RangeNotSatisfiable(this.total);
  final int total;
}

/// Parses an HTTP `Range` header for a file of [total] bytes.
///
/// Returns null when the header is missing or malformed (the caller should
/// send the full file with 200). Throws [RangeNotSatisfiable] when the range
/// is valid but outside the file (the caller should send 416).
ParsedRange? parseRangeHeader(String? header, int total) {
  if (header == null) return null;
  final value = header.trim();
  if (value.isEmpty) return null;
  if (!value.toLowerCase().startsWith('bytes=')) return null;
  final spec = value.substring(6).split(',').first.trim();
  if (spec.isEmpty) return null;
  final dash = spec.indexOf('-');
  if (dash < 0) return null;
  final startText = spec.substring(0, dash).trim();
  final endText = spec.substring(dash + 1).trim();
  if (startText.isEmpty && endText.isEmpty) return null;

  if (startText.isEmpty) {
    // Suffix range: last N bytes.
    final suffix = int.tryParse(endText);
    if (suffix == null || suffix <= 0) return null;
    if (total <= 0) throw RangeNotSatisfiable(total);
    final start = suffix >= total ? 0 : total - suffix;
    return ParsedRange(start: start, end: total - 1, total: total);
  }

  final start = int.tryParse(startText);
  if (start == null || start < 0) return null;
  int? end;
  if (endText.isNotEmpty) {
    end = int.tryParse(endText);
    if (end == null || end < start) return null;
  }
  if (total <= 0 || start >= total) throw RangeNotSatisfiable(total);
  final resolvedEnd = end == null || end >= total ? total - 1 : end;
  return ParsedRange(start: start, end: resolvedEnd, total: total);
}

/// Builds a weak ETag from size and modification time.
String buildEtag(int size, DateTime modified) =>
    '"${size.toRadixString(16)}-${modified.toUtc().millisecondsSinceEpoch.toRadixString(16)}"';

/// True when an `If-None-Match` header matches [etag].
bool etagMatches(String? ifNoneMatch, String etag) {
  if (ifNoneMatch == null || ifNoneMatch.trim().isEmpty) return false;
  if (ifNoneMatch.trim() == '*') return true;
  return ifNoneMatch
      .split(',')
      .map((e) => e.trim().replaceFirst('W/', ''))
      .contains(etag);
}
