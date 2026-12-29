import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/membership_changes.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class ReviewApi extends WorkspaceApi {
  ReviewApi() : super('http://localhost/');
  String state = 'pending';
  @override
  Future<Map<String, dynamic>> membershipChanges(
    String branch,
    String student,
    String term, {
    String? key,
    Map<String, Object>? body,
  }) async {
    if (body != null) {
      expect(body['id'], 'request');
      expect(key, isNotEmpty);
      state = body['action'] == 'approve' ? 'approved' : 'withdrawn';
      return {'state': state};
    }
    return {
      'seat': 'A-1',
      'endExclusive': state == 'approved' ? '2030-02-03' : '2030-02-01',
      'policy': {'version': 0, 'notice': 1, 'maxDays': 7, 'minTerm': 3},
      'items': <Map<String, dynamic>>[
        {
          'id': 'request',
          'kind': 'freeze',
          'state': state,
          'requested': '2030-01-01 12:00',
          'start': '2030-01-27',
          'finish': '2030-01-28',
          'fromSeat': 'A-1',
          'reason': 'Travel',
          'oldEnd': '2030-02-01',
          'newEnd': '2030-02-03',
          'mine': true,
        },
      ],
    };
  }
}

void main() {
  for (final role in ['owner', 'student']) {
    testWidgets('$role confirms the freeze impact before resolving a request', (
      tester,
    ) async {
      final api = ReviewApi();
      addTearDown(api.dispose);
      final branch = Branch({
        'id': 'b',
        'name': 'Central',
        'organization': 'Hall',
        'organizationId': 'o',
        'zone': 'Asia/Kolkata',
        'role': role,
        'version': 1,
      });
      final student = Student({
        'id': 's',
        'name': 'Demo',
        'code': 'R1',
        'archived': false,
        'version': 1,
      });
      final term = Membership({
        'id': 'm',
        'seat': 'A-1',
        'start': '2030-01-25',
        'endExclusive': '2030-02-01',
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
            home: MembershipChangesPage(branch, student, term),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('2030-01-31 → 2030-02-02'), findsOneWidget);
      expect(
        find.text('Approve'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
      final action = role == 'owner' ? 'Approve' : 'Withdraw';
      await tester.ensureVisible(find.text(action));
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(api.state, 'pending');
      expect(find.textContaining('Fees stay unchanged'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, action));
      await tester.pumpAndSettle();
      expect(
        find.text(role == 'owner' ? 'Freeze · approved' : 'Freeze · withdrawn'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
