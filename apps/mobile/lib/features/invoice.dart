import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'attendance.dart' show visitTime;
import 'plan_dialog.dart' show parseHallPrice;
import 'student.dart';
import 'workspace.dart';

class InvoicePage extends ConsumerStatefulWidget {
  const InvoicePage(this.branch, this.student, this.membership, {super.key});
  final Branch branch;
  final Student student;
  final Membership membership;
  @override
  ConsumerState<InvoicePage> createState() => _InvoiceState();
}

class _InvoiceState extends ConsumerState<InvoicePage> {
  HallInvoice? invoice;
  String? error;
  bool busy = true;
  bool exporting = false;
  Future<void> exportReceipt(HallReceipt receipt) async {
    if (exporting) return;
    setState(() => exporting = true);
    try {
      final bytes = await ref
          .read(apiProvider)
          .receipt(
            widget.branch.id,
            widget.student.id,
            widget.membership.id,
            receipt.id,
          );
      if (!mounted) return;
      final saved = await FilePicker.saveFile(
        fileName: 'lefyi-${receipt.id}.txt',
        bytes: bytes,
        mimeType: 'text/plain',
        dialogTitle: 'Save receipt',
      );
      if (mounted && saved != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Receipt saved.')));
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to save receipt. Check access and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  CashEntry? retry;
  final amount = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void initState() {
    super.initState();
    Future.microtask(() => load());
  }

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  Future<void> load([CashEntry? entry]) async {
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
      invoice = null;
    });
    try {
      final data = await ref
          .read(apiProvider)
          .invoice(
            widget.branch.id,
            widget.student.id,
            widget.membership.id,
            cash: entry,
          );
      if (!mounted) return;
      amount.clear();
      invoice = data;
      retry = null;
      if (entry != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cash recorded. Receipt saved.')),
        );
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      retry = null;
      if (code == 409) {
        error = 'The balance changed or this payment conflicts with another entry. Refresh and review receipts before continuing.';
      } else if ([401, 403, 404].contains(code)) {
        error =
            'Invoice unavailable. Return to your workspace to check access.';
      } else if (entry != null) {
        retry = entry;
        error = 'Cash entry unconfirmed. Retry the same entry or refresh receipts before recording anything else.';
      } else {
        error = 'Unable to load the invoice. Check your connection.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(HallInvoice bill) async {
    if (!form.currentState!.validate()) return;
    final value = parseHallPrice(amount.text)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Confirm cash received?'),
        content: Text(
          '${widget.student.name} · ${widget.student.code}\n${widget.branch.name}\n\nCash received ${hallPrice(value)}\nRemaining ${hallPrice(bill.due - value)}\n\nThis creates a permanent demo receipt.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm receipt'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      await load((amount: value, expected: bill.due, key: const Uuid().v4()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bill = invoice;
    final theme = Theme.of(context);
    final m = widget.membership;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Balance and receipts'),
        actions: [
          IconButton(
            tooltip: 'Refresh invoice',
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.branch.name, style: theme.textTheme.titleLarge),
            Text('${widget.student.name} · ${widget.student.code}'),
            Text('${m.planName} · ${m.start} · ${m.days} days'),
            const SizedBox(height: 16),
            if (busy)
              const LinearProgressIndicator(semanticsLabel: 'Loading invoice'),
            if (error != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
              if (retry != null)
                FilledButton(
                  onPressed: () => load(retry),
                  child: const Text('Retry same entry'),
                ),
              TextButton(
                onPressed: () => load(),
                child: const Text('Refresh receipts'),
              ),
            ],
            if (bill != null) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bill.due == 0 ? 'Paid in full' : 'Outstanding balance',
                        style: theme.textTheme.labelLarge,
                      ),
                      Text(
                        hallPrice(bill.due),
                        style: theme.textTheme.headlineMedium,
                      ),
                      Text(
                        'Total ${hallPrice(bill.total)} · Received ${hallPrice(bill.paid)}',
                      ),
                      const Divider(),
                      SelectableText('Demo invoice ${bill.number}'),
                      const Text('No tax or discount applied.'),
                    ],
                  ),
                ),
              ),
              if (bill.due > 0 &&
                  [
                    'owner',
                    'manager',
                    'staff',
                  ].contains(widget.branch.role)) ...[
                const SizedBox(height: 16),
                Form(
                  key: form,
                  child: TextFormField(
                    controller: amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Cash received (₹)',
                      errorMaxLines: 3,
                    ),
                    validator: (s) {
                      final value = parseHallPrice(s ?? '');
                      if (value == null || value <= 0 || value > bill.due) {
                        return 'Enter ₹0.01 to ${hallPrice(bill.due)}.';
                      }
                      return null;
                    },
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => confirm(bill),
                  child: const Text('Record cash'),
                ),
              ],
              const SizedBox(height: 24),
              Text('Cash receipts', style: theme.textTheme.titleMedium),
              if (bill.receipts.isEmpty) const Text('No cash recorded.'),
              for (final r in bill.receipts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${hallPrice(r.amount)} · ${visitTime(r.recorded)} IST',
                        style: theme.textTheme.titleSmall,
                      ),
                      SelectableText('Receipt R-${r.id}'),
                      Text('Balance after payment ${hallPrice(r.remaining)}'),
                      TextButton.icon(
                        onPressed: exporting ? null : () => exportReceipt(r),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Save receipt'),
                      ),
                      const Divider(),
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
