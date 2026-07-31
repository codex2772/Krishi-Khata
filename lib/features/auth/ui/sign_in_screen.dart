import 'package:flutter/material.dart';

import '../../../core/auth/session_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';

/// Sign-in gate, shown only when a backend is configured and no session exists.
///
/// It is deliberately **not** a wall: "Continue offline" dismisses it and the
/// app runs on the local DB exactly as before. Offline-first means a shop with a
/// dead connection still bills, and that must not depend on a password.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = l10n.signInEmptyFields);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Signing in is what starts sync — SessionController owns that rule.
      await widget.session.signIn(email: email, password: password);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.syncStarted)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = l10n.signInFailed(_reason(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Surface the provider's message without leaking a Dart type name at the user.
  static String _reason(Object e) {
    final text = e.toString();
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppDimens.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.appTitle, style: theme.textTheme.headlineSmall),
                const SizedBox(height: AppDimens.s),
                Text(l10n.signInSubtitle, style: theme.textTheme.bodySmall),
                const SizedBox(height: AppDimens.xl),
                TextField(
                  key: const Key('signin-email'),
                  controller: _email,
                  autofocus: true,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.username],
                  decoration: InputDecoration(labelText: l10n.email),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: AppDimens.m),
                TextField(
                  key: const Key('signin-password'),
                  controller: _password,
                  obscureText: true,
                  enabled: !_busy,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(labelText: l10n.password),
                  onSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppDimens.m),
                  Text(
                    _error!,
                    key: const Key('signin-error'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: AppDimens.xl),
                FilledButton(
                  key: const Key('signin-submit'),
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox(
                          height: 16,
                          width: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(l10n.signIn),
                ),
                const SizedBox(height: AppDimens.s),
                TextButton(
                  key: const Key('signin-offline'),
                  onPressed: _busy ? null : widget.session.continueOffline,
                  child: Text(l10n.signInContinueOffline),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
