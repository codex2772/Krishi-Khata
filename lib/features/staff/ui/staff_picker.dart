import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/auth/staff_session.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/staff_repository.dart';
import 'staff_labels.dart';

/// Pick a name, type a PIN, and you are the one ringing up the next bill.
///
/// This is the whole of "fast user switching". No Supabase call, no sync
/// reconnect, no restart — the cloud session belongs to the laptop, the staff
/// session belongs to the person. Two taps and four digits is the budget a real
/// counter allows between customers.
///
/// Used in two places with the same body: full-screen when the app is locked,
/// and in a dialog when someone switches mid-shift.
class StaffPicker extends StatefulWidget {
  const StaffPicker({
    super.key,
    required this.session,
    this.onSignedIn,
    this.autofocus = true,
  });

  final StaffSession session;

  /// Called after a successful switch. The lock screen leaves this null (the
  /// app rebuilds itself out of the locked state); the dialog pops itself.
  final VoidCallback? onSignedIn;

  final bool autofocus;

  @override
  State<StaffPicker> createState() => _StaffPickerState();
}

class _StaffPickerState extends State<StaffPicker> {
  final _pin = TextEditingController();
  final _pinFocus = FocusNode();
  StaffData? _selected;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    _pinFocus.dispose();
    super.dispose();
  }

  void _select(StaffData member) {
    setState(() {
      _selected = member;
      _pin.clear();
      _error = null;
    });
    // Someone with no PIN is signed in by the act of choosing their name.
    if (member.pinHash == null) {
      _submit();
    } else {
      _pinFocus.requestFocus();
    }
  }

  Future<void> _submit() async {
    final member = _selected;
    if (member == null || _busy) return;
    final l10n = AppLocalizations.of(context);

    setState(() => _busy = true);
    final result = await widget.session.signIn(
      staffId: member.id,
      pin: _pin.text.isEmpty ? null : _pin.text,
    );
    if (!mounted) return;

    if (result.isOk) {
      setState(() => _busy = false);
      widget.onSignedIn?.call();
      return;
    }
    setState(() {
      _busy = false;
      _error = signInFailureMessage(l10n, result.failure!);
      _pin.clear();
      // An inactive member is a dead end, not a retry — send them back to the
      // list rather than leaving a PIN box they can never satisfy.
      if (result.failure != StaffSignInFailure.wrongPin) _selected = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);

    return StreamBuilder<List<StaffData>>(
      stream: scope.staff.watchActive(),
      builder: (context, snap) {
        final people = snap.data ?? const <StaffData>[];
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (people.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(AppDimens.l),
            child: Text(l10n.staffEmpty, textAlign: TextAlign.center),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: ListView(
                key: const Key('staff-picker-list'),
                shrinkWrap: true,
                children: [
                  for (final member in people)
                    ListTile(
                      key: Key('staff-pick-${member.id}'),
                      selected: _selected?.id == member.id,
                      enabled: !_busy,
                      onTap: () => _select(member),
                      title: Text(member.name),
                      subtitle: Text(roleLabel(l10n, member.role)),
                      // A name with no PIN is one tap away from working; one
                      // with a PIN says so before you touch it.
                      trailing: Icon(
                        member.pinHash == null
                            ? Icons.lock_open_outlined
                            : Icons.lock_outline,
                        size: 18,
                      ),
                    ),
                ],
              ),
            ),
            if (_selected != null && _selected!.pinHash != null) ...[
              const SizedBox(height: AppDimens.m),
              TextField(
                key: const Key('staff-pin-field'),
                controller: _pin,
                focusNode: _pinFocus,
                autofocus: widget.autofocus,
                obscureText: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: l10n.enterPin(_selected!.name),
                  errorText: _error,
                ),
              ),
              const SizedBox(height: AppDimens.m),
              FilledButton(
                key: const Key('staff-pin-submit'),
                onPressed: _busy ? null : _submit,
                child: Text(l10n.signIn),
              ),
            ] else if (_error != null) ...[
              const SizedBox(height: AppDimens.m),
              Text(
                _error!,
                key: const Key('staff-pick-error'),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.error),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// The mid-shift switch. Deliberately a dialog over whatever screen the shop was
/// on, so switching back costs nothing and a half-typed bill survives.
Future<void> showSwitchUserDialog(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  final session = AppScope.of(context).staffSession;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('switch-user-dialog'),
      title: Text(l10n.switchUserTitle),
      content: SizedBox(
        width: 380,
        child: StaffPicker(
          session: session,
          onSignedIn: () => Navigator.of(ctx).pop(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(l10n.cancel),
        ),
      ],
    ),
  );
}
