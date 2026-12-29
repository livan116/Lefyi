import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/admissions.dart';
import 'package:lefyi/features/dashboard.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:lefyi/features/student.dart';
import 'package:material_ui/material_ui.dart';

class PipelineApi extends WorkspaceApi {
  PipelineApi() : super('http://localhost/');
  bool paused = false;
  @override
  Future<BranchSummary> dashboard(String branch) async => BranchSummary({
    'updated': '2026-12-29 12:00',
    'seats': 1,
    'active': 0,
    'entries': 0,
    'reserved': 0,
    'present': 0,
    'admissions': {'fresh': 0, 'due': 1, 'waiting': 1},
  });
  @override
  Future<List<ShiftPlan>> plans(String branch) async => [
    ShiftPlan({
      'id': 'p',
      'name': 'Morning',
      'days': 7,
      'pricePaise': 10000,
      'opens': '07:00',
      'closes': '11:00',
    }),
  ];
  @override
  Future<Map<String, dynamic>> enquiries(
    String branch,
    String view,
    int offset,
  ) async => {
    'counts': {'waiting': 1, 'all': 1},
    'rule': {'priority': 'soonest', 'paused': paused, 'version': 2},
    'more': false,
    'sources': <Map<String, dynamic>>[],
    'items': <Map<String, dynamic>>[
      {
        'name': 'Example',
        'stage': 'waiting',
        'source': 'walk-in',
        'plan': 'Morning',
        'days': 7,
        'opens': '07:00',
        'closes': '11:00',
        'start': '2099-01-01',
        'price': 10000,
        'waitDays': 1,
        'phone': '+919000000000',
        'consent': false,
      },
    ],
  };
}

void main() {
  testWidgets(
    'dashboard waitlist link opens paused queue with correct priority',
    (tester) async {
      final api = PipelineApi()..paused = true;
      addTearDown(api.dispose);
      final branch = Branch({
        'id': '1',
        'role': 'owner',
        'name': 'Central',
        'organizationId': 'org',
        'organization': 'Demo',
        'zone': 'Asia/Kolkata',
        'version': 1,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: Dashboard(branch)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Waiting · 1'));
      await tester.pumpAndSettle();
      expect(find.text('New offers are paused.'), findsOneWidget);
      expect(find.textContaining('Earliest eligible start'), findsOneWidget);
      expect(find.text('Hold next available seat'), findsNothing);
      await tester.ensureVisible(find.text('Waitlist settings'));
      await tester.tap(find.text('Waitlist settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save settings'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a reason'), findsOneWidget);
    },
  );
  for (final role in ['staff', 'owner']) {
    testWidgets('$role sees consent and waitlist controls', (tester) async {
      final api = PipelineApi();
      addTearDown(api.dispose);
      final branch = Branch({
        'id': '1',
        'role': role,
        'name': 'Central',
        'organizationId': 'org',
        'organization': 'Demo',
        'zone': 'Asia/Kolkata',
        'version': 1,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(home: AdmissionsPage(branch)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Waitlist · 1'));
      await tester.pumpAndSettle();
      expect(
        find.text('Hold next available seat'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Waitlist settings'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
      await tester.scrollUntilVisible(
        find.text('Example'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('+919000000000'), findsNothing);
      expect(find.text('No contact permission'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('New enquiry'),
        -120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('New enquiry'));
      await tester.pumpAndSettle();
      expect(find.text('Permission to contact confirmed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
