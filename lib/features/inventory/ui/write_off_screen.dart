import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/quantity.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../domain/inventory.dart';

/// Write off stock that cannot legally be sold.
///
/// The result is an append-only NEGATIVE `write_off` movement — never an edit
/// of a stored quantity, never a delete (CLAUDE.md §4). The stock genuinely
/// existed and genuinely left, and the FCO register shows both.
class WriteOffScreen extends StatefulWidget {
  const WriteOffScreen({
    super.key,
    required this.productId,
    required this.productName,
    required this.unit,
    this.batchId,
    this.batchNumber,
    this.reason,
  });

  final String productId;
  final String productName;
  final String unit;
  final String? batchId;
  final String? batchNumber;

  /// Pre-selected when arriving from the near-expiry list, where the reason is
  /// already known.
  final String? reason;

  @override
  State<WriteOffScreen> createState() => _WriteOffScreenState();
}

class _WriteOffScreenState extends State<WriteOffScreen> {
  final _qty = TextEditingController();
  final _note = TextEditingController();
  late String _reason = widget.reason ?? WriteOffReason.expired;
  int _available = 0;
  bool _busy = false;
  String? _error;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _loadAvailable();
    }
  }

  Future<void> _loadAvailable() async {
    final db = AppScope.of(context).db;
    final qty = widget.batchId != null
        ? await db.batchStockMilli(widget.batchId!)
        : await db.productStockMilli(widget.productId);
    if (mounted) setState(() => _available = qty);
  }

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    super.dispose();
  }

  String _reasonLabel(AppLocalizations l10n, String r) => switch (r) {
        WriteOffReason.damaged => l10n.reasonDamaged,
        WriteOffReason.sample => l10n.reasonSample,
        WriteOffReason.other => l10n.reasonOther,
        _ => l10n.reasonExpired,
      };

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    final int qtyMilli;
    try {
      qtyMilli = Quantity.parse(_qty.text).milli;
    } catch (_) {
      setState(() => _error = l10n.requiredField);
      return;
    }
    if (qtyMilli <= 0) {
      setState(() => _error = l10n.requiredField);
      return;
    }
    // Writing off more than exists would drive derived stock negative, which is
    // never a true statement about a shelf.
    if (qtyMilli > _available) {
      setState(() => _error = l10n
          .writeOffTooMuch('${Quantity(_available).format()} ${widget.unit}'));
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    await scope.stock.recordWriteOff(
      productId: widget.productId,
      batchId: widget.batchId,
      qtyMilli: qtyMilli,
      reason: _reason,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
    );
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(l10n.writeOffSaved)));
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.writeOffTitle)),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          Text(widget.productName, style: theme.textTheme.titleMedium),
          if ((widget.batchNumber ?? '').isNotEmpty)
            Text('${l10n.batchLabel} ${widget.batchNumber}',
                style: theme.textTheme.bodySmall),
          const SizedBox(height: AppDimens.s),
          Text(l10n.writeOffHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: AppDimens.l),
          Row(
            children: [
              Text(l10n.availableLabel, style: theme.textTheme.labelSmall),
              const Spacer(),
              Text('${Quantity(_available).format()} ${widget.unit}',
                  style: theme.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('writeoff-qty'),
            controller: _qty,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l10n.fieldWriteOffQty,
              suffixText: widget.unit,
              errorText: _error,
            ),
          ),
          const SizedBox(height: AppDimens.m),
          Text(l10n.fieldWriteOffReason, style: theme.textTheme.labelSmall),
          const SizedBox(height: AppDimens.s),
          SegmentedButton<String>(
            key: const Key('writeoff-reason'),
            segments: [
              for (final r in WriteOffReason.all)
                ButtonSegment(value: r, label: Text(_reasonLabel(l10n, r))),
            ],
            selected: {_reason},
            onSelectionChanged: (s) => setState(() => _reason = s.first),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            key: const Key('writeoff-note'),
            controller: _note,
            decoration: InputDecoration(
              labelText: '${l10n.fieldNote} (${l10n.optional})',
            ),
          ),
          const SizedBox(height: AppDimens.xl),
          FilledButton(
            key: const Key('writeoff-save'),
            style: FilledButton.styleFrom(backgroundColor: khata.overdue),
            onPressed: _busy ? null : _save,
            child: Text(l10n.writeOffAction),
          ),
        ],
      ),
    );
  }
}
