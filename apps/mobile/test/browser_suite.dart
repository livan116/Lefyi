import 'workspace_test.dart' as workspace;
import 'seat_layout_test.dart' as layout;
import 'study_focus_test.dart' as focus;

// A single browser suite avoids starting a separate compiler for each page.
void main() {
  workspace.main();
  layout.main();
  focus.main();
}
