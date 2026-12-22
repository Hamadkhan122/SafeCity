import '../services/evaluation_firebase.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/sos_chat_service.dart';
import '../widgets/auth_layout.dart';
import 'home_screen.dart';
import 'login_screen.dart';
import '../services/analytics_service.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});
  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _hidden = true, _confirmHidden = true, _busy = false, _terms = false;
  String? _error;
  String? _pendingUid;
  Map<String, dynamic>? _pendingProfile;

  @override
  void dispose() {
    for (final controller in [_name, _email, _phone, _password, _confirm]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _signup() async {
    if (_busy) return;
    if (_pendingUid == null) {
      if (!_form.currentState!.validate()) return;
      if (!_terms) {
        setState(() => _error = 'Please accept the terms to continue.');
        return;
      }
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_pendingUid == null) {
        final name = _name.text.trim();
        final email = _email.text.trim();
        final phone = _phone.text.trim();
        final credential = await FirebaseAuth.instanceFor(app: EvaluationFirebase.app)
            .createUserWithEmailAndPassword(
              email: email,
              password: _password.text,
            );
        final uid = credential.user!.uid;
        AnalyticsService.log(AnalyticsEvent.signupSuccess);
        _pendingUid = uid;
        _pendingProfile = {
          'uid': uid,
          'fullName': name,
          'email': email,
          'phone': phone,
          'phoneKey': SosChatService.phoneKey(phone),
          'createdAt': Timestamp.now(),
        };
      }
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != _pendingUid) {
        throw StateError('Registration session changed');
      }
      await FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
          .collection(EvaluationFirebase.collectionPath('users'))
          .doc(_pendingUid!)
          .set(_pendingProfile!, SetOptions(merge: true));
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (_) => false,
      );
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(
          () => _error = switch (e.code) {
            'email-already-in-use' =>
              'This email is already registered. Try signing in.',
            'invalid-email' => 'Enter a valid email address.',
            'weak-password' => 'Choose a stronger password.',
            'network-request-failed' =>
              'Check your internet connection and try again.',
            'too-many-requests' => 'Too many attempts. Try again later.',
            _ => 'Unable to create account. Please try again.',
          },
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _pendingUid == null
              ? 'Unable to create account. Please try again.'
              : 'Account created, but profile setup is incomplete. Tap Retry profile setup.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _strength(BuildContext context) {
    final p = _password.text;
    final score = p.isEmpty
        ? 0
        : (p.length >= 8 ? 1 : 0) +
              (p.length >= 12 ? 1 : 0) +
              (RegExp(r'[A-Z]').hasMatch(p) && RegExp(r'[a-z]').hasMatch(p)
                  ? 1
                  : 0) +
              (RegExp(r'[0-9]').hasMatch(p) &&
                      RegExp(r'[^a-zA-Z0-9\s]').hasMatch(p)
                  ? 1
                  : 0);
    final colors = [
      const Color(0xFFDC2626),
      const Color(0xFFDC2626),
      const Color(0xFFB45309),
      const Color(0xFF2563EB),
      const Color(0xFF15803D),
    ];
    final color = colors[score];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: List.generate(
            4,
            (i) => Expanded(
              child: Container(
                height: 4,
                margin: EdgeInsets.only(right: i == 3 ? 0 : 5),
                decoration: BoxDecoration(
                  color: i < score
                      ? color
                      : Theme.of(context).colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          p.isEmpty
              ? 'Use at least 8 characters.'
              : '${['Very weak', 'Weak', 'Fair', 'Good', 'Strong'][score]} • Password strength estimate',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: p.isEmpty ? null : color),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final editable = !_busy && _pendingUid == null;
    return PopScope(
      canPop: !_busy && _pendingUid == null,
      child: AuthLayout(
        title: 'Create your account.',
        subtitle: 'Join a safer, connected community.',
        showBack: editable,
        child: AutofillGroup(
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AuthField(
                  controller: _name,
                  label: 'Full name',
                  hint: 'Your full name',
                  icon: Icons.person_outline,
                  enabled: editable,
                  autofillHints: const [AutofillHints.name],
                  validator: (v) => (v?.trim().length ?? 0) < 3
                      ? 'Enter at least 3 characters'
                      : null,
                ),
                AuthField(
                  controller: _email,
                  label: 'Email address',
                  hint: 'you@example.com',
                  icon: Icons.mail_outline,
                  enabled: editable,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  validator: validateAuthEmail,
                ),
                AuthField(
                  controller: _phone,
                  label: 'Phone number',
                  hint: '03XXXXXXXXX',
                  icon: Icons.phone_outlined,
                  enabled: editable,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumberNational],
                  validator: (v) =>
                      !RegExp(r'^03[0-9]{9}$').hasMatch(v?.trim() ?? '')
                      ? 'Enter an 11-digit Pakistani mobile number'
                      : null,
                ),
                AuthField(
                  controller: _password,
                  label: 'Password',
                  hint: 'Create a password',
                  icon: Icons.lock_outline,
                  enabled: editable,
                  obscure: _hidden,
                  autofillHints: const [AutofillHints.newPassword],
                  onChanged: (_) => setState(() {}),
                  validator: (v) =>
                      (v?.length ?? 0) < 8 ? 'Use at least 8 characters' : null,
                  suffix: IconButton(
                    tooltip: _hidden ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _hidden = !_hidden),
                    icon: Icon(
                      _hidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                _strength(context),
                AuthField(
                  controller: _confirm,
                  label: 'Confirm password',
                  hint: 'Repeat password',
                  icon: Icons.lock_outline,
                  enabled: editable,
                  obscure: _confirmHidden,
                  action: TextInputAction.done,
                  validator: (v) => v != _password.text || (v?.isEmpty ?? true)
                      ? 'Passwords do not match'
                      : null,
                  suffix: IconButton(
                    tooltip: _confirmHidden ? 'Show password' : 'Hide password',
                    onPressed: () =>
                        setState(() => _confirmHidden = !_confirmHidden),
                    icon: Icon(
                      _confirmHidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                CheckboxListTile(
                  value: _terms,
                  onChanged: editable
                      ? (v) => setState(() => _terms = v ?? false)
                      : null,
                  title: const Text(
                    'I agree to the Terms & Conditions and Privacy Policy',
                  ),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                AuthSubmit(
                  label: _pendingUid == null
                      ? 'Create account'
                      : 'Retry profile setup',
                  busy: _busy,
                  onPressed: _signup,
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Already registered?'),
                    TextButton(
                      onPressed: editable
                          ? () {
                              if (Navigator.canPop(context)) {
                                Navigator.pop(context);
                              } else {
                                Navigator.pushReplacement(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const LoginScreen(),
                                  ),
                                );
                              }
                            }
                          : null,
                      child: const Text('Sign in'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
