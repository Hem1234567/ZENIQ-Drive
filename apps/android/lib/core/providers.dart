import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_services.dart';
import 'models.dart';

/// Overridden in `main()` with the initialized services.
final appServicesProvider = Provider<AppServices>(
  (ref) => throw StateError('appServicesProvider must be overridden'),
);

/// Incremented whenever live data changes on the computer.
final liveRevisionProvider = NotifierProvider<LiveRevisionController, int>(
  LiveRevisionController.new,
);

class LiveRevisionController extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

/// App settings backed by SharedPreferences.
final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(appServicesProvider).settings;

  Future<void> update(AppSettings Function(AppSettings current) change) async {
    final services = ref.read(appServicesProvider);
    final next = change(state);
    await services.saveSettings(next);
    state = next;
  }

  Future<void> setTheme(String mode) =>
      update((s) => s.copyWith(themeMode: mode));
  Future<void> setAutoReconnect(bool value) =>
      update((s) => s.copyWith(autoReconnect: value));
  Future<void> setWifiOnly(bool value) =>
      update((s) => s.copyWith(wifiOnly: value));
  Future<void> setMobileData(bool value) =>
      update((s) => s.copyWith(mobileData: value));
  Future<void> setDownloadLocation(String location) =>
      update((s) => s.copyWith(downloadLocation: location));
}

/// Bottom navigation state plus a pending search text for the Files tab.
class NavState {
  const NavState({this.index = 0, this.pendingSearch, this.pendingPath});
  final int index;
  final String? pendingSearch;
  final String? pendingPath;

  NavState copyWith({int? index, String? pendingSearch, String? pendingPath}) =>
      NavState(
        index: index ?? this.index,
        pendingSearch: pendingSearch,
        pendingPath: pendingPath,
      );
}

final navProvider = NotifierProvider<NavController, NavState>(
  NavController.new,
);

class NavController extends Notifier<NavState> {
  @override
  NavState build() => const NavState();

  void select(int index) => state = NavState(index: index);

  void openFiles({String? search, String? path}) =>
      state = NavState(index: 1, pendingSearch: search, pendingPath: path);

  void clearPending() => state = NavState(index: state.index);
}
