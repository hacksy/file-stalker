import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:file_stalker/domain/models/lua_viewer.dart';
import 'package:file_stalker/services/dart_viewer_registry.dart';
import 'package:file_stalker/ui/theme/app_theme.dart';
import 'package:file_stalker/ui/widgets/preview_widget_renderer.dart';

void main() {
  testWidgets('PreviewWidgetRenderer renders declarative Flutter-style card tree', (tester) async {
    final tree = <String, dynamic>{
      'type': 'Card',
      'color': '#13161F',
      'radius': 10,
      'padding': 12,
      'child': {
        'type': 'Column',
        'spacing': 8,
        'children': [
          {
            'type': 'Text',
            'value': 'THE LEGEND OF ZELDA',
            'size': 16,
            'bold': true,
            'color': '#FBBF24',
          },
          {
            'type': 'Bar',
            'label': 'Hearts',
            'value': 12,
            'max': 16,
            'color': '#F87171',
          },
          {
            'type': 'Row',
            'spacing': 6,
            'children': [
              {'type': 'Badge', 'label': 'Rupees: 255', 'color': '#38BDF8'},
              {'type': 'Link', 'label': 'Wiki', 'url': 'https://zeldawiki.wiki/'},
            ],
          },
          {'type': 'Divider'},
          {'type': 'UnknownWidgetThatShouldNotCrash'},
        ],
      },
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 400,
            child: PreviewWidgetRenderer(tree: tree),
          ),
        ),
      ),
    );

    expect(find.text('THE LEGEND OF ZELDA'), findsOneWidget);
    expect(find.text('Hearts'), findsOneWidget);
    expect(find.text('12 / 16'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Rupees: 255'), findsOneWidget);
    expect(find.text('Wiki'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets('DartSnapshotViewer can return a native Flutter Card widget directly', (tester) async {
    final registry = DartViewerRegistry();
    registry.register(
      DartSnapshotViewer(
        id: 'native_flutter_card',
        displayName: 'Native Flutter Card',
        viewerKeys: const ['steam:1245620'],
        preview: (input) async => LuaViewerResult(
          scriptFileName: 'elden_ring_viewer.dart',
          matchedKey: input.viewerKey,
          engineUsed: 'dart',
          customWidget: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Custom Flutter Card for ${input.gameName}'),
            ),
          ),
        ),
      ),
    );

    final result = await registry.runMatching(
      const SnapshotViewerInput(
        gameName: 'Elden Ring',
        viewerKey: 'steam:1245620',
        snapshotId: 'snap-1',
      ),
    );
    expect(result?.customWidget, isNotNull);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme(),
        home: Scaffold(body: result!.customWidget!),
      ),
    );
    expect(find.text('Custom Flutter Card for Elden Ring'), findsOneWidget);
  });
}
