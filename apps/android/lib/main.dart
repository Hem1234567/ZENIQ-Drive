import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zeniq_secure_storage/secure_storage.dart';

import 'app.dart';
import 'core/app_services.dart';
import 'core/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  final secrets = FlutterSecretStore();
  final docsDir = await getApplicationDocumentsDirectory();
  final cacheDir = await getTemporaryDirectory();

  var deviceName = 'Android device';
  var deviceType = 'phone';
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    final model = info.model.trim();
    if (model.isNotEmpty) deviceName = model;
  } catch (_) {
    // Keep the generic name if device info is unavailable.
  }
  try {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view != null) {
      final logical = view.physicalSize / view.devicePixelRatio;
      if (logical.shortestSide >= 600) deviceType = 'tablet';
    }
  } catch (_) {
    // Default to phone.
  }

  final services = AppServices(
    prefs: prefs,
    secrets: secrets,
    docsDir: docsDir,
    cacheDir: cacheDir,
    deviceName: deviceName,
    deviceType: deviceType,
  );
  await services.init();

  runApp(
    ProviderScope(
      overrides: [appServicesProvider.overrideWithValue(services)],
      child: const ZeniqApp(),
    ),
  );
}

/// Keeps the analyzer aware that dart:io is intentionally used for files.
typedef PlatformFile = File;
