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

class ShiftPlan {
  ShiftPlan(Map<String, dynamic> data)
    : id = data['id'] as String,
      name = data['name'] as String,
      days = data['days'] as int,
      opens = data['opens'] as String,
      closes = data['closes'] as String;
  final String id, name, opens, closes;
  final int days;
  String get schedule =>
      '$opens – $closes${opens.compareTo(closes) > 0 ? ' next day' : ''}';
}

class Membership {
  Membership(Map<String, dynamic> data)
    : id = data['id'] as String,
      seat = data['seat'] as String,
      start = data['start'] as String,
      endExclusive = data['endExclusive'] as String,
      opens = data['opens'] as String,
      closes = data['closes'] as String,
      status = data['status'] as String,
      zone = data['zone'] as String,
      planName = data['planName'] as String? ?? 'Pilot week',
      floating = data.containsKey('seatId') && data['seatId'] == null,
      pricePaise = data['pricePaise'] as int;
  final bool floating;
  final String planName;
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
