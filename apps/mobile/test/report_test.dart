import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/collection_report.dart';
import 'package:lefyi/features/report_page.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class ReportApi extends WorkspaceApi {
  ReportApi() : super('http://localhost/');
  int calls = 0;
  @override
  Future<CollectionReport> collections(
    String branch,
    String from,
    String to,
  ) async {
    calls++;
    return CollectionReport({
      'from': from,
      'to': to,
      'zone': 'Asia/Kolkata',
      'rows': [
        for (final day in [from, to])
          {
            'day': day,
            'code': 'staff',
            'label': 'Staff',
            'cashPaise': 1050,
            'returnedPaise': 25,
            'manualPaise': 100,
            'simulatedPaise': 0,
            'entries': 3,
          },
        {
          'day': to,
          'code': null,
          'label': 'Online simulator',
          'cashPaise': 0,
          'returnedPaise': 0,
          'manualPaise': 0,
          'simulatedPaise': 999,
          'entries': 1,
        },
      ],
    });
  }
}

void main() {
  test(
    'expenses exclude withdrawals and preserve a negative balance with paise',
    () {
      final report = CollectionReport({
        'from': '2026-12-01',
        'to': '2026-12-02',
        'zone': 'Asia/Kolkata',
        'rows': [],
        'previousExpensePaise': 800,
        'outgoing': [
          {
            'day': '2026-12-02',
            'category': 'rent',
            'amountPaise': 1005,
            'entries': 2,
          },
          {
            'day': '2026-12-01',
            'category': 'withdrawal',
            'amountPaise': 501,
            'entries': 1,
          },
        ],
      });
      expect(report.cost, 1005);
      expect(report.balance, -1005);
      expect(report.withdrawn, 501);
      expect(report.previousExpense, 800);
      final csv = utf8.decode(report.expenseCsv());
      expect(csv, contains('rent,2,10.05,0.00'));
      expect(csv, contains('withdrawal,1,0.00,5.01'));
    },
  );
  test(
    'daily CSV retains paise and excludes simulated money from staff net',
    () async {
      final api = ReportApi();
      addTearDown(api.dispose);
      final data = await api.collections('b', '2026-12-01', '2026-12-02');
      expect(data.total.net, 2250);
      expect(data.byCollector.length, 2);
      expect(data.total.entries, 7);
      final lines = const LineSplitter().convert(utf8.decode(data.csv()));
      expect(lines.length, 4);
      expect(lines[1], '2026-12-01,"Staff",3,10.50,0.25,1.00,11.25,0.00');
      expect(lines.last, endsWith(',0.00,9.99'));
    },
  );
  testWidgets('compact report shows the net amount and staff breakdown', (
    tester,
  ) async {
    final api = ReportApi();
    addTearDown(api.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final b = Branch({
      'id': 'b',
      'organizationId': 'o',
      'organization': 'Hall',
      'name': 'Central',
      'zone': 'Asia/Kolkata',
      'version': 1,
      'role': 'owner',
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(home: ReportPage(b)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('₹22.50'), findsOneWidget);
    await tester.ensureVisible(find.text('Staff'));
    await tester.tap(find.text('Staff'));
    await tester.pumpAndSettle();
    expect(find.text('Ledger entries · 6'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh report'));
    await tester.pumpAndSettle();
    expect(api.calls, 2);
  });
}
