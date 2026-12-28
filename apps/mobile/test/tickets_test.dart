import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/ticket_model.dart';
import 'package:lefyi/features/tickets.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class TicketApi extends WorkspaceApi {
  TicketApi() : super('http://localhost/');
  Map<String, Object>? submission;
  @override
  Future<TicketPage> tickets(
    String branch, {
    required String status,
    String? after,
  }) async => TicketPage({
    'count': 1,
    'items': [
      {
        'id': 'issue',
        'status': status == 'maintenance' ? 'assigned' : 'open',
        'overdue': status == 'maintenance',
        'dueAt': '2026-12-29T00:00:00Z',
        'mine': status == 'maintenance',
        'version': 1,
        'category': 'wifi',
        'detail': 'Router offline',
        'createdAt': '2026-12-28T00:00:00Z',
      },
    ],
  });
  @override
  Future<String> updateTicket(
    String branch,
    String key,
    Map<String, Object> body, {
    String? ticket,
  }) async {
    submission = body;
    return 'issue';
  }
}

void main() {
  Future<TicketApi> open(WidgetTester tester, String role) async {
    final api = TicketApi();
    addTearDown(api.dispose);
    final branch = Branch({
      'id': 'b',
      'name': 'Central',
      'role': role,
      'organizationId': 'org',
      'organization': 'Demo',
      'zone': 'Asia/Kolkata',
      'version': 1,
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(home: TicketsPage(branch)),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final control = find.text(label).last;
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
  }

  testWidgets('assigned maintenance can start urgent work', (tester) async {
    final api = await open(tester, 'staff');
    await tap(tester, 'Maintenance');
    expect(find.textContaining('Overdue ·'), findsOneWidget);
    await tap(tester, 'Start work');
    await tap(tester, 'Urgent');
    await tap(tester, 'Start work');
    expect(api.submission, {'action': 'start', 'urgent': true, 'version': 1});
  });
  testWidgets('student validates and submits a private service report', (
    tester,
  ) async {
    final api = await open(tester, 'student');
    expect(find.text('Claim ticket'), findsNothing);
    await tap(tester, 'Report a problem');
    await tap(tester, 'Submit report');
    expect(api.submission, isNull);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tap(tester, 'Water');
    await tester.enterText(find.byType(TextField), '  Dispenser empty  ');
    await tap(tester, 'Submit report');
    expect(api.submission, {'category': 'water', 'detail': 'Dispenser empty'});
  });
  testWidgets(
    'reception confirms assignment before sending the ticket version',
    (tester) async {
      final api = await open(tester, 'staff');
      expect(find.text('Report a problem'), findsNothing);
      await tap(tester, 'Claim ticket');
      await tap(tester, 'Cancel');
      expect(api.submission, isNull);
      await tap(tester, 'Claim ticket');
      await tap(tester, 'Claim ticket');
      expect(api.submission, {'action': 'claim', 'version': 1});
    },
  );
}
