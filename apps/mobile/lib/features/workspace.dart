import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'student.dart';
import 'collection_report.dart';
import 'ticket_model.dart';

class Branch {
  Branch(Map<String, dynamic> data)
    : id = data['id'] as String,
      name = data['name'] as String,
      organization = data['organization'] as String,
      organizationId = data['organizationId'] as String,
      role = data['role'] as String,
      opens = data['opens'] as String?,
      closes = data['closes'] as String?,
      version = data['version'] as int,
      zone = data['zone'] as String;
  final int version;
  final String? opens, closes;
  String get schedule => opens == null || closes == null
      ? 'Hours not set'
      : '$opens – $closes${opens!.compareTo(closes!) > 0 ? " next day" : ""}';
  final String id, name, organization, organizationId, role, zone;
}

class Directory {
  Directory(Map<String, dynamic> data)
    : branches = (data['branches'] as List)
          .cast<Map<String, dynamic>>()
          .map(Branch.new)
          .toList(growable: false),
      selected = data['selected'] as String?;
  final List<Branch> branches;
  final String? selected;
  Branch? get current => branches.where((b) => b.id == selected).firstOrNull;
}

class Seat {
  Seat(Map<String, dynamic> data)
    : id = data['id'] as String,
      layout = data['layout'] as Map<String, dynamic>?,
      label = data['label'] as String,
      state = data['state'] as String?,
      reason = data['reason'] as String?,
      releaseId = data['releaseId'] as String?,
      busyFrom = data['busyFrom'] as String?,
      busyUntil = data['busyUntil'] as String?,
      available = data['available'] as bool;
  final String id, label;
  final String? state, reason, releaseId, busyFrom, busyUntil;
  final Map<String, dynamic>? layout;
  String get room =>
      layout == null ? 'Unplaced' : "${layout!['floor']} / ${layout!['room']}";
  String get details => layout == null
      ? 'Unplaced'
      : [
          room,
          "Row ${layout!['row']} · Column ${layout!['column']}",
          ...(layout!['attributes'] as List).cast<String>(),
        ].join(' · ');
  final bool available;
}

class DailyCash {
  DailyCash(Map<String, dynamic> data)
    : cash = data['cashPaise'] as int,
      refunded = data['refundedPaise'] as int? ?? 0,
      outgoing = (data['outgoing'] as List)
          .cast<Map<String, dynamic>>()
          .map(
            (e) => (
              category: e['category'] as String,
              amount: e['amountPaise'] as int,
            ),
          )
          .toList(),
      outgoingPaise = data['outgoingPaise'] as int,
      count = data['receiptCount'] as int,
      opening = data['close']?['openingPaise'] as int?,
      counted = data['close']?['countedPaise'] as int?,
      expected = data['close']?['expectedPaise'] as int?,
      variance = data['close']?['variancePaise'] as int?,
      decision = data['close']?['decision'] as String?;
  final int cash, count;
  final int refunded;
  final int outgoingPaise;
  final List<({String category, int amount})> outgoing;
  final int? opening, counted, expected, variance;
  final String? decision;
}

typedef BranchRow = ({
  String id,
  String name,
  String zone,
  BranchSummary summary,
});

class BranchSummary {
  BranchSummary(Map<String, dynamic> data)
    : updated = data['updated'] as String,
      seats = data['seats'] as int,
      reserved = data['reserved'] as int,
      present = data['present'] as int,
      active = data['active'] as int,
      enquiries = data['admissions']?['fresh'] as int? ?? 0,
      followUps = data['admissions']?['due'] as int? ?? 0,
      waiting = data['admissions']?['waiting'] as int? ?? 0,
      cashToday = data['finances']?['cashTodayPaise'] as int?,
      returnedToday = data['finances']?['returnedTodayPaise'] as int?,
      manualToday = data['finances']?['manualTodayPaise'] as int?,
      simulatedToday = data['finances']?['simulatedTodayPaise'] as int?,
      outstanding = data['finances']?['outstandingPaise'] as int?,
      entries = data['entries'] as int;
  final String updated;
  final int seats, reserved, present, entries, active;
  final int enquiries, followUps, waiting;
  final int? cashToday, outstanding;
  final int? returnedToday, manualToday, simulatedToday;
}

class StaffInvite {
  StaffInvite(Map<String, dynamic> data)
    : id = data['id'] as String,
      branchId = data['branchId'] as String,
      branch = data['branch'] as String,
      organization = data['organization'] as String,
      active = data['active'] as bool,
      expires = DateTime.parse(data['expires'] as String);
  final String id, branchId, branch, organization;
  final bool active;
  final DateTime expires;
}

typedef Closure = ({String id, String day});

class WorkspaceApi {
  WorkspaceApi(String base)
    : _dio = Dio(
        BaseOptions(
          baseUrl: base,
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 8),
          followRedirects: false,
        ),
      );
  final Dio _dio;
  CancelToken _cancel = CancelToken();
  String? _token;
  bool _recruit = false;
  bool get recruit => _recruit;
  bool _founder = false;
  bool get founder => _founder;
  Future<String> registerHall(
    String organization,
    String branch,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/organizations',
      options: options,
      cancelToken: _cancel,
      data: {'organization': organization, 'branch': branch},
    );
    return response.data!['id'] as String;
  }

  Future<List<Closure>> closures(
    String branch, {
    String? close,
    String? remove,
  }) async {
    final path = 'me/branches/$branch/closures';
    final options = _options;
    options.method = close != null
        ? 'PUT'
        : remove != null
        ? 'DELETE'
        : 'GET';
    final result = await _dio.request<List<dynamic>>(
      close != null
          ? '$path/$close'
          : remove != null
          ? '$path/$remove'
          : path,
      options: options,
      cancelToken: _cancel,
    );
    return result.data!
        .cast<Map<String, dynamic>>()
        .map((x) => (id: x['id'] as String, day: x['day'] as String))
        .toList();
  }

  bool get signedIn => _token != null;
  Options get _options => Options(headers: {'Authorization': 'Bearer $_token'});
  Future<void> login(String actor) async {
    final response = await _dio.post<Map<String, dynamic>>(
      'demo/$actor',
      cancelToken: _cancel,
    );
    _token = response.data!['token'] as String;
    _recruit = actor == 'recruit';
    _founder = actor == 'founder';
  }

  Future<List<StaffInvite>> invitations(String? branch) async {
    final response = await _dio.get<Map<String, dynamic>>(
      branch == null ? 'me/invitations' : 'me/branches/$branch/invitations',
      options: _options,
      cancelToken: _cancel,
    );
    return (response.data!['items'] as List)
        .cast<Map<String, dynamic>>()
        .map(StaffInvite.new)
        .toList();
  }

  Future<void> invite(String branch, String key) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    await _dio.post<void>(
      'me/branches/$branch/invitations',
      options: options,
      data: {'recipient': 'recruit'},
      cancelToken: _cancel,
    );
  }

  Future<void> respond(String id, String action) async {
    await _dio.post<void>(
      'me/invitations/$id/$action',
      options: _options,
      cancelToken: _cancel,
    );
  }

  Future<Directory> load(String? id) async {
    final response = id == null
        ? await _dio.get<Map<String, dynamic>>(
            'me/branches',
            options: _options,
            cancelToken: _cancel,
          )
        : await _dio.put<Map<String, dynamic>>(
            'me/branches/$id',
            options: _options,
            cancelToken: _cancel,
          );
    return Directory(response.data!);
  }

  Future<String> createBranch(
    String org,
    Map<String, Object> body,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/organizations/$org/branches',
      data: body,
      options: options,
      cancelToken: _cancel,
    );
    return response.data!['id'] as String;
  }

  Future<void> saveHours(Branch branch, String opens, String closes) async {
    await _dio.put<Map<String, dynamic>>(
      'me/branches/${branch.id}/hours',
      options: _options,
      cancelToken: _cancel,
      data: {'version': branch.version, 'opens': opens, 'closes': closes},
    );
  }

  Future<Map<String, dynamic>> focus(
    String branch, {
    String? key,
    Map<String, Object?>? body,
  }) async {
    final options = _options;
    if (key != null) {
      options.headers!['Idempotency-Key'] = key;
    }
    final path = 'me/branches/$branch/focus';
    final response = body == null
        ? await _dio.get<Map<String, dynamic>>(
            path,
            options: options,
            cancelToken: _cancel,
          )
        : await _dio.post<Map<String, dynamic>>(
            path,
            data: body,
            options: options,
            cancelToken: _cancel,
          );
    return response.data!;
  }

  Future<void> addSeat(String branch, String label) async {
    await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/seats',
      data: {'label': label},
      options: _options,
      cancelToken: _cancel,
    );
  }

  Future<List<Seat>> seats(String branch, Map<String, String> span) async {
    final response = await _dio.get<List<dynamic>>(
      'me/branches/$branch/seats',
      queryParameters: span,
      options: _options,
      cancelToken: _cancel,
    );
    return response.data!
        .cast<Map<String, dynamic>>()
        .map(Seat.new)
        .toList(growable: false);
  }

  Future<void> placeSeat(
    String branch,
    String seat,
    String key,
    Map<String, Object> layout,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/seats/$seat/layout',
      data: layout,
      options: options,
      cancelToken: _cancel,
    );
  }

  Future<void> blockSeat(
    String branch,
    String seat,
    Map<String, String> span,
    String reason,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/seats/$seat/maintenance',
      data: {...span, 'reason': reason},
      options: options,
      cancelToken: _cancel,
    );
  }

  Future<void> releaseSeat(String branch, String seat, String target) async {
    await _dio.delete<void>(
      'me/branches/$branch/seats/$seat/intervals/$target',
      options: _options,
      cancelToken: _cancel,
    );
  }

  Future<DateTime?> hold(
    String branch,
    String seat,
    Map<String, String> span,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/seats/$seat/holds',
      data: span,
      options: options,
      cancelToken: _cancel,
    );
    final result = response.data!;
    return result['status'] == 'hold'
        ? DateTime.parse(result['expiresAt'] as String)
        : null;
  }

  Future<StudentPage> students(
    String branch, {
    required String query,
    required bool archived,
    String? after,
  }) async {
    final r = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students/search',
      options: _options,
      cancelToken: _cancel,
      data: {'query': query, 'archived': archived, 'after': after},
    );
    final data = r.data!;
    return (
      items: (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(Student.new)
          .toList(growable: false),
      next: data['next'] as String?,
    );
  }

  Future<Student?> myProfile(String branch) async {
    final r = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/students/mine',
      options: _options,
      cancelToken: _cancel,
    );
    final profile = r.data!['profile'] as Map<String, dynamic>?;
    return profile == null ? null : Student(profile);
  }

  Future<Student> createStudent(
    String branch,
    String code,
    String name,
    String? phone,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final r = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students',
      options: options,
      cancelToken: _cancel,
      data: {'code': code, 'name': name, 'phone': phone},
    );
    return Student(r.data!);
  }

  Future<Student> updateStudent(
    String branch,
    Student current,
    String name,
    String? phone,
    bool archived,
  ) async {
    final r = await _dio.put<Map<String, dynamic>>(
      'me/branches/$branch/students/${current.id}',
      options: _options,
      cancelToken: _cancel,
      data: {
        'version': current.version,
        'name': name,
        'phone': phone,
        'archived': archived,
      },
    );
    return Student(r.data!);
  }

  Future<Uint8List> receipt(
    String branch,
    String student,
    String membership,
    String id, {
    bool pdf = false,
  }) async {
    final options = _options..responseType = ResponseType.bytes;
    final token = _cancel;
    for (var attempt = 0; attempt < 5; attempt++) {
      final response = await _dio.get<List<int>>(
        'me/branches/$branch/students/$student/memberships/$membership/invoice/receipts/$id',
        queryParameters: pdf ? {'format': 'pdf'} : null,
        options: options,
        cancelToken: token,
      );
      if (pdf && response.statusCode == 202) {
        if (attempt == 4) break;
        await Future<void>.delayed(const Duration(seconds: 1));
        continue;
      }
      final bytes = response.data!;
      if (pdf &&
          (response.headers.value('content-type')?.split(';').first !=
                  'application/pdf' ||
              String.fromCharCodes(bytes.take(5)) != '%PDF-')) {
        throw const FormatException('Invalid receipt');
      }
      return Uint8List.fromList(bytes);
    }
    throw const ReceiptPending();
  }

  Future<HallInvoice> refund(
    String branch,
    String student,
    String membership,
    RefundEntry entry,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = entry.key;
    final result = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students/$student/memberships/$membership/invoice/receipts/${entry.receipt}/refunds',
      options: options,
      cancelToken: _cancel,
      data: {
        'amountPaise': entry.amount,
        'expectedPaise': entry.expected,
        'reason': entry.reason,
        if (entry.method != 'cash') 'method': entry.method,
        if (entry.reference != null) 'reference': entry.reference,
      },
    );
    return HallInvoice(result.data!);
  }

  Future<HallInvoice> transfer(
    String branch,
    String student,
    String membership,
    TransferAction action,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = action.key;
    final result = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students/$student/memberships/$membership/invoice/transfers',
      options: options,
      cancelToken: _cancel,
      data: action.body,
    );
    return HallInvoice(result.data!);
  }

  bool get sandboxEnabled => demoEnabled;

  Future<void> offerRenewal(
    String branch,
    String student,
    String membership,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    await _dio.post<Map<String, dynamic>>(
      'sandbox/branches/$branch/students/$student/memberships/$membership/checkout',
      data: {'action': 'offerRenewal'},
      options: options,
      cancelToken: _cancel,
    );
  }

  Future<HallInvoice> checkout(
    String branch,
    String student,
    String membership, {
    required String key,
    String? order,
    String? action,
  }) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    await _dio.post<Map<String, dynamic>>(
      'sandbox/branches/$branch/students/$student/memberships/$membership/checkout',
      data: order == null
          ? <String, Object>{}
          : {'order': order, 'action': action},
      options: options,
      cancelToken: _cancel,
    );
    return invoice(branch, student, membership);
  }

  Future<HallInvoice> invoice(
    String branch,
    String student,
    String membership, {
    CashEntry? cash,
  }) async {
    final url =
        'me/branches/$branch/students/$student/memberships/$membership/invoice';
    final options = _options;
    if (cash != null) options.headers!['Idempotency-Key'] = cash.key;
    final result = cash == null
        ? await _dio.get<Map<String, dynamic>>(
            url,
            options: options,
            cancelToken: _cancel,
          )
        : await _dio.post<Map<String, dynamic>>(
            '$url/cash',
            options: options,
            cancelToken: _cancel,
            data: {'amountPaise': cash.amount, 'expectedPaise': cash.expected},
          );
    return HallInvoice(result.data!);
  }

  Future<List<Membership>> memberships(String branch, String student) async {
    final response = await _dio.get<List<dynamic>>(
      'me/branches/$branch/students/$student/memberships',
      options: _options,
      cancelToken: _cancel,
    );
    return response.data!
        .cast<Map<String, dynamic>>()
        .map(Membership.new)
        .toList(growable: false);
  }

  Future<List<ShiftPlan>> plans(String branch) async {
    final response = await _dio.get<List<dynamic>>(
      'me/branches/$branch/students/plans',
      options: _options,
      cancelToken: _cancel,
    );
    return response.data!
        .cast<Map<String, dynamic>>()
        .map(ShiftPlan.new)
        .toList();
  }

  Future<ShiftPlan> createPlan(
    Branch branch,
    Map<String, Object> body,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/${branch.id}/students/plans',
      options: options,
      data: {...body, 'version': branch.version},
      cancelToken: _cancel,
    );
    return ShiftPlan(response.data!);
  }

  Future<WeeklySeats> weeklySeats(
    String branch,
    String start, {
    String? planId,
  }) async {
    final r = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/students/weekly-seats',
      queryParameters: {'start': start, 'planId': ?planId},
      options: _options,
      cancelToken: _cancel,
    );
    final data = r.data!;
    return (
      branchVersion: data['branchVersion'] as int,
      items: (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(WeeklySeat.new)
          .toList(growable: false),
    );
  }

  Future<SessionSeats> sessionSeats(
    String branch,
    String member,
    String day, {
    String? seat,
    String? key,
  }) async {
    final path = 'me/branches/$branch/students/floating/$member/$day';
    final options = _options;
    if (key != null) options.headers!['Idempotency-Key'] = key;
    final response = seat == null
        ? await _dio.get<Map<String, dynamic>>(
            path,
            options: options,
            cancelToken: _cancel,
          )
        : await _dio.post<Map<String, dynamic>>(
            '$path/$seat',
            options: options,
            cancelToken: _cancel,
          );
    final data = response.data!;
    return (
      booked: data['booked'] as String?,
      items: (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(WeeklySeat.new)
          .toList(),
    );
  }

  Future<Map<String, dynamic>> pendingChanges(
    String branch, {
    String? after,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/students/changes',
      queryParameters: {'after': ?after},
      options: _options,
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> dayPasses(
    String branch, {
    String? term,
    int offset = 0,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/students/day-passes',
      queryParameters: {'term': ?term, 'offset': offset},
      options: _options,
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> dayPassAction(
    String branch,
    String key,
    Map<String, Object> body,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students/day-passes',
      options: options,
      data: body,
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> membershipChanges(
    String branch,
    String student,
    String term, {
    String? key,
    Map<String, Object>? body,
  }) async {
    final url =
        'me/branches/$branch/students/$student/memberships/$term/changes';
    final options = _options;
    if (body != null) {
      options.method = 'POST';
      options.headers!['Idempotency-Key'] = key!;
    }
    final response = await _dio.request<Map<String, dynamic>>(
      url,
      data: body,
      options: options,
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<void> requestRenewal(
    String branch,
    String student,
    String term,
    String state,
  ) async {
    await _dio.put<Map<String, dynamic>>(
      'me/branches/$branch/students/$student/memberships/$term/renewal-request',
      data: {'state': state},
      options: _options,
      cancelToken: _cancel,
    );
  }

  Future<Membership> renew(
    Branch branch,
    String student,
    Membership previous,
    String key,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/${branch.id}/students/$student/memberships/${previous.id}/renewals',
      data: {
        'branchVersion': branch.version,
        'allowCredit': previous.pricePaise > 0,
        if (previous.renewalRequest == 'pending') 'approveRequest': true,
      },
      options: options,
      cancelToken: _cancel,
    );
    return Membership(response.data!);
  }

  Future<Membership> admit(
    Branch branch,
    String student,
    String? seat,
    String start,
    String key, {
    String? planId,
  }) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/${branch.id}/students/$student/memberships',
      options: options,
      cancelToken: _cancel,
      data: {
        'seatId': seat,
        'start': start,
        'branchVersion': branch.version,
        'planId': ?planId,
      },
    );
    return Membership(response.data!);
  }

  Future<void> correctDeparture(
    String branch,
    String student,
    String visit,
    Map<String, String> body,
  ) async {
    await _dio.post<void>(
      'me/branches/$branch/students/$student/attendance/$visit/correction',
      data: body,
      options: _options,
      cancelToken: _cancel,
    );
  }

  Future<String> checkinCode(String branch, String student) async {
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students/$student/attendance/proof',
      options: _options,
      cancelToken: _cancel,
    );
    return response.data!['code'] as String;
  }

  Future<AttendanceRecord> attendance(
    String branch,
    String student, {
    String? proof,
    String? key,
    String? visit,
  }) async {
    final url = 'me/branches/$branch/students/$student/attendance';
    final options = _options;
    if (key != null) {
      options.headers!['Idempotency-Key'] = key;
    }
    final response = key == null
        ? await _dio.get<Map<String, dynamic>>(
            url,
            options: options,
            cancelToken: _cancel,
          )
        : await _dio.post<Map<String, dynamic>>(
            proof != null
                ? '$url/scan'
                : visit == null
                ? '$url/check-in'
                : '$url/$visit/check-out',
            data: proof == null ? null : {'code': proof},
            options: options,
            cancelToken: _cancel,
          );
    final data = response.data!;
    return (
      visits: (data['visits'] as List)
          .cast<Map<String, dynamic>>()
          .map(Visit.new)
          .toList(growable: false),
      eligibleSeat: data['eligibleSeat'] as String?,
    );
  }

  Future<DailyCash> register(
    String branch,
    String day, {
    Map<String, Object>? change,
  }) async {
    final url = 'me/branches/$branch/register/$day';
    final response = change == null
        ? await _dio.get<Map<String, dynamic>>(
            url,
            options: _options,
            cancelToken: _cancel,
          )
        : await _dio.post<Map<String, dynamic>>(
            url,
            options: _options,
            cancelToken: _cancel,
            data: change,
          );
    return DailyCash(response.data!);
  }

  Future<CollectionReport> collections(
    String branch,
    String from,
    String to,
  ) async {
    final response = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/collections',
      queryParameters: {'from': from, 'to': to},
      options: _options,
      cancelToken: _cancel,
    );
    return CollectionReport(response.data!);
  }

  Future<Uint8List> ticketPhoto(String branch, String id) async {
    final result = await _dio.get<List<int>>(
      'me/branches/$branch/tickets/$id/photo',
      options: _options..responseType = ResponseType.bytes,
      cancelToken: _cancel,
    );
    return Uint8List.fromList(result.data!);
  }

  Future<void> attachPhoto(
    String branch,
    String id,
    Uint8List bytes,
    String mime,
  ) async {
    await _dio.put<void>(
      'me/branches/$branch/tickets/$id/photo',
      data: bytes,
      options: _options
        ..contentType = mime
        ..receiveTimeout = const Duration(seconds: 25),
      cancelToken: _cancel,
    );
  }

  Future<Map<String, dynamic>> enquiries(
    String branch,
    String view,
    int offset,
  ) async {
    final response = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/enquiries',
      options: _options,
      queryParameters: {'view': view, 'offset': offset},
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> saveEnquiry(
    String branch,
    String key,
    Map<String, Object?> body,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/enquiries',
      options: options,
      data: body,
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> importStudents(
    String branch,
    String key,
    List<Map<String, String>> rows, {
    required bool commit,
  }) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students/import',
      data: {'rows': rows, 'commit': commit},
      options: options,
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> lockers(
    String branch, {
    required String start,
    required String finish,
    required bool requests,
    int offset = 0,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/lockers',
      options: _options,
      queryParameters: {
        'start': start,
        'finish': finish,
        'view': requests ? 'requests' : 'inventory',
        'offset': offset,
      },
      cancelToken: _cancel,
    );
    return response.data!;
  }

  Future<String> changeLocker(
    String branch,
    String key,
    Map<String, Object> body,
  ) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final response = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/lockers',
      data: body,
      options: options,
      cancelToken: _cancel,
    );
    return response.data!['id'] as String;
  }

  Future<TicketPage> tickets(
    String branch, {
    required String status,
    String? after,
  }) async {
    final result = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/tickets',
      options: _options,
      queryParameters: {'status': status, 'after': ?after},
      cancelToken: _cancel,
    );
    return TicketPage(result.data!);
  }

  Future<String> updateTicket(
    String branch,
    String key,
    Map<String, Object> body, {
    String? ticket,
  }) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final url = 'me/branches/$branch/tickets';
    final result = await _dio.post<Map<String, dynamic>>(
      ticket == null ? url : '$url/$ticket/actions',
      data: body,
      options: options,
      cancelToken: _cancel,
    );
    return result.data!['id'] as String;
  }

  Future<ReminderInbox> reminders(
    String branch, {
    bool? enabled,
    String? read,
  }) async {
    final url = 'me/branches/$branch/students/fee-reminders';
    final result = await _dio.request<Map<String, dynamic>>(
      enabled != null
          ? '$url/preferences'
          : read != null
          ? '$url/$read/read'
          : url,
      options: _options
        ..method = (enabled != null || read != null) ? 'PUT' : 'GET',
      data: enabled == null ? null : {'enabled': enabled},
      cancelToken: _cancel,
    );
    return ReminderInbox(result.data!);
  }

  Future<String> remind(String branch, DueItem item, String key) async {
    final options = _options;
    options.headers!['Idempotency-Key'] = key;
    final result = await _dio.post<Map<String, dynamic>>(
      'me/branches/$branch/students/fee-reminders/${item.membership.id}',
      options: options,
      cancelToken: _cancel,
      data: {'expectedPaise': item.due},
    );
    return result.data!['status'] as String;
  }

  Future<RenewalPage> expiring(
    String branch,
    int days, {
    String? after,
    bool pending = false,
  }) async {
    final r = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/students/expiring',
      options: _options,
      cancelToken: _cancel,
      queryParameters: {
        'days': days,
        'after': ?after,
        if (pending) 'pending': 'true',
      },
    );
    final data = r.data!;
    return (
      items: (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(
            (row) => (
              student: Student(row['student'] as Map<String, dynamic>),
              membership: Membership(row['membership'] as Map<String, dynamic>),
            ),
          )
          .toList(),
      next: data['next'] as String?,
    );
  }

  Future<Dues> dues(String branch, {String? after}) async {
    final r = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/students/dues',
      options: _options,
      cancelToken: _cancel,
      queryParameters: {'after': ?after},
    );
    return Dues(r.data!);
  }

  Future<List<BranchRow>> compareBranches(String branch) async {
    final result = await _dio.get<List<dynamic>>(
      'me/branches/$branch/comparison',
      options: _options,
      cancelToken: _cancel,
    );
    return result.data!
        .cast<Map<String, dynamic>>()
        .map(
          (row) => (
            id: row['branchId'] as String,
            name: row['name'] as String,
            zone: row['zone'] as String,
            summary: BranchSummary(row),
          ),
        )
        .toList();
  }

  Future<BranchSummary> dashboard(String branch) async {
    final r = await _dio.get<Map<String, dynamic>>(
      'me/branches/$branch/dashboard',
      options: _options,
      cancelToken: _cancel,
    );
    return BranchSummary(r.data!);
  }

  void clear() {
    _cancel.cancel();
    _cancel = CancelToken();
    _token = null;
    _recruit = false;
    _founder = false;
  }

  Future<void> logout() async {
    final options = _options;
    clear();
    try {
      await _dio.delete<void>('demo', options: options);
    } on DioException {
      /* Local credentials are gone. Server sessions expire after 15 minutes. */
    }
  }

  void dispose() {
    clear();
    _dio.close(force: true);
  }
}

class ReceiptPending implements Exception {
  const ReceiptPending();
}

const endpoint = String.fromEnvironment('LEFYI_API');
bool get demoEnabled {
  final uri = Uri.tryParse(endpoint);
  return kDebugMode &&
      const bool.fromEnvironment('LEFYI_DEMO') &&
      uri != null &&
      ['127.0.0.1', 'localhost', '10.0.2.2'].contains(uri.host) &&
      ['http', 'https'].contains(uri.scheme) &&
      uri.path == '/api/v1/' &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment;
}

final apiProvider = Provider((ref) {
  final api = WorkspaceApi(endpoint);
  ref.onDispose(api.dispose);
  return api;
});

final sessionProvider = NotifierProvider<Session, AsyncValue<Directory?>>(
  Session.new,
);

class Session extends Notifier<AsyncValue<Directory?>> {
  @override
  AsyncValue<Directory?> build() => const AsyncData(null);

  Future<void> open({String? actor, String? branch}) async {
    if (state.isLoading) return;
    final api = ref.read(apiProvider);
    state = const AsyncLoading();
    try {
      if (actor != null) await api.login(actor);
      state = AsyncData(await api.load(branch));
    } on DioException catch (e, s) {
      final status = e.response?.statusCode;
      if (status == 401) api.clear();
      state = AsyncError(switch (status) {
        401 => 'Your session expired. Sign in again.',
        404 => 'This branch is no longer available. Refresh your access.',
        429 => 'Too many attempts. Try again in a minute.',
        null => 'Cannot reach Lefyi. Check your connection and try again.',
        _ => 'Could not load your branches. Please retry.',
      }, s);
    } catch (_, s) {
      state = AsyncError('Unexpected response. Please retry.', s);
    }
  }

  Future<void> logout() async {
    state = const AsyncLoading();
    await ref.read(apiProvider).logout();
    state = const AsyncData(null);
  }
}
