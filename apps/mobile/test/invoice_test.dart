import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lefyi/features/invoice.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/workspace.dart';

class BillingApi extends WorkspaceApi {
  BillingApi() : super('http://localhost/');
  final entries = <CashEntry>[];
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
      expect(find.text('Save receipt'), findsOneWidget);
    },
  );
}
