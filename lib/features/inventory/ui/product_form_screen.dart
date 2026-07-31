import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/gst.dart';
import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/product_repository.dart';
import '../domain/inventory.dart';

/// Create/edit a product. Fast-add ergonomics: name is autofocused, GST defaults
/// from config (not hardcoded), and "Save & add another" keeps the form open.
class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({super.key, this.existing});

  /// When non-null, edit this product instead of creating a new one.
  final Product? existing;

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _nameHi = TextEditingController();
  final _hsn = TextEditingController();
  final _barcode = TextEditingController();
  final _gstPercent = TextEditingController();
  final _packSize = TextEditingController();
  final _mrp = TextEditingController();
  final _salePrice = TextEditingController();
  final _reorder = TextEditingController();

  String _category = ProductCategory.fertilizer;
  String _unit = Units.kg;
  bool _requiresLicense = false;
  bool _subsidized = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    if (p != null) {
      _name.text = p.name;
      _nameHi.text = p.nameHi ?? '';
      _hsn.text = p.hsnCode ?? '';
      _barcode.text = p.barcode ?? '';
      _gstPercent.text = bpToPercentString(p.gstRateBp);
      _packSize.text =
          p.packSizeMilli == null ? '' : Quantity(p.packSizeMilli!).format();
      _mrp.text =
          p.mrpPaise == null ? '' : Money(p.mrpPaise!).format(symbol: false);
      _salePrice.text = p.salePricePaise == null
          ? ''
          : Money(p.salePricePaise!).format(symbol: false);
      _reorder.text = p.reorderLevelMilli == null
          ? ''
          : Quantity(p.reorderLevelMilli!).format();
      _category = p.category;
      _unit = p.unit;
      _requiresLicense = p.requiresPesticideLicense;
      _subsidized = p.isSubsidizedFertilizer;
    } else {
      // Default GST comes from runtime config, never hardcoded (CLAUDE.md §8).
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadGstDefault());
    }
  }

  Future<void> _loadGstDefault() async {
    final bp =
        await AppScope.of(context).config.getInt(ConfigKeys.defaultGstRateBp);
    if (bp != null && mounted && _gstPercent.text.isEmpty) {
      setState(() => _gstPercent.text = bpToPercentString(bp));
    }
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _nameHi,
      _hsn,
      _barcode,
      _gstPercent,
      _packSize,
      _mrp,
      _salePrice,
      _reorder,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  ProductDraft _buildDraft() {
    int? paise(TextEditingController c) =>
        c.text.trim().isEmpty ? null : Money.parseRupees(c.text).paise;
    int? milli(TextEditingController c) =>
        c.text.trim().isEmpty ? null : Quantity.parse(c.text).milli;
    String? opt(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();

    return ProductDraft(
      name: _name.text.trim(),
      nameHi: opt(_nameHi),
      category: _category,
      hsnCode: opt(_hsn),
      barcode: opt(_barcode),
      gstRateBp: parsePercentToBp(_gstPercent.text),
      unit: _unit,
      packSizeMilli: milli(_packSize),
      mrpPaise: paise(_mrp),
      salePricePaise: paise(_salePrice),
      reorderLevelMilli: milli(_reorder),
      requiresPesticideLicense: _requiresLicense,
      isSubsidizedFertilizer: _subsidized,
    );
  }

  Future<void> _save({required bool addAnother}) async {
    if (!_formKey.currentState!.validate()) return;
    final scope = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final draft = _buildDraft();

    if (_isEdit) {
      await scope.products.update(widget.existing!.id, draft);
    } else {
      await scope.products.create(draft);
    }
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.savedToast)));

    if (addAnother && !_isEdit) {
      // Keep the form open for rapid entry; reset the identity fields, keep
      // category/unit/gst as sensible sticky defaults.
      _name.clear();
      _nameHi.clear();
      _hsn.clear();
      _barcode.clear();
      _mrp.clear();
      _salePrice.clear();
      _packSize.clear();
      _reorder.clear();
      _formKey.currentState!.reset();
      FocusScope.of(context).requestFocus(_nameFocus);
    } else {
      Navigator.of(context).pop(true);
    }
  }

  final _nameFocus = FocusNode();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? l10n.editProduct : l10n.addProduct)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppDimens.l, AppDimens.m, AppDimens.l, AppDimens.l),
          children: [
            TextFormField(
              controller: _name,
              focusNode: _nameFocus,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: l10n.fieldName),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? l10n.requiredField : null,
            ),
            const SizedBox(height: AppDimens.s),
            TextFormField(
              controller: _nameHi,
              decoration: InputDecoration(labelText: l10n.fieldNameHi),
            ),
            const SizedBox(height: AppDimens.s),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: InputDecoration(labelText: l10n.fieldCategory),
              items: [
                for (final c in ProductCategory.all)
                  DropdownMenuItem(
                      value: c, child: Text(_categoryLabel(l10n, c))),
              ],
              onChanged: (v) => setState(() => _category = v ?? _category),
            ),
            const SizedBox(height: AppDimens.s),
            Row(children: [
              Expanded(
                child: TextFormField(
                  controller: _gstPercent,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: l10n.fieldGstPercent),
                  validator: _validatePercent(l10n),
                ),
              ),
              const SizedBox(width: AppDimens.m),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _unit,
                  decoration: InputDecoration(labelText: l10n.fieldUnit),
                  items: [
                    for (final u in Units.common)
                      DropdownMenuItem(value: u, child: Text(u)),
                  ],
                  onChanged: (v) => setState(() => _unit = v ?? _unit),
                ),
              ),
            ]),
            const SizedBox(height: AppDimens.s),
            Row(children: [
              Expanded(
                child: TextFormField(
                  controller: _hsn,
                  decoration: InputDecoration(labelText: l10n.fieldHsn),
                ),
              ),
              const SizedBox(width: AppDimens.m),
              Expanded(
                child: TextFormField(
                  controller: _barcode,
                  decoration: InputDecoration(labelText: l10n.fieldBarcode),
                ),
              ),
            ]),
            const SizedBox(height: AppDimens.s),
            Row(children: [
              Expanded(
                child: TextFormField(
                  controller: _mrp,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: l10n.fieldMrp),
                  validator: _validateRupeesOptional(l10n),
                ),
              ),
              const SizedBox(width: AppDimens.m),
              Expanded(
                child: TextFormField(
                  controller: _salePrice,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: l10n.fieldSalePrice),
                  validator: _validateRupeesOptional(l10n),
                ),
              ),
            ]),
            const SizedBox(height: AppDimens.s),
            Row(children: [
              Expanded(
                child: TextFormField(
                  controller: _packSize,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: l10n.fieldPackSize),
                  validator: _validateQtyOptional(l10n),
                ),
              ),
              const SizedBox(width: AppDimens.m),
              Expanded(
                child: TextFormField(
                  controller: _reorder,
                  keyboardType: TextInputType.number,
                  decoration:
                      InputDecoration(labelText: l10n.fieldReorderLevel),
                  validator: _validateQtyOptional(l10n),
                ),
              ),
            ]),
            const SizedBox(height: AppDimens.m),
            // Flags grouped in one hairline-bordered block — no chunky tiles.
            Container(
              decoration: BoxDecoration(
                border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant),
                borderRadius: AppDimens.cardRadius,
              ),
              child: Column(
                children: [
                  _SwitchRow(
                    label: l10n.fieldRequiresPesticideLicense,
                    value: _requiresLicense,
                    onChanged: (v) => setState(() => _requiresLicense = v),
                  ),
                  Divider(
                      height: 1,
                      color: Theme.of(context).colorScheme.outlineVariant),
                  _SwitchRow(
                    label: l10n.fieldIsSubsidized,
                    value: _subsidized,
                    onChanged: (v) => setState(() => _subsidized = v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppDimens.m),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => _save(addAnother: false),
                child: Text(l10n.save),
              ),
            ),
            if (!_isEdit)
              TextButton(
                onPressed: () => _save(addAnother: true),
                child: Text(l10n.saveAndAddAnother),
              ),
          ],
        ),
      ),
    );
  }

  String? Function(String?) _validatePercent(AppLocalizations l10n) => (v) {
        if (v == null || v.trim().isEmpty) return l10n.requiredField;
        try {
          parsePercentToBp(v);
          return null;
        } on FormatException {
          return l10n.requiredField;
        }
      };

  String? Function(String?) _validateRupeesOptional(AppLocalizations l10n) =>
      (v) {
        if (v == null || v.trim().isEmpty) return null;
        try {
          Money.parseRupees(v);
          return null;
        } on FormatException {
          return l10n.requiredField;
        }
      };

  String? Function(String?) _validateQtyOptional(AppLocalizations l10n) => (v) {
        if (v == null || v.trim().isEmpty) return null;
        try {
          Quantity.parse(v);
          return null;
        } on FormatException {
          return l10n.requiredField;
        }
      };
}

/// A compact label + switch row (~40px), for grouping product flags without a
/// chunky SwitchListTile.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow(
      {required this.label, required this.value, required this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppDimens.m, AppDimens.xs, AppDimens.s, AppDimens.xs),
        child: Row(
          children: [
            Expanded(
                child:
                    Text(label, style: Theme.of(context).textTheme.bodyMedium)),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

String _categoryLabel(AppLocalizations l10n, String category) {
  switch (category) {
    case ProductCategory.fertilizer:
      return l10n.catFertilizer;
    case ProductCategory.pesticide:
      return l10n.catPesticide;
    case ProductCategory.seed:
      return l10n.catSeed;
    case ProductCategory.micronutrient:
      return l10n.catMicronutrient;
    default:
      return category;
  }
}
