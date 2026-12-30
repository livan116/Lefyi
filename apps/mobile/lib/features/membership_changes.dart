import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'seats.dart' show dateLabel;
import 'student.dart';
import 'workspace.dart';

typedef _Row = Map<String, dynamic>;
String _last(String exclusive) => dateLabel(
  DateTime.parse('${exclusive}T00:00Z').subtract(const Duration(days: 1)),
);

class ChangeInbox extends ConsumerStatefulWidget {
  const ChangeInbox(this.branch, {super.key});
  final Branch branch;
  @override
  ConsumerState<ChangeInbox> createState() => _InboxState();
}

class _InboxState extends ConsumerState<ChangeInbox> {
  final cursors = <String?>[null];
  _Row? page;
  bool busy = true;
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() {
      busy = true;
      page = null;
    });
    try {
      page = await ref
          .read(apiProvider)
          .pendingChanges(widget.branch.id, after: cursors.last);
    } on DioException {
      page = null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = (page?['items'] as List? ?? []).cast<_Row>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Membership requests'),
        actions: [
          IconButton(
            tooltip: 'Refresh requests',
            onPressed: busy ? null : load,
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
            if (busy)
              const LinearProgressIndicator()
            else if (page == null)
              const Text('Unable to load requests. Refresh to try again.')
            else if (items.isEmpty)
              const Text('No pending requests on this page.'),
            for (final row in items)
              Card(
                child: ListTile(
                  title: Text(
                    "${row['student']['name']} · ${row['student']['code']}",
                  ),
                  subtitle: Text(
                    "${row['kind'] == 'freeze' ? 'Freeze' : 'Seat transfer'} · ${row['membership']['seat']}",
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => MembershipChangesPage(
                          widget.branch,
                          Student(row['student'] as _Row),
                          Membership(row['membership'] as _Row),
                        ),
                      ),
                    );
                    await load();
                  },
                ),
              ),
            if (!busy)
              Wrap(
                children: [
                  if (cursors.length > 1)
                    TextButton(
                      onPressed: () {
                        cursors.removeLast();
                        load();
                      },
                      child: const Text('Previous'),
                    ),
                  if (page?['next'] != null)
                    TextButton(
                      onPressed: () {
                        cursors.add(page!['next'] as String);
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
}

class MembershipChangesPage extends ConsumerStatefulWidget {
  const MembershipChangesPage(
    this.branch,
    this.student,
    this.member, {
    super.key,
  });
  final Branch branch;
  final Student student;
  final Membership member;
  @override
  ConsumerState<MembershipChangesPage> createState() => _ChangesState();
}

class _ChangesState extends ConsumerState<MembershipChangesPage> {
  _Row? data;
  String? error, key;
  bool busy = true;
  Map<String, Object>? retry;
  bool get owner => widget.branch.role == 'owner';
  Membership get member => widget.member;
  _Row get policy => data!['policy'] as _Row;
  @override
  void initState() {
    super.initState();
    Future.microtask(() => load());
  }

  Future<void> load({Map<String, Object>? body, bool again = false}) async {
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
      retry = null;
    });
    final api = ref.read(apiProvider);
    final b = widget.branch.id, s = widget.student.id, t = member.id;
    var saved = false;
    try {
      if (body != null) {
        if (!again) {
          key = const Uuid().v4();
        }
        await api.membershipChanges(b, s, t, key: key, body: body);
        saved = true;
      }
      data = await api.membershipChanges(b, s, t);
    } on DioException catch (e) {
      data = null;
      final status = e.response?.statusCode;
      if (saved) {
        error = 'Saved. Refresh to see the current status.';
      } else if (status == 409) {
        error = 'No changes made. Check the current seat, dates, branch holidays, policy, attendance and renewal status.';
      } else if ([401, 403, 404].contains(status)) {
        error = 'Check your account and membership access.';
      } else if (status == 400) {
        error = 'Check the dates, reason and seat label.';
      } else {
        retry = body;
        error = 'Unable to confirm the current status. Try again.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> configure() async {
    final form = GlobalKey<FormState>();
    final fields = <String, Object>{
      'action': 'policy',
      'version': policy['version'] as int,
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Branch freeze policy'),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Applies to fixed seats in this branch. Pending freezes will need a new request after a policy change. Approved freezes stay unchanged.',
              ),
              for (final (field, label, min, max) in [
                ('maxDays', 'Maximum days (0 disables)', 0, 31),
                ('notice', 'Advance notice in days', 1, 90),
                ('minTerm', 'Minimum plan days', 1, 365),
              ])
                TextFormField(
                  initialValue: policy[field].toString(),
                  decoration: InputDecoration(labelText: label),
                  keyboardType: TextInputType.number,
                  validator: (v) {
                    final n = int.tryParse(v ?? '');
                    return n == null || n < min || n > max
                        ? 'Enter $min to $max'
                        : null;
                  },
                  onSaved: (v) => fields[field] = int.parse(v!),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                form.currentState!.save();
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Save policy'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await load(body: fields);
    }
  }

  Future<void> request(bool freeze) async {
    final end = data!['endExclusive'] as String;
    final seat = data!['seat'] as String;
    final fields = <String, Object>{
      'action': freeze ? 'freeze' : 'transfer',
      'version': policy['version'] as int,
      'seat': seat,
      'endExclusive': end,
    };
    String impact =
        'Only future sessions move. The seat must be free for every remaining session. Current visits must end first. Fees and dates stay unchanged.';
    if (freeze) {
      final now = DateTime.now().toUtc().add(const Duration(minutes: 330));
      final allowed = DateTime(
        now.year,
        now.month,
        now.day + (policy['notice'] as int),
      );
      final first = DateTime.parse(member.start);
      final last = DateTime.parse(_last(end));
      if (allowed.isAfter(last)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Too few days remain for the required notice.'),
          ),
        );
        return;
      }
      final range = await showDateRangePicker(
        context: context,
        helpText: 'Select service dates to freeze',
        firstDate: first.isAfter(allowed) ? first : allowed,
        lastDate: last,
      );
      if (!mounted || range == null) return;
      final a = dateLabel(range.start), z = dateLabel(range.end);
      final days =
          DateTime.parse('${z}T00:00Z')
              .difference(DateTime.parse('${a}T00:00Z'))
              .inDays +
          1;
      if (days > (policy['maxDays'] as int)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Choose at most ${policy['maxDays']} days.")),
        );
        return;
      }
      fields.addAll({'start': a, 'finish': z});
      final extended = dateLabel(
        DateTime.parse('${end}T00:00Z').add(Duration(days: days)),
      );
      impact =
          'No check-in for $a through $z. Seat $seat stays reserved. Last service date changes from ${_last(end)} to ${_last(extended)} at no extra cost, subject to approval and availability.';
    }
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(freeze ? 'Request freeze' : 'Request transfer'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(impact),
              if (!freeze)
                TextFormField(
                  maxLength: 16,
                  decoration: const InputDecoration(
                    labelText: 'New seat label',
                  ),
                  validator: (v) {
                    final label = v!.trim().toUpperCase();
                    return label == seat ||
                            !RegExp(r'^[A-Z0-9][A-Z0-9-]{0,15}$')
                                .hasMatch(label)
                        ? 'Enter another seat label'
                        : null;
                  },
                  onSaved: (v) => fields['target'] = v!.trim().toUpperCase(),
                ),
              TextFormField(
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Reason',
                  helperText: 'Leave out medical or sensitive details.',
                ),
                validator: (v) => v!.trim().isEmpty ? 'Enter a reason' : null,
                onSaved: (v) => fields['reason'] = v!.trim(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                form.currentState!.save();
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Send request'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await load(body: fields);
    }
  }

  Widget card(_Row row) {
    final freeze = row['kind'] == 'freeze';
    final impact = freeze
        ? "${row['start']} through ${row['finish']} · Seat ${row['fromSeat']} retained\nLast service date ${_last(row['oldEnd'] as String)} → ${_last(row['newEnd'] as String)}"
        : "Seat ${row['fromSeat']} → ${row['toSeat']} · All remaining sessions";
    Widget act(String action, String label) => TextButton(
      onPressed: () async {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('$label request?'),
            content: Text(
              "${widget.student.name}\n$impact\n\nFees stay unchanged. Only approval changes the allocation.",
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Back'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(label),
              ),
            ],
          ),
        );
        if (ok == true) {
          await load(body: {'action': action, 'id': row['id'] as String});
        }
      },
      child: Text(label),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "${freeze ? 'Freeze' : 'Seat transfer'} · ${row['state']}",
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text("${row['requested']} IST"),
            Text(impact),
            Text("Reason · ${row['reason']}"),
            if (row['state'] == 'pending')
              Wrap(
                children: [
                  if (owner) ...[
                    act('approve', 'Approve'),
                    act('decline', 'Decline'),
                  ],
                  if (row['mine'] == true) act('withdraw', 'Withdraw'),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = (data?['items'] as List? ?? []).cast<_Row>();
    final pending = rows.any((e) => e['state'] == 'pending');
    final frozen =
        member.frozenFrom != null ||
        rows.any((e) => e['kind'] == 'freeze' && e['state'] == 'approved');
    return Scaffold(
      appBar: AppBar(
        title: const Text('Freeze or transfer'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  widget.student.name,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text('${widget.branch.name} · ${member.planName}'),
                if (busy)
                  const LinearProgressIndicator()
                else if (error != null) ...[
                  Text(error!),
                  FilledButton(
                    onPressed: () => load(body: retry, again: retry != null),
                    child: Text(retry == null ? 'Refresh' : 'Retry'),
                  ),
                ] else if (data != null) ...[
                  Text(
                    "Seat ${data!['seat']} · Last service ${_last(data!['endExclusive'] as String)}",
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Freeze policy',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    policy['maxDays'] == 0
                        ? 'Freezes are disabled.'
                        : "One freeze up to ${policy['maxDays']} days. Give ${policy['notice']} days’ notice. Minimum plan length is ${policy['minTerm']} days. The seat stays reserved. Branch holidays cannot overlap the freeze or extension.",
                  ),
                  if (owner)
                    TextButton(
                      onPressed: configure,
                      child: const Text('Edit branch policy'),
                    ),
                  if (!pending && member.status != 'expired')
                    Wrap(
                      spacing: 8,
                      children: [
                        if (!frozen &&
                            (policy['maxDays'] as int) > 0 &&
                            member.renewalDays >= (policy['minTerm'] as int))
                          FilledButton(
                            onPressed: () => request(true),
                            child: const Text('Request freeze'),
                          ),
                        OutlinedButton(
                          onPressed: () => request(false),
                          child: const Text('Request transfer'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 16),
                  Text(
                    'Recent requests',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (rows.isEmpty)
                    const Text('No requests for this membership.'),
                  ...rows.map(card),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
