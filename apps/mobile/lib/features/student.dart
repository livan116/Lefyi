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
      needsReview = data['needsReview'] as bool;
  final String id, seat;
  final DateTime checkedIn;
  final DateTime? checkedOut;
  final bool needsReview;
}

typedef AttendanceRecord = ({List<Visit> visits, String? eligibleSeat});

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
      pricePaise = data['pricePaise'] as int;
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
