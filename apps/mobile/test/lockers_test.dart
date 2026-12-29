import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/lockers.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class LockerApi extends WorkspaceApi {
  LockerApi() : super('http://localhost/');
  @override
  Future<Map<String, dynamic>> lockers(
    String branch, {
    required String start,
    required String finish,
    required bool requests,
    int offset = 0,
  }) async => {
    'items': <Map<String, dynamic>>[
      {
        'id': '1',
        'label': 'L-01',
        'rent': 1000,
        'deposit': 10009,
        if (!requests) 'available': true,
        if (requests) ...{
          'status': 'released',
          'start': start,
          'finish': finish,
          'collected': true,
          'refunded': false,
          'name': 'Example',
          'code': 'A',
        },
      },
    ],
    'more': false,
  };
}

void main() {
  for (final role in ['student', 'owner', 'staff']) {
    testWidgets('locker actions for $role', (tester) async {
      final api = LockerApi();
      addTearDown(api.dispose);
      final branch = Branch({
        'id': '1',
        'role': role,
        'name': 'Central',
        'organizationId': 'org',
        'organization': 'Demo',
        'zone': 'Asia/Kolkata',
        'version': 1,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(home: LockersPage(branch)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Request locker'),
        role == 'student' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Add locker'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
      await tester.tap(
        find.text(role == 'student' ? 'My requests' : 'Requests'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Deposit refund due'), findsOneWidget);
      expect(
        find.text('Record refund'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
    });
  }
}
