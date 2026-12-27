import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'student.dart';
import 'workspace.dart';

String visitTime(DateTime value) => value
    .toUtc()
    .add(const Duration(hours: 5, minutes: 30))
    .toIso8601String()
    .substring(0, 16)
    .replaceFirst('T', ' ');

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

  Future<void> refresh({bool change = false, String? visit}) async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    setState(() {
      busy = true;
      error = null;
      record = null;
    });
    try {
      record = await api.attendance(
        widget.branch.id,
        widget.student.id,
        key: change ? const Uuid().v4() : null,
        visit: visit,
      );
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      if ([401, 403, 404].contains(code)) {
        Navigator.pop(context, true);
        return;
      }
      error = switch (code) {
        409 => 'The attendance status or reservation changed. Refresh to check the latest visit.',
        429 => 'Wait a minute before refreshing.',
        _ =>
          change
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
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(widget.student.name, style: text.headlineSmall),
                Text('${widget.branch.name} · ${widget.student.code}'),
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
