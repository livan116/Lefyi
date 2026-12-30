import '../app/design.dart' show PageBody, PersonHeader;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'seats.dart' show dateLabel;
import 'student.dart';
import 'workspace.dart';
import 'plan_dialog.dart';
import 'floating.dart';
import 'invoice.dart';
import 'membership_changes.dart';
import 'day_passes.dart';

class MembershipsPage extends ConsumerStatefulWidget {
  const MembershipsPage(this.branch, this.student, {super.key});
  final Branch branch;
  final Student student;
  @override
  ConsumerState<MembershipsPage> createState() => _MembershipsPageState();
}

class _MembershipsPageState extends ConsumerState<MembershipsPage> {
  Branch get branch => widget.branch;
  Student get student => widget.student;
  bool get owner => branch.role == 'owner' && !student.archived;
  final today = DateTime.now().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  final keys = <String, String>{};
  List<Membership> history = [];
  List<ShiftPlan> plans = [];
  ShiftPlan? plan;
  String get opens => plan?.opens ?? branch.opens!;
  String get closes => plan?.closes ?? branch.closes!;
  int get days => plan?.days ?? 7;
  String get fee => hallPrice(plan?.pricePaise ?? 0);
  String get name => plan?.name ?? 'Pilot week';
  String get schedule => plan?.schedule ?? branch.schedule;
  List<WeeklySeat>? seats;
  DateTime? day;
  String? notice, error;
  bool busy = true, stale = false;
  String get start => dateLabel(day!);
  @override
  void initState() {
    super.initState();
    Future.microtask(() => refresh());
  }

  String label(DateTime date) =>
      '${MaterialLocalizations.of(context).formatMediumDate(date)}, ${date.year}';
  String period(DateTime first, String opens, String closes, int count) {
    final date = DateTime.utc(first.year, first.month, first.day);
    final last = date.add(
      Duration(days: opens.compareTo(closes) > 0 ? count : count - 1),
    );
    return '${label(date)} at $opens to ${label(last)} at $closes IST';
  }

  bool available(Membership m) =>
      m.status != 'expired' &&
      m.endExclusive.compareTo(dateLabel(today)) > 0 &&
      !history.any(
        (next) =>
            next.renews == m.id || next.start.compareTo(m.endExclusive) >= 0,
      );

  Future<void> changeRequest(Membership m, String state) async {
    final label = switch (state) {
      'pending' => 'Send request',
      'withdrawn' => 'Withdraw request',
      _ => 'Decline request',
    };
    final dates = period(
      DateTime.parse(m.endExclusive),
      m.opens,
      m.closes,
      m.renewalDays,
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('$label?'),
        content: Text(
          '${student.name} · ${m.planName}\n$dates\n${m.floating ? "Floating access" : "Seat ${m.seat}"} · ${hallPrice(m.pricePaise)}\n\n${state == "pending" ? "The current term must be paid in full. The owner reviews your request. No payment or reservation is made now. If approved, any new fee will appear on your invoice." : "This closes the request for this term. It cannot be reopened. Existing access stays unchanged."}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      await refresh(request: (term: m.id, state: state));
    }
  }

  Future<void> renew(Membership m) async {
    final canOffer =
        m.renewalRequest == 'pending' &&
        m.pricePaise > 0 &&
        ref.read(apiProvider).sandboxEnabled;
    final first = DateTime.parse(m.endExclusive);
    final dates = period(first, m.opens, m.closes, m.renewalDays);
    final access = m.floating
        ? 'Floating access. Book each session separately.'
        : 'Seat ${m.seat} for every session.';
    final terms = m.pricePaise > 0
        ? 'The current term must be paid in full. Approving credit reserves access now and creates a new invoice for ${hallPrice(m.pricePaise)}. No payment is taken.'
        : 'This term is complimentary.';
    final ok = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(
          m.renewalRequest == 'pending'
              ? 'Review student request'
              : 'Review renewal',
        ),
        content: Text(
          '${student.name} · ${student.code}\n${m.planName} · ${m.renewalDays} sessions\n$dates\n$access\n\n$terms${canOffer ? "\n\nOffering test checkout lets the student pay first. No seat is held. The renewal requires verified payment and available sessions. No real money moves." : ""}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          if (canOffer)
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, 'offer'),
              child: const Text('Offer test checkout'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'renew'),
            child: Text(
              m.pricePaise > 0 ? 'Approve credit and renew' : 'Confirm renewal',
            ),
          ),
        ],
      ),
    );
    if (mounted && ok != null) await refresh(renewal: m, offer: ok == 'offer');
  }

  Future<void> refresh({
    WeeklySeat? choice,
    bool floating = false,
    Membership? renewal,
    bool offer = false,
    ({String term, String state})? request,
  }) async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    setState(() {
      busy = true;
      error = null;
      notice = null;
      seats = null;
    });
    try {
      if (request != null) {
        try {
          await api.requestRenewal(
            branch.id,
            student.id,
            request.term,
            request.state,
          );
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          error = 'Request unavailable. Check the current balance, dates and request status.';
        }
      } else if (offer && renewal != null) {
        final token = 'offer/${renewal.id}';
        final key = keys.putIfAbsent(token, () => const Uuid().v4());
        try {
          await api.offerRenewal(branch.id, student.id, renewal.id, key);
          keys.remove(token);
          notice = 'Checkout updated. Review the status in membership history.';
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          keys.remove(token);
          error = 'Checkout unavailable. Check the request, balance, dates and seat availability.';
        }
      } else if (renewal != null) {
        final key = keys.putIfAbsent(
          'renew/${renewal.id}',
          () => const Uuid().v4(),
        );
        try {
          final saved = await api.renew(branch, student.id, renewal, key);
          notice = 'Renewal confirmed from ${saved.start}.';
          day = null;
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          error = 'Renewal unavailable. Check the previous balance, current plan, seat availability and existing renewals.';
        }
      } else if (choice != null || floating) {
        final token = keys.putIfAbsent(
          '$start/${choice?.id}/${plan?.id}',
          () => const Uuid().v4(),
        );
        try {
          final saved = await api.admit(
            branch,
            student.id,
            choice?.id,
            start,
            token,
            planId: plan?.id,
          );
          notice = floating
              ? 'Floating access confirmed. Book each session separately.'
              : 'Membership confirmed for seat ${saved.seat}.';
          day = null;
        } on DioException catch (e) {
          if (e.response?.statusCode != 409) rethrow;
          error = 'This seat or student already has a reservation, or the schedule changed. Check the dates and available seats.';
        }
      }
      if (!mounted) return;
      history = await api.memberships(branch.id, student.id);
      if (owner && mounted) {
        plans = await api.plans(branch.id);
        if (plan != null && !plans.any((p) => p.id == plan!.id)) {
          stale = true;
          return;
        }
      }
      if (day != null && mounted) {
        final options = await api.weeklySeats(
          branch.id,
          start,
          planId: plan?.id,
        );
        stale = options.branchVersion != branch.version;
        if (!stale) seats = options.items;
      }
    } on DioException catch (e) {
      if (!mounted) return;
      final status = e.response?.statusCode;
      if ([401, 403, 404].contains(status)) {
        Navigator.pop(context, true);
        return;
      }
      error = switch (status) {
        422 => 'Choose dates within the next year that avoid branch holidays.',
        409 => 'Refresh the branch to check the current plan and hours.',
        429 => 'Try again in a minute.',
        _ =>
          renewal != null && notice == null
              ? 'Renewal unconfirmed. Refresh history before retrying.'
              : (choice != null || floating) && notice == null
              ? 'Admission unconfirmed. Refresh the history before retrying.'
              : 'Cannot refresh memberships. Check your connection.',
      };
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> choosePlan() async {
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Choose plan'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: Text('Pilot week · ${branch.schedule}'),
          ),
          for (final p in plans)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p.id),
              child: Text('${p.name} · ${p.days} days\n${p.schedule}'),
            ),
        ],
      ),
    );
    if (mounted && id != null) {
      setState(() {
        plan = plans.where((p) => p.id == id).firstOrNull;
        day = null;
        seats = null;
        error = null;
        notice = null;
      });
    }
  }

  Future<void> createPlan() async {
    final result = await showDialog<ShiftPlan>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PlanDialog(branch),
    );
    if (!mounted || result == null) return;
    plan = result;
    day = null;
    await refresh();
  }

  Future<void> chooseDate() async {
    final result = await showDatePicker(
      context: context,
      initialDate: day ?? today.add(const Duration(days: 1)),
      firstDate: today.add(const Duration(days: 1)),
      lastDate: today.add(Duration(days: 366 - days)),
    );
    if (result == null || !mounted) return;
    day = result;
    await refresh();
  }

  Future<void> confirm(WeeklySeat? seat) async {
    final allocation = seat == null
        ? 'Floating access. Each session requires a separate booking, subject to availability.'
        : 'Seat ${seat.label}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Confirm admission?'),
        content: Text(
          '${student.name} · ${student.code}\n${branch.name} · $allocation\n\n${period(day!, opens, closes, days)}\nDaily hours · $schedule\n\n$name · $days daily sessions · $fee. No payment will be collected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm admission'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await refresh(choice: seat, floating: seat == null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Memberships'),
          actions: [
            IconButton(
              onPressed: busy ? null : () => refresh(),
              tooltip: 'Refresh',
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
                  PersonHeader(
                    student.name,
                    '${branch.name} · ${student.code}',
                  ),
                  const SizedBox(height: 16),
                  if (busy)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Checking memberships',
                    ),
                  if (notice != null)
                    Semantics(liveRegion: true, child: Text(notice!)),
                  if (error != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                    TextButton(
                      onPressed: busy ? null : () => refresh(),
                      child: const Text('Retry'),
                    ),
                  ],
                  if (owner) ...[
                    if (stale)
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Hours changed. Refresh branch'),
                      )
                    else if (branch.opens == null)
                      const Text(
                        'Set daily hours on the branch before admitting a student.',
                      )
                    else ...[
                      const SizedBox(height: 12),
                      Text(
                        '$days daily sessions · $fee',
                        style: theme.textTheme.titleMedium,
                      ),
                      Text('$name · $schedule IST'),
                      Wrap(
                        children: [
                          TextButton(
                            onPressed: busy ? null : choosePlan,
                            child: const Text('Choose plan'),
                          ),
                          TextButton(
                            onPressed: busy ? null : createPlan,
                            child: const Text('New shift plan'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: busy ? null : chooseDate,
                        icon: const Icon(Icons.calendar_today),
                        label: Text(
                          day == null ? 'Choose start date' : label(day!),
                        ),
                      ),
                      if (seats != null) ...[
                        const SizedBox(height: 12),
                        Text(period(day!, opens, closes, days)),
                        OutlinedButton(
                          onPressed: busy ? null : () => confirm(null),
                          child: const Text('Grant floating access'),
                        ),
                        const Text(
                          'Floating seats are subject to availability.',
                        ),
                        const SizedBox(height: 12),
                        if (seats!.isEmpty)
                          const Text(
                            'No seat is available for the entire plan. Try a different date or add seats.',
                          )
                        else ...[
                          const Text('Choose a seat to review admission'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final s in seats!)
                                OutlinedButton(
                                  onPressed: busy ? null : () => confirm(s),
                                  child: Text(s.label),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ],
                  const SizedBox(height: 24),
                  Text('Membership history', style: theme.textTheme.titleLarge),
                  if (!busy && history.isEmpty && error == null)
                    const Text('No memberships yet.'),
                  for (final m in history)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              m.floating
                                  ? 'Floating access · ${m.status}'
                                  : 'Seat ${m.seat} · ${m.status}',
                              style: theme.textTheme.titleLarge,
                            ),
                            Text(
                              period(
                                DateTime.parse(m.start),
                                m.opens,
                                m.closes,
                                m.days,
                              ),
                            ),
                            Text(
                              'Daily · ${m.opens} – ${m.closes} · ${m.zone}',
                            ),
                            Text('${m.planName} · ${hallPrice(m.pricePaise)}'),
                            if (m.renews != null) const Text('Renewed term'),
                            if (m.replacementDay != null)
                              Text('Replacement session · ${m.replacementDay}'),
                            if (branch.role == 'student' &&
                                !m.floating &&
                                !student.archived &&
                                m.renewalDays > 1)
                              TextButton.icon(
                                icon: const Icon(Icons.event_available),
                                label: const Text('Session releases'),
                                onPressed: busy || stale
                                    ? null
                                    : () async {
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                DayPassPage(branch, member: m),
                                          ),
                                        );
                                        if (mounted) {
                                          await refresh();
                                        }
                                      },
                              ),
                            if (m.frozenFrom != null)
                              Text(
                                'Freeze starts ${m.frozenFrom} · Resumes ${m.frozenUntil}\nSeat retained · ${m.renewalDays} paid or included sessions',
                              ),
                            if (!m.floating &&
                                !student.archived &&
                                (owner || branch.role == 'student'))
                              TextButton.icon(
                                icon: const Icon(Icons.swap_horiz),
                                label: const Text('Freeze or transfer'),
                                onPressed: busy || stale
                                    ? null
                                    : () async {
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                MembershipChangesPage(
                                                  branch,
                                                  student,
                                                  m,
                                                ),
                                          ),
                                        );
                                        if (mounted) {
                                          await refresh();
                                        }
                                      },
                              ),
                            if (m.renewalRequest != null)
                              Text(
                                'Renewal request · ${m.renewalRequest == "pending" && !available(m) ? "closed" : m.renewalRequest}',
                              ),
                            if (branch.role == 'student' &&
                                !student.archived &&
                                available(m) &&
                                m.renewalRequest == null &&
                                m.endExclusive.compareTo(
                                      dateLabel(
                                        today.add(const Duration(days: 180)),
                                      ),
                                    ) <=
                                    0)
                              OutlinedButton(
                                onPressed: busy
                                    ? null
                                    : () => changeRequest(m, 'pending'),
                                child: const Text('Request renewal'),
                              ),
                            if (m.renewalCheckout != null)
                              Text(
                                m.renewalCheckout == 'review'
                                    ? 'Renewal payment held for review. Do not pay again.'
                                    : 'Renewal checkout pending. Access has not been extended.',
                              ),
                            if (owner &&
                                !stale &&
                                available(m) &&
                                m.renewalCheckout == null)
                              OutlinedButton(
                                onPressed: busy ? null : () => renew(m),
                                child: Text(
                                  m.renewalRequest == 'pending'
                                      ? 'Review student request'
                                      : 'Renew same plan',
                                ),
                              ),
                            if (m.renewalRequest == 'pending' &&
                                available(m) &&
                                (owner || branch.role == 'student'))
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => changeRequest(
                                        m,
                                        owner ? 'declined' : 'withdrawn',
                                      ),
                                child: Text(
                                  owner
                                      ? 'Decline request'
                                      : 'Withdraw request',
                                ),
                              ),
                            if (m.invoiceNumber != null) ...[
                              SelectableText('Demo invoice ${m.invoiceNumber}'),
                              FilledButton.tonal(
                                onPressed: busy
                                    ? null
                                    : () async {
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                InvoicePage(branch, student, m),
                                          ),
                                        );
                                        await refresh();
                                      },
                                child: Text(
                                  m.renewalCheckout != null
                                      ? 'Open renewal payment'
                                      : 'Balance and receipts',
                                ),
                              ),
                            ],
                            if (m.floating)
                              FilledButton.tonal(
                                onPressed: busy
                                    ? null
                                    : () => Navigator.push(
                                        context,
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              FloatingPage(branch, m),
                                        ),
                                      ),
                                child: const Text('Session bookings'),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
