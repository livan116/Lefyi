import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'student.dart' show hallPrice;
import 'workspace.dart';

class ComparisonPage extends ConsumerStatefulWidget {
  const ComparisonPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<ComparisonPage> createState() => _ComparisonState();
}

class _ComparisonState extends ConsumerState<ComparisonPage> {
  List<BranchRow> rows = [];
  final excluded = <String>{};
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  Future<void> load() async {
    if (!mounted || busy) return;
    setState(() {
      busy = true;
      error = null;
      rows = [];
    });
    try {
      final data = await ref
          .read(apiProvider)
          .compareBranches(widget.branch.id);
      if (!mounted) return;
      rows = data;
      excluded.removeWhere((id) => !rows.any((row) => row.id == id));
      if (excluded.length == rows.length) excluded.clear();
    } on DioException catch (e) {
      error = [401, 403, 404].contains(e.response?.statusCode)
          ? 'Owner access unavailable. Check your branch and account.'
          : 'Could not refresh branch totals. Check your connection.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  int net(BranchSummary s) => (s.cashToday ?? 0) + (s.manualToday ?? 0);
  Widget totals(String title, List<BranchRow> group, {bool combined = false}) {
    int sum(int Function(BranchSummary) metric) =>
        group.fold(0, (n, r) => n + metric(r.summary));
    final reserved = sum((s) => s.reserved);
    final seats = sum((s) => s.seats);
    final theme = Theme.of(context);
    return Card(
      color: combined ? theme.colorScheme.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (!combined)
              Text(
                '${group.single.summary.updated} · ${group.single.zone}',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            Text('Net collections today', style: theme.textTheme.labelLarge),
            Text(hallPrice(sum(net)), style: theme.textTheme.headlineSmall),
            Text('Outstanding · ${hallPrice(sum((s) => s.outstanding ?? 0))}'),
            const Divider(),
            Text('Reserved now · $reserved / $seats'),
            if (seats > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(
                  value: (reserved / seats).clamp(0.0, 1.0),
                  semanticsLabel: 'Reserved share of configured seats',
                ),
              ),
            Text('Checked in · ${sum((s) => s.present)}'),
            Text('Entries today · ${sum((s) => s.entries)}'),
            if (!combined)
              Text('Active students · ${group.single.summary.active}'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = rows.where((r) => !excluded.contains(r.id)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Compare branches'),
        actions: [
          IconButton(
            tooltip: 'Refresh comparison',
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        width: 1120,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.branch.organization,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (busy)
              const LinearProgressIndicator(
                semanticsLabel: 'Refreshing branch comparison',
              ),
            if (error != null) ...[
              Text(error!),
              TextButton(onPressed: load, child: const Text('Retry')),
            ],
            if (rows.isNotEmpty) ...[
              const Text(
                'Select branches to include. Each uses its local day. Net collections include cash and matched UPI after returns, excluding simulated payments.',
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final r in rows)
                    FilterChip(
                      label: Text(r.name),
                      selected: !excluded.contains(r.id),
                      onSelected: (v) {
                        if (!v && selected.length == 1) return;
                        setState(() {
                          if (v) {
                            excluded.remove(r.id);
                          } else {
                            excluded.add(r.id);
                          }
                        });
                      },
                    ),
                ],
              ),
              if (excluded.isNotEmpty)
                TextButton(
                  onPressed: () => setState(excluded.clear),
                  child: const Text('Include all'),
                ),
              if (selected.isNotEmpty)
                totals(
                  'Selected branches · ${selected.length}',
                  selected,
                  combined: true,
                ),
              LayoutBuilder(
                builder: (ctx, box) => Wrap(
                  children: [
                    for (final row in selected)
                      SizedBox(
                        width: box.maxWidth >= 720
                            ? box.maxWidth / 2
                            : box.maxWidth,
                        child: totals(row.name, [row]),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
