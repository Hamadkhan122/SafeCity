import '../services/evaluation_firebase.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/sos_email_contact_service.dart';
import '../widgets/surface_section.dart';

class SosContactPermissionScreen extends StatefulWidget {
  const SosContactPermissionScreen({super.key, this.contactEmail});
  final String? contactEmail;

  @override
  State<SosContactPermissionScreen> createState() =>
      _SosContactPermissionScreenState();
}

class _SosContactPermissionScreenState
    extends State<SosContactPermissionScreen> {
  final _uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
  bool _busy = false;
  String _status = '';
  DateTime? _lastVerification;
  bool get _sameUser =>
      _uid != null && FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == _uid;
  User? get _user => _sameUser ? FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser : null;
  bool get _verified => _user?.emailVerified == true;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _inbox;

  @override
  void initState() {
    super.initState();
    if (_uid != null) _inbox = SosEmailContactService.inbox(_uid);
  }

  Future<void> _run(Future<String> Function() action) async {
    if (_busy || !_sameUser) return;
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      final result = await action();
      if (mounted && _sameUser) setState(() => _status = result);
    } on FirebaseAuthException catch (e) {
      if (mounted && _sameUser) {
        setState(
          () => _status = e.code == 'too-many-requests'
              ? 'Too many email requests. Try again later.'
              : 'Account check failed. Sign in again or retry.',
        );
      }
    } catch (_) {
      if (mounted && _sameUser) {
        setState(
          () => _status = 'Not confirmed. Check your connection and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _refresh() async {
    await _user!.reload().timeout(const Duration(seconds: 8));
    if (!_sameUser) throw StateError('Account changed');
    await _user!.getIdToken(true).timeout(const Duration(seconds: 8));
    return _verified
        ? 'Email verified. Manage trusted contacts below.'
        : 'Open the verification link in your email, then refresh.';
  }

  Future<String> _verification() async {
    final last = _lastVerification;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 60)) {
      return 'A link was requested recently. Check your inbox and spam folder.';
    }
    _lastVerification = DateTime.now();
    await _user!.sendEmailVerification().timeout(const Duration(seconds: 10));
    return 'Verification link requested. Open your email and return here to refresh. No SMS code is needed.';
  }

  Future<String> _request() async {
    final email = widget.contactEmail!;
    final linked = await SosEmailContactService.request(email);
    return linked
        ? 'Online contact approved and ready.'
        : 'Request processed. Ask your contact to verify their email and open Online SOS setup to accept. If not registered or not verified, retry after setup.';
  }

  Future<String> _check() async =>
      (await SosEmailContactService.resolve(widget.contactEmail)) != null
      ? 'Online contact approved and ready.'
      : 'Online approval not confirmed. SMS and calls remain available.';

  Future<void> _decision(String ownerUid, String email, bool accept) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          accept ? 'Accept trusted contact?' : 'Revoke / decline request?',
        ),
        content: Text(
          accept
              ? 'Allow $email to start SOS chats and share emergency updates with you. You can revoke this permission at any time.'
              : 'Stop new online SOS messages and location updates for $email. Previous messages may remain accessible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(accept ? 'Accept' : 'Revoke'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || !_sameUser) return;
    await _run(() async {
      await SosEmailContactService.decide(ownerUid, accept);
      return accept
          ? 'Contact accepted. They can now start a shared SOS.'
          : 'Permission revoked.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    AppBar header() => AppBar(
      title: const Text('Online SOS setup'),
      backgroundColor: colors.surface,
      foregroundColor: colors.onSurface,
      titleTextStyle: theme.textTheme.titleLarge?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w700,
      ),
    );
    if (!_sameUser) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        appBar: header(),
        body: const Center(child: Text('Sign in again.')),
      );
    }
    final target = SosEmailContactService.normalize(widget.contactEmail ?? '');
    final canRequest =
        !_busy &&
        _verified &&
        target != null &&
        target != SosEmailContactService.normalize(_user?.email ?? '');
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: header(),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            SurfaceSection(
              title: '1. Verify your account',
              description:
                  'Use your existing SafeCity account. No phone OTP or manual account ID is needed. Accept trusted contacts once, before an emergency.',
              children: [
                Text(_user?.email ?? 'No account email'),
                const SizedBox(height: 6),
                Text(
                  _verified ? 'Email verified' : 'Email not verified',
                  style: TextStyle(
                    color: _verified ? colors.primary : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                if (!_verified)
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_verification),
                    child: const Text('Send email verification link'),
                  ),
                OutlinedButton(
                  onPressed: _busy ? null : () => _run(_refresh),
                  child: const Text('Refresh account status'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SurfaceSection(
              title: '2. Your emergency contact',
              children: [
                Text(
                  target ??
                      'Add the contact’s registered email in SOS → Edit contact.',
                ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: canRequest ? () => _run(_request) : null,
                  child: const Text('Request online connection'),
                ),
                OutlinedButton(
                  onPressed: canRequest ? () => _run(_check) : null,
                  child: const Text('Check approval'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '3. Incoming trusted contact requests',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            const Text(
              'Accept only people you know. Acceptance enables online receiving for that account.',
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_status),
              ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _inbox,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text(
                    'Requests unavailable. Check your connection or rules deployment.',
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final snap = snapshot.data!;
                if (snap.metadata.isFromCache ||
                    snap.metadata.hasPendingWrites) {
                  return const Text('Waiting for confirmed server requests.');
                }
                if (snap.docs.isEmpty) {
                  return const Text('No incoming requests yet.');
                }
                return Column(
                  children: [
                    for (final doc in snap.docs) ...[
                      Builder(
                        builder: (context) {
                          final data = doc.data();
                          final email = (data['ownerEmail'] ?? '').toString();
                          final status = (data['status'] ?? '').toString();
                          final accepted = status == 'accepted';
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: SurfaceSection(
                              title: email,
                              children: [
                                Text('Status: $status'),
                                Wrap(
                                  spacing: 4,
                                  children: [
                                    if (!accepted)
                                      TextButton(
                                        onPressed:
                                            _busy ||
                                                !_verified ||
                                                data['recipientEmail'] !=
                                                    _user?.email
                                            ? null
                                            : () => _decision(
                                                doc.id,
                                                email,
                                                true,
                                              ),
                                        child: const Text('Accept'),
                                      ),
                                    if (status != 'revoked')
                                      TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () => _decision(
                                                doc.id,
                                                email,
                                                false,
                                              ),
                                        child: Text(
                                          accepted ? 'Revoke' : 'Decline',
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            const Text(
              'SMS and calling remain available without an online connection. Requests are shown in this screen; they do not send a separate email or push invitation.',
            ),
          ],
        ),
      ),
    );
  }
}
