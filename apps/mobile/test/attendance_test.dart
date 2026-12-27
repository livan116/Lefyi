import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/attendance.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class VisitApi extends WorkspaceApi {
  VisitApi() : super('http://localhost/');
  @override
  Future<String> checkinCode(String branch, String student) async => 'a' * 43;
  bool entered = false, closed = false;
  bool pending = false;
  String? decision;
  @override
  Future<void> correctDeparture(
    String branch,
    String student,
    String visit,
    Map<String, String> body,
  ) async {
    expect(visit, 'one');
    decision = body['decision'];
  }

  @override
  Future<AttendanceRecord> attendance(
    String branch,
    String student, {
    String? proof,
    String? key,
    String? visit,
  }) async {
    if (key != null) {
      if (visit == null) {
        entered = true;
      } else {
        expect(visit, 'one');
        closed = true;
      }
    }
    return (
      eligibleSeat: entered ? null : 'A1',
      visits: <Visit>[
        if (entered)
          Visit({
            'id': 'one',
            'seat': 'A1',
            'checkedIn': '2026-12-01T21:00:00Z',
            'checkedOut': closed ? '2026-12-01T23:00:00Z' : null,
            'needsReview': closed,
            if (pending) 'proposed': '2026-12-01T22:00:00Z',
            if (pending) 'reason': 'device_offline',
            'decision': decision,
          }),
      ],
    );
  }
}

void main() {
  Future<void> open(
    WidgetTester tester,
    String role, {
    VisitApi? fixture,
  }) async {
    final api = fixture ?? VisitApi();
    addTearDown(api.dispose);
    final branch = Branch({
      'id': 'b',
      'name': 'Central',
      'role': role,
      'organizationId': 'org',
      'organization': 'Test',
      'zone': 'Asia/Kolkata',
      'version': 1,
    });
    final student = Student({
      'id': 'student',
      'name': 'Test Student',
      'code': 'S1',
      'archived': false,
      'version': 1,
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(home: AttendancePage(branch, student)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('student history has no staff controls', (tester) async {
    await open(tester, 'student');
    expect(find.textContaining('Check in ·'), findsNothing);
    expect(find.text('No visits recorded.'), findsOneWidget);
    await tester.tap(find.text('Show check-in QR'));
    await tester.pumpAndSettle();
    expect(find.textContaining('within 60 seconds'), findsOneWidget);
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
    expect(find.textContaining('Code expired'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });
  testWidgets(
    'owner confirms an earlier departure and retains the original time',
    (tester) async {
      final api = VisitApi()
        ..entered = true
        ..closed = true
        ..pending = true;
      await open(tester, 'owner', fixture: api);
      expect(find.text('Device offline'), findsOneWidget);
      expect(find.text('Correction · pending'), findsOneWidget);
      await tester.ensureVisible(find.text('Approve'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(api.decision, isNull);
      await tester.tap(find.text('Approve correction'));
      await tester.pumpAndSettle();
      expect(find.text('Correction · approved'), findsOneWidget);
      expect(find.text('Out · 2026-12-02 04:30'), findsOneWidget);
      expect(
        find.text('Earlier departure · 2026-12-02 03:30 IST'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'staff see check-in, checkout and late visit review in branch time',
    (tester) async {
      await open(tester, 'staff');
      await tester.tap(find.text('Check in · Seat A1'));
      await tester.pumpAndSettle();
      expect(find.text('In · 2026-12-02 02:30'), findsOneWidget);
      await tester.tap(find.text('Check out'));
      await tester.pumpAndSettle();
      expect(find.text('Out · 2026-12-02 04:30'), findsOneWidget);
      expect(find.textContaining('Review required'), findsOneWidget);
      final correct = find.text('Correct late checkout');
      await tester.ensureVisible(correct);
      await tester.pumpAndSettle();
      await tester.tap(correct);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Missed checkout'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
    },
  );
}
