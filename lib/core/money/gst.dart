import 'rounding.dart';

/// Parse a user-entered GST percent (e.g. "5", "2.5", "18") into integer basis
/// points (1% = 100 bp), max 2 decimals. "5" -> 500, "2.5" -> 250. No floats.
int parsePercentToBp(String input) {
  final s = input.trim();
  final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) throw FormatException('Not a valid GST percent: "$input"');
  final whole = int.parse(m.group(1)!);
  final frac = m.group(2);
  final fracBp = frac == null ? 0 : int.parse(frac.padRight(2, '0'));
  return whole * 100 + fracBp;
}

/// Render basis points back as a percent string, trailing zeros trimmed.
/// 500 -> "5", 250 -> "2.5".
String bpToPercentString(int bp) {
  final whole = bp ~/ 100;
  final frac = bp % 100;
  if (frac == 0) return '$whole';
  final f = frac.toString().padLeft(2, '0').replaceFirst(RegExp(r'0+$'), '');
  return '$whole.$f';
}

/// GST computation on integer paise with integer basis-point rates
/// (CLAUDE.md §3). 5% GST == `rateBp = 500`. No floats anywhere.
class GstLineTax {
  /// Taxable value (line amount) in paise.
  final int taxablePaise;

  /// Total GST in paise for this line.
  final int gstPaise;

  /// Split halves; `cgstPaise + sgstPaise == gstPaise` exactly.
  final int cgstPaise;
  final int sgstPaise;

  const GstLineTax({
    required this.taxablePaise,
    required this.gstPaise,
    required this.cgstPaise,
    required this.sgstPaise,
  });

  int get totalPaise => taxablePaise + gstPaise;

  /// Tax-exclusive GST on a line: tax is added on top of [taxablePaise].
  factory GstLineTax.exclusive({
    required int taxablePaise,
    required int rateBp,
  }) {
    final gst = Rounding.divRound(taxablePaise * rateBp, 10000);
    // Split so the two halves sum exactly to gst (odd paise → CGST).
    final cgst = Rounding.divRound(gst, 2);
    final sgst = gst - cgst;
    return GstLineTax(
      taxablePaise: taxablePaise,
      gstPaise: gst,
      cgstPaise: cgst,
      sgstPaise: sgst,
    );
  }
}

/// Roll-up of a whole bill: sum of lines + GST, then the whole-rupee round-off
/// so that `subtotal + gst + roundOff == payable` (CLAUDE.md §3).
class BillTotals {
  final int subtotalPaise; // Σ taxable
  final int gstPaise; // Σ gst
  final int roundOffPaise; // ± to reach a whole rupee
  final int payablePaise; // whole-rupee amount actually collected

  const BillTotals({
    required this.subtotalPaise,
    required this.gstPaise,
    required this.roundOffPaise,
    required this.payablePaise,
  });

  static BillTotals fromLines(Iterable<GstLineTax> lines) {
    var subtotal = 0;
    var gst = 0;
    for (final l in lines) {
      subtotal += l.taxablePaise;
      gst += l.gstPaise;
    }
    final grand = subtotal + gst;
    final ro = Rounding.billRoundOff(grand);
    return BillTotals(
      subtotalPaise: subtotal,
      gstPaise: gst,
      roundOffPaise: ro.roundOffPaise,
      payablePaise: ro.payablePaise,
    );
  }
}
