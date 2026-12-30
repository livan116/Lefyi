import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'invoice.dart';
import 'student.dart';
import 'workspace.dart';

class DuesPage extends ConsumerStatefulWidget {
  const DuesPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<DuesPage> createState() => _DuesState();
}

class _DuesState extends ConsumerState<DuesPage> {
  Dues? page;
  String? cursor, error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    Future.microtask(() => load());
  }

  Future<void> load({String? after}) async {
    if (!mounted || busy) return;
    setState(() {
      busy = true;
      error = null;
      cursor = after;
      page = null;
    });
    try {
      page = await ref.read(apiProvider).dues(widget.branch.id, after: after);
    } on DioException catch (e) {
      error = [401, 403, 404].contains(e.response?.statusCode)
          ? 'Invoices unavailable. Check your branch and owner access.'
          : 'Unable to load invoices. Check your connection and retry.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  final keys = <String, String>{};
  Future<void> remind(DueItem item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Post a payment reminder?'),
        scrollable: true,
        content: Text(
          '${item.student.name} · ${item.student.code}\n${item.membership.planName} · ${hallPrice(item.due)} due\n\nOnly the linked student can see this in Lefyi, if they opted in. Limit one per day at this branch.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Post reminder'),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    final target = '${item.membership.id}/${item.due}';
    final key = keys.putIfAbsent(target, () => const Uuid().v4());
    setState(() => busy = true);
    String message;
    try {
      final status = await ref
          .read(apiProvider)
          .remind(widget.branch.id, item, key);
      keys.remove(target);
      message = switch (status) {
        'posted' => 'Posted in the student’s Lefyi inbox.',
        'limited' => 'A reminder was already posted for this student today.',
        _ => 'In-app reminders are unavailable for this student.',
      };
    } on DioException catch (e) {
      message = e.response?.statusCode == 409
          ? 'Check the balance and pending payments before posting.'
          : 'Reminder unconfirmed. Check your connection and access before retrying.';
    }
    if (!mounted) return;
    setState(() => busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
    await load(after: cursor);
  }

  Future<void> open(DueItem item) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            InvoicePage(widget.branch, item.student, item.membership),
      ),
    );
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final result = page;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Outstanding invoices'),
        actions: [
          IconButton(
            onPressed: busy ? null : () => load(),
            tooltip: 'Refresh invoices',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.branch.name, style: theme.textTheme.titleLarge),
            if (busy)
              const LinearProgressIndicator(
                semanticsLabel: 'Loading outstanding invoices',
              ),
            if (error != null) ...[
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
              TextButton(
                onPressed: () => load(after: cursor),
                child: const Text('Retry'),
              ),
            ],
            if (result != null) ...[
              Text(
                hallPrice(result.total),
                style: theme.textTheme.headlineMedium,
              ),
              Text('${result.count} outstanding · Includes scheduled terms'),
              const SizedBox(height: 16),
              if (result.count == 0) const Text('All invoices are settled.'),
              if (result.count > 0 && result.items.isEmpty)
                const Text('No more outstanding invoices on this page.'),
              for (final item in result.items)
                Card(
                  child: ListTile(
                    title: Text('${item.student.name} · ${item.student.code}'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${item.membership.planName} · ${item.membership.start} · ${item.membership.status}',
                        ),
                        Text(
                          'Due ${hallPrice(item.due)}',
                          style: theme.textTheme.titleMedium,
                        ),
                        if (!item.student.archived)
                          TextButton.icon(
                            onPressed: busy ? null : () => remind(item),
                            icon: const Icon(Icons.notifications_outlined),
                            label: const Text('Remind in app'),
                          ),
                      ],
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: busy ? null : () => open(item),
                  ),
                ),
              Wrap(
                spacing: 12,
                children: [
                  if (cursor != null)
                    TextButton(
                      onPressed: () => load(),
                      child: const Text('First page'),
                    ),
                  if (result.next != null)
                    OutlinedButton(
                      onPressed: () => load(after: result.next),
                      child: const Text('Next invoices'),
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
