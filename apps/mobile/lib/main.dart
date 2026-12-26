import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/shell.dart';
import 'features/workspace.dart';

void main() {
  if (!demoEnabled) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('Lefyi requires a configured sign-in service.'),
          ),
        ),
      ),
    );
    return;
  }
  runApp(const ProviderScope(child: Lefyi()));
}
