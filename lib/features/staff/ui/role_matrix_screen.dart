import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/auth/permissions.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import 'staff_labels.dart';

/// Edit the role → permission matrix.
///
/// This screen is the visible face of CLAUDE.md §8: what a "biller" may do is
/// configuration, not a rule baked into the software. The rows it writes are the
/// same rows the Postgres policies consult, so a box unticked here becomes a
/// server refusal once it syncs — not merely a hidden button.
///
/// The offline note is not decoration either. On a shop laptop with no backend,
/// this matrix is applied by the app alone. Saying so on the screen is the
/// honest version of the promise (docs/DECISIONS.md §24).
class RoleMatrixScreen extends StatelessWidget {
  const RoleMatrixScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final canManage = scope.staffSession.can(Perm.staffManage);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.roleMatrixTitle)),
      body: StreamBuilder<Map<String, Set<String>>>(
        stream: scope.roles.watchMatrix(),
        builder: (context, snap) {
          final matrix = snap.data ?? const <String, Set<String>>{};
          if (snap.connectionState == ConnectionState.waiting &&
              !snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          // Roles the shop actually has rows for, plus the seeded three, so a
          // custom role added directly in the matrix still shows up here.
          final roles = <String>{...StaffRole.all, ...matrix.keys}.toList();

          return ListView(
            padding: const EdgeInsets.all(AppDimens.l),
            children: [
              Text(l10n.roleMatrixHint, style: theme.textTheme.bodySmall),
              const SizedBox(height: AppDimens.s),
              Text(
                l10n.roleMatrixOfflineNote,
                key: const Key('role-matrix-offline-note'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: AppDimens.l),
              for (final role in roles)
                _RoleSection(
                  role: role,
                  held: matrix[role] ?? const <String>{},
                  canManage: canManage,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _RoleSection extends StatelessWidget {
  const _RoleSection({
    required this.role,
    required this.held,
    required this.canManage,
  });

  final String role;
  final Set<String> held;
  final bool canManage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final hint = roleHint(l10n, role);

    return Card(
      margin: const EdgeInsets.only(bottom: AppDimens.m),
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(roleLabel(l10n, role), style: theme.textTheme.titleMedium),
            if (hint != null) ...[
              const SizedBox(height: AppDimens.xs),
              Text(hint, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: AppDimens.s),
            for (final permission in Perm.all)
              CheckboxListTile(
                key: Key('perm-$role-$permission'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: held.contains(permission),
                onChanged: canManage
                    ? (v) async {
                        await scope.roles
                            .setGranted(role, permission, v ?? false);
                        await scope.staffSession.refreshPermissions();
                      }
                    : null,
                title: Text(permissionLabel(l10n, permission)),
              ),
          ],
        ),
      ),
    );
  }
}
