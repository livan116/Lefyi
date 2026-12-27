import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/students.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class DirectoryApi extends WorkspaceApi {
  DirectoryApi() : super('http://localhost/');
  Student? saved;
  @override
  Future<StudentPage> students(
    String branch, {
    required String query,
    required bool archived,
    String? after,
  }) async {
    final row = saved;
    return (
      items: <Student>[
        if (row != null && row.archived == archived && row.name.contains(query))
          row,
      ],
      next: null,
    );
  }

  @override
  Future<Student> createStudent(
    String branch,
    String code,
    String name,
    String? phone,
    String key,
  ) async {
    return saved = Student({
      'id': 'x',
      'code': code,
      'name': name,
      'phone': phone,
      'archived': false,
      'version': 1,
    });
  }

  @override
  Future<Student> updateStudent(
    String branch,
    Student current,
    String name,
    String? phone,
    bool archived,
  ) async {
    return saved = Student({
      'id': current.id,
      'code': current.code,
      'name': name,
      'phone': phone,
      'archived': archived,
      'version': current.version + 1,
    });
  }

  @override
  Future<Student?> myProfile(String branch) async => saved;
}

void main() {
  Future<DirectoryApi> open(WidgetTester tester, String role) async {
    final api = DirectoryApi();
    addTearDown(api.dispose);
    final branch = Branch({
      'id': 'a',
      'organizationId': 'org',
      'organization': 'Banyan',
      'name': 'Central',
      'role': role,
      'zone': 'Asia/Kolkata',
      'version': 1,
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(home: StudentsPage(branch)),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets(
    'student has a private empty profile without directory controls',
    (tester) async {
      await open(tester, 'student');
      expect(find.textContaining('No linked profile'), findsOneWidget);
      expect(find.text('Add student'), findsNothing);
      expect(find.byType(TextField), findsNothing);
    },
  );
  testWidgets('staff validate, create, archive and restore at compact width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 820);
    addTearDown(tester.view.reset);
    final api = await open(tester, 'staff');
    Future<void> press(String label) async {
      final finder = find.text(label).last;
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await press('Add student');
    await press('Save');
    expect(find.textContaining('Enter a name'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'S-01');
    await tester.enterText(find.byType(TextFormField).at(1), 'Demo Name');
    await press('Save');
    expect(api.saved!.code, 'S-01');
    await press('Demo Name');
    await press('Archive');
    await press('Archive');
    expect(api.saved!.archived, true);
    expect(find.text('Demo Name'), findsNothing);
    await press('Archived');
    await press('Demo Name');
    await press('Restore');
    await press('Restore');
    expect(api.saved!.archived, false);
  });
}
