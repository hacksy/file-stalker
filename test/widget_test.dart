import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:file_stalker/app.dart';
import 'package:file_stalker/services/app_state.dart';

void main() {
  testWidgets('FileStalkerApp renders Library navigation shell', (tester) async {
    late Directory tempDir;
    late AppState appState;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('widget_test_');
      appState = AppState();
      await appState.initialize(overrideAppDataDir: tempDir);
    });

    await tester.pumpWidget(FileStalkerApp(appState: appState));
    await tester.pump();

    expect(find.text('Game Library'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Tracking'), findsOneWidget);
    expect(find.text('Patterns'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

    await tester.runAsync(() async {
      appState.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
