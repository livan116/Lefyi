import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'plan_dialog.dart';
import 'seats.dart' show dateLabel, serviceWindow;
import 'student.dart';
import 'workspace.dart';

class DayPassPage extends ConsumerStatefulWidget {
  const DayPassPage(this.branch, {super.key, this.member});
  final Branch branch;
  final Membership? member;
  @override
  ConsumerState<DayPassPage> createState() => _DayPassState();
}

class _DayPassState extends ConsumerState<DayPassPage> {
  final rows = <Map<String, dynamic>>[];
  List<ShiftPlan> plans = [];
  bool more = false, busy = true, loaded = false;
  String? error;
  Future<void> Function()? retry;
  WorkspaceApi get api => ref.read(apiProvider);
  String get branch => widget.branch.id;
  @override
  void initState() {
    super.initState();
    Future.microtask(() => load());
  }

  Future<void> load({bool append = false}) async {
    if (!mounted) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
      retry = null;
    });
    try {
      final page = await api.dayPasses(
        branch,
        term: widget.member?.id,
        offset: append ? rows.length : 0,
      );
      if (!mounted) {
        return;
      }
      if (widget.member == null) {
        plans = await api.plans(branch);
      }
      if (!mounted) {
        return;
      }
      setState(() {
        if (!append) {
          rows.clear();
        }
        rows.addAll((page['items'] as List).cast<Map<String, dynamic>>());
        more = page['more'] == true;
        loaded = true;
        busy = false;
      });
    } on DioException {
      if (mounted) {
        setState(() {
          busy = false;
          loaded = false;
          error = 'Could not load sessions. Refresh to try again.';
        });
      }
    }
  }

  Future<bool> confirm(String title, String details, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(details),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> send(Map<String, Object> body, {String? original}) async {
    if (!mounted || busy) {
      return;
    }
    final key = original ?? const Uuid().v4();
    setState(() {
      busy = true;
      error = null;
      retry = null;
    });
    try {
      final result = await api.dayPassAction(branch, key, body);
      if (!mounted) {
        return;
      }
      final message = switch (result['state']) {
        'sold' => 'Pass issued. Invoice ${result['invoice']} is unpaid.',
        'withdrawn' => 'Listing withdrawn. Your booking remains in place.',
        _ => 'Session listed. Your seat stays booked until sold.',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      await load();
    } on DioException catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        busy = false;
        loaded = false;
        error = switch (e.response?.statusCode) {
          409 => 'Session unavailable. Check the original and replacement dates, pending changes, buyer and plan. Refresh before trying again.',
          400 || 401 || 403 || 404 =>
            'Check the details and return to your workspace to verify access.',
          _ => 'Could not confirm the result. Retry the same request or refresh to check.',
        };
        if (e.response == null || (e.response!.statusCode ?? 500) >= 500) {
          retry = () => send(body, original: key);
        }
      });
    }
  }

  DateTime get tomorrow {
    final now = DateTime.now().toUtc().add(const Duration(minutes: 330));
    return DateTime(now.year, now.month, now.day + 1);
  }

  String interval(DateTime date, Membership m) {
    final span = serviceWindow(date, m.opens, m.closes);
    final times = "${span['start']} – ${span['end']}".replaceAll('T', ' ');
    return '$times IST';
  }

  Future<void> offer(Membership m) async {
    final start = DateTime.parse(m.start);
    final first = start.isBefore(tomorrow) ? tomorrow : start;
    final last = DateTime.parse(m.endExclusive)
        .subtract(const Duration(days: 1));
    if (last.isBefore(first)) {
      return;
    }
    final day = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDate: first,
    );
    if (day == null || !mounted) {
      return;
    }
    if (await confirm(
      'Offer seat ${m.seat}?',
      '${interval(day, m)}\n\nWithdraw before midnight IST at the start of ${dateLabel(day)} or until sold, whichever comes first. If unsold, you keep this session.\n\nIf sold, you permanently give up this session for the same seat on ${interval(DateTime.parse(m.endExclusive), m)}. No cash is paid.',
      'List session',
    )) {
      await send({
        'action': 'list',
        'term': m.id,
        'day': dateLabel(day),
        'seat': m.seat,
        'opens': m.opens,
        'closes': m.closes,
        'replacement': m.endExclusive,
        'consent': true,
      });
    }
  }

  Future<void> sell(Map<String, dynamic> row, ShiftPlan plan) async {
    String input = '';
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Find a buyer'),
        scrollable: true,
        content: TextField(
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Student code'),
          onChanged: (s) => input = s.trim().toUpperCase(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input),
            child: const Text('Review'),
          ),
        ],
      ),
    );
    if (!mounted || code == null || code.isEmpty) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      Student? buyer;
      String? after;
      do {
        final page = await api.students(
          branch,
          query: code,
          archived: false,
          after: after,
        );
        if (!mounted) {
          return;
        }
        buyer = page.items.where((s) => s.code == code).firstOrNull;
        after = page.next;
      } while (buyer == null && after != null);
      setState(() => busy = false);
      if (buyer == null) {
        setState(() => error = 'No active student with that code.');
        return;
      }
      if (await confirm(
        'Issue on credit?',
        '${buyer.name} · ${buyer.code}\n${session(row)}\n${plan.name} · ${hallPrice(plan.pricePaise)} due\n\nThis transfers the session and creates an unpaid invoice. Collect payment separately.',
        'Approve credit',
      )) {
        await send({
          'action': 'sell',
          'id': row['id'] as String,
          'student': buyer.id,
          'code': buyer.code,
          'plan': plan.id,
          'price': plan.pricePaise,
          'allowCredit': true,
        });
      }
    } on DioException {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Buyer lookup failed. Try again.';
        });
      }
    }
  }

  String session(Map<String, dynamic> row) =>
      "Seat ${row['seat']} · ${row['start']} – ${row['finish']} IST";
  Widget checkout(Map<String, dynamic> row) {
    final shift = (
      opens: (row['start'] as String).substring(11),
      closes: (row['finish'] as String).substring(11),
    );
    final matches = plans.where(
      (p) =>
          p.days == 1 &&
          p.pricePaise > 0 &&
          p.opens == shift.opens &&
          p.closes == shift.closes,
    );
    return Wrap(
      spacing: 8,
      children: [
        for (final p in matches)
          OutlinedButton(
            onPressed: busy ? null : () => sell(row, p),
            child: Text('Sell · ${p.name} · ${hallPrice(p.pricePaise)}'),
          ),
        if (matches.isEmpty)
          OutlinedButton(
            onPressed: busy
                ? null
                : () async {
                    final created = await showDialog<ShiftPlan>(
                      context: context,
                      builder: (_) =>
                          PlanDialog(widget.branch, dayShift: shift),
                    );
                    if (created != null && mounted) {
                      await load();
                    }
                  },
            child: const Text('Create matching one-day plan'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    return Scaffold(
      appBar: AppBar(
        title: Text(m == null ? 'Day passes' : 'Session releases'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              m == null
                  ? 'Choose a matching one-day plan to sell a future session on credit.'
                  : 'Offer one future session per term. Your booking stays in place unless sold. Frozen dates and pending changes may prevent a release.',
            ),
            const SizedBox(height: 12),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (retry != null)
              OutlinedButton(
                onPressed: retry,
                child: const Text('Retry request'),
              ),
            if (loaded) ...[
              if (m != null &&
                  m.replacementDay == null &&
                  DateTime.parse(m.endExclusive).isAfter(tomorrow) &&
                  !rows.any((r) => ['listed', 'sold'].contains(r['state'])))
                FilledButton(
                  onPressed: busy ? null : () => offer(m),
                  child: const Text('Choose a session'),
                ),
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    m == null ? 'No sessions available.' : 'No releases yet.',
                  ),
                ),
              for (final row in rows)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          session(row),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (m == null)
                          checkout(row)
                        else ...[
                          Text("Status · ${row['state']}"),
                          if (['listed', 'sold'].contains(row['state']))
                            Text(
                              "${row['state'] == 'sold' ? 'Replacement' : 'Replacement if sold'} · ${row['replacement']}",
                            ),
                          if (row['state'] == 'listed')
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      if (await confirm(
                                        'Withdraw listing?',
                                        session(row),
                                        'Keep booking',
                                      )) {
                                        await send({
                                          'action': 'withdraw',
                                          'id': row['id'] as String,
                                        });
                                      }
                                    },
                              child: const Text('Withdraw'),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (more)
                TextButton(
                  onPressed: busy ? null : () => load(append: true),
                  child: const Text('Load more'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
