import 'package:flutter/material.dart';

import '../../../core/auth/staff_session.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import 'staff_picker.dart';

/// Shown when a shop HAS staff but nobody has signed in on this device yet.
///
/// Not dismissible, unlike the cloud sign-in gate: the point of configuring
/// staff is that work gets attributed, and a "continue without picking a name"
/// escape hatch would quietly undo that on the busiest morning. A shop that
/// wants the escape hatch has it — they simply do not add staff, and the app
/// stays in single-user mode.
class StaffLockScreen extends StatelessWidget {
  const StaffLockScreen({super.key, required this.session});

  final StaffSession session;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      key: const Key('staff-lock-screen'),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppDimens.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.lockScreenTitle,
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center),
                const SizedBox(height: AppDimens.s),
                Text(l10n.lockScreenBody,
                    style: theme.textTheme.bodyMedium,
                    textAlign: TextAlign.center),
                const SizedBox(height: AppDimens.l),
                StaffPicker(session: session),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
