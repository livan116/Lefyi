import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/comparison.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class CompareApi extends WorkspaceApi {
  CompareApi() : super('http://localhost/');
  @override
  Future<List<BranchRow>> compareBranches(String branch) async => [
    for (final n in [1, 2])
      (
        id: '$n',
        name: 'Hall $n',
        zone: 'Asia/Kolkata',
        summary: BranchSummary({
          'updated': '2026-12-28 10:30',
          'seats': n * 10,
          'reserved': n,
          'present': n,
          'active': n,
          'entries': n,
          'finances': {
            'cashTodayPaise': n * 100,
            'manualTodayPaise': n * 20,
            'simulatedTodayPaise': 5000,
            'outstandingPaise': n * 200,
          },
        }),
      ),
  ];
}

void main() {
  testWidgets('owner can filter totals without adding simulated credits', (
    tester,
  ) async {
    final api = CompareApi();
    addTearDown(api.dispose);
    final branch = Branch({
      'id': '1',
      'role': 'owner',
      'name': 'Hall 1',
      'organizationId': 'org',
      'organization': 'Banyan',
      'zone': 'Asia/Kolkata',
      'version': 1,
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(home: ComparisonPage(branch)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('₹3.60'), findsOneWidget);
    expect(find.text('Reserved now · 3 / 30'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'Hall 2'));
    await tester.pumpAndSettle();
    expect(find.text('Selected branches · 1'), findsOneWidget);
    expect(find.text('₹3.60'), findsNothing);
    await tester.tap(find.text('Include all'));
    await tester.pumpAndSettle();
    expect(find.text('₹3.60'), findsOneWidget);
  });
}
