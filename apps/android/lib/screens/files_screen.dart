import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/app_services.dart';
import '../core/connection_controller.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../widgets/common.dart';
import '../widgets/file_dialogs.dart';
import '../widgets/offline_list.dart';
import 'preview_screen.dart';

/// Full file explorer for the shared folder: browse, search, sort, filter,
/// multi-select, favourites, lazy loading and live refresh.
class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  static const int _pageSize = 100;

  final ScrollController _scroll = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final List<String> _segments = [];
  final List<FileEntry> _entries = [];
  final Set<String> _selected = {};

  Timer? _searchDebounce;
  Timer? _liveDebounce;

  String _path = '';
  String _query = '';
  FileSortField _sort = FileSortField.name;
  bool _descending = false;
  FileKind? _kindFilter;
  bool _favoritesOnly = false;
  bool _offlineOnly = false;
  bool _grid = false;
  bool _searchMode = false;
  bool _selectionMode = false;

  bool _loading = false;
  bool _loadingMore = false;
  bool _folderAvailable = true;
  String? _error;

  int _total = 0;
  int _requestId = 0;
  String _lastServerId = '';
  String _lastFolderName = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final conn = ref.read(connectionProvider);
      _lastServerId = conn.computer?.serverId ?? '';
      _lastFolderName = conn.info?.sharedFolderName ?? '';
      if (_applyPendingNav()) return;
      if (conn.isConnected) _load();
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _liveDebounce?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Data loading
  // ---------------------------------------------------------------------------

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) _loadMore();
  }

  Future<void> _load({
    bool silent = false,
    bool append = false,
    int? initialLimit,
  }) async {
    final conn = ref.read(connectionProvider);
    final client = conn.client;
    if (!conn.isConnected || client == null) {
      if (mounted) {
        setState(() {
          _entries.clear();
          _selected.clear();
          _total = 0;
          _loading = false;
          _loadingMore = false;
          _selectionMode = false;
        });
      }
      return;
    }
    final id = ++_requestId;
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    if (append && mounted) setState(() => _loadingMore = true);
    try {
      final offset = append ? _entries.length : 0;
      final limit = append
          ? _pageSize
          : (initialLimit == null
                ? _pageSize
                : initialLimit.clamp(_pageSize, 500));
      final ListPage page;
      if (_query.isNotEmpty) {
        page = await client.search(
          query: _query,
          kind: _kindFilter,
          offset: offset,
          limit: limit,
        );
      } else {
        page = await client.list(
          path: _path,
          offset: offset,
          limit: limit,
          sort: _sort,
          descending: _descending,
          kind: _kindFilter,
        );
      }
      if (!mounted || id != _requestId) return;
      setState(() {
        if (append) {
          _entries.addAll(page.entries);
        } else {
          _entries
            ..clear()
            ..addAll(page.entries);
          _selected.removeWhere((p) => !_entries.any((e) => e.path == p));
        }
        _total = page.total;
        _folderAvailable = page.folderAvailable;
        _loading = false;
        _loadingMore = false;
        _error = null;
        _lastServerId = conn.computer?.serverId ?? _lastServerId;
        _lastFolderName = conn.info?.sharedFolderName ?? _lastFolderName;
      });
    } on ZeniqException catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (!append) _error = e.message;
      });
    } catch (_) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (!append) _error = 'The folder could not be loaded.';
      });
    }
  }

  void _loadMore() {
    if (_loading || _loadingMore || _entries.length >= _total) return;
    _load(append: true, silent: true);
  }

  Future<void> _refresh() => _load(silent: true);

  void _scheduleLiveRefresh() {
    _liveDebounce?.cancel();
    _liveDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      final conn = ref.read(connectionProvider);
      if (!conn.isConnected) return;
      if (_searchMode && _query.isEmpty) return;
      final loaded = _entries.length;
      _load(silent: true, initialLimit: loaded <= _pageSize ? null : loaded);
    });
  }

  void _scheduleReload() {
    Future<void>.microtask(() {
      if (!mounted) return;
      final conn = ref.read(connectionProvider);
      if (!conn.isConnected) return;
      _load();
    });
  }

  // ---------------------------------------------------------------------------
  // Navigation helpers
  // ---------------------------------------------------------------------------

  void _navigateTo(String path) {
    final cleaned = path.split('/').where((s) => s.isNotEmpty).toList();
    setState(() {
      _segments
        ..clear()
        ..addAll(cleaned);
      _path = cleaned.join('/');
      _selected.clear();
      _selectionMode = false;
      _entries.clear();
      _total = 0;
      _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load();
  }

  bool _applyPendingNav() {
    final nav = ref.read(navProvider);
    if (nav.pendingPath == null && nav.pendingSearch == null) return false;
    _searchDebounce?.cancel();
    if (nav.pendingSearch != null) {
      setState(() {
        _searchMode = true;
        _searchController.text = nav.pendingSearch!;
        _searchController.selection = TextSelection.collapsed(
          offset: nav.pendingSearch!.length,
        );
        _query = nav.pendingSearch!.trim();
        _selected.clear();
        _selectionMode = false;
        _entries.clear();
        _total = 0;
        _error = null;
      });
      _load();
      return true;
    }
    setState(() {
      _searchMode = false;
      _query = '';
      _searchController.clear();
    });
    _navigateTo(nav.pendingPath ?? '');
    return true;
  }

  // ---------------------------------------------------------------------------
  // Offline copies
  // ---------------------------------------------------------------------------

  DownloadTask? _offlineTask(FileEntry entry) {
    final computer = ref.read(connectionProvider).computer;
    if (computer == null || entry.isDirectory) return null;
    final downloads = ref.read(appServicesProvider).downloads;
    for (final t in downloads.offline) {
      if (t.serverId == computer.serverId && t.remotePath == entry.path) {
        return t;
      }
    }
    return null;
  }

  bool _isOutdated(FileEntry entry, DownloadTask task) {
    final base = task.serverModified ?? task.completedAt ?? task.createdAt;
    return entry.modified.isAfter(base.add(const Duration(seconds: 2)));
  }

  List<FileEntry> get _visibleEntries {
    Iterable<FileEntry> list = _entries;
    final services = ref.read(appServicesProvider);
    final serverId = ref.read(connectionProvider).computer?.serverId ?? '';
    if (_favoritesOnly) {
      list = list.where((e) => services.isFavourite(serverId, e.path));
    }
    if (_offlineOnly) {
      list = list.where((e) => _offlineTask(e) != null);
    }
    return list.toList();
  }

  // ---------------------------------------------------------------------------
  // Permissions and actions
  // ---------------------------------------------------------------------------

  Future<void> _openEntry(FileEntry entry) async {
    if (entry.isDirectory) {
      _navigateTo(entry.path);
      return;
    }
    final conn = ref.read(connectionProvider);
    final perms = conn.info?.permissions ?? PermissionSet.readOnly;
    if (!perms.allows(DevicePermission.preview)) {
      showSnack(
        context,
        'Preview is not allowed for this device. Ask the owner to enable it on the computer.',
        error: true,
      );
      return;
    }
    if (FileTypes.previewKindFor(entry.name) == PreviewKind.none) {
      _showEntryActions(entry);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PreviewScreen(
          entry: entry,
          client: conn.client,
          computer: conn.computer,
        ),
      ),
    );
  }

  Future<void> _downloadFiles(List<FileEntry> entries) async {
    final conn = ref.read(connectionProvider);
    final client = conn.client;
    final computer = conn.computer;
    if (client == null || computer == null) return;
    final files = entries.where((e) => !e.isDirectory).toList();
    if (files.isEmpty) {
      showSnack(
        context,
        'Folders cannot be downloaded. Open the folder and pick its files.',
      );
      return;
    }
    try {
      await ref
          .read(appServicesProvider)
          .downloads
          .startBatch(computer, files, client: client);
      if (mounted) {
        showSnack(
          context,
          files.length == 1
              ? 'Download started: ${files.first.name}. It is saved in Downloads/ZENIQ Drive.'
              : '${files.length} downloads started. Files are saved in Downloads/ZENIQ Drive.',
        );
      }
    } on ZeniqException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _createFolder() async {
    final client = ref.read(connectionProvider).client;
    if (client == null) return;
    final name = await showTextPrompt(
      context,
      title: 'New folder',
      message: _path.isEmpty
          ? 'The folder is created in the shared folder.'
          : 'The folder is created in "$_path".',
      hintText: 'Folder name',
      confirmLabel: 'Create',
    );
    if (name == null || !mounted) return;
    try {
      await client.createFolder(parent: _path, name: name);
      if (mounted) showSnack(context, 'Folder created: $name');
      await _load(silent: true);
    } on ZeniqException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _renameEntry(FileEntry entry) async {
    final client = ref.read(connectionProvider).client;
    if (client == null) return;
    final name = await showTextPrompt(
      context,
      title: 'Rename',
      message: 'Enter a new name for "${entry.name}".',
      initial: entry.name,
      confirmLabel: 'Rename',
    );
    if (name == null || name == entry.name || !mounted) return;
    try {
      await client.rename(path: entry.path, newName: name);
      if (mounted) showSnack(context, 'Renamed to $name');
      setState(() {
        _selectionMode = false;
        _selected.clear();
      });
      await _load(silent: true);
    } on ZeniqException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _moveEntries(List<FileEntry> entries) async {
    final conn = ref.read(connectionProvider);
    final client = conn.client;
    if (client == null || entries.isEmpty) return;
    final single = entries.length == 1;
    final destination = await pickMoveDestination(
      context,
      client: client,
      itemName: single ? entries.first.name : '${entries.length} items',
      sourcePath: single ? entries.first.path : '',
      isFolder: single && entries.first.isDirectory,
      rootName: conn.info?.sharedFolderName ?? 'Shared folder',
    );
    if (destination == null || !mounted) return;
    var moved = 0;
    String? firstError;
    for (final entry in entries) {
      try {
        await client.move(path: entry.path, destination: destination);
        moved++;
      } on ZeniqException catch (e) {
        firstError ??= e.message;
      }
    }
    if (!mounted) return;
    if (firstError != null && moved == 0) {
      showSnack(context, firstError, error: true);
    } else if (firstError != null) {
      showSnack(
        context,
        'Moved $moved of ${entries.length} items. $firstError',
        error: true,
      );
    } else {
      showSnack(
        context,
        moved == 1 ? 'Moved "${entries.first.name}".' : 'Moved $moved items.',
      );
    }
    setState(() {
      _selectionMode = false;
      _selected.clear();
    });
    await _load(silent: true);
  }

  Future<void> _deleteEntries(List<FileEntry> entries) async {
    final client = ref.read(connectionProvider).client;
    if (client == null || entries.isEmpty) return;
    final ok = await confirmDelete(context, entries);
    if (!ok || !mounted) return;
    var deleted = 0;
    String? firstError;
    for (final entry in entries) {
      try {
        await client.delete(entry.path, recursive: entry.isDirectory);
        deleted++;
      } on ZeniqException catch (e) {
        firstError ??= e.message;
      }
    }
    if (!mounted) return;
    if (firstError != null && deleted == 0) {
      showSnack(context, firstError, error: true);
    } else if (firstError != null) {
      showSnack(
        context,
        'Deleted $deleted of ${entries.length} items. $firstError',
        error: true,
      );
    } else {
      showSnack(
        context,
        deleted == 1
            ? 'Deleted "${entries.first.name}".'
            : 'Deleted $deleted items.',
      );
    }
    setState(() {
      _selectionMode = false;
      _selected.clear();
    });
    await _load(silent: true);
  }

  Future<void> _toggleFavourite(FileEntry entry) async {
    final services = ref.read(appServicesProvider);
    final serverId = ref.read(connectionProvider).computer?.serverId ?? '';
    await services.toggleFavourite(serverId, entry.path);
    if (mounted) setState(() {});
  }

  Future<void> _showDetails(FileEntry entry, String folderName) async {
    final services = ref.read(appServicesProvider);
    final serverId = ref.read(connectionProvider).computer?.serverId ?? '';
    final task = _offlineTask(entry);
    final outdated = task != null && _isOutdated(entry, task);
    await showFileDetailsSheet(
      context,
      entry: entry,
      folderName: folderName,
      isFavorite: services.isFavourite(serverId, entry.path),
      savedAt: task?.completedAt,
      localPath: task?.localPath,
      offlineOutdated: outdated,
    );
  }

  Future<void> _pickAndUpload() async {
    final conn = ref.read(connectionProvider);
    final client = conn.client;
    final computer = conn.computer;
    if (client == null || computer == null) return;
    final perms = conn.info?.permissions ?? PermissionSet.readOnly;
    if (!perms.allows(DevicePermission.upload)) {
      showSnack(
        context,
        'Uploads are not allowed for this device. Enable upload permission on the computer first.',
        error: true,
      );
      return;
    }
    try {
      final picked = await FilePicker.pickFiles();
      if (picked.isEmpty) return;
      final staging = Directory(
        p.join((await getTemporaryDirectory()).path, 'upload_staging'),
      );
      if (!staging.existsSync()) staging.createSync(recursive: true);
      final files = <File>[];
      for (final f in picked) {
        final path = f.path;
        if (path != null && File(path).existsSync()) {
          files.add(File(path));
          continue;
        }
        // Content URIs are copied to a private staging file first.
        final safeName = f.name.replaceAll(RegExp(r'[\/:*?"<>|]'), '_');
        final copy = File(
          p.join(
            staging.path,
            '${DateTime.now().microsecondsSinceEpoch}-$safeName',
          ),
        );
        final sink = copy.openWrite();
        await for (final chunk in f.readAsByteStream()) {
          sink.add(chunk);
        }
        await sink.flush();
        await sink.close();
        files.add(copy);
      }
      if (files.isEmpty) {
        if (mounted) {
          showSnack(
            context,
            'The selected files could not be read.',
            error: true,
          );
        }
        return;
      }
      await ref
          .read(appServicesProvider)
          .uploads
          .uploadFiles(
            client: client,
            serverId: computer.serverId,
            targetDir: _path,
            files: files,
          );
      if (mounted) {
        final where = _path.isEmpty
            ? (conn.info?.sharedFolderName ?? 'the shared folder')
            : _path;
        showSnack(
          context,
          files.length == 1
              ? 'Uploading "${files.first.uri.pathSegments.last}" to $where'
              : 'Uploading ${files.length} files to $where',
        );
      }
    } catch (_) {
      if (mounted) {
        showSnack(
          context,
          'Files could not be selected. Try again.',
          error: true,
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Selection
  // ---------------------------------------------------------------------------

  void _enterSelection(FileEntry entry) {
    setState(() {
      _selectionMode = true;
      _selected
        ..clear()
        ..add(entry.path);
    });
  }

  void _toggleSelection(FileEntry entry) {
    setState(() {
      if (!_selected.add(entry.path)) _selected.remove(entry.path);
      if (_selected.isEmpty) _selectionMode = false;
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selected.clear();
    });
  }

  void _selectAll() {
    final visible = _visibleEntries;
    final allSelected =
        visible.isNotEmpty && visible.every((e) => _selected.contains(e.path));
    setState(() {
      if (allSelected) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(visible.map((e) => e.path));
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Search and filters
  // ---------------------------------------------------------------------------

  void _onSearchChanged(String value) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      final q = value.trim();
      if (q == _query) return;
      setState(() {
        _query = q;
        _selected.clear();
        _selectionMode = false;
      });
      _load();
    });
  }

  void _submitSearch(String value) {
    _searchDebounce?.cancel();
    final q = value.trim();
    if (q == _query) return;
    setState(() {
      _query = q;
      _selected.clear();
      _selectionMode = false;
    });
    _load();
  }

  void _toggleSearch() {
    _searchDebounce?.cancel();
    setState(() {
      _searchMode = !_searchMode;
      if (!_searchMode) {
        _searchController.clear();
        if (_query.isNotEmpty) {
          _query = '';
          _selectionMode = false;
          _selected.clear();
          _load();
        }
      } else {
        _selectionMode = false;
        _selected.clear();
      }
    });
  }

  void _clearFilters() {
    setState(() {
      _kindFilter = null;
      _favoritesOnly = false;
      _offlineOnly = false;
    });
    if (_query.isEmpty) _load(silent: true);
  }

  void _applySortFilter(FileSortField sort, bool descending, FileKind? kind) {
    setState(() {
      _sort = sort;
      _descending = descending;
      _kindFilter = kind;
      _entries.clear();
      _total = 0;
      _error = null;
    });
    _load();
  }

  // ---------------------------------------------------------------------------
  // Action sheet for one entry
  // ---------------------------------------------------------------------------

  Future<void> _showEntryActions(FileEntry entry) async {
    if (_selectionMode) {
      _toggleSelection(entry);
      return;
    }
    final conn = ref.read(connectionProvider);
    final perms = conn.info?.permissions ?? PermissionSet.readOnly;
    final services = ref.read(appServicesProvider);
    final serverId = conn.computer?.serverId ?? '';
    final favorite = services.isFavourite(serverId, entry.path);
    final task = _offlineTask(entry);
    final outdated = task != null && _isOutdated(entry, task);
    final canPreview =
        !entry.isDirectory &&
        perms.allows(DevicePermission.preview) &&
        FileTypes.previewKindFor(entry.name) != PreviewKind.none;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        Widget item(
          IconData icon,
          String label,
          VoidCallback action, {
          bool destructive = false,
          String? subtitle,
        }) {
          return ListTile(
            leading: Icon(
              icon,
              color: destructive ? scheme.error : scheme.onSurface,
            ),
            title: Text(
              label,
              style: TextStyle(color: destructive ? scheme.error : null),
            ),
            subtitle: subtitle == null ? null : Text(subtitle),
            onTap: () {
              Navigator.of(ctx).pop();
              action();
            },
          );
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Row(
                    children: [
                      if (!entry.isDirectory &&
                          FileTypes.supportsThumbnail(entry.name) &&
                          conn.client != null)
                        RemoteThumbnail(
                          client: conn.client!,
                          entry: entry,
                          size: 46,
                        )
                      else
                        FileTypeAvatar(
                          kind: entry.kind,
                          isDirectory: entry.isDirectory,
                          size: 46,
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              entry.isDirectory
                                  ? 'Folder · ${shortDate(entry.modified)}'
                                  : '${formatBytes(entry.size)} · ${shortDate(entry.modified)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (entry.isDirectory)
                  item(
                    Icons.folder_open_rounded,
                    'Open folder',
                    () => _navigateTo(entry.path),
                  ),
                if (canPreview)
                  item(
                    Icons.visibility_outlined,
                    'Preview',
                    () => _openEntry(entry),
                  ),
                if (!entry.isDirectory &&
                    perms.allows(DevicePermission.download))
                  item(
                    Icons.download_rounded,
                    task != null ? 'Download again' : 'Download to phone',
                    () => _downloadFiles([entry]),
                  ),
                item(
                  favorite ? Icons.star_outline_rounded : Icons.star_rounded,
                  favorite ? 'Remove from favourites' : 'Add to favourites',
                  () => _toggleFavourite(entry),
                ),
                if (perms.allows(DevicePermission.rename))
                  item(
                    Icons.drive_file_rename_outline_rounded,
                    'Rename',
                    () => _renameEntry(entry),
                  ),
                if (perms.allows(DevicePermission.move))
                  item(
                    Icons.drive_file_move_outlined,
                    'Move',
                    () => _moveEntries([entry]),
                  ),
                if (task != null)
                  item(
                    Icons.cloud_off_outlined,
                    outdated ? 'Offline copy is outdated' : 'Available offline',
                    () {},
                    subtitle: outdated
                        ? 'Download again to update the copy on this phone.'
                        : 'Saved ${formatRelativeTime(task.completedAt)} · ${formatBytes(task.totalBytes)}',
                  ),
                item(
                  Icons.info_outline_rounded,
                  'Details',
                  () => _showDetails(
                    entry,
                    conn.info?.sharedFolderName ?? 'Shared folder',
                  ),
                ),
                if (perms.allows(DevicePermission.delete))
                  item(
                    Icons.delete_outline_rounded,
                    'Delete',
                    () => _deleteEntries([entry]),
                    destructive: true,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final conn = ref.watch(connectionProvider);
    final services = ref.watch(appServicesProvider);

    ref.listen<int>(liveRevisionProvider, (previous, next) {
      final current = ref.read(connectionProvider);
      if (current.isConnected) _scheduleLiveRefresh();
    });

    ref.listen<ConnectionState>(connectionProvider, (previous, next) {
      if (!next.isConnected) {
        ++_requestId;
        _liveDebounce?.cancel();
        _searchDebounce?.cancel();
        if (mounted) {
          _loadingMore = false;
          setState(() {
            _entries.clear();
            _selected.clear();
            _selectionMode = false;
            _total = 0;
            _loading = false;
          });
        }
        return;
      }
      final serverChanged = next.computer?.serverId != _lastServerId;
      final folderChanged = next.info?.sharedFolderName != _lastFolderName;
      if (serverChanged || folderChanged) {
        _lastServerId = next.computer?.serverId ?? '';
        _lastFolderName = next.info?.sharedFolderName ?? '';
        _searchDebounce?.cancel();
        _searchController.clear();
        setState(() {
          _segments.clear();
          _path = '';
          _query = '';
          _searchMode = false;
          _kindFilter = null;
          _favoritesOnly = false;
          _offlineOnly = false;
          _selected.clear();
          _selectionMode = false;
          _entries.clear();
          _total = 0;
          _error = null;
          _folderAvailable = true;
        });
        _scheduleReload();
      } else if (previous == null || !previous.isConnected) {
        _scheduleReload();
      }
    });

    ref.listen<NavState>(navProvider, (previous, next) {
      if (next.pendingSearch != null || next.pendingPath != null) {
        _applyPendingNav();
        ref.read(navProvider.notifier).clearPending();
      }
    });

    if (!conn.isConnected) {
      return Scaffold(
        appBar: _buildAppBar(context, conn, connected: false),
        body: _buildOfflineBrowser(context, conn, services),
      );
    }

    final perms = conn.info?.permissions ?? PermissionSet.readOnly;
    return Scaffold(
      appBar: _buildAppBar(context, conn, connected: true),
      floatingActionButton:
          !_selectionMode &&
              !_searchMode &&
              perms.allows(DevicePermission.createFolder)
          ? FloatingActionButton.extended(
              onPressed: _createFolder,
              icon: const Icon(Icons.create_new_folder_outlined),
              label: const Text('New folder'),
            )
          : null,
      bottomNavigationBar: _selectionMode
          ? _buildSelectionBar(context, perms)
          : null,
      body: Column(
        children: [
          _buildToolbar(context, conn),
          Expanded(child: _buildContent(context, conn, services, perms)),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    ConnectionState conn, {
    required bool connected,
  }) {
    final perms = conn.info?.permissions ?? PermissionSet.readOnly;
    final hasFilter =
        _kindFilter != null ||
        _sort != FileSortField.name ||
        _descending ||
        _favoritesOnly ||
        _offlineOnly;

    if (_selectionMode) {
      final visible = _visibleEntries;
      final allSelected =
          visible.isNotEmpty &&
          visible.every((e) => _selected.contains(e.path));
      final count = _selected.length;
      return AppBar(
        automaticallyImplyLeading: false,
        leading: IconButton(
          tooltip: 'Close selection',
          icon: const Icon(Icons.close_rounded),
          onPressed: _exitSelection,
        ),
        title: Text('$count selected'),
        actions: [
          IconButton(
            tooltip: allSelected ? 'Clear selection' : 'Select all',
            icon: Icon(
              allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
            ),
            onPressed: _selectAll,
          ),
        ],
      );
    }

    if (_searchMode) {
      return AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 4,
        title: TextField(
          controller: _searchController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onSearchChanged,
          onSubmitted: _submitSearch,
          decoration: InputDecoration(
            hintText: 'Search the whole shared folder',
            border: InputBorder.none,
            isDense: true,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _searchController.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.cancel_rounded, size: 20),
                    onPressed: () {
                      _searchController.clear();
                      _submitSearch('');
                      setState(() {});
                    },
                  ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Sort and filter',
            icon: Badge(
              isLabelVisible: hasFilter,
              smallSize: 8,
              child: const Icon(Icons.tune_rounded),
            ),
            onPressed: _openSortFilter,
          ),
          IconButton(
            tooltip: 'Close search',
            icon: const Icon(Icons.close_rounded),
            onPressed: _toggleSearch,
          ),
        ],
      );
    }

    return AppBar(
      automaticallyImplyLeading: false,
      title: Text(
        connected ? (conn.info?.sharedFolderName ?? 'Files') : 'Offline files',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        IconButton(
          tooltip: 'Search',
          icon: const Icon(Icons.search_rounded),
          onPressed: _toggleSearch,
        ),
        if (connected) ...[
          IconButton(
            tooltip: 'Sort and filter',
            icon: Badge(
              isLabelVisible: hasFilter,
              smallSize: 8,
              child: const Icon(Icons.tune_rounded),
            ),
            onPressed: _openSortFilter,
          ),
          IconButton(
            tooltip: _grid ? 'List view' : 'Grid view',
            icon: Icon(
              _grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
            ),
            onPressed: () => setState(() => _grid = !_grid),
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            onSelected: (value) {
              if (value == 'upload') _pickAndUpload();
              if (value == 'new_folder') _createFolder();
              if (value == 'refresh') _refresh();
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'upload',
                enabled: perms.allows(DevicePermission.upload),
                child: Row(
                  children: [
                    const Icon(Icons.upload_file_rounded, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        perms.allows(DevicePermission.upload)
                            ? 'Upload files here'
                            : 'Upload (not allowed)',
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'new_folder',
                enabled: perms.allows(DevicePermission.createFolder),
                child: Row(
                  children: [
                    const Icon(Icons.create_new_folder_outlined, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        perms.allows(DevicePermission.createFolder)
                            ? 'New folder'
                            : 'New folder (not allowed)',
                      ),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'refresh',
                child: Row(
                  children: [
                    Icon(Icons.refresh_rounded, size: 20),
                    SizedBox(width: 10),
                    Text('Refresh'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _openSortFilter() async {
    await showSortFilterSheet(
      context,
      sort: _sort,
      descending: _descending,
      kind: _kindFilter,
      onApply: _applySortFilter,
    );
  }

  Widget _buildToolbar(BuildContext context, ConnectionState conn) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasFilter = _kindFilter != null || _favoritesOnly || _offlineOnly;
    final visible = _visibleEntries;
    final folderName = conn.info?.sharedFolderName ?? 'Shared folder';

    Widget crumb(String label, VoidCallback onTap, {bool current = false}) {
      return TextButton(
        onPressed: current ? null : onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          visualDensity: VisualDensity.compact,
          foregroundColor: current ? scheme.onSurface : scheme.onSurfaceVariant,
          textStyle: TextStyle(
            fontSize: 13.5,
            fontWeight: current ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_searchMode)
          SizedBox(
            height: 40,
            child: Row(
              children: [
                const SizedBox(width: 8),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        crumb(
                          folderName,
                          () => _navigateTo(''),
                          current: _segments.isEmpty,
                        ),
                        for (var i = 0; i < _segments.length; i++) ...[
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                          crumb(
                            _segments[i],
                            () => _navigateTo(_segments.take(i + 1).join('/')),
                            current: i == _segments.length - 1,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              _query.isEmpty
                  ? 'Type a name to search every folder on the computer.'
                  : (_loading
                        ? 'Searching...'
                        : '$_total result${_total == 1 ? '' : 's'} for "$_query"'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _FilterPill(
                        icon: Icons.star_rounded,
                        label: 'Favourites',
                        selected: _favoritesOnly,
                        onTap: () =>
                            setState(() => _favoritesOnly = !_favoritesOnly),
                      ),
                      const SizedBox(width: 6),
                      _FilterPill(
                        icon: Icons.offline_pin_rounded,
                        label: 'Offline',
                        selected: _offlineOnly,
                        onTap: () =>
                            setState(() => _offlineOnly = !_offlineOnly),
                      ),
                      if (_kindFilter != null) ...[
                        const SizedBox(width: 6),
                        InputChip(
                          label: Text(fileKindLabel(_kindFilter!)),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onDeleted: () {
                            setState(() {
                              _kindFilter = null;
                              _entries.clear();
                              _total = 0;
                            });
                            _load();
                          },
                        ),
                      ],
                      if (_sort != FileSortField.name || _descending) ...[
                        const SizedBox(width: 6),
                        InputChip(
                          label: Text(
                            '${sortFieldLabel(_sort)} · ${sortOrderLabel(_sort, _descending)}',
                          ),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onDeleted: () => _applySortFilter(
                            FileSortField.name,
                            false,
                            _kindFilter,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                hasFilter
                    ? '${visible.length} of $_total'
                    : '$_total item${_total == 1 ? '' : 's'}',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (!_folderAvailable)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: NoticeBanner(
              icon: Icons.folder_off_outlined,
              color: scheme.error,
              message:
                  'The shared folder is not available on the computer. It may have been moved or deleted.',
              actionLabel: 'Retry',
              onAction: _refresh,
            ),
          ),
      ],
    );
  }

  Widget _buildSelectionBar(BuildContext context, PermissionSet perms) {
    final scheme = Theme.of(context).colorScheme;
    final entries = _entries.where((e) => _selected.contains(e.path)).toList();
    final files = entries.where((e) => !e.isDirectory).toList();
    final single = entries.length == 1 ? entries.first : null;
    final folderName =
        ref.read(connectionProvider).info?.sharedFolderName ?? 'Shared folder';
    final canOpen =
        single != null &&
        !single.isDirectory &&
        perms.allows(DevicePermission.preview) &&
        FileTypes.previewKindFor(single.name) != PreviewKind.none;

    final actions = <Widget>[
      if (canOpen)
        _BarAction(
          icon: Icons.visibility_outlined,
          label: 'Open',
          onTap: () => _openEntry(single),
        ),
      if (files.isNotEmpty && perms.allows(DevicePermission.download))
        _BarAction(
          icon: Icons.download_rounded,
          label: 'Download',
          onTap: () => _downloadFiles(files),
        ),
      if (single != null && perms.allows(DevicePermission.rename))
        _BarAction(
          icon: Icons.drive_file_rename_outline_rounded,
          label: 'Rename',
          onTap: () => _renameEntry(single),
        ),
      if (perms.allows(DevicePermission.move))
        _BarAction(
          icon: Icons.drive_file_move_outlined,
          label: 'Move',
          onTap: () => _moveEntries(entries),
        ),
      if (perms.allows(DevicePermission.delete))
        _BarAction(
          icon: Icons.delete_outline_rounded,
          label: 'Delete',
          danger: true,
          onTap: () => _deleteEntries(entries),
        ),
      if (single != null)
        _BarAction(
          icon: Icons.info_outline_rounded,
          label: 'Details',
          onTap: () => _showDetails(single, folderName),
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border(top: BorderSide(color: scheme.outline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              if (entries.isEmpty)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Select files to see actions.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                ...actions.map((a) => Expanded(child: a)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    ConnectionState conn,
    AppServices services,
    PermissionSet perms,
  ) {
    if (_loading && _entries.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: const [ZeniqSkeletonList(rows: 7)],
      );
    }
    if (_error != null && _entries.isEmpty) {
      final hint = recoveryHintFor(ZeniqErrorCode.network);
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          const SizedBox(height: 40),
          ZeniqErrorState(
            title: 'Folder could not be loaded',
            message: _error!,
            hint: hint,
            onRetry: _load,
            retryLabel: 'Try again',
          ),
        ],
      );
    }

    final entries = _visibleEntries;
    final hasFilters = _favoritesOnly || _offlineOnly || _kindFilter != null;

    if (entries.isEmpty) {
      final String title;
      final String message;
      if (_query.isNotEmpty) {
        title = 'No results';
        message = hasFilters
            ? 'Nothing matches "$_query" with these filters. Clear the filters or try another name.'
            : 'No files or folders match "$_query". Try another name.';
      } else if (hasFilters) {
        title = 'No matching files';
        message =
            'Nothing in this view matches the filters. Clear the filters to see all files.';
      } else {
        title = 'This folder is empty';
        message = _path.isEmpty
            ? 'Files added on the computer appear here automatically.'
            : 'Drop files on the computer or upload from this phone to see them here.';
      }
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 30, 16, 90),
        children: [
          ZeniqEmptyState(
            icon: hasFilters || _query.isNotEmpty
                ? Icons.filter_alt_off_outlined
                : Icons.folder_open_rounded,
            title: title,
            message: message,
            actionLabel: hasFilters ? 'Clear filters' : null,
            onAction: hasFilters ? _clearFilters : null,
          ),
          if (hasFilters && _query.isEmpty)
            Center(
              child: TextButton(
                onPressed: _clearFilters,
                child: const Text('Clear filters'),
              ),
            ),
        ],
      );
    }

    if (_grid) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: GridView.builder(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
          itemCount: entries.length,
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.86,
          ),
          itemBuilder: (context, index) =>
              _buildGridTile(context, conn, entries[index]),
        ),
      );
    }

    final hasMore = _entries.length < _total;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
        itemCount: entries.length + (hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= entries.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                    : TextButton(
                        onPressed: _loadMore,
                        child: Text(
                          'Load more (${_total - _entries.length} left)',
                        ),
                      ),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _buildListTile(context, conn, entries[index]),
          );
        },
      ),
    );
  }

  Widget _leading(ConnectionState conn, FileEntry entry, double size) {
    final client = conn.client;
    if (!entry.isDirectory &&
        client != null &&
        FileTypes.supportsThumbnail(entry.name)) {
      return RemoteThumbnail(client: client, entry: entry, size: size);
    }
    return FileTypeAvatar(
      kind: entry.kind,
      isDirectory: entry.isDirectory,
      size: size,
    );
  }

  Widget? _offlineBadge(
    ConnectionState conn,
    FileEntry entry, {
    bool compact = false,
  }) {
    final task = _offlineTask(entry);
    if (task == null) return null;
    final outdated = _isOutdated(entry, task);
    final icon = Icon(
      outdated ? Icons.sync_problem_rounded : Icons.offline_pin_rounded,
      size: compact ? 14 : 16,
      color: outdated ? ZeniqColors.warning : ZeniqColors.online,
    );
    return Tooltip(
      message: outdated
          ? 'Offline copy is outdated. Download again to update it.'
          : 'Available offline on this phone',
      child: icon,
    );
  }

  String _subtitle(ConnectionState conn, FileEntry entry) {
    final folderName = conn.info?.sharedFolderName ?? '';
    if (_query.isNotEmpty) {
      final where = entry.parentPath.isEmpty
          ? folderName
          : entry.parentPath.split('/').join(' / ');
      final kind = entry.isDirectory ? 'Folder' : formatBytes(entry.size);
      return '$where · $kind';
    }
    if (entry.isDirectory) return 'Folder · ${shortDate(entry.modified)}';
    return '${formatBytes(entry.size)} · ${shortDate(entry.modified)}';
  }

  Widget _buildListTile(
    BuildContext context,
    ConnectionState conn,
    FileEntry entry,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected.contains(entry.path);
    final favorite = ref
        .read(appServicesProvider)
        .isFavourite(conn.computer?.serverId ?? '', entry.path);
    final badge = _offlineBadge(conn, entry);
    return GestureDetector(
      onLongPress: () {
        if (_selectionMode) {
          _toggleSelection(entry);
        } else {
          _enterSelection(entry);
        }
      },
      child: ZeniqCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        color: selected ? scheme.surfaceContainerHighest : null,
        borderColor: selected ? scheme.onSurface : null,
        onTap: () {
          if (_selectionMode) {
            _toggleSelection(entry);
          } else {
            _openEntry(entry);
          }
        },
        child: Row(
          children: [
            if (_selectionMode) ...[
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 22,
                color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
            ],
            _leading(conn, entry, 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      if (badge != null) ...[const SizedBox(width: 6), badge],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _subtitle(conn, entry),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      if (favorite)
                        const Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Icon(
                            Icons.star_rounded,
                            size: 15,
                            color: ZeniqColors.warning,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (!_selectionMode)
              IconButton(
                tooltip: 'Actions',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                onPressed: () => _showEntryActions(entry),
              )
            else if (entry.isDirectory)
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  Widget _buildGridTile(
    BuildContext context,
    ConnectionState conn,
    FileEntry entry,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected.contains(entry.path);
    final favorite = ref
        .read(appServicesProvider)
        .isFavourite(conn.computer?.serverId ?? '', entry.path);
    final badge = _offlineBadge(conn, entry, compact: true);
    return GestureDetector(
      onLongPress: () {
        if (_selectionMode) {
          _toggleSelection(entry);
        } else {
          _enterSelection(entry);
        }
      },
      child: ZeniqCard(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        color: selected ? scheme.surfaceContainerHighest : null,
        borderColor: selected ? scheme.onSurface : null,
        onTap: () {
          if (_selectionMode) {
            _toggleSelection(entry);
          } else {
            _openEntry(entry);
          }
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (_selectionMode)
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
                  )
                else
                  const SizedBox(width: 20, height: 20),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (badge != null) badge,
                    if (!_selectionMode && !entry.isDirectory)
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: 'Actions',
                          icon: Icon(
                            Icons.more_vert_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          onPressed: () => _showEntryActions(entry),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            Expanded(child: Center(child: _leading(conn, entry, 60))),
            const SizedBox(height: 6),
            Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontSize: 13),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (favorite)
                  const Padding(
                    padding: EdgeInsets.only(right: 3),
                    child: Icon(
                      Icons.star_rounded,
                      size: 12,
                      color: ZeniqColors.warning,
                    ),
                  ),
                Flexible(
                  child: Text(
                    entry.isDirectory
                        ? 'Folder · ${shortDate(entry.modified)}'
                        : '${formatBytes(entry.size)} · ${shortDate(entry.modified)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineBrowser(
    BuildContext context,
    ConnectionState conn,
    AppServices services,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final downloads = services.downloads;
    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        var offline = downloads.offline;
        if (_searchMode && _query.isNotEmpty) {
          final q = _query.toLowerCase();
          offline = offline
              .where((t) => t.name.toLowerCase().contains(q))
              .toList();
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: NoticeBanner(
                icon: Icons.cloud_off_rounded,
                color: ZeniqColors.warning,
                message:
                    'You are offline. Files saved on this phone stay available.',
                actionLabel: conn.computer != null ? 'Reconnect' : null,
                onAction: conn.computer != null
                    ? () => ref.read(connectionProvider.notifier).reconnect()
                    : null,
              ),
            ),
            Expanded(
              child: offline.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        const SizedBox(height: 30),
                        ZeniqEmptyState(
                          icon: _searchMode && _query.isEmpty
                              ? Icons.search_rounded
                              : Icons.offline_pin_outlined,
                          title: _searchMode && _query.isNotEmpty
                              ? 'No offline files match'
                              : 'No offline files',
                          message: _searchMode && _query.isNotEmpty
                              ? 'No saved file on this phone has "$_query" in its name.'
                              : 'Connect to your computer to browse its files. Downloaded files are listed here while you are offline.',
                          actionLabel: conn.computer != null
                              ? 'Reconnect'
                              : null,
                          onAction: conn.computer != null
                              ? () => ref
                                    .read(connectionProvider.notifier)
                                    .reconnect()
                              : null,
                        ),
                      ],
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                      children: [
                        SectionHeader(
                          title: 'Saved on this phone',
                          subtitle: 'These copies open without the computer.',
                          trailing: StatusPill(
                            label:
                                '${offline.length} · ${formatBytes(offline.fold<int>(0, (s, t) => s + t.totalBytes))}',
                            color: scheme.onSurfaceVariant,
                            dense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        OfflineList(tasks: offline, computer: conn.computer),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilterChip(
      avatar: Icon(
        icon,
        size: 15,
        color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
      ),
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      showCheckmark: false,
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = danger ? scheme.error : scheme.onSurface;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 21, color: color),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
