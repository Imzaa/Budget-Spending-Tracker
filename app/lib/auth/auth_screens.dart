import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/design_components.dart';

/// Sign-in screen. Shown until a Supabase session exists.
///
/// Typing-bug note: this screen deliberately uses ONE set of
/// controllers per mode, plain OutlineInputBorder fields, and no
/// custom TextInputFormatters / restartInput calls. Aggressive IME
/// restarts mid-typing (the previous fix attempt) are what caused
/// text to jump and reappear on Android keyboards.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.onSwitchToRegister});

  final VoidCallback? onSwitchToRegister;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _busy = false;
  bool _obscure = true;
  bool _canResendConfirmation = false;
  DateTime? _resendAvailableAt;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
      _canResendConfirmation = false;
    });
    try {
      final response = await Supabase.instance.client.auth.signInWithPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
      if (!mounted) return;
      if (response.session == null) {
        setState(() {
          _error =
              'Sign-in did not return a session. Confirm your email first.';
          _canResendConfirmation = true;
        });
      }
      // Session present: main.dart's auth listener routes into the app.
    } on AuthApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyAuthError(e);
        _canResendConfirmation = e.code == 'email_not_confirmed';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendConfirmation() async {
    if (_busy || _isResendCoolingDown) return;
    final email = _emailController.text.trim();
    if (!_emailRegex.hasMatch(email)) {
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
        _info =
            'Confirmation email resent to $email. Check your inbox '
            '(and spam folder).';
      });
    } on AuthApiException catch (e) {
      if (mounted) setState(() => _error = friendlyAuthError(e));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _isResendCoolingDown =>
      _resendAvailableAt != null &&
      DateTime.now().isBefore(_resendAvailableAt!);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: AuthLayout(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: BudgetMark(size: 58)),
                    const SizedBox(height: 12),
                    Text(
                      'Your money. Your move.',
                      style: theme.textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Sign in to continue',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 32),
                    TextFormField(
                      controller: _emailController,
                      decoration: _decoration(
                        context,
                        label: 'Email',
                        icon: Icons.mail_outline,
                      ),
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      validator: validateEmail,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscure,
                      decoration: _decoration(
                        context,
                        label: 'Password',
                        icon: Icons.lock_outline,
                        suffix: IconButton(
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      validator: validatePassword,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: 24),
                    if (_error != null) ...[
                      _MessageBanner(text: _error!, isError: true),
                      const SizedBox(height: 12),
                    ],
                    if (_info != null) ...[
                      _MessageBanner(text: _info!, isError: false),
                      const SizedBox(height: 12),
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
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Sign in'),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: _busy ? null : widget.onSwitchToRegister,
                      child: const Text('New here? Create an account'),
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

/// Registration screen — same structure, its own controllers, name
/// field, sign-up flow with confirmation-email handling.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key, this.onSwitchToLogin});

  final VoidCallback? onSwitchToLogin;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    try {
      final response = await Supabase.instance.client.auth.signUp(
        email: email,
        password: _passwordController.text,
        data: name.isEmpty ? null : {'display_name': name},
      );
      if (!mounted) return;
      if (response.session == null) {
        // Supabase returns 200 + empty identities when the email is
        // already registered under confirmation flow.
        final alreadyExists =
            response.user != null &&
            (response.user!.identities?.isEmpty ?? false);
        if (alreadyExists) {
          setState(
            () => _error =
                'An account with this email already exists. Sign in instead.',
          );
        } else {
          setState(() {
            _info =
                'Account created. Open the confirmation link we emailed '
                'to $email, then sign in.';
          });
        }
      }
      // Session present (confirmation disabled): auth listener routes on.
    } on AuthApiException catch (e) {
      if (mounted) setState(() => _error = friendlyAuthError(e));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: AuthLayout(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: BudgetMark(size: 58)),
                    const SizedBox(height: 12),
                    Text(
                      'Create your account',
                      style: theme.textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 32),
                    TextFormField(
                      controller: _nameController,
                      decoration: _decoration(
                        context,
                        label: 'Name (optional)',
                        icon: Icons.person_outline,
                      ),
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.name],
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _emailController,
                      decoration: _decoration(
                        context,
                        label: 'Email',
                        icon: Icons.mail_outline,
                      ),
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      validator: validateEmail,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscure,
                      decoration: _decoration(
                        context,
                        label: 'Password (min. 6 characters)',
                        icon: Icons.lock_outline,
                        suffix: IconButton(
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.newPassword],
                      validator: validatePassword,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: 24),
                    if (_error != null) ...[
                      _MessageBanner(text: _error!, isError: true),
                      const SizedBox(height: 12),
                    ],
                    if (_info != null) ...[
                      _MessageBanner(text: _info!, isError: false),
                      const SizedBox(height: 12),
                    ],
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Create account'),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: _busy ? null : widget.onSwitchToLogin,
                      child: const Text('Already have an account? Sign in'),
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

/// Hosts the login/register screens while signed out. Each mode is a
/// separate widget with its own controllers — switching modes fully
/// disposes the previous form's state, so no controller/IME state
/// ever leaks between login and register.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _showRegister = false;

  @override
  Widget build(BuildContext context) {
    return _showRegister
        ? RegisterScreen(
            onSwitchToLogin: () => setState(() => _showRegister = false),
          )
        : LoginScreen(
            onSwitchToRegister: () => setState(() => _showRegister = true),
          );
  }
}

// --- shared helpers ---

InputDecoration _decoration(
  BuildContext context, {
  required String label,
  required IconData icon,
  Widget? suffix,
}) {
  return InputDecoration(
    labelText: label,
    prefixIcon: Icon(icon),
    suffixIcon: suffix,
  );
}

class _MessageBanner extends StatelessWidget {
  const _MessageBanner({required this.text, required this.isError});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.info_outline,
            color: isError
                ? scheme.onErrorContainer
                : scheme.onSecondaryContainer,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: isError
                    ? scheme.onErrorContainer
                    : scheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

String? validateEmail(String? value) {
  final email = value?.trim() ?? '';
  if (email.isEmpty) return 'Email is required';
  if (!_emailRegex.hasMatch(email)) return 'Enter a valid email address';
  return null;
}

String? validatePassword(String? value) {
  if (value == null || value.isEmpty) return 'Password is required';
  if (value.length < 6) return 'Password must be at least 6 characters';
  return null;
}

String friendlyAuthError(AuthApiException e) {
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
      return 'Email rate limit reached — only a few confirmation emails '
          'are sent per hour. The link you already received is still valid; '
          'wait a few minutes before requesting another.';
    default:
      return e.message;
  }
}
