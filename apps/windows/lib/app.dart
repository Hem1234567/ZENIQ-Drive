import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import 'core/app_controller.dart';
import 'core/providers.dart';
import 'screens/shell_screen.dart';

/// Root widget of the Windows app.
class ZeniqApp extends ConsumerWidget {
  const ZeniqApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return MaterialApp(
          title: ZeniqProtocol.appName,
          debugShowCheckedModeBanner: false,
          theme: ZeniqTheme.light(),
          darkTheme: ZeniqTheme.dark(),
          themeMode: ZeniqTheme.modeFromName(controller.settings.themeMode),
          home: const AppShell(),
        );
      },
    );
  }
}

/// Convenience builder that rebuilds when the controller notifies.
class ControllerBuilder extends ConsumerWidget {
  const ControllerBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, AppController controller) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => builder(context, controller),
    );
  }
}
