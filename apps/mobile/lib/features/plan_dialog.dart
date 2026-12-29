import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

int? parseHallPrice(String input) {
  final value = input.trim();
  if (!RegExp(r'^\d{1,6}(?:\.\d{1,2})?$').hasMatch(value)) return null;
  final parts = value.split('.');
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

class PlanDialog extends ConsumerStatefulWidget {
  const PlanDialog(this.branch, {super.key, this.dayShift});
  final Branch branch;
  final ({String opens, String closes})? dayShift;
  @override
  ConsumerState<PlanDialog> createState() => _PlanState();
}

class _PlanState extends ConsumerState<PlanDialog> {
  final form = GlobalKey<FormState>();
  late final values = {
    'name': '',
    'days': widget.dayShift == null ? '7' : '1',
    'opens': widget.dayShift?.opens ?? widget.branch.opens!,
    'closes': widget.dayShift?.closes ?? widget.branch.closes!,
    'price': '0',
  };
  String key = const Uuid().v4();
  bool saving = false;
  String? error;
  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final plan = await ref.read(apiProvider).createPlan(widget.branch, {
        'name': values['name']!,
        'opens': values['opens']!,
        'closes': values['closes']!,
        'pricePaise': parseHallPrice(values['price']!)!,
        'days': int.parse(values['days']!),
      }, key);
      if (mounted) Navigator.pop(context, plan);
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = switch (e.response?.statusCode) {
          409 => 'Check the plan name and refresh the branch hours.',
          422 => 'Choose a shift within the branch opening hours.',
          400 => 'Check the plan name, duration and shift times.',
          401 || 403 || 404 => 'Return to your workspace to refresh access.',
          _ => 'Save unconfirmed. Retry with the same details.',
        };
      });
    }
  }

  Widget field(String id, String label) => TextFormField(
    enabled: !saving,
    readOnly:
        widget.dayShift != null && ['days', 'opens', 'closes'].contains(id),
    initialValue: values[id],
    decoration: InputDecoration(labelText: label, errorMaxLines: 3),
    keyboardType: switch (id) {
      'name' => TextInputType.text,
      'days' => TextInputType.number,
      'price' => const TextInputType.numberWithOptions(decimal: true),
      _ => TextInputType.datetime,
    },
    onChanged: (v) {
      values[id] = v;
      key = const Uuid().v4();
    },
    validator: (v) {
      final text = v?.trim() ?? '';
      if (id == 'price') {
        if (widget.dayShift != null && (parseHallPrice(text) ?? 0) < 1) {
          return 'Enter a positive day-pass price.';
        }
        return parseHallPrice(text) == null
            ? 'Enter ₹0 to ₹999999.99 with up to two decimal places.'
            : null;
      }
      if (id == 'name') {
        return text.isEmpty || text.length > 60
            ? 'Enter a name up to 60 characters.'
            : null;
      }
      if (id == 'days') {
        final n = int.tryParse(text, radix: 10) ?? 0;
        return n < 1 || n > 365 ? 'Choose 1 to 365 days.' : null;
      }
      if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(v ?? '')) {
        return 'Use 24-hour time, e.g. 08:30.';
      }
      if (id == 'closes' && v == values['opens']) {
        return 'Choose a different end time.';
      }
      return null;
    },
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        widget.dayShift == null ? 'New shift plan' : 'Day-pass pricing',
      ),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${widget.branch.name} · ${widget.branch.schedule} IST'),
            field('name', 'Plan name'),
            field('days', 'Days'),
            field('opens', 'Starts'),
            field('closes', 'Ends'),
            field('price', 'Total plan fee (₹)'),
            const Text(
              'A fee creates a demo invoice on admission. No money is collected.',
            ),
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving ? null : save,
          child: const Text('Save plan'),
        ),
      ],
    ),
  );
}
