class Student {
  Student(Map<String, dynamic> data)
    : id = data['id'] as String,
      code = data['code'] as String,
      name = data['name'] as String,
      phone = data['phone'] as String?,
      version = data['version'] as int,
      archived = data['archived'] as bool;
  final String id, code, name;
  final String? phone;
  final int version;
  final bool archived;
}

typedef StudentPage = ({List<Student> items, String? next});

typedef RenewalPage = ({
  List<({Student student, Membership membership})> items,
  String? next,
});

class DueItem {
  DueItem(Map<String, dynamic> data)
    : student = Student(data['student'] as Map<String, dynamic>),
      membership = Membership(data['membership'] as Map<String, dynamic>),
      due = data['duePaise'] as int;
  final Student student;
  final Membership membership;
  final int due;
}

class FeeReminder extends DueItem {
  FeeReminder(super.data)
    : id = data['id'] as String,
      posted = DateTime.parse(data['postedAt'] as String),
      read = data['read'] as bool;
  final String id;
  final DateTime posted;
  final bool read;
}

class ReminderInbox {
  ReminderInbox(Map<String, dynamic> data)
    : enabled = data['enabled'] as bool,
      items = (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(FeeReminder.new)
          .toList();
  final bool enabled;
  final List<FeeReminder> items;
}

class Dues {
  Dues(Map<String, dynamic> data)
    : items = (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(DueItem.new)
          .toList(),
      count = data['count'] as int,
      total = data['totalPaise'] as int,
      next = data['next'] as String?;
  final int count, total;
  final String? next;
  final List<DueItem> items;
}

class Visit {
  Visit(Map<String, dynamic> data)
    : id = data['id'] as String,
      seat = data['seat'] as String,
      checkedIn = DateTime.parse(data['checkedIn'] as String),
      checkedOut = DateTime.tryParse(data['checkedOut'] as String? ?? ''),
      proposed = DateTime.tryParse(data['proposed'] as String? ?? ''),
      reason = data['reason'] as String?,
      decision = data['decision'] as String?,
      needsReview = data['needsReview'] as bool;
  final String id, seat;
  final DateTime checkedIn;
  final DateTime? checkedOut;
  final DateTime? proposed;
  final String? reason;
  final String? decision;
  final bool needsReview;
}

typedef AttendanceRecord = ({List<Visit> visits, String? eligibleSeat});

String hallPrice(int paise) {
  if (paise < 0) return '-${hallPrice(-paise)}';
  final fraction = paise % 100;
  return '₹${paise ~/ 100}${fraction == 0 ? '' : '.${fraction.toString().padLeft(2, '0')}'}';
}

class ShiftPlan {
  ShiftPlan(Map<String, dynamic> data)
    : id = data['id'] as String,
      name = data['name'] as String,
      days = data['days'] as int,
      pricePaise = data['pricePaise'] as int,
      opens = data['opens'] as String,
      closes = data['closes'] as String;
  final String id, name, opens, closes;
  final int days, pricePaise;
  String get schedule =>
      '$opens – $closes${opens.compareTo(closes) > 0 ? ' next day' : ''}';
}

typedef CashEntry = ({int amount, int expected, String key});
typedef TransferAction = ({String key, Map<String, Object> body});

class TransferReport {
  TransferReport(Map<String, dynamic> data)
    : id = data['id'] as String,
      reference = data['reference'] as String,
      amount = data['amountPaise'] as int,
      status = data['status'] as String,
      reported = DateTime.parse(data['reportedAt'] as String);
  final String id, reference, status;
  final int amount;
  final DateTime reported;
}

class HallReceipt {
  HallReceipt(Map<String, dynamic> data)
    : id = data['id'] as String,
      amount = data['amountPaise'] as int,
      remaining = data['balancePaise'] as int,
      manualUpi = data['method'] == 'manual_upi',
      simulated = data['method'] == 'sandbox',
      recorded = DateTime.parse(data['recordedAt'] as String);
  final String id;
  final int amount, remaining;
  final bool manualUpi, simulated;
  final DateTime recorded;
}

typedef RefundEntry = ({
  String key,
  String receipt,
  String method,
  String? reference,
  int amount,
  int expected,
  String reason,
});
const refundReasons = {
  'duplicate': 'Duplicate payment',
  'wrong_amount': 'Incorrect amount',
  'wrong_invoice': 'Wrong invoice',
};

class PaymentRefund {
  PaymentRefund(Map<String, dynamic> data)
    : id = data['id'] as String,
      receipt = data['receiptId'] as String,
      amount = data['amountPaise'] as int,
      reason = data['reason'] as String,
      recorded = DateTime.parse(data['recordedAt'] as String);
  final String id, receipt, reason;
  final int amount;
  final DateTime recorded;
}

class TestCheckout {
  TestCheckout(Map<String, dynamic> data)
    : id = data['id'] as String,
      state = data['state'] as String,
      amount = data['amountPaise'] as int,
      renewal = data['renewal'] == true,
      canSimulate = data['canSimulate'] == true;
  final String id, state;
  final int amount;
  final bool canSimulate, renewal;
}

class HallInvoice {
  final TestCheckout? checkout;
  HallInvoice(Map<String, dynamic> data)
    : number = data['invoiceNumber'] as String,
      checkout = data['checkout'] == null
          ? null
          : TestCheckout(data['checkout'] as Map<String, dynamic>),
      total = data['totalPaise'] as int,
      paid = data['paidPaise'] as int,
      due = data['duePaise'] as int,
      refunds = (data['refunds'] as List? ?? [])
          .cast<Map<String, dynamic>>()
          .map(PaymentRefund.new)
          .toList(),
      transfers = (data['transfers'] as List? ?? [])
          .cast<Map<String, dynamic>>()
          .map(TransferReport.new)
          .toList(),
      receipts = (data['receipts'] as List)
          .cast<Map<String, dynamic>>()
          .map(HallReceipt.new)
          .toList();
  final String number;
  final int total, paid, due;
  final List<HallReceipt> receipts;
  final List<PaymentRefund> refunds;
  int available(HallReceipt r) =>
      r.amount -
      refunds
          .where((e) => e.receipt == r.id)
          .fold<int>(0, (sum, e) => sum + e.amount);
  final List<TransferReport> transfers;
}

class Membership {
  Membership(Map<String, dynamic> data)
    : id = data['id'] as String,
      renews = data['renews'] as String?,
      renewalRequest = data['renewalRequest'] as String?,
      renewalCheckout = data['renewalCheckout'] as String?,
      purchasedDays = data['purchasedDays'] as int?,
      replacementDay = data['replacementDay'] as String?,
      frozenFrom = data['frozenFrom'] as String?,
      frozenUntil = data['frozenUntil'] as String?,
      seat = data['seat'] as String,
      start = data['start'] as String,
      endExclusive = data['endExclusive'] as String,
      opens = data['opens'] as String,
      closes = data['closes'] as String,
      status = data['status'] as String,
      zone = data['zone'] as String,
      planName = data['planName'] as String? ?? 'Pilot week',
      invoiceNumber = data['invoiceNumber'] as String?,
      floating = data.containsKey('seatId') && data['seatId'] == null,
      pricePaise = data['pricePaise'] as int;
  final bool floating;
  final String? renews;
  final String? renewalRequest;
  final String? renewalCheckout;
  final String? frozenFrom, frozenUntil;
  final int? purchasedDays;
  final String? replacementDay;
  int get renewalDays => purchasedDays ?? days;
  final String planName;
  final String? invoiceNumber;
  int get days =>
      DateTime.parse('${endExclusive}T00:00Z')
          .difference(DateTime.parse('${start}T00:00Z'))
          .inDays;
  final String id, seat, start, endExclusive, opens, closes, status, zone;
  final int pricePaise;
}

class WeeklySeat {
  WeeklySeat(Map<String, dynamic> data)
    : id = data['id'] as String,
      label = data['label'] as String;
  final String id, label;
}

typedef WeeklySeats = ({int branchVersion, List<WeeklySeat> items});
typedef SessionSeats = ({String? booked, List<WeeklySeat> items});
