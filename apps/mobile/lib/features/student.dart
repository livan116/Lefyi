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
