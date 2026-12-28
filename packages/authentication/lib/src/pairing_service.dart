import 'dart:async';

import 'package:zeniq_shared_core/shared_core.dart';

import 'device_store.dart';
import 'secure_random.dart';
import 'token_service.dart';

/// Active pairing session created when the owner clicks "Pair new device".
class PairingSession {
  PairingSession({
    required this.secret,
    required this.code,
    required this.createdAt,
    required this.expiresAt,
  });

  final String secret;
  final String code;
  final DateTime createdAt;
  final DateTime expiresAt;

  /// A session is single use: after one device submits it, it is consumed.
  bool consumed = false;

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);
}

/// Internal state of one pairing request.
class _PairState {
  _PairState({
    required this.request,
    required this.pollKey,
    required this.expiresAt,
  });

  final PendingPairRequest request;
  final String pollKey;
  final DateTime expiresAt;
  PairRequestState state = PairRequestState.pending;
  PairGrant? grant;
}

/// Implements the short-lived QR/secret pairing flow.
///
/// 1. The Windows app calls [createSession] and renders the QR payload.
/// 2. The Android app calls [submitRequest] with the secret or the 6 digit code.
/// 3. The owner calls [approve] or [reject] in the Windows app.
/// 4. The Android app polls [poll] and receives a device token once approved.
class PairingService {
  PairingService({
    required DeviceStore store,
    TokenService? tokenService,
    SecureRandom? random,
    DateTime Function()? now,
    this.sessionTtl = const Duration(seconds: ZeniqProtocol.pairingTtlSeconds),
    this.requestTtl = const Duration(
      seconds: ZeniqProtocol.pairingRequestTtlSeconds,
    ),
  }) : _store = store,
       _tokens = tokenService ?? TokenService(store, random: random),
       _random = random ?? SecureRandom(),
       _now = now ?? DateTime.now;

  final DeviceStore _store;
  final TokenService _tokens;
  final SecureRandom _random;
  final DateTime Function() _now;
  final Duration sessionTtl;
  final Duration requestTtl;

  PairingSession? _session;
  final Map<String, _PairState> _requests = {};
  final StreamController<PendingPairRequest> _requestEvents =
      StreamController.broadcast();

  /// Emits a request whenever a device asks to pair.
  Stream<PendingPairRequest> get onRequest => _requestEvents.stream;

  DateTime get now => _now();

  /// The current pairing session, if it is still valid and unused.
  PairingSession? get activeSession {
    final s = _session;
    if (s == null) return null;
    if (s.consumed || s.isExpired(_now())) return null;
    return s;
  }

  /// Creates a new pairing session, replacing any previous one.
  PairingSession createSession() {
    expireOld();
    final created = _now();
    final session = PairingSession(
      secret: _random.token(32),
      code: _random.sixDigitCode(),
      createdAt: created,
      expiresAt: created.add(sessionTtl),
    );
    _session = session;
    return session;
  }

  /// Cancels the active pairing session (QR window closed).
  void cancelSession() {
    _session = null;
  }

  /// True when [secret] or [code] matches the active session.
  bool matchesActiveSession({String? secret, String? code}) {
    final s = activeSession;
    if (s == null) return false;
    if (secret != null && secret.isNotEmpty) {
      return constantTimeStringEquals(secret, s.secret);
    }
    if (code != null && code.isNotEmpty) {
      return constantTimeStringEquals(code, s.code);
    }
    return false;
  }

  /// Registers a pairing request from a device. The caller must already have
  /// passed rate limiting. Throws [ZeniqException] when the secret is invalid
  /// or expired. Returns the request id and the private polling key.
  ({String requestId, String pollKey, DateTime expiresAt}) submitRequest({
    String? secret,
    String? code,
    required String deviceName,
    required String deviceType,
    required String platform,
    required String ipAddress,
  }) {
    expireOld();
    final session = _session;
    if (session == null || session.isExpired(_now())) {
      throw ZeniqException(
        ZeniqErrorCode.pairingExpired,
        'This pairing code has expired. Create a new one on the computer.',
        statusCode: 410,
      );
    }
    final bool matches;
    if (secret != null && secret.isNotEmpty) {
      matches = constantTimeStringEquals(secret, session.secret);
    } else if (code != null && code.isNotEmpty) {
      matches = constantTimeStringEquals(code, session.code);
    } else {
      matches = false;
    }
    if (!matches) {
      throw ZeniqException(
        ZeniqErrorCode.pairingInvalid,
        'The pairing code is not valid.',
        statusCode: 403,
      );
    }
    if (session.consumed) {
      throw ZeniqException(
        ZeniqErrorCode.pairingInvalid,
        'This pairing code was already used.',
        statusCode: 403,
      );
    }
    session.consumed = true;

    final requestId = _random.hex(16);
    final pollKey = _random.token(24);
    final requested = _now();
    final expires = requested.add(requestTtl);
    final pending = PendingPairRequest(
      id: requestId,
      deviceName: _cleanName(deviceName),
      deviceType: _cleanType(deviceType),
      platform: _cleanPlatform(platform),
      ipAddress: ipAddress,
      requestedAt: requested,
      expiresAt: expires,
    );
    _requests[requestId] = _PairState(
      request: pending,
      pollKey: pollKey,
      expiresAt: expires,
    );
    _requestEvents.add(pending);
    return (requestId: requestId, pollKey: pollKey, expiresAt: expires);
  }

  /// Pending requests for the Windows UI, newest first.
  List<PendingPairRequest> pendingRequests() {
    expireOld();
    final list = _requests.values
        .where((s) => s.state == PairRequestState.pending)
        .map((s) => s.request)
        .toList();
    list.sort((a, b) => b.requestedAt.compareTo(a.requestedAt));
    return list;
  }

  PendingPairRequest? requestById(String requestId) =>
      _requests[requestId]?.request;

  /// Approves a pending request and issues the device token.
  Future<PairGrant> approve(
    String requestId, {
    String? deviceId,
    PermissionSet? permissions,
  }) async {
    expireOld();
    final state = _requests[requestId];
    if (state == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Pairing request not found.',
        statusCode: 404,
      );
    }
    if (state.state != PairRequestState.pending) {
      throw ZeniqException(
        ZeniqErrorCode.conflict,
        'This pairing request is no longer pending.',
        statusCode: 409,
      );
    }
    final id = deviceId ?? _random.hex(16);
    final granted = permissions ?? PermissionSet.readOnly;
    final issued = await _tokens.issue(id);
    final request = state.request;
    final device = PairedDevice(
      id: id,
      name: request.deviceName,
      deviceType: request.deviceType,
      platform: request.platform,
      ipAddress: request.ipAddress,
      pairedAt: _now(),
      permissions: granted,
      connected: false,
    );
    await _store.upsert(DeviceRecord(device: device, tokenHash: issued.hash));
    state.state = PairRequestState.approved;
    state.grant = PairGrant(
      deviceId: id,
      token: issued.token,
      serverId: '',
      serverName: '',
      fingerprint: '',
      sharedFolderName: '',
      permissions: granted,
    );
    return state.grant!;
  }

  /// Rejects a pending request.
  void reject(String requestId) {
    final state = _requests[requestId];
    if (state == null) {
      throw ZeniqException(
        ZeniqErrorCode.notFound,
        'Pairing request not found.',
        statusCode: 404,
      );
    }
    if (state.state == PairRequestState.pending) {
      state.state = PairRequestState.rejected;
    }
  }

  /// Returns the state of a request. [pollKey] must match the key that was
  /// returned by [submitRequest]. The grant is completed with server details
  /// provided by [enrichGrant].
  PairRequestPoll poll(
    String requestId,
    String pollKey, {
    PairGrant Function(PairGrant grant)? enrichGrant,
  }) {
    expireOld();
    final state = _requests[requestId];
    if (state == null) {
      return const PairRequestPoll(
        state: PairRequestState.expired,
        message: 'Pairing request not found.',
      );
    }
    if (!constantTimeStringEquals(state.pollKey, pollKey)) {
      throw ZeniqException(
        ZeniqErrorCode.forbidden,
        'Pairing request key is not valid.',
        statusCode: 403,
      );
    }
    switch (state.state) {
      case PairRequestState.pending:
        return const PairRequestPoll(state: PairRequestState.pending);
      case PairRequestState.rejected:
        return const PairRequestPoll(
          state: PairRequestState.rejected,
          message: 'The computer owner rejected the request.',
        );
      case PairRequestState.approved:
        final grant = state.grant;
        if (grant == null) {
          return const PairRequestPoll(state: PairRequestState.expired);
        }
        return PairRequestPoll(
          state: PairRequestState.approved,
          grant: enrichGrant == null ? grant : enrichGrant(grant),
        );
      case PairRequestState.expired:
        return const PairRequestPoll(state: PairRequestState.expired);
    }
  }

  /// Marks pending requests as expired and removes old finished requests.
  void expireOld() {
    final current = _now();
    for (final state in _requests.values) {
      if (state.state == PairRequestState.pending &&
          !current.isBefore(state.expiresAt)) {
        state.state = PairRequestState.expired;
      }
    }
    _requests.removeWhere(
      (_, s) =>
          s.state != PairRequestState.pending &&
          current.difference(s.expiresAt) > const Duration(minutes: 10),
    );
    final session = _session;
    if (session != null && (session.consumed || session.isExpired(current))) {
      _session = null;
    }
  }

  Future<void> dispose() async {
    await _requestEvents.close();
  }

  static String _cleanName(String value) {
    final cleaned = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
    if (cleaned.isEmpty) return 'Android device';
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  static String _cleanType(String value) {
    const allowed = {'phone', 'tablet', 'computer'};
    return allowed.contains(value) ? value : 'phone';
  }

  static String _cleanPlatform(String value) {
    const allowed = {'android', 'windows', 'linux', 'macos', 'ios', 'other'};
    return allowed.contains(value) ? value : 'other';
  }
}
