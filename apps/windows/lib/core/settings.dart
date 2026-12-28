/// Persistent settings of the Windows app.
class WindowsSettings {
  const WindowsSettings({
    this.serverName = 'ZENIQ Drive',
    this.folderPath = '',
    this.port = 47821,
    this.uploadsEnabled = false,
    this.maxUploadMb = 2048,
    this.themeMode = 'system',
    this.startWithWindows = false,
    this.closeToTray = true,
    this.minimizeToTray = false,
    this.startSharingOnLaunch = true,
  });

  /// Name shown on Android devices.
  final String serverName;

  /// Absolute path of the shared folder.
  final String folderPath;

  final int port;

  /// When false, Android devices cannot upload files.
  final bool uploadsEnabled;

  /// Largest accepted upload in megabytes.
  final int maxUploadMb;

  /// system, light or dark.
  final String themeMode;

  final bool startWithWindows;
  final bool closeToTray;
  final bool minimizeToTray;
  final bool startSharingOnLaunch;

  WindowsSettings copyWith({
    String? serverName,
    String? folderPath,
    int? port,
    bool? uploadsEnabled,
    int? maxUploadMb,
    String? themeMode,
    bool? startWithWindows,
    bool? closeToTray,
    bool? minimizeToTray,
    bool? startSharingOnLaunch,
  }) {
    return WindowsSettings(
      serverName: serverName ?? this.serverName,
      folderPath: folderPath ?? this.folderPath,
      port: port ?? this.port,
      uploadsEnabled: uploadsEnabled ?? this.uploadsEnabled,
      maxUploadMb: maxUploadMb ?? this.maxUploadMb,
      themeMode: themeMode ?? this.themeMode,
      startWithWindows: startWithWindows ?? this.startWithWindows,
      closeToTray: closeToTray ?? this.closeToTray,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      startSharingOnLaunch: startSharingOnLaunch ?? this.startSharingOnLaunch,
    );
  }
}
