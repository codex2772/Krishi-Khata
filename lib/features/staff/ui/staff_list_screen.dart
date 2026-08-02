import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/auth/permissions.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import 'role_matrix_screen.dart';
import 'staff_advances_screen.dart';
import 'staff_form_screen.dart';
import 'staff_labels.dart';

/// The roster. Reached from Settings, gated on `staff.manage`.
///
/// Deactivated members stay listed, greyed, below the active ones. They are not
/// removed because their name is on every row they ever wrote — the roster is
/// partly a historical record, not only a list of who works here today.
class StaffListScreen extends StatelessWidget {
  const StaffListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final canManage = scope.staffSession.can(Perm.staffManage);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.staffTitle),
        actions: [
          if (scope.staffSession.can(Perm.staffAdvanceManage))
            IconButton(
              key: const Key('open-staff-advances'),
              tooltip: l10n.advancesTitle,
              icon: const Icon(Icons.currency_rupee),
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const StaffAdvancesScreen())),
            ),
          IconButton(
            key: const Key('open-role-matrix'),
            tooltip: l10n.roleMatrixTitle,
            icon: const Icon(Icons.rule_outlined),
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const RoleMatrixScreen())),
          ),
        ],
      ),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              key: const Key('add-staff'),
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const StaffFormScreen())),
              icon: const Icon(Icons.person_add_alt),
              label: Text(l10n.addStaff),
            )
          : null,
      body: StreamBuilder<List<StaffData>>(
        stream: scope.staff.watchAll(),
        builder: (context, snap) {
          final people = snap.data ?? const <StaffData>[];
          if (snap.connectionState == ConnectionState.waiting &&
              !snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (people.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(AppDimens.xl),
              child: Text(l10n.staffEmpty,
                  key: const Key('staff-empty'),
                  textAlign: TextAlign.center),
            );
          }
          return ListView.builder(
            itemCount: people.length,
            itemBuilder: (context, i) => _StaffTile(
              member: people[i],
              canManage: canManage,
            ),
          );
        },
      ),
    );
  }
}

class _StaffTile extends StatelessWidget {
  const _StaffTile({required this.member, required this.canManage});

  final StaffData member;
  final bool canManage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);

    final subtitle = [
      roleLabel(l10n, member.role),
      if (member.pinHash == null) l10n.staffNoPin,
      if (!member.isActive) l10n.staffInactive,
    ].join('  ·  ');

    return ListTile(
      key: Key('staff-row-${member.id}'),
      enabled: canManage,
      leading: Icon(
        member.isActive ? Icons.person_outline : Icons.person_off_outlined,
        color: member.isActive ? null : theme.disabledColor,
      ),
      title: Text(member.name),
      subtitle: Text(subtitle),
      trailing: canManage
          ? TextButton(
              key: Key('staff-toggle-${member.id}'),
              onPressed: () async {
                await scope.staff.setActive(member.id, !member.isActive);
                // Switching yourself off should take effect immediately, not at
                // the next restart.
                await scope.staffSession.refreshPermissions();
              },
              child: Text(member.isActive
                  ? l10n.staffDeactivate
                  : l10n.staffActivate),
            )
          : null,
      onTap: canManage
          ? () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => StaffFormScreen(existing: member)))
          : null,
    );
  }
}
