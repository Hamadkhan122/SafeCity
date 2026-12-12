import '../theme/app_appearance.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/sos_push_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/profile_validation.dart';
import '../services/sos_chat_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'login_screen.dart';
import 'my_reports_screen.dart';
import 'settings_screen.dart';
import 'sos_screen.dart';
import 'sos_contact_permission_screen.dart';

String _text(Object? value) => value?.toString().trim() ?? '';

Map<String, dynamic> _contact(Map<String, dynamic> data) {
  final value = data['emergency_contact'];
  if (value is Map) {
    return {'name': _text(value['name']), 'phone': _text(value['phone'])};
  }
  return {};
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final Stream<User?> _auth = FirebaseAuth.instance.authStateChanges();
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  bool _signingOut = false;
  bool _confirming = false;

  ThemeData get _theme => _dark ? AppTheme.dark : AppTheme.light;

  Future<void> _logout() async {
    if (_signingOut || _confirming) return;
    _confirming = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _theme,
        child: AlertDialog(
          title: const Text('Sign out?'),
          content: const Text(
            'You can sign in again to access your reports and account.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
              ),
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
    _confirming = false;
    if (!mounted || confirmed != true) return;
    setState(() => _signingOut = true);
    try {
      await SosPushService.signOut();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _signingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not sign out. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = _theme;
    final colors = theme.colorScheme;
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: theme.scaffoldBackgroundColor,
          foregroundColor: colors.onSurface,
          systemOverlayStyle: _dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          title: Text(
            'Profile',
            style: TextStyle(
              color: colors.onSurface,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          actions: [
            IconButton(
              tooltip: _dark ? 'Light mode' : 'Dark mode',
              onPressed: () => AppAppearance.toggle(context),
              icon: Icon(
                _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: _signingOut
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SettingsScreen()),
                    ),
              icon: const Icon(Icons.settings_outlined),
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: SafeArea(
          top: false,
          child: StreamBuilder<User?>(
            stream: _auth,
            initialData: FirebaseAuth.instance.currentUser,
            builder: (context, snap) {
              final user = snap.data;
              if (_signingOut) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return const Center(child: Text('Account status unavailable.'));
              }
              if (user == null) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                return Center(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                      (_) => false,
                    ),
                    child: const Text('Sign in'),
                  ),
                );
              }
              return _ProfileAccount(
                key: ValueKey(user.uid),
                user: user,
                onLogout: _logout,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ProfileAccount extends StatefulWidget {
  final User user;
  final VoidCallback onLogout;
  const _ProfileAccount({
    super.key,
    required this.user,
    required this.onLogout,
  });

  @override
  State<_ProfileAccount> createState() => _ProfileAccountState();
}

class _ProfileAccountState extends State<_ProfileAccount> {
  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('users').doc(widget.user.uid);
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _profile;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _reports;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _bindStreams();
  }

  void _bindStreams() {
    _profile = _ref.snapshots(includeMetadataChanges: true);
    _reports = FirebaseFirestore.instance
        .collection('reports')
        .where('userId', isEqualTo: widget.user.uid)
        .snapshots(includeMetadataChanges: true);
  }

  void _retry() => setState(_bindStreams);

  Future<void> _edit(Map<String, dynamic> data) async {
    if (_editing) return;
    _editing = true;
    final theme = Theme.of(context);
    try {
      final saved = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: theme.colorScheme.surface,
        builder: (_) => Theme(
          data: theme,
          child: _EditProfileSheet(data: data, uid: widget.user.uid, ref: _ref),
        ),
      );
      if (mounted && saved == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile updated successfully.')),
        );
      }
    } finally {
      _editing = false;
    }
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _profile,
      builder: (context, snapshot) {
        final doc = snapshot.data;
        final data = doc?.data();
        final cached = doc?.metadata.isFromCache ?? false;
        final pending = doc?.metadata.hasPendingWrites ?? false;
        final ready = !snapshot.hasError && !cached && !pending;
        final name = _text(data?['fullName']);
        final authEmail = _text(widget.user.email);
        final email = authEmail.isNotEmpty ? authEmail : _text(data?['email']);
        final phone = _text(data?['phone']);
        final contact = _contact(data ?? {});
        final contactName = _text(contact['name']);
        final contactPhone = _text(contact['phone']);
        final hasContact =
            contactName.isNotEmpty &&
            contactPhone.isNotEmpty &&
            ProfileValidation.phone(contactPhone, required: true) == null;
        final contactLabel = contactName.isEmpty && contactPhone.isEmpty
            ? 'Not set'
            : hasContact
            ? '$contactName · $contactPhone'
            : 'Contact needs attention';
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            _header(name, email),
            const SizedBox(height: 14),
            if (snapshot.hasError)
              _notice(
                'Account information unavailable. Try reconnecting.',
                retry: true,
              )
            else if (doc == null)
              const Padding(
                padding: EdgeInsets.all(12),
                child: LinearProgressIndicator(),
              )
            else if (data == null)
              _notice(
                cached
                    ? 'Profile not available offline.'
                    : 'Profile record not found. Sign in again or contact your project administrator.',
                retry: true,
              )
            else if (cached || pending)
              _notice(
                pending
                    ? 'Profile changes are awaiting server confirmation.'
                    : 'Showing cached profile. Editing needs a server connection.',
                retry: true,
              ),
            const SizedBox(height: 14),
            _sectionTitle(
              'Your activity',
              'Reports submitted with this account',
            ),
            const SizedBox(height: 10),
            _stats(),
            const SizedBox(height: 20),
            _sectionTitle(
              'Account information',
              'Manage your personal details',
            ),
            const SizedBox(height: 10),
            _panel(
              Column(
                children: [
                  _info(
                    Icons.mail_outline,
                    'Sign-in email',
                    email.isEmpty ? 'Unavailable' : email,
                  ),
                  const Divider(),
                  _info(
                    Icons.phone_outlined,
                    'Phone number',
                    data == null
                        ? 'Unavailable'
                        : phone.isEmpty
                        ? 'Not set'
                        : phone,
                  ),
                  const Divider(),
                  _info(
                    Icons.contact_emergency_outlined,
                    'Emergency contact',
                    data == null ? 'Unavailable' : contactLabel,
                    accent: data != null && !hasContact ? colors.error : null,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: data != null && ready
                          ? () => _edit(data)
                          : null,
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit profile'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _sectionTitle('Quick access', 'Your account and safety tools'),
            const SizedBox(height: 10),
            _panel(
              Column(
                children: [
                  _action(
                    Icons.receipt_long_outlined,
                    'My reports',
                    'View your submitted incidents',
                    () => _open(const MyReportsScreen()),
                  ),
                  const Divider(),
                  _action(
                    Icons.contact_emergency_outlined,
                    'Emergency contact',
                    hasContact
                        ? 'Manage contact and SOS tools'
                        : 'Set up your emergency contact',
                    () => _open(const SosScreen()),
                  ),
                  if (const bool.fromEnvironment(
                    'SAFECITY_CONTACT_APPROVAL',
                  )) ...[
                    const Divider(),
                    _action(
                      Icons.verified_user_outlined,
                      'Trusted SOS Contacts',
                      'Manage emergency chat permissions',
                      () => _open(const SosContactPermissionScreen()),
                    ),
                  ],
                  const Divider(),
                  _action(
                    Icons.settings_outlined,
                    'Settings',
                    'Manage app preferences',
                    () => _open(const SettingsScreen()),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: widget.onLogout,
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.error,
                side: BorderSide(color: colors.error),
              ),
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
            const SizedBox(height: 12),
            Text(
              'SafeCity · Community safety',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
          ],
        );
      },
    );
  }

  Widget _header(String name, String email) {
    final display = name.isNotEmpty ? name : 'SafeCity user';
    final initialSource = name.isNotEmpty ? name : email;
    final initial = initialSource.isEmpty
        ? 'U'
        : String.fromCharCode(initialSource.runes.first).toUpperCase();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: AppColors.brandGradient,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.shield_outlined,
                color: Colors.white70,
                size: 18,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'YOUR SAFECITY ACCOUNT',
                  style: TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    letterSpacing: 1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              CircleAvatar(
                radius: 32,
                backgroundColor: Colors.white.withValues(alpha: .16),
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 26,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      display,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (email.isNotEmpty)
                      Text(
                        email,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'Stay informed. Look out for your community.',
            style: TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 3),
      Text(
        subtitle,
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );

  Widget _panel(Widget child) => Card(
    child: Padding(padding: const EdgeInsets.all(14), child: child),
  );

  Widget _notice(String message, {bool retry = false}) => _panel(
    Row(
      children: [
        Icon(Icons.info_outline, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(child: Text(message, style: const TextStyle(fontSize: 12))),
        if (retry)
          IconButton(
            tooltip: 'Retry loading',
            onPressed: _retry,
            icon: const Icon(Icons.refresh),
          ),
      ],
    ),
  );

  Widget _info(IconData icon, String label, String value, {Color? accent}) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Icon(icon, color: accent ?? colors.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    color: accent ?? colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: colors.primary.withValues(alpha: .10),
        foregroundColor: colors.primary,
        child: Icon(icon),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }

  Widget _stats() => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: _reports,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _notice('Report statistics unavailable.', retry: true);
      }
      final snap = snapshot.data;
      if (snap == null) return _panel(const LinearProgressIndicator());
      final cached =
          snap.metadata.isFromCache || snap.metadata.hasPendingWrites;
      if (cached && snap.docs.isEmpty) {
        return _notice(
          'No cached report statistics. Connect to refresh.',
          retry: true,
        );
      }
      final stats = ProfileReportStats.fromStatuses(
        snap.docs.map((doc) => doc.data()['status']),
      );
      final dark = Theme.of(context).brightness == Brightness.dark;
      final colors = Theme.of(context).colorScheme;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: _metric(
              'Total reports',
              stats.total,
              Icons.article_outlined,
              colors.primary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _metric(
                  'Verified',
                  stats.verified,
                  Icons.verified_outlined,
                  dark ? const Color(0xFF86EFAC) : AppColors.success,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _metric(
                  'Rejected',
                  stats.rejected,
                  Icons.cancel_outlined,
                  dark ? const Color(0xFFFCA5A5) : AppColors.danger,
                ),
              ),
            ],
          ),
          if (stats.other + stats.partial > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${stats.other + stats.partial} legacy or unrecognized reports',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
              ),
            ),
          if (cached)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Cached or pending report data',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
              ),
            ),
        ],
      );
    },
  );

  Widget _metric(String label, int count, IconData icon, Color color) => _panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(height: 12),
        Text(
          '$count',
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontSize: 26,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

class _EditProfileSheet extends StatefulWidget {
  final Map<String, dynamic> data;
  final String uid;
  final DocumentReference<Map<String, dynamic>> ref;
  const _EditProfileSheet({
    required this.data,
    required this.uid,
    required this.ref,
  });

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _contactName;
  late final TextEditingController _contactPhone;
  late final bool _existingContact;
  bool _saving = false;
  bool _unconfirmed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final contact = _contact(widget.data);
    _name = TextEditingController(text: _text(widget.data['fullName']));
    _phone = TextEditingController(text: _text(widget.data['phone']));
    _contactName = TextEditingController(text: _text(contact['name']));
    _contactPhone = TextEditingController(text: _text(contact['phone']));
    _existingContact =
        _contactName.text.isNotEmpty || _contactPhone.text.isNotEmpty;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _contactName.dispose();
    _contactPhone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _unconfirmed || !_form.currentState!.validate()) return;
    if (FirebaseAuth.instance.currentUser?.uid != widget.uid) {
      setState(
        () =>
            _error = 'Your session changed. Close this form and sign in again.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    final contactName = _contactName.text.trim();
    final contactPhone = _contactPhone.text.trim();
    try {
      // Update only editable fields on the existing account. Dotted keys
      // preserve any additional emergency-contact metadata.
      await widget.ref
          .update({
            'fullName': name,
            'phone': phone,
            'phoneKey': SosChatService.phoneKey(phone),
            if (contactName.isNotEmpty) 'emergency_contact.name': contactName,
            if (contactPhone.isNotEmpty)
              'emergency_contact.phone': contactPhone,
          })
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _unconfirmed = true;
        _error =
            'Save not confirmed. It may sync later. Close this form and check your profile before retrying.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            'Could not save profile. Check your connection and account permissions.';
      });
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    IconData icon,
    String? Function(String?) validator, {
    bool phone = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !_saving && !_unconfirmed,
      validator: validator,
      keyboardType: phone ? TextInputType.phone : TextInputType.name,
      textInputAction: TextInputAction.next,
      textCapitalization: phone
          ? TextCapitalization.none
          : TextCapitalization.words,
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: !_saving,
      child: DefaultTextStyle(
        style: (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
          color: colors.onSurface,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Form(
                key: _form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Edit profile',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    Text(
                      'Your sign-in email is managed by Firebase Authentication.',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 18),
                    _field(
                      _name,
                      'Full name',
                      Icons.person_outline,
                      ProfileValidation.name,
                    ),
                    _field(
                      _phone,
                      'Phone number',
                      Icons.phone_outlined,
                      (v) => ProfileValidation.phone(v),
                      phone: true,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Emergency contact',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Enter both a name and a valid phone number. Existing contacts can be changed here.',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _field(
                      _contactName,
                      'Contact name',
                      Icons.person_outline,
                      (v) => ProfileValidation.contactName(
                        v,
                        _contactPhone.text,
                        existingContact: _existingContact,
                      ),
                    ),
                    _field(
                      _contactPhone,
                      'Contact phone',
                      Icons.phone_in_talk_outlined,
                      (v) => ProfileValidation.contactPhone(
                        v,
                        _contactName.text,
                        existingContact: _existingContact,
                      ),
                      phone: true,
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _error!,
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                    FilledButton.icon(
                      onPressed: _saving || _unconfirmed ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check),
                      label: Text(_saving ? 'Saving...' : 'Save changes'),
                    ),
                    TextButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
