import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zeniq_secure_storage/secure_storage.dart';
import 'package:zeniq_shared_core/shared_core.dart';

import 'download_manager.dart';
import 'models.dart';
import 'upload_manager.dart';

/// Stores trusted computers in preferences and their tokens in secure storage.
class TrustedStore {
  TrustedStore(this._prefs, this._secrets);

  final SharedPreferences _prefs;
  final SecretStore _secrets;
  static const String _listKey = 'trusted_computers_v1';
  static const String _tokenPrefix = 'device_token_';

  List<TrustedComputer> list() {
    final raw = _prefs.getString(_listKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final result = decoded
          .whereType<Map>()
          .map((m) => TrustedComputer.fromJson(Map<String, dynamic>.from(m)))
          .where((c) => c.serverId.isNotEmpty)
          .toList();
      result.sort(
        (a, b) => (b.lastConnectedAt ?? DateTime(0)).compareTo(
          a.lastConnectedAt ?? DateTime(0),
        ),
      );
      return result;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _writeList(List<TrustedComputer> computers) async {
    await _prefs.setString(
      _listKey,
      jsonEncode(computers.map((c) => c.toJson()).toList()),
    );
  }

  Future<String?> tokenFor(String serverId) =>
      _secrets.read('$_tokenPrefix$serverId');

  Future<void> save(TrustedComputer computer, String token) async {
    await _secrets.write('$_tokenPrefix${computer.serverId}', token);
    final all = list().where((c) => c.serverId != computer.serverId).toList()
      ..add(computer);
    await _writeList(all);
  }

  Future<void> update(TrustedComputer computer) async {
    final all = list();
    final index = all.indexWhere((c) => c.serverId == computer.serverId);
    if (index < 0) return;
    all[index] = computer;
    await _writeList(all);
  }

  Future<void> remove(String serverId) async {
    await _secrets.delete('$_tokenPrefix$serverId');
    final all = list().where((c) => c.serverId != serverId).toList();
    await _writeList(all);
  }

  Future<void> removeAll() async {
    for (final c in list()) {
      await _secrets.delete('$_tokenPrefix${c.serverId}');
    }
    await _writeList(const []);
  }

  Future<void> touch(
    String serverId, {
    String? host,
    int? port,
    String? folder,
    String? name,
  }) async {
    final all = list();
    final index = all.indexWhere((c) => c.serverId == serverId);
    if (index < 0) return;
    all[index] = all[index].copyWith(
      host: host,
      port: port,
      lastConnectedAt: DateTime.now(),
      lastFolder: folder,
      name: name,
    );
    await _writeList(all);
  }

  String? get lastComputerId => _prefs.getString('last_computer_id');
  Future<void> setLastComputer(String? id) async {
    if (id == null) {
      await _prefs.remove('last_computer_id');
    } else {
      await _prefs.setString('last_computer_id', id);
    }
  }
}

/// Shared services created once at app start.
class AppServices {
  AppServices({
    required this.prefs,
    required this.secrets,
    required this.docsDir,
    required this.cacheDir,
    required this.deviceName,
    required this.deviceType,
  }) : trusted = TrustedStore(prefs, secrets);

  final SharedPreferences prefs;
  final SecretStore secrets;
  final Directory docsDir;
  final Directory cacheDir;
  final String deviceName;

  /// phone or tablet.
  final String deviceType;
  final TrustedStore trusted;
  late final DownloadManager downloads;
  late final UploadManager uploads;

  AppSettings get settings =>
      AppSettings.decode(prefs.getString('app_settings_v1'));

  Future<void> saveSettings(AppSettings settings) async {
    await prefs.setString('app_settings_v1', settings.encode());
  }

  /// Favourites are stored as `serverId:path` in preferences.
  Set<String> favourites() =>
      (prefs.getStringList('favourites_v1') ?? const []).toSet();

  bool isFavourite(String serverId, String path) =>
      favourites().contains('$serverId:$path');

  Future<void> toggleFavourite(String serverId, String path) async {
    final set = favourites();
    final key = '$serverId:$path';
    if (!set.add(key)) set.remove(key);
    await prefs.setStringList('favourites_v1', set.toList());
  }

  /// Root folder used for new downloads.
  String downloadRoot() {
    final location = settings.downloadLocation;
    if (location != 'app' && location.isNotEmpty) {
      try {
        final dir = Directory(location);
        if (!dir.existsSync()) dir.createSync(recursive: true);
        return p.join(location, 'ZENIQ Drive');
      } catch (_) {
        // Fall back to app storage when the chosen folder is not writable.
      }
    }
    return p.join(docsDir.path, 'downloads');
  }

  Future<void> init() async {
    downloads = DownloadManager(this);
    await downloads.init();
    uploads = UploadManager(this);
  }

  /// Removes temporary preview files and returns the number of bytes freed.
  Future<int> clearCache() async {
    var freed = 0;
    try {
      if (cacheDir.existsSync()) {
        for (final entity in cacheDir.listSync(recursive: true)) {
          if (entity is File) {
            freed += entity.lengthSync();
            entity.deleteSync();
          }
        }
      }
    } catch (_) {
      // Cache cleanup is best effort.
    }
    return freed;
  }

  Future<int> cacheSize() async {
    var total = 0;
    try {
      for (final entity in cacheDir.listSync(recursive: true)) {
        if (entity is File) total += entity.lengthSync();
      }
    } catch (_) {}
    return total;
  }
}

/// Human readable failure message for a [ZeniqException].
String userMessageFor(Object error) {
  if (error is ZeniqException) return error.message;
  return 'Something went wrong. Please try again.';
}
