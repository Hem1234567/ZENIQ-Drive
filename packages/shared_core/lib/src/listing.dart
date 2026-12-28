import 'file_entry.dart';
import 'file_types.dart';
import 'protocol.dart';

/// A page of directory listing or search results.
class ListPage {
  const ListPage({
    required this.path,
    required this.entries,
    required this.total,
    required this.offset,
    required this.limit,
    required this.revision,
    required this.folderAvailable,
  });

  final String path;
  final List<FileEntry> entries;
  final int total;
  final int offset;
  final int limit;
  final int revision;
  final bool folderAvailable;

  Map<String, dynamic> toJson() => {
    'path': path,
    'entries': entries.map((e) => e.toJson()).toList(),
    'total': total,
    'offset': offset,
    'limit': limit,
    'revision': revision,
    'folderAvailable': folderAvailable,
  };

  factory ListPage.fromJson(Map<String, dynamic> json) => ListPage(
    path: (json['path'] as String?) ?? '',
    entries: ((json['entries'] as List?) ?? [])
        .whereType<Map>()
        .map((m) => FileEntry.fromJson(Map<String, dynamic>.from(m)))
        .toList(),
    total: (json['total'] as num?)?.toInt() ?? 0,
    offset: (json['offset'] as num?)?.toInt() ?? 0,
    limit: (json['limit'] as num?)?.toInt() ?? 0,
    revision: (json['revision'] as num?)?.toInt() ?? 0,
    folderAvailable: json['folderAvailable'] as bool? ?? true,
  );
}

/// Pagination and sorting options for a directory listing.
class ListOptions {
  const ListOptions({
    this.offset = 0,
    this.limit = 200,
    this.sort = FileSortField.name,
    this.descending = false,
    this.kind,
  });

  final int offset;
  final int limit;
  final FileSortField sort;
  final bool descending;
  final FileKind? kind;

  static const int maxLimit = 500;
}
