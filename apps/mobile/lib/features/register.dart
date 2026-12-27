import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'student.dart' show hallPrice;
import 'plan_dialog.dart' show parseHallPrice;
import 'seats.dart' show dateLabel;
import 'workspace.dart';

class RegisterPage extends ConsumerStatefulWidget {
  const RegisterPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<RegisterPage> createState() => _RegisterState();
}

class _RegisterState extends ConsumerState<RegisterPage> {
  DateTime get yesterday => DateTime.now()
      .toUtc()
      .add(const Duration(hours: 5, minutes: 30))
      .subtract(const Duration(days: 1));
  late DateTime day = yesterday;
  DailyCash? record;
  String? error;
  bool busy = false;
  final opening = TextEditingController();
  final counted = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    opening.dispose();
    counted.dispose();
    super.dispose();
  }

  Future<void> load([Map<String, Object>? change]) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      record = null;
    });
    try {
      record = await ref
          .read(apiProvider)
          .register(widget.branch.id, dateLabel(day), change: change);
    } on DioException catch (e) {
      error = switch (e.response?.statusCode) {
        409 => 'This register changed. Refresh to see the recorded count.',
        401 || 403 || 404 => 'Check your branch access.',
        400 => 'Choose a completed day and check the amounts.',
        _ =>
          change == null
              ? 'Cannot load this day. Check your connection.'
              : 'Update unconfirmed. Refresh before trying again.',
      };
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose() async {
    final next = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: DateTime(2000),
      lastDate: yesterday,
      helpText: 'Completed branch day',
    );
    if (!mounted || next == null) return;
    day = next;
    opening.clear();
    counted.clear();
    await load();
  }

  Future<void> submit([String? decision]) async {
    final Map<String, Object> change;
    final String summary;
    if (decision == null) {
      if (!form.currentState!.validate()) return;
      final start = parseHallPrice(opening.text)!;
      final end = parseHallPrice(counted.text)!;
      change = {'openingPaise': start, 'countedPaise': end};
      summary =
          'Opening ${hallPrice(start)}\nCounted ${hallPrice(end)}\nExpected ${hallPrice(start + record!.cash)}';
    } else {
      change = {'decision': decision};
      summary = decision == 'accepted'
          ? 'Accept this count'
          : 'Flag this count for investigation';
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(dateLabel(day)),
        content: Text(
          '${widget.branch.name}\n$summary\n\nThis entry cannot be edited.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (mounted && yes == true) await load(change);
  }

  Widget field(String label, TextEditingController controller) => TextFormField(
    controller: controller,
    decoration: InputDecoration(labelText: label),
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    validator: (s) =>
        parseHallPrice(s ?? '') == null ? 'Enter ₹0 to ₹999999.99.' : null,
  );
  @override
  Widget build(BuildContext context) {
    final owner = widget.branch.role == 'owner';
    final r = record;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Daily cash close'),
        actions: [
          IconButton(
            onPressed: busy ? null : () => load(),
            tooltip: 'Refresh register',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.branch.name, style: theme.textTheme.titleLarge),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: busy ? null : choose,
                icon: const Icon(Icons.calendar_month),
                label: Text('${dateLabel(day)} · IST'),
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
            if (r != null) ...[
              Text('Cash received · ${r.count} receipts'),
              Text(hallPrice(r.cash), style: theme.textTheme.headlineMedium),
              const Text(
                'Demo register includes opening cash and receipts only.',
              ),
              const SizedBox(height: 20),
              if (r.counted == null) ...[
                if (owner)
                  const Text('Waiting for a staff count.')
                else
                  Form(
                    key: form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        field('Opening float (₹)', opening),
                        const SizedBox(height: 12),
                        field('Counted cash (₹)', counted),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => submit(),
                          child: const Text('Submit count'),
                        ),
                      ],
                    ),
                  ),
              ] else ...[
                Text('Opening float · ${hallPrice(r.opening!)}'),
                Text('Expected cash · ${hallPrice(r.expected!)}'),
                Text('Counted cash · ${hallPrice(r.counted!)}'),
                const Divider(),
                Text(
                  r.variance == 0
                      ? 'Balanced'
                      : '${r.variance! < 0 ? "Short" : "Over"} by ${hallPrice(r.variance!.abs())}',
                  style: theme.textTheme.titleLarge,
                ),
                Text(switch (r.decision) {
                  'accepted' => 'Accepted by owner',
                  'investigate' => 'Flagged for investigation',
                  _ => 'Awaiting owner review',
                }),
                if (owner && r.decision == null) ...[
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => submit('accepted'),
                    child: const Text('Accept count'),
                  ),
                  OutlinedButton(
                    onPressed: () => submit('investigate'),
                    child: const Text('Flag for investigation'),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}
