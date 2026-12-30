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

import 'design.dart';
import 'entry.dart';
import 'home_frame.dart';
import '../features/dues.dart';
import '../features/member_home.dart';
export 'design.dart' show theme;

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

class Shell extends ConsumerStatefulWidget {
  const Shell({super.key, this.picking = false});
  final bool picking;
  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  final controller = ScrollController(keepScrollOffset: false);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionProvider);
    final session = ref.read(sessionProvider.notifier);
    final api = ref.read(apiProvider);
    final t = Theme.of(context);
    final colors = t.colorScheme;
    final text = t.textTheme;
    final directory = state.asData?.value;
    final branch = directory?.current;
    final width = MediaQuery.sizeOf(context).width;
    final nav = <Tool>[];
    final expanded =
        width >= 1080 && MediaQuery.textScalerOf(context).scale(14) < 20;
    Future<void> openPage(Widget page) async {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => page),
      );
      if (mounted && branch != null) {
        if (branch.role == 'student') {
          ref.invalidate(memberHomeProvider(branch));
        } else {
          ref.invalidate(dashboardProvider(branch));
        }
      }
    }

    Future<void> choose(Branch b) async {
      await session.open(branch: b.id);
      if (context.mounted) {
        context.go('/');
      }
    }

    Future<void> logout() async {
      await session.logout();
      if (context.mounted) {
        context.go('/');
      }
    }

    Widget page;
    if (state.isLoading) {
      page = const SafeArea(
        child: Center(
          child: CircularProgressIndicator(
            semanticsLabel: 'Loading your workspace',
          ),
        ),
      );
    } else if (!api.signedIn) {
      page = Entry(
        onLogin: (actor) => session.open(actor: actor),
        error: state.hasError ? state.error.toString() : null,
      );
    } else {
      final content = <Widget>[];
      if (state.hasError) {
        content.addAll([
          Semantics(
            liveRegion: true,
            child: Text(
              state.error.toString(),
              style: text.bodyLarge?.copyWith(color: colors.error),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => session.open(),
            child: const Text('Retry'),
          ),
        ]);
      } else if (directory != null) {
        if (api.recruit) {
          content.add(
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
                  if (context.mounted) {
                    context.go('/');
                  }
                }
              },
            ),
          );
        }
        if (branch != null && !widget.picking) {
          final student = branch.role == 'student';
          final owner = branch.role == 'owner';
          final profile = tool(
            student ? 'My profile' : 'Students',
            student ? Icons.person_outline : Icons.people_outline,
            () => openPage(StudentsPage(branch)),
          );
          final study = tool(
            'Study',
            Icons.timer_outlined,
            () => openPage(StudyFocusPage(branch)),
          );
          final cash = tool(
            'Daily cash close',
            Icons.point_of_sale,
            () => openPage(RegisterPage(branch)),
          );
          final admissions = tool(
            'Admissions & waitlist',
            Icons.person_add_alt,
            () => openPage(AdmissionsPage(branch)),
          );
          final spaces = tool(
            'Lockers',
            Icons.lock_outline,
            () => openPage(LockersPage(branch)),
          );
          final tickets = tool(
            'Service tickets',
            Icons.support_agent,
            () => openPage(TicketsPage(branch)),
          );
          final hours = tool('Set daily hours', Icons.schedule, () async {
            final refresh = await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (_) => HoursDialog(branch),
            );
            if (refresh == true && context.mounted) {
              await session.open();
            }
          });
          final more = <ToolGroup>[
            ToolGroup(student ? 'Student services' : 'Operations', [
              if (student)
                tool(
                  'Payment reminders',
                  Icons.notifications_outlined,
                  () => openPage(RemindersPage(branch)),
                ),
              if (!student) admissions,
              if (!student) cash,
              if (owner)
                tool(
                  'Freeze & transfer requests',
                  Icons.pending_actions,
                  () => openPage(ChangeInbox(branch)),
                ),
              if (owner)
                tool(
                  'Day passes',
                  Icons.confirmation_number_outlined,
                  () => openPage(DayPassPage(branch)),
                ),
              spaces,
              tickets,
            ]),
            ToolGroup('Branch details', [
              tool(
                'Branch holidays',
                Icons.event_busy,
                () => openPage(ClosuresPage(branch)),
              ),
              if (owner) hours,
              if (owner)
                tool(
                  'Staff invitations',
                  Icons.group_add_outlined,
                  () => openPage(StaffPage(branch: branch)),
                ),
              if (owner)
                tool('Add branch', Icons.add_business_outlined, () async {
                  final id = await Navigator.push<String>(
                    context,
                    MaterialPageRoute(builder: (_) => BranchSetup(branch)),
                  );
                  if (context.mounted && id != null) {
                    await session.open(branch: id);
                  }
                }),
            ]),
          ];
          nav.addAll([
            if (student) ...[
              tool(
                'Membership',
                Icons.badge_outlined,
                () => showMembership(context, ref, branch, openPage),
              ),
              study,
              profile,
            ] else ...[
              profile,
              if (branch.opens != null)
                tool(
                  'Seats',
                  Icons.event_seat_outlined,
                  () => openPage(SeatsPage(branch)),
                ),
              tool(
                'Payments',
                Icons.account_balance_wallet_outlined,
                () => owner ? openPage(DuesPage(branch)) : cash.run(),
              ),
            ],
            tool('More', Icons.grid_view_outlined, () async {
              final choice = await showModalBottomSheet<Tool>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (ctx) => SafeArea(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * .78,
                    ),
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                      children: [
                        Text(branch.name, style: text.headlineSmall),
                        for (final group in more)
                          ToolGroup(group.title, [
                            for (final item in group.tools)
                              tool(
                                item.label,
                                item.icon,
                                () => Navigator.pop(ctx, item),
                              ),
                          ]),
                      ],
                    ),
                  ),
                ),
              );
              if (context.mounted && choice != null) {
                choice.run();
              }
            }),
          ]);
          content.addAll([
            Text(
              branch.organization,
              style: text.titleSmall?.copyWith(color: colors.primary),
            ),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(branch.name, style: text.headlineMedium),
                OutlinedButton.icon(
                  onPressed: () => context.go('/branches'),
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: const Text('Switch branch'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Access level · ${branch.role}', style: text.bodySmall),
                Text(branch.schedule, style: text.bodySmall),
                if (student)
                  Text('Time zone · ${branch.zone}', style: text.bodySmall),
              ],
            ),
            const SizedBox(height: 14),
            if (expanded)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 8,
                    child: student
                        ? MemberHome(branch, openPage)
                        : Dashboard(branch),
                  ),
                  const SizedBox(width: 28),
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: more,
                    ),
                  ),
                ],
              )
            else ...[
              if (student) MemberHome(branch, openPage) else Dashboard(branch),
              ...more,
            ],
          ]);
        } else {
          content.addAll([
            Icon(Icons.storefront_outlined, size: 36, color: colors.primary),
            const SizedBox(height: 14),
            Text(
              directory.branches.isEmpty
                  ? 'No branch access'
                  : 'Choose a branch',
              style: text.headlineMedium,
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
                  leading: CircleAvatar(
                    backgroundColor: colors.primaryContainer,
                    foregroundColor: colors.onPrimaryContainer,
                    child: const Icon(Icons.apartment_rounded),
                  ),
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
          ]);
        }
        content.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: TextButton.icon(
              onPressed: () => session.open(),
              icon: const Icon(Icons.sync, size: 18),
              label: const Text('Refresh access'),
            ),
          ),
        );
      }
      page = HomeFrame(
        logout: logout,
        navigation: nav,
        top: controller,
        content: Align(
          alignment: nav.isEmpty ? Alignment.center : Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: nav.isEmpty
                  ? 560
                  : expanded
                  ? 1240
                  : 760,
            ),
            child: Reveal(
              key: ValueKey((branch?.id, widget.picking)),
              child: ListView(
                controller: controller,
                shrinkWrap: nav.isEmpty,
                padding: EdgeInsets.all(width >= 740 ? 32 : 16),
                children: nav.isEmpty
                    ? content
                    : [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: content,
                        ),
                      ],
              ),
            ),
          ),
        ),
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: colors.brightness == Brightness.light
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      child: Scaffold(body: page),
    );
  }
}
