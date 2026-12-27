import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/memberships.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class AdmissionApi extends WorkspaceApi {
  AdmissionApi() : super('http://localhost/');
  final history = <Membership>[];
  @override
  Future<List<Membership>> memberships(String branch, String student) async =>
      history.toList();
  @override
  Future<WeeklySeats> weeklySeats(String branch, String start) async => (
    branchVersion: 1,
    items: [
      WeeklySeat({'id': 'a', 'label': 'A1'}),
    ],
  );
  @override
  Future<Membership> admit(
    Branch branch,
    String student,
    String seat,
    String start,
    String key,
  ) async {
    final m = Membership({
      'id': 'm',
      'seat': 'A1',
      'start': start,
      'endExclusive': DateTime.parse(start)
          .add(const Duration(days: 7))
          .toIso8601String()
          .substring(0, 10),
      'opens': '20:00',
      'closes': '06:00',
      'zone': 'Asia/Kolkata',
      'status': 'scheduled',
      'pricePaise': 0,
    });
    history.add(m);
    return m;
  }
}

void main() {
  Future<AdmissionApi> open(WidgetTester tester, String role) async {
    final api = AdmissionApi();
    addTearDown(api.dispose);
    final branch = Branch({
      'id': 'b',
      'name': 'Central',
      'role': role,
      'organizationId': 'org',
      'organization': 'Test',
      'zone': 'Asia/Kolkata',
      'opens': '20:00',
      'closes': '06:00',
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
        child: MaterialApp(home: MembershipsPage(branch, student)),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('student cannot grant a complimentary membership', (
    tester,
  ) async {
    await open(tester, 'student');
    expect(find.text('Choose start date'), findsNothing);
    expect(find.text('No memberships yet.'), findsOneWidget);
  });
  testWidgets('owner reviews and confirms a seven-night admission', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.reset);
    final api = await open(tester, 'owner');
    Future<void> press(String label) async {
      final finder = find.text(label);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await press('Choose start date');
    await press('OK');
    await press('A1');
    expect(find.textContaining('No payment will be collected'), findsOneWidget);
    await press('Cancel');
    expect(api.history, isEmpty);
    await press('A1');
    await press('Confirm admission');
    expect(api.history.length, 1);
    expect(find.text('Seat A1 · scheduled'), findsOneWidget);
  });
}
