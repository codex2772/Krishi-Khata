import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/auth/permissions.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/staff_repository.dart';
import 'staff_labels.dart';

/// Create or edit a staff member.
///
/// The PIN is handled apart from the rest of the form: leaving it blank on an
/// edit keeps the existing one. Correcting somebody's phone number must never
/// be able to silently lock them out.
class StaffFormScreen extends StatefulWidget {
  const StaffFormScreen({super.key, this.existing});

  final StaffData? existing;

  @override
  State<StaffFormScreen> createState() => _StaffFormScreenState();
}

class _StaffFormScreenState extends State<StaffFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _pin = TextEditingController();
  final _pinConfirm = TextEditingController();

  late String _role;
  late bool _active;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final s = widget.existing;
    _role = s?.role ?? StaffRole.biller;
    _active = s?.isActive ?? true;
    if (s != null) {
      _name.text = s.name;
      _phone.text = s.phone ?? '';
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _pin, _pinConfirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final scope = AppScope.of(context);
    final l10n = AppLocalizations.of(context);

    final draft = StaffDraft(
      name: _name.text.trim(),
      role: _role,
      phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      isActive: _active,
      authUserId: widget.existing?.authUserId,
    );
    final pin = _pin.text.trim();

    if (_isEdit) {
      await scope.staff.update(widget.existing!.id, draft);
      if (pin.isNotEmpty) await scope.staff.setPin(widget.existing!.id, pin);
    } else {
      await scope.staff.create(draft, pin: pin.isEmpty ? null : pin);
    }

    // The first staff member flips the app out of single-user mode; a role
    // change may alter what the signed-in person may do. Both are the session's
    // business, so re-read it rather than waiting for a restart.
    await scope.staffSession.refreshPermissions();

    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.staffSaved)));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final hint = roleHint(l10n, _role);

    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? l10n.editStaff : l10n.addStaff)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppDimens.l, AppDimens.m, AppDimens.l, AppDimens.l),
          children: [
            TextFormField(
              key: const Key('staff-name'),
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: l10n.fieldStaffName),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? l10n.requiredField : null,
            ),
            const SizedBox(height: AppDimens.s),
            TextFormField(
              key: const Key('staff-phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: l10n.fieldStaffPhone),
            ),
            const SizedBox(height: AppDimens.s),
            DropdownButtonFormField<String>(
              key: const Key('staff-role'),
              initialValue: _role,
              decoration: InputDecoration(labelText: l10n.fieldStaffRole),
              items: [
                for (final r in StaffRole.all)
                  DropdownMenuItem(value: r, child: Text(roleLabel(l10n, r))),
              ],
              onChanged: (v) => setState(() => _role = v ?? _role),
            ),
            if (hint != null) ...[
              const SizedBox(height: AppDimens.xs),
              Text(hint, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: AppDimens.s),
            SwitchListTile(
              key: const Key('staff-active'),
              contentPadding: EdgeInsets.zero,
              value: _active,
              onChanged: (v) => setState(() => _active = v),
              title: Text(l10n.fieldStaffActive),
            ),
            const Divider(),
            TextFormField(
              key: const Key('staff-pin'),
              controller: _pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: l10n.fieldStaffPin,
                helperText:
                    _isEdit ? l10n.staffPinHint : l10n.staffPinSetHint,
                helperMaxLines: 3,
              ),
              validator: (v) {
                final pin = (v ?? '').trim();
                if (pin.isEmpty) return null; // keep existing / no PIN
                if (pin.length < StaffRepository.minPinLength) {
                  return l10n.staffPinTooShort;
                }
                return null;
              },
            ),
            const SizedBox(height: AppDimens.s),
            TextFormField(
              key: const Key('staff-pin-confirm'),
              controller: _pinConfirm,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration:
                  InputDecoration(labelText: l10n.fieldStaffPinConfirm),
              validator: (v) => (v ?? '').trim() == _pin.text.trim()
                  ? null
                  : l10n.staffPinMismatch,
            ),
            const SizedBox(height: AppDimens.l),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('save-staff'),
                onPressed: _save,
                child: Text(l10n.save),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
