import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_controller.dart';

/// Overridden in `main()` with the initialized controller.
final appControllerProvider = Provider<AppController>(
  (ref) => throw StateError('appControllerProvider must be overridden'),
);

/// Index of the selected sidebar page.
final selectedPageProvider = NotifierProvider<SelectedPageController, int>(
  SelectedPageController.new,
);

class SelectedPageController extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}
