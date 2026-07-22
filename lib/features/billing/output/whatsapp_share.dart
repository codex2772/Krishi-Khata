import 'bill_of_supply.dart';

/// Builds a WhatsApp **share deep-link** for a bill (MVP reminder channel — zero
/// cost, no Meta API). The link pre-fills the message *text* only.
///
/// LIMITATION (surfaced in the UI, never faked): tapping the link opens a chat
/// with the text pre-filled; it does NOT attach a PDF automatically — WhatsApp
/// Desktop can't be handed a file attachment via a deep-link. Server-side
/// WhatsApp with real attachments is a later upgrade.
class WhatsAppShare {
  const WhatsAppShare._();

  /// `https://wa.me/<phone>?text=<url-encoded message>`. [phone] should be
  /// digits with country code; non-digits are stripped. When absent, the link
  /// opens the contact picker with the text pre-filled.
  static Uri uri({String? phone, required String message}) {
    final digits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
    final base = digits.isEmpty ? 'https://wa.me/' : 'https://wa.me/$digits';
    return Uri.parse('$base?text=${Uri.encodeComponent(message)}');
  }

  /// The share message for a bill — the same receipt text that prints, so the
  /// farmer's WhatsApp copy matches the paper copy exactly.
  static Uri forBill(BillOfSupply doc, BillLabels labels) =>
      uri(phone: doc.customerPhone, message: renderReceiptText(doc, labels));
}
