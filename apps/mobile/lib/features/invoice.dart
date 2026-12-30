import '../app/design.dart' show PageBody;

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
  String? checkoutKey;
  String? error;
  bool busy = true;
  String? exporting;
  Future<void> exportReceipt(HallReceipt receipt, {bool pdf = false}) async {
    if (exporting != null) return;
    setState(() => exporting = receipt.id);
    try {
      final bytes = await ref
          .read(apiProvider)
          .receipt(
            widget.branch.id,
            widget.student.id,
            widget.membership.id,
            receipt.id,
            pdf: pdf,
          );
      if (!mounted) return;
      final saved = await FilePicker.saveFile(
        fileName: 'lefyi-${receipt.id}.${pdf ? "pdf" : "txt"}',
        bytes: bytes,
        mimeType: pdf ? 'application/pdf' : 'text/plain',
        dialogTitle: 'Save receipt',
      );
      if (mounted && saved != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Receipt saved.')));
      }
    } on ReceiptPending {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'PDF still preparing. Try again shortly or save the text receipt.',
            ),
          ),
        );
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
      if (mounted) setState(() => exporting = null);
    }
  }

  CashEntry? retry;
  TransferAction? retryTransfer;
  RefundEntry? retryRefund;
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

  Future<void> load([
    CashEntry? entry,
    TransferAction? action,
    RefundEntry? refund,
    String? checkoutAction,
  ]) async {
    if (!mounted || (busy && checkoutAction != null)) return;
    final order = invoice?.checkout;
    setState(() {
      busy = true;
      error = null;
      invoice = null;
    });
    try {
      final api = ref.read(apiProvider);
      final data = checkoutAction != null
          ? await api.checkout(
              widget.branch.id,
              widget.student.id,
              widget.membership.id,
              key: checkoutKey ??= const Uuid().v4(),
              order: checkoutAction == 'start' ? null : order!.id,
              action: checkoutAction,
            )
          : refund != null
          ? await api.refund(
              widget.branch.id,
              widget.student.id,
              widget.membership.id,
              refund,
            )
          : action != null
          ? await api.transfer(
              widget.branch.id,
              widget.student.id,
              widget.membership.id,
              action,
            )
          : await api.invoice(
              widget.branch.id,
              widget.student.id,
              widget.membership.id,
              cash: entry,
            );
      if (!mounted) return;
      amount.clear();
      invoice = data;
      if (order?.renewal == true &&
          order?.state == 'pending' &&
          data.checkout?.id != order?.id) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Check membership history for the renewed term and its receipt.',
            ),
          ),
        );
      }
      if (checkoutAction != null || data.checkout?.state == 'pending') {
        checkoutKey = null;
      }
      retryRefund = null;
      if (refund != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Refund recorded. Balance updated.')),
        );
      }
      retryTransfer = null;
      retry = null;
      if (entry != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cash recorded. Receipt saved.')),
        );
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final code = e.response?.statusCode;
      retryRefund = null;
      retryTransfer = null;
      retry = null;
      if (code == 409) {
        error = 'The balance changed or this payment conflicts with another entry. Refresh and review receipts before continuing.';
      } else if ([401, 403, 404].contains(code)) {
        error =
            'Invoice unavailable. Return to your workspace to check access.';
      } else if (checkoutAction != null) {
        error = 'Test payment status unknown. Refresh the invoice and check the receipts before trying again.';
      } else if (refund != null) {
        retryRefund = refund;
        error = 'Refund unconfirmed. Check the history or retry the same entry. Do not repeat the payment return.';
      } else if (action != null) {
        retryTransfer = action;
        error = 'Transfer update unconfirmed. Retry with the same details or refresh to check its status.';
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

  Future<void> report(HallInvoice bill) async {
    final key = GlobalKey<FormState>();
    String reference = '';
    int value = 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Report UPI transfer'),
        content: Form(
          key: key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${widget.student.name} · ${widget.student.code}\nDue ${hallPrice(bill.due)}',
              ),
              TextFormField(
                decoration: const InputDecoration(
                  labelText: 'Transfer amount (₹)',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (s) {
                  value = parseHallPrice(s ?? '') ?? 0;
                  return value > 0 && value <= bill.due
                      ? null
                      : 'Enter ₹0.01 to ${hallPrice(bill.due)}.';
                },
              ),
              TextFormField(
                decoration: const InputDecoration(
                  labelText: '12-digit reference',
                ),
                keyboardType: TextInputType.number,
                autocorrect: false,
                enableSuggestions: false,
                validator: (s) {
                  reference = s?.trim() ?? '';
                  return RegExp(r'^[0-9]{12}$').hasMatch(reference)
                      ? null
                      : 'Enter the 12-digit reference.';
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Use a demo reference only. Never enter a PIN. The balance stays unchanged until owner review.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: const Text('Send for review'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      await load(null, (
        key: const Uuid().v4(),
        body: <String, Object>{'amountPaise': value, 'reference': reference},
      ));
    }
  }

  Future<void> review(TransferReport item, bool match) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(match ? 'Confirm manual match?' : 'Reject report?'),
        content: Text(
          '${widget.student.name} · ${widget.student.code}\n${hallPrice(item.amount)} · ${item.reference}\n\n${match ? "Confirm only after checking the hall’s own bank records. This issues a demo receipt without provider verification." : "No receipt will be issued."}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(match ? 'I checked the credit' : 'Confirm rejection'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      await load(null, (
        key: const Uuid().v4(),
        body: <String, Object>{
          'transferId': item.id,
          'decision': match ? 'matched' : 'rejected',
        },
      ));
    }
  }

  Future<void> recordRefund(HallInvoice bill, HallReceipt receipt) async {
    final available = bill.available(receipt);
    final upi = receipt.manualUpi;
    final simulated = receipt.simulated;
    final method = upi
        ? 'manual_upi'
        : simulated
        ? 'sandbox'
        : 'cash';
    final channel = upi ? 'UPI' : 'cash';
    String? reference;
    final key = GlobalKey<FormState>();
    String? reason;
    int value = 0;
    final review = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(
          upi
              ? 'Record a UPI refund'
              : simulated
              ? 'Simulate online refund'
              : 'Record a cash refund',
        ),
        content: Form(
          key: key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Refundable · ${hallPrice(available)}'),
              if (upi) ...[
                const Text(
                  'Record an existing UPI return. Use a fictional 12-digit refund reference in this demo.',
                ),
                TextFormField(
                  decoration: const InputDecoration(
                    labelText: 'Refund reference',
                  ),
                  keyboardType: TextInputType.number,
                  validator: (input) {
                    reference = input?.trim();
                    return RegExp(r'^[0-9]{12}$').hasMatch(reference ?? '')
                        ? null
                        : 'Enter 12 digits.';
                  },
                ),
              ],
              if (simulated) const Text('Simulation only. No money moves.'),
              TextFormField(
                decoration: InputDecoration(
                  labelText: upi
                      ? 'UPI returned (₹)'
                      : simulated
                      ? 'Test refund (₹)'
                      : 'Cash returned (₹)',
                  errorMaxLines: 3,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (s) {
                  value = parseHallPrice(s ?? '') ?? 0;
                  return value > 0 && value <= available
                      ? null
                      : 'Enter ₹0.01 to ${hallPrice(available)}.';
                },
              ),
              DropdownButtonFormField<String>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Reason'),
                items: [
                  for (final e in refundReasons.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => reason = v,
                validator: (v) => v == null ? 'Select a reason.' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: const Text('Review refund'),
          ),
        ],
      ),
    );
    if (!mounted || review != true) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(
          simulated
              ? 'Confirm simulated refund?'
              : 'Confirm $channel returned?',
        ),
        content: Text(
          '${widget.student.name} · ${widget.student.code}\nReceipt R-${receipt.id}\n${refundReasons[reason]} · ${hallPrice(value)}\n\n${simulated
              ? 'This reverses the simulated credit only.'
              : upi
              ? 'This records UPI already returned under reference $reference.'
              : 'This records cash already returned.'} The balance due increases by ${hallPrice(value)}. The original receipt and membership stay in place. This entry is permanent.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              simulated
                  ? 'Simulate refund'
                  : upi
                  ? 'I returned via UPI'
                  : 'I returned the cash',
            ),
          ),
        ],
      ),
    );
    if (mounted && yes == true) {
      await load(null, null, (
        key: const Uuid().v4(),
        receipt: receipt.id,
        method: method,
        reference: reference,
        amount: value,
        expected: available,
        reason: reason!,
      ));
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
    final order = bill?.checkout;
    void simulate(String action) => load(null, null, null, action);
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
      body: PageBody(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.branch.name, style: theme.textTheme.titleLarge),
            Text('${widget.student.name} · ${widget.student.code}'),
            Text('${m.planName} · ${m.start} · ${m.renewalDays} days'),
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
              if (retryRefund != null)
                FilledButton(
                  onPressed: () => load(null, null, retryRefund),
                  child: const Text('Retry refund entry'),
                ),
              if (retryTransfer != null)
                FilledButton(
                  onPressed: () => load(null, retryTransfer),
                  child: const Text('Retry transfer update'),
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
                      Row(
                        children: [
                          Icon(
                            bill.due == 0
                                ? Icons.check_circle_outline
                                : Icons.receipt_long_outlined,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              bill.due == 0
                                  ? 'Paid in full'
                                  : 'Outstanding balance',
                              style: theme.textTheme.labelLarge,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        hallPrice(bill.due),
                        style: theme.textTheme.headlineLarge!.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (bill.total > 0)
                        LinearProgressIndicator(
                          value: (bill.paid / bill.total).clamp(0.0, 1.0),
                          semanticsLabel: 'Share paid',
                        ),
                      const SizedBox(height: 10),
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
              if (ref.read(apiProvider).sandboxEnabled &&
                  ['owner', 'student'].contains(widget.branch.role) &&
                  (bill.due > 0 ||
                      order?.state == 'pending' ||
                      order?.state == 'review')) ...[
                const SizedBox(height: 16),
                Text('Test checkout', style: theme.textTheme.titleMedium),
                const Text('Simulation only. No money moves.'),
                if (order?.renewal == true)
                  Text(
                    'Same-plan renewal from ${widget.membership.endExclusive}. The new term starts only after payment verification and an availability check.',
                  ),
                if (order != null && order.state == 'review') ...[
                  Text(
                    order.renewal
                        ? 'Renewal could not be completed. Payment held for review. Do not pay again.'
                        : 'The balance changed during checkout. Payment held for review. Do not pay again.',
                  ),
                  Text('Held amount ${hallPrice(order.amount)}'),
                  if (widget.branch.role == 'owner')
                    OutlinedButton(
                      onPressed: () async {
                        final confirmReturn = await showDialog<bool>(
                          context: context,
                          builder: (dialog) => AlertDialog(
                            title: const Text('Return held test payment?'),
                            content: Text(
                              'Return the simulated ${hallPrice(order.amount)} for ${bill.number}. The outstanding balance stays at ${hallPrice(bill.due)}. No cash changes hands.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dialog, false),
                                child: const Text('Cancel'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(dialog, true),
                                child: const Text('Confirm return'),
                              ),
                            ],
                          ),
                        );
                        if (mounted &&
                            confirmReturn == true &&
                            invoice?.checkout?.id == order.id) {
                          simulate('return');
                        }
                      },
                      child: const Text('Return held test payment'),
                    ),
                ] else if (order != null && order.state == 'pending') ...[
                  Text('Pending payment of ${hallPrice(order.amount)}'),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (order.canSimulate) ...[
                        FilledButton(
                          onPressed: () => simulate('capture'),
                          child: const Text('Simulate approval'),
                        ),
                        OutlinedButton(
                          onPressed: () => simulate('fail'),
                          child: const Text('Decline'),
                        ),
                        OutlinedButton(
                          onPressed: () => simulate('delay'),
                          child: const Text('Delay confirmation'),
                        ),
                      ],
                      TextButton(
                        onPressed: () => simulate('reconcile'),
                        child: const Text('Check payment status'),
                      ),
                    ],
                  ),
                ] else ...[
                  if (order?.state == 'failed')
                    const Text('Payment declined. No credit was applied.'),
                  if (order?.state == 'returned')
                    const Text(
                      'Held test payment returned. No credit was applied.',
                    ),
                  FilledButton(
                    onPressed: () => simulate('start'),
                    child: const Text('Start test checkout'),
                  ),
                ],
              ],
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
              if (bill.due > 0 &&
                  ['staff', 'manager'].contains(widget.branch.role))
                OutlinedButton(
                  onPressed: () => report(bill),
                  child: const Text('Report UPI transfer'),
                ),
              if (bill.transfers.isNotEmpty) ...[
                Text('Manual UPI review', style: theme.textTheme.titleMedium),
                const Text(
                  'No provider verification. Pending reports do not reduce the balance.',
                ),
                for (final item in bill.transfers)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${hallPrice(item.amount)} · ${item.status}'),
                          Text('Reference ${item.reference}'),
                          Text('${visitTime(item.reported)} IST'),
                          if (item.status == 'pending' &&
                              widget.branch.role == 'owner')
                            Wrap(
                              children: [
                                TextButton(
                                  onPressed: () => review(item, false),
                                  child: const Text('Reject'),
                                ),
                                FilledButton.tonal(
                                  onPressed: item.amount > bill.due
                                      ? null
                                      : () => review(item, true),
                                  child: const Text('Match credit'),
                                ),
                              ],
                            ),
                          if (item.status == 'pending' &&
                              item.amount > bill.due)
                            const Text(
                              'Amount exceeds current balance. Check the transfer separately.',
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              Text('Receipts', style: theme.textTheme.titleMedium),
              if (bill.receipts.isEmpty) const Text('No receipts issued.'),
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
                      Text(
                        r.simulated
                            ? 'Simulated online payment'
                            : r.manualUpi
                            ? 'Manual UPI · matched by owner without provider verification'
                            : 'Cash',
                      ),
                      SelectableText('Receipt R-${r.id}'),
                      Text('Balance after payment ${hallPrice(r.remaining)}'),
                      for (final f in bill.refunds.where(
                        (f) => f.receipt == r.id,
                      )) ...[
                        Text(
                          'Refunded ${hallPrice(f.amount)} · ${visitTime(f.recorded)} IST',
                        ),
                        Text(refundReasons[f.reason] ?? 'Refund'),
                        SelectableText('Refund F-${f.id}'),
                      ],
                      if (bill.available(r) == 0) const Text('Fully refunded'),
                      if (widget.branch.role == 'owner' &&
                          (!r.simulated ||
                              ref.read(apiProvider).sandboxEnabled) &&
                          bill.available(r) > 0)
                        OutlinedButton(
                          onPressed: () => recordRefund(bill, r),
                          child: Text(
                            r.manualUpi
                                ? 'Record UPI refund'
                                : r.simulated
                                ? 'Simulate online refund'
                                : 'Record cash refund',
                          ),
                        ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: exporting != null
                                ? null
                                : () => exportReceipt(r, pdf: true),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Save PDF'),
                          ),
                          TextButton.icon(
                            onPressed: exporting != null
                                ? null
                                : () => exportReceipt(r),
                            icon: const Icon(Icons.download_outlined),
                            label: const Text('Save text'),
                          ),
                        ],
                      ),
                      if (exporting == r.id)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Preparing receipt',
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
