import '../services/evaluation_firebase.dart';
import '../widgets/pakistan_map_backdrop.dart';
// SAFECITY FINAL CONNECT UI CLEANUP
import '../widgets/labeled_choice.dart';
import '../theme/app_appearance.dart';
// SafeCity - SOS Emergency Screen (SRS 4.7: FR-SOS-01..03, SDD Function 9)
// =====================================================
// - Emergency contact saved in Firestore users/{uid}.emergency_contact
// - SOS: attempt fresh GPS -> initial SMS -> independent Firestore/chat writes.
//   No coordinates are invented if GPS is unavailable.
// - Helplines (15 / 1122 / 16 / 115): one tap opens the phone dialer
// - Nearest Police / Hospital / Fire station (Google Places):
//     Call -> station number if Google has it, otherwise the matching
//             national helpline, opened in the phone dialer
//     Directions -> opens the place on the Live Map
//
// Dialer / SMS need the <queries> entries in AndroidManifest.xml (Android 11+).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../widgets/geoapify_attribution.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/places_service.dart';
import '../services/phone_service.dart';
import '../services/share_service.dart';
import '../services/sos_chat_service.dart';
import '../services/sms_service.dart';
import '../services/profile_validation.dart';
import '../services/sos_policy.dart';
import '../services/sos_contact_permission_service.dart';
import '../services/sos_email_contact_service.dart';
import '../theme/app_theme.dart';
import 'sos_chat_screen.dart';
import 'connect_screen.dart';
import 'map_screen.dart';

class _Helpline {
  final String label;
  final String number;
  final IconData icon;
  final Color color;
  const _Helpline(this.label, this.number, this.icon, this.color);
}

const _helplines = [
  _Helpline("Police", "15", Icons.local_police, Color(0xff42A5F5)),
  _Helpline("Rescue", "1122", Icons.medical_services, Color(0xffEF5350)),
  _Helpline("Fire", "16", Icons.local_fire_department, Color(0xffFF7043)),
  _Helpline("Edhi", "115", Icons.airport_shuttle, Color(0xff66BB6A)),
];

class SosScreen extends StatefulWidget {
  /// true -> SOS is sent automatically as soon as the screen opens
  /// (used by Accident Detection when the user doesn't respond).
  final bool autoSend;
  final String? reason;
  final bool Function()? autoSendAllowed;
  const SosScreen({
    super.key,
    this.autoSend = false,
    this.reason,
    this.autoSendAllowed,
  });

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen> {
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  bool _savingContact = false;
  bool _contactError = false;
  bool _contactCached = false;
  String? _contactOwnerUid;
  Future<Position?>? _positionRequest;
  bool _placesError = false;
  static bool _dispatchInProgress = false;
  String _senderName = 'SafeCity user';
  ThemeData get _theme => _dark ? AppTheme.dark : AppTheme.light;
  ColorScheme get _colors => _theme.colorScheme;
  final PlacesService placesService = PlacesService();

  String? emergencyContactName;
  String? emergencyContactPhone;
  String? emergencyContactEmail;
  bool isEditingContact = false;
  bool loadingContact = true;
  bool isSendingSOS = false;
  bool loadingPlaces = true;
  bool _autoSent = false;
  bool openingChat = false;
  bool smsAutoSent = false;

  Position? currentPosition;
  Map<String, dynamic>? nearestPolice;
  Map<String, dynamic>? nearestHospital;
  Map<String, dynamic>? nearestFire;

  // What is the emergency? (optional, shown in the SMS + chat)
  static const List<String> _emergencyTypes = [
    "Being followed / Harassment",
    "Accident",
    "Medical",
    "Fire",
    "Robbery / Threat",
    "Other",
  ];
  String? _emergencyType;
  final TextEditingController noteController = TextEditingController();

  /// "Accident - car hit my bike near Comsats gate" (or "I need help").
  String _reason() {
    final parts = <String>[
      if (widget.reason != null && widget.reason!.trim().isNotEmpty)
        widget.reason!.trim(),
      if (_emergencyType != null) _emergencyType!,
      if (noteController.text.trim().isNotEmpty) noteController.text.trim(),
    ];
    return parts.isEmpty ? "I need help" : parts.join(" - ");
  }

  final TextEditingController nameController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.autoSend) {
      _loadEmergencyContact().whenComplete(() {
        if (mounted) _loadPositionAndPlaces();
      });
    } else {
      _loadEmergencyContact();
      _loadPositionAndPlaces();
    }
  }

  @override
  void dispose() {
    nameController.dispose();
    noteController.dispose();
    phoneController.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------------------------------------------------------------
  // Dialer / SMS helpers
  // ---------------------------------------------------------------
  // Direct call (returns to the app after the call), dialer as fallback.
  Future<void> _dial(String number, {String? label}) =>
      PhoneService.call(context, number, label: label);

  Future<bool> _openSms(String phone, String body) async {
    try {
      return await launchUrl(
        // encodeComponent (not queryParameters) so spaces don't become '+'
        Uri.parse(
          'sms:${phone.replaceAll(RegExp(r"[^0-9+]"), "")}?body=${Uri.encodeComponent(body)}',
        ),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------
  // Emergency contact — Firestore users/{uid}.emergency_contact
  // ---------------------------------------------------------------
  Future<void> _loadEmergencyContact() async {
    if (!mounted) return;
    setState(() {
      loadingContact = true;
      _contactError = false;
    });
    final user = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser;
    if (user == null) {
      setState(() {
        loadingContact = false;
        _contactError = true;
      });
      return;
    }
    try {
      final ref = FirebaseFirestore.instanceFor(app: EvaluationFirebase.app).collection(EvaluationFirebase.collectionPath('users')).doc(user.uid);
      DocumentSnapshot<Map<String, dynamic>> doc;
      try {
        doc = await ref.get().timeout(const Duration(seconds: 6));
      } catch (_) {
        doc = await ref
            .get(const GetOptions(source: Source.cache))
            .timeout(const Duration(seconds: 3));
        if (!doc.exists) rethrow;
      }
      if (!mounted || FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != user.uid) {
        return;
      }
      final data = doc.data() ?? {};
      final contact = data['emergency_contact'];
      final name = contact is Map
          ? (contact['name'] ?? '').toString().trim()
          : '';
      final phone = contact is Map
          ? (contact['phone'] ?? '').toString().trim()
          : '';
      final email = SosEmailContactService.normalize(
        contact is Map ? (contact['email'] ?? '').toString() : '',
      );
      final valid = name.isNotEmpty && _isValidPhone(phone);
      final ownName = (data['fullName'] ?? user.email ?? 'SafeCity user')
          .toString()
          .trim();
      setState(() {
        _contactOwnerUid = user.uid;
        _contactCached =
            doc.metadata.isFromCache || doc.metadata.hasPendingWrites;
        _senderName = ownName.isEmpty ? 'SafeCity user' : ownName;
        emergencyContactName = valid ? name : null;
        emergencyContactPhone = valid ? phone : null;
        emergencyContactEmail = valid ? email : null;
        isEditingContact = !valid;
        loadingContact = false;
      });
      if (widget.autoSend && !_autoSent) {
        _autoSent = true;
        if (valid && !doc.metadata.hasPendingWrites &&
            (widget.autoSendAllowed?.call() ?? true)) {
          await _sendSOS(automatic: true);
        } else {
          _snack(
            'Automatic SOS not sent. Confirm your emergency contact and tap SOS.',
          );
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          loadingContact = false;
          _contactError = true;
        });
      }
      _snack('Could not load emergency contact. Retry or use a helpline.');
    }
  }

  bool _isValidPhone(String phone) =>
      ProfileValidation.phone(phone, required: true) == null;

  Future<void> _saveEmergencyContact() async {
    if (_savingContact || isSendingSOS || openingChat) return;
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (uid == null) return;
    final name = nameController.text.trim();
    final phone = phoneController.text.trim();
    // Keep a previously approved address only for the unchanged primary contact.
    final email = name == emergencyContactName && phone == emergencyContactPhone
        ? emergencyContactEmail
        : null;
    final error =
        ProfileValidation.name(name) ??
        ProfileValidation.phone(phone, required: true);
    if (error != null) {
      _snack(error);
      return;
    }
    setState(() => _savingContact = true);
    try {
      await FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
          .collection(EvaluationFirebase.collectionPath('users'))
          .doc(uid)
          .set({
            'emergency_contact': {
              'name': name,
              'phone': phone,
              'email': email ?? '',
            },
          }, SetOptions(merge: true))
          .timeout(const Duration(seconds: 12));
      if (!mounted || FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) return;
      FocusScope.of(context).unfocus();
      setState(() {
        _contactOwnerUid = uid;
        _contactCached = false;
        emergencyContactName = name;
        emergencyContactPhone = phone;
        emergencyContactEmail = email;
        isEditingContact = false;
      });
      _snack('Emergency contact saved');
    } catch (_) {
      _snack('Contact save not confirmed. Reload before trying again.');
    } finally {
      if (mounted) setState(() => _savingContact = false);
    }
  }

  Future<Position?> _freshPosition({int seconds = 12}) async {
    final pending = _positionRequest;
    if (pending != null) return pending;
    final request = _requestPosition(seconds);
    _positionRequest = request;
    try {
      return await request;
    } finally {
      if (identical(_positionRequest, request)) _positionRequest = null;
    }
  }

  Future<Position?> _requestPosition(int seconds) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: seconds),
        ),
      );
      return SosPolicy.validCoordinates(p.latitude, p.longitude) &&
              SosPolicy.freshFix(p.timestamp, DateTime.now())
          ? p
          : null;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------
  // Position + nearest places
  // ---------------------------------------------------------------
  Future<void> _loadPositionAndPlaces() async {
    if (!mounted) return;
    setState(() {
      loadingPlaces = true;
      _placesError = false;
    });
    try {
      final p = await _freshPosition();
      if (!mounted) return;
      if (p == null) {
        setState(() => _placesError = true);
        return;
      }
      currentPosition = p;
      Future<List<dynamic>> load(String type) async {
        try {
          return await placesService
              .nearbyPlaces(
                latitude: p.latitude,
                longitude: p.longitude,
                type: type,
              )
              .timeout(const Duration(seconds: 40));
        } catch (_) {
          return [];
        }
      }

      final results = await Future.wait([
        load('police'),
        load('hospital'),
        load('fire_station'),
      ]);
      if (!mounted) return;
      setState(() {
        nearestPolice = _nearest(results[0]);
        nearestHospital = _nearest(results[1]);
        nearestFire = _nearest(results[2]);
        _placesError = results.every((r) => r.isEmpty);
      });
    } finally {
      if (mounted) setState(() => loadingPlaces = false);
    }
  }

  Map<String, dynamic>? _nearest(List<dynamic> places) {
    if (currentPosition == null || places.isEmpty) return null;
    Map<String, dynamic>? nearest;
    double best = double.infinity;
    for (final place in places) {
      if (place is! Map<String, dynamic>) continue;
      final geometry = place['geometry'];
      if (geometry is! Map) continue;
      final loc = geometry['location'];
      if (loc is! Map || !SosPolicy.validCoordinates(loc['lat'], loc['lng'])) {
        continue;
      }
      final d = _distanceTo(place);
      if (d < best) {
        best = d;
        nearest = place;
      }
    }
    return nearest;
  }

  double _distanceTo(Map<String, dynamic> place) {
    final lat = (place["geometry"]["location"]["lat"] as num).toDouble();
    final lng = (place["geometry"]["location"]["lng"] as num).toDouble();
    return Geolocator.distanceBetween(
      currentPosition!.latitude,
      currentPosition!.longitude,
      lat,
      lng,
    );
  }

  String _distanceText(Map<String, dynamic> place) {
    if (currentPosition == null) return "";
    final d = _distanceTo(place);
    return d < 1000
        ? "${d.toStringAsFixed(0)} m away"
        : "${(d / 1000).toStringAsFixed(1)} km away";
  }

  // Station number from Google if available, otherwise national helpline.
  Future<void> _callPlace(
    Map<String, dynamic>? place,
    _Helpline fallback,
  ) async {
    String? phone;
    if (place != null && place["place_id"] != null) {
      try {
        final details = await placesService
            .getPlaceDetails(place["place_id"].toString())
            .timeout(const Duration(seconds: 8));
        phone =
            details?["formatted_phone_number"] ??
            details?["international_phone_number"];
      } catch (_) {}
    }
    if (!mounted) return;
    if (phone == null || phone.toString().trim().isEmpty) {
      _snack(
        "Station number not listed — calling ${fallback.label} "
        "helpline ${fallback.number}",
      );
      await _dial(
        fallback.number,
        label: "${fallback.label} (${fallback.number})",
      );
    } else {
      await _dial(phone.toString(), label: place?["name"]?.toString());
    }
  }

  void _openOnMap(Map<String, dynamic> place) {
    final lat = (place["geometry"]["location"]["lat"] as num).toDouble();
    final lng = (place["geometry"]["location"]["lng"] as num).toDouble();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MapScreen(
          focusLat: lat,
          focusLng: lng,
          focusTitle: place["name"] ?? "Nearest location",
          focusSnippet: place["vicinity"] ?? "",
          routeToFocus: true, // show the route straight away
        ),
      ),
    );
  }

  // Share sheet (WhatsApp, SMS, Gmail...) with a Google Maps link.
  Future<void> _shareMyLocation() async {
    final p = await _freshPosition(seconds: 10);
    if (!mounted) return;
    if (p == null) {
      _snack('Location unavailable. Check GPS and permission.');
      return;
    }
    await ShareService.shareText(
      context,
      ShareService.locationMessage(p.latitude, p.longitude),
      title: 'Share your current location via',
    );
  }

  // ---------------------------------------------------------------
  // SOS — SDD Function 9
  // ---------------------------------------------------------------
  Future<void> _sendSOS({bool automatic = false}) async {
    bool permitted() => !automatic || (widget.autoSendAllowed?.call() ?? true);
    if (!permitted()) {
      _snack('Automatic SOS cancelled. Tap SOS if you still need help.');
      return;
    }
    if (_dispatchInProgress ||
        isSendingSOS ||
        _savingContact ||
        openingChat ||
        loadingContact) {
      return;
    }
    final phone = emergencyContactPhone;
    final name = emergencyContactName;
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (phone == null ||
        !_isValidPhone(phone) ||
        uid == null ||
        _contactOwnerUid != uid ||
        _contactError) {
      _snack('Save or reload your emergency contact first.');
      return;
    }
    if (isEditingContact) {
      _snack('Save or cancel contact editing first.');
      return;
    }
    final reason = _reason();
    final sender = _senderName;
    _dispatchInProgress = true;
    setState(() => isSendingSOS = true);
    const smsOpened = false;
    bool stored = false;
    String? chatId;
    bool trackingStarted = false;
    try {
      final p = await _freshPosition(seconds: 12);
      if (!mounted || !permitted()) {
        if (mounted) _snack('Automatic SOS cancelled. Tap SOS if you still need help.');
        return;
      }
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) return;
      final text = p == null
          ? SmsService.sosWithoutLocation(sender, reason)
          : SmsService.sosText(sender, reason, p.latitude, p.longitude);
      // Start native SMS independently. Never wait for SMS permission or the
      // messaging composer before creating the internet SOS.
      smsAutoSent = false;
      final smsRequest = SmsService.send(
        phone,
        text,
      ).timeout(const Duration(seconds: 25), onTimeout: () => false);
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == uid) {
        String? alertId;
        try {
          final ref = FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
              .collection(EvaluationFirebase.collectionPath('sos_alerts_v2'))
              .doc();
          await ref
              .set({
                'alertId': ref.id,
                'userId': uid,
                'latitude': p?.latitude,
                'longitude': p?.longitude,
                'contactName': name,
                'contactPhone': phone,
                'timestamp': FieldValue.serverTimestamp(),
              })
              .timeout(const Duration(seconds: 8));
          alertId = ref.id;
          stored = true;
        } catch (_) {
          // A timed-out write may still complete. Do not automatically retry.
        }
        if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == uid) {
          try {
            chatId = await SosChatService.startChat(
              latitude: p?.latitude,
              longitude: p?.longitude,
              contactName: name,
              contactPhone: phone,
              contactEmail: emergencyContactEmail,
              alertId: alertId,
              reason: reason,
              resendAlert: true,
            ).timeout(const Duration(seconds: 35));
          } catch (_) {
            // SMS is independent of in-app chat.
          }
        }
      }
      smsAutoSent = await smsRequest;
      if (smsAutoSent &&
          chatId != null &&
          FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == uid &&
          SosPolicy.sharingAllowed) {
        SmsService.startLocationUpdates(
          chatId: chatId,
          phone: phone,
          name: sender,
        );
        trackingStarted = true;
      }
      if (!mounted || FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) return;
      final chatStatus = await _chatRecipientStatus(chatId, uid);
      if (!mounted || FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) return;
      await _showConfirmation(
        chatStatus: chatStatus,
        phone: phone,
        name: name,
        hasLocation: p != null,
        stored: stored,
        smsOpened: smsOpened,
        smsBody: text,
        trackingStarted: trackingStarted,
        chatId: chatId,
      );
    } catch (_) {
      _snack(
        'SOS workflow could not be completed. Check your messages or call your contact.',
      );
    } finally {
      _dispatchInProgress = false;
      if (mounted) setState(() => isSendingSOS = false);
    }
  }

  // Read confirmed participants rather than equating an existing chat with
  // an emergency contact having received the alert.
  Future<String> _chatRecipientStatus(String? chatId, String uid) async {
    if (chatId == null) return 'Emergency chat not confirmed.';
    try {
      final snap = await FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
          .collection(EvaluationFirebase.collectionPath('sos_chats_v2'))
          .doc(chatId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 4));
      final data = snap.data();
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid ||
          data == null ||
          data['ownerId'] != uid ||
          data['active'] != true ||
          snap.metadata.hasPendingWrites) {
        return 'Emergency chat status not confirmed.';
      }
      final contact = data['contactUid'];
      final participants = data['participants'];
      if (contact == null &&
          participants is List &&
          participants.length == 1 &&
          participants.first == uid) {
        return 'SMS-only contact for now. Online recipient not confirmed. '
            'Use Send SMS or call. For new online emergency messages, use SOS to multiple contacts in SafeCity Connect.';
      }
      if (contact is! String ||
          participants is! List ||
          participants.length != 2 ||
          participants[0] != uid ||
          participants[1] != contact ||
          contact == uid) {
        return 'Emergency chat recipient not confirmed.';
      }
      final approved = await SosContactPermissionService.isApproved(
        recipientUid: contact,
        ownerUid: uid,
        phoneMode: data['contactMode'] == 'phone',
        phone: data['contactPhone'] as String?,
      ).timeout(const Duration(seconds: 4));
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid || !approved) {
        return 'Emergency contact approval not confirmed. Use SMS or call.';
      }
      return 'Online contact linked to chat. Notification delivery is not confirmed.';
    } catch (_) {
      return 'Chat exists, but recipient access could not be confirmed. Use SMS or call.';
    }
  }

  Future<void> _showConfirmation({
    required String chatStatus,
    required String phone,
    required String? name,
    required bool hasLocation,
    required bool stored,
    required bool smsOpened,
    required String smsBody,
    required bool trackingStarted,
    required String? chatId,
  }) async {
    final theme = _theme;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Theme(
        data: theme,
        child: AlertDialog(
          title: const Text('SOS status'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name ?? phone,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Text(
                  SosPolicy.smsStatus(
                    accepted: smsAutoSent,
                    composerOpened: smsOpened,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  hasLocation
                      ? 'Current GPS location included in the SOS text.'
                      : 'GPS unavailable. SOS text contains no coordinates.',
                ),
                if (_contactCached)
                  const Text(
                    'Contact came from cached data; verify the saved number when connected.',
                  ),
                const SizedBox(height: 8),
                Text(
                  stored
                      ? 'Alert record saved.'
                      : 'Alert record not confirmed.',
                ),
                Text(chatStatus),
                const SizedBox(height: 8),
                Text(
                  trackingStarted
                      ? 'Periodic SMS updates requested, subject to active chat, sharing settings and app availability.'
                      : 'Periodic SMS updates not started.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'If you need immediate assistance, call your contact or emergency services.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                Navigator.pop(dialogContext);
                final opened = await _openSms(phone, smsBody);
                if (!opened) _snack('Could not open messaging app.');
              },
              child: const Text('Send SMS'),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _dial(phone, label: name);
              },
              child: const Text('Call contact'),
            ),
            if (chatId != null)
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  _goToChat(chatId);
                },
                child: const Text('Open SOS session'),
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

  // ---------------------------------------------------------------
  // Emergency live chat (in-app)
  // ---------------------------------------------------------------
  void _goToChat(String chatId) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SosChatScreen(chatId: chatId)),
    );
  }

  Future<void> _openLiveChat() async {
    if (openingChat || isSendingSOS || _savingContact) return;
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (uid == null) return;
    setState(() => openingChat = true);
    try {
      final id = await SosChatService.activeChatId().timeout(
        const Duration(seconds: 12),
      );
      if (!mounted || FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) return;
      if (id == null) {
        _snack(
          'No active previous SOS session. Use SafeCity Connect for new chats.',
        );
        return;
      }
      _goToChat(id);
    } catch (_) {
      _snack('Could not confirm existing SOS session.');
    } finally {
      if (mounted) setState(() => openingChat = false);
    }
  }

  Widget _panel(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _colors.surface.withValues(alpha: .76),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _colors.outline),
    ),
    child: child,
  );

  Widget _heading(String title, String detail) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 22, 2, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: _colors.onSurface,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          detail,
          style: TextStyle(fontSize: 12, color: _colors.onSurfaceVariant),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final busy = isSendingSOS || openingChat || _savingContact;
    return Theme(
      data: _theme,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          // Phase 45 polish: adaptive emergency header
          backgroundColor: _colors.surface,
          foregroundColor: _colors.onSurface,
          surfaceTintColor: Colors.transparent,
          systemOverlayStyle: _dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          title: Text(
            'Emergency SOS',
            style: TextStyle(
              color: _colors.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
          actions: [
            IconButton(
              tooltip: _dark ? 'Light mode' : 'Dark mode',
              icon: Icon(
                _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
              onPressed: () => AppAppearance.toggle(context),
            ),
          ],
        ),
        body: PakistanMapBackdrop(
          child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              _panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Get help quickly',
                      style: TextStyle(
                        color: _colors.onSurface,
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Send SOS to your primary contact or use SafeCity Connect to alert multiple linked contacts.',
                      style: TextStyle(
                        color: _colors.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xffB91C1C),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 58),
                        ),
                        onPressed:
                            busy ||
                                loadingContact ||
                                _contactError ||
                                emergencyContactPhone == null ||
                                isEditingContact
                            ? null
                            : _sendSOS,
                        icon: isSendingSOS
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sos),
                        label: Text(
                          isSendingSOS ? 'Sending SOS...' : 'SEND SOS',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'For immediate danger, call emergency services. SMS delivery is not guaranteed.',
                      style: TextStyle(
                        color: _colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              _heading(
                'Primary SOS contact',
                'Used for SMS, calls and automatic accident SOS',
              ),
              _contactCard(),
              _heading(
                'Emergency details',
                'Optional — do not delay an urgent SOS',
              ),
              _panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LabeledChoice(
                      label: 'Emergency type (optional)',
                      value: _emergencyType ?? '',
                      options: {
                        '': 'Not specified',
                        for (final type in _emergencyTypes) type: type,
                      },
                      onChanged: busy
                          ? null
                          : (value) => setState(
                              () =>
                                  _emergencyType = value.isEmpty ? null : value,
                            ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteController,
                      enabled: !busy,
                      maxLength: 100,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Optional note',
                        hintText: 'Describe what happened',
                      ),
                    ),
                    Text(
                      SosPolicy.sharingAllowed
                          ? 'Ongoing location updates enabled in Settings.'
                          : 'Ongoing location sharing off. An SOS still includes a one-time location if available.',
                      style: TextStyle(
                        fontSize: 12,
                        color: _colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _panel(
                Column(
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.campaign_outlined,
                        color: _colors.error,
                      ),
                      title: const Text(
                        'SOS to multiple contacts',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Select saved contacts and send a private emergency message',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const ConnectEmergencyScreen(),
                              ),
                            ),
                    ),
                    const Divider(),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.chat_bubble_outline,
                        color: _colors.primary,
                      ),
                      title: const Text(
                        'Live Chat — SafeCity Connect',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Saved contacts, QR linking and private messages',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ConnectScreen(),
                              ),
                            ),
                    ),
                    const Divider(),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.sms_outlined, color: _colors.primary),
                      title: const Text('Send SMS'),
                      subtitle: const Text(
                        'Works with contacts who do not have SafeCity',
                      ),
                      onTap:
                          busy ||
                              emergencyContactPhone == null ||
                              isEditingContact ||
                              _contactOwnerUid !=
                                  FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid
                          ? null
                          : () async {
                              final phone = emergencyContactPhone;
                              if (phone != null && !await _openSms(phone, '')) {
                                _snack('Could not open messaging app.');
                              }
                            },
                    ),
                    const Divider(),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.share_location,
                        color: _colors.primary,
                      ),
                      title: const Text('Share current location'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : _shareMyLocation,
                    ),
                    const Divider(),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.history,
                        color: _colors.onSurfaceVariant,
                      ),
                      title: const Text('Previous SOS access'),
                      subtitle: const Text('Existing sessions and permissions'),
                      children: [
                        ListTile(
                          title: const Text('Resume existing SOS session'),
                          subtitle: const Text('View or end an active session'),
                          onTap: busy ? null : _openLiveChat,
                        ),
                        ListTile(
                          title: const Text('Revoke previous permissions'),
                          onTap: busy
                              ? null
                              : () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        const _PreviousSosPermissionsScreen(),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _heading('Emergency helplines', 'Existing Pakistan helplines'),
              LayoutBuilder(
                builder: (context, constraints) {
                  final two =
                      constraints.maxWidth >= 340 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 16;
                  final width = two
                      ? (constraints.maxWidth - 8) / 2
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final h in _helplines)
                        SizedBox(width: width, child: _helplineButton(h)),
                    ],
                  );
                },
              ),
              _heading(
                'Nearby help',
                'Police, hospitals and fire stations from map search',
              ),
              const GeoapifyAttribution(),
              if (loadingPlaces)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: CircularProgressIndicator(),
                  ),
                )
              else ...[
                if (_placesError)
                  _panel(
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Nearby results unavailable. Check location or connection.',
                          ),
                        ),
                        TextButton(
                          onPressed: _loadPositionAndPlaces,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                _placeTile(
                  'Police station',
                  Icons.local_police,
                  nearestPolice,
                  _helplines[0],
                ),
                _placeTile(
                  'Hospital',
                  Icons.local_hospital,
                  nearestHospital,
                  _helplines[1],
                ),
                _placeTile(
                  'Fire station',
                  Icons.local_fire_department,
                  nearestFire,
                  _helplines[2],
                ),
                if (!_placesError)
                  TextButton.icon(
                    onPressed: _loadPositionAndPlaces,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh nearby help'),
                  ),
              ],
            ],
          ),
          ),
        ),
      ),
    );
  }

  Widget _contactCard() => _panel(
    loadingContact
        ? const Center(child: CircularProgressIndicator())
        : _contactError
        ? Row(
            children: [
              const Expanded(child: Text('Contact unavailable')),
              TextButton(
                onPressed: _loadEmergencyContact,
                child: const Text('Retry'),
              ),
            ],
          )
        : isEditingContact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameController,
                enabled: !_savingContact,
                decoration: const InputDecoration(
                  labelText: 'Contact name',
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneController,
                enabled: !_savingContact,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _savingContact ? null : _saveEmergencyContact,
                child: Text(_savingContact ? 'Saving...' : 'Save contact'),
              ),
              if (emergencyContactPhone != null)
                TextButton(
                  onPressed: _savingContact
                      ? null
                      : () => setState(() => isEditingContact = false),
                  child: const Text('Cancel'),
                ),
            ],
          )
        : Row(
            children: [
              CircleAvatar(
                backgroundColor: _colors.primaryContainer,
                child: Icon(
                  Icons.contact_phone_outlined,
                  color: _colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      emergencyContactName ?? 'Contact',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    Text(emergencyContactPhone ?? ''),
                    const Text('Primary SOS contact'),
                    if (_contactCached)
                      Text(
                        'Cached contact',
                        style: TextStyle(
                          fontSize: 11,
                          color: _colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Call contact',
                onPressed: () =>
                    _dial(emergencyContactPhone!, label: emergencyContactName),
                icon: Icon(Icons.call, color: _colors.primary),
              ),
              IconButton(
                tooltip: 'Edit contact',
                onPressed: isSendingSOS || openingChat
                    ? null
                    : () {
                        nameController.text = emergencyContactName ?? '';
                        phoneController.text = emergencyContactPhone ?? '';
                        setState(() => isEditingContact = true);
                      },
                icon: const Icon(Icons.edit_outlined),
              ),
            ],
          ),
  );

  Widget _helplineButton(_Helpline h) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => _dial(h.number, label: '${h.label} helpline'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(h.icon, color: _dark ? h.color : _colors.primary, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(h.label),
                  Text(
                    h.number,
                    style: TextStyle(
                      color: _colors.onSurface,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.call_outlined, color: _colors.primary, size: 18),
          ],
        ),
      ),
    ),
  );

  Widget _placeTile(
    String type,
    IconData icon,
    Map<String, dynamic>? place,
    _Helpline fallback,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: _panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: _dark ? fallback.color : _colors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      type,
                      style: TextStyle(
                        fontSize: 12,
                        color: _colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      (place?['name'] ?? 'No result available').toString(),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      place == null
                          ? 'Helpline ${fallback.number}'
                          : _distanceText(place),
                      style: TextStyle(
                        fontSize: 12,
                        color: _colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: () => _callPlace(place, fallback),
                icon: const Icon(Icons.call_outlined),
                label: Text(
                  place == null
                      ? 'Call helpline ${fallback.number}'
                      : 'Call nearby help',
                ),
              ),
              if (place != null)
                TextButton.icon(
                  onPressed: () => _openOnMap(place),
                  icon: const Icon(Icons.directions_outlined),
                  label: const Text('Directions'),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

// Existing grants remain revocable. New connections are made in Connect.
class _PreviousSosPermissionsScreen extends StatefulWidget {
  const _PreviousSosPermissionsScreen();

  @override
  State<_PreviousSosPermissionsScreen> createState() =>
      _PreviousSosPermissionsScreenState();
}

class _PreviousSosPermissionsScreenState
    extends State<_PreviousSosPermissionsScreen> {
  final _uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
  late final Stream<QuerySnapshot<Map<String, dynamic>>>? _inbox;

  @override
  void initState() {
    super.initState();
    final uid = _uid;
    _inbox = uid == null ? null : SosEmailContactService.inbox(uid);
  }

  bool _busy = false;
  bool get _sameUser =>
      _uid != null && FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == _uid;

  Future<void> _revoke(String owner, String email) async {
    if (_busy || !_sameUser) return;
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Revoke previous SOS access?'),
          content: Text(
            'Stop new legacy SOS updates from $email. Existing history and SafeCity Connect are not changed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Revoke'),
            ),
          ],
        ),
      );
      if (!mounted || !_sameUser || confirmed != true) return;
      await SosEmailContactService.decide(owner, false);
      if (!mounted || !_sameUser) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Previous permission revoked.')),
      );
    } catch (_) {
      if (mounted && _sameUser) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Revocation not confirmed. Check your connection.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(title: const Text('Previous SOS permissions')),
    body: !_sameUser
        ? const Center(child: Text('Sign in again.'))
        : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _inbox,
            builder: (context, snapshot) {
              if (!_sameUser) {
                return const Center(child: Text('Sign in again.'));
              }
              if (snapshot.hasError) {
                return const Center(child: Text('Permissions unavailable.'));
              }
              final data = snapshot.data;
              if (data == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (data.metadata.isFromCache || data.metadata.hasPendingWrites) {
                return const Center(
                  child: Text('Connect to confirm previous permissions.'),
                );
              }
              final docs = data.docs
                  .where((d) => d.data()['status'] != 'revoked')
                  .toList();
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'For new contacts, use SafeCity Connect. You can revoke earlier SOS permissions here.',
                  ),
                  if (docs.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: Text('No previous permissions to revoke.'),
                    ),
                  for (final doc in docs)
                    ListTile(
                      title: Text(
                        (doc.data()['ownerEmail'] ?? 'Previous contact')
                            .toString(),
                      ),
                      subtitle: Text((doc.data()['status'] ?? '').toString()),
                      trailing: TextButton(
                        onPressed: _busy
                            ? null
                            : () => _revoke(
                                doc.id,
                                (doc.data()['ownerEmail'] ?? 'this contact')
                                    .toString(),
                              ),
                        child: const Text('Revoke'),
                      ),
                    ),
                ],
              );
            },
          ),
  );
}
