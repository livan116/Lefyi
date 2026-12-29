import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../features/workspace.dart';
import '../features/hours.dart';
import '../features/seats.dart';
import '../features/students.dart';
import '../features/study_focus.dart';
import '../features/dashboard.dart';
import '../features/register.dart';
import '../features/reminders.dart';
import '../features/branch_setup.dart';
import '../features/staff.dart';
import '../features/closures.dart';
import '../features/tickets.dart';
import '../features/lockers.dart';
import '../features/admissions.dart';
import '../features/membership_changes.dart';
import '../features/day_passes.dart';
import '../features/first_hall.dart';

ThemeData theme(bool dark) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff0f766e),
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: dark ? const Color(0xff83ddd1) : const Color(0xff0f766e),
        onPrimary: dark ? const Color(0xff102a2b) : Colors.white,
        surface: dark ? const Color(0xff163334) : Colors.white,
        onSurface: dark ? const Color(0xffedf8f5) : const Color(0xff142b2a),
        onSurfaceVariant: dark
            ? const Color(0xffbfd4cf)
            : const Color(0xff526764),
        outlineVariant: dark
            ? const Color(0xff456360)
            : const Color(0xffd9e3e0),
        error: dark ? const Color(0xffffb4ab) : const Color(0xffb42318),
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? const Color(0xff0b2021)
        : const Color(0xfff5f7f6),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}

final routerProvider = Provider((ref) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Shell()),
      GoRoute(path: '/branches', builder: (_, _) => const Shell(picking: true)),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class Lefyi extends ConsumerWidget {
  const Lefyi({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    debugShowCheckedModeBanner: false,
    title: 'Lefyi',
    theme: theme(false),
    darkTheme: theme(true),
    routerConfig: ref.watch(routerProvider),
  );
}

class Shell extends ConsumerWidget {
  const Shell({super.key, this.picking = false});
  final bool picking;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionProvider);
    final session = ref.read(sessionProvider.notifier);
    final signedIn = ref.read(apiProvider).signedIn;
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final directory = state.asData?.value;
    final branch = directory?.current;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    Future<void> openPage(Widget page) async {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => page),
      );
      if (context.mounted && branch != null && branch.role != 'student') {
        ref.invalidate(dashboardProvider(branch));
      }
    }

    Future<void> choose(Branch b) async {
      await session.open(branch: b.id);
      if (context.mounted) context.go('/');
    }

    final content = <Widget>[
      if (state.isLoading)
        const LinearProgressIndicator(semanticsLabel: 'Loading your workspace')
      else ...[
        if (state.hasError) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              state.error.toString(),
              style: text.bodyLarge?.copyWith(color: colors.error),
            ),
          ),
          const SizedBox(height: 16),
          if (signedIn)
            FilledButton(
              onPressed: () => session.open(),
              child: const Text('Retry'),
            ),
        ],
        if (!signedIn) ...[
          Text('Choose a demo role', style: text.headlineSmall),
          const SizedBox(height: 8),
          const Text('Explore branch access using local sample accounts.'),
          const SizedBox(height: 24),
          for (final role in [
            'Owner',
            'Staff',
            'Student',
            'New hire',
            'New owner',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FilledButton.tonal(
                onPressed: () => session.open(
                  actor: switch (role) {
                    'New hire' => 'recruit',
                    'New owner' => 'founder',
                    _ => role.toLowerCase(),
                  },
                ),
                child: Text(role),
              ),
            ),
        ] else if (directory != null) ...[
          if (ref.read(apiProvider).recruit)
            TextButton.icon(
              icon: const Icon(Icons.mail_outline),
              label: const Text('My invitations'),
              onPressed: () async {
                final id = await Navigator.push<String>(
                  context,
                  MaterialPageRoute(builder: (_) => const StaffPage()),
                );
                if (context.mounted && id != null) {
                  await session.open(branch: id);
                  if (context.mounted) context.go('/');
                }
              },
            ),
          if (branch != null && !picking) ...[
            Text(
              branch.organization,
              style: text.titleMedium?.copyWith(color: colors.primary),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(branch.name, style: text.headlineMedium),
                TextButton.icon(
                  onPressed: () => context.go('/branches'),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Switch branch'),
                ),
              ],
            ),
            Text('Access level · ${branch.role}'),
            if (branch.role == 'student') Text('Time zone · ${branch.zone}'),
            if (branch.role != 'student') Dashboard(branch),
            if (branch.role == 'student')
              TextButton.icon(
                onPressed: () => openPage(RemindersPage(branch)),
                icon: const Icon(Icons.notifications_outlined),
                label: const Text('Payment reminders'),
              ),
            const SizedBox(height: 12),
            Text(branch.schedule, style: text.titleMedium),
            TextButton.icon(
              onPressed: () => openPage(ClosuresPage(branch)),
              icon: const Icon(Icons.event_busy),
              label: const Text('Branch holidays'),
            ),
            if (branch.role == 'owner')
              TextButton.icon(
                icon: const Icon(Icons.schedule),
                label: const Text('Set daily hours'),
                onPressed: () async {
                  final refresh = await showDialog<bool>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => HoursDialog(branch),
                  );
                  if (refresh == true && context.mounted) await session.open();
                },
              ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => openPage(StudentsPage(branch)),
              icon: Icon(
                branch.role == 'student'
                    ? Icons.person_outline
                    : Icons.people_outline,
              ),
              label: Text(branch.role == 'student' ? 'My profile' : 'Students'),
            ),
            if (branch.role == 'student')
              TextButton.icon(
                onPressed: () => openPage(StudyFocusPage(branch)),
                icon: const Icon(Icons.timer_outlined),
                label: const Text('Study focus'),
              ),
            if (branch.role != 'student')
              TextButton.icon(
                onPressed: () => openPage(AdmissionsPage(branch)),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Admissions & waitlist'),
              ),
            if (branch.role == 'owner')
              TextButton.icon(
                onPressed: () => openPage(ChangeInbox(branch)),
                icon: const Icon(Icons.pending_actions),
                label: const Text('Freeze & transfer requests'),
              ),
            if (branch.role == 'owner')
              TextButton.icon(
                onPressed: () => openPage(DayPassPage(branch)),
                icon: const Icon(Icons.confirmation_number_outlined),
                label: const Text('Day passes'),
              ),
            TextButton.icon(
              onPressed: () => openPage(LockersPage(branch)),
              icon: const Icon(Icons.lock_outline),
              label: const Text('Lockers'),
            ),
            TextButton.icon(
              onPressed: () => openPage(TicketsPage(branch)),
              icon: const Icon(Icons.support_agent),
              label: const Text('Service tickets'),
            ),
            const SizedBox(height: 12),
            if (branch.role != 'student' && branch.opens != null)
              FilledButton.icon(
                onPressed: () => openPage(SeatsPage(branch)),
                icon: const Icon(Icons.event_seat_outlined),
                label: const Text('Seats'),
              ),
            if (branch.role != 'student')
              TextButton.icon(
                icon: const Icon(Icons.point_of_sale),
                onPressed: () => openPage(RegisterPage(branch)),
                label: const Text('Daily cash close'),
              ),
            if (branch.role == 'owner')
              TextButton.icon(
                icon: const Icon(Icons.group_add_outlined),
                onPressed: () => openPage(StaffPage(branch: branch)),
                label: const Text('Staff invitations'),
              ),
            if (branch.role == 'owner')
              TextButton.icon(
                icon: const Icon(Icons.add_business_outlined),
                label: const Text('Add branch'),
                onPressed: () async {
                  final id = await Navigator.push<String>(
                    context,
                    MaterialPageRoute(builder: (_) => BranchSetup(branch)),
                  );
                  if (context.mounted && id != null) {
                    await session.open(branch: id);
                  }
                },
              ),
          ] else ...[
            Text(
              directory.branches.isEmpty
                  ? 'No branch access'
                  : 'Choose a branch',
              style: text.headlineSmall,
            ),
            const SizedBox(height: 16),
            if (directory.branches.isEmpty && ref.read(apiProvider).founder)
              FilledButton(
                onPressed: () async {
                  final id = await Navigator.push<String>(
                    context,
                    MaterialPageRoute(builder: (_) => const FirstHall()),
                  );
                  if (context.mounted && id != null) {
                    await session.open(branch: id);
                    if (context.mounted) context.go('/');
                  }
                },
                child: const Text('Set up your hall'),
              )
            else if (directory.branches.isEmpty)
              const Text('Ask the hall owner to check your access.'),
            for (final b in directory.branches)
              Card(
                elevation: 0,
                color: colors.surface,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: ListTile(
                  onTap: () => choose(b),
                  title: Text(b.name),
                  subtitle: Text('${b.organization}\n${b.role}'),
                  trailing: Icon(
                    b.id == branch?.id
                        ? Icons.check_circle_outline
                        : Icons.chevron_right,
                    semanticLabel: b.id == branch?.id
                        ? 'Current branch'
                        : 'Open',
                  ),
                ),
              ),
          ],
          TextButton(
            onPressed: () => session.open(),
            child: const Text('Refresh access'),
          ),
        ],
        if (signedIn && directory == null)
          TextButton(
            onPressed: () async {
              await session.logout();
              if (context.mounted) context.go('/');
            },
            child: const Text('Sign out'),
          ),
      ],
    ];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: colors.brightness == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.all(wide ? 40 : 24),
                children: [
                  if (directory != null)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Lefyi · Local demo',
                          style: text.titleMedium?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            await session.logout();
                            if (context.mounted) context.go('/');
                          },
                          child: const Text('Sign out'),
                        ),
                      ],
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: const Color(0xff102a2b),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Lefyi',
                            style: text.headlineLarge?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Local demo',
                            style: TextStyle(color: Color(0xfff2d092)),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 32),
                  ...content,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
