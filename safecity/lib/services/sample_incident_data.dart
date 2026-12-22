/// Read-only cloud sample dataset; deliberately never a live report source.
class SampleIncidentData {
  SampleIncidentData._();

  // Off in public builds. Enable only for the clearly labelled FYP preview.
  static const combinedPreviewEnabled =
      bool.fromEnvironment('SAFECITY_COMBINED_PREVIEW');

  static const batch = 'FYP-EVALUATION-2026';
  static const prefix = 'fyp_evaluation/fyp2026';
  static const latitude = 34.1980;
  static const longitude = 73.2440;

  static String path(String name) {
    if (name != 'reports' && name != 'incident_updates') {
      throw ArgumentError.value(name, 'name', 'Not a sample collection');
    }
    return '$prefix/$name';
  }

  /// Prefix *both* namespaces: real and sample document ids can collide.
  static String previewId(String id, {required bool sample}) =>
      '${sample ? 'sample' : 'live'}:$id';

  static bool isSample(Map<String, dynamic> data) =>
      data['isDemo'] == true && data['demoBatchId'] == batch;

  static bool belongsTo(Map<String, dynamic> data, {required bool sample}) =>
      sample
          ? isSample(data)
          : (data['isDemo'] == null || data['isDemo'] == false) &&
              !data.containsKey('demoBatchId');
}
