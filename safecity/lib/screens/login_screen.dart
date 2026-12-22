import '../services/evaluation_firebase.dart';
import '../services/performance_service.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/auth_service.dart';
import '../widgets/auth_layout.dart';
import 'home_screen.dart';
import 'signup_screen.dart';
import '../services/analytics_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _hidden = true, _busy = false;
  String? _error;
  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await PerformanceService.measure(
        PerformanceOperation.login,
        () => FirebaseAuth.instanceFor(app: EvaluationFirebase.app).signInWithEmailAndPassword(
          email: _email.text.trim(),
          password: _password.text,
        ),
      );
      AnalyticsService.log(AnalyticsEvent.loginSuccess);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (_) => false,
      );
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(
          () => _error = switch (e.code) {
            'invalid-credential' ||
            'user-not-found' ||
            'wrong-password' => 'Email or password is incorrect.',
            'network-request-failed' =>
              'Check your internet connection and try again.',
            'too-many-requests' => 'Too many attempts. Please try again later.',
            'user-disabled' => 'This account is disabled.',
            _ => 'Unable to sign in. Please try again.',
          },
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to sign in. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _ResetDialog(initialEmail: _email.text.trim()),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'If an account exists for that email, check your inbox for a reset link.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AuthLayout(
    title: 'Welcome back.',
    subtitle: 'Sign in to your community safety network.',
    child: AutofillGroup(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthField(
              controller: _email,
              label: 'Email address',
              hint: 'you@example.com',
              icon: Icons.mail_outline,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              validator: validateAuthEmail,
              enabled: !_busy,
            ),
            AuthField(
              controller: _password,
              label: 'Password',
              hint: 'Enter your password',
              icon: Icons.lock_outline,
              obscure: _hidden,
              enabled: !_busy,
              autofillHints: const [AutofillHints.password],
              action: TextInputAction.done,
              onSubmitted: (_) => _login(),
              validator: (v) =>
                  v == null || v.isEmpty ? 'Enter your password' : null,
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
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : _reset,
                child: const Text('Forgot password?'),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 8),
            AuthSubmit(label: 'Sign in', busy: _busy, onPressed: _login),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('New to SafeCity?'),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const SignupScreen(),
                          ),
                        ),
                  child: const Text('Create account'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _ResetDialog extends StatefulWidget {
  const _ResetDialog({required this.initialEmail});
  final String initialEmail;
  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  late final TextEditingController _email = TextEditingController(
    text: widget.initialEmail,
  );
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;
  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final email = _email.text.trim();
    try {
      final error = await AuthService().resetPassword(email);
      if (!mounted) return;
      if (error == null || error == 'No account found with this email.') {
        Navigator.pop(context, email);
        return;
      }
      setState(
        () => _error =
            'Could not request a reset link. Check your connection or try again later.',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Unable to request a reset link. Try again later.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reset password'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Enter your account email to request a password reset link.',
          ),
          const SizedBox(height: 16),
          AuthField(
            controller: _email,
            label: 'Email address',
            hint: 'you@example.com',
            icon: Icons.mail_outline,
            keyboardType: TextInputType.emailAddress,
            validator: validateAuthEmail,
            enabled: !_busy,
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _send,
        child: Text(_busy ? 'Sending...' : 'Send link'),
      ),
    ],
  );
}
