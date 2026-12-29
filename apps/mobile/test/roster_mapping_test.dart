import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/student_import.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('only explicitly mapped fields enter a custom import', () {
    const csv =
        'Remarks,Roll,Student,Mobile\nPrivate,abc-1,"Demo, A",+919999999999';
    expect(parseRoster(csv, mapping: {'code': 1, 'name': 2}), [
      {'code': 'ABC-1', 'name': 'Demo, A'},
    ]);
    for (final bad in [
      {'name': 1},
      {'code': 1, 'name': 1},
      {'code': 1, 'name': 5},
      {'code': 1, 'name': 2, 'notes': 0},
    ]) {
      expect(() => parseRoster(csv, mapping: bad), throwsFormatException);
    }
    expect(
      () => parseRoster('A,a\na,b', mapping: {'code': 0, 'name': 1}),
      throwsFormatException,
    );
  });
  testWidgets('custom column preview requires distinct code and name', (
    tester,
  ) async {
    Map<String, int>? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                chosen = await showDialog<Map<String, int>>(
                  context: context,
                  builder: (_) =>
                      const RosterMappingDialog(['Name', 'Roll', 'Notes']),
                );
              },
              child: const Text('Map'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tap('Map');
    await tap('Select column');
    await tap('Name');
    expect(find.text('A column can only be used once.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.byType(DropdownButtonFormField<int>).first);
    await tester.pumpAndSettle();
    await tap('Roll');
    await tap('Preview');
    expect(chosen, {'name': 0, 'code': 1});
  });
}
