import '../services/evaluation_firebase.dart';
import '../theme/app_appearance.dart';
// SafeCity - Emergency Live Chat screen
// Owner (person in danger) and their emergency contact chat in real time.
// The owner's live location is shown on the mini map and updated while the
// chat is open (if "Live location sharing" is ON in Settings).

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/phone_service.dart';
import '../services/settings_service.dart';
import '../services/sms_service.dart';
import '../services/sos_chat_service.dart';
import '../services/urgent_text.dart';
import '../services/sos_policy.dart';
import '../theme/app_theme.dart';
import '../services/sos_chat_presentation.dart';
import 'map_screen.dart';

class SosChatScreen extends StatefulWidget {
  final String chatId;
  const SosChatScreen({super.key, required this.chatId});

  @override
  State<SosChatScreen> createState() => _SosChatScreenState();
}

class _SosChatScreenState extends State<SosChatScreen> {
  final _textC = TextEditingController();
  final _uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
  StreamSubscription<Position>? _posSub;
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  bool _mapExpanded = false;
  ThemeData get _theme => _dark ? AppTheme.dark : AppTheme.light;
  ColorScheme get _colors => _theme.colorScheme;
  Color get _muted => _colors.onSurfaceVariant;
  Color get _line => _colors.outline;
  Color get _danger =>
      _dark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C);
  Color get _green => _dark ? const Color(0xFF86EFAC) : const Color(0xFF15803D);

  bool _sending = false;
  bool _isOwner = false;
  bool _serverConfirmed = false;
  bool _ending = false;
  bool _trackingPaused = false;
  bool _locationWriting = false;
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _chatStream;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _messageStream;
  StreamSubscription<User?>? _authSub;
  Timer? _ageTimer;
  int _lang = 0; // quick replies: 0 English, 1 Roman Urdu, 2 Urdu
  Map<String, dynamic> _chat = {}; // latest chat doc (contact phone etc.)

  @override
  void initState() {
    super.initState();
    _connectStreams();
    _ageTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    AppSettings.liveLocationSharing.addListener(_onSharingChanged);
    AppSettings.loadFailed.addListener(_onSharingChanged);
    _authSub = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges().listen((_) {
      _syncLiveLocation();
      if (mounted) setState(() {});
    });
  }

  void _connectStreams() {
    _chatStream = SosChatService.chat(widget.chatId).map((snap) {
      _chat = snap.data() ?? {};
      _isOwner = _uid != null && _chat['ownerId'] == _uid;
      _serverConfirmed =
          !snap.metadata.isFromCache && !snap.metadata.hasPendingWrites;
      _syncLiveLocation();
      return snap;
    });
    _messageStream = SosChatService.messages(widget.chatId);
  }

  void _retry() {
    _stopLiveLocation();
    setState(() {
      _serverConfirmed = false;
      _chat = {};
      _connectStreams();
    });
  }

  @override
  void dispose() {
    AppSettings.liveLocationSharing.removeListener(_onSharingChanged);
    AppSettings.loadFailed.removeListener(_onSharingChanged);
    _authSub?.cancel();
    _ageTimer?.cancel();
    _stopLiveLocation();
    _textC.dispose();
    super.dispose();
  }

  bool get _activeParticipant =>
      _uid != null &&
      FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == _uid &&
      _chat['active'] == true &&
      _chat['participants'] is List &&
      (_chat['participants'] as List).contains(_uid);
  bool get _canTrack =>
      !_trackingPaused &&
      !_endedConfirmed &&
      SosPolicy.mayTrack(
        sharing: SosPolicy.sharingAllowed,
        authenticated: _activeParticipant,
        active: _chat['active'] == true,
        owner: _isOwner,
        serverConfirmed: _serverConfirmed,
      );

  void _onSharingChanged() {
    _syncLiveLocation();
    if (mounted) setState(() {});
  }

  void _stopLiveLocation() {
    _posSub?.cancel();
    _posSub = null;
  }

  void _syncLiveLocation() {
    if (!mounted || !_canTrack) {
      _stopLiveLocation();
      return;
    }
    if (_posSub != null) {
      return;
    }
    _posSub =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 15,
          ),
        ).listen(
          (p) async {
            if (!_canTrack ||
                _locationWriting ||
                !SosPolicy.freshFix(p.timestamp, DateTime.now())) {
              return;
            }
            _locationWriting = true;
            try {
              await SosChatService.updateLocation(
                widget.chatId,
                p.latitude,
                p.longitude,
                automatic: true,
              );
            } catch (_) {
              /* No automatic write if active chat cannot be confirmed. */
            } finally {
              _locationWriting = false;
            }
          },
          onError: (Object _) {
            _stopLiveLocation();
            if (mounted) setState(() {});
          },
        );
  }

  Future<void> _send(String text, {String type = "text"}) async {
    final t = text.trim();
    if (_chat['contactUid'] is! String) {
      _snack('Online recipient unavailable. Use Send SMS or call.');
      return;
    }
    if (t.isEmpty ||
        _sending ||
        _ending ||
        _endedConfirmed ||
        !_activeParticipant) {
      return;
    }
    if (!_serverConfirmed) {
      _snack('Connection not confirmed. Try again when online.');
      return;
    }
    final draft = _textC.text;
    setState(() => _sending = true);
    try {
      // Messages from the person in danger are checked for urgent words
      // (English / Roman Urdu / Urdu) and highlighted for the contact.
      final urgent = type == "text" && _isOwner && UrgentText.isUrgent(t);
      await SosChatService.sendMessage(
        widget.chatId,
        text: t,
        type: type,
        urgent: urgent,
      );
      if (!mounted) {
        return;
      }
      if (SosChatPresentation.shouldClearDraft(draft, t, _textC.text)) {
        _textC.clear();
      }
      // Internet chat never submits a carrier SMS.
    } catch (_) {
      _snack("Message not confirmed. Check connection before retrying.");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendLocation() async {
    if (_chat['contactUid'] is! String ||
        !_activeParticipant ||
        _sending ||
        _ending ||
        _endedConfirmed) {
      return;
    }
    if (!_serverConfirmed) {
      _snack('Connection not confirmed. Try again when online.');
      return;
    }
    setState(() => _sending = true);
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted ||
          !_activeParticipant ||
          _ending ||
          _endedConfirmed ||
          !_serverConfirmed) {
        return;
      }
      if (!SosPolicy.freshFix(p.timestamp, DateTime.now())) {
        _snack("Location fix is stale. Try again.");
        return;
      }
      await SosChatService.sendMessage(
        widget.chatId,
        text: "📍 My current location",
        type: "location",
        latitude: p.latitude,
        longitude: p.longitude,
      );
      if (_isOwner) {
        // The location message was already saved. A failed map refresh must
        // not imply that the message itself failed.
        try {
          await SosChatService.updateLocation(
            widget.chatId,
            p.latitude,
            p.longitude,
          );
        } catch (_) {
          _snack('Location message saved; map update not confirmed.');
        }
      }
      // Location messages are also internet-only; SMS is explicit.
    } catch (e) {
      _snack("Location could not be shared or confirmed.");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _endSos() async {
    if (!_isOwner ||
        !_activeParticipant ||
        _ending ||
        _sending ||
        _endedConfirmed) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Theme(
        data: _theme,
        child: AlertDialog(
          title: const Text("End SOS?"),
          content: const Text(
            "End this emergency chat and stop automatic sharing. We will attempt a safety SMS; delivery is not guaranteed.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text("I'm safe"),
            ),
          ],
        ),
      ),
    );
    if (ok != true ||
        !mounted ||
        !_activeParticipant ||
        !_isOwner ||
        _ending ||
        _sending) {
      return;
    }
    setState(() {
      _ending = true;
      _trackingPaused = true;
    });
    _stopLiveLocation();
    SmsService.stopLocationUpdates();
    final phone = (_chat['contactPhone'] ?? '').toString();
    final name = (_chat['ownerName'] ?? 'Your contact').toString();
    try {
      await SosChatService.endChat(widget.chatId);
      if (mounted) setState(() => _endedConfirmed = true);
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != _uid) {
        return;
      }
      final accepted = await SmsService.sendSafe(phone, name);
      _snack(
        accepted
            ? 'SOS ended. SMS request accepted; delivery unconfirmed.'
            : 'SOS ended. Safety SMS not confirmed; call your contact.',
      );
      // Keep the screen open so the server-confirmed ended state is visible.
    } catch (_) {
      _snack(
        'Could not confirm SOS ended. Automatic sharing stopped here. Retry when connected.',
      );
    } finally {
      if (mounted) setState(() => _ending = false);
    }
  }

  /// Separate, explicit SMS action. The carrier composer requires the user
  /// to press Send and works without the application's SEND_SMS permission.
  Future<void> _composeSms() async {
    if (!_activeParticipant || _ending || _endedConfirmed) return;
    final phone = (_chat[_isOwner ? 'contactPhone' : 'ownerPhone'] ?? '')
        .toString()
        .replaceAll(RegExp(r'[^0-9+]'), '');
    if (phone.isEmpty) {
      _snack('Contact phone unavailable.');
      return;
    }
    final body = _textC.text.trim();
    try {
      final opened = await launchUrl(
        Uri.parse('sms:$phone?body=${Uri.encodeComponent(body)}'),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) _snack('Messaging app unavailable.');
    } catch (_) {
      _snack('Could not open messaging app.');
    }
  }

  void _snack(String m) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  void _openOnMap(double lat, double lng, String title) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MapScreen(
          focusLat: lat,
          focusLng: lng,
          focusTitle: title,
          focusSnippet: "Shared in emergency chat",
        ),
      ),
    );
  }

  bool get _canSend =>
      _chat['contactUid'] is String &&
      _activeParticipant &&
      _serverConfirmed &&
      !_sending &&
      !_ending &&
      !_endedConfirmed;
  bool _endedConfirmed = false;

  String _age(Object? timestamp) => SosChatPresentation.locationAge(
    timestamp is Timestamp ? timestamp.toDate() : null,
    DateTime.now(),
  );

  String _time(Object? timestamp) {
    if (timestamp is! Timestamp) {
      return 'Time pending';
    }
    return MaterialLocalizations.of(
      context,
    ).formatTimeOfDay(TimeOfDay.fromDateTime(timestamp.toDate().toLocal()));
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: _theme,
    child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _chatStream,
      builder: (context, snap) {
        if (snap.hasError ||
            snap.connectionState == ConnectionState.waiting ||
            snap.data?.exists != true) {
          _serverConfirmed = false;
          _stopLiveLocation();
          return _unavailable(
            snap.connectionState == ConnectionState.waiting && !snap.hasError,
          );
        }
        final c = snap.data!.data() ?? {};
        if (_uid == null ||
            FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != _uid ||
            c['participants'] is! List ||
            !(c['participants'] as List).contains(_uid)) {
          _stopLiveLocation();
          return _unavailable(false, accessDenied: true);
        }
        final active = c['active'] == true && !_endedConfirmed;
        final owner = c['ownerId'] == _uid;
        final name =
            (c[owner ? 'contactName' : 'ownerName'] ??
                    (owner ? 'Emergency contact' : 'SafeCity user'))
                .toString();
        final phone = (c[owner ? 'contactPhone' : 'ownerPhone'] ?? '')
            .toString();
        final point = SosChatPresentation.coordinates(
          c['latitude'],
          c['longitude'],
        );
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: _dark
                ? const Color(0xFF1E293B)
                : const Color(0xFF0F172A),
            titleSpacing: 0,
            title: Row(
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: active
                      ? const Color(0xFFB91C1C)
                      : const Color(0xFF475569),
                  child: Icon(
                    active ? Icons.sos : Icons.shield_outlined,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        active
                            ? (_serverConfirmed
                                  ? 'Emergency chat'
                                  : 'Status unconfirmed')
                            : 'SOS ended',
                        style: TextStyle(
                          color: active
                              ? const Color(0xFFFECACA)
                              : const Color(0xFFBBF7D0),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              if (phone.isNotEmpty)
                IconButton(
                  tooltip: 'Call contact',
                  icon: const Icon(Icons.call_outlined),
                  onPressed: () =>
                      PhoneService.call(context, phone, label: name),
                ),
              if (owner &&
                  active &&
                  (MediaQuery.viewInsetsOf(context).bottom > 0 ||
                      MediaQuery.sizeOf(context).height < 600))
                IconButton(
                  tooltip: "I'm safe",
                  icon: const Icon(
                    Icons.check_circle_outline,
                    color: Color(0xFF86EFAC),
                  ),
                  onPressed: _ending || _sending ? null : _endSos,
                ),
              IconButton(
                tooltip: _dark ? 'Light mode' : 'Dark mode',
                icon: Icon(
                  _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                ),
                onPressed: () => AppAppearance.toggle(context),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
                final compact = keyboard || constraints.maxHeight < 460;
                return Column(
                  children: [
                    if (constraints.maxHeight >= 260)
                      _statusBar(
                        active,
                        owner,
                        snap.data!.metadata.isFromCache,
                      ),
                    if (!compact &&
                        constraints.maxHeight >= 460 &&
                        point != null)
                      _locationCard(
                        c,
                        point.$1,
                        point.$2,
                        showMap: _mapExpanded && constraints.maxHeight >= 600,
                        canExpand: constraints.maxHeight >= 600,
                      ),
                    Expanded(child: _messageList()),
                    if (active && !_ending && constraints.maxHeight >= 260)
                      _quickReplies(owner),
                    if (active && !_ending)
                      _inputBar()
                    else if (_ending)
                      const LinearProgressIndicator()
                    else
                      _endedBar(),
                  ],
                );
              },
            ),
          ),
        );
      },
    ),
  );

  Widget _unavailable(bool loading, {bool accessDenied = false}) => Scaffold(

    backgroundColor: Colors.transparent,
    appBar: AppBar(title: const Text('Emergency chat')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const CircularProgressIndicator()
            else ...[
              Icon(Icons.chat_bubble_outline, color: _muted, size: 44),
              const SizedBox(height: 12),
              Text(
                accessDenied
                    ? 'Chat access unavailable'
                    : 'Emergency chat unavailable',
                style: _theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Check your account and connection. For urgent help, use the phone dialer.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _retry, child: const Text('Retry')),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _statusBar(bool active, bool owner, bool cached) {
    final tone = active ? _danger : _green;
    final detail = !active
        ? (cached ? 'Last known ended state' : 'Read-only conversation')
        : !_serverConfirmed
        ? 'Connection not confirmed · sending paused'
        : _chat['contactUid'] is! String
        ? 'SMS-only contact · use Send SMS or call'
        : owner && _trackingPaused
        ? 'Automatic sharing paused here'
        : owner && !SosPolicy.sharingAllowed
        ? 'Automatic sharing is off'
        : owner
        ? (_posSub != null
              ? 'Automatic sharing enabled · chat open'
              : 'Automatic sharing enabled · tracking unavailable')
        : 'Location updates depend on sender';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      decoration: BoxDecoration(
        color: _colors.surface,
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Row(
        children: [
          Icon(
            active ? Icons.warning_amber_rounded : Icons.check_circle_outline,
            color: tone,
            size: 21,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  active
                      ? (_serverConfirmed ? 'ACTIVE SOS' : 'LAST KNOWN ACTIVE')
                      : 'SOS ENDED',
                  style: TextStyle(
                    color: tone,
                    fontWeight: FontWeight.w800,
                    fontSize: 11,
                    letterSpacing: .7,
                  ),
                ),
                Text(detail, style: TextStyle(color: _muted, fontSize: 11)),
              ],
            ),
          ),
          if (owner && active)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: _green,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: _ending || _sending ? null : _endSos,
              icon: const Icon(Icons.check_circle_outline, size: 17),
              label: const Text("I'm safe"),
            ),
        ],
      ),
    );
  }

  Widget _locationCard(
    Map<String, dynamic> c,
    double lat,
    double lng, {
    required bool showMap,
    required bool canExpand,
  }) {
    final name = (c['ownerName'] ?? 'User').toString();
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 3),
      decoration: BoxDecoration(
        color: _colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
            child: Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  color: _colors.primary,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$name · last shared location',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _colors.onSurface,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _age(c['locationUpdatedAt']),
                        style: TextStyle(color: _muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Open location on map',
                  onPressed: () => _openOnMap(lat, lng, name),
                  icon: Icon(
                    Icons.open_in_new,
                    color: _colors.primary,
                    size: 20,
                  ),
                ),
                if (canExpand)
                  IconButton(
                    tooltip: showMap ? 'Collapse map' : 'Show map preview',
                    onPressed: () =>
                        setState(() => _mapExpanded = !_mapExpanded),
                    icon: Icon(
                      showMap ? Icons.expand_less : Icons.expand_more,
                      color: _muted,
                    ),
                  ),
              ],
            ),
          ),
          if (showMap)
            SizedBox(
              height: 140,
              child: _ChatMap(target: LatLng(lat, lng), name: name),
            ),
        ],
      ),
    );
  }

  Widget _messageList() => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: _messageStream,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Messages unavailable.'),
              TextButton(onPressed: _retry, child: const Text('Retry')),
            ],
          ),
        );
      }
      if (!snap.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final docs = snap.data!.docs;
      if (docs.isEmpty) {
        return Center(
          child: Text('No messages yet', style: TextStyle(color: _muted)),
        );
      }
      return Column(
        children: [
          if (snap.data!.metadata.isFromCache)
            Padding(
              padding: const EdgeInsets.all(4),
              child: Text(
                'Showing cached messages',
                style: TextStyle(color: _muted, fontSize: 11),
              ),
            ),
          Expanded(
            child: ListView.builder(
              reverse: true,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              itemCount: docs.length,
              itemBuilder: (_, i) {
                final m = docs[i].data();
                final timestamp = m['createdAt'];
                final previous = i + 1 < docs.length
                    ? docs[i + 1].data()['createdAt']
                    : null;
                final date = timestamp is Timestamp
                    ? timestamp.toDate().toLocal()
                    : null;
                final oldDate = previous is Timestamp
                    ? previous.toDate().toLocal()
                    : null;
                return Column(
                  children: [
                    if (date != null &&
                        !SosChatPresentation.sameDay(date, oldDate))
                      _systemPill(
                        MaterialLocalizations.of(
                          context,
                        ).formatMediumDate(date),
                      ),
                    _bubble(m, pending: docs[i].metadata.hasPendingWrites),
                  ],
                );
              },
            ),
          ),
        ],
      );
    },
  );

  Widget _systemPill(String text) => Center(
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: _colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 11),
      ),
    ),
  );

  Widget _bubble(Map<String, dynamic> m, {required bool pending}) {
    final type = (m['type'] ?? 'text').toString();
    final text = (m['text'] ?? '').toString();
    if (type == 'system') {
      return _systemPill(text);
    }
    final mine = m['senderId'] == _uid;
    final urgent = m['urgent'] == true || type == 'alert';
    final point = SosChatPresentation.coordinates(
      m['latitude'],
      m['longitude'],
    );
    final bg = urgent
        ? (_dark ? const Color(0xFF451A1A) : const Color(0xFFFEF2F2))
        : mine
        ? (_dark ? const Color(0xFF1E40AF) : const Color(0xFFDBEAFE))
        : _colors.surface;
    final fg = urgent
        ? (_dark ? const Color(0xFFFEE2E2) : const Color(0xFF7F1D1D))
        : mine && _dark
        ? Colors.white
        : _colors.onSurface;
    final sub = fg.withValues(alpha: .78);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .82,
        ),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 7),
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(
            color: urgent
                ? _danger.withValues(alpha: .45)
                : _line.withValues(alpha: .6),
          ),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(mine ? 16 : 4),
            bottomRight: Radius.circular(mine ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!mine)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  (m['senderName'] ?? 'Contact').toString(),
                  style: TextStyle(
                    color: sub,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                ),
              ),
            if (urgent)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.warning_amber_rounded, size: 16, color: _danger),
                    const SizedBox(width: 5),
                    Text(
                      'URGENT',
                      style: TextStyle(
                        color: _danger,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: .6,
                      ),
                    ),
                  ],
                ),
              ),
            Text(
              text,
              textDirection: UrgentText.isRtl(text)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              style: TextStyle(color: fg, fontSize: 14, height: 1.4),
            ),
            if (point != null)
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: fg,
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => _openOnMap(
                  point.$1,
                  point.$2,
                  (m['senderName'] ?? 'Shared location').toString(),
                ),
                icon: const Icon(Icons.location_on_outlined, size: 17),
                label: const Text('Open shared location'),
              ),
            if (urgent && !mine)
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: _danger,
                  padding: EdgeInsets.zero,
                ),
                onPressed: () =>
                    PhoneService.call(context, '15', label: 'Police 15'),
                icon: const Icon(Icons.call_outlined, size: 16),
                label: const Text('Call Police 15'),
              ),
            const SizedBox(height: 3),
            Align(
              alignment: Alignment.centerRight,
              widthFactor: 1,
              child: Text(
                '${_time(m['createdAt'])}${pending ? ' · Pending' : ''}',
                style: TextStyle(color: sub, fontSize: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickReplies(bool owner) {
    final replies = SosChatPresentation.replies(owner: owner, language: _lang);
    return Container(
      color: _colors.surface,
      height: 52 * MediaQuery.textScalerOf(context).scale(14) / 14,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              avatar: Icon(Icons.translate, size: 16, color: _colors.primary),
              label: Text(const ['EN', 'Roman', 'اردو'][_lang]),
              onPressed: () => setState(() => _lang = (_lang + 1) % 3),
            ),
          ),
          for (final reply in replies)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                label: Text(reply, style: const TextStyle(fontSize: 12)),
                onPressed: _canSend ? () => _send(reply) : null,
              ),
            ),
        ],
      ),
    );
  }

  Widget _inputBar() => Material(
    color: _colors.surface,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Share current location once',
              onPressed: _canSend ? _sendLocation : null,
              icon: const Icon(Icons.my_location_outlined),
            ),
            Expanded(
              child: TextField(
                controller: _textC,
                enabled: !_ending,
                onChanged: (_) => setState(() {}),
                textDirection: UrgentText.isRtl(_textC.text)
                    ? TextDirection.rtl
                    : TextDirection.ltr,
                minLines: 1,
                maxLines: 2,
                textInputAction: TextInputAction.send,
                onSubmitted: _canSend ? _send : null,
                decoration: InputDecoration(
                  hintText: _chat['contactUid'] is String
                      ? 'Online message…'
                      : 'Type SMS…',
                  filled: true,
                  fillColor: _theme.scaffoldBackgroundColor,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide(color: _line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide(color: _line),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Send SMS (carrier messaging)',
              onPressed: _activeParticipant && !_ending ? _composeSms : null,
              icon: const Icon(Icons.sms_outlined),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              tooltip: 'Send message',
              style: IconButton.styleFrom(
                backgroundColor: _colors.primary,
                foregroundColor: _colors.onPrimary,
              ),
              onPressed: _canSend && _textC.text.trim().isNotEmpty
                  ? () => _send(_textC.text)
                  : null,
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 20),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _endedBar() => SafeArea(
    top: false,
    child: Container(
      width: double.infinity,
      color: _colors.surface,
      padding: const EdgeInsets.all(14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.lock_outline, color: _green, size: 17),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'SOS ended · chat is read-only',
              style: TextStyle(color: _green, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    ),
  );
}

// Owns only the visible map preview. When keyboard hides it, the map widget
// disposes its platform controller. Never animate a removed preview.
class _ChatMap extends StatefulWidget {
  const _ChatMap({required this.target, required this.name});
  final LatLng target;
  final String name;
  @override
  State<_ChatMap> createState() => _ChatMapState();
}

class _ChatMapState extends State<_ChatMap> {
  GoogleMapController? _controller;
  @override
  void didUpdateWidget(covariant _ChatMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target != widget.target) _move();
  }

  Future<void> _move() async {
    final controller = _controller;
    if (!mounted || controller == null) {
      return;
    }
    try {
      await controller.animateCamera(CameraUpdate.newLatLng(widget.target));
    } catch (_) {
      /* preview was removed */
    }
  }

  @override
  void dispose() {
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GoogleMap(
    initialCameraPosition: CameraPosition(target: widget.target, zoom: 15),
    markers: {
      Marker(
        markerId: const MarkerId('owner'),
        position: widget.target,
        infoWindow: InfoWindow(title: widget.name),
      ),
    },
    onMapCreated: (controller) {
      if (mounted) {
        _controller = controller;
        _move();
      }
    },
    zoomControlsEnabled: false,
    myLocationButtonEnabled: false,
    mapToolbarEnabled: false,
    scrollGesturesEnabled: false,
    zoomGesturesEnabled: false,
    rotateGesturesEnabled: false,
    tiltGesturesEnabled: false,
  );
}
