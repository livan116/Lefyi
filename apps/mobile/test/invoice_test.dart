import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lefyi/features/invoice.dart';
import 'package:lefyi/features/dues.dart';
import 'package:lefyi/features/reminders.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/workspace.dart';

class BillingApi extends WorkspaceApi {
  BillingApi() : super('http://localhost/');
  final entries = <CashEntry>[];
  bool showReceipt = false;
  String method = 'cash';
  @override
  bool sandboxEnabled = false;
  String? outcome;
  @override
  Future<HallInvoice> checkout(
    String branch,
    String student,
    String membership, {
    required String key,
    String? order,
    String? action,
  }) async {
    expect(order, outcome == null ? null : 'checkout');
    outcome = action;
    return invoice(branch, student, membership);
  }

  final refunds = <RefundEntry>[];
  int duesReads = 0;
  bool enabled = false;
  String? seen;
  final attempts = <String>[];
  @override
  Future<String> remind(String branch, DueItem item, String key) async {
    attempts.add(key);
    return 'posted';
  }

  @override
  Future<ReminderInbox> reminders(
    String branch, {
    bool? enabled,
    String? read,
  }) async {
    this.enabled = enabled ?? this.enabled;
    seen = read ?? seen;
    return ReminderInbox({
      'enabled': this.enabled,
      'items': [
        if (this.enabled)
          {
            'id': 'notification',
            'postedAt': '2026-12-01T10:00:00Z',
            'read': seen != null,
            'duePaise': 49905,
            'student': {
              'name': 'Test Student',
              'id': 's',
              'code': 'S1',
              'version': 1,
              'archived': false,
            },
            'membership': {
              'id': 'm',
              'seat': 'A1',
              'start': '2026-12-01',
              'endExclusive': '2026-12-08',
              'opens': '08:00',
              'closes': '11:00',
              'status': 'scheduled',
              'zone': 'Asia/Kolkata',
              'pricePaise': 49905,
            },
          },
      ],
    });
  }

  @override
  Future<Dues> dues(String branch, {String? after}) async {
    duesReads++;
    return Dues({
      'totalPaise': 49905,
      'count': 1,
      'next': null,
      'items': [
        {
          'duePaise': 49905,
          'student': {
            'name': 'Test Student',
            'id': 's',
            'code': 'S1',
            'version': 1,
            'archived': false,
          },
          'membership': {
            'id': 'm',
            'seat': 'A1',
            'start': '2026-12-01',
            'endExclusive': '2026-12-08',
            'opens': '08:00',
            'closes': '11:00',
            'status': 'scheduled',
            'zone': 'Asia/Kolkata',
            'pricePaise': 49905,
          },
        },
      ],
    });
  }

  @override
  Future<HallInvoice> refund(
    String branch,
    String student,
    String membership,
    RefundEntry entry,
  ) async {
    refunds.add(entry);
    if (refunds.length == 1) {
      throw DioException(requestOptions: RequestOptions(path: 'refunds'));
    }
    return invoice(branch, student, membership);
  }

  final reports = <TransferAction>[];
  @override
  Future<HallInvoice> transfer(
    String branch,
    String student,
    String membership,
    TransferAction action,
  ) async {
    reports.add(action);
    return invoice(branch, student, membership);
  }

  @override
  Future<HallInvoice> invoice(
    String branch,
    String student,
    String membership, {
    CashEntry? cash,
  }) async {
    if (cash != null) {
      entries.add(cash);
      if (entries.length == 1) {
        throw DioException(requestOptions: RequestOptions(path: 'cash'));
      }
    }
    return HallInvoice({
      'invoiceNumber': 'H-one',
      if (outcome != null)
        'checkout': {
          'id': 'checkout',
          'state': switch (outcome) {
            'fail' => 'failed',
            'review' => 'review',
            'return' => 'returned',
            _ => 'pending',
          },
          'amountPaise': 49905,
          'canSimulate': outcome == 'start',
        },
      'refunds': [
        if (refunds.isNotEmpty)
          {
            'id': 'r1',
            'receiptId': 'original',
            'recordedAt': '2026-12-02T09:00:00Z',
            'amountPaise': refunds.first.amount,
            'reason': refunds.first.reason,
          },
      ],
      'transfers': [
        if (reports.isNotEmpty)
          {
            'id': 'report',
            'reportedAt': '2026-12-01T10:00:00Z',
            ...reports.first.body,
            'status': reports.last.body['decision'] ?? 'pending',
          },
      ],
      'totalPaise': 49905,
      'paidPaise': cash?.amount ?? 0,
      'duePaise': 49905 - (cash?.amount ?? 0),
      'receipts': [
        if (showReceipt)
          {
            'id': 'original',
            'amountPaise': 9905,
            'balancePaise': 40000,
            'method': method,
            'recordedAt': '2026-12-01T10:00:00Z',
          },
        if (cash != null)
          {
            'id': 'one',
            'amountPaise': cash.amount,
            'balancePaise': 49905 - cash.amount,
            'recordedAt': '2026-12-01T10:00:00Z',
          },
      ],
    });
  }
}

void main() {
  testWidgets(
    'student controls branch reminders and opens the current invoice',
    (tester) async {
      final api = BillingApi();
      addTearDown(api.dispose);
      final branch = Branch({
        'id': 'b',
        'name': 'Central',
        'organization': 'Hall',
        'organizationId': 'o',
        'role': 'student',
        'zone': 'Asia/Kolkata',
        'version': 1,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(home: RemindersPage(branch)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recent reminders'), findsNothing);
      await tester.tap(find.text('Allow payment reminders'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('New ·'));
      await tester.pumpAndSettle();
      expect(api.seen, 'notification');
      expect(find.text('Balance and receipts'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Read ·'), findsOneWidget);
      await tester.tap(find.text('Allow payment reminders'));
      await tester.pumpAndSettle();
      expect(api.enabled, isFalse);
      expect(find.textContaining('Read ·'), findsNothing);
    },
  );
  testWidgets(
    'owner opens an outstanding invoice and the list refreshes on return',
    (tester) async {
      final api = BillingApi();
      addTearDown(api.dispose);
      final branch = Branch({
        'id': 'b',
        'name': 'Central',
        'organization': 'Hall',
        'organizationId': 'o',
        'role': 'owner',
        'zone': 'Asia/Kolkata',
        'version': 1,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(home: DuesPage(branch)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Due ₹499.05'), findsOneWidget);
      await tester.tap(find.text('Remind in app'));
      await tester.pumpAndSettle();
      expect(api.attempts, isEmpty);
      await tester.tap(find.text('Post reminder'));
      await tester.pumpAndSettle();
      expect(api.attempts.length, 1);
      await tester.tap(find.text('Test Student · S1'));
      await tester.pumpAndSettle();
      expect(find.text('Balance and receipts'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(api.duesReads, 3);
    },
  );
  Future<BillingApi> open(
    WidgetTester tester,
    String role, {
    BillingApi? fixture,
  }) async {
    final api = fixture ?? BillingApi();
    if (fixture == null) addTearDown(api.dispose);
    final branch = Branch({
      'id': 'b',
      'name': 'Central',
      'organization': 'Hall',
      'organizationId': 'o',
      'role': role,
      'zone': 'Asia/Kolkata',
      'version': 1,
    });
    final student = Student({
      'id': 's',
      'name': 'Student',
      'code': 'S1',
      'archived': false,
      'version': 1,
    });
    final m = Membership({
      'id': 'one',
      'seat': 'A1',
      'start': '2026-11-30',
      'endExclusive': '2026-12-02',
      'opens': '08:00',
      'closes': '10:00',
      'status': 'active',
      'zone': 'Asia/Kolkata',
      'pricePaise': 49905,
      'invoiceNumber': 'H-one',
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(
          home: InvoicePage(branch, student, m, key: ValueKey(role)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('only the owner can confirm a held test payment return', (
    tester,
  ) async {
    final api = BillingApi()
      ..sandboxEnabled = true
      ..outcome = 'review';
    addTearDown(api.dispose);
    await open(tester, 'student', fixture: api);
    expect(find.textContaining('Payment held for review'), findsOneWidget);
    expect(find.text('Return held test payment'), findsNothing);
    await open(tester, 'owner', fixture: api);
    await tester.tap(find.text('Return held test payment'));
    await tester.pumpAndSettle();
    expect(api.outcome, 'review');
    await tester.tap(find.text('Confirm return'));
    await tester.pumpAndSettle();
    expect(api.outcome, 'return');
    expect(find.text('Start test checkout'), findsOneWidget);
  });

  testWidgets('student can decline and retry a test checkout', (tester) async {
    final api = BillingApi()..sandboxEnabled = true;
    addTearDown(api.dispose);
    await open(tester, 'student', fixture: api);
    await tester.tap(find.text('Start test checkout'));
    await tester.pumpAndSettle();
    expect(find.text('Simulate approval'), findsOneWidget);
    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Payment declined'), findsOneWidget);
    expect(find.text('Start test checkout'), findsOneWidget);
  });

  testWidgets('only owners confirm a cash refund and retry with the same key', (
    tester,
  ) async {
    final api = BillingApi()..showReceipt = true;
    addTearDown(api.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 960);
    addTearDown(tester.view.reset);
    Future<void> press(String label) async {
      final control = find.text(label);
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await open(tester, 'staff', fixture: api);
    expect(find.text('Record cash refund'), findsNothing);
    await open(tester, 'owner', fixture: api);
    await press('Record cash refund');
    final input = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(input, '100');
    await press('Reason');
    await press('Incorrect amount');
    await press('Review refund');
    expect(find.textContaining('Enter ₹0.01'), findsOneWidget);
    await tester.enterText(input, '99.05');
    await press('Review refund');
    expect(api.refunds, isEmpty);
    await press('I returned the cash');
    await press('Retry refund entry');
    expect(api.refunds.first, api.refunds.last);
    expect(api.refunds.length, 2);
    expect(find.text('Fully refunded'), findsOneWidget);
    expect(find.text('Record cash refund'), findsNothing);
  });
  testWidgets(
    'UPI refund requires a reference and preserves it after a timeout',
    (tester) async {
      final api = BillingApi()
        ..showReceipt = true
        ..method = 'manual_upi';
      addTearDown(api.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 960);
      addTearDown(tester.view.reset);
      await open(tester, 'owner', fixture: api);
      Future<void> press(String label) async {
        final f = find.text(label);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      expect(find.text('Record cash refund'), findsNothing);
      await press('Record UPI refund');
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(fields.last, '99.05');
      await press('Reason');
      await press('Duplicate payment');
      await press('Review refund');
      expect(find.text('Enter 12 digits.'), findsOneWidget);
      await tester.enterText(fields.first, '000000000023');
      await press('Review refund');
      expect(api.refunds, isEmpty);
      await press('I returned via UPI');
      await press('Retry refund entry');
      expect(api.refunds.first, api.refunds.last);
      expect(api.refunds.last.method, 'manual_upi');
      expect(api.refunds.last.reference, '000000000023');
      expect(find.text('Fully refunded'), findsOneWidget);
    },
  );
  testWidgets('student has read-only invoice access', (tester) async {
    await open(tester, 'student');
    expect(find.text('₹499.05'), findsOneWidget);
    expect(find.text('Record cash'), findsNothing);
    expect(find.text('Report UPI transfer'), findsNothing);
  });
  testWidgets(
    'UPI reports retain leading zeroes and require an owner confirmation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 850);
      addTearDown(tester.view.reset);
      final api = await open(tester, 'staff');
      Future<void> press(String text) async {
        final target = find.text(text);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await press('Report UPI transfer');
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(fields.first, '99.05');
      await tester.enterText(fields.last, '1234');
      await press('Send for review');
      expect(api.reports, isEmpty);
      await tester.enterText(fields.last, '001234567890');
      await press('Send for review');
      expect(api.reports.single.body, {
        'reference': '001234567890',
        'amountPaise': 9905,
      });
      expect(find.text('Match credit'), findsNothing);
      expect(find.text('₹499.05'), findsOneWidget);
      await open(tester, 'owner', fixture: api);
      await press('Match credit');
      expect(api.reports.length, 1);
      await press('I checked the credit');
      expect(api.reports.last.body, {
        'decision': 'matched',
        'transferId': 'report',
      });
    },
  );
  testWidgets(
    'staff reject overpayment and preserve the cash key after a timeout',
    (tester) async {
      final api = await open(tester, 'staff');
      Future<void> press(String label) async {
        final control = find.text(label);
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byType(TextFormField), '500');
      await press('Record cash');
      expect(find.textContaining('Enter ₹0.01'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '99.05');
      await press('Record cash');
      expect(api.entries, isEmpty);
      await press('Confirm receipt');
      await press('Retry same entry');
      expect(api.entries.length, 2);
      expect(api.entries.first, api.entries.last);
      expect(api.entries.first.amount, 9905);
      expect(find.text('₹400'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Save PDF'),
        140,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Save PDF'), findsOneWidget);
      expect(find.text('Save text'), findsOneWidget);
    },
  );
}
