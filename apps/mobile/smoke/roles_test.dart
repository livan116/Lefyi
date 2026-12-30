import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/app/shell.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

// This separate process runs after api_test.dart seeds the local sandbox.
class _LoopbackBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  if (endpoint != 'http://127.0.0.1:3100/api/v1/') {
    throw StateError('Run against the local Lefyi sandbox only.');
  }
  _LoopbackBinding();
  testWidgets('staff and student share a branch but have different access', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: Lefyi()));

    Future<Finder> visible(String text) async {
      final match = find.textContaining(text);
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (match.evaluate().isNotEmpty) {
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump(const Duration(milliseconds: 400));
          if (match.evaluate().isEmpty) continue;
          return match.first;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      fail(
        'Missing $text. Visible labels: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data)}',
      );
    }

    Future<void> tap(String label) async {
      if (label == 'Sign out' || label == 'Switch branch') {
        // Finish the route pop before addressing the lazy home list.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final home = find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        );
        if (home.evaluate().isNotEmpty) {
          tester.state<ScrollableState>(home.first).position.jumpTo(0);
          await tester.pump();
        }
      }
      if (label == 'Staff invitations' || label == 'Daily cash close') {
        await visible('Reserved now');
        await tester.scrollUntilVisible(find.text(label), 150);
        await tester.pump(const Duration(milliseconds: 400));
      }
      final control = await visible(label);
      await tester.ensureVisible(control);
      await tester.pump();
      expect(control.hitTestable(), findsOneWidget, reason: label);
      await tester.tap(control);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> central(String role) async {
      await tap(role);
      await visible('Sign out');
      if (find.text('Switch branch').evaluate().isNotEmpty) {
        await tap('Switch branch');
      }
      await visible('Choose a branch');
      expect(find.text('Lakeside'), findsNothing);
      await tap('Banyan Study Hall');
      await visible('Access level');
      expect(find.text('Central').hitTestable(), findsOneWidget);
    }

    await central('Staff');
    await visible('Checked in');
    expect(find.text('Hall collections'), findsNothing);
    await tap('Daily cash close');
    await visible('Cash received ·');
    await tester.pageBack();
    await visible('Access level');
    await tap('Students');
    await visible('DEMO-001');
    await tester.enterText(find.byType(TextField), 'RECEPTION');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await visible('TEST-RECEPTION');
    expect(find.textContaining('DEMO-001'), findsNothing);
    await tester.pageBack();
    await tap('Sign out');
    await central('Student');
    expect(find.text('Checked in'), findsNothing);
    await tap('Branch holidays');
    await visible('Full-day closures');
    expect(find.text('Add holiday'), findsNothing);
    await tester.pageBack();
    await visible('Access level');
    await tap('My profile');
    await visible('DEMO-001');
    expect(find.textContaining('TEST-RECEPTION'), findsNothing);
    await tap('My membership');
    await visible('Seat PILOT-01');
    await tester.pageBack();
    await tap('Attendance');
    await visible('Recent visits');
    await tester.pageBack();
    await visible('My membership');
    await tester.pageBack();
    await tap('Sign out');
    await visible('Choose a demo role');

    // The regular HTTP suite leaves the owner at Lakeside.
    await tap('Owner');
    await tap('Switch branch');
    await tap('Test Annex');
    await visible('Reserved now');
    await visible('Hall collections');
    await visible('Outstanding');
    await tap('Staff invitations');
    // A previous interrupted loopback run may have left an invitation.
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('Invite new hire').evaluate().isNotEmpty) break;
      if (find.text('Cancel invitation').evaluate().isNotEmpty) {
        await tap('Cancel invitation');
        await visible('Cancel invitation?');
        await tester.tap(
          find.widgetWithText(FilledButton, 'Cancel invitation'),
        );
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
    }
    await tap('Invite new hire');
    await visible('Pending');
    await tester.pageBack();
    await tap('Sign out');
    await tap('New hire');
    await tap('My invitations');
    await visible('Test Annex');
    await tap('Accept invitation');
    await visible('Access level · staff');
    await visible('Test Annex');
    await tap('Sign out');
    await tap('Owner');
    await visible('Test Annex');
    await tap('Staff invitations');
    await visible('Staff access active');
    await tap('Revoke access');
    await visible('Revoke access?');
    await tester.tap(find.widgetWithText(FilledButton, 'Revoke access'));
    await visible('Invite new hire');
    await tester.pageBack();
    await tap('Switch branch');
    await tap('Lakeside');
    await visible('Access level · owner');
    await tap('Sign out');
    await tap('New hire');
    await visible('No branch access');
    await tap('Sign out');
    await visible('Choose a demo role');
  });
}
