// notification_model.dart
class NotificationModel {
  final String id;
  final String userId;
  final String message;
  final bool isRead;
  final DateTime timeStamp;
  final List<String> destinations;
  final Map<String, String> params;

  NotificationModel({
    required this.id,
    required this.userId,
    required this.message,
    required this.isRead,
    required this.timeStamp,
    required this.destinations,
    required this.params,
  });

factory NotificationModel.fromJson(Map<String, dynamic> json) {
  return NotificationModel(
    id: (json['id'] ?? '').toString(),
    userId: (json['userId'] ?? '').toString(),
    message: (json['message'] ?? '').toString(),
    isRead: json['read'] == true,
    timeStamp: _parseTime(json['timeStamp']),
    destinations: (json['destinations'] as List?)
            ?.map((e) => e.toString()).toList() ??
        const [],
    params: (json['params'] as Map?)?.map(
          (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
        ) ??
        const {},
  );
}

static DateTime _parseTime(dynamic v) {
  if (v == null) return DateTime.now();
  if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
  if (v is double) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
  if (v is String) {
    // Try ISO first.
    final iso = DateTime.tryParse(v);
    if (iso != null) return iso.toLocal();
    // Try numeric string.
    final n = int.tryParse(v);
    if (n != null) return DateTime.fromMillisecondsSinceEpoch(n);
  }
  return DateTime.now();
}


  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'message': message,
        'read': isRead,
        'timeStamp': timeStamp.toUtc().toIso8601String(),
        'destinations': destinations,
        'params': params,
      };
}