import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import 'core/connection_controller.dart';
import 'core/providers.dart';
import 'screens/root_shell.dart';
import 'screens/welcome_screen.dart';

class ZeniqApp extends ConsumerWidget {
  const ZeniqApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    return MaterialApp(
      title: ZeniqProtocol.appName,
      debugShowCheckedModeBanner: false,
      theme: ZeniqTheme.light(),
      darkTheme: ZeniqTheme.dark(),
      themeMode: ZeniqTheme.modeFromName(settings.themeMode),
      home: const AppGate(),
    );
  }
}

/// Shows the welcome screen until a computer is saved or being paired.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conn = ref.watch(connectionProvider);
    final hasSaved = conn.computers.isNotEmpty;
    final hasActiveTarget =
        conn.computer != null &&
        (conn.phase == ConnectionPhase.connecting ||
            conn.phase == ConnectionPhase.connected ||
            conn.phase == ConnectionPhase.reconnecting ||
            conn.needsPairing);
    if (!hasSaved && !hasActiveTarget && !conn.pairing) {
      return const WelcomeScreen();
    }
    return const RootShell();
  }
}
