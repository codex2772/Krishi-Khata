import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../data/local/database.dart';
import '../data/billing_service.dart';
import '../domain/billing.dart';

/// Localised labels for the printed/shared bill. Supplied by the caller (the UI
/// builds these from ARB `AppLocalizations`; tests pass them explicitly), so the
/// pure renderer below stays free of hardcoded UI strings (CLAUDE.md §9).
///
/// IMPORTANT: under the composition scheme none of these labels — nor the data
/// rendered — may contain the token GST/CGST/SGST. In particular
/// [dealerDeclaration] uses the statutory wording ("…not eligible to collect tax
/// on supplies") which mentions *tax*, never *GST*.
class BillLabels {
  final String titleComposition; // e.g. "BILL OF SUPPLY"
  final String titleRegular; // e.g. "TAX INVOICE" (future regular scheme)
  final String dealerDeclaration; // composition declaration (no "GST" token)
  final String billNo;
  final String date;
  final String customer;
  final String phone;
  final String item;
  final String qty;
  final String rate;
  final String amount;
  final String subtotal;
  final String roundOff;
  final String total;
  final String paid;
  final String balance;
  final String thankYou;

  const BillLabels({
    required this.titleComposition,
    required this.titleRegular,
    required this.dealerDeclaration,
    required this.billNo,
    required this.date,
    required this.customer,
    required this.phone,
    required this.item,
    required this.qty,
    required this.rate,
    required this.amount,
    required this.subtotal,
    required this.roundOff,
    required this.total,
    required this.paid,
    required this.balance,
    required this.thankYou,
  });
}

/// One printed line: product name, unit, quantity, per-unit rate and amount.
class BillLine {
  final String name;
  final String unit;
  final int qtyMilli;
  final int unitPricePaise;
  final int amountPaise;
  const BillLine({
    required this.name,
    required this.unit,
    required this.qtyMilli,
    required this.unitPricePaise,
    required this.amountPaise,
  });
}

/// A customer document ready to print (ESC/POS) or share (WhatsApp). Carries no
/// tax fields for a composition bill — `gstPaise` is 0 and the renderer never
/// surfaces tax (CLAUDE.md, task spec).
class BillOfSupply {
  final String scheme;
  final String storeName;
  final String? storeAddress;
  final String? storeGstin;
  final String? fcoLicense;

  final String invoiceNo;
  final String saleDate;

  final String? customerName;
  final String? customerPhone;
  final String? customerVillage;

  final List<BillLine> lines;
  final int subtotalPaise;
  final int gstPaise;
  final int roundOffPaise;
  final int payablePaise;

  final String paymentType;
  final int amountPaidPaise;
  final int balancePaise; // on-credit portion of THIS bill

  const BillOfSupply({
    required this.scheme,
    required this.storeName,
    this.storeAddress,
    this.storeGstin,
    this.fcoLicense,
    required this.invoiceNo,
    required this.saleDate,
    this.customerName,
    this.customerPhone,
    this.customerVillage,
    required this.lines,
    required this.subtotalPaise,
    required this.gstPaise,
    required this.roundOffPaise,
    required this.payablePaise,
    required this.paymentType,
    required this.amountPaidPaise,
    required this.balancePaise,
  });

  bool get isComposition => scheme == GstScheme.composition;
}

/// Load the persisted sale and assemble a [BillOfSupply] for a non-subsidised
/// sale. Reads authoritative amounts back from the `sales` row and joins the
/// store / customer / product names.
Future<BillOfSupply> buildBillOfSupply(
  AppDatabase db, {
  required String storeId,
  required String scheme,
  required SaleResult result,
}) async {
  final sale =
      await (db.select(db.sales)..where((t) => t.id.equals(result.saleId)))
          .getSingle();
  final store =
      await (db.select(db.stores)..where((t) => t.id.equals(storeId)))
          .getSingleOrNull();

  Customer? customer;
  if (result.customerId != null) {
    customer = await (db.select(db.customers)
          ..where((t) => t.id.equals(result.customerId!)))
        .getSingleOrNull();
  }

  final bill = result.bill!;
  final lines = <BillLine>[];
  for (final l in bill.lines) {
    final product = await (db.select(db.products)
          ..where((t) => t.id.equals(l.input.productId)))
        .getSingleOrNull();
    lines.add(BillLine(
      name: product?.name ?? l.input.productId,
      unit: product?.unit ?? '',
      qtyMilli: l.qtyMilli,
      unitPricePaise: l.unitPricePaise,
      amountPaise: l.lineTotalPaise,
    ));
  }

  return BillOfSupply(
    scheme: scheme,
    storeName: store?.name ?? '',
    storeAddress: store?.address,
    storeGstin: store?.gstin,
    fcoLicense: store?.fcoLicense,
    invoiceNo: sale.invoiceNo,
    saleDate: sale.saleDate,
    customerName: customer?.name,
    customerPhone: customer?.phone,
    customerVillage: customer?.village,
    lines: lines,
    subtotalPaise: sale.subtotalPaise,
    gstPaise: sale.gstPaise,
    roundOffPaise: sale.roundOffPaise,
    payablePaise: sale.payablePaise,
    paymentType: sale.paymentType,
    amountPaidPaise: sale.amountPaidPaise,
    balancePaise: sale.payablePaise - sale.amountPaidPaise,
  );
}

/// Thermal receipt width in monospace columns (typical 80mm printer).
const int _cols = 32;

/// Render the bill as an ASCII-safe, monospace receipt string. This single
/// renderer feeds the on-screen preview, the ESC/POS payload and the WhatsApp
/// share text, so what the shopkeeper sees is exactly what prints and shares.
///
/// For a composition bill it emits NO GST/CGST/SGST anywhere and no per-item tax
/// column — only `qty × rate = amount` and the whole-rupee total (task spec).
String renderReceiptText(BillOfSupply doc, BillLabels labels) {
  final b = StringBuffer();
  void center(String s) => b.writeln(_center(s));
  void line() => b.writeln('-' * _cols);

  center(doc.storeName);
  if ((doc.storeAddress ?? '').isNotEmpty) center(doc.storeAddress!);
  if ((doc.fcoLicense ?? '').isNotEmpty) center('FCO: ${doc.fcoLicense}');
  line();

  center(doc.isComposition ? labels.titleComposition : labels.titleRegular);
  if (doc.isComposition) {
    // Statutory composition declaration — mentions "tax", never "GST".
    for (final w in _wrap(labels.dealerDeclaration, _cols)) {
      center(w);
    }
  }
  line();

  b.writeln('${labels.billNo}: ${doc.invoiceNo}');
  b.writeln('${labels.date}: ${doc.saleDate}');
  if ((doc.customerName ?? '').isNotEmpty) {
    final village =
        (doc.customerVillage ?? '').isEmpty ? '' : ' (${doc.customerVillage})';
    b.writeln('${labels.customer}: ${doc.customerName}$village');
    if ((doc.customerPhone ?? '').isNotEmpty) {
      b.writeln('${labels.phone}: ${doc.customerPhone}');
    }
  }
  line();

  for (final l in doc.lines) {
    b.writeln(l.name);
    final left =
        '  ${Quantity(l.qtyMilli).format()} ${l.unit} x ${_money(l.unitPricePaise)}';
    b.writeln(_lr(left, _money(l.amountPaise)));
  }
  line();

  b.writeln(_lr(labels.subtotal, _money(doc.subtotalPaise)));
  // A regular-scheme Tax Invoice would print its GST summary here; a composition
  // Bill of Supply never does.
  if (doc.roundOffPaise != 0) {
    b.writeln(_lr(labels.roundOff, _money(doc.roundOffPaise)));
  }
  b.writeln(_lr(labels.total, _money(doc.payablePaise)));
  b.writeln(_lr(labels.paid, _money(doc.amountPaidPaise)));
  if (doc.balancePaise > 0) {
    b.writeln(_lr(labels.balance, _money(doc.balancePaise)));
  }
  line();
  center(labels.thankYou);

  return b.toString();
}

/// ASCII-safe money for thermal print — the ₹ glyph isn't in the printer's
/// default codepage, so we use "Rs" and Indian grouping via [Money.format].
String _money(int paise) {
  final neg = paise < 0;
  final body = Money(paise.abs()).format(symbol: false);
  return '${neg ? '-' : ''}Rs $body';
}

String _center(String s) {
  if (s.length >= _cols) return s;
  final pad = (_cols - s.length) ~/ 2;
  return '${' ' * pad}$s';
}

/// Left text + right text on one [_cols]-wide row; right-aligned, never overflow.
String _lr(String left, String right) {
  final space = _cols - right.length;
  if (space <= 0) return right;
  final l = left.length > space - 1
      ? left.substring(0, (space - 1).clamp(0, left.length))
      : left;
  return l + ' ' * (_cols - l.length - right.length) + right;
}

List<String> _wrap(String text, int width) {
  final words = text.split(' ');
  final out = <String>[];
  var cur = '';
  for (final w in words) {
    if (cur.isEmpty) {
      cur = w;
    } else if (cur.length + 1 + w.length <= width) {
      cur = '$cur $w';
    } else {
      out.add(cur);
      cur = w;
    }
  }
  if (cur.isNotEmpty) out.add(cur);
  return out;
}
