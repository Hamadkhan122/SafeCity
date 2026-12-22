import '../services/evaluation_firebase.dart';
import '../widgets/pakistan_map_backdrop.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/connect_service.dart';
import '../services/connect_live_location.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
// CONNECT PHASE 2

class ConnectScreen extends StatelessWidget {
  const ConnectScreen({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges(),
    initialData: FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser,
    builder: (context, snap) => snap.data == null
        ? const Scaffold(backgroundColor: Colors.transparent, body: Center(child: Text('Sign in to use Connect.')))
        : _ConnectHome(
            key: ValueKey(snap.data!.uid),
            service: ConnectService(snap.data!.uid),
          ),
  );
}

class _ConnectHome extends StatefulWidget {
  const _ConnectHome({super.key, required this.service});
  final ConnectService service;
  @override
  State<_ConnectHome> createState() => _ConnectHomeState();
}

class _ConnectHomeState extends State<_ConnectHome> {
  ConnectService get s => widget.service;
  late final _contacts = s.contacts.limit(51).snapshots();
  late final _chats = s.chats
      .where('participants', arrayContains: s.uid)
      .limit(100)
      .snapshots();
  late final _identity = s.directory.doc(s.uid).snapshots();
  bool busy = false;
  void notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } on StateError catch (e) {
      notice(e.message.toString());
    } catch (_) {
      notice('Could not confirm action. Check connection and permissions.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void open(String peer, String name) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _Conversation(service: s, peer: peer, name: name),
    ),
  );
  Future<void> edit([QueryDocumentSnapshot<Map<String, dynamic>>? doc]) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _ContactEditor(service: s, existing: doc),
      ),
    );
    if (result == true) notice('Contact saved.');
  }

  Future<void> myCode() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => _MyCode(service: s)));
  }

  Future<void> external(String scheme, String phone) async {
    if (phone.isEmpty) {
      notice('No phone number saved.');
      return;
    }
    try {
      final uri = scheme == 'whatsapp'
          ? Uri.https('wa.me', phone.replaceAll(RegExp(r'[^0-9]'), ''))
          : Uri(scheme: scheme, path: phone);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        notice('Could not open the selected app.');
      }
    } catch (_) {
      notice('Could not open the selected app.');
    }
  }

  Future<void> broadcast(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _Broadcast(service: s, contacts: docs),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('SafeCity Connect'),
        actions: [
          IconButton(
            onPressed: myCode,
            tooltip: 'My SafeCity ID and QR',
            icon: const Icon(Icons.qr_code_2),
          ),
        ],
        bottom: TabBar(
          labelColor:
              Theme.of(context).appBarTheme.foregroundColor ??
              Theme.of(context).colorScheme.onSurface,
          unselectedLabelColor:
              (Theme.of(context).appBarTheme.foregroundColor ??
                      Theme.of(context).colorScheme.onSurface)
                  .withValues(alpha: .75),
          tabs: const [
            Tab(text: 'Messages'),
            Tab(text: 'Contacts'),
          ],
        ),
      ),
      body: PakistanMapBackdrop(
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _identity,
        builder: (context, identity) {
          if (identity.hasError) {
            return const Center(
              child: Text(
                'Connect unavailable. Check network and server rules.',
              ),
            );
          }
          if (!identity.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (identity.data?.data()?['enabled'] != true) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.forum_outlined, size: 48),
                    const SizedBox(height: 16),
                    const Text(
                      'Enable Connect to share your SafeCity ID and receive messages.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: busy ? null : () => run(s.activate),
                      child: const Text('Enable Connect'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              final u = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser;
                              s.check();
                              if (u == null) return;
                              await u.sendEmailVerification();
                              notice(
                                'Verification email requested. Open your mailbox, then tap Enable Connect.',
                              );
                            }),
                      child: const Text('Send email verification link'),
                    ),
                  ],
                ),
              ),
            );
          }
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _contacts,
            builder: (context, contacts) {
              if (contacts.hasError) {
                return const Center(child: Text('Contacts unavailable.'));
              }
              if (!contacts.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = contacts.data!.docs;
              final names = {
                for (final d in docs)
                  if (d.data()['peer'] != '')
                    d.data()['peer'] as String: d.data()['name'] as String,
              };
              return TabBarView(
                children: [
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: _chats,
                    builder: (context, chats) {
                      if (chats.hasError) {
                        return const Center(
                          child: Text('Messages unavailable.'),
                        );
                      }
                      if (!chats.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final rows = chats.data!.docs.toList()
                        ..sort((a, b) {
                          final at = a.data()['updatedAt'];
                          final bt = b.data()['updatedAt'];
                          return (bt is Timestamp
                                  ? bt.millisecondsSinceEpoch
                                  : 0)
                              .compareTo(
                                at is Timestamp ? at.millisecondsSinceEpoch : 0,
                              );
                        });
                      if (rows.isEmpty) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'No conversations yet. Add a contact using their ID or QR.',
                                ),
                                TextButton(
                                  onPressed: () => DefaultTabController.of(
                                    context,
                                  ).animateTo(1),
                                  child: const Text('Open contacts'),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      return ListView(
                        children: [
                          for (final d in rows)
                            for (final peer
                                in (d.data()['participants'] as List)
                                    .whereType<String>()
                                    .where((p) => p != s.uid))
                              ListTile(
                                leading: const CircleAvatar(
                                  child: Icon(Icons.person_outline),
                                ),
                                title: names[peer] != null
                                    ? Text(names[peer]!)
                                    : FutureBuilder<
                                        DocumentSnapshot<Map<String, dynamic>>
                                      >(
                                        future: s.directory.doc(peer).get(),
                                        builder: (_, name) => Text(
                                          name.data
                                                  ?.data()?['name']
                                                  ?.toString() ??
                                              'SafeCity contact',
                                        ),
                                      ),
                                subtitle: const Text('Open conversation'),
                                onTap: () async {
                                  var title = names[peer];
                                  if (title == null) {
                                    try {
                                      title =
                                          (await s.directory.doc(peer).get())
                                              .data()?['name']
                                              ?.toString();
                                    } catch (_) {}
                                  }
                                  if (mounted) {
                                    open(peer, title ?? 'SafeCity contact');
                                  }
                                },
                              ),
                        ],
                      );
                    },
                  ),
                  ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      FilledButton.icon(
                        onPressed: () => edit(),
                        icon: const Icon(Icons.person_add_alt_1),
                        label: const Text('Add contact'),
                      ),
                      OutlinedButton.icon(
                        onPressed: docs.any((d) => d.data()['peer'] != '')
                            ? () => broadcast(docs)
                            : null,
                        icon: const Icon(Icons.campaign_outlined),
                        label: const Text(
                          'Emergency broadcast / message contacts',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text('${docs.length}/50 saved contacts'),
                      for (final d in docs)
                        Card(
                          child: ListTile(
                            title: Text(d.data()['name'] as String),
                            subtitle: Text(
                              (d.data()['phone'] as String).isEmpty
                                  ? 'SafeCity linked'
                                  : d.data()['phone'] as String,
                            ),
                            onTap: d.data()['peer'] == ''
                                ? () => edit(d)
                                : () => open(
                                    d.data()['peer'] as String,
                                    d.data()['name'] as String,
                                  ),
                            trailing: PopupMenuButton<String>(
                              onSelected: (v) {
                                if (v == 'edit') {
                                  edit(d);
                                } else if (v == 'remove') {
                                  run(() => d.reference.delete());
                                } else {
                                  external(v, d.data()['phone'] as String);
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text('Edit'),
                                ),
                                PopupMenuItem(
                                  value: 'tel',
                                  child: Text('Call'),
                                ),
                                PopupMenuItem(value: 'sms', child: Text('SMS')),
                                PopupMenuItem(
                                  value: 'whatsapp',
                                  child: Text('WhatsApp'),
                                ),
                                PopupMenuItem(
                                  value: 'remove',
                                  child: Text('Remove saved contact'),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          );
        },
        ),
      ),
    ),
  );
}

class _MyCode extends StatelessWidget {
  const _MyCode({required this.service});
  final ConnectService service;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(title: const Text('My SafeCity ID')),
    body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: service.directory.doc(service.uid).snapshots(),
      builder: (context, snap) {
        if (snap.data?.data()?['enabled'] != true) {
          return const Center(child: Text('Enable Connect first.'));
        }
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text('Share this ID with people you want to chat with.'),
            const SizedBox(height: 20),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: QrImageView(data: service.myId, size: 220),
              ),
            ),
            const SizedBox(height: 20),
            SelectableText(service.myId, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: service.myId));
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('ID copied.')));
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copy ID'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final uri = Uri.https('wa.me', '/', {
                  'text': 'My SafeCity ID: ${service.myId}',
                });
                try {
                  if (!await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      ) &&
                      context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'WhatsApp unavailable. Copy the ID instead.',
                        ),
                      ),
                    );
                  }
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Use Copy ID to share.')),
                    );
                  }
                }
              },
              icon: const Icon(Icons.share),
              label: const Text('Share via WhatsApp'),
            ),
            TextButton(
              onPressed: () async {
                try {
                  service.check();
                  await service.directory.doc(service.uid).update({
                    'enabled': false,
                  });
                  if (context.mounted) Navigator.of(context).pop();
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not disable Connect.'),
                      ),
                    );
                  }
                }
              },
              child: const Text('Disable Connect'),
            ),
          ],
        );
      },
    ),
  );
}

class _ContactEditor extends StatefulWidget {
  const _ContactEditor({required this.service, this.existing});
  final ConnectService service;
  final QueryDocumentSnapshot<Map<String, dynamic>>? existing;
  @override
  State<_ContactEditor> createState() => _ContactEditorState();
}

class _ContactEditorState extends State<_ContactEditor> {
  late final name = TextEditingController(
    text: widget.existing?.data()['name'] as String? ?? '',
  );
  late final phone = TextEditingController(
    text: widget.existing?.data()['phone'] as String? ?? '',
  );
  late final id = TextEditingController(
    text: (widget.existing?.data()['peer'] ?? '') == ''
        ? ''
        : 'SC-${widget.existing!.data()['peer']}',
  );
  bool busy = false;
  String? error;
  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    id.dispose();
    super.dispose();
  }

  Future<void> importContact() async {
    if (busy) {
      return;
    }
    try {
      if (!await FlutterContacts.requestPermission(readonly: true)) {
        if (mounted) {
          setState(
            () => error =
                'Contacts permission denied. You can still enter a number.',
          );
        }
        return;
      }
      final contact = await FlutterContacts.openExternalPick();
      if (!mounted || contact == null) {
        return;
      }
      final numbers = contact.phones
          .map((p) => p.number)
          .where((p) => ConnectService.phone(p) != null)
          .toSet()
          .toList();
      if (numbers.isEmpty) {
        setState(() => error = 'No usable phone number in selected contact.');
        return;
      }
      final chosen = numbers.length == 1
          ? numbers.first
          : await showDialog<String>(
              context: context,
              builder: (context) => SimpleDialog(
                title: const Text('Choose number'),
                children: [
                  for (final number in numbers)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, number),
                      child: Text(number),
                    ),
                ],
              ),
            );
      if (!mounted || chosen == null) {
        return;
      }
      setState(() {
        name.text = contact.displayName;
        phone.text = chosen;
        error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Phonebook unavailable. Enter the number manually.',
        );
      }
    }
  }

  Future<void> scan() async {
    final v = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _ScanCode()));
    if (mounted && v != null) {
      id.text = v;
      await resolve();
    }
  }

  Future<void> resolve() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.service.lookup(id.text);
      if (mounted) name.text = result['name'] as String;
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'ID not available. Ask the contact to enable Connect.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final peer = id.text.trim().isEmpty
          ? null
          : (await widget.service.lookup(id.text))['uid'] as String;
      if (!mounted) return;
      await widget.service.saveContact(
        name: name.text,
        number: phone.text,
        peer: peer,
        existingId: widget.existing?.id,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on StateError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } catch (_) {
      if (mounted) setState(() => error = 'Could not confirm contact save.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(title: const Text('Trusted contact')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        OutlinedButton.icon(
          onPressed: busy ? null : importContact,
          icon: const Icon(Icons.contacts_outlined),
          label: const Text('Import from phone contacts'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: name,
          enabled: !busy,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Contact name'),
        ),
        TextField(
          controller: phone,
          enabled: !busy,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Phone number (optional for linked contact)',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: id,
          enabled: !busy,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'SafeCity ID (optional)',
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: busy ? null : scan,
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Scan QR'),
        ),
        OutlinedButton(
          onPressed: busy ? null : resolve,
          child: const Text('Find SafeCity account'),
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(busy ? 'Please waitâ€¦' : 'Save contact'),
        ),
        const Text(
          'No phone OTP or contact acceptance. Phone-only contacts can use SMS or calls.',
        ),
      ],
    ),
  );
}

class _ScanCode extends StatefulWidget {
  const _ScanCode();
  @override
  State<_ScanCode> createState() => _ScanCodeState();
}

class _ScanCodeState extends State<_ScanCode> {
  bool found = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: const Text('Scan SafeCity QR')),
    body: MobileScanner(
      onDetect: (capture) {
        if (found || !mounted) return;
        for (final code in capture.barcodes) {
          final v = code.rawValue;
          if (v != null && ConnectService.parseId(v) != null) {
            found = true;
            Navigator.of(context).pop(v);
            break;
          }
        }
      },
    ),
  );
}

Future<Position> _position() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw StateError('Enable GPS first.');
  }
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission == LocationPermission.denied ||
      permission == LocationPermission.deniedForever) {
    throw StateError('Location permission required.');
  }
  final p = await Geolocator.getCurrentPosition().timeout(
    const Duration(seconds: 15),
  );
  if (p.accuracy > 100 ||
      DateTime.now().difference(p.timestamp).abs() >
          const Duration(seconds: 60)) {
    throw StateError('Fresh accurate location unavailable.');
  }
  return p;
}

class _Conversation extends StatefulWidget {
  const _Conversation({
    required this.service,
    required this.peer,
    required this.name,
  });
  final ConnectService service;
  final String peer, name;
  @override
  State<_Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<_Conversation> {
  final text = TextEditingController();
  bool busy = false;
  late final messages = widget.service.chats
      .doc(ConnectService.chatId(widget.service.uid, widget.peer))
      .collection('messages')
      .orderBy('createdAt', descending: true)
      .limit(100)
      .snapshots();
  late final block = widget.service.blocks.doc(widget.peer).snapshots();
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void notice(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  Future<void> send({bool location = false}) async {
    final value = location ? 'My current location' : text.text.trim();
    if (busy || value.isEmpty) return;
    setState(() => busy = true);
    try {
      final p = location ? await _position() : null;
      if (!mounted) return;
      await widget.service.send(
        widget.peer,
        value,
        latitude: p?.latitude,
        longitude: p?.longitude,
      );
      if (mounted && !location) text.clear();
    } catch (_) {
      notice(
        'Message not confirmed. Check connection, permissions or blocked contact.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(
      title: Text(widget.name),
      actions: [
        IconButton(
          tooltip: 'Live location',
          icon: const Icon(Icons.location_on_outlined),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ConnectLiveLocation(
                service: widget.service,
                peer: widget.peer,
              ),
            ),
          ),
        ),
      ],
    ),
    body: StreamBuilder<User?>(
      stream: FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges(),
      initialData: FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser,
      builder: (context, auth) {
        if (auth.data?.uid != widget.service.uid) {
          return const Center(child: Text('Account changed. Close this chat.'));
        }
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: block,
          builder: (context, b) {
            final blocked = b.data?.exists == true;
            return Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: b.hasData && !busy
                          ? () async {
                              try {
                                await widget.service.setBlocked(
                                  widget.peer,
                                  !blocked,
                                );
                              } catch (_) {
                                notice('Could not update block.');
                              }
                            }
                          : null,
                      child: Text(blocked ? 'Unblock' : 'Block contact'),
                    ),
                  ],
                ),
                Expanded(
                  child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: messages,
                    builder: (context, snap) {
                      if (snap.hasError) {
                        return const Center(
                          child: Text(
                            'No conversation available yet. Send your first message to start.',
                          ),
                        );
                      }
                      if (!snap.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snap.data!.docs.isEmpty) {
                        return const Center(
                          child: Text('Start a conversation.'),
                        );
                      }
                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: snap.data!.docs.length,
                        itemBuilder: (context, i) {
                          final doc = snap.data!.docs[i];
                          final m = doc.data();
                          final own = m['senderId'] == widget.service.uid;
                          final c = Theme.of(context).colorScheme;
                          return Align(
                            alignment: own
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 4),
                              padding: const EdgeInsets.all(12),
                              constraints: BoxConstraints(
                                maxWidth:
                                    MediaQuery.sizeOf(context).width * .78,
                              ),
                              decoration: BoxDecoration(
                                color: own
                                    ? c.primaryContainer
                                    : c.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    m['text'] as String,
                                    style: TextStyle(
                                      color: own
                                          ? c.onPrimaryContainer
                                          : c.onSurface,
                                    ),
                                  ),
                                  if (m['latitude'] != null &&
                                      m['longitude'] != null)
                                    TextButton(
                                      onPressed: () async {
                                        final uri = Uri.https(
                                          'www.google.com',
                                          '/maps/search/',
                                          {
                                            'api': '1',
                                            'query':
                                                '${m['latitude']},${m['longitude']}',
                                          },
                                        );
                                        try {
                                          await launchUrl(
                                            uri,
                                            mode:
                                                LaunchMode.externalApplication,
                                          );
                                        } catch (_) {
                                          notice('Map unavailable.');
                                        }
                                      },
                                      child: const Text('Open shared location'),
                                    ),
                                  if (m['createdAt'] is Timestamp)
                                    Text(
                                      MaterialLocalizations.of(
                                        context,
                                      ).formatTimeOfDay(
                                        TimeOfDay.fromDateTime(
                                          (m['createdAt'] as Timestamp)
                                              .toDate()
                                              .toLocal(),
                                        ),
                                      ),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: own
                                            ? c.onPrimaryContainer
                                            : c.onSurfaceVariant,
                                      ),
                                    ),
                                  if (doc.metadata.hasPendingWrites)
                                    const Text(
                                      'Pending',
                                      style: TextStyle(fontSize: 11),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: busy || blocked || !b.hasData
                              ? null
                              : () => send(location: true),
                          tooltip: 'Send current location',
                          icon: const Icon(Icons.location_on_outlined),
                        ),
                        Expanded(
                          child: TextField(
                            controller: text,
                            enabled: !blocked && !busy,
                            maxLength: 2000,
                            decoration: const InputDecoration(
                              hintText: 'Message',
                              counterText: '',
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: busy || blocked || !b.hasData
                              ? null
                              : () => send(),
                          tooltip: 'Send message',
                          icon: const Icon(Icons.send),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}

class _Broadcast extends StatefulWidget {
  const _Broadcast({
    required this.service,
    required this.contacts,
    this.emergency = false,
  });
  final bool emergency;
  final ConnectService service;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> contacts;
  @override
  State<_Broadcast> createState() => _BroadcastState();
}

class _BroadcastState extends State<_Broadcast> {
  final chosen = <String>{};
  late final message = TextEditingController(
    text: widget.emergency ? 'I need help. Please contact me immediately.' : '',
  );
  bool location = false, busy = false;
  String? result;
  @override
  void dispose() {
    message.dispose();
    super.dispose();
  }

  Future<void> send() async {
    final value = message.text.trim();
    if (busy || chosen.isEmpty || value.isEmpty) return;
    setState(() {
      busy = true;
      result = null;
    });
    var ok = 0;
    try {
      final p = location ? await _position() : null;
      for (final peer in chosen.toList()) {
        if (!mounted) return;
        try {
          await widget.service.send(
            peer,
            value,
            latitude: p?.latitude,
            longitude: p?.longitude,
          );
          ok++;
        } catch (_) {
          /* Count unconfirmed recipients. */
        }
      }
      if (mounted) {
        setState(
          () => result =
              '$ok of ${chosen.length} messages confirmed by server. This is not a delivery receipt.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => result = 'Could not obtain fresh location. No messages sent.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(
      title: const Text('Message contacts'),
      actions: [
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() {
                  message.text = 'I need help. Please contact me immediately.';
                  location = true;
                }),
          child: const Text('SOS template'),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Select up to 10 linked contacts (${chosen.length}/10). Each receives a private message.',
        ),
        for (final d in widget.contacts.where((d) => d.data()['peer'] != ''))
          CheckboxListTile(
            title: Text(d.data()['name'] as String),
            value: chosen.contains(d.data()['peer']),
            onChanged: busy
                ? null
                : (v) => setState(() {
                    final peer = d.data()['peer'] as String;
                    if (v == true && chosen.length < 10) {
                      chosen.add(peer);
                    } else if (v == false) {
                      chosen.remove(peer);
                    }
                  }),
          ),
        TextField(
          controller: message,
          enabled: !busy,
          maxLength: 2000,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Message'),
        ),
        SwitchListTile(
          title: const Text('Include current location'),
          value: location,
          onChanged: busy ? null : (v) => setState(() => location = v),
        ),
        FilledButton(
          onPressed: busy || chosen.isEmpty ? null : send,
          child: Text(busy ? 'Sendingâ€¦' : 'Send private messages'),
        ),
        if (result != null) Text(result!),
      ],
    ),
  );
}

// CONNECT EMERGENCY SHORTCUT: explicit selection; does not change legacy SOS.
class ConnectEmergencyScreen extends StatelessWidget {
  const ConnectEmergencyScreen({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges(),
    initialData: FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser,
    builder: (context, snap) {
      final user = snap.data;
      if (user == null) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(title: const Text('Emergency message')),
          body: const Center(child: Text('Sign in first.')),
        );
      }
      return _ConnectEmergencyContacts(
        key: ValueKey(user.uid),
        service: ConnectService(user.uid),
      );
    },
  );
}

class _ConnectEmergencyContacts extends StatefulWidget {
  const _ConnectEmergencyContacts({super.key, required this.service});
  final ConnectService service;
  @override
  State<_ConnectEmergencyContacts> createState() =>
      _ConnectEmergencyContactsState();
}

class _ConnectEmergencyContactsState extends State<_ConnectEmergencyContacts> {
  late final identity = widget.service.directory
      .doc(widget.service.uid)
      .snapshots();
  late final contacts = widget.service.contacts.limit(51).snapshots();
  Widget unavailable(String text) => Scaffold(
    backgroundColor: Colors.transparent,
    appBar: AppBar(title: const Text('Emergency message')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
              ),
              child: const Text('Open SafeCity Connect'),
            ),
            const Text(
              'For urgent assistance, use the SOS call or SMS options.',
            ),
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: identity,
    builder: (context, snap) {
      if (snap.hasError) {
        return unavailable('Connect unavailable.');
      }
      if (!snap.hasData) {
        return const Scaffold(backgroundColor: Colors.transparent, body: Center(child: CircularProgressIndicator()));
      }
      if (snap.data?.data()?['enabled'] != true) {
        return unavailable('Enable Connect and save trusted contacts first.');
      }
      return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: contacts,
        builder: (context, saved) {
          if (saved.hasError) {
            return unavailable('Contacts unavailable.');
          }
          if (!saved.hasData) {
            return const Scaffold(
              backgroundColor: Colors.transparent,
              body: Center(child: CircularProgressIndicator()),
            );
          }
          final docs = saved.data!.docs
              .where((d) => (d.data()['peer'] as String?)?.isNotEmpty == true)
              .toList();
          if (docs.isEmpty) {
            return unavailable(
              'No linked contacts. Add a SafeCity ID or scan a QR code.',
            );
          }
          return _Broadcast(
            service: widget.service,
            contacts: docs,
            emergency: true,
          );
        },
      );
    },
  );
}
