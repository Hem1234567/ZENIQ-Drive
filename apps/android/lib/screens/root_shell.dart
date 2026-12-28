import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import '../core/connection_controller.dart';
import '../core/providers.dart';
import '../widgets/common.dart';
import 'devices_screen.dart';
import 'downloads_screen.dart';
import 'files_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';

/// Bottom navigation shell: Home, Files, Downloads, Devices, Settings.
class RootShell extends ConsumerWidget {
  const RootShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(navProvider);

    ref.listen<FolderChangeNotice?>(
      connectionProvider.select((s) => s.lastFolderNotice),
      (previous, next) {
        if (next != null) {
          showSnack(
            context,
            next.available
                ? 'Shared folder changed to "${next.folderName}".'
                : 'The shared folder is not available on the computer.',
            error: !next.available,
          );
          ref.read(connectionProvider.notifier).clearFolderNotice();
        }
      },
    );

    ref.listen<String?>(
      connectionProvider.select((s) => s.needsPairing ? s.error : null),
      (previous, next) {
        if (next != null && previous != next) {
          showSnack(context, next, error: true);
        }
      },
    );

    return Scaffold(
      body: IndexedStack(
        index: nav.index.clamp(0, 4),
        children: const [
          HomeScreen(),
          FilesScreen(),
          DownloadsScreen(),
          DevicesScreen(),
          SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: nav.index.clamp(0, 4),
        onDestinationSelected: (i) => ref.read(navProvider.notifier).select(i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder_rounded),
            label: 'Files',
          ),
          NavigationDestination(
            icon: Icon(Icons.download_outlined),
            selectedIcon: Icon(Icons.download_rounded),
            label: 'Downloads',
          ),
          NavigationDestination(
            icon: Icon(Icons.devices_outlined),
            selectedIcon: Icon(Icons.devices_rounded),
            label: 'Devices',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
