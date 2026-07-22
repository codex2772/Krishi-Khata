import 'bill_of_supply.dart';

/// Minimal ESC/POS encoder for an 80mm thermal printer. Turns a rendered receipt
/// string into the byte stream a printer understands: initialise, print body,
/// feed, cut. Kept tiny and dependency-free so the "Bill of Supply" template is
/// unit-testable (bytes contain the item/total text and, for composition, NO
/// GST/CGST/SGST — task spec).
class EscPos {
  const EscPos._();

  static const int _esc = 0x1B;
  static const int _gs = 0x1D;
  static const int _lf = 0x0A;

  /// Encode a full receipt: `ESC @` (init), the [receiptText], three line feeds,
  /// then `GS V 0` (full cut).
  static List<int> encodeReceipt(String receiptText) {
    final out = <int>[];
    out.addAll([_esc, 0x40]); // ESC @ — initialise printer
    out.addAll(_encodeText(receiptText));
    out.addAll([_lf, _lf, _lf]); // feed past the tear bar
    out.addAll([_gs, 0x56, 0x00]); // GS V 0 — full cut
    return out;
  }

  /// Convenience: render the [doc] to text with [labels], then encode it.
  static List<int> encodeBillOfSupply(BillOfSupply doc, BillLabels labels) =>
      encodeReceipt(renderReceiptText(doc, labels));

  /// Encode text for the printer's single-byte codepage. The receipt renderer
  /// keeps content ASCII (money as "Rs", primary product names); any character
  /// outside 0x00–0xFF (e.g. Devanagari) is replaced with '?' — the documented
  /// thermal-codepage limitation for MVP.
  static List<int> _encodeText(String text) {
    final bytes = <int>[];
    for (final rune in text.runes) {
      bytes.add(rune <= 0xFF ? rune : 0x3F); // '?'
    }
    return bytes;
  }
}
