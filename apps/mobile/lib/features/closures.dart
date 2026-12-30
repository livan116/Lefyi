import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'seats.dart' show dateLabel;
import 'workspace.dart';

class ClosuresPage extends ConsumerStatefulWidget {
  const ClosuresPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<ClosuresPage> createState() => _ClosuresState();
}

class _ClosuresState extends ConsumerState<ClosuresPage> {
  bool loading = false;
  List<Closure> days = [];
  String? error;
  bool get owner => widget.branch.role == 'owner';
  DateTime get today =>
      DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({String? close, String? remove}) async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      days = await ref
          .read(apiProvider)
          .closures(widget.branch.id, close: close, remove: remove);
    } on DioException catch (e) {
      error = switch (e.response?.statusCode) {
        409 => 'A membership or hold overlaps this date. No changes were made.',
        401 || 403 || 404 =>
          'Refresh branch access and check whether this closure still exists.',
        422 => 'Choose a future date within the next 366 days.',
        _ => 'Status unavailable. Refresh to check the calendar.',
      };
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> change([Closure? item]) async {
    String date;
    if (item == null) {
      final now = today;
      final start = now.add(const Duration(days: 1));
      final picked = await showDatePicker(
        context: context,
        firstDate: start,
        initialDate: start,
        lastDate: now.add(const Duration(days: 366)),
      );
      if (picked == null || !mounted) return;
      date = dateLabel(picked);
    } else {
      date = item.day;
    }
    final action = item == null ? 'Close branch' : 'Reopen branch';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('$action on $date?'),
        content: Text(
          item == null
              ? 'This blocks bookings at ${widget.branch.name} for the full calendar day, including overnight sessions that cross into it.'
              : 'This restores the usual hours at ${widget.branch.name} on this date.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      await load(close: item == null ? date : null, remove: item?.id);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Branch holidays'),
      actions: [
        IconButton(
          onPressed: loading ? null : () => load(),
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh holidays',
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
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              Text('Full-day closures · ${widget.branch.zone}'),
              const SizedBox(height: 16),
              if (loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Checking holidays',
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
                  onPressed: () => load(),
                  child: const Text('Refresh calendar'),
                ),
              ] else ...[
                if (owner)
                  FilledButton.icon(
                    onPressed: () => change(),
                    icon: const Icon(Icons.event_busy),
                    label: const Text('Add holiday'),
                  ),
                const SizedBox(height: 16),
                if (days.isEmpty) const Text('No scheduled closures.'),
                for (final item in days)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            item.day,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (owner && item.day.compareTo(dateLabel(today)) > 0)
                            TextButton(
                              onPressed: () => change(item),
                              child: const Text('Reopen'),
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
