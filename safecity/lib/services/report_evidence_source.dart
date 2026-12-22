import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/incident_model.dart';
import 'confirmed_evidence_pair.dart';
import 'evaluation_firebase.dart';
import 'sample_incident_data.dart';

typedef ReportDoc = QueryDocumentSnapshot<Map<String, dynamic>>;

class ReportEvidenceBatch {
  const ReportEvidenceBatch(this.docs, {required this.confirmed, this.message});
  final List<ReportDoc> docs;
  final bool confirmed;
  final String? message;
}

/// Read-only source for maps and score feeds. The root reports collection
/// remains the exclusive live-production source. Only an explicit FYP
/// preview joins the two collections, after both are server confirmed.
class ReportEvidenceSource {
  ReportEvidenceSource._();

  static FirebaseFirestore get _db =>
      FirebaseFirestore.instanceFor(app: EvaluationFirebase.app);
  static bool _confirmed(QuerySnapshot<Map<String, dynamic>> snapshot) =>
      !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites;

  static bool isSampleDoc(ReportDoc doc) =>
      doc.reference.parent.path == SampleIncidentData.path('reports');

  static String idFor(ReportDoc doc, {required bool combinedPreview}) =>
      combinedPreview
          ? SampleIncidentData.previewId(doc.id, sample: isSampleDoc(doc))
          : doc.id;

  static IncidentModel? modelFor(ReportDoc doc, {required bool combinedPreview}) =>
      IncidentModel.tryFromDoc(doc, idOverride: idFor(doc, combinedPreview: combinedPreview));

  static Stream<List<ReportDoc>?> _confirmedDocs({required bool sample}) =>
      _db.collection(sample ? SampleIncidentData.path('reports') : 'reports')
          .snapshots(includeMetadataChanges: true)
          .map((snapshot) {
            if (!_confirmed(snapshot)) return null;
            final docs = snapshot.docs.where((doc) =>
                SampleIncidentData.belongsTo(doc.data(), sample: sample)).toList();
            // A real collection may legitimately be empty; a missing sample
            // dataset must not masquerade as a successful combined preview.
            return sample && docs.isEmpty ? null : docs;
          });

  static Stream<ReportEvidenceBatch> watch({bool combinedPreview = false}) {
    if (!combinedPreview) {
      return _db.collection(EvaluationFirebase.collectionPath('reports'))
          .snapshots(includeMetadataChanges: true)
          .map((snapshot) => ReportEvidenceBatch(
                snapshot.docs.where((doc) => EvaluationFirebase.enabled ||
                    SampleIncidentData.belongsTo(doc.data(), sample: false)).toList(),
                confirmed: _confirmed(snapshot),
              ));
    }
    if (!SampleIncidentData.combinedPreviewEnabled || EvaluationFirebase.enabled) {
      return Stream.value(const ReportEvidenceBatch([], confirmed: false,
          message: 'Combined preview is disabled in this build.'));
    }
    return ConfirmedEvidencePair.combine<List<ReportDoc>, List<ReportDoc>, List<ReportDoc>>(
      _confirmedDocs(sample: false),
      _confirmedDocs(sample: true),
      (live, sample) => [...live, ...sample],
    ).map((docs) => ReportEvidenceBatch(
      docs ?? const [],
      confirmed: docs != null,
      message: docs == null
          ? 'Waiting for confirmed live and sample reports. Check connection, sample data and access.'
          : null,
    ));
  }
}
