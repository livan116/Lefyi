import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'seats.dart' show dateLabel;
import 'student.dart';
import 'workspace.dart';

class MembershipsPage extends ConsumerStatefulWidget {
  const MembershipsPage(this.branch, this.student, {super.key});
  final Branch branch;
  final Student student;
  @override
  ConsumerState<MembershipsPage> createState() => _MembershipsPageState();
}

class _MembershipsPageState extends ConsumerState<MembershipsPage> {
  Branch get branch => widget.branch;
  Student get student => widget.student;
  bool get owner => branch.role == 'owner' && !student.archived;
  final today = DateTime.now().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  final keys = <String, String>{};
  List<Membership> history = [];
  List<WeeklySeat>? seats;
  DateTime? day;
  String? notice, error;
  bool busy = true, stale = false;
  String get start => dateLabel(day!);
  @override
  void initState() {
    super.initState();
    Future.microtask(() => refresh());
  }

  String label(DateTime date) =>
      '${MaterialLocalizations.of(context).formatMediumDate(date)}, ${date.year}';
  String period(DateTime first, String opens, String closes) {
    final date = DateTime.utc(first.year, first.month, first.day);
    final last = date.add(Duration(days: opens.compareTo(closes) > 0 ? 7 : 6));
    return '${label(date)} at $opens to ${label(last)} at $closes IST';
  }

  Future<void> refresh({WeeklySeat? choice}) async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    setState(() {
      busy = true;
      error = null;
      notice = null;
      seats = null;
    });
    try {
      if (choice != null) {
        final token = keys.putIfAbsent(
          '$start/${choice.id}',
          () => const Uuid().v4(),
        );
        try {
          final saved = await api.admit(
            branch,
            student.id,
            choice.id,
            start,
            token,
          );
          notice = 'Membership confirmed for seat ${saved.seat}.';
          day = null;
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          error = 'This seat or student already has a reservation, or the schedule changed. Check the dates and available seats.';
        }
      }
      if (!mounted) return;
      history = await api.memberships(branch.id, student.id);
      if (day != null && mounted) {
        final options = await api.weeklySeats(branch.id, start);
        stale = options.branchVersion != branch.version;
        if (!stale) seats = options.items;
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final status = e.response?.statusCode;
      if ([401, 403, 404].contains(status)) {
        Navigator.pop(context, true);
        return;
      }
      error = switch (status) {
        422 => 'Select a future date within the next 358 days.',
        429 => 'Try again in a minute.',
        _ =>
          choice != null && notice == null
              ? 'Admission unconfirmed. Refresh the history before retrying.'
              : 'Cannot refresh memberships. Check your connection.',
      };
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> chooseDate() async {
    final result = await showDatePicker(
      context: context,
      initialDate: day ?? today.add(const Duration(days: 1)),
      firstDate: today.add(const Duration(days: 1)),
      lastDate: today.add(const Duration(days: 358)),
    );
    if (result == null || !mounted) return;
    day = result;
    await refresh();
  }

  Future<void> confirm(WeeklySeat seat) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Confirm admission?'),
        content: Text(
          '${student.name} · ${student.code}\n${branch.name} · Seat ${seat.label}\n\n${period(day!, branch.opens!, branch.closes!)}\nDaily hours · ${branch.schedule}\n\nThis reserves seven daily sessions. The pilot week is free (₹0). No payment will be collected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm admission'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await refresh(choice: seat);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Memberships'),
          actions: [
            IconButton(
              onPressed: busy ? null : () => refresh(),
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(student.name, style: theme.textTheme.headlineSmall),
                  Text('${branch.name} · ${student.code}'),
                  const SizedBox(height: 16),
                  if (busy)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Checking memberships',
                    ),
                  if (notice != null)
                    Semantics(liveRegion: true, child: Text(notice!)),
                  if (error != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => refresh(),
                      child: const Text('Retry'),
                    ),
                  ],
                  if (owner) ...[
                    if (stale)
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Hours changed. Refresh branch'),
                      )
                    else if (branch.opens == null)
                      const Text(
                        'Set daily hours on the branch before admitting a student.',
                      )
                    else ...[
                      const SizedBox(height: 12),
                      Text(
                        'Fixed seat · 7 daily sessions · ₹0',
                        style: theme.textTheme.titleMedium,
                      ),
                      Text('Pilot week · ${branch.schedule} IST'),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: busy ? null : chooseDate,
                        icon: const Icon(Icons.calendar_today),
                        label: Text(
                          day == null ? 'Choose start date' : label(day!),
                        ),
                      ),
                      if (seats != null) ...[
                        const SizedBox(height: 12),
                        Text(period(day!, branch.opens!, branch.closes!)),
                        if (seats!.isEmpty)
                          const Text(
                            'No seats available for all seven sessions. Try a different date or add seats.',
                          )
                        else ...[
                          const Text('Choose a seat to review admission'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final s in seats!)
                                OutlinedButton(
                                  onPressed: busy ? null : () => confirm(s),
                                  child: Text(s.label),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ],
                  const SizedBox(height: 24),
                  Text('Membership history', style: theme.textTheme.titleLarge),
                  if (!busy && history.isEmpty && error == null)
                    const Text('No memberships yet.'),
                  for (final m in history)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Seat ${m.seat} · ${m.status}',
                              style: theme.textTheme.titleLarge,
                            ),
                            Text(
                              period(
                                DateTime.parse(m.start),
                                m.opens,
                                m.closes,
                              ),
                            ),
                            Text(
                              'Daily · ${m.opens} – ${m.closes} · ${m.zone}',
                            ),
                            if (m.pricePaise == 0)
                              const Text('Pilot week · ₹0'),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
