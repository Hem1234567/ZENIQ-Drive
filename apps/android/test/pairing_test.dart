import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zeniq_drive_android/widgets/pairing_dialogs.dart';

void main() {
  for (final approved in [true, false]) {
    testWidgets(
      'Pairing clears the blocking dialog after ${approved ? "approval" : "rejection"}',
      (tester) async {
        final result = Completer<String?>();
        var tapped = false;
        Widget app(Widget home) => ProviderScope(
          child: MaterialApp(home: Scaffold(body: home)),
        );
        await tester.pumpWidget(
          app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => runPairing(
                  context,
                  hint: 'Office',
                  action: () => result.future,
                ),
                child: const Text('Pair'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Pair'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('Waiting for approval...'), findsOneWidget);
        // Replace the initiating page while Windows is processing the request.
        await tester.pumpWidget(
          app(
            TextButton(
              onPressed: () => tapped = true,
              child: const Text('Home'),
            ),
          ),
        );
        result.complete(approved ? null : 'Request rejected');
        await tester.pumpAndSettle();
        expect(find.text('Waiting for approval...'), findsNothing);
        if (!approved) {
          expect(find.text('Request rejected'), findsOneWidget);
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Home'));
        expect(tapped, isTrue);
      },
    );
  }
}
