import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'seats.dart' show dateLabel;
import 'student.dart';
import 'workspace.dart';

class FloatingPage extends ConsumerStatefulWidget {
  const FloatingPage(this.branch, this.member, {super.key});
  final Branch branch;
  final Membership member;
  @override
  ConsumerState<FloatingPage> createState() => _FloatingState();
}

class _FloatingState extends ConsumerState<FloatingPage> {
  Membership get member => widget.member;
  late final first = DateTime.parse('${member.start}T00:00Z');
  late final last = first.add(Duration(days: member.days - 1));
  late DateTime day;
  SessionSeats? availability;
  final keys = <String, String>{};
  String? message;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    final ist = DateTime.now().toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    final today = DateTime.utc(ist.year, ist.month, ist.day);
    day = today.isBefore(first)
        ? first
        : today.isAfter(last)
        ? last
        : today;
    load();
  }

  Future<void> load([WeeklySeat? seat]) async {
    if (busy) return;
    final api = ref.read(apiProvider);
    final date = dateLabel(day);
    setState(() {
      busy = true;
      message = null;
      availability = null;
    });
    try {
      if (seat != null) {
        final key = keys.putIfAbsent(
          '$date/${seat.id}',
          () => const Uuid().v4(),
        );
        try {
          availability = await api.sessionSeats(
            widget.branch.id,
            member.id,
            date,
            seat: seat.id,
            key: key,
          );
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          message = 'That seat or session was just booked. Check the updated availability.';
        }
      }
      if (mounted) {
        availability ??= await api.sessionSeats(
          widget.branch.id,
          member.id,
          date,
        );
      }
    } on DioException catch (e) {
      message = switch (e.response?.statusCode) {
        401 || 403 || 404 => 'Check your access and reopen the membership.',
        422 => 'This session has ended or is outside the membership dates.',
        _ => 'Booking status unavailable. Refresh to check before retrying.',
      };
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: first,
      lastDate: last,
    );
    if (selected != null && mounted) {
      day = selected;
      await load();
    }
  }

  String get window =>
      '${member.opens} – ${member.closes}${member.opens.compareTo(member.closes) > 0 ? ' next day' : ''} IST';
  Future<void> book(WeeklySeat seat) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('Book seat ${seat.label}?'),
        content: Text(
          '${widget.branch.name} · ${dateLabel(day)}\n$window\nOne seat for this session only.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Book seat'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await load(seat);
  }

  @override
  Widget build(BuildContext context) {
    final data = availability;
    final theme = Theme.of(context);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Session bookings'),
          actions: [
            IconButton(
              onPressed: busy ? null : () => load(),
              tooltip: 'Refresh seats',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: PageBody(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    widget.branch.name,
                    style: theme.textTheme.headlineSmall,
                  ),
                  Text('${member.planName} · $window'),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: busy ? null : pick,
                    icon: const Icon(Icons.calendar_today),
                    label: Text(dateLabel(day)),
                  ),
                  const SizedBox(height: 16),
                  if (message != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        message!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (busy)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Checking seats',
                    )
                  else if (data == null)
                    TextButton(
                      onPressed: () => load(),
                      child: const Text('Refresh status'),
                    )
                  else if (data.booked != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        'Confirmed · Seat ${data.booked}',
                        style: theme.textTheme.titleLarge,
                      ),
                    )
                  else if (data.items.isEmpty)
                    const Text(
                      'No seats available for this session. Choose another date.',
                    )
                  else ...[
                    const Text(
                      'Choose one seat. Availability is checked again when you confirm.',
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final s in data.items)
                          OutlinedButton(
                            onPressed: () => book(s),
                            child: Text(s.label),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
