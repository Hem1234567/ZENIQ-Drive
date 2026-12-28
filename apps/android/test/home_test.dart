import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zeniq_network_core/network_core.dart';
import 'package:zeniq_shared_core/shared_core.dart';
import 'package:zeniq_drive_android/core/app_services.dart';
import 'package:zeniq_drive_android/core/connection_controller.dart';
import 'package:zeniq_drive_android/core/download_manager.dart';
import 'package:zeniq_drive_android/core/upload_manager.dart';
import 'package:zeniq_drive_android/core/models.dart';
import 'package:zeniq_drive_android/core/providers.dart';
import 'package:zeniq_drive_android/screens/home_screen.dart';

class _Services extends Fake implements AppServices {
  @override
  late final downloads = DownloadManager(this);
  @override
  late final uploads = UploadManager(this);
  @override
  Set<String> favourites() => {'pc:docs/example.txt'};
}

class _Client extends Fake implements ZeniqClient {
  int calls = 0;
  @override
  Future<FolderInfo> folderInfo() async {
    calls++;
    return FolderInfo.fromJson({});
  }

  @override
  Future<List<FileEntry>> recent({int limit = 8}) async => [];
}

class _Connection extends ConnectionController {
  @override
  ConnectionState build() => const ConnectionState();
  void connect(_Client client) {
    state = ConnectionState(
      phase: ConnectionPhase.connected,
      client: client,
      computer: const TrustedComputer(
        serverId: 'pc',
        name: 'Office computer',
        host: 'localhost',
        port: 1234,
        fingerprint: 'abc',
      ),
      info: ServerInfo.fromJson({'sharedFolderName': 'Documents'}),
    );
  }
}

void main() {
  testWidgets(
    'Home connects once, renders favourites and launches search on a small phone',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.reset);
      final connection = _Connection();
      final client = _Client();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(_Services()),
            connectionProvider.overrideWith(() => connection),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      connection.connect(client);
      await tester.pumpAndSettle();
      expect(client.calls, 1);
      expect(find.text('Documents'), findsOneWidget);
      await tester.tap(find.text('Search files and folders'));
      expect(
        ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen)),
        ).read(navProvider).pendingSearch,
        '',
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, -550));
      await tester.pumpAndSettle();
      expect(find.text('example.txt'), findsOneWidget);
    },
  );
}
