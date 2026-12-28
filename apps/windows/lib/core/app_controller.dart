import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:zeniq_authentication/authentication.dart';
import 'package:zeniq_device_discovery/device_discovery.dart';
import 'package:zeniq_file_management/file_management.dart';
import 'package:zeniq_file_transfer/file_transfer.dart';
import 'package:zeniq_local_store/local_store.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'settings.dart';

/// Folder statistics shown on the dashboard.
class FolderStats {
  const FolderStats({
    required this.files,
    required this.folders,
    required this.totalBytes,
  });

  final int files;
  final int folders;
  final int totalBytes;
}

/// Owns every service of the Windows app and keeps the UI in sync.
class AppController extends ChangeNotifier {
  AppController();

  ZeniqDatabase? _db;
  Directory? dataDir;
  TlsIdentity? identity;
  FileManagementService? files;
  TransferManager? transfers;
  DownloadService? downloads;
  UploadService? uploads;
  TokenService? tokens;
  PairingService? pairing;
  ApiServer? server;
  MdnsAdvertiser? advertiser;

  String serverId = '';
  String adminSecret = '';
  WindowsSettings settings = const WindowsSettings();

  bool initialized = false;
  bool sharing = false;
  bool starting = false;
  String? serverError;
  bool busy = false;
  String? firewallMessage;

  List<PairedDevice> devices = const [];
  List<PendingPairRequest> pending = const [];
  List<ActivityLogEntry> logs = const [];
  List<TransferSnapshot> activeTransfers = const [];
  List<TransferSnapshot> transferHistory = const [];
  List<String> addresses = const [];
  List<NetworkEndpoint> endpoints = const [];
  bool hasTailscale = false;
  FolderStats stats = const FolderStats(files: 0, folders: 0, totalBytes: 0);

  /// Last nearby discovery result, or null before the first check.
  List<DiscoveredComputer>? nearbyResults;

  void notifyNearbyChanged() => _notify();

  PairingPayload? _pairingPayload;

  /// The QR payload of the current pairing window, or null when it is closed
  /// or expired. A session is single use.
  PairingPayload? get activePairingPayload {
    final payload = _pairingPayload;
    final s = pairing?.activeSession;
    if (payload == null || s == null || s.secret != payload.secret) {
      return null;
    }
    return payload;
  }

  bool get isPairingActive => activePairingPayload != null;

  StreamSubscription<void>? _devicesSub;
  StreamSubscription<PendingPairRequest>? _requestSub;
  StreamSubscription<TransferSnapshot>? _transferSub;
  StreamSubscription<FileChangeEvent>? _fileSub;

  Timer? _logTimer;
  Timer? _refreshTimer;
  Timer? _statsTimer;
  bool _disposed = false;
  bool _transfersDirty = false;

  // ---------------------------------------------------------------------------
  // Startup
  // ---------------------------------------------------------------------------

  Future<void> initialize() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'ZENIQ Drive'));
    await dir.create(recursive: true);
    dataDir = dir;

    final db = ZeniqDatabase.open(p.join(dir.path, 'zeniq.db'));
    _db = db;

    var loaded = WindowsSettings(
      serverName: _read('serverName') ?? _defaultName(),
      folderPath: _read('folderPath') ?? '',
      port: int.tryParse(_read('port') ?? '') ?? ZeniqProtocol.defaultPort,
      uploadsEnabled: _read('uploadsEnabled') == 'true',
      maxUploadMb: int.tryParse(_read('maxUploadMb') ?? '') ?? 2048,
      themeMode: _read('themeMode') ?? 'system',
      startWithWindows: _read('startWithWindows') == 'true',
      closeToTray: (_read('closeToTray') ?? 'true') == 'true',
      minimizeToTray: _read('minimizeToTray') == 'true',
      startSharingOnLaunch: (_read('startSharingOnLaunch') ?? 'true') == 'true',
    );
    if (loaded.folderPath.isEmpty) {
      final docs =
          Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          dir.path;
      loaded = loaded.copyWith(
        folderPath: p.join(docs, 'Documents', 'ZENIQ Drive'),
      );
      db.setSetting('folderPath', loaded.folderPath);
    }
    settings = loaded;

    serverId = _read('serverId') ?? SecureRandom().hex(16);
    db.setSetting('serverId', serverId);
    adminSecret = SecureRandom().token(32);

    try {
      await Directory(settings.folderPath).create(recursive: true);
    } catch (_) {
      // The folder can be on a drive that is not connected now. Sharing
      // starts and reports the folder as not available.
    }

    endpoints = await NetworkEndpoints.list();
    addresses = [
      for (final e in endpoints)
        if (!e.isLoopback && !NetworkEndpoints.isLinkLocal(e.address))
          e.address,
    ];
    hasTailscale = endpoints.any((e) => e.isTailscale);

    identity = await TlsIdentity.loadOrCreate(
      p.join(dir.path, 'identity'),
      commonName: settings.serverName,
      dnsNames: const ['localhost', 'zeniq-drive.local'],
      ipAddresses: ['127.0.0.1', ...addresses],
    );

    final fm = FileManagementService(
      rootPath: settings.folderPath,
      onIndexPersist: (entries) => _db?.replaceIndex(entries),
    );
    files = fm;
    final tm = TransferManager();
    transfers = tm;
    downloads = DownloadService(files: fm, transfers: tm);
    uploads = UploadService(
      files: fm,
      transfers: tm,
      maxUploadBytes: settings.maxUploadMb * 1024 * 1024,
    );
    tokens = TokenService(db);
    pairing = PairingService(store: db, tokenService: tokens!);

    server = ApiServer(
      files: fm,
      transfers: tm,
      downloads: downloads!,
      uploads: uploads!,
      pairing: pairing!,
      devices: db,
      tokens: tokens!,
      identity: identity!,
      serverId: serverId,
      serverName: () => settings.serverName,
      uploadsEnabled: () => settings.uploadsEnabled,
      adminSecret: adminSecret,
      port: settings.port,
      onLog: _log,
    );

    _devicesSub = server!.onDevicesChanged.listen((_) => _scheduleRefresh());
    _requestSub = pairing!.onRequest.listen((_) {
      refreshPending();
      _scheduleRefresh();
      _log('info', 'A device asks to pair.');
    });
    _transferSub = tm.events.listen((t) {
      _db?.saveTransfer(t);
      _transfersDirty = true;
      _scheduleRefresh();
    });
    _fileSub = fm.changes.listen((_) => _scheduleStats());

    logs = db.logs(limit: 300);
    transferHistory = db.recentTransfers(limit: 60);
    initialized = true;
    notifyListeners();

    if (settings.startSharingOnLaunch) {
      await startSharing();
    } else {
      await refreshDevices();
    }
  }

  String _defaultName() {
    final host = Platform.localHostname.trim();
    return host.isEmpty ? 'ZENIQ Drive' : host;
  }

  String? _read(String key) => _db?.getSetting(key);

  // ---------------------------------------------------------------------------
  // Sharing lifecycle
  // ---------------------------------------------------------------------------

  Future<void> startSharing() async {
    final s = server;
    final fm = files;
    if (s == null || fm == null || starting) return;
    starting = true;
    serverError = null;
    notifyListeners();
    try {
      if (!fm.isRunning) await fm.start();
      await s.start(port: settings.port);
      sharing = true;
      await _startAdvertiser();
      _log('info', 'Sharing started. Folder: ${fm.folderName}.');
      refreshStats();
      await refreshDevices();
    } on ZeniqException catch (e) {
      serverError = e.message;
      fm.stop();
      _log('error', 'Sharing did not start. Error code: ${e.code}.');
    } catch (e) {
      serverError =
          'Sharing could not start. Check the shared folder and the port.';
      fm.stop();
      _log('error', 'Sharing did not start: $e');
    } finally {
      starting = false;
      _notify();
    }
  }

  Future<void> stopSharing() async {
    final adv = advertiser;
    advertiser = null;
    await adv?.stop();
    pairing?.cancelSession();
    _pairingPayload = null;
    await server?.stop();
    files?.stop();
    sharing = false;
    serverError = null;
    _log('info', 'Sharing stopped.');
    await refreshDevices();
    _notify();
  }

  Future<void> restartSharing() async {
    await stopSharing();
    await startSharing();
  }

  Future<void> _startAdvertiser() async {
    final id = identity;
    final s = server;
    if (id == null || s == null || !sharing) return;
    final local = await NetworkEndpoints.localAddresses();
    final config = MdnsServiceConfig(
      name: settings.serverName,
      deviceId: serverId,
      port: s.boundPort,
      fingerprint: id.fingerprint,
      addresses: local,
    );
    if (advertiser == null) {
      final adv = MdnsAdvertiser(
        config: config,
        onLog: (m) => _log('warning', m),
      );
      advertiser = adv;
      await adv.start();
    } else {
      advertiser!.update(config);
    }
  }

  // ---------------------------------------------------------------------------
  // Folder
  // ---------------------------------------------------------------------------

  /// Safety assessment for a candidate folder, used before switching.
  FolderSafety assessFolder(String path) => FolderSafetyAssessor.assess(path);

  /// Switches the shared folder. Pairings are kept. Returns an error message
  /// or null on success.
  Future<String?> changeFolder(String path) async {
    final fm = files;
    if (fm == null) return 'The file service is not ready.';
    final safety = FolderSafetyAssessor.assess(path);
    if (safety.isBlocked) return safety.reason;
    try {
      await fm.switchFolder(path);
    } on ZeniqException catch (e) {
      return e.message;
    } catch (_) {
      return 'The folder could not be opened. Check that it exists.';
    }
    settings = settings.copyWith(folderPath: path);
    _db?.setSetting('folderPath', path);
    _log('info', 'Shared folder changed to: ${fm.folderName}');
    refreshStats();
    await refreshDevices();
    _notify();
    return null;
  }

  void refreshStats() {
    final fm = files;
    if (fm == null) return;
    final s = fm.index.stats();
    stats = FolderStats(
      files: s.files,
      folders: s.folders,
      totalBytes: s.totalBytes,
    );
    _notify();
  }

  void _scheduleStats() {
    if (_statsTimer?.isActive ?? false) return;
    _statsTimer = Timer(const Duration(milliseconds: 500), () {
      _statsTimer = null;
      refreshStats();
    });
  }

  // ---------------------------------------------------------------------------
  // Pairing
  // ---------------------------------------------------------------------------

  /// Opens a new short-lived pairing window and builds the QR payload.
  Future<void> startPairingSession() async {
    final s = server;
    final id = identity;
    if (!sharing || s == null || id == null || pairing == null) return;
    final session = pairing!.createSession();
    final preferred = await NetworkEndpoints.preferred();
    final host = preferred?.address ?? '127.0.0.1';
    _pairingPayload = PairingPayload(
      deviceId: serverId,
      host: host,
      port: s.boundPort,
      fingerprint: id.fingerprint,
      secret: session.secret,
      code: session.code,
      serverName: settings.serverName,
    );
    refreshPending();
    _notify();
  }

  /// Closes the current pairing window. Pending requests are not approved.
  void cancelPairingSession() {
    pairing?.cancelSession();
    _pairingPayload = null;
    _notify();
  }

  void refreshPending() {
    pending = server?.pendingPairingRequests() ?? const [];
    _notify();
  }

  Future<void> approvePending(String requestId) async {
    try {
      await server?.approvePairing(
        requestId,
        permissions: PermissionSet.readOnly,
      );
    } on ZeniqException catch (e) {
      _log('error', 'Pairing approve failed: ${e.code}.');
    } catch (e) {
      _log('error', 'Pairing approve failed: $e');
    }
    refreshPending();
    await refreshDevices();
  }

  void rejectPending(String requestId) {
    server?.rejectPairing(requestId);
    refreshPending();
  }

  // ---------------------------------------------------------------------------
  // Devices
  // ---------------------------------------------------------------------------

  Future<void> refreshDevices() async {
    final s = server;
    if (s == null) return;
    try {
      devices = await s.listDevices();
    } catch (e) {
      _log('warning', 'Device list could not be loaded: $e');
    }
    pending = s.pendingPairingRequests();
    _notify();
  }

  Future<void> renameDevice(PairedDevice device, String name) async {
    try {
      await server?.renameDevice(device.id, name);
      _log('info', 'Device renamed: ${device.name}');
    } on ZeniqException catch (e) {
      _log('error', 'Rename failed: ${e.message}');
    }
    await refreshDevices();
  }

  Future<void> updatePermissions(
    PairedDevice device,
    PermissionSet permissions,
  ) async {
    try {
      await server?.updateDevicePermissions(device.id, permissions);
      _log('info', 'Permissions changed for ${device.name}.');
    } on ZeniqException catch (e) {
      _log('error', 'Permission change failed: ${e.message}');
    }
    await refreshDevices();
  }

  /// Ends the live connection of a device. Its pairing stays valid.
  Future<void> disconnectDevice(PairedDevice device) async {
    await server?.disconnectDevice(device.id);
    _log('info', 'Device disconnected: ${device.name}');
    await refreshDevices();
  }

  Future<void> revokeDevice(PairedDevice device) async {
    await server?.revokeDevice(device.id);
    _log('info', 'Device revoked: ${device.name}');
    await refreshDevices();
  }

  Future<void> restoreDevice(PairedDevice device) async {
    await server?.restoreDevice(device.id);
    _log('info', 'Device access restored: ${device.name}');
    await refreshDevices();
  }

  Future<void> removeDevice(PairedDevice device) async {
    await server?.revokeDevice(device.id, remove: true);
    _log('info', 'Device removed: ${device.name}');
    await refreshDevices();
  }

  Future<void> removeAllDevices() async {
    await server?.removeAllDevices();
    _log('info', 'All paired devices removed.');
    await refreshDevices();
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  Future<String?> updateSettings(WindowsSettings next) async {
    final prev = settings;
    settings = next;
    _db?.setSetting('serverName', next.serverName);
    _db?.setSetting('port', '${next.port}');
    _db?.setSetting('uploadsEnabled', '${next.uploadsEnabled}');
    _db?.setSetting('maxUploadMb', '${next.maxUploadMb}');
    _db?.setSetting('themeMode', next.themeMode);
    _db?.setSetting('startWithWindows', '${next.startWithWindows}');
    _db?.setSetting('closeToTray', '${next.closeToTray}');
    _db?.setSetting('minimizeToTray', '${next.minimizeToTray}');
    _db?.setSetting('startSharingOnLaunch', '${next.startSharingOnLaunch}');

    if (prev.startWithWindows != next.startWithWindows) {
      await _applyAutoStart(next.startWithWindows);
    }

    if (prev.serverName != next.serverName) {
      _log('info', 'Computer name changed to: ${next.serverName}');
      if (sharing) await _startAdvertiser();
    }

    if (prev.port != next.port && sharing) {
      serverError = null;
      try {
        await server?.stop();
        await server!.start(port: next.port);
        _log('info', 'Sharing restarted on port ${server!.boundPort}.');
        await _startAdvertiser();
      } on ZeniqException catch (e) {
        serverError = e.message;
        sharing = false;
        files?.stop();
        _log('error', 'Port change failed: ${e.code}.');
      } catch (_) {
        serverError = 'Sharing could not start on port ${next.port}.';
        sharing = false;
        files?.stop();
        _log('error', 'Port change failed.');
      }
      await refreshDevices();
    }

    if (prev.maxUploadMb != next.maxUploadMb) {
      _log('info', 'Upload limit changed. Restart sharing to apply it.');
    }

    _notify();
    return serverError;
  }

  /// Adds or removes the per-user Windows startup entry. No admin rights are
  /// needed because only HKCU is changed.
  Future<void> _applyAutoStart(bool enabled) async {
    const key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
    try {
      if (enabled) {
        final exe = Platform.resolvedExecutable;
        await Process.run('reg', [
          'add',
          key,
          '/v',
          'ZENIQ Drive',
          '/t',
          'REG_SZ',
          '/d',
          '"$exe"',
          '/f',
        ]);
        _log('info', 'ZENIQ Drive will start with Windows.');
      } else {
        await Process.run('reg', ['delete', key, '/v', 'ZENIQ Drive', '/f']);
        _log('info', 'Start with Windows is off.');
      }
    } catch (e) {
      _log('warning', 'Start with Windows could not be changed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> openSharedFolder() async {
    final path = files?.rootPath ?? settings.folderPath;
    try {
      await Process.start('explorer', [path]);
    } catch (_) {
      // Explorer is not available in some sessions.
    }
  }

  Future<void> openDataFolder() async {
    final dir = dataDir;
    if (dir == null) return;
    try {
      await Process.start('explorer', [dir.path]);
    } catch (_) {
      // Ignore.
    }
  }

  /// Adds an inbound firewall rule for the sharing port. Windows shows an
  /// approval prompt. Only the private and domain profiles are allowed.
  Future<void> addFirewallRule() async {
    final port = server?.boundPort ?? settings.port;
    firewallMessage = null;
    final args =
        'advfirewall firewall add rule name="ZENIQ Drive (TCP $port)" '
        'dir=in action=allow protocol=TCP localport=$port '
        'profile=private,domain enable=yes';
    final script =
        'Start-Process -FilePath netsh -Verb RunAs -Wait '
        '-ArgumentList \'$args\'';
    try {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        script,
      ]);
      if (result.exitCode == 0) {
        firewallMessage = 'The firewall rule was added for private networks. If you cancelled the Windows prompt, the rule was not added.';
        _log('info', 'Firewall rule requested for TCP $port.');
      } else {
        firewallMessage = 'The firewall rule was not added. Allow ZENIQ Drive in Windows Security if Android cannot connect.';
      }
    } catch (_) {
      firewallMessage = 'The firewall rule was not added. Allow ZENIQ Drive in Windows Security if Android cannot connect.';
    }
    _notify();
  }

  Future<void> refreshNetwork() async {
    endpoints = await NetworkEndpoints.list();
    addresses = [
      for (final e in endpoints)
        if (!e.isLoopback && !NetworkEndpoints.isLinkLocal(e.address))
          e.address,
    ];
    hasTailscale = endpoints.any((e) => e.isTailscale);
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Logs and transfers
  // ---------------------------------------------------------------------------

  void _log(String level, String message) {
    final safe = message.replaceAll(
      RegExp(r'zq\.[A-Za-z0-9_.\-]+'),
      'zq.[hidden]',
    );
    _db?.addLog(level, safe);
    _logTimer ??= Timer(const Duration(milliseconds: 250), () {
      _logTimer = null;
      if (_disposed) return;
      logs = _db?.logs(limit: 300) ?? const [];
      _notify();
    });
  }

  void clearLogs() {
    _db?.clearLogs();
    logs = const [];
    _notify();
  }

  void clearTransferHistory() {
    _db?.clearTransfers();
    transferHistory = const [];
    _notify();
  }

  void _scheduleRefresh() {
    if (_refreshTimer?.isActive ?? false) return;
    _refreshTimer = Timer(const Duration(milliseconds: 150), () {
      _refreshTimer = null;
      if (_disposed) return;
      _refreshLive();
    });
  }

  void _refreshLive() {
    final tm = transfers;
    if (tm != null) {
      activeTransfers = tm.active;
      if (_transfersDirty) {
        _transfersDirty = false;
        transferHistory = _db?.recentTransfers(limit: 60) ?? const [];
      }
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _logTimer?.cancel();
    _refreshTimer?.cancel();
    _statsTimer?.cancel();
    _devicesSub?.cancel();
    _requestSub?.cancel();
    _transferSub?.cancel();
    _fileSub?.cancel();
    unawaited(_shutdown());
    super.dispose();
  }

  Future<void> _shutdown() async {
    try {
      await advertiser?.stop();
      await server?.dispose();
      await pairing?.dispose();
      files?.stop();
      await files?.dispose();
      await uploads?.dispose();
      await transfers?.dispose();
      _db?.close();
    } catch (_) {
      // Closing errors are not actionable at exit.
    }
  }
}
