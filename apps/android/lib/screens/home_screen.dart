import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../core/connection_controller.dart';
import '../core/models.dart';
import '../core/app_services.dart';
import '../core/download_manager.dart';
import '../core/upload_manager.dart';
import 'package:zeniq_network_core/network_core.dart';
import '../core/providers.dart';
import '../widgets/common.dart';
import '../widgets/offline_list.dart';
import '../widgets/pairing_dialogs.dart';
import 'preview_screen.dart';

/// Home dashboard: connection, shared folder, stats, transfers, recents.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  FolderInfo? _folder;
  List<FileEntry> _recent = const [];
  bool _loading = false;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool silent = false}) async {
    if (!mounted) return;
    final conn = ref.read(connectionProvider);
    final id = ++_requestId;
    final client = conn.client;
    if (!conn.isConnected || client == null) {
      if (mounted) {
        setState(() {
          _folder = null;
          _recent = const [];
          _loading = false;
        });
      }
      return;
    }

    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final folder = await client.folderInfo();
      if (!mounted || id != _requestId) return;
      final recent = await client.recent(limit: 8);
      if (!mounted || id != _requestId) return;
      setState(() {
        _folder = folder;
        _recent = recent;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _error = e is ZeniqException
            ? e.message
            : 'Could not refresh Home. Please retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final conn = ref.watch(connectionProvider);
    final services = ref.watch(appServicesProvider);

    ref.listen<int>(liveRevisionProvider, (previous, next) {
      final current = ref.read(connectionProvider);
      if (current.isConnected) _load(silent: true);
    });
    ref.listen<ConnectionState>(connectionProvider, (previous, next) {
      if (!next.isConnected ||
          previous?.client != next.client ||
          previous?.isConnected != true ||
          previous?.info?.sharedFolderName != next.info?.sharedFolderName) {
        _folder = null;
        _recent = const [];
        _error = null;
        _load();
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const ZeniqLogo(size: 28),
            const SizedBox(width: 10),
            const Flexible(
              child: Text(
                ZeniqProtocol.appName,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            if (conn.isConnected)
              StatusPill(
                label: conn.liveConnected ? 'Live' : 'Online',
                color: ZeniqColors.online,
                dense: true,
              )
            else if (conn.phase == ConnectionPhase.connecting ||
                conn.phase == ConnectionPhase.reconnecting)
              const StatusPill(
                label: 'Connecting',
                color: ZeniqColors.warning,
                dense: true,
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Devices',
            onPressed: () => ref.read(navProvider.notifier).select(3),
            icon: const Icon(Icons.devices_rounded),
          ),
        ],
      ),
      body: conn.isConnected
          ? _buildConnected(context, conn, services)
          : _buildOffline(context, ref, conn, services),
    );
  }

  // ---------------------------------------------------------------------------
  // Disconnected state with offline files
  // ---------------------------------------------------------------------------

  Widget _buildOffline(
    BuildContext context,
    WidgetRef ref,
    ConnectionState conn,
    AppServices services,
  ) {
    final computer = conn.computer;
    final connecting = conn.phase == ConnectionPhase.connecting;
    final downloads = services.downloads;
    if (connecting) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SizedBox(height: 40),
          const Center(child: ZeniqLogo(size: 60)),
          const SizedBox(height: 24),
          Center(
            child: Text(
              'Connecting to ${computer?.name ?? 'your computer'}...',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 18),
          const ZeniqSkeletonList(rows: 4),
        ],
      );
    }

    final String title;
    final String hintCode;
    if (conn.needsPairing) {
      title = 'Pairing needed';
      hintCode = ZeniqErrorCode.deviceRevoked;
    } else if (conn.phase == ConnectionPhase.reconnecting) {
      title = 'Reconnecting to ${computer?.name ?? 'computer'}';
      hintCode = ZeniqErrorCode.network;
    } else if (conn.phase == ConnectionPhase.idle && conn.error == null) {
      title = 'Disconnected';
      hintCode = ZeniqErrorCode.serverUnavailable;
    } else {
      title = 'Cannot reach ${computer?.name ?? 'your computer'}';
      hintCode = conn.errorCode ?? ZeniqErrorCode.network;
    }

    return RefreshIndicator(
      onRefresh: () async => ref.read(connectionProvider.notifier).reconnect(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          ZeniqErrorState(
            title: title,
            message:
                conn.error ??
                'Connect to ${computer?.name ?? 'your computer'} to browse its files again. Your offline files stay available.',
            hint: conn.needsPairing
                ? 'Scan a new QR code from the computer: Connection > Pair new device.'
                : recoveryHintFor(hintCode),
            retryLabel: conn.needsPairing ? 'Pair again' : 'Reconnect now',
            onRetry: () {
              if (conn.needsPairing) {
                startQrPairing(context, ref);
              } else if (computer == null) {
                ref.read(navProvider.notifier).select(3);
              } else {
                ref.read(connectionProvider.notifier).reconnect();
              }
            },
          ),
          if (conn.phase == ConnectionPhase.reconnecting)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBanner(
                icon: Icons.autorenew_rounded,
                color: ZeniqColors.warning,
                message:
                    'Trying to reconnect automatically when the computer is reachable.',
                actionLabel: 'Stop',
                onAction: () =>
                    ref.read(connectionProvider.notifier).disconnect(),
              ),
            ),
          const SizedBox(height: 8),
          SectionHeader(
            title: 'Available offline',
            subtitle: 'These downloaded files open without the computer.',
            trailing: ListenableBuilder(
              listenable: downloads,
              builder: (context, _) => StatusPill(
                label:
                    '${downloads.offline.length} · ${formatBytes(downloads.offlineBytes)}',
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                dense: true,
              ),
            ),
          ),
          const SizedBox(height: 10),
          ListenableBuilder(
            listenable: downloads,
            builder: (context, _) => OfflineList(
              tasks: downloads.offline.take(6).toList(),
              computer: computer,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Connected dashboard
  // ---------------------------------------------------------------------------

  Widget _buildConnected(
    BuildContext context,
    ConnectionState conn,
    AppServices services,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final computer = conn.computer!;
    final client = conn.client!;
    final info = conn.info!;
    final folder = _folder;
    final downloads = services.downloads;
    final uploads = services.uploads;
    final favourites = services
        .favourites()
        .where((k) => k.startsWith('${computer.serverId}:'))
        .map((k) => k.substring(computer.serverId.length + 1))
        .toList();
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, 8, isWide ? 28 : 16, 36),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBanner(
                icon: Icons.error_outline_rounded,
                color: scheme.error,
                message: _error!,
                actionLabel: 'Retry',
                onAction: () => _load(),
              ),
            ),
          _HeaderCard(conn: conn, folder: folder),
          const SizedBox(height: 12),
          _SearchBar(
            onTap: () => ref.read(navProvider.notifier).openFiles(search: ''),
          ),
          const SizedBox(height: 14),
          _StatsGrid(folder: folder, downloads: downloads, uploads: uploads),
          if (MediaQuery.sizeOf(context).width >= 900)
            const SizedBox.shrink()
          else
            const SizedBox(height: 4),
          ListenableBuilder(
            listenable: Listenable.merge([downloads, uploads]),
            builder: (context, _) {
              final activeDownloads = downloads.tasks
                  .where(
                    (t) =>
                        t.status == DownloadStatus.running ||
                        t.status == DownloadStatus.queued ||
                        t.status == DownloadStatus.paused ||
                        t.status == DownloadStatus.failed,
                  )
                  .take(4)
                  .toList();
              final activeUploads = uploads.tasks
                  .where((t) => t.isActive || t.status == UploadStatus.failed)
                  .take(4)
                  .toList();
              if (activeDownloads.isEmpty && activeUploads.isEmpty) {
                return const SizedBox.shrink();
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 18),
                  SectionHeader(
                    title: 'Current transfers',
                    trailing: TextButton(
                      onPressed: () => ref.read(navProvider.notifier).select(2),
                      child: const Text('See all'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final t in activeDownloads)
                    _DownloadRow(task: t, client: client, computer: computer),
                  for (final t in activeUploads) _UploadRow(task: t),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          SectionHeader(
            title: 'Recent files',
            subtitle: 'Newest changes in ${info.sharedFolderName}',
            trailing: TextButton(
              onPressed: () => ref.read(navProvider.notifier).openFiles(),
              child: const Text('Browse all'),
            ),
          ),
          const SizedBox(height: 8),
          if (_loading && folder == null)
            const ZeniqSkeletonList(rows: 4)
          else if (_error != null && _recent.isEmpty)
            const SizedBox.shrink()
          else if (_recent.isEmpty)
            const ZeniqEmptyState(
              compact: true,
              icon: Icons.folder_open_rounded,
              title: 'No files yet',
              message:
                  'Files added to the shared folder on the computer appear here.',
            )
          else
            for (final entry in _recent)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _RecentRow(
                  entry: entry,
                  client: client,
                  computer: computer,
                  canDownload:
                      info.permissions?.allows(DevicePermission.download) ??
                      false,
                  downloads: downloads,
                ),
              ),
          if (favourites.isNotEmpty) ...[
            const SizedBox(height: 18),
            const SectionHeader(title: 'Favourite files'),
            const SizedBox(height: 8),
            for (final path in favourites.take(6))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ZeniqCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  onTap: () => ref
                      .read(navProvider.notifier)
                      .openFiles(path: parentOf(path)),
                  child: Row(
                    children: [
                      FileTypeAvatar(
                        kind: FileTypes.kindFor(basenameOf(path)),
                        size: 40,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              basenameOf(path),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              path,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove from favourites',
                        icon: const Icon(
                          Icons.star_rounded,
                          color: ZeniqColors.warning,
                        ),
                        onPressed: () async {
                          await services.toggleFavourite(
                            computer.serverId,
                            path,
                          );
                          setState(() {});
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 18),
          SectionHeader(
            title: 'Downloaded files',
            subtitle: 'Saved on this phone for offline access.',
            trailing: TextButton(
              onPressed: () => ref.read(navProvider.notifier).select(2),
              child: const Text('Downloads'),
            ),
          ),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: downloads,
            builder: (context, _) => OfflineList(
              tasks: downloads.offline.take(5).toList(),
              computer: computer,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderCard extends ConsumerWidget {
  const _HeaderCard({required this.conn, required this.folder});

  final ConnectionState conn;
  final FolderInfo? folder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final computer = conn.computer!;
    final info = conn.info!;
    final live = conn.liveConnected;
    return ZeniqCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InitialsAvatar(
                name: computer.name,
                icon: Icons.computer_rounded,
                size: 48,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      computer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${computer.host}:${computer.port}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Connection options',
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (value) async {
                  final controller = ref.read(connectionProvider.notifier);
                  if (value == 'refresh') {
                    await controller.refreshInfo();
                  } else if (value == 'devices') {
                    ref.read(navProvider.notifier).select(3);
                  } else if (value == 'disconnect') {
                    await controller.disconnect();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'refresh', child: Text('Refresh')),
                  PopupMenuItem(value: 'devices', child: Text('Manage device')),
                  PopupMenuItem(value: 'disconnect', child: Text('Disconnect')),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.folder_rounded,
                  size: 20,
                  color: Color(0xFFF5B942),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Shared folder',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        info.sharedFolderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ],
                  ),
                ),
                if (folder != null && !folder!.available)
                  const StatusPill(
                    label: 'Unavailable',
                    color: ZeniqColors.danger,
                    dense: true,
                  )
                else
                  Icon(
                    Icons.sync_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            live
                ? 'Changes on the computer appear here automatically.'
                : 'Live updates are reconnecting. Pull down to refresh.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: scheme.outline),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Search files and folders',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({
    required this.folder,
    required this.downloads,
    required this.uploads,
  });

  final FolderInfo? folder;
  final DownloadManager downloads;
  final UploadManager uploads;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([downloads, uploads]),
      builder: (context, _) {
        final active = downloads.activeCount + uploads.activeCount;
        final speed = downloads.totalSpeed + uploads.totalSpeed;
        final items = <_StatItem>[
          _StatItem(
            icon: Icons.insert_drive_file_outlined,
            label: 'Available files',
            value: folder == null ? '--' : '${folder!.fileCount}',
          ),
          _StatItem(
            icon: Icons.sd_storage_outlined,
            label: 'Folder size',
            value: folder == null ? '--' : formatBytes(folder!.totalSize),
          ),
          _StatItem(
            icon: Icons.swap_vert_rounded,
            label: 'Active transfers',
            value: '$active',
          ),
          _StatItem(
            icon: Icons.speed_rounded,
            label: 'Transfer speed',
            value: active == 0 ? '--' : speedLabel(speed),
          ),
        ];
        final width = MediaQuery.sizeOf(context).width;
        final columns = width >= 760 ? 4 : 2;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 54 + MediaQuery.textScalerOf(context).scale(48),
          ),
          itemBuilder: (context, i) {
            final item = items[i];
            final scheme = Theme.of(context).colorScheme;
            return ZeniqCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(item.icon, size: 17, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      item.value,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _StatItem {
  const _StatItem({
    required this.icon,
    required this.label,
    required this.value,
  });
  final IconData icon;
  final String label;
  final String value;
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({
    required this.entry,
    required this.client,
    required this.computer,
    required this.canDownload,
    required this.downloads,
  });

  final FileEntry entry;
  final ZeniqClient client;
  final TrustedComputer computer;
  final bool canDownload;
  final DownloadManager downloads;

  @override
  Widget build(BuildContext context) {
    final canPreview = FileTypes.previewKindFor(entry.name) != PreviewKind.none;
    return ZeniqCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      onTap: () {
        if (canPreview) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PreviewScreen(
                entry: entry,
                client: client,
                computer: computer,
              ),
            ),
          );
        } else {
          showSnack(
            context,
            'Preview is not available for this file type. Download it to open with another app.',
          );
        }
      },
      child: Row(
        children: [
          if (FileTypes.supportsThumbnail(entry.name))
            RemoteThumbnail(client: client, entry: entry, size: 42)
          else
            FileTypeAvatar(kind: entry.kind, size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatBytes(entry.size)} · ${shortDate(entry.modified)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (canDownload)
            IconButton(
              tooltip: 'Download',
              icon: const Icon(Icons.download_rounded, size: 21),
              onPressed: () async {
                try {
                  await downloads.start(computer, entry, client: client);
                  if (context.mounted) {
                    showSnack(context, 'Download started: ${entry.name}');
                  }
                } on ZeniqException catch (e) {
                  if (context.mounted) {
                    showSnack(context, e.message, error: true);
                  }
                }
              },
            ),
        ],
      ),
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({
    required this.task,
    required this.client,
    required this.computer,
  });

  final DownloadTask task;
  final ZeniqClient client;
  final TrustedComputer computer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final downloads = ProviderScope.containerOf(
      context,
    ).read(appServicesProvider).downloads;
    String detail;
    switch (task.status) {
      case DownloadStatus.running:
        detail =
            '${speedLabel(task.speedBytesPerSecond)} · ${formatDuration(task.etaSeconds)} left · ${formatBytes(task.receivedBytes)} of ${formatBytes(task.totalBytes)}';
      case DownloadStatus.paused:
        detail = task.error ?? 'Paused at ${formatPercent(task.progress)}';
      case DownloadStatus.failed:
        detail = task.error ?? 'Download failed';
      default:
        detail = 'Waiting...';
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ZeniqCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FileTypeAvatar(kind: FileTypes.kindFor(task.name), size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    task.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (task.status == DownloadStatus.running)
                  IconButton(
                    tooltip: 'Pause',
                    icon: const Icon(Icons.pause_rounded),
                    onPressed: () => downloads.pause(task.id),
                  )
                else
                  IconButton(
                    tooltip: 'Resume',
                    icon: const Icon(Icons.play_arrow_rounded),
                    onPressed: () => downloads.resume(task.id, client: client),
                  ),
                IconButton(
                  tooltip: 'Cancel',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => downloads.cancel(task.id),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ZeniqProgressBar(
              value: task.progress,
              color: task.status == DownloadStatus.failed ? scheme.error : null,
            ),
            const SizedBox(height: 6),
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: task.status == DownloadStatus.failed
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UploadRow extends StatelessWidget {
  const _UploadRow({required this.task});
  final UploadTask task;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final uploads = ProviderScope.containerOf(
      context,
    ).read(appServicesProvider).uploads;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ZeniqCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.upload_rounded, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${task.name} → ${parentOf(task.remotePath).isEmpty ? 'shared folder' : parentOf(task.remotePath)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (task.isActive)
                  IconButton(
                    tooltip: 'Cancel upload',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => uploads.cancel(task.id),
                  )
                else
                  IconButton(
                    tooltip: 'Dismiss',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => uploads.dismiss(task.id),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ZeniqProgressBar(
              value: task.progress,
              color: task.status == UploadStatus.failed ? scheme.error : null,
            ),
            const SizedBox(height: 6),
            Text(
              task.error ??
                  'Uploading ${formatBytes(task.sent)} of ${formatBytes(task.size)}'
                      '${task.speedBytesPerSecond > 0 ? ' · ${speedLabel(task.speedBytesPerSecond)}' : ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: task.status == UploadStatus.failed
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
