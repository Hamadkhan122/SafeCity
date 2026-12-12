import '../theme/app_appearance.dart';
import '../services/performance_service.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:geocoding/geocoding.dart';

import 'my_reports_screen.dart';
import '../services/notification_service.dart';
import '../services/aive_service.dart';
import '../services/tflite_image_classifier.dart';
import '../services/cloudinary_service.dart';
import '../widgets/photo_check_indicator.dart';
import '../services/report_strike_service.dart';
import '../services/analytics_service.dart';

class _ReportFailure implements Exception {
  final String message;
  final String? settings;
  const _ReportFailure(this.message, {this.settings});
}

class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  final FirebaseFirestore firestore = FirebaseFirestore.instance;
  final FirebaseAuth auth = FirebaseAuth.instance;
  final ImagePicker picker = ImagePicker();
  final TextEditingController descriptionController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  static const int minDescLength = 20;
  static const int maxDescLength = 250;
  // Screen-local theme, like the Live Map toggle. The draft stays intact.
  bool get _darkReport => Theme.of(context).brightness == Brightness.dark;
  static const _heroNavy = Color(0xff081B35);
  static const _actionBlue = Color(0xff2563EB);
  Color get _navy => _darkReport ? const Color(0xffF1F5F9) : _heroNavy;
  Color get _blue => _darkReport ? const Color(0xff93C5FD) : _actionBlue;
  Color get _muted =>
      _darkReport ? const Color(0xffB1C2D8) : const Color(0xff52647B);
  Color get _surface =>
      _darkReport ? const Color(0xff0B1425) : const Color(0xffF3F6FB);
  Color get _cardColor => _darkReport ? const Color(0xff142238) : Colors.white;
  Color get _border =>
      _darkReport ? const Color(0xff34465E) : const Color(0xffE0E7F0);
  Color get _green =>
      _darkReport ? const Color(0xff6EE7B7) : const Color(0xff047857);
  Color get _red =>
      _darkReport ? const Color(0xffFCA5A5) : const Color(0xffB91C1C);
  Color get _amber =>
      _darkReport ? const Color(0xffFCD34D) : const Color(0xff92400E);
  Color get _selectedSurface =>
      _darkReport ? const Color(0xff203B60) : const Color(0xffEFF6FF);

  ThemeData get _reportTheme => Theme.of(context).copyWith(
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: _actionBlue,
          brightness: _darkReport ? Brightness.dark : Brightness.light,
        ).copyWith(
          surface: _cardColor,
          primary: _blue,
          error: _red,
          onSurface: _navy,
          onSurfaceVariant: _muted,
          onPrimary: _darkReport ? _heroNavy : Colors.white,
        ),
  );

  void _toggleReportTheme() {
    AppAppearance.toggle(context);
  }

  static const _categories = <(String, IconData, Color)>[
    ('Accident', Icons.car_crash, Color(0xffDC2626)),
    ('Fire', Icons.local_fire_department, Color(0xffEA580C)),
    ('Road Damage', Icons.construction, Color(0xffA16207)),
    ('Fight', Icons.front_hand, Color(0xff7C3AED)),
    ('Harassment', Icons.person_off, Color(0xffBE185D)),
  ];

  static const _loadingMessages = [
    'Checking account and refreshing GPS',
    'Verifying incident with AI',
    'Uploading photo evidence',
    'Saving your report',
    'Finishing submission',
  ];

  File? image;
  DateTime? imageCapturedAt;
  ImageAnalysis? _photoAnalysis;
  String? _photoAnalysisCategory;
  bool _photoChecking = false;
  bool _picking = false;
  int _photoCheckRun = 0;
  ReporterStanding? _standing;
  int _standingRun = 0;
  bool loading = false;
  Position? currentPosition;
  String selectedCategory = 'Accident';
  bool _categoryChosen = false;
  String? currentAddress;
  bool _locating = false;
  String? _locationError;
  String? _locationSettings;
  String? _submissionError;
  int _loadingMessageIndex = 0;

  bool get _descriptionReady {
    final length = descriptionController.text.trim().length;
    return length >= minDescLength && length <= maxDescLength;
  }

  bool get _busy => loading || _picking || _photoChecking || _locating;
  bool get _restricted => _standing?.isRestricted == true;

  // This is a preliminary photo check, not the full AIVE verdict.
  PhotoVerdict? get _photoVerdict {
    final analysis = _photoAnalysis;
    if (image == null ||
        !_categoryChosen ||
        _photoChecking ||
        analysis == null ||
        analysis.categoryScore == null ||
        _photoAnalysisCategory != selectedCategory) {
      return null;
    }
    return AiveService.photoVerdict(selectedCategory, analysis);
  }

  bool get _photoReady =>
      imageCapturedAt != null && _photoVerdict?.passed == true;
  bool get _locationReady => currentPosition != null && !_locating;
  bool get _canSubmit =>
      !_busy &&
      !_restricted &&
      auth.currentUser != null &&
      _categoryChosen &&
      _descriptionReady &&
      _locationReady &&
      _photoReady;

  String get _readinessMessage {
    if (_restricted) return 'Review your account warning details.';
    if (auth.currentUser == null) return 'Sign in to submit a report.';
    if (_picking) return 'Waiting for the camera.';
    if (_photoChecking) return 'Checking your photo. Please wait.';
    if (!_categoryChosen) return 'Choose an incident category.';
    if (!_descriptionReady) {
      return 'Enter a description of 20–250 characters.';
    }
    if (_locating) return 'Getting your location.';
    if (!_locationReady) return 'Refresh GPS to continue.';
    if (image == null) return 'Capture a live incident photo.';
    if (_photoVerdict == null) {
      return 'Retry the photo check or retake your photo.';
    }
    if (!_photoReady) return 'Retake a clear live photo to continue.';
    return 'Ready for full AI verification.';
  }

  int get _completedSteps =>
      (_categoryChosen ? 1 : 0) +
      (_descriptionReady ? 1 : 0) +
      (_locationReady ? 1 : 0) +
      (_photoReady ? 1 : 0);

  @override
  void initState() {
    super.initState();
    descriptionController.addListener(_onDescriptionChanged);
    getCurrentLocation();
    _loadStanding();
  }

  void _onDescriptionChanged() {
    if (mounted && !loading) setState(() => _submissionError = null);
  }

  @override
  void dispose() {
    _photoCheckRun++;
    _standingRun++;
    descriptionController.removeListener(_onDescriptionChanged);
    descriptionController.dispose();
    super.dispose();
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // A single fresh fix, never manually edited. Low accuracy is still scored
  // by the existing verification engine rather than being treated as fake GPS.
  Future<Position> _readPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const _ReportFailure(
        'Turn on device location and try again.',
        settings: 'location',
      );
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const _ReportFailure(
        'Allow location access in app settings.',
        settings: 'app',
      );
    }
    if (permission == LocationPermission.denied) {
      throw const _ReportFailure('Location permission is required. Tap retry.');
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 15),
      ),
    );
    if (!position.latitude.isFinite ||
        !position.longitude.isFinite ||
        position.latitude.abs() > 90 ||
        position.longitude.abs() > 180 ||
        DateTime.now().difference(position.timestamp) >
            const Duration(minutes: 2)) {
      throw const _ReportFailure('A fresh GPS fix is unavailable. Try again.');
    }
    return position;
  }

  Future<String?> _addressFor(Position position) async {
    try {
      final places = await placemarkFromCoordinates(
        position.latitude,
        position.longitude,
      ).timeout(const Duration(seconds: 6));
      if (places.isEmpty) return null;
      final p = places.first;
      final parts = [p.name, p.subLocality, p.locality, p.administrativeArea]
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
      return parts.isEmpty ? null : parts.join(', ');
    } catch (_) {
      // Coordinates remain usable when reverse geocoding is unavailable.
      return null;
    }
  }

  Future<void> getCurrentLocation() async {
    if (!mounted || loading || _locating) return;
    setState(() {
      _locating = true;
      _locationError = null;
      _locationSettings = null;
    });
    try {
      final position = await _readPosition();
      final address = await _addressFor(position);
      if (!mounted) return;
      setState(() {
        currentPosition = position;
        currentAddress = address;
      });
    } on _ReportFailure catch (e) {
      if (!mounted) return;
      setState(() {
        currentPosition = null;
        currentAddress = null;
        _locationError = e.message;
        _locationSettings = e.settings;
      });
    } catch (e) {
      debugPrint('Report GPS failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() {
        currentPosition = null;
        currentAddress = null;
        _locationError =
            'Could not obtain GPS. Move to an open area and retry.';
      });
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _openLocationSettings() async {
    try {
      if (_locationSettings == 'app') {
        await Geolocator.openAppSettings();
      } else {
        await Geolocator.openLocationSettings();
      }
    } catch (_) {
      _message('Open device settings to allow location access.');
    }
  }

  Future<void> _loadStanding() async {
    final run = ++_standingRun;
    final uid = auth.currentUser?.uid;
    try {
      final standing = await ReportStrikeService().standing(uid);
      if (mounted && run == _standingRun && auth.currentUser?.uid == uid) {
        setState(() => _standing = standing);
      }
    } catch (e) {
      debugPrint('Report standing check failed: ${e.runtimeType}');
    }
  }

  Future<void> pickCamera() async {
    if (!mounted || loading || _picking || _photoChecking) return;
    if (!_categoryChosen) {
      _message('Select an incident category first.');
      return;
    }
    setState(() => _picking = true);
    try {
      final file = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 70,
      );
      if (file == null || !mounted) return;
      final capturedAt = DateTime.now();
      final selected = File(file.path);
      final size = await selected.length();
      if (!mounted) return;
      if (size <= 0 || size > 5 * 1024 * 1024) {
        _message('Capture a valid photo no larger than 5 MB.');
        return;
      }
      setState(() {
        image = selected;
        imageCapturedAt = capturedAt;
        _resetPhotoCheck();
      });
      await _runPhotoCheck();
    } catch (e) {
      debugPrint('Report camera failed: ${e.runtimeType}');
      _message(
        'Could not capture a photo. Check camera permission and try again.',
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _resetPhotoCheck() {
    _photoCheckRun++;
    _photoAnalysis = null;
    _photoAnalysisCategory = null;
    _photoChecking = false;
  }

  void removeImage() {
    if (loading || _picking || _photoChecking) return;
    setState(() {
      image = null;
      imageCapturedAt = null;
      _resetPhotoCheck();
    });
  }

  void _chooseCategory(String category) {
    if (loading || _picking || _photoChecking) return;
    if (_categoryChosen && selectedCategory == category) return;
    setState(() {
      selectedCategory = category;
      _categoryChosen = true;
      _resetPhotoCheck();
    });
    if (image != null) _runPhotoCheck();
  }

  Future<void> _runPhotoCheck() async {
    final file = image;
    if (!mounted || file == null) return;
    final run = ++_photoCheckRun;
    final category = selectedCategory;
    setState(() {
      _photoChecking = true;
      _submissionError = null;
      _photoAnalysis = null;
      _photoAnalysisCategory = null;
    });
    ImageAnalysis? result;
    try {
      result = await const TfliteImageClassifier().analyze(category, file);
    } catch (e) {
      debugPrint('Report photo check failed: ${e.runtimeType}');
    }
    if (!mounted || run != _photoCheckRun) return;
    setState(() {
      _photoChecking = false;
      _photoAnalysis = result;
      _photoAnalysisCategory = category;
    });
  }

  Future<String> _generateReportId() async {
    final counterRef = firestore.collection("meta").doc("counters");

    return firestore.runTransaction<String>((transaction) async {
      final snapshot = await transaction.get(counterRef);

      int current = 1000;
      if (snapshot.exists) {
        final data = snapshot.data();
        if (data != null && data.containsKey("reportCount")) {
          current = (data["reportCount"] as num).toInt();
        }
      }

      final next = current + 1;

      transaction.set(counterRef, {
        "reportCount": next,
      }, SetOptions(merge: true));

      return "RP-$next";
    });
  }

  Future<void> submitReport() async {
    if (!mounted || _busy) return;
    if (_restricted) {
      _showStrikeDetails();
      return;
    }
    if (!_categoryChosen) {
      _message('Choose an incident category.');
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (!_canSubmit) {
      _message(_readinessMessage);
      return;
    }
    final file = image;
    final capturedAt = imageCapturedAt;
    final uid = auth.currentUser?.uid;
    if (file == null || capturedAt == null) {
      _message('Capture a live incident photo first.');
      return;
    }
    if (uid == null) {
      _message('Sign in before reporting an incident.');
      return;
    }
    // Freeze the draft for the complete async operation.
    final category = selectedCategory;
    final description = descriptionController.text.trim();
    final photoAnalysis = _photoAnalysisCategory == category
        ? _photoAnalysis
        : null;
    FocusScope.of(context).unfocus();
    setState(() {
      loading = true;
      _submissionError = null;
      _loadingMessageIndex = 0;
    });
    void step(int i) {
      if (mounted) setState(() => _loadingMessageIndex = i);
    }

    var saved = false;

    final finishSubmission = PerformanceService.begin(
      PerformanceOperation.incidentSubmission,
    );

    try {
      final run = ++_standingRun;
      final standing = await ReportStrikeService().standing(uid);
      if (!mounted || auth.currentUser?.uid != uid) return;
      if (run == _standingRun) setState(() => _standing = standing);
      if (standing.isRestricted) {
        throw const _ReportFailure(
          'Reporting is restricted. See the warning details.',
        );
      }
      final position = await _readPosition();
      final address = await _addressFor(position);
      if (!mounted) return;
      setState(() {
        currentPosition = position;
        currentAddress = address;
        _locationError = null;
        _locationSettings = null;
      });
      step(1);
      // Do not publish a Pending report if the verification service fails.
      final aive = await PerformanceService.measure(
        PerformanceOperation.aiVerification,
        () => AiveService(classifier: const TfliteImageClassifier())
            .verify(
              category: category,
              position: position,
              userId: uid,
              description: description,
              image: file,
              imageCapturedAt: capturedAt,
              imageAnalysis: photoAnalysis,
            )
            .timeout(const Duration(seconds: 30)),
      );
      if (!mounted || auth.currentUser?.uid != uid) return;
      if (aive.status != AiveStatus.verified &&
          aive.status != AiveStatus.suspicious) {
        throw const _ReportFailure(
          'AI verification did not complete. Please retry.',
        );
      }
      step(2);
      final reportId = await _generateReportId();
      final imageUrl = await CloudinaryService.uploadReportImage(
        file,
        reportId,
      ).timeout(const Duration(seconds: 45));
      if (imageUrl.trim().isEmpty) {
        throw const _ReportFailure(
          'Photo upload failed. Your draft is still available.',
        );
      }
      if (!mounted || auth.currentUser?.uid != uid) return;
      step(3);
      // Preserve the existing Firestore schema. Do not time out a write that
      // may still commit later and then automatically submit a second copy.
      final savedReport = await firestore.collection('reports').add({
        'reportId': reportId,
        'category': category,
        'description': description,
        'latitude': position.latitude,
        'longitude': position.longitude,
        'address': address ?? '',
        'gpsAccuracy': position.accuracy,
        'imageUrl': imageUrl,
        'imageCapturedAt': Timestamp.fromDate(capturedAt),
        'status': aive.status,
        'confidence': aive.confidence,
        'aive': aive.toMap(),
        'createdAt': FieldValue.serverTimestamp(),
        'userId': uid,
        'strike': ReportStrikeService.strikeFromFlags(aive.flags),
      });
      saved = true;
      finishSubmission();
      AnalyticsService.log(AnalyticsEvent.reportSubmitted);

      AnalyticsService.log(
        aive.isVerified
            ? AnalyticsEvent.reportVerified
            : AnalyticsEvent.reportRejected,
      );
      step(4);
      bool alertCreated = false;
      if (aive.isVerified) {
        try {
          final phrase = address == null || address.isEmpty
              ? ''
              : ' near $address';
          await NotificationService()
              .createNotification(
                title: '$category Reported',
                message:
                    'A ${category.toLowerCase()} has been reported$phrase.',
                category: category,
                latitude: position.latitude,
                longitude: position.longitude,
                userId: uid,
                reportDocId: savedReport.id,
              )
              .timeout(const Duration(seconds: 12));
          alertCreated = true;
        } catch (e) {
          // An alert failure must never turn a saved report into a failed submission.
          debugPrint('Report alert unconfirmed: ${e.runtimeType}');
        }
      }
      if (!mounted) return;
      descriptionController.clear();
      setState(() {
        image = null;
        imageCapturedAt = null;
        _categoryChosen = false;
        _resetPhotoCheck();
      });
      await _loadStanding();
      if (!mounted) return;
      await _showSuccessDialog(reportId, aive, alertCreated: alertCreated);
    } on _ReportFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _submissionError = e.message;
        if (e.settings != null) {
          currentPosition = null;
          currentAddress = null;
          _locationError = e.message;
          _locationSettings = e.settings;
        }
      });
      _message(e.message);
    } catch (e) {
      debugPrint(
        'Report submission failed at step $_loadingMessageIndex: ${e.runtimeType}',
      );
      if (!mounted) return;
      final message = saved
          ? 'Report saved. Check My Reports for details.'
          : switch (_loadingMessageIndex) {
              0 =>
                'Could not confirm account status or GPS. Check access and retry.',
              1 => 'AI verification unavailable. Your draft has been retained.',
              2 =>
                'Photo upload or report ID allocation failed. Check your connection.',
              _ => 'Save not confirmed. Check My Reports before retrying.',
            };
      setState(() => _submissionError = message);
      _message(message);
    } finally {
      finishSubmission();
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _showSuccessDialog(
    String reportId,
    AiveResult aive, {
    required bool alertCreated,
  }) {
    final verified = aive.isVerified;
    final color = verified ? _green : _red;
    final strike = ReportStrikeService.strikeFromFlags(aive.flags);
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Theme(
        data: _reportTheme,
        child: AlertDialog(
          backgroundColor: _cardColor,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _iconTile(
                verified ? Icons.check_circle_outline : Icons.gpp_bad_outlined,
                color,
                size: 58,
              ),
              const SizedBox(height: 14),
              Text(
                verified ? 'Report verified' : 'Report saved · Rejected',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _navy,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  verified
                      ? (alertCreated
                            ? 'Your verified report is saved. An incident alert was created.'
                            : 'Your verified report is saved. Alert creation could not be confirmed.')
                      : 'AI rejected this report. It is saved in your history but will not appear on the public map.',
                  style: TextStyle(color: _muted, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Text(
                        '${(aive.confidence * 100).round()}/100',
                        style: TextStyle(
                          color: color,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Verification score',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        reportId,
                        style: TextStyle(
                          color: _navy,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (strike != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    'False-report warning: ${StrikeReason.label(strike)}. ${_standing?.isRestricted == true ? "Reporting is now restricted." : "See warning details in the report screen."}',
                    style: TextStyle(
                      color: _red,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (aive.checks.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Verification details',
                    style: TextStyle(color: _navy, fontWeight: FontWeight.w800),
                  ),
                  for (final c in aive.checks)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            c.passed ? Icons.check_circle : Icons.error_outline,
                            color: c.passed ? _green : _red,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.title,
                                  style: TextStyle(
                                    color: _navy,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                                Text(
                                  c.detail,
                                  style: TextStyle(color: _muted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ] else if (aive.flags.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final flag in aive.flags)
                    Text(
                      '• $flag',
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                if (mounted) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MyReportsScreen(initialDark: _darkReport),
                    ),
                  );
                }
              },
              child: const Text('View reports'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }

  void _showStrikeDetails() {
    final st = _standing;
    if (!mounted || st == null || loading) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Theme(
        data: _reportTheme,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (_, controller) => ListView(
            controller: controller,
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                st.isRestricted
                    ? "Reporting restricted until "
                          "${st.restrictedUntil!.day}/${st.restrictedUntil!.month}/${st.restrictedUntil!.year}"
                    : "False-report warnings: ${st.count}/${ReportStrikeService.restrictAt}",
                style: TextStyle(
                  color: _navy,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                "Warnings are given only for clear evidence of a fake report: "
                "a photo of a screen, fake GPS, duplicate or spam reports. "
                "Warnings older than 30 days are removed automatically.",
                style: TextStyle(color: _muted, fontSize: 12),
              ),
              const SizedBox(height: 12),
              for (final s in st.strikes)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (s.imageUrl.isNotEmpty)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.network(
                            s.imageUrl,
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const SizedBox(width: 64, height: 64),
                          ),
                        ),
                      if (s.imageUrl.isNotEmpty) const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "#${s.reportId} · ${s.category}",
                              style: TextStyle(
                                color: _navy,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              "${s.at.day}/${s.at.month}/${s.at.year} "
                              "${s.at.hour.toString().padLeft(2, '0')}:"
                              "${s.at.minute.toString().padLeft(2, '0')}",
                              style: TextStyle(color: _muted, fontSize: 11),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              StrikeReason.label(s.reason),
                              style: TextStyle(
                                color: _red,
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                              ),
                            ),
                            for (final e in s.evidence)
                              Text(
                                "• $e",
                                style: TextStyle(color: _muted, fontSize: 11),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconTile(IconData icon, Color color, {double size = 42}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Icon(icon, color: color, size: size * .51),
  );

  Widget _panel(Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _cardColor,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _border),
    ),
    child: child,
  );

  Widget _section(int index, String title, String subtitle, Widget child) =>
      _panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 29,
                  height: 29,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _selectedSurface,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    '$index',
                    style: TextStyle(color: _blue, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: _navy,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.3,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      );

  Widget _hero() => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: _heroNavy,
      borderRadius: BorderRadius.circular(23),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 43,
              height: 43,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.shield_outlined, color: Colors.white),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Make your city safer',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Report genuine incidents with live photo evidence and GPS.',
                    style: TextStyle(
                      color: Color(0xffC7D7EC),
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 19),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Report readiness',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
            Text(
              '$_completedSteps of 4',
              style: const TextStyle(
                color: Color(0xffBFD3FF),
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
          ],
        ),
        const SizedBox(height: 9),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: _completedSteps / 4,
            minHeight: 6,
            backgroundColor: Colors.white24,
            color: const Color(0xff60A5FA),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            _stepChip('Category', _categoryChosen),
            _stepChip('Details', _descriptionReady),
            _stepChip('Location', _locationReady),
            _stepChip('Photo', _photoReady),
          ],
        ),
      ],
    ),
  );

  Widget _stepChip(String label, bool complete) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        complete ? Icons.check_circle : Icons.radio_button_unchecked,
        size: 15,
        color: complete ? const Color(0xff6EE7B7) : Colors.white54,
      ),
      const SizedBox(width: 5),
      Text(
        label,
        style: const TextStyle(color: Color(0xffDCE7F7), fontSize: 12),
      ),
    ],
  );

  Widget _categoryCards() => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final columns = width < 270 ? 1 : 2;
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: _categories.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 9,
          crossAxisSpacing: 9,
          mainAxisExtent: 67,
        ),
        itemBuilder: (context, i) {
          final (label, icon, color) = _categories[i];
          final selected = _categoryChosen && selectedCategory == label;
          return Semantics(
            button: true,
            selected: selected,
            child: Material(
              color: selected ? _selectedSurface : _cardColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: selected ? _blue : _border,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: loading || _picking || _photoChecking
                    ? null
                    : () => _chooseCategory(label),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      _iconTile(
                        icon,
                        _darkReport
                            ? Color.lerp(color, Colors.white, .40)!
                            : color,
                        size: 34,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 2,
                          style: TextStyle(
                            color: _navy,
                            fontSize: 12,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                      if (selected)
                        Icon(Icons.check_circle, color: _blue, size: 15),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );

  Widget _description() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextFormField(
        controller: descriptionController,
        enabled: !loading,
        minLines: 3,
        maxLines: 5,
        maxLength: maxDescLength,
        textCapitalization: TextCapitalization.sentences,
        style: TextStyle(color: _navy, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'What happened? Describe what you can see.',
          hintStyle: TextStyle(color: _muted, fontSize: 13),
          filled: true,
          fillColor: _surface,
          counterText: '',
          contentPadding: const EdgeInsets.all(14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: _border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: _blue, width: 1.5),
          ),
        ),
        validator: (value) {
          final length = (value ?? '').trim().length;
          if (length < minDescLength) {
            return 'Enter at least $minDescLength characters.';
          }
          if (length > maxDescLength) {
            return 'Use at most $maxDescLength characters.';
          }
          return null;
        },
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: Text(
              _descriptionReady
                  ? 'Description ready'
                  : 'Minimum $minDescLength characters',
              style: TextStyle(
                color: _descriptionReady ? _green : _muted,
                fontSize: 12,
              ),
            ),
          ),
          Text(
            '${descriptionController.text.length}/$maxDescLength',
            style: TextStyle(
              color: _muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ],
  );

  Widget _location() {
    final p = currentPosition;
    final color = p == null ? _amber : (p.accuracy <= 20 ? _green : _amber);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _iconTile(Icons.my_location, _blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _locating
                        ? 'Getting your location…'
                        : p == null
                        ? 'Location unavailable'
                        : 'Location acquired',
                    style: TextStyle(
                      color: _navy,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _locating
                        ? 'Please allow GPS access.'
                        : p == null
                        ? (_locationError ?? 'Tap refresh to get a GPS fix.')
                        : (currentAddress ??
                              'GPS coordinates available; address unavailable.'),
                    style: TextStyle(color: _muted, fontSize: 12, height: 1.4),
                  ),
                ],
              ),
            ),
            if (_locating)
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: _blue),
              )
            else
              IconButton(
                tooltip: 'Refresh location',
                onPressed: loading ? null : getCurrentLocation,
                icon: Icon(Icons.refresh, color: _blue),
              ),
          ],
        ),
        if (p != null && !_locating) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.gps_fixed, size: 16, color: color),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Estimated GPS accuracy: ${p.accuracy.toStringAsFixed(0)} m',
                        style: TextStyle(
                          color: color,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  'GPS is refreshed again when you submit.',
                  style: TextStyle(color: _muted, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
        if (_locationSettings != null && !_locating)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: loading ? null : _openLocationSettings,
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: const Text('Open settings'),
            ),
          ),
      ],
    );
  }

  Widget _photo() {
    final file = image;
    final verdict = _photoVerdict;
    if (file == null) {
      // SafeCity phase 2 centered camera
      return SizedBox(
        width: double.infinity,
        child: Material(
          color: _surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
            side: BorderSide(color: _border),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(15),
            onTap: loading || _picking ? null : pickCamera,
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                children: [
                  _iconTile(Icons.add_a_photo_outlined, _blue, size: 56),
                  const SizedBox(height: 12),
                  Text(
                    _picking ? 'Opening camera…' : 'Capture live photo',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _navy,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Camera only · Up to 5 MB',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _categoryChosen
                        ? 'Take a clear photo from a safe distance.'
                        : 'Choose an incident category first.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.file(
            file,
            height: 200,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const SizedBox(
              height: 160,
              child: Center(child: Text('Photo unavailable. Retake it.')),
            ),
          ),
        ),
        const SizedBox(height: 12),
        PhotoCheckIndicator(
          checking: _photoChecking,
          unavailable: !_photoChecking && verdict == null,
          verdict: verdict,
        ),
        if (!_photoChecking && verdict == null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: loading || _picking ? null : _runPhotoCheck,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Retry photo check'),
          ),
        ],
        if (verdict?.passed == false) ...[
          const SizedBox(height: 8),
          Text(
            'Retake a clear live photo of the selected incident from a safe distance.',
            style: TextStyle(
              color: _red,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'Photo check is preliminary. Full verification also checks the description, GPS, time and other reports.',
          style: TextStyle(color: _muted, fontSize: 11, height: 1.4),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: loading || _picking || _photoChecking
                    ? null
                    : pickCamera,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retake'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: _red),
                onPressed: loading || _picking || _photoChecking
                    ? null
                    : removeImage,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('Remove'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _notice() {
    final st = _standing;
    final count = st?.count ?? 0;
    final color = _restricted ? _red : _amber;
    final until = st?.restrictedUntil;
    final message = _restricted && until != null
        ? 'Reporting restricted until ${until.day}/${until.month}/${until.year}. Tap to review the evidence.'
        : count > 0
        ? '$count/${ReportStrikeService.restrictAt} false-report warnings in the last 30 days. Tap for details.'
        : 'Only report genuine incidents. False reports may lead to account restrictions. Never put yourself in danger to capture evidence.';
    return Material(
      color: color.withValues(alpha: .07),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: color.withValues(alpha: .18)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: count > 0 && !loading ? _showStrikeDetails : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _restricted ? Icons.block : Icons.info_outline,
                color: color,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _restricted
                          ? 'Reporting restricted'
                          : count > 0
                          ? 'Account warning'
                          : 'Report responsibly',
                      style: TextStyle(
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      message,
                      style: TextStyle(color: color, fontSize: 12, height: 1.4),
                    ),
                  ],
                ),
              ),
              if (count > 0) Icon(Icons.chevron_right, color: color),
            ],
          ),
        ),
      ),
    );
  }

  Widget _submitBar() => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (loading) ...[
          Row(
            children: [
              SizedBox(
                width: 19,
                height: 19,
                child: CircularProgressIndicator(strokeWidth: 2, color: _blue),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _loadingMessages[_loadingMessageIndex],
                  style: TextStyle(
                    color: _navy,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
              Text(
                '${_loadingMessageIndex + 1}/${_loadingMessages.length}',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: _loadingMessageIndex / _loadingMessages.length,
              minHeight: 5,
              color: _blue,
              backgroundColor: _border,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            'Keep the app open while your report is submitted.',
            style: TextStyle(color: _muted, fontSize: 11),
          ),
        ] else ...[
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _actionBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
              ),
              onPressed: _canSubmit ? submitReport : null,
              icon: const Icon(Icons.send_rounded, size: 19),
              label: Text(
                _restricted
                    ? 'Reporting restricted'
                    : _photoChecking
                    ? 'Checking photo…'
                    : 'Submit incident report',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            _readinessMessage,
            textAlign: TextAlign.center,
            style: TextStyle(color: _canSubmit ? _green : _muted, fontSize: 11),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Theme(
      data: _reportTheme,
      child: PopScope(
        canPop: !loading,
        child: Scaffold(
          backgroundColor: _surface,
          appBar: AppBar(
            elevation: 0,
            backgroundColor: _cardColor,
            surfaceTintColor: Colors.transparent,
            foregroundColor: _navy,
            systemOverlayStyle: _darkReport
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Report incident',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: _navy,
                  ),
                ),
                Text(
                  'Community safety',
                  style: TextStyle(color: _muted, fontSize: 11),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: _darkReport ? 'Light mode' : 'Dark mode',
                onPressed: loading ? null : _toggleReportTheme,
                icon: Icon(
                  _darkReport
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                ),
              ),
              IconButton(
                tooltip: 'My reports',
                onPressed: loading
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              MyReportsScreen(initialDark: _darkReport),
                        ),
                      ),
                icon: const Icon(Icons.history),
              ),
              const SizedBox(width: 6),
            ],
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _hero(),
                        const SizedBox(height: 14),
                        _section(
                          1,
                          'Incident category',
                          'Select the type of incident you observed.',
                          _categoryCards(),
                        ),
                        const SizedBox(height: 12),
                        _section(
                          2,
                          'Incident details',
                          'Describe the incident accurately.',
                          _description(),
                        ),
                        const SizedBox(height: 12),
                        _section(
                          3,
                          'Current location',
                          'A live GPS fix helps verify your report.',
                          _location(),
                        ),
                        const SizedBox(height: 12),
                        _section(
                          4,
                          'Photo evidence',
                          'A live camera photo is required for AI verification.',
                          _photo(),
                        ),
                        const SizedBox(height: 12),
                        _notice(),
                        if (_submissionError != null) ...[
                          const SizedBox(height: 12),
                          _panel(
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.error_outline, color: _red),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _submissionError!,
                                    style: TextStyle(color: _red, fontSize: 13),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          bottomNavigationBar: keyboardOpen && !loading
              ? null
              : Material(color: _cardColor, elevation: 2, child: _submitBar()),
        ),
      ),
    );
  }
}
