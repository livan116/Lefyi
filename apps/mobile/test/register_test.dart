import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lefyi/features/register.dart';
import 'package:lefyi/features/workspace.dart';

class RegisterApi extends WorkspaceApi {
  RegisterApi() : super('http://localhost/');
  Map<String, Object>? state;
  final outgoing = <Map<String, Object>>[];
  @override
  Future<DailyCash> register(
    String branch,
    String day, {
    Map<String, Object>? change,
  }) async {
    if (change != null && change.containsKey('category')) {
      outgoing.add(change);
    } else if (change != null) {
      state = {
        ...?state,
        ...change,
        'expectedPaise': 18905,
        'variancePaise': -5,
      };
    }
    return DailyCash({
      'cashPaise': 9905,
      'receiptCount': 1,
      'close': state,
      'outgoing': outgoing,
      'outgoingPaise': outgoing.length * 1000,
    });
  }
}

void main() {
  testWidgets('staff count and owner review a short register', (tester) async {
    final api = RegisterApi();
    addTearDown(api.dispose);
    Future<void> open(String role) async {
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
          child: MaterialApp(home: RegisterPage(branch, key: ValueKey(role))),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> press(String label) async {
      final control = find.text(label);
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await open('owner');
    await press('Add expense or withdrawal');
    await press('Category');
    await press('Supplies');
    await tester.enterText(find.byType(TextFormField), '10');
    await press('Review');
    expect(api.outgoing, isEmpty);
    await press('Record');
    expect(api.outgoing.single['amountPaise'], 1000);
    await open('staff');
    expect(find.text('Supplies · ₹10'), findsOneWidget);
    expect(find.text('Add expense or withdrawal'), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, '100');
    await tester.enterText(find.byType(TextFormField).last, '189');
    await press('Submit count');
    expect(api.state, isNull);
    await press('Confirm');
    expect(api.state!['openingPaise'], 10000);
    expect(find.text('Short by ₹0.05'), findsOneWidget);
    expect(find.text('Accept count'), findsNothing);
    await open('owner');
    await press('Flag for investigation');
    await press('Confirm');
    expect(find.text('Flagged for investigation'), findsOneWidget);
    expect(find.text('Accept count'), findsNothing);
  });
}
