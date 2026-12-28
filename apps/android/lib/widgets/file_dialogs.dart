import 'package:flutter/material.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import 'common.dart';

/// Friendly label for a file kind.
String fileKindLabel(FileKind kind) {
  switch (kind) {
    case FileKind.folder:
      return 'Folder';
    case FileKind.image:
      return 'Image';
    case FileKind.pdf:
      return 'PDF document';
    case FileKind.text:
      return 'Text file';
    case FileKind.code:
      return 'Source code';
    case FileKind.video:
      return 'Video';
    case FileKind.audio:
      return 'Audio';
    case FileKind.word:
      return 'Word document';
    case FileKind.excel:
      return 'Excel spreadsheet';
    case FileKind.powerpoint:
      return 'PowerPoint presentation';
    case FileKind.archive:
      return 'Archive';
    case FileKind.apk:
      return 'Android app package';
    case FileKind.executable:
      return 'Executable file';
    case FileKind.other:
      return 'File';
  }
}

String sortFieldLabel(FileSortField field) {
  switch (field) {
    case FileSortField.name:
      return 'Name';
    case FileSortField.modified:
      return 'Date';
    case FileSortField.size:
      return 'Size';
    case FileSortField.kind:
      return 'Type';
  }
}

String sortOrderLabel(FileSortField field, bool descending) {
  switch (field) {
    case FileSortField.name:
    case FileSortField.kind:
      return descending ? 'Z to A' : 'A to Z';
    case FileSortField.modified:
      return descending ? 'Newest first' : 'Oldest first';
    case FileSortField.size:
      return descending ? 'Largest first' : 'Smallest first';
  }
}

/// Bottom sheet to choose sorting and a file type filter.
Future<void> showSortFilterSheet(
  BuildContext context, {
  required FileSortField sort,
  required bool descending,
  required FileKind? kind,
  required void Function(FileSortField sort, bool descending, FileKind? kind)
  onApply,
}) async {
  var s = sort;
  var d = descending;
  FileKind? k = kind;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setSheet) {
          final theme = Theme.of(ctx);
          final scheme = theme.colorScheme;
          final kindOptions = FileKind.values
              .where((value) => value != FileKind.folder)
              .toList();
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.82,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sort and filter', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 18),
                    Text('Sort by', style: theme.textTheme.labelLarge),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final field in FileSortField.values)
                          ChoiceChip(
                            label: Text(sortFieldLabel(field)),
                            selected: s == field,
                            onSelected: (_) => setSheet(() => s = field),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text('Order', style: theme.textTheme.labelLarge),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: Text(sortOrderLabel(s, false)),
                          selected: !d,
                          onSelected: (_) => setSheet(() => d = false),
                        ),
                        ChoiceChip(
                          label: Text(sortOrderLabel(s, true)),
                          selected: d,
                          onSelected: (_) => setSheet(() => d = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text('File type', style: theme.textTheme.labelLarge),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('All types'),
                          selected: k == null,
                          onSelected: (_) => setSheet(() => k = null),
                        ),
                        for (final option in kindOptions)
                          ChoiceChip(
                            label: Text(fileKindLabel(option)),
                            selected: k == option,
                            onSelected: (_) => setSheet(() => k = option),
                          ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => setSheet(() {
                            s = FileSortField.name;
                            d = false;
                            k = null;
                          }),
                          child: Text(
                            'Reset',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                        const Spacer(),
                        FilledButton(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onApply(s, d, k);
                          },
                          child: const Text('Apply'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

/// Simple text prompt for folder names and renames.
Future<String?> showTextPrompt(
  BuildContext context, {
  required String title,
  String? message,
  String initial = '',
  required String confirmLabel,
  String? hintText,
}) async {
  final controller = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setDialog) {
          final trimmed = controller.text.trim();
          final valid = trimmed.isNotEmpty && trimmed != '.zeniq-tmp';
          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message != null) ...[
                  Text(message, style: const TextStyle(height: 1.4)),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: controller,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(hintText: hintText),
                  onChanged: (_) => setDialog(() {}),
                  onSubmitted: (value) {
                    final text = value.trim();
                    if (text.isNotEmpty) Navigator.of(ctx).pop(text);
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.of(ctx).pop(trimmed) : null,
                child: Text(confirmLabel),
              ),
            ],
          );
        },
      );
    },
  );
  controller.dispose();
  return result;
}

/// Confirms a delete action. Returns true only when the user agrees.
Future<bool> confirmDelete(
  BuildContext context,
  List<FileEntry> entries,
) async {
  final folders = entries.where((e) => e.isDirectory).length;
  final files = entries.length - folders;
  final what = [
    if (files > 0) '$files file${files == 1 ? '' : 's'}',
    if (folders > 0)
      '$folders folder${folders == 1 ? '' : 's'} (with all contents)',
  ].join(' and ');
  final title = entries.length == 1
      ? 'Delete "${entries.first.name}"?'
      : 'Delete ${entries.length} items?';
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(
        'This permanently deletes $what from the computer. This cannot be undone.',
        style: const TextStyle(height: 1.45),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
            foregroundColor: Theme.of(ctx).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return result == true;
}

/// Lets the user pick a destination folder on the computer. Returns the
/// relative path or null when cancelled.
Future<String?> pickMoveDestination(
  BuildContext context, {
  required ZeniqClient client,
  required String itemName,
  required String sourcePath,
  required bool isFolder,
  required String rootName,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _MovePicker(
      client: client,
      itemName: itemName,
      sourcePath: sourcePath,
      isFolder: isFolder,
      rootName: rootName,
    ),
  );
}

class _MovePicker extends StatefulWidget {
  const _MovePicker({
    required this.client,
    required this.itemName,
    required this.sourcePath,
    required this.isFolder,
    required this.rootName,
  });

  final ZeniqClient client;
  final String itemName;
  final String sourcePath;
  final bool isFolder;
  final String rootName;

  @override
  State<_MovePicker> createState() => _MovePickerState();
}

class _MovePickerState extends State<_MovePicker> {
  String _path = '';
  List<FileEntry> _folders = const [];
  bool _loading = true;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final all = <FileEntry>[];
      var offset = 0;
      while (offset < 2000) {
        final page = await widget.client.list(
          path: _path,
          offset: offset,
          limit: 400,
        );
        all.addAll(page.entries.where((e) => e.isDirectory));
        offset += page.entries.length;
        if (page.entries.isEmpty || offset >= page.total) break;
      }
      if (!mounted || id != _requestId) return;
      setState(() {
        _folders = all;
        _loading = false;
      });
    } on ZeniqException catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _error = 'This folder could not be opened.';
      });
    }
  }

  void _open(String path) {
    setState(() => _path = path);
    _load();
  }

  bool get _insideSource {
    if (!widget.isFolder) return false;
    final source = widget.sourcePath;
    return _path == source || _path.startsWith('$source/');
  }

  String get _locationLabel {
    if (_path.isEmpty) return widget.rootName;
    final segments = _path.split('/');
    return '${widget.rootName} / ${segments.join(' / ')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final height = MediaQuery.sizeOf(context).height * 0.78;
    final canMove = !_loading && _error == null && !_insideSource;
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Move "${widget.itemName}"',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Choose a destination folder. Current: $_locationLabel',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            if (_path.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _open(parentOf(_path)),
                    icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                    label: Text(
                      'Up to ${parentOf(_path).isEmpty ? widget.rootName : basenameOf(parentOf(_path))}',
                    ),
                  ),
                ),
              ),
            Expanded(
              child: _loading
                  ? const ZeniqSkeletonList(rows: 5)
                  : _error != null
                  ? ZeniqErrorState(
                      compact: true,
                      title: 'Folder could not be opened',
                      message: _error!,
                      onRetry: _load,
                    )
                  : _folders.isEmpty
                  ? ZeniqEmptyState(
                      compact: true,
                      icon: Icons.folder_open_rounded,
                      title: 'No subfolders here',
                      message: _path.isEmpty
                          ? 'The shared folder has no subfolders. You can move the item to the top level.'
                          : 'This folder has no subfolders. You can move the item here.',
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      children: [
                        for (final folder in _folders)
                          Builder(
                            builder: (context) {
                              final blocked =
                                  widget.isFolder &&
                                  (folder.path == widget.sourcePath ||
                                      folder.path.startsWith(
                                        '${widget.sourcePath}/',
                                      ));
                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                enabled: !blocked,
                                leading: const Icon(
                                  Icons.folder_rounded,
                                  color: Color(0xFFF5B942),
                                ),
                                title: Text(
                                  folder.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: blocked
                                    ? const Text(
                                        'Cannot move a folder into itself',
                                      )
                                    : null,
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () => _open(folder.path),
                              );
                            },
                          ),
                      ],
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                border: Border(top: BorderSide(color: scheme.outline)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _insideSource
                          ? 'Choose a folder that is not the item itself.'
                          : 'Destination: $_locationLabel',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _insideSource
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: canMove
                        ? () => Navigator.of(context).pop(_path)
                        : null,
                    child: const Text('Move here'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows all available details for one file or folder.
Future<void> showFileDetailsSheet(
  BuildContext context, {
  required FileEntry entry,
  required String folderName,
  required bool isFavorite,
  DateTime? savedAt,
  String? localPath,
  bool offlineOutdated = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final scheme = theme.colorScheme;
      final location = entry.path.isEmpty
          ? folderName
          : '$folderName / ${entry.path.split('/').join(' / ')}';
      final typeText = entry.isDirectory
          ? 'Folder'
          : (entry.extension.isEmpty
                ? fileKindLabel(entry.kind)
                : '${fileKindLabel(entry.kind)} (.${entry.extension})');
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    FileTypeAvatar(
                      kind: entry.kind,
                      isDirectory: entry.isDirectory,
                      size: 52,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            typeText,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _DetailRow(label: 'Type', value: typeText),
                if (!entry.isDirectory)
                  _DetailRow(label: 'Size', value: formatBytes(entry.size)),
                _DetailRow(
                  label: 'Modified',
                  value: formatDateTime(entry.modified),
                ),
                _DetailRow(label: 'Location', value: location),
                if (entry.mimeType != null)
                  _DetailRow(label: 'Format', value: entry.mimeType!),
                _DetailRow(
                  label: 'Favourite',
                  value: isFavorite ? 'Yes' : 'No',
                ),
                if (localPath != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          offlineOutdated
                              ? Icons.sync_problem_rounded
                              : Icons.offline_pin_rounded,
                          size: 20,
                          color: offlineOutdated
                              ? ZeniqColors.warning
                              : ZeniqColors.online,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                offlineOutdated
                                    ? 'Offline copy is outdated'
                                    : 'Available offline',
                                style: theme.textTheme.titleSmall,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Saved ${formatRelativeTime(savedAt)}'
                                '${offlineOutdated ? '. The file changed on the computer after it was downloaded. Download it again to update the copy.' : '. This copy opens without the computer.'}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
