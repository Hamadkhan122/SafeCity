// SafeCity - Community incident history and report details.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../services/safety_score_service.dart';
import '../widgets/incident_status_card.dart';
import 'map_screen.dart';
import 'my_reports_screen.dart';

bool _isVerified(String s) => s == 'Verified' || s == 'Partially Verified';
bool _isRejected(String s) => s == 'Suspicious' || s == 'Rejected';
String _statusLabel(String s) => s == 'Suspicious' ? 'Rejected' : s;

double? _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

LatLng? _coordinates(Map<String, dynamic> d) {
  final lat = _number(d['latitude']);
  final lng = _number(d['longitude']);
  if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
    return null;
  }
  return LatLng(lat, lng);
}

class _HistoryPalette {
  const _HistoryPalette(this.dark);
  final bool dark;
  Color get surface => dark ? const Color(0xff0B1425) : const Color(0xffF3F6FB);
  Color get card => dark ? const Color(0xff142238) : Colors.white;
  Color get ink => dark ? const Color(0xffF1F5F9) : const Color(0xff081B35);
  Color get muted => dark ? const Color(0xffB1C2D8) : const Color(0xff52647B);
  Color get line => dark ? const Color(0xff34465E) : const Color(0xffE0E7F0);
  Color get blue => dark ? const Color(0xff93C5FD) : const Color(0xff2563EB);
  Color get green => dark ? const Color(0xff6EE7B7) : const Color(0xff047857);
  Color get red => dark ? const Color(0xffFCA5A5) : const Color(0xffB91C1C);
  Color get amber => dark ? const Color(0xffFCD34D) : const Color(0xff92400E);
  Color status(String value) => switch (_statusLabel(value)) {
    'Verified' || 'Resolved' => green,
    'Rejected' => red,
    'Pending' || 'Partially Verified' => amber,
    'In Progress' => blue,
    _ => muted,
  };
  Color category(String value) {
    final color = MyReportsScreen.categoryColors[value] ?? Colors.blueGrey;
    return Color.lerp(
      color,
      dark ? Colors.white : const Color(0xff081B35),
      .28,
    )!;
  }

  ThemeData get theme => ThemeData.from(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff2563EB),
      brightness: dark ? Brightness.dark : Brightness.light,
    ),
  );
}

Widget _panel(
  _HistoryPalette p,
  Widget child, {
  EdgeInsets padding = const EdgeInsets.all(16),
}) => Container(
  padding: padding,
  decoration: BoxDecoration(
    color: p.card,
    borderRadius: BorderRadius.circular(20),
    border: Border.all(color: p.line),
  ),
  child: child,
);

Widget _badge(String status, _HistoryPalette p) {
  final c = p.status(status);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: c.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      _statusLabel(status),
      textAlign: TextAlign.center,
      style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

Widget _meta(_HistoryPalette p, IconData icon, String text) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Icon(icon, size: 15, color: p.muted),
    const SizedBox(width: 5),
    Flexible(
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.muted, fontSize: 12),
      ),
    ),
  ],
);

String _when(Object? ts) {
  if (ts is! Timestamp) return 'Time unavailable';
  if (ts.toDate().isAfter(DateTime.now())) return 'Time unconfirmed';
  return MyReportsScreen.formatTimestamp(ts);
}

AppBar _historyBar(
  _HistoryPalette p,
  String title,
  String subtitle, {
  List<Widget>? actions,
}) => AppBar(
  backgroundColor: p.card,
  foregroundColor: p.ink,
  surfaceTintColor: Colors.transparent,
  elevation: 0,
  systemOverlayStyle: p.dark
      ? SystemUiOverlayStyle.light
      : SystemUiOverlayStyle.dark,
  title: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: TextStyle(
          color: p.ink,
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ),
      ),
      Text(subtitle, style: TextStyle(color: p.muted, fontSize: 11)),
    ],
  ),
  actions: actions,
);

Widget _photo(
  String url,
  _HistoryPalette p, {
  required double height,
  double width = double.infinity,
}) {
  Widget placeholder(IconData icon, {bool busy = false}) => Container(
    width: width,
    height: height,
    color: p.surface,
    alignment: Alignment.center,
    child: busy
        ? SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(color: p.blue, strokeWidth: 2),
          )
        : Icon(icon, color: p.muted, size: height > 100 ? 36 : 22),
  );
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !['https', 'http'].contains(uri.scheme) ||
      uri.host.isEmpty) {
    return placeholder(Icons.image_not_supported_outlined);
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: Image.network(
      url,
      width: width,
      height: height,
      fit: BoxFit.cover,
      loadingBuilder: (_, child, progress) => progress == null
          ? child
          : placeholder(Icons.image_outlined, busy: true),
      errorBuilder: (_, error, stackTrace) =>
          placeholder(Icons.broken_image_outlined),
    ),
  );
}

class IncidentHistoryScreen extends StatefulWidget {
  const IncidentHistoryScreen({super.key});

  @override
  State<IncidentHistoryScreen> createState() => _IncidentHistoryScreenState();
}

class _IncidentHistoryScreenState extends State<IncidentHistoryScreen> {
  static const _categories = [
    'All',
    'Accident',
    'Fire',
    'Harassment',
    'Road Damage',
    'Fight',
  ];
  static const _statuses = ['All', 'Verified', 'Rejected'];
  static const _dates = ['All time', 'Today', 'This week', 'This month'];
  final _searchC = TextEditingController();
  late final Stream<User?> _authStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _reportsStream;
  String? _streamUid;
  bool? _darkOverride;
  String _category = 'All';
  String _status = 'All';
  String _date = 'All time';
  String _query = '';
  Position? _me;

  @override
  void initState() {
    super.initState();
    _authStream = FirebaseAuth.instance.authStateChanges();
    _loadPosition();
  }

  @override
  void dispose() {
    _searchC.dispose();
    super.dispose();
  }

  Future<void> _loadPosition() async {
    try {
      final p = await Geolocator.getLastKnownPosition();
      if (mounted && p != null) setState(() => _me = p);
    } catch (_) {}
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _streamFor(String uid) {
    if (_reportsStream == null || _streamUid != uid) {
      _streamUid = uid;
      // Preserve the existing reports query. Firestore rules remain authoritative.
      _reportsStream = FirebaseFirestore.instance
          .collection('reports')
          .orderBy('createdAt', descending: true)
          .limit(500)
          .snapshots(includeMetadataChanges: true);
    }
    return _reportsStream!;
  }

  bool _matches(Map<String, dynamic> d, String uid) {
    final status = (d['status'] ?? 'Pending').toString();
    final category = (d['category'] ?? '').toString();
    if (!SafetyScoreService.isSupportedCategory(category)) return false;
    if (_isRejected(status)) {
      if (_status != 'Rejected' || d['userId'] != uid) return false;
    } else {
      if (_status == 'Rejected') return false;
      if (_status == 'Verified' && !_isVerified(status)) return false;
    }
    if (_category != 'All' && category != _category) return false;
    if (_date != 'All time') {
      final ts = d['createdAt'];
      if (ts is! Timestamp) return false;
      final t = ts.toDate();
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final from = _date == 'Today'
          ? today
          : _date == 'This week'
          ? today.subtract(Duration(days: today.weekday - 1))
          : DateTime(now.year, now.month, 1);
      if (t.isBefore(from)) return false;
    }
    if (_query.isNotEmpty) {
      final text = '${d['address'] ?? ''} ${d['description'] ?? ''} $category'
          .toLowerCase();
      for (final word in _query.toLowerCase().split(RegExp(r'\s+'))) {
        if (word.isNotEmpty && !text.contains(word)) return false;
      }
    }
    return true;
  }

  String _distance(Map<String, dynamic> d) {
    final me = _me;
    final point = _coordinates(d);
    if (me == null ||
        point == null ||
        !me.latitude.isFinite ||
        !me.longitude.isFinite) {
      return '';
    }
    final age = DateTime.now().difference(me.timestamp);
    if (age.isNegative || age > const Duration(minutes: 5)) return '';
    final m = Geolocator.distanceBetween(
      me.latitude,
      me.longitude,
      point.latitude,
      point.longitude,
    );
    return m < 1000
        ? '${m.toStringAsFixed(0)} m away'
        : '${(m / 1000).toStringAsFixed(1)} km away';
  }

  void _reset() => setState(() {
    _category = 'All';
    _status = 'All';
    _date = 'All time';
    _query = '';
    _searchC.clear();
  });

  Widget _state(
    _HistoryPalette p,
    IconData icon,
    String title,
    String message, {
    VoidCallback? retry,
    String action = 'Try again',
  }) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: p.blue),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: p.ink,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.muted, fontSize: 13, height: 1.5),
          ),
          if (retry != null) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              label: Text(action),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _chips(
    _HistoryPalette p,
    List<String> values,
    String selected,
    ValueChanged<String> onSelected,
  ) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final v in values)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(v),
              selected: v == selected,
              showCheckmark: false,
              selectedColor: p.blue.withValues(alpha: .14),
              backgroundColor: p.card,
              side: BorderSide(color: v == selected ? p.blue : p.line),
              labelStyle: TextStyle(
                color: v == selected ? p.blue : p.muted,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
              onSelected: (_) => onSelected(v),
            ),
          ),
      ],
    ),
  );

  Widget _filters(_HistoryPalette p) => _panel(
    p,
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Filter incidents',
                style: TextStyle(
                  color: p.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            TextButton(onPressed: _reset, child: const Text('Reset')),
          ],
        ),
        TextField(
          controller: _searchC,
          onChanged: (v) => setState(() => _query = v.trim()),
          style: TextStyle(color: p.ink),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search area, description...',
            hintStyle: TextStyle(color: p.muted),
            prefixIcon: Icon(Icons.search, color: p.muted),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _searchC.clear();
                      setState(() => _query = '');
                    },
                  ),
            filled: true,
            fillColor: p.surface,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _chips(p, _categories, _category, (v) => setState(() => _category = v)),
        _chips(p, _statuses, _status, (v) => setState(() => _status = v)),
        _chips(p, _dates, _date, (v) => setState(() => _date = v)),
        if (_status == 'Rejected') ...[
          const SizedBox(height: 8),
          Text(
            'Rejected reports are private — only your own are shown.',
            style: TextStyle(color: p.muted, fontSize: 12),
          ),
        ],
      ],
    ),
  );

  Widget _summary(
    _HistoryPalette p,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    bool cached,
  ) {
    final counts = <String, int>{};
    for (final doc in docs) {
      final c = (doc.data()['category'] ?? '').toString();
      counts[c] = (counts[c] ?? 0) + 1;
    }
    final ranked = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final verified = docs
        .where((d) => _isVerified((d.data()['status'] ?? '').toString()))
        .length;
    Widget metric(String label, String value, Color c) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(color: Color(0xffC7D7EC), fontSize: 11),
          ),
        ],
      ),
    );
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
              Icon(Icons.shield_outlined, color: Color(0xff93C5FD)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Community activity',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            cached
                ? 'Saved data • live updates unconfirmed'
                : 'Latest reports matching your filters (up to 500 loaded).',
            style: const TextStyle(color: Color(0xffC7D7EC), fontSize: 12),
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              metric(
                'Reports',
                cached && docs.isEmpty ? '—' : '${docs.length}',
                Colors.white,
              ),
              metric(
                'Verified*',
                cached && docs.isEmpty ? '—' : '$verified',
                const Color(0xff6EE7B7),
              ),
              metric(
                'Most reported',
                ranked.isEmpty
                    ? '—'
                    : '${ranked.first.key} (${ranked.first.value})',
                const Color(0xffFCD34D),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            '*Includes partially verified reports.',
            style: TextStyle(color: Color(0xffC7D7EC), fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _reportCard(
    _HistoryPalette p,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String uid,
  ) {
    final d = doc.data();
    final category = (d['category'] ?? 'Incident').toString();
    final status = (d['status'] ?? 'Pending').toString();
    final accent = p.category(category);
    final address = (d['address'] ?? '').toString();
    final desc = (d['description'] ?? '').toString();
    final dist = _distance(d);
    final image = (d['imageUrl'] ?? '').toString();
    return Material(
      color: p.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => IncidentDetailScreen(
              data: d,
              docId: doc.id,
              initialDark: p.dark,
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
                            color: p.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _when(d['createdAt']),
                          style: TextStyle(color: p.muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: _badge(status, p),
                    ),
                  ),
                ],
              ),
              if (desc.isNotEmpty || image.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (image.isNotEmpty) ...[
                      _photo(image, p, height: 66, width: 78),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(
                        desc.isEmpty ? 'No description provided.' : desc,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Divider(height: 1, color: p.line),
              const SizedBox(height: 10),
              if (address.isNotEmpty) ...[
                _meta(p, Icons.location_on_outlined, address),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 5,
                      children: [
                        if (dist.isNotEmpty)
                          _meta(p, Icons.near_me_outlined, dist),
                        if (d['userId'] == uid)
                          _meta(p, Icons.person_outline, 'Your report'),
                        if (d['isTest'] == true)
                          _meta(p, Icons.science_outlined, 'Test report'),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: p.blue),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reports(
    _HistoryPalette p,
    String uid,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    key: ValueKey(uid),
    stream: _streamFor(uid),
    builder: (context, snap) {
      if (snap.hasError) {
        debugPrint('Incident history query failed: ${snap.error.runtimeType}');
        return _state(
          p,
          Icons.cloud_off_outlined,
          'Unable to load reports',
          'Check your connection and try again.',
          retry: () => setState(() => _reportsStream = null),
        );
      }
      if (!snap.hasData) {
        return Center(child: CircularProgressIndicator(color: p.blue));
      }
      final data = snap.data!;
      final cached =
          data.metadata.isFromCache || data.metadata.hasPendingWrites;
      final docs = data.docs.where((d) => _matches(d.data(), uid)).toList();
      return CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: _summary(p, docs, cached),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: _filters(p),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                'Report history${cached ? ' • saved data' : ''}',
                style: TextStyle(
                  color: p.ink,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          if (docs.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _state(
                p,
                Icons.search_off,
                cached ? 'No matching saved reports' : 'No matching reports',
                cached
                    ? 'Live report data may be unavailable. Try again when connected.'
                    : 'Try changing the category, status, date or search term.',
                retry: _reset,
                action: 'Reset filters',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                itemCount: docs.length,
                itemBuilder: (_, i) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _reportCard(p, docs[i], uid),
                ),
              ),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final p = _HistoryPalette(
      _darkOverride ?? (Theme.of(context).brightness == Brightness.dark),
    );
    return Theme(
      data: p.theme,
      child: Scaffold(
        backgroundColor: p.surface,
        appBar: _historyBar(
          p,
          'Incident History',
          'Community reports',
          actions: [
            IconButton(
              tooltip: p.dark ? 'Light mode' : 'Dark mode',
              onPressed: () => setState(() => _darkOverride = !p.dark),
              icon: Icon(
                p.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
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
                return _state(
                  p,
                  Icons.lock_outline,
                  'Sign in required',
                  'Please log in to view incident history.',
                );
              }
              return _reports(p, uid);
            },
          ),
        ),
      ),
    );
  }
}

class IncidentDetailScreen extends StatelessWidget {
  final Map<String, dynamic> data;
  final String docId;
  final bool? initialDark;
  const IncidentDetailScreen({
    super.key,
    required this.data,
    required this.docId,
    this.initialDark,
  });

  Widget _heading(_HistoryPalette p, String title, IconData icon) => Row(
    children: [
      Icon(icon, color: p.blue, size: 21),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            color: p.ink,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ],
  );

  Widget _scoreBar(
    _HistoryPalette p,
    String label,
    double v,
    Color c, {
    int? outOf,
  }) {
    final value = v.clamp(0.0, 1.0).toDouble();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(color: p.ink, fontSize: 13),
                ),
              ),
              Text(
                outOf == null
                    ? '${(value * 100).round()}%'
                    : '${(value * outOf).round()}/$outOf',
                style: TextStyle(color: p.ink, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 8,
              backgroundColor: p.line,
              valueColor: AlwaysStoppedAnimation(c),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _HistoryPalette(
      initialDark ?? (Theme.of(context).brightness == Brightness.dark),
    );
    final d = data;
    final category = (d['category'] ?? 'Incident').toString();
    final status = (d['status'] ?? 'Pending').toString();
    final address = (d['address'] ?? '').toString();
    final desc = (d['description'] ?? '').toString();
    final imageUrl = (d['imageUrl'] ?? '').toString();
    final point = _coordinates(d);
    final conf = _number(d['confidence']);
    final aive = d['aive'] is Map
        ? Map<String, dynamic>.from(d['aive'] as Map)
        : <String, dynamic>{};
    final flags = aive['flags'] is List
        ? (aive['flags'] as List).map((e) => e.toString()).toList()
        : <String>[];
    final checks = (aive['checks'] is List ? aive['checks'] as List : const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    final failed = checks.where((c) => c['passed'] != true).toList();
    final ts = d['createdAt'];
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final canView = !_isRejected(status) || (uid != null && d['userId'] == uid);
    return Theme(
      data: p.theme,
      child: Scaffold(
        backgroundColor: p.surface,
        appBar: _historyBar(
          p,
          'Incident Details',
          'Report information & verification',
        ),
        body: !canView
            ? Center(
                child: Text(
                  'This report is private.',
                  style: TextStyle(color: p.muted),
                ),
              )
            : SafeArea(
                top: false,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    _panel(
                      p,
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: p
                                      .category(category)
                                      .withValues(alpha: .13),
                                  borderRadius: BorderRadius.circular(13),
                                ),
                                child: Icon(
                                  MyReportsScreen.categoryIcons[category] ??
                                      Icons.report_problem,
                                  color: p.category(category),
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Text(
                                  category,
                                  style: TextStyle(
                                    color: p.ink,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Align(
                                  alignment: Alignment.topRight,
                                  child: _badge(status, p),
                                ),
                              ),
                            ],
                          ),
                          if (d['isTest'] == true) ...[
                            const SizedBox(height: 8),
                            _meta(p, Icons.science_outlined, 'Test report'),
                          ],
                          const SizedBox(height: 14),
                          _photo(imageUrl, p, height: 220),
                          if (imageUrl.isEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              'No photo available',
                              style: TextStyle(color: p.muted, fontSize: 12),
                            ),
                          ],
                          if (desc.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              desc,
                              style: TextStyle(
                                color: p.ink,
                                fontSize: 14,
                                height: 1.5,
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Divider(height: 1, color: p.line),
                          const SizedBox(height: 12),
                          _meta(
                            p,
                            Icons.place_outlined,
                            address.isEmpty ? 'Address not available' : address,
                          ),
                          const SizedBox(height: 8),
                          _meta(
                            p,
                            Icons.schedule,
                            ts is Timestamp
                                ? ts
                                      .toDate()
                                      .toLocal()
                                      .toString()
                                      .split('.')
                                      .first
                                : 'Time unavailable',
                          ),
                          if (point != null) ...[
                            const SizedBox(height: 8),
                            _meta(
                              p,
                              Icons.gps_fixed,
                              '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (point != null) ...[
                      _panel(
                        p,
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _heading(
                              p,
                              'Incident location',
                              Icons.map_outlined,
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: SizedBox(
                                height: 180,
                                child: GoogleMap(
                                  initialCameraPosition: CameraPosition(
                                    target: point,
                                    zoom: 15.5,
                                  ),
                                  markers: {
                                    Marker(
                                      markerId: const MarkerId('incident'),
                                      position: point,
                                      infoWindow: InfoWindow(title: category),
                                    ),
                                  },
                                  zoomControlsEnabled: false,
                                  myLocationButtonEnabled: false,
                                  mapToolbarEnabled: false,
                                  liteModeEnabled: true,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => MapScreen(
                                      focusLat: point.latitude,
                                      focusLng: point.longitude,
                                      focusTitle: category,
                                      focusSnippet: desc.isNotEmpty
                                          ? desc
                                          : address,
                                    ),
                                  ),
                                ),
                                icon: const Icon(Icons.map_outlined),
                                label: const Text('Open on Live Map'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (SafetyScoreService.isPublicStatus(status)) ...[
                      IncidentStatusCard(
                        docId: docId,
                        category: category,
                        createdAt: ts is Timestamp ? ts.toDate() : null,
                        reporterId: d['userId']?.toString(),
                        isTest: d['isTest'] == true,
                      ),
                      const SizedBox(height: 14),
                    ],
                    _panel(
                      p,
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _heading(
                            p,
                            'AI Verification (AIVE)',
                            Icons.verified_user_outlined,
                          ),
                          const SizedBox(height: 10),
                          _badge(status, p),
                          const SizedBox(height: 8),
                          if (conf == null)
                            Text(
                              'Verification score unavailable.',
                              style: TextStyle(color: p.muted),
                            )
                          else
                            _scoreBar(
                              p,
                              'Verification score',
                              conf,
                              p.status(status),
                              outOf: 100,
                            ),
                          if (_number(aive['imageScore'])
                              case final double value)
                            _scoreBar(p, 'Photo AI confidence', value, p.blue),
                          if (_number(aive['gpsScore']) case final double value)
                            _scoreBar(p, 'Location', value, p.blue, outOf: 25),
                          if (_number(aive['descriptionScore'])
                              case final double value)
                            _scoreBar(
                              p,
                              'Description',
                              value,
                              p.blue,
                              outOf: 15,
                            ),
                          if (_number(aive['timeScore'])
                              case final double value)
                            _scoreBar(p, 'Time', value, p.blue, outOf: 10),
                          if (_number(aive['nearbyScore'])
                              case final double value)
                            _scoreBar(
                              p,
                              'Nearby reports',
                              value,
                              p.blue,
                              outOf: 10,
                            ),
                          if (checks.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Divider(height: 1, color: p.line),
                            const SizedBox(height: 10),
                            if (failed.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  'Failed checks: ${failed.map((c) => c['name']).join(', ')}',
                                  style: TextStyle(
                                    color: p.red,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            for (final c in checks)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      c['passed'] == true
                                          ? Icons.check_circle_outline
                                          : Icons.cancel_outlined,
                                      color: c['passed'] == true
                                          ? p.green
                                          : p.red,
                                      size: 19,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${c['name']}${c['maxPoints'] != null ? ' (${c['points']}/${c['maxPoints']})' : ''}: ${c['detail']}',
                                        style: TextStyle(
                                          color: c['passed'] == true
                                              ? p.muted
                                              : p.red,
                                          fontSize: 12,
                                          height: 1.4,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ] else if (flags.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            for (final f in flags)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 3,
                                ),
                                child: Text(
                                  '• $f',
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
