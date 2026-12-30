import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'attendance.dart' show visitTime;
import 'invoice.dart';
import 'student.dart';
import 'workspace.dart';

class RemindersPage extends ConsumerStatefulWidget {
  const RemindersPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<RemindersPage> createState() => _RemindersState();
}

class _RemindersState extends ConsumerState<RemindersPage> {
  ReminderInbox? inbox;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => refresh());
  }

  Future<void> refresh({bool? enabled, String? read}) async {
    if (!mounted || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      inbox = await ref
          .read(apiProvider)
          .reminders(widget.branch.id, enabled: enabled, read: read);
    } on DioException catch (e) {
      inbox = null;
      error = [401, 403, 404].contains(e.response?.statusCode)
          ? 'Reminders unavailable. Check your branch and account.'
          : 'Could not confirm reminder settings. Refresh to check the latest status.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> open(FeeReminder item) async {
    await refresh(read: item.id);
    if (!mounted || inbox == null) return;
    final latest = inbox!.items.where((r) => r.id == item.id).firstOrNull;
    if (latest == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This reminder is no longer active.')),
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            InvoicePage(widget.branch, latest.student, latest.membership),
      ),
    );
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final data = inbox;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Payment reminders'),
        actions: [
          IconButton(
            tooltip: 'Refresh reminders',
            onPressed: busy ? null : () => refresh(),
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
                semanticsLabel: 'Refreshing reminders',
              ),
            if (error != null) ...[
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
              TextButton(
                onPressed: () => refresh(),
                child: const Text('Retry'),
              ),
            ],
            if (data != null) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow payment reminders'),
                subtitle: const Text(
                  'The owner can post one reminder per day here. This applies only to this branch. Turn off to hide previous reminders and stop new ones.',
                ),
                value: data.enabled,
                onChanged: busy ? null : (v) => refresh(enabled: v),
              ),
              if (data.enabled) ...[
                const Divider(),
                Text('Recent reminders', style: theme.textTheme.titleMedium),
                const Text(
                  'Up to 25 unpaid invoices. Amounts reflect the latest balance.',
                ),
                if (data.items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text('No active reminders.'),
                  ),
                for (final r in data.items)
                  Card(
                    child: ListTile(
                      title: Text(
                        '${r.read ? "Read" : "New"} · ${hallPrice(r.due)} due',
                      ),
                      subtitle: Text(
                        '${r.membership.planName} · ${r.membership.start}\n${visitTime(r.posted)} IST',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : () => open(r),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
