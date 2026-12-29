import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/admissions.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:lefyi/features/student.dart';
import 'package:material_ui/material_ui.dart';

class PipelineApi extends WorkspaceApi {
  PipelineApi() : super('http://localhost/');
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
      expect(find.textContaining('+919000000000'), findsNothing);
      expect(find.text('No contact permission'), findsOneWidget);
      await tester.tap(find.text('New enquiry'));
      await tester.pumpAndSettle();
      expect(find.text('Permission to contact confirmed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
