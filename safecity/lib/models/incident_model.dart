import 'package:cloud_firestore/cloud_firestore.dart';

/// One document of the Firestore "reports" collection.
/// Field names match report_screen.dart -> submitReport().
class IncidentModel {
  final String id;
  final String reportId;
  final String category;
  final String description;
  final double latitude;
  final double longitude;
  final String address;
  final double gpsAccuracy;
  final String imageUrl;
  final String status; // AIVE: Verified / Partially Verified / Suspicious
  final double? confidence; // AIVE confidence (0.0 - 1.0)
  final DateTime? createdAt;
  final String? userId;

  /// Fake incident created from the Route Test panel (testing only).
  final bool isTest;

  /// Synthetic cloud fixture; never evidence of a real incident.
  final bool isDemo;

  /// true = cleared / ended (see IncidentStatusService). Not stored in the
  /// report itself (reports are read-only); set at run time.
  final bool resolved;

  const IncidentModel({
    required this.id,
    required this.reportId,
    required this.category,
    required this.description,
    required this.latitude,
    required this.longitude,
    required this.address,
    required this.gpsAccuracy,
    required this.imageUrl,
    required this.status,
    this.confidence,
    this.createdAt,
    this.userId,
    this.isTest = false,
    this.isDemo = false,
    this.resolved = false,
  });

  IncidentModel withResolved(bool value) => value == resolved
      ? this
      : IncidentModel(
          id: id,
          reportId: reportId,
          category: category,
          description: description,
          latitude: latitude,
          longitude: longitude,
          address: address,
          gpsAccuracy: gpsAccuracy,
          imageUrl: imageUrl,
          status: status,
          confidence: confidence,
          createdAt: createdAt,
          userId: userId,
          isTest: isTest,
          isDemo: isDemo,
          resolved: value,
        );

  /// Returns null if the doc has no usable coordinates.
  static IncidentModel? tryFromDoc(DocumentSnapshot doc, {String? idOverride}) {
    final raw = doc.data();
    if (raw is! Map<String, dynamic>) return null;
    final data = raw;
    final lat = data["latitude"];
    final lng = data["longitude"];
    if (lat is! num ||
        lng is! num ||
        !lat.isFinite ||
        !lng.isFinite ||
        lat.abs() > 90 ||
        lng.abs() > 180) {
      return null;
    }
    double? number(Object? value) =>
        value is num && value.isFinite ? value.toDouble() : null;

    final ts = data["createdAt"];

    return IncidentModel(
      id: idOverride ?? doc.id,
      reportId: (data["reportId"] ?? "").toString(),
      category: (data["category"] ?? "Other").toString(),
      description: (data["description"] ?? "").toString(),
      latitude: lat.toDouble(),
      longitude: lng.toDouble(),
      address: (data["address"] ?? "").toString(),
      gpsAccuracy: number(data["gpsAccuracy"]) ?? 0,
      imageUrl: (data["imageUrl"] ?? "").toString(),
      status: (data["status"] ?? "Pending").toString(),
      confidence: number(data["confidence"]),
      createdAt: ts is Timestamp ? ts.toDate() : null,
      userId: data["userId"]?.toString(),
      isTest: data["isTest"] == true,
      isDemo: data["isDemo"] == true,
    );
  }

  static List<IncidentModel> listFromDocs(Iterable<DocumentSnapshot> docs) {
    final list = <IncidentModel>[];
    for (final doc in docs) {
      final m = tryFromDoc(doc);
      if (m != null) list.add(m);
    }
    return list;
  }

  Map<String, dynamic> toMap() => {
    "reportId": reportId,
    "category": category,
    "description": description,
    "latitude": latitude,
    "longitude": longitude,
    "address": address,
    "gpsAccuracy": gpsAccuracy,
    "imageUrl": imageUrl,
    "status": status,
    if (confidence != null) "confidence": confidence,
    "userId": userId,
  };
}
