import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/floating.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class RaceApi extends WorkspaceApi {
  RaceApi() : super('http://localhost/');
  bool taken = false;
  @override
  Future<SessionSeats> sessionSeats(
    String branch,
    String member,
    String day, {
    String? seat,
    String? key,
  }) async {
    if (seat == 'A') {
      taken = true;
      throw DioException(
        requestOptions: RequestOptions(),
        response: Response(requestOptions: RequestOptions(), statusCode: 409),
      );
    }
    return (
      booked: seat,
      items: [
        for (final id in [if (!taken) 'A', 'B'])
          WeeklySeat({'id': id, 'label': id}),
      ],
    );
  }
}

void main() {
  testWidgets(
    'a lost floating race refreshes seats and allows a second selection',
    (tester) async {
      final api = RaceApi();
      addTearDown(api.dispose);
      final branch = Branch({
        'id': 'b',
        'name': 'Central',
        'organization': 'Example',
        'organizationId': 'org',
        'version': 1,
        'zone': 'Asia/Kolkata',
        'role': 'student',
      });
      final member = Membership({
        'id': 'm',
        'seatId': null,
        'seat': 'Floating',
        'start': '2030-02-01',
        'endExclusive': '2030-02-05',
        'opens': '22:00',
        'closes': '03:00',
        'status': 'scheduled',
        'zone': branch.zone,
        'pricePaise': 0,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [apiProvider.overrideWithValue(api)],
          child: MaterialApp(home: FloatingPage(branch, member)),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('A');
      await tap('Book seat');
      expect(find.text('A'), findsNothing);
      expect(find.textContaining('just booked'), findsOneWidget);
      await tap('B');
      await tap('Book seat');
      expect(find.text('Confirmed · Seat B'), findsOneWidget);
    },
  );
}
