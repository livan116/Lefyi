import 'package:flutter_test/flutter_test.dart';
import 'package:lefyi/features/workspace.dart';
import 'package:lefyi/features/lockers.dart';
import 'package:lefyi/features/student_import.dart';
import 'package:lefyi/features/student.dart';
import 'package:lefyi/features/seats.dart';
import 'package:uuid/uuid.dart';

void main() {
  test('roster maps reordered columns, escaped quotes and optional phones', () {
    final rows = parseRoster(
      '\uFEFFName,Code,Phone\r\n"Test, ""Demo""",s-1,\r\n',
    );
    expect(rows, [
      {'code': 'S-1', 'name': 'Test, "Demo"'},
    ]);
    for (final invalid in [
      'code,name\nS1',
      'code,code\nA,B',
      'code,name\nA,"broken',
      'code,name,extra\nA,B,C',
    ]) {
      expect(() => parseRoster(invalid), throwsFormatException);
    }
  });
  test('roster validation detects already imported codes', () async {
    final api = WorkspaceApi(endpoint);
    addTearDown(api.dispose);
    await api.login('owner');
    final branch = (await api.load(null)).branches
        .firstWhere((b) => b.name == 'Central')
        .id;
    const key = '48364736-7314-4487-8df6-88af3e05c345';
    final rows = parseRoster('code,name\nIMPORT-DEMO,Example Import');
    final result = await api.importStudents(branch, key, rows, commit: true);
    expect(result['created'], 1);
    final preview = await api.importStudents(
      branch,
      const Uuid().v4(),
      rows,
      commit: false,
    );
    expect(preview['errors'], [
      {'row': 2, 'message': 'Code already registered'},
    ]);
  });
  test('locker amounts preserve paise without rounding', () {
    expect(lockerPaise('100.09'), 10009);
    expect(lockerPaise('0.1'), 10);
    expect(lockerPaise('-1'), isNull);
    expect(lockerPaise('10.001'), isNull);
  });
  test('locker request and deposit reconciliation across sessions', () async {
    final api = WorkspaceApi(endpoint);
    addTearDown(api.dispose);
    await api.login('owner');
    final branch = (await api.load(null)).branches
        .firstWhere((b) => b.name == 'Central')
        .id;
    final id = await api.changeLocker(
      branch,
      '64af1a63-ccfc-43b2-8d10-d1123a0423ab',
      {'action': 'add', 'label': 'DEMO-LOCKER', 'rent': 2500, 'deposit': 10009},
    );
    await api.logout();
    await api.login('student');
    String day(int i) => DateTime.now()
        .toUtc()
        .add(Duration(days: i))
        .toIso8601String()
        .substring(0, 10);
    final start = day(2), finish = day(5);
    final booking = await api.changeLocker(branch, const Uuid().v4(), {
      'action': 'request',
      'id': id,
      'start': start,
      'finish': finish,
    });
    await api.logout();
    await api.login('owner');
    for (final action in ['approve', 'collect', 'release', 'refund']) {
      await api.changeLocker(branch, const Uuid().v4(), {
        'action': action,
        'id': booking,
      });
    }
    await api.logout();
    await api.login('student');
    final result = await api.lockers(
      branch,
      start: start,
      finish: finish,
      requests: true,
    );
    final item = (result['items'] as List).firstWhere(
      (r) => r['id'] == booking,
    );
    expect(item['status'], 'released');
    expect(item['refunded'], true);
    expect(item['deposit'], 10009);
  });
  test(
    'student and staff complete a persistent service ticket across sessions',
    () async {
      final api = WorkspaceApi(endpoint);
      addTearDown(api.dispose);
      await api.login('student');
      final branch = (await api.load(null)).branches
          .firstWhere((b) => b.name == 'Central')
          .id;
      final id = await api.updateTicket(
        branch,
        '4079b3b3-7e64-4a2c-84e4-c671fe8f93e5',
        {'category': 'charging', 'detail': 'Demo charging point A1'},
      );
      await api.logout();
      await api.login('staff');
      await api.updateTicket(branch, '5bc07cb6-3c5e-4b42-9052-d64a5403eb7d', {
        'action': 'claim',
        'version': 1,
      }, ticket: id);
      await api.updateTicket(branch, '22a59d0b-d8ab-4087-a511-a4296931534a', {
        'action': 'resolve',
        'version': 2,
        'resolution': 'Demo socket repaired',
      }, ticket: id);
      await api.logout();
      await api.login('student');
      await api.updateTicket(branch, '496ec204-c641-4210-86f0-b6639ee07e3b', {
        'action': 'confirm',
        'version': 3,
      }, ticket: id);
      String? cursor;
      do {
        final page = await api.tickets(branch, status: 'closed', after: cursor);
        final ticket = page.items.where((t) => t.id == id).firstOrNull;
        if (ticket != null) {
          expect(ticket.status, 'closed');
          expect(ticket.resolution, 'Demo socket repaired');
          await api.logout();
          return;
        }
        cursor = page.next;
      } while (cursor != null);
      fail('Closed ticket missing');
    },
    skip: endpoint.isEmpty ? 'Requires the local demo API' : false,
  );
  test('owner creates an overnight branch and reopens its inventory', () async {
    final api = WorkspaceApi(endpoint);
    addTearDown(api.dispose);
    await api.login('owner');
    final directory = await api.load(null);
    final org = directory.branches
        .firstWhere((b) => b.name == 'Central')
        .organizationId;
    const body = {
      'name': 'Test Annex',
      'opens': '18:00',
      'closes': '05:00',
      'seats': 4,
    };
    const key = 'a6471803-ef2f-4733-8d2a-e8935f822ecb';
    final id = await api.createBranch(org, body, key);
    expect(await api.createBranch(org, body, key), id);
    await api.logout();
    await api.login('owner');
    final branch = (await api.load(null)).branches
        .singleWhere((b) => b.id == id);
    expect(branch.schedule, '18:00 – 05:00 next day');
    final holiday = dateLabel(
      DateTime.now().toUtc().add(const Duration(days: 305)),
    );
    final original = await api.closures(id);
    if (!original.any((c) => c.day == holiday)) {
      final created = await api.closures(id, close: holiday);
      final closure = created.singleWhere((c) => c.day == holiday);
      expect((await api.closures(id)).contains(closure), isTrue);
      expect(
        (await api.closures(id, remove: closure.id)).contains(closure),
        isFalse,
      );
    }
    const planKey = 'b0a333e6-9b36-4e56-b39b-57255b75950d';
    final plan = await api.createPlan(branch, {
      'name': 'Annex evenings',
      'opens': '19:30',
      'closes': '00:30',
      'days': 3,
    }, planKey);
    expect((await api.plans(id)).singleWhere((p) => p.id == plan.id).days, 3);
    final today = DateTime.now().toUtc().add(const Duration(minutes: 330));
    final enquiry = await api.saveEnquiry(id, const Uuid().v4(), {
      'action': 'create',
      'plan': plan.id,
      'start': dateLabel(today.add(const Duration(days: 100))),
      'followUp': dateLabel(today),
      'name': 'Demo visitor',
      'source': 'walk-in',
      'seat': null,
      'budget': null,
      'phone': null,
      'consent': false,
    });
    final visit = await api.saveEnquiry(id, const Uuid().v4(), {
      'action': 'visit',
      'id': enquiry['id'],
      'version': enquiry['version'],
      'reason': null,
      'followUp': dateLabel(today),
    });
    expect(visit['stage'], 'visit');
    final due = await api.enquiries(id, 'due', 0);
    expect((due['counts'] as Map)['due'], greaterThan(0));
    final lost = await api.saveEnquiry(id, const Uuid().v4(), {
      'action': 'lost',
      'id': enquiry['id'],
      'version': visit['version'],
      'reason': 'Demo visit ended',
      'followUp': null,
    });
    expect(lost['stage'], 'lost');
    final renewalStudent =
        (await api.students(
          id,
          query: 'TEST-RENEW',
          archived: false,
        )).items.where((s) => s.code == 'TEST-RENEW').firstOrNull ??
        await api.createStudent(
          id,
          'TEST-RENEW',
          'Test Renewal',
          null,
          const Uuid().v4(),
        );
    final terms = await api.memberships(id, renewalStudent.id);
    final initial =
        terms.where((m) => m.renews == null).firstOrNull ??
        await api.admit(
          branch,
          renewalStudent.id,
          null,
          dateLabel(DateTime.now().toUtc().add(const Duration(days: 78))),
          const Uuid().v4(),
          planId: plan.id,
        );
    const renewKey = 'b33b7cf7-5855-41c5-851b-dbf2bad8d0f3';
    final next = await api.renew(branch, renewalStudent.id, initial, renewKey);
    expect(next.renews, initial.id);
    expect(next.start, initial.endExclusive);
    expect(next.floating, isTrue);
    expect(next.days, initial.days);
    final upcoming = await api.expiring(id, 180);
    final requests = await api.expiring(id, 180, pending: true);
    expect(
      requests.items.every((row) => row.membership.renewalRequest == 'pending'),
      isTrue,
    );
    expect(upcoming.items.any((r) => r.membership.id == initial.id), isFalse);
    if (DateTime.parse('${next.endExclusive}T00:00Z')
        .isAfter(DateTime.now().toUtc().add(const Duration(days: 1)))) {
      expect(
        upcoming.items
            .singleWhere((r) => r.student.id == renewalStudent.id)
            .membership
            .id,
        next.id,
      );
    }
    expect(
      (await api.renew(branch, renewalStudent.id, initial, renewKey)).id,
      next.id,
    );
    final day = DateTime.now()
        .toUtc()
        .add(const Duration(days: 22))
        .toIso8601String()
        .substring(0, 10);
    expect((await api.weeklySeats(id, day, planId: plan.id)).items, isNotEmpty);
    final window = serviceWindow(
      DateTime.now().toUtc().add(const Duration(days: 4)),
      '22:00',
      '01:00',
    );
    final labels = (await api.seats(id, window)).map((s) => s.label);
    expect(labels, containsAll(['A-001', 'A-002', 'A-003', 'A-004']));
    final changeProfile =
        (await api.students(
          id,
          query: 'TEST-CHANGE',
          archived: false,
        )).items.firstOrNull ??
        await api.createStudent(
          id,
          'TEST-CHANGE',
          'Demo changes',
          null,
          const Uuid().v4(),
        );
    final changeDay = dateLabel(today.add(const Duration(days: 207)));
    final term =
        (await api.memberships(id, changeProfile.id)).firstOrNull ??
        await api.admit(
          branch,
          changeProfile.id,
          (await api.weeklySeats(
            id,
            changeDay,
            planId: plan.id,
          )).items.firstWhere((s) => s.label == 'A-001').id,
          changeDay,
          const Uuid().v4(),
          planId: plan.id,
        );
    Future<Map<String, dynamic>> change([Map<String, Object>? body]) =>
        api.membershipChanges(
          id,
          changeProfile.id,
          term.id,
          key: const Uuid().v4(),
          body: body,
        );
    for (final action in ['freeze', 'transfer']) {
      final current = await change();
      if ((current['items'] as List).any(
        (r) => r['kind'] == action && r['state'] == 'approved',
      )) {
        continue;
      }
      final pending = await change({
        'action': action,
        'version': current['policy']['version'] as int,
        'seat': current['seat'] as String,
        'endExclusive': current['endExclusive'] as String,
        'reason': 'Demo change',
        if (action == 'freeze') ...{
          'start': term.start,
          'finish': term.start,
        } else
          'target': 'A-002',
      });
      expect((await api.pendingChanges(id))['items'], isNotEmpty);
      await change({'action': 'approve', 'id': pending['id'] as String});
    }
    final moved = (await api.memberships(id, changeProfile.id)).first;
    expect(moved.seat, 'A-002');
    expect(moved.frozenFrom, term.start);
    expect(moved.days, 4);
    expect(moved.renewalDays, 3);
    final maintenance = serviceWindow(
      DateTime.now().toUtc().add(const Duration(days: 44)),
      '22:30',
      '01:00',
    );
    final seat = (await api.seats(
      id,
      maintenance,
    )).firstWhere((s) => s.label == 'A-004');
    if (seat.layout == null) {
      final key = const Uuid().v4();
      final layout = <String, Object>{
        'floor': 'Test',
        'room': 'Demo 004',
        'version': 0,
        'row': 1,
        'column': 1,
        'attributes': ['Socket'],
      };
      await api.placeSeat(id, seat.id, key, layout);
      await api.placeSeat(id, seat.id, key, layout);
      final saved = (await api.seats(
        id,
        maintenance,
      )).firstWhere((s) => s.id == seat.id);
      expect(saved.layout, {...layout, 'version': 1});
    }
    final blockKey = const Uuid().v4();
    await api.blockSeat(id, seat.id, maintenance, 'repair', blockKey);
    await api.blockSeat(id, seat.id, maintenance, 'repair', blockKey);
    final blocked = (await api.seats(
      id,
      maintenance,
    )).firstWhere((s) => s.id == seat.id);
    expect(blocked.state, 'blocked');
    expect(blocked.available, isFalse);
    await api.releaseSeat(id, seat.id, blocked.releaseId!);
    expect(
      (await api.seats(
        id,
        maintenance,
      )).firstWhere((s) => s.id == seat.id).available,
      isTrue,
    );
    final matches = await api.students(
      id,
      query: 'TEST-FLOAT',
      archived: false,
    );
    final profile =
        matches.items.firstOrNull ??
        await api.createStudent(
          id,
          'TEST-FLOAT',
          'Test Floating',
          null,
          const Uuid().v4(),
        );
    final prior = await api.memberships(id, profile.id);
    final membership =
        prior
            .where(
              (m) =>
                  m.floating &&
                  m.start.compareTo(day) <= 0 &&
                  m.endExclusive.compareTo(day) > 0,
            )
            .firstOrNull ??
        await api.admit(
          branch,
          profile.id,
          null,
          day,
          const Uuid().v4(),
          planId: plan.id,
        );
    expect(membership.floating, isTrue);
    final session = await api.sessionSeats(id, membership.id, day);
    final booked =
        session.booked ??
        (await api.sessionSeats(
          id,
          membership.id,
          day,
          seat: session.items.first.id,
          key: const Uuid().v4(),
        )).booked;
    expect(booked, isNotNull);
    expect((await api.sessionSeats(id, membership.id, day)).booked, booked);
    final priced = await api.createPlan(branch, {
      'name': 'Annex invoice test',
      'opens': '19:30',
      'closes': '00:30',
      'days': 1,
      'pricePaise': 49905,
    }, '2f7cd94a-25a3-408f-b1b4-ef9860f75f02');
    expect(priced.pricePaise, 49905);
    final billingProfile =
        (await api.students(
          id,
          query: 'TEST-INVOICE',
          archived: false,
        )).items.firstOrNull ??
        await api.createStudent(
          id,
          'TEST-INVOICE',
          'Test Billing',
          null,
          const Uuid().v4(),
        );
    final issued =
        (await api.memberships(
          id,
          billingProfile.id,
        )).where((m) => m.start == day).firstOrNull ??
        await api.admit(
          branch,
          billingProfile.id,
          null,
          day,
          const Uuid().v4(),
          planId: priced.id,
        );
    expect(issued.invoiceNumber, 'H-${issued.id}');
    final snapshot = (await api.memberships(
      id,
      billingProfile.id,
    )).firstWhere((m) => m.id == issued.id);
    expect(snapshot.invoiceNumber, issued.invoiceNumber);
    expect(snapshot.pricePaise, 49905);
    final before = await api.invoice(id, billingProfile.id, issued.id);
    if (before.due == 49905) {
      final entry = (amount: 9905, expected: 49905, key: const Uuid().v4());
      final first = await api.invoice(
        id,
        billingProfile.id,
        issued.id,
        cash: entry,
      );
      final replay = await api.invoice(
        id,
        billingProfile.id,
        issued.id,
        cash: entry,
      );
      expect(first.receipts.single.id, replay.receipts.single.id);
    }
    final after = await api.invoice(id, billingProfile.id, issued.id);
    expect(after.due, after.refunds.isEmpty ? 40000 : 41000);
    expect(after.receipts.single.amount, 9905);
    final bytes = await api.receipt(
      id,
      billingProfile.id,
      issued.id,
      after.receipts.single.id,
    );
    expect(String.fromCharCodes(bytes), contains('Cash received INR 99.05'));
    final source = after.receipts.single.id;
    final pdf = await api.receipt(
      id,
      billingProfile.id,
      issued.id,
      source,
      pdf: true,
    );
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    final refund = (
      key: source,
      receipt: source,
      amount: 1000,
      expected: 9905,
      reason: 'wrong_amount',
      method: 'cash',
      reference: null,
    );
    final corrected = await api.refund(
      id,
      billingProfile.id,
      issued.id,
      refund,
    );
    final replay = await api.refund(id, billingProfile.id, issued.id, refund);
    expect(replay.refunds.single.id, corrected.refunds.single.id);
    expect(replay.due, 41000);
    expect(replay.available(replay.receipts.single), 8905);
    expect(await api.receipt(id, billingProfile.id, issued.id, source), bytes);
    expect(
      await api.receipt(id, billingProfile.id, issued.id, source, pdf: true),
      pdf,
    );
    final metrics = await api.dashboard(id);
    final comparison = await api.compareBranches(id);
    expect(
      comparison.map((row) => row.name),
      containsAll(['Central', 'Test Annex']),
    );
    expect(
      comparison.singleWhere((row) => row.id == id).summary.outstanding,
      metrics.outstanding,
    );
    expect(metrics.outstanding, greaterThanOrEqualTo(40000));
    final dues = await api.dues(id);
    expect(dues.total, metrics.outstanding);
    final outstanding = dues.items.firstWhere(
      (item) => item.membership.id == issued.id,
    );
    expect(outstanding.due, 41000);
    expect(outstanding.student.id, billingProfile.id);
    expect(outstanding.student.phone, isNull);
    expect(metrics.cashToday, isNotNull);
    expect(metrics.returnedToday, greaterThanOrEqualTo(0));
    expect(metrics.manualToday, greaterThanOrEqualTo(0));
    expect(metrics.simulatedToday, greaterThanOrEqualTo(0));
    final dayOfReport = metrics.updated.substring(0, 10);
    final report = await api.collections(id, dayOfReport, dayOfReport);
    expect(report.total.cash - report.total.returned, metrics.cashToday);
    expect(report.total.manual, metrics.manualToday);
    expect(report.total.simulated, metrics.simulatedToday);
    await api.logout();
    await api.login('staff');
    expect((await api.load(null)).branches.any((b) => b.id == id), isFalse);
    await api.logout();
  }, skip: endpoint.isEmpty ? 'Requires the local demo API' : false);
  test('owner admits a linked student and the student reads the same seven-day allocation', () async {
    final api = WorkspaceApi(endpoint);
    addTearDown(api.dispose);
    await api.login('owner');
    var central = (await api.load(null)).branches
        .firstWhere((b) => b.name == 'Central');
    if (central.opens == null) {
      await api.saveHours(central, '08:00', '18:00');
      central = (await api.load(null)).branches
          .firstWhere((b) => b.id == central.id);
    }
    final branch = central.id;
    final summary = await api.dashboard(branch);
    expect(summary.reserved, lessThanOrEqualTo(summary.seats));
    final student = (await api.students(
      branch,
      query: 'DEMO-001',
      archived: false,
    )).items.firstWhere((s) => s.code == 'DEMO-001');
    final history = await api.memberships(branch, student.id);
    String membership;
    if (history.isEmpty) {
      final start = DateTime.now()
          .toUtc()
          .add(const Duration(days: 8))
          .toIso8601String()
          .substring(0, 10);
      var options = await api.weeklySeats(branch, start);
      if (!options.items.any((seat) => seat.label == 'PILOT-01')) {
        await api.addSeat(branch, 'PILOT-01');
        options = await api.weeklySeats(branch, start);
      }
      final seat = options.items.firstWhere((s) => s.label == 'PILOT-01');
      final key = const Uuid().v4();
      final saved = await api.admit(central, student.id, seat.id, start, key);
      expect(saved.pricePaise, 0);
      expect(
        DateTime.parse(saved.endExclusive)
            .difference(DateTime.parse(saved.start))
            .inDays,
        7,
      );
      expect(
        (await api.admit(central, student.id, seat.id, start, key)).id,
        saved.id,
      );
      membership = saved.id;
    } else {
      membership = history.first.id;
    }
    await api.logout();
    await api.login('student');
    final own = (await api.myProfile(branch))!;
    final focus = await api.focus(branch);
    expect(focus['state'], isIn(['running', 'paused', 'idle']));
    expect(focus['days'], isA<List>());
    final inbox = await api.reminders(branch);
    expect(
      (await api.reminders(branch, enabled: inbox.enabled)).enabled,
      inbox.enabled,
    );
    final mine = (await api.memberships(branch, own.id)).first;
    expect(mine.id, membership);
    final releases = await api.dayPasses(branch, term: mine.id);
    final today = dateLabel(
      DateTime.now().toUtc().add(const Duration(minutes: 330)),
    );
    if (history.isEmpty &&
        (releases['items'] as List).isEmpty &&
        mine.start.compareTo(today) > 0) {
      final listing = await api.dayPassAction(branch, const Uuid().v4(), {
        'action': 'list',
        'term': mine.id,
        'day': mine.start,
        'seat': mine.seat,
        'opens': mine.opens,
        'closes': mine.closes,
        'replacement': mine.endExclusive,
        'consent': true,
      });
      final withdrawn = await api.dayPassAction(branch, const Uuid().v4(), {
        'action': 'withdraw',
        'id': listing['id'] as String,
      });
      expect(withdrawn['state'], 'withdrawn');
      expect(
        ((await api.dayPasses(branch, term: mine.id))['items'] as List)
            .first['state'],
        'withdrawn',
      );
    }
    expect((await api.attendance(branch, own.id)).eligibleSeat, isNull);
    await api.logout();
  }, skip: endpoint.isEmpty ? 'Requires the local demo API' : false);
  test(
    'delayed checkout survives reload and repeated reconciliation',
    () async {
      final api = WorkspaceApi(endpoint);
      addTearDown(api.dispose);
      await api.login('owner');
      final branch = (await api.load(null)).branches
          .firstWhere((b) => b.name == 'Central');
      final id = branch.id;
      const code = 'TEST-ONLINE';
      final student =
          (await api.students(
            id,
            query: code,
            archived: false,
          )).items.where((s) => s.code == code).firstOrNull ??
          await api.createStudent(
            id,
            code,
            'Test Checkout',
            null,
            const Uuid().v4(),
          );
      final previous = await api.memberships(id, student.id);
      String bill;
      if (previous.isEmpty) {
        final plan = await api.createPlan(branch, {
          'name': 'Checkout test',
          'opens': branch.opens!,
          'closes': branch.closes!,
          'days': 1,
          'pricePaise': 25000,
        }, 'be3666ad-0534-4c4e-b08f-e91582d9fa37');
        final day = dateLabel(
          DateTime.now().toUtc().add(const Duration(days: 57)),
        );
        bill = (await api.admit(
          branch,
          student.id,
          null,
          day,
          const Uuid().v4(),
          planId: plan.id,
        )).id;
      } else {
        bill = previous.first.id;
      }
      Future<HallInvoice> send([String? order, String? action]) => api.checkout(
        id,
        student.id,
        bill,
        key: 'e8a26188-7783-4dc1-a302-1d800c2aa0ae',
        order: order,
        action: action,
      );
      final started = await send();
      final order = started.checkout!;
      expect(order.amount, 25000);
      if (order.state == 'pending') {
        final held = await send(order.id, 'delay');
        expect(held.due, 25000);
        expect(held.checkout!.canSimulate, isFalse);
      }
      await send(order.id, 'reconcile');
      final settled = await send(order.id, 'reconcile');
      expect(settled.checkout!.state, 'captured');
      expect(settled.due, settled.refunds.isEmpty ? 0 : 125);
      expect(settled.receipts.single.simulated, isTrue);
      final reversed = await api.refund(id, student.id, bill, (
        key: '08e9d5e8-5daa-481f-a728-9fe372b500ed',
        receipt: settled.receipts.single.id,
        method: 'sandbox',
        reference: null,
        amount: 125,
        expected: 25000,
        reason: 'wrong_amount',
      ));
      expect(reversed.available(reversed.receipts.single), 24875);
      expect(reversed.due, 125);
      expect(reversed.refunds.length, 1);
      await api.logout();
    },
    skip: endpoint.isEmpty ? 'Requires the local demo API' : false,
  );
  test(
    'staff report a manual transfer and the owner matches it once',
    () async {
      final api = WorkspaceApi(endpoint);
      addTearDown(api.dispose);
      await api.login('owner');
      final branch = (await api.load(null)).branches
          .firstWhere((b) => b.name == 'Central');
      final id = branch.id;
      const code = 'TEST-UPI';
      final student =
          (await api.students(
            id,
            query: code,
            archived: false,
          )).items.where((s) => s.code == code).firstOrNull ??
          await api.createStudent(
            id,
            code,
            'Test Transfer',
            null,
            const Uuid().v4(),
          );
      final previous = await api.memberships(id, student.id);
      String bill;
      if (previous.isEmpty) {
        final plan = await api.createPlan(branch, {
          'name': 'Transfer test',
          'opens': branch.opens!,
          'closes': branch.closes!,
          'days': 1,
          'pricePaise': 25000,
        }, 'be3666ac-0534-4c4e-b08f-e91582d9fa37');
        final day = dateLabel(
          DateTime.now().toUtc().add(const Duration(days: 45)),
        );
        bill = (await api.admit(
          branch,
          student.id,
          null,
          day,
          const Uuid().v4(),
          planId: plan.id,
        )).id;
      } else {
        bill = previous.first.id;
      }
      await api.logout();
      await api.login('staff');
      final report = await api.transfer(id, student.id, bill, (
        key: '52c19df0-9d51-4108-8e90-253604357160',
        body: <String, Object>{
          'amountPaise': 12500,
          'reference': '000000042001',
        },
      ));
      final item = report.transfers.single;
      expect(item.reference, '000000042001');
      if (item.status == 'pending') expect(report.due, 25000);
      await api.logout();
      await api.login('owner');
      final reviewed = await api.transfer(id, student.id, bill, (
        key: '972a1ac2-9715-4a4a-98ca-4627353a8431',
        body: <String, Object>{'transferId': item.id, 'decision': 'matched'},
      ));
      expect(reviewed.receipts.single.manualUpi, isTrue);
      expect(reviewed.due, reviewed.refunds.isEmpty ? 12500 : 12600);
      final reversed = await api.refund(id, student.id, bill, (
        key: '68e9d5e8-5daa-481f-a728-9fe372b500ed',
        receipt: reviewed.receipts.single.id,
        method: 'manual_upi',
        reference: '000000042002',
        amount: 100,
        expected: 12500,
        reason: 'duplicate',
      ));
      expect(reversed.available(reversed.receipts.single), 12400);
      expect(reversed.due, 12600);
      expect(reversed.refunds.length, 1);
      expect(reviewed.transfers.single.status, 'matched');
      await api.logout();
    },
    skip: endpoint.isEmpty ? 'Requires the local demo API' : false,
  );
  test('reception registers a sample student and the owner sees it after signing in', () async {
    final api = WorkspaceApi(endpoint);
    addTearDown(api.dispose);
    await api.login('staff');
    final branch = (await api.load(null)).branches.single.id;
    const code = 'TEST-RECEPTION';
    final page = await api.students(branch, query: code, archived: false);
    final profile = page.items.isEmpty
        ? await api.createStudent(
            branch,
            code,
            'Sample Learner',
            null,
            const Uuid().v4(),
          )
        : page.items.single;
    expect(profile.name, 'Sample Learner');
    await api.logout();
    await api.login('owner');
    final found = (await api.students(
      branch,
      query: code,
      archived: false,
    )).items.single;
    expect(found.id, profile.id);
    await api.logout();
    await api.login('student');
    expect((await api.myProfile(branch))!.code, 'DEMO-001');
    await api.logout();
  }, skip: endpoint.isEmpty ? 'Requires the local demo API' : false);
  test(
    'Dart client persists a real branch through a fresh session',
    () async {
      final api = WorkspaceApi(endpoint);
      addTearDown(api.dispose);
      await api.login('owner');
      final first = await api.load(null);
      final lake = first.branches.singleWhere((b) => b.name == 'Lakeside');
      final id = lake.id;
      expect((await api.load(id)).selected, id);
      if (lake.opens != '19:30' || lake.closes != '06:00') {
        await api.saveHours(lake, '19:30', '06:00');
      }
      await api.logout();
      await api.login('owner');
      final restored = await api.load(null);
      expect(restored.selected, id);
      expect(restored.current!.schedule, '19:30 – 06:00 next day');
      final day = DateTime.now().toUtc().add(const Duration(days: 3));
      var window = serviceWindow(day, '23:00', '01:00');
      Future<Seat?> demo() async => (await api.seats(
        id,
        window,
      )).where((s) => s.label == 'DEMO-01').firstOrNull;
      if (await demo() == null) await api.addSeat(id, 'DEMO-01');
      var seat = (await demo())!;
      for (var offset = 1; !seat.available && offset <= 10; offset++) {
        window = serviceWindow(
          day.add(Duration(days: offset)),
          '23:00',
          '01:00',
        );
        seat = (await demo())!;
      }
      expect(seat.available, isTrue);
      final key = const Uuid().v4();
      final expiry = await api.hold(id, seat.id, window, key);
      expect(expiry, isNotNull);
      expect(
        expiry!.difference(DateTime.now().toUtc()).inSeconds,
        inInclusiveRange(570, 601),
      );
      expect(await api.hold(id, seat.id, window, key), expiry);
      expect((await demo())!.available, isFalse);
      await api.logout();
      await api.login('staff');
      expect((await api.load(null)).branches.length, 1);
      await api.logout();
    },
    skip: endpoint.isEmpty
        ? 'Run with the local API and LEFYI_API defined'
        : false,
  );
}
