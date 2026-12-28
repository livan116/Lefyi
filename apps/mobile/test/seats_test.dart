import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/seats.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class RacingApi extends WorkspaceApi {
  RacingApi() : super('http://localhost/');
  bool occupied = false;
  @override
  Future<List<Seat>> seats(String branch, Map<String, String> span) async => [
    Seat({'id': '1', 'label': 'A1', 'available': !occupied}),
    Seat({'id': '2', 'label': 'A2', 'available': true}),
  ];
  @override
  Future<DateTime?> hold(
    String branch,
    String seat,
    Map<String, String> span,
    String key,
  ) async {
    occupied = true;
    final request = RequestOptions();
    throw DioException(
      requestOptions: request,
      response: Response(requestOptions: request, statusCode: 409),
    );
  }
}

class RepairApi extends WorkspaceApi {
  RepairApi() : super('http://localhost/');
  bool blocked = false;
  @override
  Future<List<Seat>> seats(String branch, Map<String, String> span) async => [
    Seat({
      'id': '1',
      'label': 'A1',
      'available': !blocked,
      if (blocked) ...{
        'state': 'blocked',
        'releaseId': 'block',
        'reason': 'repair',
        'busyFrom': '2027-01-01 22:00',
        'busyUntil': '2027-01-02 05:00',
      },
    }),
  ];
  @override
  Future<void> blockSeat(
    String branch,
    String seat,
    Map<String, String> span,
    String reason,
    String key,
  ) async {
    expect(reason, 'repair');
    blocked = true;
  }

  @override
  Future<void> releaseSeat(String branch, String seat, String target) async {
    expect(target, 'block');
    blocked = false;
  }
}

void main() {
  testWidgets('owner confirms an overnight maintenance block and its release', (
    tester,
  ) async {
    final api = RepairApi();
    addTearDown(api.dispose);
    final branch = Branch({
      'id': 'b',
      'role': 'owner',
      'name': 'Central',
      'organizationId': 'o',
      'organization': 'Demo',
      'zone': 'Asia/Kolkata',
      'version': 1,
      'opens': '22:00',
      'closes': '05:00',
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(home: SeatsPage(branch)),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Block for maintenance');
    await tap('Cancel');
    expect(api.blocked, isFalse);
    await tap('Block for maintenance');
    await tap('Confirm block');
    expect(find.textContaining('Maintenance · repair'), findsOneWidget);
    await tap('Remove block');
    await tap('Confirm release');
    expect(api.blocked, isFalse);
  });
  test('local service day crosses month and leap day', () {
    expect(
      serviceWindow(DateTime.utc(2028, 2, 29), '23:30', '03:00')['end'],
      '2028-03-01T03:00',
    );
    expect(
      serviceWindow(DateTime.utc(2028, 2, 29), '01:00', '03:00')['end'],
      '2028-02-29T03:00',
    );
  });
  testWidgets('a conflict refetches alternatives for staff', (tester) async {
    final branch = Branch({
      'id': 'b',
      'role': 'staff',
      'name': 'Central',
      'organizationId': 'org',
      'organization': 'Banyan',
      'zone': 'Asia/Kolkata',
      'version': 1,
      'opens': '21:00',
      'closes': '05:00',
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(RacingApi())],
        child: MaterialApp(home: SeatsPage(branch)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add seat'), findsNothing);
    expect(find.text('Hold for 10 min'), findsNWidgets(2));
    await tester.tap(find.text('Hold for 10 min').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Seat unavailable'), findsOneWidget);
    expect(find.text('Hold for 10 min'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
  });
}
