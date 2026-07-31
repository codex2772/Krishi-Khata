/// Keys and PLACEHOLDER seed values for the runtime `settings` table
/// (CLAUDE.md §8). Nothing here is authoritative — these are defaults a shop
/// confirms during onboarding. GST rates/HSN change; the code must not.
class ConfigKeys {
  const ConfigKeys._();

  /// 'regular' | 'composition' — decides tax invoice vs bill of supply.
  static const gstScheme = 'gst_scheme';

  /// Default GST rate in basis points, used when a product has none set.
  static const defaultGstRateBp = 'default_gst_rate_bp';

  /// Invoice number prefix, e.g. 'INV'.
  static const invoicePrefix = 'invoice_prefix';

  /// This device's short code for offline-safe invoice numbers (§10).
  static const deviceCode = 'device_code';

  /// UI language: 'en' | 'hi' (and more later). Empty = follow the OS locale.
  static const language = 'language';

  /// WhatsApp reminder message template (with {name}, {amount} placeholders).
  static const reminderTemplate = 'reminder_template';

  /// Windows printer name for receipts. Empty = the Windows default printer.
  static const printerName = 'printer_name';

  /// Serial port (e.g. 'COM3') for printers exposed as a COM device. When set,
  /// the print spooler is bypassed. Empty = use the spooler.
  static const printerSerialPort = 'printer_serial_port';

  /// Baud rate for the serial path. Ignored when [printerSerialPort] is empty.
  static const printerBaudRate = 'printer_baud_rate';
}

/// Literal tokens the reminder template supports. These are format literals,
/// not UI prose — they are substituted with the customer's details before the
/// message is shown or sent.
abstract final class ReminderTokens {
  static const name = '{name}';
  static const amount = '{amount}';
}

/// Placeholder seed values — TO BE CONFIRMED per shop / per current regulation.
const Map<String, String> kSeedConfigPlaceholders = {
  // Pilot shop confirmed the composition scheme (Bill of Supply, GST never
  // charged/displayed). A future Settings screen lets a regular dealer switch;
  // billing reads this flag and branches — it is never hardcoded (CLAUDE.md §8).
  ConfigKeys.gstScheme: 'composition',
  ConfigKeys.defaultGstRateBp: '500', // 5% — placeholder, confirm per HSN
  ConfigKeys.invoicePrefix: 'INV',
  ConfigKeys.language: 'en',
  ConfigKeys.reminderTemplate:
      'Namaste {name}, aapka Krishi Kendra par {amount} baaki hai. Kripya jaldi jama karein. Dhanyavaad.',
  // Empty = use the Windows default printer over the spooler. A shop with a
  // serial thermal printer sets printerSerialPort in Settings instead.
  ConfigKeys.printerName: '',
  ConfigKeys.printerSerialPort: '',
  ConfigKeys.printerBaudRate: '19200',
};
