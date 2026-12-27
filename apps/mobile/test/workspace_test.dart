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
  final keys = <String>[];
  @override
  Future<String> createBranch(
    String org,
    Map<String, Object> body,
    String key,
  ) async {
    expect(org, 'org');
    expect(body, {
      'name': 'North',
      'opens': '20:00',
      'closes': '06:00',
      'seats': 5,
    });
    keys.add(key);
    if (keys.length == 1) throw DioException(requestOptions: RequestOptions());
    return 'new-id';
  }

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
                'organizationId': 'org',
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

class FirstOwnerApi extends TestApi {
  FirstOwnerApi() {
    empty = true;
  }
  @override
  bool get founder => true;
  @override
  Future<String> registerHall(
    String organization,
    String branch,
    String key,
  ) async {
    expect(role, 'founder');
    expect(organization, 'Banyan');
    expect(branch, 'Central');
    expect(key, isNotEmpty);
    role = 'owner';
    empty = false;
    return 'a';
  }
}

void main() {
  testWidgets('first owner enters a hall and sees remaining setup', (
    tester,
  ) async {
    final api = FirstOwnerApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: const Lefyi(),
      ),
    );
    Future<void> tap(String name) async {
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    await tap('New owner');
    await tap('Set up your hall');
    await tap('Create hall');
    expect(find.text('Enter a name.'), findsNWidgets(2));
    await tester.enterText(find.byType(TextFormField).first, 'Banyan');
    await tester.enterText(find.byType(TextFormField).last, 'Central');
    await tap('Create hall');
    expect(api.selected, 'a');
    expect(find.text('Finish setup'), findsOneWidget);
    expect(find.text('Central'), findsOneWidget);
  });
  testWidgets(
    'branch setup validates fields and safely retries an uncertain response',
    (tester) async {
      final api = TestApi()..selected = 'a';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: const Lefyi(),
        ),
      );
      Future<void> tap(String label) async {
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Owner');
      await tester.scrollUntilVisible(find.text('Add branch'), 180);
      await tap('Add branch');
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(3), '101');
      await tap('Create branch');
      expect(find.text('Choose 0 to 100 seats.'), findsOneWidget);
      expect(api.keys, isEmpty);
      for (final (index, value) in ['North', '20:00', '06:00', '5'].indexed) {
        await tester.enterText(fields.at(index), value);
      }
      await tester.pumpAndSettle();
      expect(find.text('Closes the following day.'), findsOneWidget);
      await tap('Create branch');
      expect(find.textContaining('Creation unconfirmed'), findsOneWidget);
      await tap('Create branch');
      expect(api.keys.length, 2);
      expect(api.keys.first, api.keys.last);
      expect(api.selected, 'new-id');
    },
  );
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
    await tester.scrollUntilVisible(find.text('Set daily hours'), 120);
    await tester.pumpAndSettle();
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
