import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/licence_repository.dart';
import '../domain/licence.dart';
import 'licence_list_screen.dart' show licenceTypeLabel;

class LicenceFormScreen extends StatefulWidget {
  const LicenceFormScreen({super.key, this.existing});

  final License? existing;

  @override
  State<LicenceFormScreen> createState() => _LicenceFormScreenState();
}

class _LicenceFormScreenState extends State<LicenceFormScreen> {
  late String _type = widget.existing?.type ?? LicenceType.fertilizer;
  late final _number =
      TextEditingController(text: widget.existing?.number ?? '');
  late final _authority =
      TextEditingController(text: widget.existing?.issuingAuthority ?? '');
  late final _issued =
      TextEditingController(text: widget.existing?.issuedDate ?? '');
  late final _expiry =
      TextEditingController(text: widget.existing?.expiryDate ?? '');
  String? _error;

  @override
  void dispose() {
    _number.dispose();
    _authority.dispose();
    _issued.dispose();
    _expiry.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    if (_number.text.trim().isEmpty) {
      setState(() => _error = l10n.requiredField);
      return;
    }
    for (final field in [_issued, _expiry]) {
      final v = field.text.trim();
      if (v.isNotEmpty && DateTime.tryParse(v) == null) {
        setState(() => _error = l10n.fieldLicenceExpiry);
        return;
      }
    }

    final draft = LicenceDraft(
      type: _type,
      number: _number.text,
      issuingAuthority: _authority.text,
      issuedDate: _issued.text,
      expiryDate: _expiry.text,
    );
    if (widget.existing == null) {
      await scope.licences.create(draft);
    } else {
      await scope.licences.update(widget.existing!.id, draft);
    }
    messenger.showSnackBar(SnackBar(content: Text(l10n.savedToast)));
    navigator.pop(true);
  }

  Future<void> _delete() async {
    final scope = AppScope.of(context);
    final navigator = Navigator.of(context);
    await scope.licences.softDelete(widget.existing!.id);
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final editing = widget.existing != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? l10n.editLicenceTitle : l10n.newLicenceTitle),
        actions: [
          if (editing)
            IconButton(
              key: const Key('licence-delete'),
              tooltip: l10n.cancel,
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
          TextButton(
            key: const Key('licence-save'),
            onPressed: _save,
            child: Text(l10n.save),
          ),
        ],
      ),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          Text(l10n.fieldLicenceType,
              style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: AppDimens.s),
          SegmentedButton<String>(
            key: const Key('licence-type'),
            segments: [
              for (final t in LicenceType.all)
                ButtonSegment(value: t, label: Text(licenceTypeLabel(l10n, t))),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('licence-number'),
            controller: _number,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.fieldLicenceNumber,
              errorText: _error,
            ),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('licence-authority'),
            controller: _authority,
            decoration: InputDecoration(
              labelText: '${l10n.fieldIssuingAuthority} (${l10n.optional})',
            ),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            controller: _issued,
            decoration: InputDecoration(
              labelText: '${l10n.fieldIssuedDate} (${l10n.optional})',
            ),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('licence-expiry'),
            controller: _expiry,
            decoration: InputDecoration(labelText: l10n.fieldLicenceExpiry),
          ),
        ],
      ),
    );
  }
}
