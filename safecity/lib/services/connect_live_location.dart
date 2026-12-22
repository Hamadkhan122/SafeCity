import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'connect_service.dart';

/// Foreground-only sharing. The receiver must treat old fixes as expired.
class ConnectLiveLocation extends StatefulWidget {
  const ConnectLiveLocation({
    super.key,
    required this.service,
    required this.peer,
  });
  final ConnectService service;
  final String peer;
  @override
  State<ConnectLiveLocation> createState() => _ConnectLiveLocationState();
}

class _ConnectLiveLocationState extends State<ConnectLiveLocation>
    with WidgetsBindingObserver {
  ConnectService get s => widget.service;
  late final collection = s.chats
      .doc(ConnectService.chatId(s.uid, widget.peer))
      .collection('live');
  late final incoming = collection
      .doc(widget.peer)
      .snapshots(includeMetadataChanges: true);
  Timer? timer, clock;
  DateTime? end;
  bool sharing = false, writing = false, stopping = false, disposed = false;
  int generation = 0;
  Future<void> pending = Future.value();
  String status = 'Share only while this screen is open.';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && sharing) {
      unawaited(stop());
    }
  }

  Future<void> start() async {
    if (sharing || writing || stopping) {
      return;
    }
    setState(() {
      sharing = true;
      end = DateTime.now().add(const Duration(minutes: 15));
      status = 'Obtaining GPSâ€¦';
    });
    final token = ++generation;
    try {
      s.check();
      // Create a normal chat message so the recipient can find the session.
      await s
          .send(
            widget.peer,
            'Live location requested. Open Live location in this conversation to see fresh updates.',
          )
          .timeout(const Duration(seconds: 12));
      if (!mounted || token != generation) {
        return;
      }
      await tick();
      if (!mounted || !sharing || token != generation) {
        return;
      }
      timer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(tick()),
      );
    } catch (_) {
      if (mounted && token == generation) {
        await stop();
        if (mounted && !disposed) {
          setState(
            () => status =
                'Could not start sharing. Check connection and permissions.',
          );
        }
      }
    }
  }

  Future<void> tick() async {
    if (!sharing || writing) {
      return;
    }
    if (end == null || DateTime.now().isAfter(end!)) {
      await stop();
      return;
    }
    final token = generation;
    writing = true;
    final work = () async {
      try {
        s.check();
        if (!await Geolocator.isLocationServiceEnabled()) {
          throw StateError('GPS disabled');
        }
        final perm = await Geolocator.checkPermission();
        // Permission must already be granted; do not launch a prompt mid-session.
        if (perm == LocationPermission.denied ||
            perm == LocationPermission.deniedForever) {
          throw StateError('GPS permission');
        }
        final pos = await Geolocator.getCurrentPosition().timeout(
          const Duration(seconds: 12),
        );
        if (!sharing || token != generation || !mounted) {
          return;
        }
        s.check();
        if (pos.accuracy > 100 ||
            DateTime.now().difference(pos.timestamp).abs() >
                const Duration(seconds: 60)) {
          throw StateError('GPS inaccurate');
        }
        await s.db.runTransaction<void>(
          (tx) async {
            if (!sharing || token != generation || !mounted) {
              return;
            }
            s.check();
            tx.set(collection.doc(s.uid), {
              'latitude': pos.latitude,
              'longitude': pos.longitude,
              'updatedAt': FieldValue.serverTimestamp(),
              'expiresAt': Timestamp.fromDate(end!),
            });
          },
          timeout: const Duration(seconds: 12),
          maxAttempts: 1,
        );
        if (mounted && token == generation) {
          setState(() => status = 'Sharing while this screen is open.');
        }
      } catch (_) {
        if (mounted && token == generation) {
          setState(
            () => status =
                'Location not confirmed. Recipient will see stale status.',
          );
        }
      } finally {
        writing = false;
      }
    }();
    pending = work;
    await work;
  }

  Future<void> stop() async {
    if (stopping) {
      return;
    }
    stopping = true;
    generation++;
    sharing = false;
    timer?.cancel();
    timer = null;
    if (mounted && !disposed) {
      setState(() => status = 'Sharing stopped on this device.');
    }
    await pending;
    try {
      s.check();
      await s.db.runTransaction<void>(
        (tx) async {
          s.check();
          tx.delete(collection.doc(s.uid));
        },
        timeout: const Duration(seconds: 8),
        maxAttempts: 1,
      );
    } catch (_) {
      if (mounted && !disposed) {
        setState(
          () => status =
              'Stopped locally. Remote stop unconfirmed; last fix expires shortly.',
        );
      }
    } finally {
      stopping = false;
      if (mounted && !disposed) {
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    clock?.cancel();
    if (sharing) {
      unawaited(stop());
    }
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: Colors.transparent,
    appBar: AppBar(title: const Text('Live location')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.location_on_outlined, size: 48),
        const Text(
          'Share your location for up to 15 minutes. Keep this screen open. Leaving the app stops updates.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(status),
        FilledButton.icon(
          onPressed: sharing
              ? stop
              : (writing || stopping)
              ? null
              : start,
          icon: Icon(sharing ? Icons.stop : Icons.location_on),
          label: Text(sharing ? 'Stop sharing' : 'Start sharing'),
        ),
        const Divider(),
        const Text(
          'Contact location',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: incoming,
          builder: (context, snap) {
            final d = snap.data?.data();
            final updated = d?['updatedAt'];
            final expires = d?['expiresAt'];
            final now = DateTime.now();
            final fresh =
                updated is Timestamp &&
                expires is Timestamp &&
                now.isBefore(expires.toDate()) &&
                now.difference(updated.toDate()).abs() <=
                    const Duration(seconds: 90) &&
                !snap.hasError &&
                snap.data?.metadata.isFromCache == false;
            if (!fresh || d == null) {
              return const Text('No fresh shared location.');
            }
            final lat = d['latitude'];
            final lng = d['longitude'];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Last update: ${(updated).toDate().toLocal()}'),
                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      await launchUrl(
                        Uri.https('www.google.com', '/maps/search/', {
                          'api': '1',
                          'query': '$lat,$lng',
                        }),
                        mode: LaunchMode.externalApplication,
                      );
                    } catch (_) {}
                  },
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Open location on map'),
                ),
              ],
            );
          },
        ),
      ],
    ),
  );
}
