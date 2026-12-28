import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/memberships.dart';
import 'package:lefyi/features/renewals.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class AdmissionApi extends WorkspaceApi {
  AdmissionApi() : super('http://localhost/');
  final history = <Membership>[];
  @override
  bool get sandboxEnabled => true;
  @override
  Future<void> offerRenewal(
    String branch,
    String student,
    String membership,
    String key,
  ) async {
    expect(membership, 'term');
    seedRequest('pending', checkout: 'pending');
  }

  void seedRequest(String? state, {String? checkout}) {
    final start = DateTime.now().toUtc().add(const Duration(days: 5));
    history
      ..clear()
      ..add(
        Membership({
          'id': 'term',
          'seat': 'A1',
          'start': start.toIso8601String().substring(0, 10),
          'endExclusive': start
              .add(const Duration(days: 7))
              .toIso8601String()
              .substring(0, 10),
          'opens': '20:00',
          'closes': '06:00',
          'zone': 'Asia/Kolkata',
          'status': 'scheduled',
          'pricePaise': 49905,
          'renewalRequest': state,
          'renewalCheckout': checkout,
          'invoiceNumber': 'H-demo',
        }),
      );
  }

  @override
  Future<void> requestRenewal(
    String branch,
    String student,
    String term,
    String state,
  ) async {
    expect(term, 'term');
    seedRequest(state);
  }

  int loads = 0;
  @override
  Future<RenewalPage> expiring(
    String branch,
    int days, {
    String? after,
    bool pending = false,
  }) async {
    loads++;
    if (days == 7 || after != null) {
      return (
        items: <({Student student, Membership membership})>[],
        next: null,
      );
    }
    return (
      items: [
        (
          student: Student({
            'id': 's',
            'name': 'Asha',
            'code': 'R1',
            'version': 1,
            'archived': false,
          }),
          membership: Membership({
            'id': 'term',
            'seat': 'A1',
            'start': '2028-02-23',
            'endExclusive': '2028-03-01',
            'opens': '20:00',
            'closes': '06:00',
            'zone': 'Asia/Kolkata',
            'status': 'scheduled',
            'pricePaise': 0,
          }),
        ),
      ],
      next: 'term',
    );
  }

  @override
  Future<Membership> renew(
    Branch branch,
    String student,
    Membership previous,
    String key,
  ) async {
    final next = Membership({
      'id': 'renewal',
      'renews': previous.id,
      'seat': previous.seat,
      'start': previous.endExclusive,
      'endExclusive': DateTime.parse(previous.endExclusive)
          .add(const Duration(days: 7))
          .toIso8601String()
          .substring(0, 10),
      'opens': '20:00',
      'closes': '06:00',
      'zone': 'Asia/Kolkata',
      'status': 'scheduled',
      'pricePaise': 0,
    });
    history.insert(0, next);
    return next;
  }

  @override
  Future<List<Membership>> memberships(String branch, String student) async =>
      history.toList();
  final catalog = <ShiftPlan>[];
  @override
  Future<List<ShiftPlan>> plans(String branch) async => catalog;
  @override
  Future<ShiftPlan> createPlan(
    Branch branch,
    Map<String, Object> body,
    String key,
  ) async {
    final plan = ShiftPlan({...body, 'id': 'evening'});
    catalog.add(plan);
    return plan;
  }

  @override
  Future<WeeklySeats> weeklySeats(
    String branch,
    String start, {
    String? planId,
  }) async => (
    branchVersion: 1,
    items: [
      WeeklySeat({'id': 'a', 'label': 'A1'}),
    ],
  );
  @override
  Future<Membership> admit(
    Branch branch,
    String student,
    String? seat,
    String start,
    String key, {
    String? planId,
  }) async {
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
  Future<AdmissionApi> open(
    WidgetTester tester,
    String role, {
    bool renewals = false,
  }) async {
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
        child: MaterialApp(
          home: renewals
              ? RenewalsPage(branch)
              : MembershipsPage(branch, student),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('renewals filter, page, open history and refresh on return', (
    tester,
  ) async {
    final api = await open(tester, 'owner', renewals: true);
    expect(find.textContaining('No upcoming'), findsOneWidget);
    for (final label in ['30 days', 'Next', 'Previous']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('2028-02-29'), findsOneWidget);
    await tester.tap(find.textContaining('Asha'));
    await tester.pumpAndSettle();
    expect(find.byType(MembershipsPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(api.loads, 5);
  });

  testWidgets(
    'student reviews, sends and withdraws without granting membership',
    (tester) async {
      final api = await open(tester, 'student');
      api.seedRequest(null);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await press('Request renewal');
      expect(find.textContaining('No payment or reservation'), findsOneWidget);
      await press('Cancel');
      expect(api.history.single.renewalRequest, isNull);
      await press('Request renewal');
      await press('Send request');
      expect(api.history.single.renewalRequest, 'pending');
      expect(find.text('Renew same plan'), findsNothing);
      await press('Withdraw request');
      await press('Withdraw request');
      expect(api.history.single.renewalRequest, 'withdrawn');
      expect(find.text('Request renewal'), findsNothing);
    },
  );

  testWidgets('owner offers renewal checkout without granting credit', (
    tester,
  ) async {
    final api = await open(tester, 'owner');
    api.seedRequest('pending');
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    for (final label in ['Review student request', 'Offer test checkout']) {
      final control = find.text(label);
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
    }
    expect(api.history.single.renewalCheckout, 'pending');
    expect(find.text('Open renewal payment'), findsOneWidget);
    expect(find.text('Review student request'), findsNothing);
  });

  testWidgets('student cannot grant a complimentary membership', (
    tester,
  ) async {
    await open(tester, 'student');
    expect(find.text('Choose start date'), findsNothing);
    expect(find.text('No memberships yet.'), findsOneWidget);
  });
  testWidgets('owner creates and selects a custom shift plan', (tester) async {
    final api = await open(tester, 'owner');
    Future<void> tap(String text) async {
      final finder = find.text(text);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap('New shift plan');
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'Evening');
    await tester.enterText(fields.at(1), '0');
    await tap('Save plan');
    expect(api.catalog, isEmpty);
    await tester.enterText(fields.at(1), '3');
    await tester.enterText(fields.at(2), '21:30');
    await tester.enterText(fields.at(4), '499.005');
    await tap('Save plan');
    expect(api.catalog, isEmpty);
    await tester.enterText(fields.at(4), '499.05');
    await tap('Save plan');
    expect(api.catalog.single.pricePaise, 49905);
    expect(find.textContaining('₹499.05'), findsOneWidget);
    expect(api.catalog.single.days, 3);
    expect(find.textContaining('3 daily sessions'), findsOneWidget);
    expect(find.textContaining('Evening · 21:30'), findsOneWidget);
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
    await press('Renew same plan');
    await press('Cancel');
    expect(api.history.length, 1);
    await press('Renew same plan');
    await press('Confirm renewal');
    expect(api.history.first.renews, api.history.last.id);
    expect(api.history.first.start, api.history.last.endExclusive);
  });
}
