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

  /// UI language: 'en' | 'hi' (and more later).
  static const language = 'language';

  /// WhatsApp reminder message template (with {name}, {amount} placeholders).
  static const reminderTemplate = 'reminder_template';
}

/// Placeholder seed values — TO BE CONFIRMED per shop / per current regulation.
const Map<String, String> kSeedConfigPlaceholders = {
  ConfigKeys.gstScheme: 'regular',
  ConfigKeys.defaultGstRateBp: '500', // 5% — placeholder, confirm per HSN
  ConfigKeys.invoicePrefix: 'INV',
  ConfigKeys.language: 'en',
  ConfigKeys.reminderTemplate:
      'Namaste {name}, aapka Krishi Kendra par {amount} baaki hai. Kripya jaldi jama karein. Dhanyavaad.',
};
