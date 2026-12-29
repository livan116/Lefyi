import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/day_passes.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class PassApi extends WorkspaceApi {
  PassApi() : super('http://localhost/');
  final actions = <Map<String, Object>>[];
  String state = 'listed';
  @override
  Future<Map<String, dynamic>> dayPasses(
    String branch, {
    String? term,
    int offset = 0,
  }) async => {
    'more': false,
    'items': [
      if (state != 'sold')
        {
          'id': 'listing',
          'start': '2035-02-02 20:00',
          'finish': '2035-02-03 06:00',
          'replacement': '2035-02-08',
          'seat': 'A-1',
          'state': state,
        },
    ],
  };
  @override
  Future<Map<String, dynamic>> dayPassAction(
    String branch,
    String key,
    Map<String, Object> body,
  ) async {
    expect(key, isNotEmpty);
    actions.add(body);
    state = body['action'] == 'sell' ? 'sold' : 'withdrawn';
    return {'state': state, 'invoice': 'H-1'};
  }

  @override
  Future<List<ShiftPlan>> plans(String branch) async => [
    ShiftPlan({
      'name': 'Night',
      'days': 1,
      'pricePaise': 5000,
      'id': 'p',
      'opens': '20:00',
      'closes': '06:00',
    }),
  ];
  @override
  Future<StudentPage> students(
    String branch, {
    required String query,
    required bool archived,
    String? after,
  }) async => (
    items: [
      Student({
        'id': 's',
        'name': 'Demo',
        'code': 'R1',
        'archived': false,
        'version': 1,
      }),
    ],
    next: null,
  );
}

void main() {
  for (final role in ['student', 'owner']) {
    testWidgets('$role confirms overnight session before any write', (
      tester,
    ) async {
      final api = PassApi();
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
      final term = Membership({
        'id': 'm',
        'seat': 'A-1',
        'start': '2035-02-01',
        'endExclusive': '2035-02-08',
        'opens': '20:00',
        'closes': '06:00',
        'zone': 'Asia/Kolkata',
        'pricePaise': 0,
        'status': 'scheduled',
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(
            home: DayPassPage(branch, member: role == 'student' ? term : null),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        await tester.tap(find.textContaining(text).last);
        await tester.pumpAndSettle();
      }

      expect(find.textContaining('2035-02-03 06:00'), findsOneWidget);
      if (role == 'student') {
        await tap('Withdraw');
        await tap('Cancel');
        expect(api.actions, isEmpty);
        await tap('Withdraw');
        await tap('Keep booking');
        expect(api.actions.single, {'action': 'withdraw', 'id': 'listing'});
        expect(find.text('Choose a session'), findsOneWidget);
      } else {
        await tap('Sell · Night');
        await tester.enterText(find.byType(TextField), 'r1');
        await tap('Review');
        expect(find.textContaining('Demo · R1'), findsOneWidget);
        expect(api.actions, isEmpty);
        await tap('Approve credit');
        expect(api.actions.single, {
          'action': 'sell',
          'id': 'listing',
          'student': 's',
          'code': 'R1',
          'plan': 'p',
          'price': 5000,
          'allowCredit': true,
        });
        expect(find.textContaining('H-1'), findsOneWidget);
      }
    });
  }
}
