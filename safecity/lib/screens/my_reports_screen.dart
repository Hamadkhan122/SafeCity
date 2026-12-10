import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'incident_history_screen.dart';

class MyReportsScreen extends StatefulWidget {
  final bool initialDark;
  const MyReportsScreen({super.key, this.initialDark = false});

  @override
  State<MyReportsScreen> createState() => _MyReportsScreenState();

  static const Map<String, IconData> categoryIcons = {
    "Accident": Icons.car_crash,
    "Fire": Icons.local_fire_department,
    "Road Damage": Icons.construction,
    "Fight": Icons.front_hand,
    "Harassment": Icons.person_off,
  };

  static const Map<String, Color> categoryColors = {
    "Accident": Colors.redAccent,
    "Fire": Colors.orangeAccent,
    "Road Damage": Colors.brown,
    "Fight": Colors.deepOrange,
    "Harassment": Colors.pinkAccent,
  };

  static Color statusColor(String status) {
    switch (status) {
      case "Verified": // AIVE
      case "Resolved":
        return Colors.green;
      case "Partially Verified": // AIVE
        return Colors.orange;
      case "Suspicious": // AIVE
      case "Rejected":
        return Colors.red;
      case "In Progress":
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  static String formatTimestamp(Timestamp? ts) {
    if (ts == null) return "";
    final dt = ts.toDate();
    final diff = DateTime.now().difference(dt);

    if (diff.inMinutes < 1) return "Just now";
    if (diff.inMinutes < 60) return "${diff.inMinutes} min ago";
    if (diff.inHours < 24) return "${diff.inHours} hr ago";
    if (diff.inDays < 7) return "${diff.inDays} day(s) ago";

    const months = [
      "Jan",
      "Feb",
      "Mar",
      "Apr",
      "May",
      "Jun",
      "Jul",
      "Aug",
      "Sep",
      "Oct",
      "Nov",
      "Dec",
    ];
    return "${dt.day} ${months[dt.month - 1]} ${dt.year}";
  }
}

class _MyReportsScreenState extends State<MyReportsScreen> {
  late bool _dark;
  String _filter = 'All';
  String? _streamUid;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _reportsStream;
  late final Stream<User?> _authStream;

  static const _filters = [
    'All',
    'Verified',
    'Rejected',
    'Pending',
    'Resolved',
    'Other',
  ];
  Color get _surface =>
      _dark ? const Color(0xff0B1425) : const Color(0xffF3F6FB);
  Color get _card => _dark ? const Color(0xff142238) : Colors.white;
  Color get _ink => _dark ? const Color(0xffF1F5F9) : const Color(0xff081B35);
  Color get _muted => _dark ? const Color(0xffB1C2D8) : const Color(0xff52647B);
  Color get _line => _dark ? const Color(0xff34465E) : const Color(0xffE0E7F0);
  Color get _blue => _dark ? const Color(0xff93C5FD) : const Color(0xff2563EB);

  @override
  void initState() {
    super.initState();
    _dark = widget.initialDark;
    _authStream = FirebaseAuth.instance.authStateChanges();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _streamFor(String uid) {
    if (_reportsStream == null || _streamUid != uid) {
      _streamUid = uid;
      _filter = 'All';
      _reportsStream = FirebaseFirestore.instance
          .collection('reports')
          .where('userId', isEqualTo: uid)
          .orderBy('createdAt', descending: true)
          .snapshots(includeMetadataChanges: true);
    }
    return _reportsStream!;
  }

  String _status(Map<String, dynamic> data) {
    final raw = (data['status'] ?? 'Pending').toString();
    return raw == 'Suspicious' ? 'Rejected' : raw;
  }

  Color _statusColor(String status) => switch (status) {
    'Verified' ||
    'Resolved' => _dark ? const Color(0xff6EE7B7) : const Color(0xff047857),
    'Rejected' => _dark ? const Color(0xffFCA5A5) : const Color(0xffB91C1C),
    'Pending' || 'Partially Verified' =>
      _dark ? const Color(0xffFCD34D) : const Color(0xff92400E),
    'In Progress' => _blue,
    _ => _muted,
  };

  bool _matches(Map<String, dynamic> data) {
    final status = _status(data);
    return _filter == 'All' ||
        (_filter == 'Other' ? !_filters.contains(status) : status == _filter);
  }

  Widget _panel(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.all(16),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _line),
    ),
    child: child,
  );

  Widget _empty(
    IconData icon,
    String title,
    String message, {
    VoidCallback? retry,
  }) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: _blue.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(icon, color: _blue, size: 30),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            style: TextStyle(
              color: _ink,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 7),
          Text(
            message,
            style: TextStyle(color: _muted, fontSize: 13, height: 1.5),
            textAlign: TextAlign.center,
          ),
          if (retry != null) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _metric(String label, int value, Color color) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$value',
          style: TextStyle(
            color: color,
            fontSize: 25,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: const TextStyle(color: Color(0xffC7D7EC), fontSize: 11),
        ),
      ],
    ),
  );

  Widget _overview(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    bool cached,
  ) {
    final verified = docs.where((d) => _status(d.data()) == 'Verified').length;
    final rejected = docs.where((d) => _status(d.data()) == 'Rejected').length;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xff081B35),
        borderRadius: BorderRadius.circular(23),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.assignment_outlined,
                color: Color(0xff93C5FD),
                size: 21,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Your reporting activity',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            cached
                ? 'Showing saved data. Live updates may be unavailable.'
                : 'Track your reports and AI verification results.',
            style: const TextStyle(color: Color(0xffC7D7EC), fontSize: 12),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              _metric('Total reports', docs.length, Colors.white),
              _metric('Verified', verified, const Color(0xff6EE7B7)),
              _metric('Rejected', rejected, const Color(0xffFCA5A5)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filtersRow() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final filter in _filters)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(filter),
              selected: _filter == filter,
              showCheckmark: false,
              selectedColor: _blue.withValues(alpha: .14),
              backgroundColor: _card,
              side: BorderSide(color: _filter == filter ? _blue : _line),
              labelStyle: TextStyle(
                color: _filter == filter ? _blue : _muted,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
              onSelected: (_) => setState(() => _filter = filter),
            ),
          ),
      ],
    ),
  );

  Widget _reportCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final category = (data['category'] ?? 'Incident').toString();
    final status = _status(data);
    final description = (data['description'] ?? '').toString();
    final address = (data['address'] ?? '').toString();
    final reportId = (data['reportId'] ?? '').toString();
    final timestamp = data['createdAt'];
    final date = MyReportsScreen.formatTimestamp(
      timestamp is Timestamp ? timestamp : null,
    );
    final categoryColor =
        MyReportsScreen.categoryColors[category] ?? Colors.blueGrey;
    final accent = _dark
        ? Color.lerp(categoryColor, Colors.white, .35)!
        : categoryColor;
    final statusColor = _statusColor(status);
    return Material(
      color: _card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: _line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => IncidentDetailScreen(
              data: data,
              docId: doc.id,
              initialDark: _dark,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .13),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      MyReportsScreen.categoryIcons[category] ??
                          Icons.report_problem,
                      color: accent,
                      size: 23,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          category,
                          style: TextStyle(
                            color: _ink,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        if (reportId.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            reportId,
                            style: TextStyle(color: _muted, fontSize: 11),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          status,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 13),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _muted, fontSize: 13, height: 1.4),
                ),
              ],
              const SizedBox(height: 13),
              Divider(height: 1, color: _line),
              const SizedBox(height: 11),
              Row(
                children: [
                  if (address.isNotEmpty) ...[
                    Icon(Icons.location_on_outlined, color: _muted, size: 16),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _muted, fontSize: 11),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  if (date.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(date, style: TextStyle(color: _muted, fontSize: 11)),
                  ],
                  const SizedBox(width: 6),
                  Icon(Icons.chevron_right, size: 19, color: _blue),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reports(
    String uid,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    key: ValueKey(uid),
    stream: _streamFor(uid),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        debugPrint('My Reports query failed: ${snapshot.error.runtimeType}');
        return _empty(
          Icons.cloud_off_outlined,
          'Unable to load reports',
          'Check your connection and try again. If this continues, contact the project administrator.',
          retry: () => setState(() => _reportsStream = null),
        );
      }
      if (!snapshot.hasData) {
        return Center(child: CircularProgressIndicator(color: _blue));
      }
      final data = snapshot.data!;
      final docs = data.docs;
      final visible = docs.where((d) => _matches(d.data())).toList();
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        itemCount: visible.isEmpty ? 2 : visible.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _overview(docs, data.metadata.isFromCache),
                  const SizedBox(height: 17),
                  Text(
                    'Report history',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 7),
                  _filtersRow(),
                  const SizedBox(height: 6),
                  Text(
                    '${visible.length} of ${docs.length} reports',
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            );
          }
          if (visible.isEmpty) {
            return _panel(
              _empty(
                Icons.inbox_outlined,
                docs.isEmpty ? 'No reports yet' : 'No matching reports',
                docs.isEmpty
                    ? (data.metadata.isFromCache
                          ? 'No reports are available in the local cache.'
                          : 'Reports you submit will appear here.')
                    : 'Select another status to view more reports.',
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _reportCard(visible[index - 1]),
          );
        },
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData.from(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff2563EB),
        brightness: _dark ? Brightness.dark : Brightness.light,
      ),
    );
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: _surface,
        appBar: AppBar(
          backgroundColor: _card,
          foregroundColor: _ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          systemOverlayStyle: _dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'My Reports',
                style: TextStyle(
                  color: _ink,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'Your incident history',
                style: TextStyle(color: _muted, fontSize: 11),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: _dark ? 'Light mode' : 'Dark mode',
              onPressed: () => setState(() => _dark = !_dark),
              icon: Icon(
                _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: SafeArea(
          top: false,
          child: StreamBuilder<User?>(
            stream: _authStream,
            initialData: FirebaseAuth.instance.currentUser,
            builder: (context, snapshot) {
              final uid = snapshot.data?.uid;
              if (uid == null) {
                _reportsStream = null;
                _streamUid = null;
                return _empty(
                  Icons.lock_outline,
                  'Sign in required',
                  'Please log in to view your reports.',
                );
              }
              return _reports(uid);
            },
          ),
        ),
      ),
    );
  }
}
