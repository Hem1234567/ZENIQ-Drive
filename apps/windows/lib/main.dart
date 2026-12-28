import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/app_controller.dart';
import 'core/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  const options = WindowOptions(
    size: Size(1180, 760),
    minimumSize: Size(960, 640),
    center: true,
    title: 'ZENIQ Drive',
    titleBarStyle: TitleBarStyle.normal,
    backgroundColor: Colors.black,
  );

  final controller = AppController();
  await controller.initialize();

  await windowManager.setPreventClose(true);
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  // Initialize the tray in the background; a tray failure must not block the
  // app window.
  unawaited(_setupTray());

  runApp(
    ProviderScope(
      overrides: [appControllerProvider.overrideWithValue(controller)],
      child: const ZeniqApp(),
    ),
  );
}

Future<void> _setupTray() async {
  try {
    await trayManager.setIcon('assets/tray_icon.ico');
    await trayManager.setToolTip('ZENIQ Drive');
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'show', label: 'Open ZENIQ Drive'),
          MenuItem.separator(),
          MenuItem(key: 'exit', label: 'Quit'),
        ],
      ),
    );
    trayManager.addListener(_TrayHandler());
  } catch (_) {
    // Some Windows sessions do not allow a tray icon. The app still works.
  }
}

class _TrayHandler with TrayListener {
  @override
  void onTrayIconMouseDown() {
    _showWindow();
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        _showWindow();
      case 'exit':
        exit(0);
    }
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }
}
