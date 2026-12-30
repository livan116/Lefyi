import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';
import 'seat_layout.dart';

String dateLabel(DateTime day) => day.toIso8601String().substring(0, 10);
Map<String, String> serviceWindow(DateTime day, String start, String end) {
  final midnight = DateTime.utc(day.year, day.month, day.day);
  final next = end.compareTo(start) < 0
      ? midnight.add(const Duration(days: 1))
      : midnight;
  return {
    'start': '${dateLabel(day)}T$start',
    'end': '${dateLabel(next)}T$end',
  };
}

class SeatsPage extends ConsumerStatefulWidget {
  const SeatsPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<SeatsPage> createState() => _SeatsPageState();
}

class _SeatsPageState extends ConsumerState<SeatsPage> {
  final label = TextEditingController();
  final form = GlobalKey<FormState>();
  final pending = <String, String>{};
  late final first = DateTime.now().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  late DateTime date = first.add(const Duration(days: 1));
  late String start = widget.branch.opens!, end = widget.branch.closes!;
  Branch get branch => widget.branch;
  Map<String, String> get span => serviceWindow(date, start, end);
  List<Seat>? seats;
  final pages = <String?>[null];
  final scroll = ScrollController();
  bool busy = false;
  String? error, notice;
  @override
  void initState() {
    super.initState();
    Future.microtask(() => refresh());
  }

  @override
  void dispose() {
    label.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> refresh({
    Seat? hold,
    bool add = false,
    Seat? change,
    String? reason,
    bool reset = false,
  }) async {
    if (!mounted || busy) return;
    final api = ref.read(apiProvider);
    if (reset || add) pages.length = 1;
    setState(() {
      busy = true;
      error = null;
      notice = null;
      seats = null;
    });
    try {
      if (add) {
        await api.addSeat(branch.id, label.text.trim());
        if (!mounted) return;
        label.clear();
        notice = 'Seat added.';
      }
      if (hold != null) {
        final key = '${hold.id}:${span['start']}:${span['end']}';
        try {
          final until = await api.hold(
            branch.id,
            hold.id,
            span,
            pending.putIfAbsent(key, () => const Uuid().v4()),
          );
          pending.remove(key);
          final local = until?.toUtc().add(
            const Duration(hours: 5, minutes: 30),
          );
          notice = local == null
              ? 'Hold expired. Check availability.'
              : '${hold.label} held until ${local.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} IST. No booking confirmed.';
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          pending.remove(key);
          error = 'Seat unavailable. Choose another available seat.';
        }
      }
      if (change != null) {
        final key = '${change.id}/$reason/$span';
        try {
          if (reason == null) {
            await api.releaseSeat(branch.id, change.id, change.releaseId!);
            notice = 'Interval released for ${change.label}.';
          } else {
            await api.blockSeat(
              branch.id,
              change.id,
              span,
              reason,
              pending.putIfAbsent(key, () => const Uuid().v4()),
            );
            pending.remove(key);
            notice = 'Maintenance request saved. Check the current seat status below.';
          }
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          pending.remove(key);
          error = 'This interval changed or overlaps another booking. Check the updated availability.';
        }
      }
      if (mounted) {
        seats = await api.seats(branch.id, {...span, 'after': ?pages.last});
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      if ([401, 403, 404].contains(code)) {
        ref.read(sessionProvider.notifier).open();
        Navigator.pop(context);
        return;
      }
      error = switch (code) {
        409 => 'Seat label already exists. Use a unique label.',
        422 => 'Choose a future interval within daily hours and check branch holidays.',
        400 => 'Check the label and times.',
        429 => 'Too many requests. Wait a minute before retrying.',
        _ => 'Could not verify availability. Refresh before retrying.',
      };
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: first,
      lastDate: first.add(const Duration(days: 364)),
    );
    if (!mounted || selected == null) return;
    date = selected;
    await refresh(reset: true);
  }

  Future<void> time(bool opening) async {
    final value = (opening ? start : end).split(':');
    final result = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(value.first),
        minute: int.parse(value.last),
      ),
    );
    if (!mounted || result == null) return;
    final chosen =
        '${result.hour.toString().padLeft(2, '0')}:${result.minute.toString().padLeft(2, '0')}';
    if (opening) {
      start = chosen;
    } else {
      end = chosen;
    }
    await refresh(reset: true);
  }

  Future<void> manage(Seat seat) async {
    final release = seat.releaseId != null;
    String reason = 'repair';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(
          release
              ? 'Release ${seat.label}?'
              : 'Block ${seat.label} for maintenance?',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              release
                  ? '${seat.busyFrom} to ${seat.busyUntil} IST'
                  : '${span["start"]} to ${span["end"]} IST',
            ),
            Text(
              release
                  ? 'The entire interval shown above will become bookable.'
                  : 'This prevents new bookings during the selected interval. Existing bookings cannot be displaced.',
            ),
            if (!release)
              DropdownButtonFormField<String>(
                initialValue: reason,
                decoration: const InputDecoration(labelText: 'Reason'),
                items: [
                  for (final r in ['repair', 'cleaning', 'safety', 'equipment'])
                    DropdownMenuItem(value: r, child: Text(r)),
                ],
                onChanged: (v) => reason = v!,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(release ? 'Confirm release' : 'Confirm block'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await refresh(change: seat, reason: release ? null : reason);
    }
  }

  void turnPage({String? next}) {
    if (next == null) {
      pages.removeLast();
    } else {
      pages.add(next);
    }
    if (scroll.hasClients) scroll.jumpTo(0);
    refresh();
  }

  @override
  Widget build(BuildContext context) {
    final list = seats;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Seats'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.grid_view),
            label: const Text('Seat map'),
            onPressed: busy || list == null
                ? null
                : () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => SeatLayoutPage(branch, span),
                      ),
                    );
                    if (mounted) {
                      await refresh();
                    }
                  },
          ),
        ],
      ),
      body: PageBody(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  branch.name,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text('Daily hours · ${branch.schedule} IST'),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: busy ? null : pickDate,
                      child: Text(dateLabel(date)),
                    ),
                    OutlinedButton(
                      onPressed: busy ? null : () => time(true),
                      child: Text('From $start'),
                    ),
                    OutlinedButton(
                      onPressed: busy ? null : () => time(false),
                      child: Text(
                        'To $end${start.compareTo(end) > 0 ? " next day" : ""}',
                      ),
                    ),
                  ],
                ),
                if (branch.role == 'owner') ...[
                  const SizedBox(height: 16),
                  Form(
                    key: form,
                    child: TextFormField(
                      controller: label,
                      enabled: !busy,
                      decoration: const InputDecoration(
                        labelText: 'New seat label',
                        hintText: 'A-01',
                        errorMaxLines: 2,
                      ),
                      validator: (s) =>
                          RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9-]{0,15}$')
                              .hasMatch(s?.trim() ?? '')
                          ? null
                          : 'Use 1–16 letters, numbers or hyphens. Start with a letter or number.',
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () {
                            if (form.currentState!.validate()) {
                              refresh(add: true);
                            }
                          },
                    child: const Text('Add seat'),
                  ),
                ],
                const SizedBox(height: 16),
                if (notice != null)
                  Semantics(liveRegion: true, child: Text(notice!)),
                if (error != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (busy)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Checking seats',
                  )
                else
                  TextButton(
                    onPressed: () => refresh(),
                    child: const Text('Refresh availability'),
                  ),
                if (list != null) ...[
                  if (list.isEmpty)
                    const Text('No seats configured.')
                  else
                    Text(
                      '${list.where((s) => s.available).length} available of ${list.length} shown',
                    ),
                  if (pages.length > 1 || list.length == 100)
                    Text('Page ${pages.length}'),
                  for (final seat in list)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          children: [
                            Text(
                              seat.label,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (seat.layout != null) Text(seat.details),
                            if (seat.available)
                              FilledButton(
                                onPressed: () => refresh(hold: seat),
                                child: const Text('Hold for 10 min'),
                              )
                            else ...[
                              Text(switch (seat.state) {
                                'blocked' =>
                                  'Maintenance · ${seat.reason ?? "blocked"}',
                                'hold' => 'On hold',
                                'reserved' => 'Reserved',
                                _ => 'Unavailable',
                              }),
                              if (seat.busyFrom != null)
                                Text(
                                  '${seat.busyFrom} to ${seat.busyUntil} IST',
                                ),
                            ],
                            if (seat.available && branch.role == 'owner')
                              TextButton(
                                onPressed: () => manage(seat),
                                child: const Text('Block for maintenance'),
                              ),
                            if (seat.releaseId != null)
                              TextButton(
                                onPressed: () => manage(seat),
                                child: Text(
                                  seat.state == 'hold'
                                      ? 'Release hold'
                                      : 'Remove block',
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  Wrap(
                    children: [
                      if (pages.length > 1)
                        TextButton(
                          onPressed: () => turnPage(),
                          child: const Text('Previous seats'),
                        ),
                      if (list.length == 100)
                        TextButton(
                          onPressed: () => turnPage(next: list.last.label),
                          child: const Text('Next seats'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
