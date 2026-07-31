import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/supplier_repository.dart';

/// Add or edit a distributor. Name is the only required field — a shop often
/// knows the name long before it has the GSTIN.
class SupplierFormScreen extends StatefulWidget {
  const SupplierFormScreen({super.key, this.existing});

  final Supplier? existing;

  @override
  State<SupplierFormScreen> createState() => _SupplierFormScreenState();
}

class _SupplierFormScreenState extends State<SupplierFormScreen> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _phone = TextEditingController(text: widget.existing?.phone ?? '');
  late final _gstin = TextEditingController(text: widget.existing?.gstin ?? '');

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _gstin.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    if (_name.text.trim().isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.requiredField)));
      return;
    }
    final draft = SupplierDraft(
      name: _name.text,
      phone: _phone.text.trim().isEmpty ? null : _phone.text,
      gstin: _gstin.text.trim().isEmpty ? null : _gstin.text,
    );

    if (widget.existing == null) {
      await scope.suppliers.create(draft);
    } else {
      await scope.suppliers.update(widget.existing!.id, draft);
    }
    messenger.showSnackBar(SnackBar(content: Text(l10n.savedToast)));
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final editing = widget.existing != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? l10n.editSupplierTitle : l10n.newSupplierTitle),
        actions: [
          TextButton(
            key: const Key('supplier-save'),
            onPressed: _save,
            child: Text(l10n.save),
          ),
        ],
      ),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          TextField(
            key: const Key('supplier-name'),
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(labelText: l10n.fieldSupplierName),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('supplier-phone'),
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: '${l10n.fieldCustomerPhone} (${l10n.optional})',
            ),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('supplier-gstin'),
            controller: _gstin,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: '${l10n.fieldGstin} (${l10n.optional})',
            ),
          ),
        ],
      ),
    );
  }
}
