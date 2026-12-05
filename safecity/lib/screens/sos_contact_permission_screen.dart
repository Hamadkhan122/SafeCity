import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/sos_contact_permission_service.dart';
import '../services/sos_trusted_contact_service.dart';

class SosContactPermissionScreen extends StatefulWidget {
  const SosContactPermissionScreen({super.key});

  @override
  State<SosContactPermissionScreen> createState() =>
      _SosContactPermissionScreenState();
}

class _SosContactPermissionScreenState
    extends State<SosContactPermissionScreen> {
  final _controller = TextEditingController();
  final _uid = FirebaseAuth.instance.currentUser?.uid;
  final _phoneController = TextEditingController();
  bool _busy = false;
  String _status = '';

  Future<void> _execute(String action) async {
    if (_busy) return;

    final ownerUid = _controller.text.trim();

    if (_uid == null ||
        FirebaseAuth.instance.currentUser?.uid != _uid ||
        !SosContactPermissionService.validUid(ownerUid) ||
        ownerUid == _uid) {
      setState(() {
        _status = 'Enter a valid contact account ID.';
      });
      return;
    }

    setState(() {
      _busy = true;
      _status = '';
    });

    try {
      if (action == 'approve') {
        await SosContactPermissionService.approve(ownerUid);
      } else if (action == 'revoke') {
        await SosContactPermissionService.revoke(ownerUid);
      }

      final approved = await SosContactPermissionService.isApproved(
        recipientUid: _uid,
        ownerUid: ownerUid,
      );

      if (!mounted) return;

      setState(() {
        _status = approved ? 'Contact approved.' : 'Contact is not approved.';
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _status = 'Operation not confirmed. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _linkContact({bool remove = false}) async {
    if (_busy ||
        _uid == null ||
        FirebaseAuth.instance.currentUser?.uid != _uid) {
      return;
    }

    setState(() {
      _busy = true;
      _status = '';
    });

    try {
      if (remove) {
        await SosTrustedContactService.clear();
      } else {
        await SosTrustedContactService.save(
          contactUid: _controller.text.trim(),
          phone: _phoneController.text.trim(),
        );
      }

      if (!mounted) return;

      setState(() {
        _status = remove
            ? 'Trusted contact link removed.'
            : 'Emergency chat contact linked successfully.';
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _status =
            'Unable to complete the operation. '
            'Check the account ID, phone number and approval.';
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
    _phoneController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Trusted SOS Contacts')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Icon(Icons.verified_user_outlined, size: 64),
            const SizedBox(height: 16),
            Text(
              'Secure Emergency Communication',
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            const Text(
              'Approve only people you know and trust. '
              'Confirm their SafeCity account ID directly.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    const Text('Your SafeCity ID'),
                    const SizedBox(height: 8),
                    SelectableText(_uid ?? 'Not signed in'),
                    TextButton.icon(
                      onPressed: _uid == null
                          ? null
                          : () async {
                              await Clipboard.setData(
                                ClipboardData(text: _uid),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Account ID copied'),
                                ),
                              );
                            },
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy ID'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _controller,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Trusted person account ID',
                prefixIcon: Icon(Icons.person_outline),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : () => _execute('approve'),
              icon: const Icon(Icons.verified_user),
              label: const Text('Approve Contact'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _execute('check'),
              child: const Text('Check Approval Status'),
            ),
            TextButton(
              onPressed: _busy ? null : () => _execute('revoke'),
              child: const Text('Revoke Approval'),
            ),
            const Divider(),
            const SizedBox(height: 12),
            Text(
              'Link My Emergency Contact',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Enter your emergency contact account ID above. '
              'Your contact must approve your account first. '
              'Use the same phone number saved in SOS settings.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phoneController,
              enabled: !_busy,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Emergency contact phone',
                prefixIcon: Icon(Icons.phone_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : () => _linkContact(),
              icon: const Icon(Icons.link),
              label: const Text('Link Emergency Contact'),
            ),
            TextButton(
              onPressed: _busy ? null : () => _linkContact(remove: true),
              child: const Text('Remove Linked Contact'),
            ),
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            Text(_status, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
