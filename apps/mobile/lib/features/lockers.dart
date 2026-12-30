import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'workspace.dart';

String _date(DateTime d) => d.toIso8601String().substring(0, 10);
DateTime _today() {
  final now = DateTime.now().toUtc().add(const Duration(minutes: 330));
  return DateTime(now.year, now.month, now.day);
}

String _money(int value) =>
    '₹${value ~/ 100}.${(value % 100).toString().padLeft(2, '0')}';
int? lockerPaise(String s) {
  if (!RegExp(r'^\d{1,6}(\.\d{1,2})?$').hasMatch(s.trim())) return null;
  final parts = s.trim().split('.');
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

class LockersPage extends ConsumerStatefulWidget {
  const LockersPage(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<LockersPage> createState() => _LockersState();
}

class _LockersState extends ConsumerState<LockersPage> {
  DateTime start = _today(), finish = _today().add(const Duration(days: 29));
  bool requests = false, busy = false, more = false;
  int offset = 0;
  String? error;
  List<Map<String, dynamic>> items = [];
  bool get student => widget.branch.role == 'student';
  bool get owner => widget.branch.role == 'owner';
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  Future<void> load({Map<String, Object>? change}) async {
    if (!mounted || busy) return;
    setState(() {
      busy = true;
      error = null;
      items = [];
      more = false;
    });
    var saved = false;
    try {
      final api = ref.read(apiProvider);
      if (change != null) {
        await api.changeLocker(widget.branch.id, const Uuid().v4(), change);
        saved = true;
        requests = change['action'] != 'add';
        offset = 0;
      }
      final page = await api.lockers(
        widget.branch.id,
        start: _date(start),
        finish: _date(finish),
        requests: requests,
        offset: offset,
      );
      items = (page['items'] as List).cast<Map<String, dynamic>>();
      more = page['more'] as bool;
    } on DioException catch (e) {
      error = saved
          ? 'Saved. Refresh to see the latest records.'
          : switch (e.response?.statusCode) {
              409 => 'Check the locker label, dates and current request status. Refresh to see changes.',
              403 || 401 || 404 => 'Check your account and branch access.',
              _ => 'Could not confirm the latest status. Refresh before trying again.',
            };
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> dates() async {
    final today = _today();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      initialDateRange: start.isBefore(today)
          ? null
          : DateTimeRange(start: start, end: finish),
    );
    if (picked == null || !mounted) return;
    if (picked.duration.inDays >= 365) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Choose up to 365 days.')));
      return;
    }
    start = picked.start;
    finish = picked.end;
    offset = 0;
    await load();
  }

  Future<void> add() async {
    final body = await showDialog<Map<String, Object>>(
      context: context,
      builder: (_) => const _NewLocker(),
    );
    if (body != null) await load(change: body);
  }

  Widget button(Map<String, dynamic> item, String action, String text) {
    final rent = item['rent'] as int, deposit = item['deposit'] as int;
    final period = requests
        ? '${item['start']} to ${item['finish']}'
        : '${_date(start)} to ${_date(finish)}';
    return TextButton(
      onPressed: busy
          ? null
          : () async {
              final note = switch (action) {
                'collect' =>
                  'Confirm that you already received ${_money(rent + deposit)} including the deposit.',
                'refund' =>
                  'Confirm that you already returned the full deposit of ${_money(deposit)}.',
                'request' =>
                  'Rent ${_money(rent)} for this period. Refundable deposit ${_money(deposit)}. Approval is required.',
                'release' => 'Confirm the locker is empty. This frees it immediately. Record any deposit refund separately.',
                _ => 'This updates the request for the selected period.',
              };
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text('$text · ${item['label']}?'),
                  content: Text('$period\n\n$note'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Back'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(text),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await load(
                  change: {
                    'action': action,
                    'id': item['id'] as String,
                    if (action == 'request') ...{
                      'start': _date(start),
                      'finish': _date(finish),
                    },
                  },
                );
              }
            },
      child: Text(text),
    );
  }

  Widget card(Map<String, dynamic> item) {
    final status = item['status'] as String?;
    final rent = item['rent'] as int, deposit = item['deposit'] as int;
    final collected = item['collected'] == true,
        refunded = item['refunded'] == true;
    final ended = status == 'released' || status == 'expired';
    final available = item['available'] == true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${item['label']} · ${status ?? (available ? 'Available' : 'Allocated')}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (requests) ...[
              if (!student) Text("${item['name']} · ${item['code']}"),
              Text("${item['start']} to ${item['finish']}"),
            ],
            Text('Rent ${_money(rent)} · Deposit ${_money(deposit)}'),
            if (collected)
              Text(
                refunded
                    ? 'Deposit refunded'
                    : ended && deposit > 0
                    ? 'Deposit refund due'
                    : 'Payment recorded',
              ),
            Wrap(
              children: [
                if (student && available)
                  button(item, 'request', 'Request locker'),
                if (student && status == 'pending')
                  button(item, 'cancel', 'Cancel request'),
                if (!student && status == 'pending') ...[
                  if ((item['start'] as String).compareTo(_date(_today())) >= 0)
                    button(item, 'approve', 'Approve'),
                  button(item, 'decline', 'Decline'),
                ],
                if (owner &&
                    status == 'approved' &&
                    !collected &&
                    rent + deposit > 0)
                  button(item, 'collect', 'Record payment'),
                if (!student && status == 'approved')
                  button(item, 'release', 'Release'),
                if (owner && ended && collected && !refunded && deposit > 0)
                  button(item, 'refund', 'Record refund'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Lockers'),
      actions: [
        IconButton(
          onPressed: busy ? null : () => load(),
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: PageBody(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.branch.name,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final view in [false, true])
                ChoiceChip(
                  label: Text(
                    view
                        ? (student ? 'My requests' : 'Requests')
                        : 'Availability',
                  ),
                  selected: requests == view,
                  onSelected: busy
                      ? null
                      : (_) {
                          requests = view;
                          offset = 0;
                          load();
                        },
                ),
            ],
          ),
          if (!requests) ...[
            OutlinedButton.icon(
              onPressed: busy ? null : dates,
              icon: const Icon(Icons.date_range),
              label: Text('${_date(start)} to ${_date(finish)}'),
            ),
            const Text(
              'Both dates included · India time. Rent is per allocation.',
            ),
            if (owner)
              FilledButton.icon(
                onPressed: busy ? null : add,
                icon: const Icon(Icons.add),
                label: const Text('Add locker'),
              ),
          ],
          if (busy)
            const LinearProgressIndicator()
          else if (error != null)
            Text(error!)
          else if (items.isEmpty)
            Text(requests ? 'No requests here yet.' : 'No lockers here yet.')
          else
            ...items.map(card),
          Wrap(
            children: [
              if (offset > 0)
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          offset -= 25;
                          load();
                        },
                  child: const Text('Previous'),
                ),
              if (more)
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          offset += 25;
                          load();
                        },
                  child: const Text('Next'),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _NewLocker extends StatefulWidget {
  const _NewLocker();
  @override
  State<_NewLocker> createState() => _NewLockerState();
}

class _NewLockerState extends State<_NewLocker> {
  final form = GlobalKey<FormState>();
  String label = '';
  int rent = 0, deposit = 0;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add locker'),
    content: SingleChildScrollView(
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Locker label',
                hintText: 'L-01',
              ),
              maxLength: 16,
              onChanged: (v) => label = v.trim().toUpperCase(),
              validator: (_) =>
                  RegExp(r'^[A-Z0-9][A-Z0-9-]{0,15}$').hasMatch(label)
                  ? null
                  : 'Use letters, digits and hyphens',
            ),
            for (final fee in [true, false])
              TextFormField(
                initialValue: '0',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: fee
                      ? 'Rent per allocation (₹)'
                      : 'Refundable deposit (₹)',
                ),
                validator: (v) => lockerPaise(v ?? '') == null
                    ? 'Enter 0 to 999999.99'
                    : null,
                onSaved: (v) {
                  if (fee) {
                    rent = lockerPaise(v!)!;
                  } else {
                    deposit = lockerPaise(v!)!;
                  }
                },
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            form.currentState!.save();
            Navigator.pop(context, <String, Object>{
              'action': 'add',
              'label': label,
              'rent': rent,
              'deposit': deposit,
            });
          }
        },
        child: const Text('Add locker'),
      ),
    ],
  );
}
