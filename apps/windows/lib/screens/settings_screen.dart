import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_shared_ui/shared_ui.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../core/providers.dart';
import '../widgets/common.dart';

/// App settings: name, port, uploads, theme, tray and startup.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final TextEditingController _nameController;
  late final TextEditingController _portController;
  late final TextEditingController _maxUploadController;
  String? _formError;

  @override
  void initState() {
    super.initState();
    final c = ref.read(appControllerProvider);
    _nameController = TextEditingController(text: c.settings.serverName);
    _portController = TextEditingController(text: '${c.settings.port}');
    _maxUploadController = TextEditingController(
      text: '${c.settings.maxUploadMb}',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _portController.dispose();
    _maxUploadController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ControllerBuilder(
      builder: (context, c) {
        final scheme = Theme.of(context).colorScheme;
        final s = c.settings;
        return PageBody(
          children: [
            const PageHeader(
              title: 'Settings',
              subtitle: 'Computer settings, access control and app behavior.',
            ),
            const SizedBox(height: 18),
            const SectionHeader(title: 'Computer'),
            const SizedBox(height: 10),
            ZeniqCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _nameController,
                          maxLength: 40,
                          decoration: const InputDecoration(
                            labelText: 'Computer name',
                            helperText: 'Shown on Android devices. Use a name you recognize.',
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      SizedBox(
                        width: 150,
                        child: TextField(
                          controller: _portController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          maxLength: 5,
                          decoration: const InputDecoration(
                            labelText: 'Port',
                            helperText: '1024 to 65535',
                            counterText: '',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      FilledButton(
                        onPressed: c.busy
                            ? null
                            : () => _saveComputer(context, c),
                        child: const Text('Save computer settings'),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'A new port restarts sharing. Paired devices keep their access.',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                  if (_formError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _formError!,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.error),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 22),
            const SectionHeader(title: 'File access from Android'),
            const SizedBox(height: 10),
            ZeniqCard(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('Allow uploads from Android'),
                    subtitle: const Text(
                      'Off by default. A device can upload only when it also has the Upload permission.',
                    ),
                    value: s.uploadsEnabled,
                    onChanged: (v) =>
                        c.updateSettings(s.copyWith(uploadsEnabled: v)),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Largest upload',
                                style: Theme.of(context).textTheme.bodyLarge,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'In megabytes. Applies after sharing starts again.',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: _maxUploadController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            maxLength: 6,
                            decoration: const InputDecoration(
                              suffixText: 'MB',
                              counterText: '',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () => _saveUploadLimit(context, c),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const SectionHeader(title: 'Look'),
            const SizedBox(height: 10),
            ZeniqCard(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Theme',
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Pure black in dark mode, pure white in light mode.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'system',
                        label: Text('System'),
                        icon: Icon(Icons.brightness_auto_rounded, size: 17),
                      ),
                      ButtonSegment(
                        value: 'light',
                        label: Text('Light'),
                        icon: Icon(Icons.light_mode_outlined, size: 17),
                      ),
                      ButtonSegment(
                        value: 'dark',
                        label: Text('Dark'),
                        icon: Icon(Icons.dark_mode_outlined, size: 17),
                      ),
                    ],
                    selected: {s.themeMode},
                    onSelectionChanged: (value) =>
                        c.updateSettings(s.copyWith(themeMode: value.first)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const SectionHeader(title: 'Windows behavior'),
            const SizedBox(height: 10),
            ZeniqCard(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('Start with Windows'),
                    subtitle: const Text(
                      'Opens ZENIQ Drive when you sign in. Optional.',
                    ),
                    value: s.startWithWindows,
                    onChanged: (v) =>
                        c.updateSettings(s.copyWith(startWithWindows: v)),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Start sharing on launch'),
                    subtitle: const Text(
                      'Share the same folder as soon as the app opens.',
                    ),
                    value: s.startSharingOnLaunch,
                    onChanged: (v) =>
                        c.updateSettings(s.copyWith(startSharingOnLaunch: v)),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Close to tray'),
                    subtitle: const Text(
                      'When off, closing the window quits the app and stops sharing.',
                    ),
                    value: s.closeToTray,
                    onChanged: (v) =>
                        c.updateSettings(s.copyWith(closeToTray: v)),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Minimize to tray'),
                    subtitle: const Text(
                      'Hide the window from the taskbar when you minimize it.',
                    ),
                    value: s.minimizeToTray,
                    onChanged: (v) =>
                        c.updateSettings(s.copyWith(minimizeToTray: v)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const SectionHeader(title: 'Data'),
            const SizedBox(height: 10),
            ZeniqCard(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'App data',
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Settings, paired devices, activity logs and the certificate are kept in the app data folder.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  OutlinedButton.icon(
                    onPressed: c.openDataFolder,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('Open data folder'),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _saveComputer(BuildContext context, AppController c) async {
    final name = _nameController.text.trim();
    final port = int.tryParse(_portController.text.trim());
    String? error;
    if (name.isEmpty) {
      error = 'Enter a computer name.';
    } else if (name.length > 40) {
      error = 'The computer name can have at most 40 characters.';
    } else if (port == null || port < 1024 || port > 65535) {
      error = 'The port must be a number from 1024 to 65535.';
    }
    setState(() => _formError = error);
    if (error != null) return;
    final result = await c.updateSettings(
      c.settings.copyWith(serverName: name, port: port),
    );
    if (!context.mounted) return;
    if (result != null) {
      showAppSnack(context, result, error: true);
    } else {
      showAppSnack(context, 'Computer settings saved.');
    }
  }

  Future<void> _saveUploadLimit(BuildContext context, AppController c) async {
    final mb = int.tryParse(_maxUploadController.text.trim());
    if (mb == null || mb < 1 || mb > 102400) {
      showAppSnack(context, 'Enter a size from 1 to 102400 MB.', error: true);
      return;
    }
    final result = await c.updateSettings(c.settings.copyWith(maxUploadMb: mb));
    if (!context.mounted) return;
    if (result != null) {
      showAppSnack(context, result, error: true);
    } else {
      showAppSnack(
        context,
        'Upload limit saved. Stop and start sharing to apply it.',
      );
    }
  }
}
