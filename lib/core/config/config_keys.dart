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

  /// Folder that backups and CSV exports are written to. Empty = the platform
  /// default (Documents/Krishi Khata Backups).
  static const backupFolder = 'backup_folder';

  /// ISO-8601 timestamp of the last successful backup. Shown on the dashboard.
  static const lastBackupAt = 'last_backup_at';

  /// '1' to run a backup automatically when the app closes.
  static const backupOnExit = 'backup_on_exit';

  // --- FCO stock register layout (inspectors' expectations vary by state) ---

  /// '1' = batch-wise rows (the FCO default), '0' = consolidated per product.
  static const fcoGroupByBatch = 'fco_group_by_batch';

  /// '1' to include the expiry-date column.
  static const fcoShowExpiry = 'fco_show_expiry';

  /// '1' to include the supplier column.
  static const fcoShowSupplier = 'fco_show_supplier';

  /// '1' to include the opening-balance column.
  static const fcoShowOpening = 'fco_show_opening';

  /// Register heading. Empty = the localized default.
  static const fcoTitle = 'fco_title';

  /// A balance older than this many days counts as overdue for collections.
  /// Regulation-free but shop-specific: some Kendras allow a season, some 30
  /// days. Never hardcoded (CLAUDE.md §8).
  static const overdueAfterDays = 'overdue_after_days';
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
  // Backup defaults to ON with the platform default folder. A shop that never
  // opens Settings still gets a backup — that is the whole point.
  ConfigKeys.backupFolder: '',
  ConfigKeys.backupOnExit: '1',
  // FCO register: batch-wise with expiry and opening is the common shape;
  // supplier is off because many states' formats omit it. All confirmable.
  ConfigKeys.fcoGroupByBatch: '1',
  ConfigKeys.fcoShowExpiry: '1',
  ConfigKeys.fcoShowSupplier: '0',
  ConfigKeys.fcoShowOpening: '1',
  ConfigKeys.fcoTitle: '',
  // 30 days is the common default; confirm per shop.
  ConfigKeys.overdueAfterDays: '30',
};
