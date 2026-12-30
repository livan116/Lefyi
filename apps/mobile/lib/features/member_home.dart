import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/design.dart';
import 'attendance.dart';
import 'memberships.dart';
import 'student.dart';
import 'students.dart';
import 'study_focus.dart';
import 'workspace.dart';

typedef OpenMemberPage = Future<void> Function(Widget);
final memberHomeProvider = FutureProvider.autoDispose
    .family<({Student student, Membership? term})?, Branch>((ref, b) async {
      final api = ref.watch(apiProvider);
      final student = await api.myProfile(b.id);
      if (student == null) {
        return null;
      }
      final terms = await api.memberships(b.id, student.id);
      final future = terms.where((m) => m.status == 'scheduled').toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      return (
        student: student,
        term:
            terms.where((m) => m.status == 'active').firstOrNull ??
            future.firstOrNull,
      );
    }, retry: (_, _) => null);

void showMembership(
  BuildContext context,
  WidgetRef ref,
  Branch branch,
  OpenMemberPage open,
) {
  final profile = ref.read(memberHomeProvider(branch)).asData?.value;
  if (profile == null) {
    open(StudentsPage(branch));
    return;
  }
  open(MembershipsPage(branch, profile.student));
}

class MemberHome extends ConsumerWidget {
  const MemberHome(this.branch, this.open, {super.key});
  final Branch branch;
  final OpenMemberPage open;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(memberHomeProvider(branch));
    final t = Theme.of(context).textTheme;
    if (value.isLoading) {
      return const LinearProgressIndicator(
        semanticsLabel: 'Loading membership',
      );
    }
    if (value.hasError) {
      return ToolRetry(
        onPressed: () => ref.invalidate(memberHomeProvider(branch)),
      );
    }
    final profile = value.requireValue;
    final term = profile?.term;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          color: ink,
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.badge_outlined, color: honey),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        term == null
                            ? 'Membership'
                            : term.status == 'active'
                            ? 'Active membership'
                            : 'Upcoming membership',
                        style: t.labelLarge!.copyWith(color: mint),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  profile?.student.name ?? 'Profile not linked',
                  style: t.headlineSmall!.copyWith(color: Colors.white),
                ),
                if (term != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '${term.planName} · ${term.floating ? 'Floating seat' : 'Seat ${term.seat}'}',
                    style: t.titleMedium!.copyWith(color: honey),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '${term.opens} – ${term.closes}${term.opens.compareTo(term.closes) > 0 ? ' next day' : ''} IST',
                    style: const TextStyle(color: Colors.white),
                  ),
                  Text(
                    "${term.start} to ${DateTime.parse(term.endExclusive).subtract(const Duration(days: 1)).toIso8601String().substring(0, 10)}",
                    style: const TextStyle(color: Colors.white),
                  ),
                ] else
                  Text(
                    profile == null
                        ? 'Ask reception to link your student code.'
                        : 'No current or upcoming membership.',
                    style: const TextStyle(color: Colors.white),
                  ),
              ],
            ),
          ),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => open(StudyFocusPage(branch)),
              icon: const Icon(Icons.timer_outlined),
              label: const Text('Study focus'),
            ),
            if (profile != null)
              OutlinedButton.icon(
                onPressed: () => open(AttendancePage(branch, profile.student)),
                icon: const Icon(Icons.qr_code),
                label: const Text('Attendance'),
              ),
          ],
        ),
      ],
    );
  }
}

class ToolRetry extends StatelessWidget {
  const ToolRetry({super.key, required this.onPressed});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      title: const Text('Could not load your membership.'),
      trailing: TextButton(onPressed: onPressed, child: const Text('Retry')),
    ),
  );
}
