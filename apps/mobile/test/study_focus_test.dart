import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/study_focus.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

class FocusApi extends WorkspaceApi {
  FocusApi() : super('http://localhost/');
  String state = 'idle';
  final keys = <String>{};
  @override
  Future<Map<String, dynamic>> focus(
    String branch, {
    String? key,
    Map<String, Object?>? body,
  }) async {
    if (body != null) {
      expect(body['revision'], keys.length);
      expect(keys.add(key!), true);
      state = switch (body['action']) {
        'start' || 'resume' => 'running',
        'pause' => 'paused',
        _ => 'idle',
      };
    }
    return {
      'state': state,
      'revision': keys.length,
      'today': '2030-05-10',
      'exam': '2030-05-14',
      'subject': 'Math',
      'elapsed': 5100,
      'breaks': 20,
      'goal': 45,
      'days': [
        {'day': '2030-05-09', 'seconds': 2700, 'subject': 'Math'},
      ],
    };
  }
}

void main() {
  testWidgets('study timer separates breaks, persists and finishes', (
    tester,
  ) async {
    final api = FocusApi();
    addTearDown(api.dispose);
    final branch = Branch({
      'id': 'b',
      'name': 'Central',
      'organization': 'Hall',
      'organizationId': 'o',
      'role': 'student',
      'zone': 'Asia/Kolkata',
      'version': 1,
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: MaterialApp(home: StudyFocusPage(branch)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('streak · 1 day within'), findsOneWidget);
    expect(find.text('Days until exam · 4'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Math');
    await tester.pump();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Start focus');
    expect(find.text('01:25:00'), findsOneWidget);
    await tap('Take a break');
    expect(find.text('Breaks · 00:00:20'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh timer'));
    await tester.pumpAndSettle();
    await tap('Resume');
    await tap('Finish session');
    expect(api.keys.length, 4);
    expect(find.text('Start focus'), findsOneWidget);
  });
}
