import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/app/design.dart';
import 'package:lefyi/app/shell.dart' show Lefyi;
import 'package:lefyi/features/workspace.dart';
import 'package:material_ui/material_ui.dart';

import 'workspace_test.dart' show TestApi;

void main() {
  test(
    'light and dark body, accent, and muted text meet contrast requirements',
    () {
      for (final dark in [false, true]) {
        final t = theme(dark);
        final c = t.colorScheme;
        for (final pair in [
          (c.onSurface, c.surface),
          (c.onSurfaceVariant, t.scaffoldBackgroundColor),
          (c.primary, c.surface),
          (c.onPrimaryContainer, c.primaryContainer),
          (honey, ink),
          (mint, ink),
        ]) {
          final a = pair.$1.computeLuminance() + 0.05,
              b = pair.$2.computeLuminance() + 0.05;
          expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
        }
      }
    },
  );
  testWidgets('reduced motion leaves content visible immediately', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Reveal(child: SizedBox.square(dimension: 40)),
      ),
    );
    expect(find.byType(Opacity), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
  testWidgets('dark owner navigation opens and dismisses branch tools', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final api = TestApi()
      ..selected = 'a'
      ..opens = '08:00'
      ..closes = '18:00';
    addTearDown(api.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiProvider.overrideWithValue(api)],
        child: const Lefyi(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Owner'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Seats'), findsOneWidget);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Admissions & waitlist'),
      ),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Central'), findsOneWidget);
  });
}
