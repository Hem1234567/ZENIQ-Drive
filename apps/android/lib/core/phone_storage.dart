import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Copies files from app storage to the phone's public Downloads folder so the
/// file manager and other apps can find them.
class PhoneStorage {
  static const MethodChannel _channel = MethodChannel('zeniq/native');

  /// Saves [sourcePath] as [name] in Downloads/ZENIQ Drive.
  ///
  /// Returns the visible path on the phone, or null when saving failed.
  static Future<String?> saveToDownloads(
    String sourcePath,
    String name,
  ) async {
    if (!File(sourcePath).existsSync()) return null;
    final pattern = RegExp(r'[\\/:*?"<>|]');
    final safeName = p.basename(name).replaceAll(pattern, '_');
    if (safeName.isEmpty) return null;
    try {
      return await _channel.invokeMethod<String>('saveToDownloads', {
        'path': sourcePath,
        'name': safeName,
      });
    } catch (_) {
      return null;
    }
  }
}
