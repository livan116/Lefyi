import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/seat_layout.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class MapApi extends WorkspaceApi {
  MapApi() : super('http://localhost/');
  Map<String, Object>? saved;
  @override
  Future<List<Seat>> seats(String branch, Map<String, String> span) async => [
    Seat({
      'id': 'a',
      'label': 'A1',
      'available': false,
      'state': 'reserved',
      'layout': saved,
    }),
    Seat({
      'id': 'b',
      'label': 'A2',
      'available': true,
      'layout': {
        'floor': 'Ground',
        'room': 'Main',
        'version': 1,
        'row': 1,
        'column': 2,
        'attributes': ['Socket'],
      },
    }),
  ];
  @override
  Future<void> placeSeat(
    String branch,
    String seat,
    String key,
    Map<String, Object> layout,
  ) async {
    expect(seat, 'a');
    expect(key, isNotEmpty);
    saved = layout;
  }
}

void main() {
  for (final role in ['owner', 'staff']) {
    testWidgets(
      '$role sees same availability with role-specific map controls',
      (tester) async {
        final api = MapApi();
        addTearDown(api.dispose);
        final branch = Branch({
          'id': 'b',
          'name': 'Central',
          'organization': 'Hall',
          'organizationId': 'o',
          'role': role,
          'zone': 'Asia/Kolkata',
          'version': 1,
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [apiProvider.overrideWithValue(api)],
            child: MaterialApp(
              home: SeatLayoutPage(branch, const {
                'start': '2030-01-01T20:00',
                'end': '2030-01-02T06:00',
              }),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 available of 2 in this branch'), findsOneWidget);
        final chip = find.text('A1 · Reserved');
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        if (role == 'staff') {
          expect(find.text('Save position'), findsNothing);
          expect(find.text('Close'), findsOneWidget);
          expect(api.saved, isNull);
          return;
        }
        final row = find.byType(TextFormField).at(2);
        await tester.enterText(row, '31');
        await tester.tap(find.text('Save position'));
        await tester.pumpAndSettle();
        expect(find.text('Enter 1 to 30'), findsOneWidget);
        await tester.enterText(row, '2');
        await tester.ensureVisible(find.text('Window'));
        await tester.tap(find.text('Window'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save position'));
        await tester.pumpAndSettle();
        expect(api.saved?['row'], 2);
        expect(api.saved?['attributes'], ['Window']);
        expect(
          find.text('1 available of 2 placed in this room'),
          findsOneWidget,
        );
        expect(find.text('Reserved'), findsOneWidget);
      },
    );
  }
}
