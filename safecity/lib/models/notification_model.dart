import 'package:cloud_firestore/cloud_firestore.dart';

class NotificationModel {
  final String id;
  final String title;
  final String message;
  final String category;
  final double latitude;
  final double longitude;
  final DateTime? createdAt;
  final bool isRead;
  final String? userId;
  final String? reportDocId;

  const NotificationModel({
    required this.id,
    required this.title,
    required this.message,
    required this.category,
    required this.latitude,
    required this.longitude,
    required this.createdAt,
    required this.isRead,
    this.userId,
    this.reportDocId,
  });

  bool get hasLocation => validCoordinates(latitude, longitude);

  static bool validCoordinates(double lat, double lng) =>
      lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180;

  static double _coordinate(dynamic value) =>
      value is num ? value.toDouble() : double.nan;

  factory NotificationModel.fromDoc(DocumentSnapshot doc) {
    final data = doc.data();
    return NotificationModel.fromMap(
      doc.id,
      data is Map<String, dynamic> ? data : const {},
    );
  }

  factory NotificationModel.fromMap(String id, Map<String, dynamic> data) {
    final ts = data['createdAt'];
    return NotificationModel(
      id: id,
      title: data['title']?.toString() ?? 'Incident reported',
      message: data['message']?.toString() ?? '',
      category: data['category']?.toString() ?? 'Incident',
      latitude: _coordinate(data['latitude']),
      longitude: _coordinate(data['longitude']),
      createdAt: ts is Timestamp
          ? ts.toDate()
          : ts is DateTime
          ? ts
          : null,
      isRead: data['isRead'] == true,
      userId: data['userId']?.toString(),
      reportDocId:
          data['reportDocId']?.toString() ??
          (id.startsWith('report_') ? id.substring(7) : null),
    );
  }

  NotificationModel withRead(bool read) => NotificationModel(
    id: id,
    title: title,
    message: message,
    category: category,
    latitude: latitude,
    longitude: longitude,
    createdAt: createdAt,
    isRead: read,
    userId: userId,
    reportDocId: reportDocId,
  );

  String timeLabel({DateTime? now}) {
    final date = createdAt;
    if (date == null) return 'Time unavailable';
    final age = (now ?? DateTime.now()).difference(date);
    if (age.isNegative) return 'Time unconfirmed';
    if (age.inMinutes < 1) return 'Just now';
    if (age.inHours < 1) return '${age.inMinutes} min ago';
    if (age.inDays < 1) return '${age.inHours} hr ago';
    if (age.inDays < 7) return '${age.inDays}d ago';
    return '${date.day}/${date.month}/${date.year}';
  }
}
