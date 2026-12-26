import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/workspace.dart';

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
      await api.saveHours(first.branches.last, '19:30', '06:00');
      await api.logout();
      await api.login('owner');
      final restored = await api.load(null);
      expect(restored.selected, id);
      expect(restored.current!.schedule, '19:30 – 06:00 next day');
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
