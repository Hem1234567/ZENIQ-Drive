import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../core/providers.dart';
import 'about_screen.dart';
import 'connection_screen.dart';
import 'dashboard_screen.dart';
import 'devices_screen.dart';
import 'folder_screen.dart';
import 'logs_screen.dart';
import 'settings_screen.dart';
import 'transfers_screen.dart';

class _NavItem {
  const _NavItem(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _items = <_NavItem>[
  _NavItem('Dashboard', Icons.dashboard_outlined),
  _NavItem('Shared Folder', Icons.folder_outlined),
  _NavItem('Connected Devices', Icons.devices_outlined),
  _NavItem('File Transfers', Icons.swap_vert_rounded),
  _NavItem('Connection', Icons.qr_code_2_rounded),
  _NavItem('Activity Logs', Icons.receipt_long_outlined),
  _NavItem('Settings', Icons.settings_outlined),
  _NavItem('About', Icons.info_outline_rounded),
];

const _pages = <Widget>[
  DashboardPage(),
  FolderPage(),
  DevicesPage(),
  TransfersPage(),
  ConnectionPage(),
  LogsPage(),
  SettingsPage(),
  AboutPage(),
];

/// Main window: sidebar navigation and the selected page.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WindowListener {
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() {
    final controller = ref.read(appControllerProvider);
    if (controller.settings.closeToTray) {
      windowManager.hide();
      windowManager.setSkipTaskbar(true);
    } else {
      exit(0);
    }
  }

  @override
  void onWindowMinimize() {
    final controller = ref.read(appControllerProvider);
    if (controller.settings.minimizeToTray) {
      windowManager.hide();
    }
  }

  @override
  void onWindowRestore() {
    windowManager.setSkipTaskbar(false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final index = ref.watch(selectedPageProvider);
    return Scaffold(
      body: Row(
        children: [
          Container(
            width: 232,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              border: Border(right: BorderSide(color: scheme.outline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 24, 20, 18),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ZeniqLogo(size: 40, showWordmark: true),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: _items.length,
                    itemBuilder: (context, i) {
                      final selected = i == index;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: _SidebarItem(
                          item: _items[i],
                          selected: selected,
                          onTap: () =>
                              ref.read(selectedPageProvider.notifier).select(i),
                        ),
                      );
                    },
                  ),
                ),
                _SidebarFooter(),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(index: index, children: _pages),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? scheme.onSurface : scheme.onSurfaceVariant;
    return Material(
      color: selected ? scheme.surfaceContainerHighest : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(item.icon, size: 19, color: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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

class _SidebarFooter extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ControllerBuilder(
      builder: (context, controller) {
        final on = controller.sharing;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(height: 1, color: scheme.outline),
              const SizedBox(height: 14),
              StatusPill(
                label: on
                    ? 'Sharing on port ${controller.server?.boundPort ?? controller.settings.port}'
                    : controller.starting
                    ? 'Starting sharing...'
                    : 'Sharing is off',
                color: on
                    ? ZeniqColors.online
                    : controller.starting
                    ? ZeniqColors.warning
                    : ZeniqColors.offline,
              ),
              const SizedBox(height: 8),
              Text(
                'v1.0.0',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        );
      },
    );
  }
}
