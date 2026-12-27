import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/app/shell.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dio/dio.dart';

class TestApi extends WorkspaceApi {
  TestApi() : super('http://localhost/');
  bool active = false;
  bool offline = false;
  bool empty = false;
  @override
  Future<BranchSummary> dashboard(String branch) async => BranchSummary({
    'updated': '2026-12-27 09:30',
    'seats': 15,
    'reserved': 7,
    'present': 4,
    'active': 9,
    'entries': 12,
  });
  String role = 'staff';
  String? selected, opens, closes;
  @override
  Future<void> saveHours(Branch branch, String start, String end) async {
    opens = start;
    closes = end;
  }

  @override
  bool get signedIn => active;
  @override
  Future<void> login(String actor) async {
    role = actor;
    active = true;
  }

  @override
  Future<void> logout() async {
    active = false;
  }

  @override
  Future<Directory> load(String? id) async {
    if (offline) throw DioException(requestOptions: RequestOptions());
    return Directory({
      'selected': selected = id ?? selected,
      'branches': empty
          ? []
          : [
              {
                'name': 'Central',
                'id': 'a',
                'organization': 'Banyan',
                'role': role,
                'opens': opens,
                'closes': closes,
                'zone': 'Asia/Kolkata',
                'version': 1,
              },
            ],
    });
  }
}

void main() {
  testWidgets('owner validates overnight hours and sees saved schedule', (
    tester,
  ) async {
    final api = TestApi()..selected = 'a';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: const Lefyi(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await press('Owner');
    await press('Set daily hours');
    await press('Save');
    expect(find.textContaining('Use 24-hour'), findsNWidgets(2));
    await tester.enterText(find.byType(TextFormField).first, '20:00');
    await tester.enterText(find.byType(TextFormField).last, '05:00');
    await tester.pumpAndSettle();
    expect(find.text('Closes the following day.'), findsOneWidget);
    await press('Save');
    expect(find.text('20:00 – 05:00 next day'), findsOneWidget);
  });
  for (final width in [320, 390, 768, 1024, 1280, 1440]) {
    testWidgets('branch flow at $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), 850);
      addTearDown(tester.view.reset);
      if (width == 320) {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final api = TestApi();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: const Lefyi(),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.scrollUntilVisible(find.text(label), 140);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Staff');
      await tap('Central');
      expect(find.text('7 / 15'), findsOneWidget);
      expect(find.text('Checked in'), findsOneWidget);
      expect(find.text('Access level · staff'), findsOneWidget);
      await tap('Switch branch');
      api.offline = true;
      await tap('Refresh access');
      expect(find.textContaining('Cannot reach'), findsOneWidget);
      api.offline = false;
      api.empty = true;
      await tap('Retry');
      expect(find.text('No branch access'), findsOneWidget);
      await tap('Sign out');
      expect(find.text('Choose a demo role'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  test('primary action contrast', () {
    for (final dark in [false, true]) {
      final scheme = theme(dark).colorScheme;
      final a = scheme.primary.computeLuminance() + .05;
      final b = scheme.onPrimary.computeLuminance() + .05;
      expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
    }
  });
}
