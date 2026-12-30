import '../app/design.dart' show PageBody;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'memberships.dart';
import 'plan_dialog.dart';
import 'seats.dart' show dateLabel;
import 'student.dart';
import 'workspace.dart';

const _labels = {
  'open': 'Open',
  'due': 'Due today or earlier',
  'waiting': 'Waitlist',
  'offered': 'Offers',
  'new': 'New',
  'contacted': 'Contacted',
  'visit': 'Visit scheduled',
  'trial': 'Trial scheduled',
  'completed': 'Trial completed',
  'admitted': 'Admitted',
  'lost': 'Lost',
  'all': 'All',
};
DateTime _today() {
  final now = DateTime.now().toUtc().add(const Duration(minutes: 330));
  return DateTime(now.year, now.month, now.day);
}

typedef _Data = Map<String, dynamic>;

class AdmissionsPage extends ConsumerStatefulWidget {
  const AdmissionsPage(this.branch, {super.key, this.initialView = 'open'});
  final String initialView;
  final Branch branch;
  @override
  ConsumerState<AdmissionsPage> createState() => _Pipeline();
}

class _Pipeline extends ConsumerState<AdmissionsPage> {
  Branch get branch => widget.branch;
  bool get owner => branch.role == 'owner';
  late String view = widget.initialView;
  int offset = 0;
  bool busy = true;
  _Data? page;
  List<ShiftPlan> plans = [];
  String? error;
  Map<String, Object?>? retry;
  String? nonce;
  @override
  void initState() {
    super.initState();
    Future.microtask(() => load());
  }

  Future<void> load({
    String? filter,
    int? skip,
    Map<String, Object?>? body,
    bool again = false,
  }) async {
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
      retry = null;
      if (filter != null) {
        view = filter;
        offset = 0;
      }
      if (skip != null) {
        offset = skip;
      }
    });
    final api = ref.read(apiProvider);
    bool saved = false;
    try {
      if (body != null) {
        if (!again) {
          nonce = const Uuid().v4();
        }
        final result = await api.saveEnquiry(branch.id, nonce!, body);
        saved = true;
        view = result['stage'] as String;
        offset = 0;
      }
      plans = await api.plans(branch.id);
      page = await api.enquiries(branch.id, view, offset);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      page = null;
      if (saved) {
        error = 'Saved. Refresh the admissions list.';
      } else if (status == 409) {
        error = switch (body?['action']) {
          'match' => 'No eligible match right now. Check seat availability, dates, plan version and budget.',
          'admit' => 'Check the offer, seat, student code and existing phone records. No new membership was created.',
          'create' => 'Check the seat label, start date, current plan and any open enquiry with this number.',
          _ => 'This enquiry changed or the action is unavailable. Refresh to review it.',
        };
      } else if ([401, 403, 404].contains(status)) {
        error = 'Check your branch access and sign in again.';
      } else if (status == 400 || status == 422) {
        error = 'Check the dates and details before saving.';
      } else {
        error = 'Unable to confirm the latest status. Try again.';
        retry = body;
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> policy() async {
    final rule = page?['rule'] as _Data? ?? {};
    bool paused = rule['paused'] == true;
    String priority = rule['priority'] as String? ?? 'oldest';
    String reason = '';
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Waitlist settings'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Pause new offers'),
                    subtitle: const Text(
                      'Existing offers keep their expiry times.',
                    ),
                    value: paused,
                    onChanged: (v) => update(() => paused = v),
                  ),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: priority,
                    decoration: const InputDecoration(labelText: 'Priority'),
                    items: const [
                      DropdownMenuItem(
                        value: 'oldest',
                        child: Text('Oldest request'),
                      ),
                      DropdownMenuItem(
                        value: 'soonest',
                        child: Text('Earliest start'),
                      ),
                    ],
                    onChanged: (v) => update(() => priority = v!),
                  ),
                  TextFormField(
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: 'Reason for change',
                    ),
                    onChanged: (v) => reason = v.trim(),
                    validator: (_) => reason.isEmpty ? 'Enter a reason' : null,
                  ),
                ],
              ),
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
                  Navigator.pop(ctx, true);
                }
              },
              child: const Text('Save settings'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      await load(
        body: {
          'action': 'policy',
          'version': rule['version'] ?? 0,
          'priority': priority,
          'paused': paused,
          'reason': reason,
        },
      );
    }
  }

  Future<void> add() async {
    final body = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _Intake(plans),
    );
    if (body != null && mounted) {
      await load(body: body);
    }
  }

  Future<void> act(_Data row, String action, String title) async {
    final fields = <String, Object?>{
      'action': action,
      'id': row['id'],
      'version': row['version'],
    };
    if (action == 'admit' || action == 'lost' || action == 'revoke') {
      final form = GlobalKey<FormState>();
      var value = '';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row['name'] as String),
                  if (action == 'admit')
                    Text(
                      "${row['plan']} · ${row['days']} days from ${row['start']} · Seat ${row['seat']}\n${hallPrice(row['price'] as int)} due. This creates the student and membership. Record payment separately.",
                    ),
                  if (action == 'lost')
                    const Text(
                      'Closes the enquiry and releases any remaining offer holds.',
                    ),
                  if (action == 'revoke')
                    const Text('Stop using this number for follow-ups.'),
                  if (action != 'revoke')
                    TextFormField(
                      maxLength: action == 'admit' ? 20 : 100,
                      decoration: InputDecoration(
                        labelText: action == 'lost'
                            ? 'Reason for loss'
                            : 'New student code',
                      ),
                      onChanged: (v) => value = v.trim(),
                      validator: (_) => action == 'lost'
                          ? (value.isEmpty ? 'Enter a reason' : null)
                          : (RegExp(r'^[A-Z0-9][A-Z0-9-]{0,19}$')
                                    .hasMatch(value.toUpperCase())
                                ? null
                                : 'Use letters, digits or hyphens'),
                    ),
                ],
              ),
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
                  Navigator.pop(ctx, true);
                }
              },
              child: Text(title),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (action == 'admit') {
        fields.addAll({'code': value.toUpperCase(), 'price': row['price']});
      }
      if (action == 'lost') {
        fields.addAll({'followUp': null, 'reason': value});
      }
    } else {
      final today = _today(), last = DateTime.parse(row['start'] as String);
      if (last.isBefore(today)) return;
      final date = await showDatePicker(
        context: context,
        helpText: switch (action) {
          'visit' => 'Visit date',
          'trial' => 'Trial date',
          _ => 'Next follow-up',
        },
        firstDate: today,
        lastDate: last,
        initialDate: today,
      );
      if (date == null || !mounted) return;
      fields.addAll({'followUp': dateLabel(date), 'reason': null});
    }
    await load(body: fields);
  }

  Widget card(_Data r) {
    final stage = r['stage'] as String;
    final live = r['live'] == true;
    final closed = stage == 'admitted' || stage == 'lost';
    final timely = (r['start'] as String).compareTo(dateLabel(_today())) >= 0;
    Widget button(String action, String label) => TextButton(
      onPressed: busy ? null : () => act(r, action, label),
      child: Text(label),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              r['name'] as String,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              "${_labels[stage]} · ${r['source']} · ${r['mine'] == true ? 'Assigned to me' : 'Branch team'}",
            ),
            if (r['consent'] == true && r['phone'] != null)
              Text("${r['phone']} · Unverified")
            else
              const Text('No contact permission'),
            const Divider(),
            Text(
              "${r['plan']} · ${r['opens']}–${r['closes']} · ${r['days']} days",
            ),
            Text("From ${r['start']} · ${r['preferredSeat'] ?? 'Any seat'}"),
            Text(
              "Fee ${hallPrice(r['price'] as int)}${r['budget'] == null ? '' : ' · Budget ${hallPrice(r['budget'] as int)}'}",
            ),
            if (r['followUp'] != null)
              Text(
                "${r['due'] == true ? 'Due' : 'Follow-up'} · ${r['followUp']}",
                style: Theme.of(context).textTheme.titleSmall,
              ),
            if (r['reason'] != null) Text("Reason · ${r['reason']}"),
            if (stage == 'waiting')
              Text("Waiting ${r['waitDays']} days · No seat held"),
            if (stage == 'offered')
              Text(
                live
                    ? "Seat ${r['seat']} held until ${r['expiry']} IST"
                    : 'Offer expired or released',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            if (!closed)
              Wrap(
                children: [
                  if (timely && stage != 'offered') ...[
                    if (r['consent'] == true && stage == 'new')
                      button('contacted', 'Mark contacted'),
                    if (['new', 'contacted'].contains(stage))
                      button('visit', 'Schedule visit'),
                    if (['contacted', 'visit'].contains(stage))
                      button('trial', 'Schedule trial'),
                    if (stage == 'trial') button('completed', 'Complete trial'),
                    if (stage != 'waiting') button('waiting', 'Join waitlist'),
                    button('follow', 'Set follow-up'),
                  ],
                  if (stage == 'offered' && owner) ...[
                    if (live) button('admit', 'Confirm admission'),
                    if (timely && r['attempts'] < 3)
                      button('waiting', 'Return to queue'),
                  ],
                  if (r['consent'] == true)
                    button('revoke', 'Withdraw consent'),
                  if (stage != 'offered' || owner) button('lost', 'Mark lost'),
                ],
              ),
            if (r['student'] != null)
              FilledButton.tonal(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        MembershipsPage(branch, Student(r['student'] as _Data)),
                  ),
                ),
                child: const Text('Membership & invoice'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final counts = page?['counts'] as _Data? ?? {};
    final items = (page?['items'] as List? ?? []).cast<_Data>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admissions'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: PageBody(
        width: 1120,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  branch.name,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                if (busy)
                  const LinearProgressIndicator()
                else if (error != null) ...[
                  Text(error!),
                  FilledButton(
                    onPressed: () => load(body: retry, again: retry != null),
                    child: Text(retry == null ? 'Refresh' : 'Retry'),
                  ),
                ] else ...[
                  if (plans.isEmpty) ...[
                    const Text(
                      'Set branch hours and create a shift plan before recording enquiries.',
                    ),
                    if (owner && branch.opens != null)
                      FilledButton(
                        onPressed: () async {
                          await showDialog<ShiftPlan>(
                            context: context,
                            builder: (_) => PlanDialog(branch),
                          );
                          if (mounted) {
                            await load();
                          }
                        },
                        child: const Text('Add plan'),
                      ),
                  ] else
                    FilledButton.icon(
                      onPressed: add,
                      icon: const Icon(Icons.add),
                      label: const Text('New enquiry'),
                    ),
                  ExpansionTile(
                    title: Text(
                      "${counts['admitted'] ?? 0} admitted from ${counts['all'] ?? 0} enquiries",
                    ),
                    children: [
                      for (final source
                          in (page?['sources'] as List? ?? []).cast<_Data>())
                        ListTile(
                          title: Text(source['source'] as String),
                          trailing: Text(
                            "${source['admitted']} of ${source['total']}",
                          ),
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final e in _labels.entries)
                        ChoiceChip(
                          label: Text("${e.value} · ${counts[e.key] ?? 0}"),
                          selected: view == e.key,
                          onSelected: (_) => load(filter: e.key),
                        ),
                    ],
                  ),
                  if (view == 'waiting') ...[
                    Text(
                      page?['rule']?['priority'] == 'soonest'
                          ? 'Earliest eligible start first, then queue order.'
                          : 'Oldest eligible request first.',
                    ),
                    const Text(
                      'Checks the budget, seat and every session. Offers hold seats for 10 minutes. No messages are sent.',
                    ),
                    if (owner)
                      TextButton.icon(
                        onPressed: policy,
                        icon: const Icon(Icons.tune),
                        label: const Text('Waitlist settings'),
                      ),
                    if (page?['rule']?['paused'] == true)
                      const Text('New offers are paused.')
                    else if (owner && items.isNotEmpty)
                      FilledButton.tonal(
                        onPressed: () => load(body: {'action': 'match'}),
                        child: const Text('Hold next available seat'),
                      ),
                  ],
                  if (items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('No enquiries in this view.'),
                    ),
                  ...items.map(card),
                  Wrap(
                    children: [
                      if (offset > 0)
                        TextButton(
                          onPressed: () => load(skip: offset - 25),
                          child: const Text('Previous'),
                        ),
                      if (page?['more'] == true)
                        TextButton(
                          onPressed: () => load(skip: offset + 25),
                          child: const Text('Next'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Intake extends StatefulWidget {
  const _Intake(this.plans);
  final List<ShiftPlan> plans;
  @override
  State<_Intake> createState() => _IntakeState();
}

class _IntakeState extends State<_Intake> {
  final form = GlobalKey<FormState>();
  late ShiftPlan plan = widget.plans.first;
  String name = '', phone = '', seat = '', budget = '', source = 'walk-in';
  bool consent = false;
  DateTime start = _today().add(const Duration(days: 1)), follow = _today();
  Future<void> pick(bool first) async {
    final today = _today();
    final last = first ? today.add(Duration(days: 366 - plan.days)) : start;
    final initial = first ? start : follow;
    final day = await showDatePicker(
      context: context,
      firstDate: first ? today.add(const Duration(days: 1)) : today,
      lastDate: last,
      initialDate: initial.isAfter(last) ? last : initial,
    );
    if (day != null && mounted) {
      setState(() {
        if (first) {
          start = day;
          if (follow.isAfter(day)) {
            follow = day;
          }
        } else {
          follow = day;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New enquiry'),
    content: SingleChildScrollView(
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              decoration: const InputDecoration(labelText: 'Name'),
              maxLength: 100,
              onChanged: (v) => name = v.trim(),
              validator: (_) => name.isEmpty ? 'Enter a name' : null,
            ),
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Phone (optional)',
                hintText: '+91',
              ),
              keyboardType: TextInputType.phone,
              onChanged: (v) => phone = v.trim(),
              validator: (_) =>
                  phone.isEmpty && !consent ||
                      RegExp(r'^\+91[6-9]\d{9}$').hasMatch(phone)
                  ? null
                  : 'Use +91 followed by ten digits',
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: consent,
              onChanged: (v) => setState(() => consent = v ?? false),
              title: const Text('Permission to contact confirmed'),
            ),
            DropdownButtonFormField<String>(
              initialValue: source,
              decoration: const InputDecoration(labelText: 'Source'),
              items: [
                for (final v in ['walk-in', 'phone', 'referral', 'online'])
                  DropdownMenuItem(value: v, child: Text(v)),
              ],
              onChanged: (v) => source = v!,
            ),
            DropdownButtonFormField<ShiftPlan>(
              initialValue: plan,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Shift plan'),
              items: [
                for (final p in widget.plans)
                  DropdownMenuItem(
                    value: p,
                    child: Text(p.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                plan = v!;
                start = _today().add(const Duration(days: 1));
                follow = _today();
              }),
            ),
            Text(
              '${plan.schedule} · ${plan.days} days · ${hallPrice(plan.pricePaise)}',
            ),
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Preferred seat (optional)',
              ),
              maxLength: 16,
              onChanged: (v) => seat = v.trim().toUpperCase(),
              validator: (_) =>
                  seat.isEmpty ||
                      RegExp(r'^[A-Z0-9][A-Z0-9-]{0,15}$').hasMatch(seat)
                  ? null
                  : 'Check the seat label',
            ),
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Total budget in ₹ (optional)',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (v) => budget = v.trim(),
              validator: (_) => budget.isEmpty || parseHallPrice(budget) != null
                  ? null
                  : 'Enter a valid amount',
            ),
            TextButton(
              onPressed: () => pick(true),
              child: Text('Start · ${dateLabel(start)}'),
            ),
            TextButton(
              onPressed: () => pick(false),
              child: Text('Follow-up · ${dateLabel(follow)}'),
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
            Navigator.pop(context, <String, Object?>{
              'action': 'create',
              'name': name,
              'phone': phone.isEmpty ? null : phone,
              'source': source,
              'consent': consent,
              'seat': seat.isEmpty ? null : seat,
              'budget': parseHallPrice(budget),
              'plan': plan.id,
              'start': dateLabel(start),
              'followUp': dateLabel(follow),
            });
          }
        },
        child: const Text('Save enquiry'),
      ),
    ],
  );
}
