import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../billing/data/customer_repository.dart';

/// Create or edit a customer (farmer). Kept minimal and keyboard-first: name is
/// autofocused; phone matters because reminders go out over WhatsApp.
class CustomerFormScreen extends StatefulWidget {
  const CustomerFormScreen({super.key, this.existing});

  final Customer? existing;

  @override
  State<CustomerFormScreen> createState() => _CustomerFormScreenState();
}

class _CustomerFormScreenState extends State<CustomerFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _village = TextEditingController();
  final _notes = TextEditingController();

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final c = widget.existing;
    if (c != null) {
      _name.text = c.name;
      _phone.text = c.phone ?? '';
      _village.text = c.village ?? '';
      _notes.text = c.notes ?? '';
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _village, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final scope = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    String? opt(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    final draft = CustomerDraft(
      name: _name.text.trim(),
      phone: opt(_phone),
      village: opt(_village),
      notes: opt(_notes),
    );
    if (_isEdit) {
      await scope.customers.update(widget.existing!.id, draft);
    } else {
      await scope.customers.create(draft);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.savedToast)));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
          title:
              Text(_isEdit ? l10n.editCustomerTitle : l10n.newCustomerTitle)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppDimens.l, AppDimens.m, AppDimens.l, AppDimens.l),
          children: [
            TextFormField(
              key: const Key('customer-name'),
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: l10n.fieldName),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? l10n.requiredField : null,
            ),
            const SizedBox(height: AppDimens.s),
            TextFormField(
              key: const Key('customer-phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: l10n.fieldCustomerPhone),
            ),
            const SizedBox(height: AppDimens.s),
            TextFormField(
              controller: _village,
              decoration: InputDecoration(labelText: l10n.fieldCustomerVillage),
            ),
            const SizedBox(height: AppDimens.s),
            TextFormField(
              controller: _notes,
              decoration: InputDecoration(labelText: l10n.fieldNotes),
            ),
            const SizedBox(height: AppDimens.l),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('save-customer'),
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
