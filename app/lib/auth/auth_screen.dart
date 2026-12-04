import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/android_ime_guard.dart';

/// Sign-in / sign-up screen. Shown until a Supabase session exists.
/// PowerSync connects in the background after sign-in; sync problems are
/// surfaced by the app shell, not by this screen.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _isSignUp = false;
  bool _busy = false;
  bool _canResendConfirmation = false;
  // Resend cooldown — Supabase allows only a few auth emails per hour;
  // a 60-second client-side throttle keeps the user from tripping the
  // server-side email rate limit.
  DateTime? _resendAvailableAt;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return 'Email is required';
    final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);
    return ok ? null : 'Enter a valid email address';
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return 'Password is required';
    if (value.length < 6) return 'Password must be at least 6 characters';
    return null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
      _canResendConfirmation = false;
      _resendAvailableAt = null;
    });
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final auth = Supabase.instance.client.auth;
    try {
      if (_isSignUp) {
        final response = await auth.signUp(
          email: email,
          password: password,
          data: name.isEmpty ? null : {'display_name': name},
        );
        if (!mounted) return;
        if (response.session == null) {
          // When email confirmation is enabled and the email is already
          // registered, Supabase returns 200 with an empty identities list
          // instead of throwing user_already_exists.
          final alreadyExists = response.user != null &&
              (response.user!.identities?.isEmpty ?? false);
          if (alreadyExists) {
            setState(() {
              _error =
                  'An account with this email already exists. Sign in instead.';
              _isSignUp = false;
            });
          } else {
            // Account created, email confirmation pending.
            setState(() {
              _info = 'Account created. Open the confirmation link we emailed '
                  'to $email, then sign in below.';
              _canResendConfirmation = true;
              _isSignUp = false;
            });
          }
        }
        // If a session came back (confirmation disabled), the auth-state
        // listener in main.dart takes the user into the app.
      } else {
        final response = await auth.signInWithPassword(
          email: email,
          password: password,
        );
        if (!mounted) return;
        if (response.session == null) {
          setState(() {
            _error = 'Sign-in did not return a session. Confirm your email '
                'first and try again.';
            _canResendConfirmation = true;
          });
        }
      }
    } on AuthApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _friendlyAuthError(e);
        _canResendConfirmation = e.code == 'email_not_confirmed';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendConfirmation() async {
    if (_busy || _isResendCoolingDown) return;
    final email = _emailController.text.trim();
    if (_validateEmail(email) != null) {
      setState(() => _error = 'Enter your email address first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await Supabase.instance.client.auth.resend(
        type: OtpType.signup,
        email: email,
      );
      if (!mounted) return;
      setState(() {
        _resendAvailableAt = DateTime.now().add(const Duration(seconds: 60));
        _info = 'Confirmation email resent to $email. Check your inbox '
            '(and spam folder).';
      });
    } on AuthApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = _friendlyAuthError(e));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _isResendCoolingDown =>
      _resendAvailableAt != null && DateTime.now().isBefore(_resendAvailableAt!);

  String _friendlyAuthError(AuthApiException e) {
    switch (e.code) {
      case 'invalid_credentials':
        return 'Wrong email or password. If you just registered, confirm '
            'your email first.';
      case 'email_not_confirmed':
        return 'Please confirm your email first — check your inbox '
            '(and spam folder) for the confirmation link.';
      case 'user_already_exists':
      case 'email_exists':
        return 'An account with this email already exists. Sign in instead.';
      case 'weak_password':
        return 'Password is too weak — use at least 6 characters.';
      case 'over_request_rate_limit':
      case 'over_email_send_rate_limit':
        return 'Email rate limit reached — Supabase only sends a few '
            'confirmation emails per hour. Wait a few minutes (or up to an '
            'hour) before trying again. The confirmation link you already '
            'received is still valid.';
      default:
        return e.message;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Budget Tracking',
                      style: Theme.of(context).textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 32),
                    if (_isSignUp) ...[
                      TextFormField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          labelText: 'Name (optional)',
                          border: OutlineInputBorder(),
                        ),
                        textCapitalization: TextCapitalization.words,
                        autocorrect: false,
                        enableSuggestions: false,
                        enableIMEPersonalizedLearning: false,
                        enableInlinePrediction: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                        inputFormatters: [
                          AntiResurrectionInputFormatter.forController(
                            _nameController,
                          ),
                        ],
                        autofillHints: const [AutofillHints.name],
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _emailController,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: isAndroid
                          ? TextInputType.visiblePassword
                          : TextInputType.emailAddress,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      enableInlinePrediction: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      inputFormatters: [
                        AntiResurrectionInputFormatter.forController(
                          _emailController,
                        ),
                      ],
                      autofillHints: const [AutofillHints.email],
                      validator: _validateEmail,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Password',
                        border: OutlineInputBorder(),
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      enableInlinePrediction: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      inputFormatters: [
                        AntiResurrectionInputFormatter.forController(
                          _passwordController,
                        ),
                      ],
                      autofillHints: const [AutofillHints.password],
                      validator: _validatePassword,
                      onFieldSubmitted: (_) => _busy ? null : _submit(),
                    ),
                    const SizedBox(height: 24),
                    if (_error != null) ...[
                      Text(
                        _error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_info != null) ...[
                      Text(_info!),
                      const SizedBox(height: 16),
                    ],
                    if (_canResendConfirmation) ...[
                      OutlinedButton(
                        onPressed: (_busy || _isResendCoolingDown)
                            ? null
                            : _resendConfirmation,
                        child: _isResendCoolingDown
                            ? Text(
                                'Resend available in '
                                '${_resendAvailableAt!.difference(DateTime.now()).inSeconds + 1}s',
                              )
                            : const Text('Resend confirmation email'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_isSignUp ? 'Create account' : 'Sign in'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _isSignUp = !_isSignUp;
                                _error = null;
                                _info = null;
                                _canResendConfirmation = false;
                                _resendAvailableAt = null;
                              }),
                      child: Text(_isSignUp
                          ? 'Already have an account? Sign in'
                          : 'New here? Create an account'),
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
