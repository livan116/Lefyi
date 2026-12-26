import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:lefyi/features/seats.dart';
import 'package:uuid/uuid.dart';

void main() {
  test(
    'Dart client persists a real branch through a fresh session',
    () async {
      final api = WorkspaceApi(endpoint);
      addTearDown(api.dispose);
      await api.login('owner');
      final first = await api.load(null);
      expect(first.branches.length, 2);
      final id = first.branches.last.id;
      expect((await api.load(id)).selected, id);
      if (first.branches.last.opens != '19:30' ||
          first.branches.last.closes != '06:00') {
        await api.saveHours(first.branches.last, '19:30', '06:00');
      }
      await api.logout();
      await api.login('owner');
      final restored = await api.load(null);
      expect(restored.selected, id);
      expect(restored.current!.schedule, '19:30 – 06:00 next day');
      final window = serviceWindow(
        DateTime.now().toUtc().add(const Duration(days: 3)),
        '23:00',
        '01:00',
      );
      Future<Seat?> demo() async => (await api.seats(
        id,
        window,
      )).where((s) => s.label == 'DEMO-01').firstOrNull;
      if (await demo() == null) await api.addSeat(id, 'DEMO-01');
      final seat = (await demo())!;
      if (seat.available) {
        final key = const Uuid().v4();
        final expiry = await api.hold(id, seat.id, window, key);
        expect(expiry, isNotNull);
        expect(await api.hold(id, seat.id, window, key), expiry);
      }
      expect((await demo())!.available, isFalse);
      await api.logout();
      await api.login('staff');
      expect((await api.load(null)).branches.length, 1);
      await api.logout();
    },
    skip: endpoint.isEmpty
        ? 'Run with the local API and LEFYI_API defined'
        : false,
  );
}
