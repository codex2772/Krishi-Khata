import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/collections_repository.dart';

/// Edit the promise-to-pay date and note for one customer.
///
/// This is the app's only *mutable* collections state, and that is deliberate:
/// a promise that slips must be editable, whereas a ledger row must never be
/// (CLAUDE.md §4). Nothing here writes to `ledger_entries`.
///
/// Returns true when something was saved or cleared.
Future<bool?> showFollowUpEditor(BuildContext context, CollectionRow row) {
  return showDialog<bool>(
    context: context,
    builder: (_) => _FollowUpDialog(row: row),
  );
}

class _FollowUpDialog extends StatefulWidget {
  const _FollowUpDialog({required this.row});

  final CollectionRow row;

  @override
  State<_FollowUpDialog> createState() => _FollowUpDialogState();
}

class _FollowUpDialogState extends State<_FollowUpDialog> {
  late final _promise =
      TextEditingController(text: widget.row.followup?.promiseDate ?? '');
  late final _note =
      TextEditingController(text: widget.row.followup?.note ?? '');
  String? _error;

  @override
  void dispose() {
    _promise.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final navigator = Navigator.of(context);

    final promise = _promise.text.trim();
    if (promise.isNotEmpty && DateTime.tryParse(promise) == null) {
      setState(() => _error = l10n.fieldPromiseDate);
      return;
    }

    await scope.collections.saveFollowup(
      customerId: widget.row.customer.id,
      promiseDate: promise,
      note: _note.text,
    );
    navigator.pop(true);
  }

  Future<void> _clear() async {
    final scope = AppScope.of(context);
    final navigator = Navigator.of(context);
    await scope.collections.clearFollowup(widget.row.customer.id);
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text('${l10n.followUpTitle} · ${widget.row.customer.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('followup-promise'),
              controller: _promise,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.fieldPromiseDate,
                errorText: _error,
              ),
            ),
            const SizedBox(height: AppDimens.m),
            TextField(
              key: const Key('followup-note'),
              controller: _note,
              maxLines: 3,
              decoration: InputDecoration(labelText: l10n.fieldFollowUpNote),
            ),
            if (!widget.row.hasPromise) ...[
              const SizedBox(height: AppDimens.s),
              Text(l10n.noPromiseYet, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.row.followup != null)
          TextButton(
            key: const Key('followup-clear'),
            onPressed: _clear,
            child: Text(l10n.clearFollowUp),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('followup-save'),
          onPressed: _save,
          child: Text(l10n.saveFollowUp),
        ),
      ],
    );
  }
}
