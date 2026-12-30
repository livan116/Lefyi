import '../app/design.dart' show PageBody, PersonHeader;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'student.dart';
import 'workspace.dart';
import 'checkin_qr.dart';

String visitTime(DateTime value) => value
    .toUtc()
    .add(const Duration(hours: 5, minutes: 30))
    .toIso8601String()
    .substring(0, 16)
    .replaceFirst('T', ' ');

const _reasons = {
  'missed_checkout': 'Missed checkout',
  'device_offline': 'Device offline',
  'desk_error': 'Reception error',
};

class AttendancePage extends ConsumerStatefulWidget {
  const AttendancePage(this.branch, this.student, {super.key});
  final Branch branch;
  final Student student;
  @override
  ConsumerState<AttendancePage> createState() => _AttendancePageState();
}

class _AttendancePageState extends ConsumerState<AttendancePage> {
  AttendanceRecord? record;
  String? error;
  bool busy = true;
  @override
  void initState() {
    super.initState();
    Future.microtask(() => refresh());
  }

  Future<void> refresh({
    String? proof,
    bool change = false,
    String? visit,
    Map<String, String>? correction,
  }) async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    setState(() {
      busy = true;
      error = null;
      record = null;
    });
    try {
      if (correction != null) {
        await api.correctDeparture(
          widget.branch.id,
          widget.student.id,
          visit!,
          correction,
        );
      }
      record = await api.attendance(
        widget.branch.id,
        widget.student.id,
        proof: proof,
        key: change ? const Uuid().v4() : null,
        visit: change ? visit : null,
      );
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      if ([401, 403, 404].contains(code)) {
        Navigator.pop(context, true);
        return;
      }
      error = switch (code) {
        409 =>
          proof == null
              ? 'The attendance status or reservation changed. Refresh to check the latest visit.'
              : 'Code expired, already used or for another booking. Refresh and check the student.',
        429 => 'Wait a minute before refreshing.',
        _ =>
          change || correction != null
              ? 'Update unconfirmed. Refresh attendance before trying again.'
              : 'Unable to load attendance. Check your connection.',
      };
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> correct(Visit visit, {String? decision}) async {
    final recorded = visit.checkedOut!;
    const offset = Duration(hours: 5, minutes: 30);
    DateTime? proposed = visit.proposed;
    String? reason = visit.reason;
    if (decision == null) {
      if (widget.branch.role != 'student') {
        reason = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Why was checkout late?'),
            children: [
              for (final entry in _reasons.entries)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, entry.key),
                  child: Text(entry.value),
                ),
            ],
          ),
        );
        if (!mounted || reason == null) return;
      }
      final local = recorded.toUtc().add(offset);
      final day = await showDatePicker(
        context: context,
        initialDate: local,
        firstDate: visit.checkedIn.toUtc().add(offset),
        lastDate: local,
      );
      if (day == null || !mounted) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(local),
        helpText: 'Actual departure · IST',
      );
      if (!mounted || time == null) return;
      proposed = DateTime.utc(
        day.year,
        day.month,
        day.day,
        time.hour,
        time.minute,
      ).subtract(offset);
      if (proposed.isBefore(visit.checkedIn) || !proposed.isBefore(recorded)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Choose a time after check-in and before recorded checkout.',
            ),
          ),
        );
        return;
      }
    }
    final title = switch (decision) {
      'approved' => 'Approve correction',
      'rejected' => 'Reject correction',
      _ => 'Submit correction',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('$title?'),
        content: Text(
          'Recorded · ${visitTime(recorded)} IST\nRequested · ${visitTime(proposed!)} IST\n\nThe original record will be kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(title),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      await refresh(
        visit: visit.id,
        correction: decision == null
            ? {'proposed': proposed!.toIso8601String(), 'reason': ?reason}
            : {'decision': decision},
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final visits = record?.visits ?? <Visit>[];
    final current = visits.where((v) => v.checkedOut == null).firstOrNull;
    final eligible = record?.eligibleSeat;
    final staff = widget.branch.role != 'student';
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Attendance'),
        actions: [
          IconButton(
            onPressed: busy ? null : () => refresh(),
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                PersonHeader(
                  widget.student.name,
                  '${widget.branch.name} · ${widget.student.code}',
                ),
                const SizedBox(height: 24),
                if (busy)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Checking attendance',
                  )
                else if (error != null) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => refresh(),
                    child: const Text('Refresh attendance'),
                  ),
                ] else ...[
                  if (current != null) ...[
                    Text(
                      'Checked in · Seat ${current.seat}',
                      style: text.titleLarge,
                    ),
                    Text('Since ${visitTime(current.checkedIn)} IST'),
                    if (staff)
                      FilledButton(
                        onPressed: () =>
                            refresh(change: true, visit: current.id),
                        child: const Text('Check out'),
                      ),
                  ] else if (staff && eligible != null)
                    FilledButton(
                      onPressed: () => refresh(change: true),
                      child: Text('Check in · Seat $eligible'),
                    )
                  else
                    Text(
                      staff
                          ? 'No eligible reservation right now.'
                          : 'Currently checked out.',
                    ),
                  if (!staff && current == null)
                    FilledButton.icon(
                      icon: const Icon(Icons.qr_code),
                      label: const Text('Show check-in QR'),
                      onPressed: () async {
                        await showDialog<void>(
                          context: context,
                          builder: (_) =>
                              CheckinCode(widget.branch.id, widget.student.id),
                        );
                        if (mounted) await refresh();
                      },
                    ),
                  if (staff && current == null && eligible != null)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Scan QR'),
                      onPressed: () async {
                        final proof = await Navigator.push<String>(
                          context,
                          MaterialPageRoute(builder: (_) => const ScanCode()),
                        );
                        if (mounted && proof != null) {
                          await refresh(change: true, proof: proof);
                        }
                      },
                    ),
                  const SizedBox(height: 24),
                  Text('Recent visits · IST', style: text.titleLarge),
                  if (visits.isEmpty) const Text('No visits recorded.'),
                  for (final v in visits)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Seat ${v.seat}', style: text.titleMedium),
                            Text('In · ${visitTime(v.checkedIn)}'),
                            Text(
                              v.checkedOut == null
                                  ? 'Visit open'
                                  : 'Out · ${visitTime(v.checkedOut!)}',
                            ),
                            if (v.proposed != null) ...[
                              if (v.reason != null)
                                Text(_reasons[v.reason] ?? 'Staff correction'),
                              Text(
                                'Earlier departure · ${visitTime(v.proposed!)} IST',
                              ),
                              Text('Correction · ${v.decision ?? "pending"}'),
                              if (widget.branch.role == 'owner' &&
                                  v.decision == null)
                                Wrap(
                                  children: [
                                    TextButton(
                                      onPressed: () =>
                                          correct(v, decision: 'rejected'),
                                      child: const Text('Reject'),
                                    ),
                                    FilledButton.tonal(
                                      onPressed: () =>
                                          correct(v, decision: 'approved'),
                                      child: const Text('Approve'),
                                    ),
                                  ],
                                ),
                            ] else if (v.checkedOut != null &&
                                (!staff ||
                                    (v.needsReview &&
                                        [
                                          'staff',
                                          'manager',
                                        ].contains(widget.branch.role))))
                              TextButton(
                                onPressed: () => correct(v),
                                child: Text(
                                  staff
                                      ? 'Correct late checkout'
                                      : 'Report earlier departure',
                                ),
                              ),
                            if (v.needsReview)
                              const Text(
                                'Past scheduled end · Review required',
                              ),
                          ],
                        ),
                      ),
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
