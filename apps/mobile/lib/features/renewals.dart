import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'memberships.dart';
import 'seats.dart' show dateLabel;
import 'student.dart';
import 'workspace.dart';

class RenewalsPage extends ConsumerStatefulWidget {
  const RenewalsPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<RenewalsPage> createState() => _RenewalsState();
}

class _RenewalsState extends ConsumerState<RenewalsPage> {
  int days = 7;
  bool requests = false;
  RenewalPage? page;
  bool busy = false;
  String? error;
  final scroll = ScrollController();
  final cursors = <String?>[null];

  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> load({
    int? range,
    String? next,
    bool back = false,
    bool? pending,
  }) async {
    if (!mounted || busy) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      days = range ?? days;
      requests = pending ?? requests;
      if (next != null) {
        cursors.add(next);
      } else if (back) {
        cursors.removeLast();
      } else {
        cursors.length = 1;
      }
      busy = true;
      error = null;
      page = null;
    });
    try {
      page = await ref
          .read(apiProvider)
          .expiring(
            widget.branch.id,
            days,
            after: cursors.last,
            pending: requests,
          );
    } on DioException catch (e) {
      error = [401, 403, 404].contains(e.response?.statusCode)
          ? 'Check your account and branch access.'
          : 'Unable to load upcoming renewals.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = page;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Upcoming renewals'),
        actions: [
          IconButton(
            tooltip: 'Refresh renewals',
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        child: ListView(
          controller: scroll,
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              widget.branch.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Text(
              'Last service dates starting today, including scheduled plans. Students with a later term are excluded.',
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final d in [7, 30, 180])
                  ChoiceChip(
                    label: Text('$d days'),
                    selected: !requests && d == days,
                    onSelected: busy
                        ? null
                        : (_) => load(range: d, pending: false),
                  ),
                ChoiceChip(
                  label: const Text('Pending requests'),
                  selected: requests,
                  onSelected: busy
                      ? null
                      : (_) => load(range: 180, pending: true),
                ),
              ],
            ),
            if (busy)
              const LinearProgressIndicator(semanticsLabel: 'Loading renewals'),
            if (error != null) ...[
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton(onPressed: () => load(), child: const Text('Retry')),
            ],
            if (data != null) ...[
              if (data.items.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('No upcoming renewals in this period.'),
                ),
              for (final row in data.items)
                Card(
                  child: ListTile(
                    title: Text(
                      '${row.student.name} · ${row.student.code}${row.membership.renewalRequest == "pending" ? "\nRenewal requested" : ""}',
                    ),
                    subtitle: Text(
                      '${row.membership.planName}\nLast service date · ${dateLabel(DateTime.parse("${row.membership.endExclusive}T00:00Z").subtract(const Duration(days: 1)))}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              MembershipsPage(widget.branch, row.student),
                        ),
                      );
                      await load();
                    },
                  ),
                ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (cursors.length > 1)
                    TextButton(
                      onPressed: () => load(back: true),
                      child: const Text('Previous'),
                    ),
                  if (data.next != null)
                    TextButton(
                      onPressed: () => load(next: data.next),
                      child: const Text('Next'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
