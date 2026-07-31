import '../../../core/money/gst.dart';
import '../../../core/money/quantity.dart';
import '../../../core/money/rounding.dart';
import 'billing.dart';

/// One requested sale line, before computation. Money is paise, quantity is
/// base-unit milli, gst rate is basis points (CLAUDE.md §1-3) — never floats.
class SaleLineInput {
  final String productId;

  /// Chosen batch (FEFO default in the UI). Nullable when a product has no
  /// batches yet — the sale still records a stock-out against the product.
  final String? batchId;

  /// Quantity sold in base-unit milli (whole packs and loose kg reconcile
  /// exactly, CLAUDE.md §2). Must be > 0.
  final int qtyMilli;

  /// Per-base-unit price in paise. Under the composition scheme this is
  /// **GST-inclusive** (the price the farmer pays); no tax is added on top.
  final int unitPricePaise;

  /// Product's GST rate in basis points. Kept on the line for the data model
  /// and the future regular-scheme migration, but under composition it is
  /// **never charged or displayed** to the customer (CLAUDE.md §8).
  final int gstRateBp;

  const SaleLineInput({
    required this.productId,
    this.batchId,
    required this.qtyMilli,
    required this.unitPricePaise,
    required this.gstRateBp,
  });
}

/// A computed line: the requested input plus its resolved money amounts.
///
/// - `taxablePaise` is the line amount (`qty × rate`, rounded once, CLAUDE.md §3).
/// - `gstPaise` is 0 under composition; the added tax under the regular scheme.
/// - `lineTotalPaise = taxablePaise + gstPaise`.
class ComputedLine {
  final SaleLineInput input;
  final int taxablePaise;
  final int gstPaise;
  final int lineTotalPaise;

  const ComputedLine({
    required this.input,
    required this.taxablePaise,
    required this.gstPaise,
    required this.lineTotalPaise,
  });

  int get qtyMilli => input.qtyMilli;
  int get unitPricePaise => input.unitPricePaise;
}

/// The fully computed bill. Invariant (CLAUDE.md §3):
/// `subtotalPaise + gstPaise + roundOffPaise == payablePaise`, always — and for
/// composition `gstPaise == 0`, so it reduces to `subtotal + roundOff == payable`.
class ComputedBill {
  final String scheme;
  final List<ComputedLine> lines;
  final int subtotalPaise; // Σ line amounts (taxable)
  final int gstPaise; // Σ gst (0 under composition)
  final int roundOffPaise; // ± to reach a whole rupee
  final int payablePaise; // whole-rupee amount actually collected

  const ComputedBill({
    required this.scheme,
    required this.lines,
    required this.subtotalPaise,
    required this.gstPaise,
    required this.roundOffPaise,
    required this.payablePaise,
  });

  bool get isComposition => scheme == GstScheme.composition;
}

/// Compute a bill from its lines under the given GST [scheme]. This is the ONE
/// place the scheme branch lives (CLAUDE.md §8) — widgets never decide tax.
///
/// - **composition**: prices are GST-inclusive; NO tax is added and none is
///   surfaced. Each line amount = `round(qty × rate / 1000)`.
/// - **regular** (future): the entered price is tax-exclusive and GST is added
///   on top per [GstLineTax.exclusive], producing a Tax Invoice.
///
/// Both paths finish with the single whole-rupee round-off (CLAUDE.md §3).
ComputedBill computeBill({
  required String scheme,
  required List<SaleLineInput> lines,
}) {
  final composition = scheme == GstScheme.composition;
  final computed = <ComputedLine>[];
  var subtotal = 0;
  var gstTotal = 0;

  for (final l in lines) {
    final amount = lineAmountPaise(Quantity(l.qtyMilli), l.unitPricePaise);
    if (composition) {
      // Composition dealer never charges GST — the line amount IS the total.
      computed.add(ComputedLine(
        input: l,
        taxablePaise: amount,
        gstPaise: 0,
        lineTotalPaise: amount,
      ));
      subtotal += amount;
    } else {
      final tax =
          GstLineTax.exclusive(taxablePaise: amount, rateBp: l.gstRateBp);
      computed.add(ComputedLine(
        input: l,
        taxablePaise: amount,
        gstPaise: tax.gstPaise,
        lineTotalPaise: tax.totalPaise,
      ));
      subtotal += amount;
      gstTotal += tax.gstPaise;
    }
  }

  final grand = subtotal + gstTotal;
  final ro = Rounding.billRoundOff(grand);
  return ComputedBill(
    scheme: scheme,
    lines: computed,
    subtotalPaise: subtotal,
    gstPaise: gstTotal,
    roundOffPaise: ro.roundOffPaise,
    payablePaise: ro.payablePaise,
  );
}
