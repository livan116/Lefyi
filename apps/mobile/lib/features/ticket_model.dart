const ticketCategories = {
  'ac': 'Air conditioning',
  'wifi': 'Wi-Fi',
  'noise': 'Noise',
  'charging': 'Charging',
  'water': 'Water',
  'washroom': 'Washroom',
  'furniture': 'Furniture',
  'other': 'Other',
};

class ServiceTicket {
  ServiceTicket(Map<String, dynamic> data)
    : id = data['id'] as String,
      detail = data['detail'] as String,
      category = data['category'] as String,
      status = data['status'] as String,
      version = data['version'] as int,
      mine = data['mine'] as bool,
      urgent = data['urgent'] == true,
      started = data['startedAt'] != null,
      overdue = data['overdue'] == true,
      hasPhoto = data['hasPhoto'] == true,
      due = DateTime.tryParse(data['dueAt'] as String? ?? ''),
      resolution = data['resolution'] as String?,
      created = DateTime.parse(data['createdAt'] as String);
  final String id, detail, category, status;
  final String? resolution;
  final DateTime created;
  final int version;
  final bool mine;
  final bool urgent, started, overdue, hasPhoto;
  final DateTime? due;
}

class TicketPage {
  TicketPage(Map<String, dynamic> data)
    : count = data['count'] as int,
      next = data['next'] as String?,
      items = (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(ServiceTicket.new)
          .toList();
  final int count;
  final String? next;
  final List<ServiceTicket> items;
}
