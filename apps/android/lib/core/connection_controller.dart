import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zeniq_device_discovery/device_discovery.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'app_services.dart';
import 'models.dart';
import 'providers.dart';

enum ConnectionPhase { idle, connecting, connected, reconnecting, error }

const Object _keep = Object();

class ConnectionState {
  const ConnectionState({
    this.phase = ConnectionPhase.idle,
    this.computer,
    this.computers = const [],
    this.info,
    this.client,
    this.error,
    this.errorCode,
    this.pairing = false,
    this.liveConnected = false,
    this.needsPairing = false,
    this.lastFolderNotice,
  });

  final ConnectionPhase phase;

  /// The computer that is being connected to.
  final TrustedComputer? computer;

  /// All computers saved on this phone.
  final List<TrustedComputer> computers;
  final ServerInfo? info;
  final ZeniqClient? client;
  final String? error;
  final String? errorCode;

  /// True while a pairing request is waiting for approval on the computer.
  final bool pairing;
  final bool liveConnected;

  /// True when the device token is gone and pairing must be repeated.
  final bool needsPairing;
  final FolderChangeNotice? lastFolderNotice;

  bool get isConnected =>
      phase == ConnectionPhase.connected &&
      info != null &&
      client != null &&
      computer != null;
  bool get hasComputer => computer != null;

  ConnectionState copyWith({
    ConnectionPhase? phase,
    Object? computer = _keep,
    List<TrustedComputer>? computers,
    Object? info = _keep,
    Object? client = _keep,
    Object? error = _keep,
    Object? errorCode = _keep,
    bool? pairing,
    bool? liveConnected,
    bool? needsPairing,
    Object? lastFolderNotice = _keep,
  }) {
    return ConnectionState(
      phase: phase ?? this.phase,
      computer: identical(computer, _keep)
          ? this.computer
          : computer as TrustedComputer?,
      computers: computers ?? this.computers,
      info: identical(info, _keep) ? this.info : info as ServerInfo?,
      client: identical(client, _keep) ? this.client : client as ZeniqClient?,
      error: identical(error, _keep) ? this.error : error as String?,
      errorCode: identical(errorCode, _keep)
          ? this.errorCode
          : errorCode as String?,
      pairing: pairing ?? this.pairing,
      liveConnected: liveConnected ?? this.liveConnected,
      needsPairing: needsPairing ?? this.needsPairing,
      lastFolderNotice: identical(lastFolderNotice, _keep)
          ? this.lastFolderNotice
          : lastFolderNotice as FolderChangeNotice?,
    );
  }
}

/// Identity returned by a manual connection probe, shown to the user before
/// the pairing code is sent.
class ManualProbe {
  const ManualProbe({
    required this.host,
    required this.port,
    required this.serverId,
    required this.name,
    required this.fingerprint,
  });

  final String host;
  final int port;
  final String serverId;
  final String name;
  final String fingerprint;
}

final connectionProvider =
    NotifierProvider<ConnectionController, ConnectionState>(
      ConnectionController.new,
    );

/// Owns the connection to the paired computer: pairing, automatic
/// reconnection with exponential backoff, live updates and revocation.
class ConnectionController extends Notifier<ConnectionState> {
  static const MethodChannel _native = MethodChannel('zeniq/native');

  late AppServices _services;
  Timer? _retryTimer;
  ZeniqEventConnection? _events;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _userDisconnected = false;
  int _retryAttempt = 0;
  bool _bootstrapped = false;
  bool _pairingCancelled = false;
  bool _disposed = false;

  @override
  ConnectionState build() {
    _services = ref.watch(appServicesProvider);
    ref.onDispose(() {
      _disposed = true;
      _retryTimer?.cancel();
      _events?.close();
      _connectivitySub?.cancel();
      state.client?.close();
    });
    Future<void>.microtask(_bootstrap);
    return ConnectionState(computers: _services.trusted.list());
  }

  Future<void> _bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    _services.downloads.clientProvider = () => state.client;
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      if (_disposed || _userDisconnected) return;
      if (state.computer == null) return;
      if (state.phase == ConnectionPhase.connected && state.liveConnected) {
        return;
      }
      if (!_services.settings.autoReconnect) return;
      final online = results.any((r) => r != ConnectivityResult.none);
      if (!online) return;
      _retryTimer?.cancel();
      _retryAttempt = 0;
      unawaited(_attemptConnect());
    });

    final computers = _services.trusted.list();
    state = state.copyWith(computers: computers);
    final lastId = _services.trusted.lastComputerId;
    TrustedComputer? target;
    for (final c in computers) {
      if (c.serverId == lastId) target = c;
    }
    target ??= computers.isNotEmpty ? computers.first : null;
    if (target != null && _services.settings.autoReconnect) {
      unawaited(connectTo(target, silent: true));
    }
  }

  void refreshComputers() {
    state = state.copyWith(computers: _services.trusted.list());
  }

  bool _isNetworkError(String? code) =>
      code == ZeniqErrorCode.network ||
      code == ZeniqErrorCode.serverUnavailable ||
      code == ZeniqErrorCode.timeout;

  Future<DiscoveredComputer?> _discover({
    String? serverId,
    String? fingerprint,
    Duration timeout = const Duration(milliseconds: 2600),
  }) async {
    try {
      await _native.invokeMethod('acquireMulticastLock');
    } catch (_) {
      // Not available on every platform; discovery still tries.
    }
    try {
      final found = await DiscoveryService().discover(
        timeout: timeout,
        excludeDeviceId: serverId,
      );
      for (final c in found) {
        if (serverId != null && c.deviceId != serverId) continue;
        if (fingerprint != null &&
            c.fingerprint.toLowerCase() != fingerprint.toLowerCase()) {
          continue;
        }
        if (c.bestAddress != null) return c;
      }
    } catch (_) {
      // Discovery is best effort.
    } finally {
      try {
        await _native.invokeMethod('releaseMulticastLock');
      } catch (_) {}
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Connecting
  // ---------------------------------------------------------------------------

  Future<void> connectTo(
    TrustedComputer computer, {
    bool silent = false,
  }) async {
    _userDisconnected = false;
    _retryAttempt = 0;
    _retryTimer?.cancel();
    state = state.copyWith(
      computer: computer,
      phase: ConnectionPhase.connecting,
      error: null,
      errorCode: null,
      needsPairing: false,
      lastFolderNotice: null,
    );
    await _services.trusted.setLastComputer(computer.serverId);
    await _attemptConnect();
  }

  /// Reconnects to the last computer, or the first saved one.
  Future<void> reconnect() async {
    var target = state.computer;
    if (target == null) {
      final all = _services.trusted.list();
      if (all.isNotEmpty) target = all.first;
    }
    if (target != null) await connectTo(target);
  }

  Future<void> _attemptConnect() async {
    final computer = state.computer;
    if (computer == null || _userDisconnected) return;
    final token = await _services.trusted.tokenFor(computer.serverId);
    if (token == null || token.isEmpty) {
      state = state.copyWith(
        phase: ConnectionPhase.error,
        error:
            'This device is not paired with ${computer.name} any more. Pair it again.',
        errorCode: ZeniqErrorCode.unauthorized,
        needsPairing: true,
        client: null,
        liveConnected: false,
      );
      return;
    }

    var target = computer;
    ZeniqClient? client = ZeniqClient(
      host: target.host,
      port: target.port,
      fingerprint: target.fingerprint,
      token: token,
    );
    try {
      ServerInfo info;
      try {
        info = await client.verify();
      } on ZeniqException catch (e) {
        if (!_isNetworkError(e.code)) rethrow;
        // The computer may have a new IP address. Rediscover it by identity
        // and fingerprint; never trust a different certificate.
        final found = await _discover(
          serverId: target.serverId,
          fingerprint: target.fingerprint,
        );
        if (found?.bestAddress == null) rethrow;
        target = target.copyWith(host: found!.bestAddress, port: found.port);
        await _services.trusted.update(target);
        client.close();
        client = ZeniqClient(
          host: target.host,
          port: target.port,
          fingerprint: target.fingerprint,
          token: token,
        );
        info = await client.verify();
      }

      if (_disposed || _userDisconnected) {
        client.close();
        return;
      }
      final previous = state.client;
      if (previous != null && !identical(previous, client)) previous.close();
      _retryAttempt = 0;
      _retryTimer?.cancel();
      state = state.copyWith(
        phase: ConnectionPhase.connected,
        computer: target,
        info: info,
        client: client,
        error: null,
        errorCode: null,
        needsPairing: false,
        liveConnected: false,
      );
      await _services.trusted.touch(
        target.serverId,
        host: target.host,
        port: target.port,
        folder: info.sharedFolderName,
        name: info.name,
      );
      state = state.copyWith(computers: _services.trusted.list());
      _startEvents(client, target);
      ref.read(liveRevisionProvider.notifier).bump();
    } on ZeniqException catch (e) {
      client?.close();
      await _handleFailure(e, target);
    } catch (_) {
      client?.close();
      await _handleFailure(
        ZeniqException(
          ZeniqErrorCode.network,
          'Cannot reach the computer. Check that ZENIQ Drive is sharing and both devices are on the same network.',
          statusCode: 0,
        ),
        target,
      );
    }
  }

  Future<void> _handleFailure(
    ZeniqException e,
    TrustedComputer computer,
  ) async {
    if (_disposed) return;
    if (e.code == ZeniqErrorCode.unauthorized ||
        e.code == ZeniqErrorCode.deviceRevoked) {
      await _events?.close();
      _events = null;
      _retryTimer?.cancel();
      final previous = state.client;
      await _services.trusted.remove(computer.serverId);
      state = state.copyWith(
        phase: ConnectionPhase.error,
        client: null,
        liveConnected: false,
        needsPairing: true,
        errorCode: e.code,
        error: e.code == ZeniqErrorCode.deviceRevoked
            ? 'This device was revoked on ${computer.name}. Pair it again to get access.'
            : 'This device is no longer paired with ${computer.name}. Pair it again.',
        computers: _services.trusted.list(),
      );
      previous?.close();
      return;
    }
    if (e.code == ZeniqErrorCode.certificateMismatch) {
      await _events?.close();
      _events = null;
      _retryTimer?.cancel();
      state = state.copyWith(
        phase: ConnectionPhase.error,
        client: null,
        liveConnected: false,
        errorCode: e.code,
        error:
            'The computer at this address has a different identity than the saved one. Automatic connection was stopped for your safety.',
      );
      return;
    }
    // Network problem: show reconnecting and retry with exponential backoff.
    state = state.copyWith(
      phase: ConnectionPhase.reconnecting,
      error: e.message,
      errorCode: e.code,
      liveConnected: false,
    );
    if (_userDisconnected || !_services.settings.autoReconnect) {
      state = state.copyWith(phase: ConnectionPhase.error);
      return;
    }
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_disposed || _userDisconnected) return;
    if (!_services.settings.autoReconnect) return;
    _retryAttempt++;
    final seconds = [2, 4, 8, 16, 30][(_retryAttempt - 1).clamp(0, 4)];
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(seconds: seconds), () {
      if (!_disposed && !_userDisconnected) unawaited(_attemptConnect());
    });
  }

  // ---------------------------------------------------------------------------
  // Live events
  // ---------------------------------------------------------------------------

  void _startEvents(ZeniqClient client, TrustedComputer computer) {
    unawaited(_events?.close());
    final events = client.createEventConnection(
      onEvent: (event) => _onEvent(event, computer),
      onState: (s) {
        if (_disposed) return;
        switch (s) {
          case ZeniqEventConnectionState.connected:
            // Wait for hello before marking the connection healthy.
            break;
          case ZeniqEventConnectionState.reconnecting:
          case ZeniqEventConnectionState.connecting:
            if (state.phase == ConnectionPhase.connected) {
              state = state.copyWith(
                phase: ConnectionPhase.reconnecting,
                liveConnected: false,
                error: 'Connection interrupted. Reconnecting...',
                errorCode: ZeniqErrorCode.network,
              );
            }
            break;
          case ZeniqEventConnectionState.disconnected:
          case ZeniqEventConnectionState.unauthorized:
            break;
        }
      },
      onError: (e) => _onEventError(e, computer),
    );
    _events = events;
    events.start();
  }

  void _onEvent(Map<String, dynamic> event, TrustedComputer computer) {
    if (_disposed) return;
    final type = event['type'];
    if (type == ZeniqProtocol.wsHello) {
      final server = event['server'];
      final info = server is Map
          ? ServerInfo.fromJson(Map<String, dynamic>.from(server))
          : state.info;
      final previousFolder = state.info?.sharedFolderName;
      _retryTimer?.cancel();
      _retryAttempt = 0;
      state = state.copyWith(
        phase: ConnectionPhase.connected,
        info: info,
        liveConnected: true,
        error: null,
        errorCode: null,
      );
      if (info != null) {
        if (previousFolder != null && previousFolder != info.sharedFolderName) {
          ref.read(liveRevisionProvider.notifier).bump();
        }
        unawaited(
          _services.trusted.touch(
            computer.serverId,
            folder: info.sharedFolderName,
            name: info.name,
          ),
        );
      }
      ref.read(liveRevisionProvider.notifier).bump();
    } else if (type == ZeniqProtocol.wsFileChanges) {
      ref.read(liveRevisionProvider.notifier).bump();
    } else if (type == ZeniqProtocol.wsFolderChanged) {
      final raw = event['notice'];
      if (raw is Map) {
        final notice = FolderChangeNotice.fromJson(
          Map<String, dynamic>.from(raw),
        );
        final current = state.info;
        if (current != null) {
          state = state.copyWith(
            info: ServerInfo(
              serverId: current.serverId,
              name: current.name,
              platform: current.platform,
              fingerprint: current.fingerprint,
              apiVersion: current.apiVersion,
              serverVersion: current.serverVersion,
              sharedFolderName: notice.folderName,
              uploadsEnabled: current.uploadsEnabled,
              pairedDeviceId: current.pairedDeviceId,
              permissions: current.permissions,
              revision: notice.revision,
            ),
          );
        }
        state = state.copyWith(lastFolderNotice: notice);
        unawaited(
          _services.trusted.touch(computer.serverId, folder: notice.folderName),
        );
        ref.read(liveRevisionProvider.notifier).bump();
      }
    } else if (type == ZeniqProtocol.wsRevoked) {
      final message =
          (event['message'] as String?) ??
          'This device was revoked by the computer owner.';
      unawaited(_handleRevoked(computer, message));
    }
  }

  void _onEventError(ZeniqException e, TrustedComputer computer) {
    if (_disposed) return;
    if (e.code == ZeniqErrorCode.unauthorized ||
        e.code == ZeniqErrorCode.deviceRevoked) {
      unawaited(_handleRevoked(computer, e.message));
      return;
    }
    if (e.code == ZeniqErrorCode.certificateMismatch) {
      unawaited(_handleFailure(e, computer));
    }
  }

  Future<void> _handleRevoked(TrustedComputer computer, String message) async {
    await _events?.close();
    _events = null;
    _retryTimer?.cancel();
    final previous = state.client;
    await _services.trusted.remove(computer.serverId);
    state = state.copyWith(
      phase: ConnectionPhase.error,
      client: null,
      liveConnected: false,
      needsPairing: true,
      errorCode: ZeniqErrorCode.deviceRevoked,
      error: message,
      computers: _services.trusted.list(),
    );
    previous?.close();
  }

  void clearFolderNotice() {
    state = state.copyWith(lastFolderNotice: null);
  }

  Future<void> refreshInfo() async {
    final client = state.client;
    if (client == null || state.phase != ConnectionPhase.connected) return;
    try {
      final info = await client.verify();
      if (_disposed) return;
      state = state.copyWith(info: info);
    } on ZeniqException catch (e) {
      if (!_isNetworkError(e.code)) {
        await _handleFailure(e, state.computer ?? _dummyComputer);
      }
    }
  }

  TrustedComputer get _dummyComputer => const TrustedComputer(
    serverId: '',
    name: 'Computer',
    host: '',
    port: 0,
    fingerprint: '',
  );

  // ---------------------------------------------------------------------------
  // Disconnecting and forgetting
  // ---------------------------------------------------------------------------

  Future<void> disconnect() async {
    _userDisconnected = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    await _events?.close();
    _events = null;
    final client = state.client;
    for (final task in _services.downloads.active) {
      _services.downloads.pause(task.id);
    }
    state = state.copyWith(
      phase: ConnectionPhase.idle,
      client: null,
      liveConnected: false,
      error: null,
      errorCode: null,
      lastFolderNotice: null,
    );
    client?.close();
  }

  Future<void> forget(TrustedComputer computer) async {
    final isCurrent = state.computer?.serverId == computer.serverId;
    if (isCurrent) await disconnect();
    await _services.trusted.remove(computer.serverId);
    if (_services.trusted.lastComputerId == computer.serverId) {
      await _services.trusted.setLastComputer(null);
    }
    state = state.copyWith(
      computers: _services.trusted.list(),
      computer: isCurrent ? null : state.computer,
      info: isCurrent ? null : state.info,
      needsPairing: isCurrent ? false : state.needsPairing,
      error: isCurrent ? null : state.error,
      errorCode: isCurrent ? null : state.errorCode,
    );
  }

  Future<void> forgetAll() async {
    await disconnect();
    await _services.trusted.removeAll();
    await _services.trusted.setLastComputer(null);
    state = state.copyWith(
      computers: const [],
      computer: null,
      info: null,
      needsPairing: false,
      error: null,
      errorCode: null,
    );
  }

  // ---------------------------------------------------------------------------
  // Pairing
  // ---------------------------------------------------------------------------

  void cancelPairing() {
    _pairingCancelled = true;
  }

  /// Pairs with a scanned QR code. Returns null on success, or a message.
  Future<String?> pairWithQr(
    String raw, {
    required String deviceName,
    required String deviceType,
  }) {
    final payload = PairingPayload.tryDecode(raw);
    if (payload == null) {
      return Future.value(
        'This is not a valid ZENIQ Drive QR code. Create a new code on the computer and scan again.',
      );
    }
    return _pair(
      host: payload.host,
      port: payload.port,
      fingerprint: payload.fingerprint,
      secret: payload.secret,
      expectedServerId: payload.deviceId,
      serverNameHint: payload.serverName,
      deviceName: deviceName,
      deviceType: deviceType,
    );
  }

  /// Fetches the identity of a manually entered computer so the user can
  /// confirm the fingerprint before the pairing code is sent.
  Future<ManualProbe> probeManual({
    required String host,
    required int port,
  }) async {
    final identity = await ZeniqClient.probeIdentity(host, port);
    return ManualProbe(
      host: host,
      port: port,
      serverId: identity.serverId,
      name: identity.name,
      fingerprint: identity.fingerprint,
    );
  }

  Future<String?> pairManual({
    required ManualProbe target,
    required String code,
    required String deviceName,
    required String deviceType,
  }) {
    return _pair(
      host: target.host,
      port: target.port,
      fingerprint: target.fingerprint,
      code: code,
      expectedServerId: target.serverId,
      serverNameHint: target.name,
      deviceName: deviceName,
      deviceType: deviceType,
    );
  }

  Future<String?> _pair({
    required String host,
    required int port,
    required String fingerprint,
    String? secret,
    String? code,
    String? expectedServerId,
    String? serverNameHint,
    required String deviceName,
    required String deviceType,
  }) async {
    _pairingCancelled = false;
    state = state.copyWith(pairing: true, error: null, errorCode: null);
    ZeniqClient? client;
    try {
      var targetHost = host;
      var targetPort = port;
      client = ZeniqClient(
        host: targetHost,
        port: targetPort,
        fingerprint: fingerprint,
      );
      try {
        await client.info();
      } on ZeniqException catch (e) {
        if (_isNetworkError(e.code) && expectedServerId != null) {
          // The QR code may hold the LAN address while the phone is on
          // Tailscale, or the address may have changed. Rediscover by
          // identity and fingerprint.
          final found = await _discover(
            serverId: expectedServerId,
            fingerprint: fingerprint,
          );
          if (found?.bestAddress == null) rethrow;
          targetHost = found!.bestAddress!;
          targetPort = found.port;
          client.close();
          client = ZeniqClient(
            host: targetHost,
            port: targetPort,
            fingerprint: fingerprint,
          );
          await client.info();
        } else {
          rethrow;
        }
      }

      final start = await client.requestPairing(
        secret: secret,
        code: code,
        deviceName: deviceName,
        deviceType: deviceType,
        platform: 'android',
      );
      final deadline = start.expiresAt.isAfter(DateTime.now())
          ? start.expiresAt
          : DateTime.now().add(const Duration(minutes: 3));
      var attempt = 0;
      while (DateTime.now().isBefore(deadline) && !_pairingCancelled) {
        await Future<void>.delayed(
          Duration(milliseconds: attempt == 0 ? 400 : 1000),
        );
        attempt++;
        if (_pairingCancelled) break;
        PairRequestPoll poll;
        try {
          poll = await client!.pollPairing(start.requestId, start.pollKey);
        } on ZeniqException catch (e) {
          if (_isNetworkError(e.code)) continue;
          rethrow;
        }
        if (poll.state == PairRequestState.approved && poll.grant != null) {
          final grant = poll.grant!;
          if (expectedServerId != null && grant.serverId != expectedServerId) {
            return 'The computer identity does not match the pairing code.';
          }
          final computer = TrustedComputer(
            serverId: grant.serverId,
            name: grant.serverName.isNotEmpty
                ? grant.serverName
                : (serverNameHint ?? 'Computer'),
            host: targetHost,
            port: targetPort,
            fingerprint: grant.fingerprint,
            lastConnectedAt: DateTime.now(),
            lastFolder: grant.sharedFolderName,
          );
          await _services.trusted.save(computer, grant.token);
          client.close();
          client = null;
          state = state.copyWith(computers: _services.trusted.list());
          unawaited(connectTo(computer));
          return null;
        }
        if (poll.state == PairRequestState.rejected) {
          return 'The computer owner rejected the request.';
        }
        if (poll.state == PairRequestState.expired) {
          return 'The pairing request expired. Create a new QR code on the computer and try again.';
        }
      }
      if (_pairingCancelled) return 'Pairing was cancelled.';
      return 'The computer did not answer in time. Check that both devices are on the same network and try again.';
    } on ZeniqException catch (e) {
      return e.message;
    } catch (_) {
      return 'Pairing failed. Check the connection and try again.';
    } finally {
      client?.close();
      if (!_disposed) state = state.copyWith(pairing: false);
    }
  }
}

/// Formats a fingerprint in groups of four characters for display.
String formatFingerprint(String fingerprint) {
  final upper = fingerprint.toUpperCase();
  final buffer = StringBuffer();
  for (var i = 0; i < upper.length; i += 4) {
    if (i > 0) buffer.write(' ');
    buffer.write(
      upper.substring(i, i + 4 > upper.length ? upper.length : i + 4),
    );
  }
  return buffer.toString();
}
