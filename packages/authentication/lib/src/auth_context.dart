import 'package:zeniq_shared_core/shared_core.dart';

/// The authenticated identity behind one HTTP or WebSocket request.
class AuthContext {
  const AuthContext({required this.device, required this.tokenId});

  final PairedDevice device;

  /// First 12 characters of the token hash, for log correlation only.
  final String tokenId;
}
